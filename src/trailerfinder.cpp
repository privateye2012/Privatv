#include "trailerfinder.h"

#include <QDateTime>
#include <QJSEngine>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QThreadPool>
#include <QTimer>
#include <QtQml>
#ifdef Q_OS_UNIX
#include <unistd.h>
#endif

TrailerFinder::TrailerFinder(QObject *parent) : QObject(parent) {}

TrailerFinder::~TrailerFinder() { end(); }

static QString nameOf(const QString &key, const QString &languages) { return key + QLatin1Char('|') + languages; }

static bool plainKey(const QString &key)
{
    static const QRegularExpression ok(QStringLiteral("^[A-Za-z0-9_-]{6,20}$"));
    return ok.match(key).hasMatch();
}

QVariantMap TrailerFinder::read(const QByteArray &json, const QString &languages, qint64 *until)
{
    const QJsonObject o = QJsonDocument::fromJson(json).object();
    QVariantMap out;
    auto web = [](const QJsonValue &v) {
        const QString u = v.toString();
        return u.startsWith(QLatin1String("https://")) || u.startsWith(QLatin1String("http://")) ? u : QString();
    };
    const QJsonArray parts = o["requested_formats"].toArray();
    QJsonObject main = o;
    for (const QJsonValue &v : parts) {
        const QJsonObject f = v.toObject();
        const bool video = f["vcodec"].toString() != QLatin1String("none") && !f["vcodec"].toString().isEmpty();
        out.insert(video ? QStringLiteral("video") : QStringLiteral("audio"), web(f["url"]));
        if (video)
            main = f;
    }
    if (parts.isEmpty())
        out.insert(QStringLiteral("video"), web(o["url"]));     // both in one
    const QString video = out["video"].toString();
    if (video.isEmpty())
        return {};
    out.insert(QStringLiteral("agent"), main["http_headers"].toObject()["User-Agent"].toString());
    // One subtitle: the first of the languages that there is.
    const QJsonObject subs = o["requested_subtitles"].toObject();
    for (const QString &l : languages.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
        QString best;
        for (auto it = subs.begin(); it != subs.end(); ++it)
            if (it.key() == l || (best.isEmpty() && it.key().section(QLatin1Char('-'), 0, 0) == l.section(QLatin1Char('-'), 0, 0)))
                best = it.key();
        const QString u = best.isEmpty() ? QString() : web(subs[best].toObject()["url"]);
        if (u.isEmpty())
            continue;
        out.insert(QStringLiteral("sub"), u);
        out.insert(QStringLiteral("lang"), best);
        break;
    }
    // Good until the addresses say.
    static const QRegularExpression expire(QStringLiteral("[?&/]expire[=/](\\d{9,11})"));
    const auto m = expire.match(video);
    const qint64 now = QDateTime::currentSecsSinceEpoch();
    *until = m.hasMatch() ? m.captured(1).toLongLong() - 900 : now + 3600;
    return out;
}

void TrailerFinder::find(const QString &key, const QString &languages, const QJSValue &callback)
{
    const QString name = nameOf(key, languages);
    m_callback = callback;
    m_wanted = name;
    m_later.clear();
    auto known = m_known.constFind(name);
    if (known != m_known.constEnd() && known->until > QDateTime::currentSecsSinceEpoch())
        return answer(known->found);
    if (m_process && m_asking == name)
        return;         // already being asked
    ask(key, languages, false);
}

void TrailerFinder::ahead(const QString &key, const QString &languages)
{
    const QString name = nameOf(key, languages);
    auto known = m_known.constFind(name);
    if (m_asking == name || (known != m_known.constEnd() && known->until > QDateTime::currentSecsSinceEpoch()))
        return;
    if (m_asking.isEmpty())
        ask(key, languages, true);
    else
        m_later = {key, languages};
}

void TrailerFinder::cancel()
{
    m_callback = QJSValue();
    m_later.clear();
    if (!m_wanted.isEmpty() && m_wanted == m_asking)
        end();
    m_wanted.clear();
}

