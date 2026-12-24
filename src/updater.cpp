#include "updater.h"
#include "paths.h"
#include "platform.h"
#include "playback.h"
#include "settings.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QSaveFile>
#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QProcess>
#include <QRegularExpression>
#include <QStandardPaths>
#include <memory>
#include <unistd.h>

// Written by deploy/update.sh.
static const char *kStateFile = "/var/tmp/jimmy-update.state";
static const char *kStepFile = "/var/tmp/jimmy-update.step";
static const char *kLogFile = "/var/tmp/jimmy-update.log";
// The commit that is really installed (deploy/update.sh and install.sh).
static const char *kInstalledFile = "/var/lib/privatv/installed-commit";
// No new line in the log for this long: the build is stuck, stop it.
static const qint64 kStuckSecs = 40 * 60;

static QString logTail(int lines)
{
    QFile log(QString::fromLatin1(kLogFile));
    if (!log.open(QIODevice::ReadOnly))
        return QString();
    if (log.size() > 8192)
        log.seek(log.size() - 8192);
    const QStringList all = QString::fromUtf8(log.readAll()).split(QLatin1Char('\n'), Qt::SkipEmptyParts);
    return all.mid(qMax(0, all.size() - lines)).join(QLatin1Char('\n'));
}

static QString readSmall(const char *path)
{
    QFile f(QString::fromLatin1(path));
    return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.read(4096)).trimmed() : QString();
}

Updater::Updater(Settings *settings, QObject *parent)
    : QObject(parent), m_settings(settings), m_src(findSource())
{
    // First look a little after start-up (the network may still be coming
    // up), then every 6 hours: the box usually stays on for days.
    m_checkTimer.setSingleShot(true);
    connect(&m_checkTimer, &QTimer::timeout, this, [this] {
        if (Playback::isActive()) {          // never during a film
            m_checkTimer.start(10 * 60 * 1000);
            return;
        }
        check(false);
        m_checkTimer.start(6 * 3600 * 1000);
    });
    m_checkTimer.start(30 * 1000);

    m_pollTimer.setInterval(1500);
    connect(&m_pollTimer, &QTimer::timeout, this, &Updater::poll);
#ifdef Q_OS_ANDROID
    m_nam = new QNetworkAccessManager(this);
    m_local = QString::number(PRIVATV_BUILD);
    return;
#endif

    m_local = installedCommit();
    if (!m_src.isEmpty() && m_local.isEmpty())
        run({QStringLiteral("git"), QStringLiteral("-c"), QStringLiteral("safe.directory=*"), QStringLiteral("-C"),
             m_src, QStringLiteral("rev-parse"), QStringLiteral("HEAD")}, [this](int code, const QString &out) {
            if (code == 0 && m_local.isEmpty()) {
                m_local = out;
                emit changed();
            }
        });

    const QString st = readSmall(kStateFile);
    if (st == QLatin1String("done")) {
        // Started again by the update that just finished.
        QFile::remove(QString::fromLatin1(kStateFile));
        QFile::remove(QString::fromLatin1(kStepFile));
        QTimer::singleShot(4000, this, &Updater::finished);
    } else if (st == QLatin1String("failed")) {
        // Failed while the app was stopped (the full installer): say so once.
        QFile::remove(QString::fromLatin1(kStateFile));
        QTimer::singleShot(5000, this, [this] { failWithLog(QString()); });
    } else if (st == QLatin1String("running")) {
        // Still building (the app was restarted by hand meanwhile)? Or did
        // it stop half way (box switched off, frozen)? Then the file stays
        // "running" for good: forget it, and the next check offers the
        // update again.
        setState(QStringLiteral("updating"));
        run({QStringLiteral("systemctl"), QStringLiteral("is-active"), QStringLiteral("--quiet"),
             QStringLiteral("jimmy-update.service")}, [this](int code, const QString &) {
            if (code == 0) {
                m_pollTimer.start();
                return;
            }
            QFile::remove(QString::fromLatin1(kStateFile));
            QFile::remove(QString::fromLatin1(kStepFile));
            m_step.clear();
            m_progress = -1;
            setState(QString());
        });
    }
}

QString Updater::installedCommit()
{
    const QString c = readSmall(kInstalledFile);
    static const QRegularExpression sha(QStringLiteral("^[0-9a-f]{40}$"));
    return sha.match(c).hasMatch() ? c : QString();
}

