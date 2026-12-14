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

    if (!m_src.isEmpty())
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
    } else if (st == QLatin1String("running")) {
        // Still building (the app was restarted by hand meanwhile).
        setState(QStringLiteral("updating"));
        m_pollTimer.start();
    }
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
    run(git + QStringList{"rev-parse", "HEAD"}, [this, git](int code, const QString &local) {
        if (code != 0) {
            m_detail = QStringLiteral("git");
            setState(QStringLiteral("error"));
            return;
        }
        m_local = local;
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
                if (sha == m_local)
                    return setState(QStringLiteral("latest"));
                // The box may be ahead (changes made on it): not an update.
                run(git + QStringList{"merge-base", "--is-ancestor", sha, "HEAD"}, [this](int code, const QString &) {
                    if (code == 0)
                        return setState(QStringLiteral("latest"));
                    setState(QStringLiteral("available"));
                    if (!m_manual && m_remote != m_settings->value("updateLater").toString())
                        emit offer();
                });
            });
        });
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
        for (const QJsonValue &a : rel["assets"].toArray())
            if (a["name"].toString() == want)
                m_apkUrl = a["browser_download_url"].toString();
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
    connect(r, &QNetworkReply::readyRead, this, [r, file] { file->write(r->readAll()); });
    connect(r, &QNetworkReply::downloadProgress, this, [this](qint64 got, qint64 total) {
        const int p = total > 0 ? int(got * 100 / total) : -1;
        if (p != m_progress) {
            m_progress = p;
            emit changed();
        }
    });
    connect(r, &QNetworkReply::finished, this, [this, r, file, path] {
        r->deleteLater();
        file->write(r->readAll());
        const bool ok = r->error() == QNetworkReply::NoError && file->commit();
        file->deleteLater();
        if (!ok) {
            m_detail = r->errorString();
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
