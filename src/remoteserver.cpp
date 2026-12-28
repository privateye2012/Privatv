#include "remoteserver.h"
#include "netguard.h"
#include "addonshare.h"
#include "tmdb.h"
#include "aiassistant.h"
#include "accounts.h"
#include "addonmanager.h"
#include "dlna.h"
#include "iptv.h"
#include "library.h"
#include "playback.h"
#include "lan.h"
#include "settings.h"
#include "sourcestats.h"
#include "torrentengine.h"
#include "background.h"
#include "systemcontrol.h"

#include <QDateTime>
#include <QFileInfo>
#include <QTimer>

#include <QFile>
#include <QGuiApplication>
#include <QJSValue>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QKeyEvent>
#include <QNetworkInterface>
#include <QPointer>
#include <QRegularExpression>
#include <QTcpServer>
#include <QTcpSocket>
#include <QUrlQuery>
#include <QWindow>

static const qsizetype kMaxRequest = 256 * 1024;

RemoteServer::RemoteServer(Settings *settings, AddonManager *addons, Iptv *iptv, TorrentEngine *engine, Dlna *dlna,
                           QObject *parent)
    : QObject(parent), m_settings(settings), m_addons(addons), m_iptv(iptv), m_engine(engine), m_dlna(dlna)
{
    connect(settings, &Settings::valueChanged, this, [this](const QString &key) {
        if (key == QLatin1String("remoteEnabled") || key == QLatin1String("remotePort"))
            restart();
    });
    connect(dlna, &Dlna::devicesChanged, this, &RemoteServer::updateTvs);
    m_tvTimer = new QTimer(this);
    m_tvTimer->setInterval(2000);
    connect(m_tvTimer, &QTimer::timeout, this, [this] {
        const QString target = m_tv;
        if (target.startsWith(QLatin1String("web:"))) {
            // (The page says how it is every few seconds, and at once when
            // something changes. Silent for long: it was closed.)
            const auto it = m_receivers.constFind(target.mid(4));
            if (it == m_receivers.constEnd() || QDateTime::currentMSecsSinceEpoch() - it->lastSeen > 45000)
                setTvState({{"state", "GONE"}});
            return;
        }
        m_dlna->position(target.mid(5), [this, target](double pos, double dur, QString state) {
            if (m_tv != target || state.isEmpty())
                return;
            const TorrentEngine::TvReads r = m_engine->tvReads();
            const qint64 now = QDateTime::currentMSecsSinceEpoch();
            setTvState({{"state", state}, {"position", pos}, {"duration", dur}, {"inside", m_tvInside}, {"read", double(r.bytes)},
                        {"readFor", r.first ? double(now - r.first) / 1000 : 0.0}, {"quiet", r.last ? double(now - r.last) / 1000 : 0.0},
                        {"readSubs", r.subtitles}});
        });
    });
    restart();
}

void RemoteServer::restart()
{
    if (m_server) {
        m_server->close();
        m_server->deleteLater();
        m_server = nullptr;
    }
    if (m_settings->value("remoteEnabled").toBool()) {
        m_server = new QTcpServer(this);
        const quint16 port = quint16(m_settings->value("remotePort").toInt());
        // (Taken by another app: one of the next.)
        bool open = false;
        for (quint16 p = port; !open && p < port + 5; ++p)
            open = m_server->listen(QHostAddress::AnyIPv4, p);
        if (!open) {
            qWarning("PrivaTV: phone remote could not listen on port %u: %s", port,
                     qPrintable(m_server->errorString()));
        }
        connect(m_server, &QTcpServer::newConnection, this, [this] {
            while (m_server->hasPendingConnections()) {
                QTcpSocket *s = NetGuard::accept(m_server, 80, 24);
                if (!s)
                    continue;
                connect(s, &QTcpSocket::readyRead, this, [this, s] { onReadyRead(s); });
                connect(s, &QTcpSocket::disconnected, s, &QObject::deleteLater);
            }
        });
    }
    emit stateChanged();
}

bool RemoteServer::running() const
{
    return m_server && m_server->isListening();
}

QStringList RemoteServer::addresses() const
{
    QStringList out;
    if (!running())
        return out;
    for (const QHostAddress &a : QNetworkInterface::allAddresses()) {
        if (a.protocol() == QAbstractSocket::IPv4Protocol && !a.isLoopback())
            out << QStringLiteral("http://%1:%2").arg(a.toString()).arg(m_server->serverPort());
    }
    return out;
}

void RemoteServer::onReadyRead(QTcpSocket *s)
{
    QByteArray buf = s->property("buf").toByteArray() + s->readAll();
    if (buf.size() > kMaxRequest) {
        s->abort();
        return;
    }
    const qsizetype headerEnd = buf.indexOf("\r\n\r\n");
    if (headerEnd < 0) {
        s->setProperty("buf", buf);
        return;
    }
    Request r;
    const QList<QByteArray> lines = buf.left(headerEnd).split('\n');
    const QList<QByteArray> first = lines.value(0).trimmed().split(' ');
    r.method = first.value(0);
    const QByteArray target = first.value(1);
    const qsizetype q = target.indexOf('?');
    r.path = q < 0 ? target : target.left(q);
    if (q >= 0) {
        const QUrlQuery query(QString::fromUtf8(target.mid(q + 1)));
        for (const auto &item : query.queryItems(QUrl::FullyDecoded))
            r.query.insert(item.first.toUtf8(), item.second.toUtf8());
    }
    for (int i = 1; i < lines.size(); ++i) {
        const qsizetype c = lines[i].indexOf(':');
        if (c > 0)
            r.headers.insert(lines[i].left(c).trimmed().toLower(), lines[i].mid(c + 1).trimmed());
    }
    const qsizetype len = r.headers.value("content-length").toLongLong();
    if (len < 0 || len > kMaxRequest) {
        s->abort();
        return;
    }
    if (buf.size() - headerEnd - 4 < len) {
        s->setProperty("buf", buf); // wait for the rest of the body
        return;
    }
    r.body = buf.mid(headerEnd + 4, len);
    s->setProperty("buf", QByteArray());
    s->setProperty("asked", true);
    if (!NetGuard::allowed(r.headers)) {
        reply(s, 403, "{}");
        return;
    }
    handle(s, r);
}