void Updater::failWithLog(const QString &why)
{
    m_pollTimer.stop();
    m_detail = logTail(6);
    if (!why.isEmpty())
        m_detail += (m_detail.isEmpty() ? QString() : QStringLiteral("\n")) + why;
    setState(QStringLiteral("failed"));
}

// The folder the box was installed from (install.sh passes it on).
QString Updater::findSource()
{
    QStringList candidates{qEnvironmentVariable("PRIVATV_SRC"),
                           QCoreApplication::applicationDirPath() + QStringLiteral("/.."),
                           QStringLiteral("/root/Privatv")};
    const QDir home(QStringLiteral("/home"));
    for (const QString &u : home.entryList(QDir::Dirs | QDir::NoDotAndDotDot))
        candidates << QStringLiteral("/home/") + u + QStringLiteral("/Privatv");
    for (const QString &c : candidates)
        if (!c.isEmpty() && QFileInfo::exists(c + QStringLiteral("/.git"))
            && QFileInfo::exists(c + QStringLiteral("/deploy/update.sh")))
            return QDir(c).canonicalPath();
    return QString();
}

bool Updater::canUpdate() const
{
#ifdef Q_OS_ANDROID
    return true;
#endif
    return !m_src.isEmpty() && geteuid() == 0
           && !QStandardPaths::findExecutable(QStringLiteral("systemd-run")).isEmpty();
}

void Updater::setState(const QString &s)
{
    m_state = s;
    emit changed();
}

void Updater::run(const QStringList &args, std::function<void(int, QString)> done)
{
    auto *p = new QProcess(this);
    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert(QStringLiteral("GIT_TERMINAL_PROMPT"), QStringLiteral("0"));   // never wait for a password
    env.insert(QStringLiteral("LANG"), QStringLiteral("C"));
    p->setProcessEnvironment(env);
    auto answered = std::make_shared<bool>(false);
    auto answer = [p, done, answered](int code, const QString &out) {
        if (*answered)
            return;
        *answered = true;
        done(code, out);
        p->deleteLater();
    };
    connect(p, &QProcess::finished, this, [p, answer](int code, QProcess::ExitStatus st) {
        answer(st == QProcess::NormalExit ? code : -1, QString::fromUtf8(p->readAllStandardOutput()).trimmed());
    });
    connect(p, &QProcess::errorOccurred, this, [answer](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart)
            answer(-1, QString());
    });
    QTimer::singleShot(45000, p, [p] { p->kill(); });
    p->start(args.first(), args.mid(1));
}

void Updater::check(bool manual)
{
    if (m_state == QLatin1String("checking") || m_state == QLatin1String("updating"))
        return;
    m_manual = manual;
#ifdef Q_OS_ANDROID
    return checkAndroid();
#endif
    if (m_src.isEmpty()) {
        m_detail = QStringLiteral("no-source");
        setState(QStringLiteral("error"));
        return;
    }
    setState(QStringLiteral("checking"));
    // The folder may belong to another user than the app (root): only read.
    const QStringList git{QStringLiteral("git"), QStringLiteral("-c"), QStringLiteral("safe.directory=*"),
                          QStringLiteral("-C"), m_src};
    run(git + QStringList{"log", "-1", "--format=%H %ct", "HEAD"}, [this, git](int code, const QString &out) {
        const QString head = out.section(QLatin1Char(' '), 0, 0);
        if (code != 0 || head.size() < 40) {
            m_detail = QStringLiteral("git");
            setState(QStringLiteral("error"));
            return;
        }
        // The folder can be ahead of what runs: an update that downloaded
        // the new version and then stopped half way (frozen, switched off).
        // Then it is still to be installed, even if GitHub has nothing newer.
        const QString installed = installedCommit();
        if (!installed.isEmpty()) {
            m_pending = installed != head;
            m_local = installed;
        } else {
            // Installed before the commit was written down: a program older
            // than the newest change in the folder was never rebuilt.
            const qint64 committed = out.section(QLatin1Char(' '), 1, 1).toLongLong();
            const QDateTime built = QFileInfo(QStringLiteral("/usr/local/bin/privatv")).lastModified();
            m_pending = built.isValid() && committed > 0 && built.toSecsSinceEpoch() < committed;
            m_local = head;
        }
        emit changed();
        run(git + QStringList{"rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"},
            [this, git](int code, const QString &upstream) {
            // e.g. origin/main
            const QString remote = code == 0 ? upstream.section(QLatin1Char('/'), 0, 0) : QStringLiteral("origin");
            const QString branch = code == 0 ? upstream.section(QLatin1Char('/'), 1) : QStringLiteral("HEAD");
            const QString ref = branch == QLatin1String("HEAD") ? branch : QStringLiteral("refs/heads/") + branch;
            run(git + QStringList{"ls-remote", remote, ref}, [this, git](int code, const QString &out) {
                const QString sha = out.section(QLatin1Char('\t'), 0, 0).trimmed();
                if (code != 0 || sha.size() < 40) {
                    m_detail = QStringLiteral("network");
                    return setState(QStringLiteral("error"));
                }
                m_remote = sha;
                if (sha == m_local && !m_pending)
                    return setState(QStringLiteral("latest"));
                // The box may be ahead (changes made on it): not an update.
                run(git + QStringList{"merge-base", "--is-ancestor", sha, "HEAD"}, [this](int code, const QString &) {
                    if (code == 0 && !m_pending)
                        return setState(QStringLiteral("latest"));
                    whenReady();
                });
            });
        });
    });
}