void TrailerFinder::answer(const QVariantMap &found)
{
    QJSValue cb = std::exchange(m_callback, QJSValue());
    m_wanted.clear();
    QJSEngine *engine = qjsEngine(this);
    if (cb.isCallable() && engine)
        cb.call({found.isEmpty() ? QJSValue(QJSValue::NullValue) : engine->toScriptValue(found)});
}

void TrailerFinder::end()
{
    ++m_turn;
    m_asking.clear();
    if (!m_process)
        return;
    // (Ends by itself: nobody waits here for a process.)
    QProcess *p = m_process;
    m_process.clear();
    p->disconnect(this);
    p->setParent(nullptr);
    connect(p, &QProcess::finished, p, &QObject::deleteLater);
    if (p->state() == QProcess::NotRunning)
        p->deleteLater();
    else
        p->kill();
}

void TrailerFinder::ask(const QString &key, const QString &languages, bool quietly)
{
    end();
    static const QString exe = QStandardPaths::findExecutable(QStringLiteral("yt-dlp"));
    const QString name = nameOf(key, languages);
    const int turn = m_turn;
    if (exe.isEmpty() || !plainKey(key)) {
        QMetaObject::invokeMethod(this, [this, name] { if (m_wanted == name) answer({}); }, Qt::QueuedConnection);
        return;
    }
    m_asking = name;
    auto *p = new QProcess(this);
    m_process = p;
    // Light for the box: 720p at most, in the kind every video decoder has.
    QStringList args{"--ignore-config", "--no-warnings", "--no-playlist", "-J",
                     "-f", "bestvideo[height<=720][vcodec^=avc1]+bestaudio/bestvideo[height<=720][vcodec!*=av01]+bestaudio/best[height<=720]"};
    // Subtitles in the settings' language, YouTube's translation when the
    // video has none.
    const QString lang = languages.section(QLatin1Char(','), 0, 0).section(QLatin1Char('-'), 0, 0);
    if (!lang.isEmpty())
        args << "--write-subs" << "--write-auto-subs" << "--sub-format" << "ass/srt/best" << "--sub-langs" << lang + QStringLiteral(".*");
    args << "--" << QStringLiteral("https://www.youtube.com/watch?v=") + key;
    auto done = [this, turn, name](const QVariantMap &found, qint64 until) {
        if (turn != m_turn)
            return;
        // (One that cannot be played is not asked for again for a while.)
        if (m_known.size() > 60)
            m_known.clear();
        m_known.insert(name, {found, found.isEmpty() ? QDateTime::currentSecsSinceEpoch() + 600 : until});
        m_asking.clear();
        if (m_wanted == name)
            answer(found);
        if (m_asking.isEmpty() && m_later.size() == 2) {
            const QStringList next = std::exchange(m_later, QStringList());
            ahead(next[0], next[1]);
        }
    };
    connect(p, &QProcess::finished, this, [this, p, done, languages](int code) {
        const QByteArray json = p->readAllStandardOutput();
        if (code != 0 || json.isEmpty())
            qWarning("trailer: o yt-dlp não o encontrou (%d) %s", code, p->readAllStandardError().trimmed().right(160).constData());
        m_process.clear();
        p->deleteLater();
        // Half a megabyte to read: not on the screen's thread.
        QThreadPool::globalInstance()->start([this, json, languages, done, guard = QPointer<TrailerFinder>(this)] {
            qint64 until = 0;
            const QVariantMap found = read(json, languages, &until);
            QMetaObject::invokeMethod(qApp, [guard, done, found, until] { if (guard) done(found, until); }, Qt::QueuedConnection);
        });
    });
    connect(p, &QProcess::errorOccurred, this, [this, p, done](QProcess::ProcessError e) {
        if (e != QProcess::FailedToStart)
            return;
        m_process.clear();
        p->deleteLater();
        done({}, 0);
    });
    QTimer::singleShot(40000, p, [p] { p->kill(); });
#ifdef Q_OS_UNIX
    p->setChildProcessModifier([quietly] { [[maybe_unused]] const int n = ::nice(quietly ? 15 : 3); });
#else
    Q_UNUSED(quietly)
#endif
    p->start(exe, args, QIODevice::ReadOnly);
}