void RemoteServer::reply(QTcpSocket *s, int status, const QByteArray &body, const QByteArray &type)
{
    const char *text = status == 200 ? "OK" : status == 403 ? "Forbidden" : status == 404 ? "Not Found"
                       : status == 429 ? "Too Many Requests" : "Bad Request";
    QByteArray out = "HTTP/1.1 " + QByteArray::number(status) + ' ' + text + "\r\n"
                     "Content-Type: " + type + "\r\n"
                     "Content-Length: " + QByteArray::number(body.size()) + "\r\n"
                     "Cache-Control: no-store\r\n"
                     "X-Content-Type-Options: nosniff\r\n"
                     "Referrer-Policy: no-referrer\r\n"
                     "X-Frame-Options: DENY\r\n"
                     "Content-Security-Policy: frame-ancestors 'none'; object-src 'none'; base-uri 'none'; "
                     "form-action 'self'\r\n"
                     "Connection: close\r\n\r\n" + body;
    s->write(out);
    s->disconnectFromHost();
}

// The keys never leave the box again: the phone only sees how they end.
static const QString kHidden = QStringLiteral("••••");
static QString hidden(const QString &key)
{
    return key.isEmpty() ? key : kHidden + (key.size() > 12 ? key.right(4) : QString());
}

void RemoteServer::handle(QTcpSocket *s, const Request &r)
{
    const bool front = r.path == "/" || r.path == "/index.html";
    if (r.method == "GET" && (front || r.path == "/tv" || r.path == "/remote")) {
        // From a phone, typing the address on a TV is enough: it gets the
        // TV's page (of a phone, nobody wants a remote). A box or an Android
        // TV is the TV itself, and only has the remote.
        const bool tv = SystemControl::sendsToTv() && r.path != "/remote";
        QFile f(tv ? QStringLiteral(":/PrivaTV/web/tv.html") : QStringLiteral(":/PrivaTV/web/remote.html"));
        f.open(QIODevice::ReadOnly);
        reply(s, 200, f.readAll(), "text/html; charset=utf-8");
        return;
    }
    if (r.method == "GET" && (r.path == "/logo.svg" || r.path == "/logo.png" || r.path == "/favicon.ico")) {
        const bool svg = r.path == "/logo.svg";
        QFile f(svg ? QStringLiteral(":/PrivaTV/assets/jimmy-logo.svg") : QStringLiteral(":/PrivaTV/assets/jimmy-logo.png"));
        f.open(QIODevice::ReadOnly);
        reply(s, 200, f.readAll(), svg ? "image/svg+xml" : "image/png");
        return;
    }
    // Whose work is in the app, with the whole text of each licence.
    if (r.method == "GET" && r.path == "/licencas") {
        QByteArray all;
        for (const char *name : {"licenses/AVISOS.txt", "LICENSE", "licenses/LGPL-3.0.txt", "licenses/LGPL-2.1.txt", "licenses/Apache-2.0.txt"}) {
            QFile f(QStringLiteral(":/PrivaTV/") + QLatin1String(name));
            if (f.open(QIODevice::ReadOnly))
                all += f.readAll() + QByteArray("\n\n") + QByteArray(78, '=') + QByteArray("\n\n");
        }
        reply(s, 200, all, "text/plain; charset=utf-8");
        return;
    }
    // Add-ons shared with a friend: the code in the link (or the TV's own
    // question before installing) stands in for the PIN.
    if (handleShare(s, r))
        return;
    if (!r.path.startsWith("/api/")) {
        reply(s, 404, "{}");
        return;
    }
    // On a phone, a TV's browser may look around without the PIN (typing it
    // there is a chore), but learns nothing of the person's: no links, no
    // keys. A box or an Android TV has nobody to open that to.
    if (SystemControl::sendsToTv() && !r.headers.contains("x-pin") && handleOpen(s, r, false))
        return;

    // (In a header only: an address with the PIN would stay in histories.)
    const QHostAddress who = s->peerAddress();
    if (const int secs = m_tries.wait(who)) {
        reply(s, 429, R"({"error":"wait","secs":)" + QByteArray::number(secs) + '}');
        return;
    }
    const QByteArray pin = r.headers.value("x-pin");
    if (!NetGuard::same(pin, m_settings->value("remotePin").toString().toUtf8())) {
        if (!pin.isEmpty())
            m_tries.wrong(who, pin);
        reply(s, 403, R"({"error":"pin"})");
        return;
    }
    m_tries.right(who);
    if (handleOpen(s, r, true))
        return;
    const QJsonObject body = QJsonDocument::fromJson(r.body).object();

    if (r.path == "/api/hello") {
        emit connected();
        reply(s, 200, R"({"ok":true})");
    } else if (r.path == "/api/key") {
        sendKey(r.query.value("k"));
        reply(s, 200, R"({"ok":true})");
    } else if (r.path == "/api/text") {
        sendText(body["text"].toString());
        reply(s, 200, R"({"ok":true})");
    } else if (r.path == "/api/config" && r.method == "GET") {
        QJsonArray addons;
        for (const QVariant &v : m_addons->addons()) {
            const QVariantMap a = v.toMap();
            addons.append(QJsonObject{{"name", a["name"].toString()}, {"transportUrl", a["transportUrl"].toString()},
                                      {"version", a["version"].toString()}, {"protected", a["protected"].toBool()},
                                      {"id", a["id"].toString()}, {"description", a["description"].toString()},
                                      {"logo", a["logo"].toString()}, {"configurable", a["configurable"].toBool()}});
        }
        const QJsonObject o{
            {"m3uUrls", QJsonArray::fromStringList(m_settings->value("m3uUrls").toStringList())},
            {"epgUrl", m_settings->value("epgUrl").toString()},
            {"tmdbKey", hidden(m_settings->value("tmdbKey").toString())},
            {"streamingServer", m_settings->value("streamingServer").toString()},
            {"torrentsOn", m_settings->value("torrentsOn").toBool()},
            {"addons", addons},
            {"aiProvider", m_settings->value("aiProvider").toString()},
            {"aiKey", hidden(m_settings->value("aiKey").toString())},
            {"aiModel", m_settings->value("aiModel").toString()},
            {"aiUrl", m_settings->value("aiUrl").toString()},
            {"aiProviders", m_ai ? QJsonArray::fromVariantList(m_ai->providers()) : QJsonArray()},
        };
        reply(s, 200, QJsonDocument(o).toJson(QJsonDocument::Compact));
    } else if (r.path == "/api/config" && r.method == "POST") {
        bool reloadTv = false;
        for (const char *k : {"epgUrl", "tmdbKey", "streamingServer", "aiProvider", "aiKey", "aiModel", "aiUrl"}) {
            // (A key sent back as it was shown, "••••1234": not changed.)
            if (body.contains(k) && !body[k].toString().startsWith(kHidden)) {
                m_settings->set(k, body[k].toString().trimmed());
                reloadTv = reloadTv || QLatin1String(k) == QLatin1String("epgUrl");
            }
        }
        if (body.contains("torrentsOn"))
            m_settings->set("torrentsOn", body["torrentsOn"].toBool());
        if (body.contains("m3uUrls")) {
            QStringList urls;
            for (const QJsonValue &v : body["m3uUrls"].toArray())
                if (!v.toString().trimmed().isEmpty())
                    urls << v.toString().trimmed();
            m_settings->set("m3uUrls", urls);
            reloadTv = true;
        }
        if (reloadTv)
            m_iptv->reload();
        reply(s, 200, R"({"ok":true})");
    } else if (r.path.startsWith("/api/account") && m_accounts) {
        // Sign in from the phone: much easier than typing on the TV.
        QPointer<QTcpSocket> sock(s);
        auto answer = [this, sock](bool ok, const QString &error) {
            if (sock)
                replyJson(sock, QJsonObject{{"ok", ok}, {"error", error}});
        };
        if (r.path == "/api/account") {
            const QVariantMap c = m_accounts->current();
            replyJson(s, QJsonObject{{"available", m_accounts->loginAvailable()}, {"signedIn", c["signedIn"].toBool()},
                                     {"email", c["email"].toString()}, {"syncState", m_accounts->syncState()},
                                     {"lastSync", double(m_accounts->lastSync())}});
        } else if (r.path == "/api/account/login") {
            m_accounts->signIn(body["email"].toString(), body["password"].toString(), body["create"].toBool(),
                               std::function<void(bool, QString)>(answer));
        } else if (r.path == "/api/account/reset") {
            m_accounts->resetPassword(body["email"].toString(), std::function<void(bool, QString)>(answer));
        } else if (r.path == "/api/account/logout") {
            m_accounts->signOut();
            answer(true, QString());
        } else if (r.path == "/api/account/guest") {
            m_accounts->continueAsGuest();
            answer(true, QString());
        } else if (r.path == "/api/account/sync") {
            m_accounts->syncNow();
            answer(true, QString());
        } else {
            reply(s, 404, "{}");
        }
    } else if (r.path == "/api/addon/install") {
        QPointer<QTcpSocket> sock(s);
        m_addons->install(body["url"].toString(), [this, sock](bool ok, QString msg) {
            if (sock)
                reply(sock, 200, QJsonDocument(QJsonObject{{"ok", ok}, {"message", msg}}).toJson(QJsonDocument::Compact));
        });
    } else if (r.path == "/api/addon/remove") {
        m_addons->remove(body["url"].toString());
        reply(s, 200, R"({"ok":true})");
    } else if (r.path == "/api/addon/browse") {
        QPointer<QTcpSocket> sock(s);
        m_addons->browse([this, sock](QVariantList list) {
            if (sock)
                replyJson(sock, QJsonArray::fromVariantList(list));
        });
    } else if (r.path == "/api/addon/move") {
        m_addons->move(body["url"].toString(), body["dir"].toInt() < 0 ? -1 : 1);
        reply(s, 200, R"({"ok":true})");
    } else if (handleCast(s, r, body)) {
        // done
    } else {
        reply(s, 404, "{}");
    }
}