// GitHub takes some minutes to make the app for the boxes: offered only once
// it can be downloaded (or if there is none for this system: compiled here).
void Updater::whenReady()
{
    run({QStringLiteral("/bin/bash"), m_src + QStringLiteral("/deploy/app.sh"), QStringLiteral("--check"), m_remote},
        [this](int code, const QString &) {
        if (code == 3) {
            m_checkTimer.start(10 * 60 * 1000);
            return setState(QStringLiteral("preparing"));
        }
        setState(QStringLiteral("available"));
        if (!m_manual && m_remote != m_settings->value("updateLater").toString())
            emit offer();
    });
}

void Updater::later()
{
    m_settings->set(QStringLiteral("updateLater"), m_remote);
}

void Updater::update()
{
    if (!canUpdate() || m_state == QLatin1String("updating"))
        return;
#ifdef Q_OS_ANDROID
    return updateAndroid();
#endif
    QFile::remove(QString::fromLatin1(kStateFile));
    m_step = QString();
    m_progress = -1;
    m_polls = 0;
    m_detail = QString();
    setState(QStringLiteral("updating"));
    // Its own unit: systemd would otherwise stop it with the app.
    run({QStringLiteral("systemd-run"), QStringLiteral("--unit=jimmy-update"), QStringLiteral("--collect"),
         QStringLiteral("--quiet"), QStringLiteral("/bin/bash"), m_src + QStringLiteral("/deploy/update.sh")},
        [this](int code, const QString &) {
        if (code != 0) {
            m_detail = QStringLiteral("systemd-run");
            setState(QStringLiteral("failed"));
            return;
        }
        m_pollTimer.start();
    });
}

void Updater::poll()
{
    const QString st = readSmall(kStateFile);
    m_step = readSmall(kStepFile);
    // cmake prints "[ 45%] Building ..." while compiling.
    QFile log(QString::fromLatin1(kLogFile));
    if (log.open(QIODevice::ReadOnly)) {
        if (log.size() > 8192)
            log.seek(log.size() - 8192);
        const QString tail = QString::fromUtf8(log.readAll());
        static const QRegularExpression pct(QStringLiteral("\\[\\s*(\\d+)%\\]"));
        int last = -1;
        auto it = pct.globalMatch(tail);
        while (it.hasNext())
            last = it.next().captured(1).toInt();
        if (last >= 0)
            m_progress = last;
        if (st == QLatin1String("failed")) {
            QStringList lines = tail.split(QLatin1Char('\n'), Qt::SkipEmptyParts);
            m_detail = lines.mid(qMax(0, lines.size() - 6)).join(QLatin1Char('\n'));
        }
    }
    if (st == QLatin1String("failed")) {
        m_pollTimer.stop();
        setState(QStringLiteral("failed"));
        return;
    }
    // Every half minute: is the update still alive? Killed without a word
    // (out of memory, stopped by hand), the state stays "running" forever and
    // the bar never moves again.
    if (st == QLatin1String("running") && ++m_polls % 20 == 0) {
        const QFileInfo logInfo(QString::fromLatin1(kLogFile));
        const bool stuck = logInfo.exists()
                           && logInfo.lastModified().secsTo(QDateTime::currentDateTime()) > kStuckSecs;
        run({QStringLiteral("systemctl"), QStringLiteral("is-active"), QStringLiteral("--quiet"),
             QStringLiteral("jimmy-update.service")}, [this, stuck](int code, const QString &) {
            if (m_state != QLatin1String("updating") || readSmall(kStateFile) != QLatin1String("running"))
                return;
            if (code != 0) {
                QFile::remove(QString::fromLatin1(kStateFile));
                return failWithLog(QStringLiteral("A atualização parou a meio."));
            }
            if (stuck) {
                // Its trap writes "failed" and puts the folder back.
                run({QStringLiteral("systemctl"), QStringLiteral("stop"), QStringLiteral("jimmy-update.service")},
                    [](int, const QString &) {});
            }
        });
    }
    // "done": the app is about to be restarted with the new version.
    emit changed();
}

