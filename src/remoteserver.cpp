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
            if (m_tv == target && !state.isEmpty())
                setTvState({{"state", state}, {"position", pos}, {"duration", dur}, {"inside", m_tvInside}});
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

// A TV's own browser (or a console's), by what it says it is.
static bool isTvBrowser(const QByteArray &agent)
{
    const QByteArray a = agent.toLower();
    for (const char *k : {"vidaa", "smart-tv", "smarttv", "smart tv", "hbbtv", "web0s", "netcast", "bravia", "nettv",
                          "philipstv", "viera", "roku", "googletv", "android tv", "androidtv", "crkey"})
        if (a.contains(k))
            return true;
    if (a.contains("mobile"))
        return false;               // (some of these make phones too)
    for (const char *k : {"hisense", "tizen", "aquos", "toshiba", "sharp", "aftb", "aftm", "aftt", "afts", "playstation", "xbox"})
        if (a.contains(k))
            return true;
    return false;
}

void RemoteServer::handle(QTcpSocket *s, const Request &r)
{
    const bool front = r.path == "/" || r.path == "/index.html";
    if (r.method == "GET" && (front || r.path == "/tv" || r.path == "/remote")) {
        // Typing the address is enough on a TV: it gets the TV's page, and a
        // phone gets the remote. (Of a phone, nobody wants a remote.)
        const bool tv = r.path == "/tv" || (front && (SystemControl::touchScreen() || isTvBrowser(r.headers.value("user-agent"))));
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
    // Add-ons shared with a friend: the code in the link (or the TV's own
    // question before installing) stands in for the PIN.
    if (handleShare(s, r))
        return;
    // Browsing works without the PIN (the TV page has no keyboard to type
    // it comfortably); anything that changes the box needs it.
    if (handleOpen(s, r))
        return;
    if (!r.path.startsWith("/api/")) {
        reply(s, 404, "{}");
        return;
    }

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

QString mimeGuess(const QString &text)
{
    const QString t = text.toLower();
    if (t.contains(QLatin1String(".mp4")) || t.contains(QLatin1String("mp4")))
        return QStringLiteral("video/mp4");
    if (t.contains(QLatin1String(".avi")))
        return QStringLiteral("video/x-msvideo");
    if (t.contains(QLatin1String(".m3u8")))
        return QStringLiteral("application/vnd.apple.mpegurl");
    return QStringLiteral("video/x-matroska");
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

bool RemoteServer::handleOpen(QTcpSocket *s, const Request &r)
{
    QPointer<QTcpSocket> sock(s);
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
        }));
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
                              [this, groups](QVariantMap g) {
            QJsonArray streams;
            for (const QVariant &v : g["streams"].toList()) {
                QVariantMap st = v.toMap();
                QJsonObject o = QJsonObject::fromVariantMap(st);
                if (m_sources)
                    o["rate"] = QJsonObject::fromVariantMap(m_sources->rate(st["addonName"].toString(), st["key"].toString()));
                o["lanUrl"] = m_engine->lanUrl(st["url"].toString(), st["headers"].toStringList());
                streams.append(o);
            }
            groups->append(QJsonObject{{"addonName", g["addonName"].toString()}, {"streams", streams}});
        }, finish);
        QTimer::singleShot(20000, this, finish); // slow add-ons do not hold the page
        return true;
    }
    if (r.path == "/api/subtitles") {
        m_addons->loadSubtitles(QString::fromUtf8(r.query.value("type")), QString::fromUtf8(r.query.value("id")),
                                std::function<void(QVariantList)>([this, sock](QVariantList subs) {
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
                out.append(QJsonObject::fromVariantMap(v.toMap()));
                m_engine->allow(v.toMap().value("url").toString());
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
        // The newest alert (a new episode, a film in the quality wanted):
        // the phone shows it once.
        if (m_library && m_settings->value("alertPhone").toBool()) {
            QVariantList inbox;
            for (const QVariant &v : m_library->alertsData().value("inbox").toList()) {
                const bool quality = v.toMap().value("kind") == QLatin1String("quality");
                if (m_settings->value(quality ? "alertQuality" : "alertEpisodes").toBool())
                    inbox.append(v);
            }
            if (!inbox.isEmpty()) {
                const QVariantMap a = inbox.first().toMap();
                const QString text = a.value("kind") == QLatin1String("quality")
                    ? QStringLiteral("Já há %1: %2").arg(a.value("quality").toString(), a.value("name").toString())
                    : QStringLiteral("Episódio novo: %1 · T%2 E%3").arg(a.value("name").toString(), a.value("season").toString(),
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
    if (r.path == "/api/targets") {
        m_dlna->discover();
        // Give the TVs a moment to answer.
        QTimer::singleShot(r.query.value("wait") == "0" ? 0 : 2500, this, [this, sock] {
            if (!sock)
                return;
            QJsonArray out{QJsonObject{{"id", "box"}, {"name", QStringLiteral("Esta box (JIMMY)")}, {"kind", "box"}}};
            const qint64 now = QDateTime::currentMSecsSinceEpoch();
            for (auto it = m_receivers.cbegin(); it != m_receivers.cend(); ++it)
                if (now - it->lastSeen < 40000)
                    out.append(QJsonObject{{"id", QStringLiteral("web:") + it.key()},
                                           {"name", it->name.isEmpty() ? QStringLiteral("TV (browser)") : it->name},
                                           {"kind", "web"}});
            for (const QVariant &v : m_dlna->devices()) {
                const QVariantMap d = v.toMap();
                out.append(QJsonObject{{"id", QStringLiteral("dlna:") + d["id"].toString()},
                                       {"name", d["name"].toString()}, {"model", d["model"].toString()}, {"kind", "dlna"}});
            }
            replyJson(sock, out);
        });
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
        playOn(target, body, done);
        return true;
    }
    if (r.path == "/api/cast/control") {
        const QString target = body["target"].toString();
        if (target.startsWith(QLatin1String("web:"))) {
            pushToReceiver(target.mid(4), QJsonObject{{"action", body["action"]}, {"value", body["value"]}});
            done(true, QString());
            return true;
        }
        m_dlna->control(target.mid(5), body["action"].toString(), body["value"].toDouble(), done);
        return true;
    }
    if (r.path == "/api/cast/status" && r.query.value("target").startsWith("web:")) {
        const QJsonObject st = m_receivers.value(QString::fromUtf8(r.query.value("target").mid(4))).status;
        replyJson(s, QJsonObject{{"position", st["position"]}, {"duration", st["duration"]}, {"state", st["state"]}});
        return true;
    }
    if (r.path == "/api/cast/status") {
        m_dlna->position(QString::fromUtf8(r.query.value("target")).mid(5), [sock, this](double pos, double dur, QString state) {
            if (sock)
                replyJson(sock, QJsonObject{{"position", pos}, {"duration", dur}, {"state", state}});
        });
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

// What "ffprobe" says of a film: how long it is, in seconds; -1 when there
// is no picture in it (or it did not open).
static double filmLength(const QByteArray &json)
{
    const QJsonObject o = QJsonDocument::fromJson(json).object();
    for (const QJsonValue &v : o["streams"].toArray())
        if (v["codec_type"].toString() == QLatin1String("video"))
            return qMax(0.0, o["format"]["duration"].toString().toDouble());
    return -1;
}

// A TV's own player. It is given the film with the subtitles inside, or the
// film as it is ("plain") when that cannot be made of it.
void RemoteServer::playOnDlna(const QString &device, const QString &url, const QStringList &headers, const QJsonObject &body,
                              std::function<void(bool, QString)> done)
{
    const int turn = ++m_sends[device];
    const QJsonObject sub = body["subtitle"].toObject();
    const QString subtitle = sub["url"].toString();
    const double delay = sub["delay"].toDouble(), speed = sub["speed"].toDouble(1);
    Dlna::Film film;
    film.title = body["title"].toString(body["meta"].toObject()["name"].toString());
    film.length = body["duration"].toDouble();
    film.restart = body["restart"].toBool();
    m_tvInside = false;

    const auto late = [this, device, turn] { return m_sends.value(device) != turn; };
    // (Through here even when the TV could go there itself: a film left
    // paused is cut by its server, and few TVs know how to go on.)
    const QString lan = m_engine->lanUrl(url, headers, true);
    const QString mime = mimeGuess(body["stream"]["title"].toString() + QLatin1Char(' ') + url);
    const auto plain = [=](Dlna::Film f) {
        f.url = lan;
        f.mime = mime;
        if (!subtitle.isEmpty()) {
            QUrlQuery q;
            q.addQueryItem("u", QString::fromUtf8(QUrl::toPercentEncoding(subtitle)));
            q.addQueryItem("fmt", "srt");
            if (delay != 0)
                q.addQueryItem("shift", QString::number(-delay, 'f', 2));
            q.addQueryItem("t", QString::fromLatin1(m_engine->token()));
            f.subtitles = QStringLiteral("http://%1:%2/sub?%3").arg(Lan::address()).arg(m_engine->port())
                              .arg(q.toString(QUrl::FullyEncoded));
            // Samsung reads the subtitle from a header on the video.
            if (QUrl(lan).port() == m_engine->port())
                f.url += (lan.contains(QLatin1Char('?')) ? QStringLiteral("&sub=") : QStringLiteral("?sub="))
                         + QString::fromUtf8(QUrl::toPercentEncoding(f.subtitles));
        }
        m_dlna->cast(device, f, done);
    };
    const auto send = [=, this](double length) {
        Dlna::Film f = film;
        f.length = qMax(0.0, length);
        if (body["plain"].toBool()) {
            plain(f);
            return;
        }
        const QStringList voices = m_settings->value("audioLang").toString().split(QLatin1Char(','), Qt::SkipEmptyParts);
        m_engine->makeTvFile(url, headers, voices, [=, this](const QString &made) mutable {
            if (late())
                return done(false, QString());
            if (made.isEmpty())
                return plain(f);
            f.url = made;
            f.mime = QStringLiteral("video/x-matroska");
            m_tvInside = true;
            // (They are written as the TV reads: later is not too late.)
            const auto gone = std::make_shared<bool>(false);
            const auto go = [=, this] {
                if (*gone)
                    return;
                *gone = true;
                if (late())
                    done(false, QString());
                else
                    m_dlna->cast(device, f, done);
            };
            QTimer::singleShot(6000, this, go);
            m_engine->setTvSubtitles(subtitle, delay, speed, go);
        });
    };
    if (film.length > 0 || body.contains(QLatin1String("duration"))) {
        send(film.length);
        return;
    }
    const auto known = std::make_shared<bool>(false);
    const auto once = [=](double length) {
        if (*known)
            return;
        *known = true;
        if (late())
            done(false, QString());
        else
            send(length);
    };
    QTimer::singleShot(8000, this, [once] { once(0); });
    m_engine->probe(this, lan, {}, [once](const QByteArray &json) { once(filmLength(json)); });
}

int RemoteServer::checkFilm(const QString &target, const QString &url, const QStringList &headers)
{
    const int id = ++m_checks;
    // (As the TV will ask for it.)
    const bool web = target.startsWith(QLatin1String("web:"));
    m_engine->probe(this, web ? url : m_engine->lanUrl(url, headers, true), web ? headers : QStringList(), [this, id](const QByteArray &json) {
        const double length = filmLength(json);
        emit filmChecked(id, {{"ok", length >= 0}, {"duration", qMax(0.0, length)}});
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