void RemoteServer::replyJson(QTcpSocket *s, const QJsonValue &v)
{
    const QByteArray out = v.isArray() ? QJsonDocument(v.toArray()).toJson(QJsonDocument::Compact)
                                       : QJsonDocument(v.toObject()).toJson(QJsonDocument::Compact);
    reply(s, 200, out);
}

namespace {

// Only what the pages show: keeps answers small for phones and TVs.
QJsonObject slimItem(const QVariantMap &m)
{
    QJsonObject o;
    for (const char *k : {"id", "type", "name", "poster", "background", "logo", "description", "releaseInfo",
                          "imdbRating", "year", "runtime", "genres", "trailers"})
        if (m.contains(k))
            o.insert(k, QJsonValue::fromVariant(m.value(k)));
    return o;
}

// What kind of file, by what it is called: when it could not be looked at.
QString endingGuess(const QString &text)
{
    const QString t = text.toLower();
    for (const char *e : {"mp4", "avi", "m3u8", "wmv", "flv"})
        if (t.contains(QLatin1Char('.') + QLatin1String(e)))
            return QLatin1String(e);
    return QStringLiteral("mkv");
}

// What "ffprobe" says of a film, in the few words that matter to a TV's own
// player:
//  ok        there is a picture in it
//  duration  seconds
//  ending    mkv, mp4, avi, ts, m3u8...
//  video     h264, h264-10, hevc, av1, dv (Dolby Vision and nothing else)...
//  sound     the kinds of its voices, in order
//  label     all of it, to read
QVariantMap filmLooks(const QByteArray &json)
{
    const QJsonObject o = QJsonDocument::fromJson(json).object();
    QString video;
    QStringList sound;
    int height = 0;
    for (const QJsonValue &v : o["streams"].toArray()) {
        const QString type = v["codec_type"].toString(), codec = v["codec_name"].toString();
        if (type == QLatin1String("video") && video.isEmpty() && codec != QLatin1String("mjpeg") && codec != QLatin1String("png")) {
            video = codec;
            height = v["width"].toInt() > 2600 ? 2160 : v["width"].toInt() > 1400 ? 1080 : v["height"].toInt();
            if (codec == QLatin1String("h264") && v["pix_fmt"].toString().contains(QLatin1String("10")))
                video += QStringLiteral("-10");
            for (const QJsonValue &d : v["side_data_list"].toArray())
                if (d["dv_profile"].toInt() == 5)
                    video = QStringLiteral("dv");
        } else if (type == QLatin1String("audio") && !codec.isEmpty() && !sound.contains(codec)) {
            sound << codec;
        }
    }
    if (video.isEmpty())
        return {{"ok", false}, {"duration", 0.0}};
    const QString format = o["format"]["format_name"].toString();
    const QString ending = format.contains(QLatin1String("matroska")) ? QStringLiteral("mkv")
                           : format.contains(QLatin1String("mp4")) ? QStringLiteral("mp4")
                           : format == QLatin1String("avi") ? QStringLiteral("avi")
                           : format == QLatin1String("mpegts") ? QStringLiteral("ts")
                           : format == QLatin1String("hls") ? QStringLiteral("m3u8")
                           : format == QLatin1String("asf") ? QStringLiteral("wmv")
                           : format == QLatin1String("flv") ? QStringLiteral("flv") : QString();
    static const QHash<QString, QString> names{
        {"h264", "H.264"}, {"h264-10", "H.264 10 bits"}, {"hevc", "HEVC"}, {"av1", "AV1"}, {"dv", "Dolby Vision"}, {"vp9", "VP9"},
        {"mpeg4", "MPEG-4"}, {"mpeg2video", "MPEG-2"}, {"vc1", "VC-1"}, {"aac", "AAC"}, {"ac3", "AC3"}, {"eac3", "EAC3"},
        {"dts", "DTS"}, {"truehd", "TrueHD"}, {"mp3", "MP3"}, {"flac", "FLAC"}, {"opus", "Opus"}, {"vorbis", "Vorbis"}};
    QStringList label;
    if (height > 0)
        label << QString::number(height) + QLatin1Char('p');
    label << (ending.isEmpty() ? format.section(QLatin1Char(','), 0, 0) : ending).toUpper() << names.value(video, video.toUpper());
    QStringList voices;
    for (const QString &c : sound)
        voices << names.value(c, c.toUpper());
    if (!voices.isEmpty())
        label << voices.mid(0, 3).join(QLatin1Char('+'));
    return {{"ok", true}, {"duration", qMax(0.0, o["format"]["duration"].toString().toDouble())}, {"ending", ending},
            {"video", video}, {"sound", sound}, {"label", label.join(QStringLiteral(" · "))}};
}

} // namespace