// ------------------------------------------------------------ Android

void Updater::checkAndroid()
{
    setState(QStringLiteral("checking"));
    QNetworkRequest req(QUrl(QStringLiteral("https://api.github.com/repos/" PRIVATV_REPO "/releases/latest")));
    req.setRawHeader("Accept", "application/vnd.github+json");
    req.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("JIMMY"));
    req.setTransferTimeout(20000);
    QNetworkReply *r = m_nam->get(req);
    connect(r, &QNetworkReply::finished, this, [this, r] {
        r->deleteLater();
        const QJsonObject rel = QJsonDocument::fromJson(r->readAll()).object();
        if (r->error() != QNetworkReply::NoError || rel.isEmpty()) {
            m_detail = QStringLiteral("network");
            return setState(QStringLiteral("error"));
        }
        // "android-<build>": newer than this one?
        const QString tag = rel["tag_name"].toString();
        const int build = tag.startsWith(QLatin1String("android-")) ? tag.mid(8).toInt() : 0;
        const QString want = QStringLiteral("jimmy-") + Platform::abi() + QStringLiteral(".apk");
        m_apkUrl.clear();
        m_apkSha.clear();
        for (const QJsonValue &a : rel["assets"].toArray())
            if (a["name"].toString() == want
                && a["browser_download_url"].toString().startsWith(QLatin1String("https://github.com/" PRIVATV_REPO "/"))) {
                m_apkUrl = a["browser_download_url"].toString();
                m_apkSha = a["digest"].toString();       // "sha256:..."
            }
        if (build <= PRIVATV_BUILD || m_apkUrl.isEmpty())
            return setState(QStringLiteral("latest"));
        m_remote = tag;
        setState(QStringLiteral("available"));
        if (!m_manual && m_remote != m_settings->value("updateLater").toString())
            emit offer();
    });
}

void Updater::updateAndroid()
{
    if (m_apkUrl.isEmpty())
        return;
    m_step = QString();
    m_detail = QString();
    m_progress = 0;
    setState(QStringLiteral("updating"));
    const QString path = Paths::cacheDir() + QStringLiteral("/jimmy-update.apk");
    auto *file = new QSaveFile(path, this);
    if (!file->open(QIODevice::WriteOnly)) {
        file->deleteLater();
        m_detail = QStringLiteral("Sem espaço para descarregar a atualização.");
        return setState(QStringLiteral("failed"));
    }
    QNetworkRequest req{QUrl(m_apkUrl)};
    req.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("JIMMY"));
    QNetworkReply *r = m_nam->get(req);
    auto sum = std::make_shared<QCryptographicHash>(QCryptographicHash::Sha256);
    connect(r, &QNetworkReply::readyRead, this, [r, file, sum] {
        const QByteArray part = r->readAll();
        sum->addData(part);
        file->write(part);
    });
    connect(r, &QNetworkReply::downloadProgress, this, [this](qint64 got, qint64 total) {
        const int p = total > 0 ? int(got * 100 / total) : -1;
        if (p != m_progress) {
            m_progress = p;
            emit changed();
        }
    });
    connect(r, &QNetworkReply::finished, this, [this, r, file, path, sum] {
        r->deleteLater();
        const QByteArray rest = r->readAll();
        sum->addData(rest);
        file->write(rest);
        // The very file that was published: cut short or changed on the way,
        // it is not installed.
        const bool whole = m_apkSha.isEmpty() || m_apkSha == QLatin1String("sha256:") + QString::fromLatin1(sum->result().toHex());
        const bool ok = r->error() == QNetworkReply::NoError && whole && file->commit();
        file->deleteLater();
        if (!ok) {
            m_detail = whole ? r->errorString() : QStringLiteral("O ficheiro chegou estragado. Tenta outra vez.");
            return setState(QStringLiteral("failed"));
        }
        // Android asks to confirm; once installed, the app starts again new.
        if (!Platform::installApk(path)) {
            m_detail = QStringLiteral("O Android não abriu o instalador.");
            return setState(QStringLiteral("failed"));
        }
        setState(QStringLiteral("available"));
    });
}