void RemoteServer::pushToReceiver(const QString &id, const QJsonObject &cmd)
{
    auto it = m_receivers.find(id);
    if (it == m_receivers.end())
        return;
    if (it->waiting) {
        QTcpSocket *w = it->waiting;
        it->waiting = nullptr;
        replyJson(w, cmd);
    } else {
        it->queue.append(cmd);
    }
}

bool RemoteServer::handleOpen(QTcpSocket *s, const Request &r, bool trusted)
{
    QPointer<QTcpSocket> sock(s);
    if (r.path.startsWith("/api/receiver/") && !SystemControl::sendsToTv())
        return false;
    if (r.path == "/api/receiver/wait") {
        const QString id = QString::fromUtf8(r.query.value("id")).left(40);
        if (id.isEmpty()) {
            reply(s, 400, "{}");
            return true;
        }
        if (m_receivers.size() >= 30 && !m_receivers.contains(id)) {
            // TVs gone for a while make room; otherwise, no more.
            const qint64 old = QDateTime::currentMSecsSinceEpoch() - 60000;
            m_receivers.removeIf([old](auto it) { return it->lastSeen < old && !it->waiting; });
            if (m_receivers.size() >= 30) {
                reply(s, 429, "{}");
                return true;
            }
        }
        const bool isNew = !m_receivers.contains(id);
        Receiver &rc = m_receivers[id];
        rc.name = QString::fromUtf8(r.query.value("name")).left(60);
        rc.lastSeen = QDateTime::currentMSecsSinceEpoch();
        if (isNew || m_tvs.isEmpty())
            updateTvs();
        if (!rc.queue.isEmpty()) {
            replyJson(s, rc.queue.takeFirst());
            return true;
        }
        if (rc.waiting)
            replyJson(rc.waiting, QJsonObject());
        rc.waiting = s;
        // The page was closed (or the TV turned off): off the list in a
        // moment, unless it asks again.
        connect(s, &QTcpSocket::disconnected, this, [this, s, id] {
            const auto it = m_receivers.find(id);
            if (it == m_receivers.end() || it->waiting != s)
                return;
            it->waiting = nullptr;
            it->lastSeen = QDateTime::currentMSecsSinceEpoch() - 36000;
            QTimer::singleShot(4500, this, &RemoteServer::updateTvs);
        });
        QTimer::singleShot(25000, this, [this, sock, id] {
            auto it = m_receivers.find(id);
            if (sock && it != m_receivers.end() && it->waiting == sock) {
                it->waiting = nullptr;
                it->lastSeen = QDateTime::currentMSecsSinceEpoch();
                replyJson(sock, QJsonObject());
            }
        });
        return true;
    }
    if (r.path == "/api/receiver/status") {
        const QJsonObject b = QJsonDocument::fromJson(r.body).object();
        auto it = m_receivers.find(b["id"].toString());
        if (it != m_receivers.end()) {
            it->status = b;
            it->lastSeen = QDateTime::currentMSecsSinceEpoch();
            if (m_tv == QLatin1String("web:") + it.key())
                setTvState(QVariantMap{{"state", b["state"].toString()}, {"position", b["position"].toDouble()},
                                       {"duration", b["duration"].toDouble()}, {"reason", b["reason"].toString()},
                                       {"go", b["go"].toDouble()}});
        }
        reply(s, 200, R"({"ok":true})");
        return true;
    }
    if (r.path == "/api/media") {
        replyJson(s, QJsonObject{{"base", QStringLiteral("http://%1:%2").arg(Lan::address()).arg(m_engine->port())},
                                 {"token", QString::fromLatin1(m_engine->token())},
                                 {"running", m_engine->running()}});
        return true;
    }
    if (r.path == "/api/genres") {
        replyJson(s, QJsonArray::fromStringList(m_addons->genres(QString::fromUtf8(r.query.value("type")))));
        return true;
    }
    if (r.path == "/api/home") {
        // The first rows of the home screen, loaded in parallel (only one
        // genre when asked: ?genre=Comedy).
        const QString genre = QString::fromUtf8(r.query.value("genre"));
        const QVariantList cats = m_addons->boardCatalogs(QString::fromUtf8(r.query.value("type")), genre);
        const int n = qMin<int>(cats.size(), 8);
        auto rows = std::make_shared<QJsonArray>();
        auto results = std::make_shared<QVector<QJsonObject>>(n);
        auto pending = std::make_shared<int>(n);
        if (n == 0) {
            replyJson(s, QJsonArray());
            return true;
        }
        for (int i = 0; i < n; ++i) {
            const QVariantMap c = cats[i].toMap();
            m_addons->loadCatalog(c["addon"].toString(), c["type"].toString(), c["id"].toString(), 0,
                                  std::function<void(QVariantList)>([=](QVariantList items) {
                QJsonArray arr;
                for (const QVariant &v : items)
                    arr.append(slimItem(v.toMap()));
                (*results)[i] = QJsonObject{{"name", c["name"].toString()}, {"type", c["type"].toString()},
                                            {"items", arr}};
                if (--*pending == 0 && sock) {
                    QJsonArray out;
                    for (const QJsonObject &o : *results)
                        if (!o["items"].toArray().isEmpty())
                            out.append(o);
                    replyJson(sock, out);
                }
            }), genre);
        }
        return true;
    }
    if (r.path == "/api/search") {
        auto out = std::make_shared<QJsonArray>();
        m_addons->search(QString::fromUtf8(r.query.value("q")), [out](QVariantMap g) {
            for (const QVariant &v : g["items"].toList())
                out->append(slimItem(v.toMap()));
        });
        // Search answers arrive one catalog at a time: collect for a moment.
        QTimer::singleShot(3500, this, [this, sock, out] {
            if (sock)
                replyJson(sock, *out);
        });
        return true;
    }
    if (r.path == "/api/ai") {
        // "What do you feel like watching?" from the phone or the /tv page.
        if (!m_ai) {
            replyJson(sock, QJsonObject{{"ok", false}, {"error", "off"}});
            return true;
        }
        // (Without the PIN, only what the app knows by itself: the person's
        // key and what it costs are theirs.)
        m_ai->suggest(QString::fromUtf8(r.query.value("q")), std::function<void(QVariantMap)>([this, sock](QVariantMap res) {
            if (!sock)
                return;
            QJsonArray items;
            for (const QVariant &v : res.value("items").toList()) {
                QJsonObject o = slimItem(v.toMap());
                o["why"] = v.toMap().value("why").toString();
                items.append(o);
            }
            replyJson(sock, QJsonObject{{"ok", res.value("ok").toBool()}, {"error", res.value("error").toString()},
                                        {"title", res.value("title").toString()}, {"answer", res.value("answer").toString()},
                                        {"note", res.value("note").toString()}, {"guess", res.value("guess").toBool()},
                                        {"items", items}});
        }), !trusted);
        return true;
    }
    if (r.path == "/api/describe") {
        // The synopsis in the chosen language for the /tv page's top banner
        // ("" when the one it has, d, is already right).
        auto sent = std::make_shared<bool>(false);
        auto send = [this, sock, sent](const QString &text) {
            if (*sent || !sock)
                return;
            *sent = true;
            replyJson(sock, QJsonObject{{"description", text}});
        };
        QTimer::singleShot(6000, this, [send] { send(QString()); });
        m_addons->tmdb()->describe(QString::fromUtf8(r.query.value("type")), QString::fromUtf8(r.query.value("id")),
                                   QString::fromUtf8(r.query.value("d")), std::function<void(QString)>(send));
        return true;
    }
    if (r.path == "/api/meta") {
        m_addons->loadMeta(QString::fromUtf8(r.query.value("type")), QString::fromUtf8(r.query.value("id")),
                           std::function<void(QVariant)>([this, sock](QVariant m) {
            if (!sock)
                return;
            const QVariantMap meta = m.toMap();
            QJsonObject o = slimItem(meta);
            QJsonArray videos;
            for (const QVariant &v : meta.value("videos").toList()) {
                const QVariantMap e = v.toMap();
                videos.append(QJsonObject{{"id", e["id"].toString()}, {"title", e.value("title", e["name"]).toString()},
                                          {"season", e["season"].toInt()}, {"episode", e.value("episode", e["number"]).toInt()},
                                          {"thumbnail", e["thumbnail"].toString()}});
            }
            o["videos"] = videos;
            // The synopsis in the chosen language when the add-on's is not
            // (as on the box); never keep the page waiting long for it.
            auto sent = std::make_shared<bool>(false);
            auto send = [this, sock, o, sent](const QString &text) mutable {
                if (*sent || !sock)
                    return;
                *sent = true;
                if (!text.isEmpty())
                    o["description"] = text;
                replyJson(sock, o);
            };
            QTimer::singleShot(4000, this, [send]() mutable { send(QString()); });
            m_addons->tmdb()->describe(meta.value("type").toString(), meta.value("id").toString(),
                                       o["description"].toString(), std::function<void(QString)>(send));
        }));
        return true;
    }
    if (r.path == "/api/streams") {
        auto groups = std::make_shared<QJsonArray>();
        auto replied = std::make_shared<bool>(false);
        auto finish = [this, sock, groups, replied] {
            if (*replied || !sock)
                return;
            *replied = true;
            replyJson(sock, *groups);
        };
        m_addons->loadStreams(QString::fromUtf8(r.query.value("type")), QString::fromUtf8(r.query.value("id")),
                              [this, groups, trusted](QVariantMap g) {
            QJsonArray streams;
            for (const QVariant &v : g["streams"].toList()) {
                QVariantMap st = v.toMap();
                QJsonObject o = QJsonObject::fromVariantMap(st);
                if (!trusted) {
                    // An add-on's link may have an account or a key in it:
                    // the page gets a number that only this app understands.
                    const QString ticket = m_engine->ticket(st["url"].toString(), st["headers"].toStringList());
                    o = QJsonObject{{"name", o["name"]}, {"title", o["title"]}, {"kind", o["kind"]}, {"url", ticket},
                                    {"lanUrl", m_engine->ticketUrl(ticket)}};
                    streams.append(o);
                    continue;
                }
                if (m_sources)
                    o["rate"] = QJsonObject::fromVariantMap(m_sources->rate(st["addonName"].toString(), st["key"].toString()));
                o["lanUrl"] = m_engine->lanUrl(st["url"].toString(), st["headers"].toStringList());
                streams.append(o);
            }
            groups->append(QJsonObject{{"addonName", g["addonName"].toString()}, {"streams", streams}, {"held", g["held"].toInt()}});
        }, finish);
        QTimer::singleShot(20000, this, finish); // slow add-ons do not hold the page
        return true;
    }
    if (r.path == "/api/subtitles") {
        m_addons->loadSubtitles(QString::fromUtf8(r.query.value("type")), QString::fromUtf8(r.query.value("id")),
                                std::function<void(QVariantList)>([this, sock, trusted](QVariantList subs) {
            if (!sock)
                return;
            // Preferred languages first (PT-PT before PT-BR).
            QStringList prefs = m_settings->value("subLang").toString().split(QLatin1Char(','));
            prefs += m_settings->value("subLang2").toString().split(QLatin1Char(','));
            auto rank = [&prefs](const QVariant &v) {
                const qsizetype i = prefs.indexOf(v.toMap()["lang"].toString());
                return i < 0 ? 99 : int(i);
            };
            std::stable_sort(subs.begin(), subs.end(), [&](const QVariant &a, const QVariant &b) { return rank(a) < rank(b); });
            QJsonArray out;
            for (const QVariant &v : subs.mid(0, 40)) {
                QJsonObject o = QJsonObject::fromVariantMap(v.toMap());
                if (trusted)
                    m_engine->allow(o["url"].toString());
                else
                    o["url"] = m_engine->ticket(o["url"].toString());
                out.append(o);
            }
            replyJson(sock, out);
        }));
        return true;
    }
    return false;
}

bool RemoteServer::handleCast(QTcpSocket *s, const Request &r, const QJsonObject &body)
{
    QPointer<QTcpSocket> sock(s);
    auto done = [this, sock](bool ok, QString msg) {
        if (sock)
            replyJson(sock, QJsonObject{{"ok", ok}, {"message", msg}});
    };
    if (r.path == "/api/library") {
        // What is being watched and the favourites, as on the box.
        QJsonArray cont, favs;
        if (m_library) {
            for (const QVariant &v : m_library->continueWatching()) {
                const QVariantMap m = v.toMap();
                QJsonObject o = slimItem(m);
                for (const char *k : {"videoId", "videoTitle", "position", "duration"})
                    o.insert(k, QJsonValue::fromVariant(m.value(k)));
                cont.append(o);
            }
            for (const QVariant &v : m_library->favorites())
                favs.append(slimItem(v.toMap()));
        }
        replyJson(s, QJsonObject{{"continue", cont}, {"favorites", favs}});
        return true;
    }
    if (r.path == "/api/box/status") {
        QJsonObject st = QJsonObject::fromVariantMap(Playback::info());
        // The newest alert (a new episode): the phone shows it once.
        if (m_library && m_settings->value("alertPhone").toBool() && m_settings->value("alertEpisodes").toBool()) {
            QVariantList inbox;
            for (const QVariant &v : m_library->alertsData().value("inbox").toList()) {
                if (v.toMap().value("kind") == QLatin1String("episode"))
                    inbox.append(v);
            }
            if (!inbox.isEmpty()) {
                const QVariantMap a = inbox.first().toMap();
                const QString text = QStringLiteral("Episódio novo: %1 · T%2 E%3").arg(a.value("name").toString(), a.value("season").toString(),
                                                                                       a.value("episode").toString());
                st["alert"] = QJsonObject{{"at", a.value("at").toDouble()}, {"text", text}};
            }
        }
        replyJson(s, st);
        return true;
    }
    if (r.path == "/api/box/control") {
        Playback::instance()->requestControl(body["action"].toString(), body["value"].toDouble());
        reply(s, 200, R"({"ok":true})");
        return true;
    }
    if (r.path == "/api/play") {
        const QString target = body["target"].toString();
        const QJsonObject st = body["stream"].toObject();
        const QJsonObject meta = body["meta"].toObject();
        QStringList headers;
        for (const QJsonValue &v : st["headers"].toArray())
            headers << v.toString();
        const QString url = st["url"].toString();
        if (url.isEmpty() && target == QLatin1String("box") && body["auto"].toBool()) {
            // "Ver": the box finds the best source itself (and the next one
            // if it fails), as when OK is pressed on the TV.
            const QString vt = body["videoTitle"].toString();
            emit playRequested(QVariantMap{{"auto", true}, {"meta", meta.toVariantMap()},
                                           {"videoId", body["videoId"].toString(meta["id"].toString())},
                                           {"videoTitle", vt}, {"title", meta["name"].toString()},
                                           {"subtitle", vt != meta["name"].toString() ? vt : QString()}});
            done(true, QString());
            return true;
        }
        if (url.isEmpty()) {
            done(false, QStringLiteral("sem link"));
            return true;
        }
        if (target == QLatin1String("box")) {
            emit playRequested(QVariantMap{{"url", url}, {"headers", headers}, {"title", meta["name"].toString()},
                                           {"subtitle", body["videoTitle"].toString()},
                                           {"meta", meta.toVariantMap()}, {"videoId", body["videoId"].toString()},
                                           {"videoTitle", body["videoTitle"].toString()}});
            done(true, QString());
            return true;
        }
        if (SystemControl::sendsToTv())
            playOn(target, body, done);
        else
            done(false, QStringLiteral("destino desconhecido"));
        return true;
    }
    return false;
}

// To a TV: the page in its browser ("web:<id>") or its own player ("dlna:<id>").
void RemoteServer::playOn(const QString &target, const QJsonObject &body, std::function<void(bool, QString)> done)
{
    QJsonObject st = body["stream"].toObject();
    const QString url = st["url"].toString();
    QStringList headers;
    for (const QJsonValue &v : st["headers"].toArray())
        headers << v.toString();
    const QString sub = body["subtitle"].toObject()["url"].toString();
    m_engine->allow(sub);
    if (target.startsWith(QLatin1String("web:"))) {
        QJsonObject cmd = body;
        cmd["action"] = "play";
        st["lanUrl"] = m_engine->lanUrl(url, headers);
        cmd["stream"] = st;
        pushToReceiver(target.mid(4), cmd);
        done(m_receivers.contains(target.mid(4)), QString());
        return;
    }
    if (target.startsWith(QLatin1String("dlna:"))) {
        playOnDlna(target.mid(5), url, headers, body, std::move(done));
        return;
    }
    done(false, QStringLiteral("destino desconhecido"));
}

// A TV's own player. `way`: the film with the subtitles "inside"; the same,
// and told of them beside it too ("both"); or the film as it is, with them
// "beside" - also when it cannot be made any other way.
void RemoteServer::playOnDlna(const QString &device, const QString &url, const QStringList &headers, const QJsonObject &body,
                              std::function<void(bool, QString)> done)
{
    const int turn = ++m_sends[device];
    const QJsonObject sub = body["subtitle"].toObject();
    const QString subtitle = sub["url"].toString();
    const double delay = sub["delay"].toDouble(), speed = sub["speed"].toDouble(1);
    const QString way = body["way"].toString(QStringLiteral("inside"));
    Dlna::Film film;
    film.title = body["title"].toString(body["meta"].toObject()["name"].toString());
    film.restart = body["restart"].toBool();
    m_tvInside = false;

    const auto late = [this, device, turn] { return m_sends.value(device) != turn; };
    const QString name = body["stream"]["title"].toString() + QLatin1Char(' ') + url;
    const auto send = [=, this](const QVariantMap &known) {
        Dlna::Film f = film;
        f.length = known.value("duration").toDouble();
        f.about = known.value("label").toString();
        // (Through here even when the TV could go there itself: a film left
        // paused is cut by its server, and few TVs know how to go on.)
        const auto asItIs = [=, this](Dlna::Film f) {
            QString ending = known.value("ending").toString();
            if (ending.isEmpty())
                ending = endingGuess(name);
            if (ending == QLatin1String("m3u8")) {      // (a list of addresses: it must go there)
                m_engine->dropTvFiles();
                f.url = headers.isEmpty() ? Lan::reachable(url) : m_engine->lanUrl(url, headers);
                f.mime = QStringLiteral("application/vnd.apple.mpegurl");
            } else {
                const QByteArray mime = m_dlna->mimeFor(device, ending);
                f.url = m_engine->asIsTvFile(url, headers, mime, ending);
                f.mime = QString::fromLatin1(mime);
                m_engine->setTvSubtitles(subtitle, delay, speed, [] {});
                f.subtitles = m_engine->besideTvFile();
            }
            f.about += QStringLiteral(" · como está") + (f.subtitles.isEmpty() ? QString() : QStringLiteral(", legendas ao lado"));
            m_dlna->cast(device, f, done);
        };
        if (way == QLatin1String("beside") || body["plain"].toBool()) {
            asItIs(f);
            return;
        }
        const QStringList voices = m_settings->value("audioLang").toString().split(QLatin1Char(','), Qt::SkipEmptyParts);
        const QByteArray mime = m_dlna->mimeFor(device, QStringLiteral("mkv"));
        m_engine->makeTvFile(url, headers, voices, mime, [=, this](const QString &made) mutable {
            if (late())
                return done(false, QString());
            if (made.isEmpty())
                return asItIs(f);
            f.url = made;
            f.mime = QString::fromLatin1(mime);
            f.about += QStringLiteral(" · legendas dentro") + (way == QLatin1String("both") ? QStringLiteral(" e ao lado") : QString());
            m_tvInside = true;
            // (They are written as the TV reads: later is not too late.)
            const auto gone = std::make_shared<bool>(false);
            const auto go = [=, this]() mutable {
                if (*gone)
                    return;
                *gone = true;
                if (late())
                    return done(false, QString());
                if (way == QLatin1String("both"))
                    f.subtitles = m_engine->besideTvFile();
                m_dlna->cast(device, f, done);
            };
            QTimer::singleShot(6000, this, go);
            m_engine->setTvSubtitles(subtitle, delay, speed, go);
        });
    };
    if (body.contains(QLatin1String("film"))) {         // (looked at already)
        send(body["film"].toObject().toVariantMap());
        return;
    }
    const auto known = std::make_shared<bool>(false);
    const auto once = [=](const QVariantMap &looks) {
        if (*known)
            return;
        *known = true;
        if (late())
            done(false, QString());
        else
            send(looks);
    };
    QTimer::singleShot(8000, this, [once] { once({}); });
    m_engine->probe(this, m_engine->lanUrl(url, headers, true), {}, [once](const QByteArray &json) { once(filmLooks(json)); });
}

int RemoteServer::checkFilm(const QString &target, const QString &url, const QStringList &headers)
{
    const int id = ++m_checks;
    // (As the TV will ask for it.)
    const bool web = target.startsWith(QLatin1String("web:"));
    m_engine->probe(this, web ? url : m_engine->lanUrl(url, headers, true), web ? headers : QStringList(), [this, id](const QByteArray &json) {
        emit filmChecked(id, filmLooks(json));
    });
    return id;
}

// ---------------------------------------------------------------- this device sends to a TV

QString RemoteServer::tvAddress() const
{
    return running() ? QStringLiteral("%1:%2").arg(Lan::address()).arg(m_server->serverPort()) : QString();
}

void RemoteServer::updateTvs()
{
    QVariantList out;
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    for (auto it = m_receivers.cbegin(); it != m_receivers.cend(); ++it)
        if (now - it->lastSeen < 40000)
            out.append(QVariantMap{{"id", QString(QStringLiteral("web:") + it.key())},
                                   {"name", it->name.isEmpty() ? QStringLiteral("TV") : it->name}, {"kind", "web"}});
    for (const QVariant &v : m_dlna->devices()) {
        const QVariantMap d = v.toMap();
        out.append(QVariantMap{{"id", QString(QStringLiteral("dlna:") + d["id"].toString())}, {"name", d["name"]}, {"kind", "dlna"}});
    }
    if (out == m_tvs)
        return;
    m_tvs = out;
    emit tvsChanged();
}

void RemoteServer::findTvs()
{
    m_dlna->discover();
    updateTvs();
    emit tvsChanged();      // (the address, too: the Wi-Fi may have changed)
}

void RemoteServer::setTvState(const QVariantMap &state)
{
    m_tvState = state;
    emit tvStateChanged();
}

void RemoteServer::sendToTv(const QString &target, const QVariantMap &what)
{
    m_tv = target;
    m_tvState = {{"state", "LOADING"}};
    m_tvTimer->start();
    QJsonObject body = QJsonObject::fromVariantMap(what);
    body["app"] = true;
    // (Only what the page shows: a series' whole list of episodes is not.)
    body["meta"] = slimItem(what.value("meta").toMap());
    body["stream"] = QJsonObject{{"url", body["url"]}, {"headers", body["headers"]}, {"title", body["sourceTitle"]}};
    body.remove("url");
    body.remove("headers");
    Background::keep(true, what.value("title").toString());
    const int turn = ++m_tvTurn;
    playOn(target, body, [this, target, turn](bool ok, const QString &message) {
        if (m_tv == target && m_tvTurn == turn)
            emit tvAnswered(ok, message);
    });
}

void RemoteServer::tvControl(const QString &action, const QVariant &given)
{
    // (A list or an object from QML arrives as a JS value.)
    const QVariant value = given.metaType() == QMetaType::fromType<QJSValue>() ? given.value<QJSValue>().toVariant() : given;
    if (m_tv.startsWith(QLatin1String("web:"))) {
        if (action == QLatin1String("subs"))
            for (const QVariant &v : value.toMap().value("list").toList())
                m_engine->allow(v.toMap().value("url").toString());
        pushToReceiver(m_tv.mid(4), QJsonObject{{"action", action}, {"value", QJsonValue::fromVariant(value)}});
    } else if (m_tv.startsWith(QLatin1String("dlna:"))) {
        if (action != QLatin1String("sub")) {
            m_dlna->control(m_tv.mid(5), action, value.toDouble(), [](bool, QString) {});
            return;
        }
        // Other subtitles, or the same at another time. The TV has the next
        // seconds of the film already: told to go to where it is, it reads
        // them again.
        const QVariantMap sub = value.toMap();
        const QString url = sub.value("url").toString();
        m_engine->setTvSubtitles(url, sub.value("delay").toDouble(), sub.value("speed", 1).toDouble(), [this, target = m_tv] {
            if (m_tv != target)
                return;
            m_dlna->position(target.mid(5), [this, target](double pos, double, const QString &state) {
                if (m_tv == target && state == QLatin1String("PLAYING"))
                    m_dlna->control(target.mid(5), QStringLiteral("seek"), pos, [](bool, QString) {});
            });
        });
    }
}

void RemoteServer::leaveTv(bool stop)
{
    if (stop && !m_tv.isEmpty())
        tvControl(QStringLiteral("stop"));
    m_sends[m_tv.mid(5)]++;
    m_tv.clear();
    m_tvTimer->stop();
    m_engine->dropTvFiles();
    Background::keep(false, QString());
}

void RemoteServer::sendKey(const QByteArray &name)
{
    static const QHash<QByteArray, int> keys{
        {"up", Qt::Key_Up}, {"down", Qt::Key_Down}, {"left", Qt::Key_Left}, {"right", Qt::Key_Right},
        {"ok", Qt::Key_Return}, {"back", Qt::Key_Escape}, {"home", Qt::Key_HomePage},
        {"menu", Qt::Key_Menu}, {"playpause", Qt::Key_MediaTogglePlayPause},
        {"rew", Qt::Key_MediaPrevious}, {"ff", Qt::Key_MediaNext},
        {"volup", Qt::Key_VolumeUp}, {"voldown", Qt::Key_VolumeDown}, {"mute", Qt::Key_VolumeMute},
        {"chup", Qt::Key_PageUp}, {"chdown", Qt::Key_PageDown}, {"backspace", Qt::Key_Backspace},
        {"search", Qt::Key_Search}, {"info", Qt::Key_Info},
    };
    auto it = keys.constFind(name);
    if (it == keys.constEnd())
        return;
    QWindow *w = QGuiApplication::focusWindow();
    if (!w && !QGuiApplication::topLevelWindows().isEmpty())
        w = QGuiApplication::topLevelWindows().first();
    if (!w)
        return;
    QGuiApplication::postEvent(w, new QKeyEvent(QEvent::KeyPress, *it, Qt::NoModifier));
    QGuiApplication::postEvent(w, new QKeyEvent(QEvent::KeyRelease, *it, Qt::NoModifier));
}

void RemoteServer::sendText(const QString &text)
{
    QWindow *w = QGuiApplication::focusWindow();
    if (!w && !QGuiApplication::topLevelWindows().isEmpty())
        w = QGuiApplication::topLevelWindows().first();
    if (!w)
        return;
    for (const QChar c : text) {
        QGuiApplication::postEvent(w, new QKeyEvent(QEvent::KeyPress, 0, Qt::NoModifier, QString(c)));
        QGuiApplication::postEvent(w, new QKeyEvent(QEvent::KeyRelease, 0, Qt::NoModifier, QString(c)));
    }
}

bool RemoteServer::handleShare(QTcpSocket *sock, const Request &r)
{
    if (!m_share)
        return false;
    QPointer<QTcpSocket> s(sock);
    if (r.method == "GET" && r.path.startsWith("/share/")) {
        QFile f(QStringLiteral(":/PrivaTV/web/share.html"));
        f.open(QIODevice::ReadOnly);
        reply(sock, 200, f.readAll(), "text/html; charset=utf-8");
        return true;
    }
    if (r.path.startsWith("/api/share/")) {
        QList<QByteArray> parts = r.path.mid(11).split('/');
        const QString token = QString::fromUtf8(parts.value(0));
        const QHostAddress who = sock->peerAddress();
        if (m_codeTries.wait(who) || !m_share->validToken(token)) {
            if (!m_codeTries.wait(who))
                m_codeTries.wrong(who, token.toUtf8());
            replyJson(sock, QJsonObject{{"ok", false}, {"error", "expired"}});
            return true;
        }
        if (parts.value(1) == "send" && r.method == "POST") {
            const QString url = QJsonDocument::fromJson(r.body).object()["url"].toString();
            m_share->send(token, url, [this, s](bool ok) { if (s) replyJson(s, QJsonObject{{"ok", ok}}); });
            return true;
        }
        // Another JIMMY where this code was typed.
        if (parts.value(1) == "kit") {
            replyJson(sock, QJsonObject{{"ok", true}, {"from", m_share->deviceName()}, {"kit", m_share->kit()}});
            return true;
        }
        QStringList skipped;
        m_share->shareable(&skipped);
        const QJsonObject kit = m_share->kit();
        const QString from = m_share->deviceName();
        m_share->discover([this, s, kit, skipped, from](QJsonArray devices) {
            if (s)
                replyJson(s, QJsonObject{{"ok", true}, {"from", from}, {"addons", kit["addons"].toArray()},
                                         {"settings", kit.contains("settings")},
                                         {"favorites", kit["favorites"].toArray().size()},
                                         {"picks", kit["picks"].toArray().size()},
                                         {"skipped", QJsonArray::fromStringList(skipped)}, {"devices", devices}});
        });
        return true;
    }
    if (r.path == "/api/addon/offer" && r.method == "POST") {
        const QJsonObject o = QJsonDocument::fromJson(r.body).object();
        // (Not one question on the TV after the other.)
        const qint64 now = QDateTime::currentMSecsSinceEpoch();
        const bool ok = now - m_lastOffer > 10000 && m_share->receiveOffer(o["from"].toString(), o);
        if (ok)
            m_lastOffer = now;
        replyJson(sock, QJsonObject{{"ok", ok}});
        return true;
    }
    return false;
}
