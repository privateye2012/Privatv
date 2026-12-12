#include "remoteserver.h"
#include "addonmanager.h"
#include "iptv.h"
#include "settings.h"

#include <QFile>
#include <QGuiApplication>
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

RemoteServer::RemoteServer(Settings *settings, AddonManager *addons, Iptv *iptv, QObject *parent)
    : QObject(parent), m_settings(settings), m_addons(addons), m_iptv(iptv)
{
    connect(settings, &Settings::valueChanged, this, [this](const QString &key) {
        if (key == QLatin1String("remoteEnabled") || key == QLatin1String("remotePort"))
            restart();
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
        if (!m_server->listen(QHostAddress::AnyIPv4, port)) {
            qWarning("PrivaTV: phone remote could not listen on port %u: %s", port,
                     qPrintable(m_server->errorString()));
        }
        connect(m_server, &QTcpServer::newConnection, this, [this] {
            while (QTcpSocket *s = m_server->nextPendingConnection()) {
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
    if (buf.size() - headerEnd - 4 < len) {
        s->setProperty("buf", buf); // wait for the rest of the body
        return;
    }
    r.body = buf.mid(headerEnd + 4, len);
    s->setProperty("buf", QByteArray());
    handle(s, r);
}

void RemoteServer::reply(QTcpSocket *s, int status, const QByteArray &body, const QByteArray &type)
{
    const char *text = status == 200 ? "OK" : status == 403 ? "Forbidden" : status == 404 ? "Not Found" : "Bad Request";
    QByteArray out = "HTTP/1.1 " + QByteArray::number(status) + ' ' + text + "\r\n"
                     "Content-Type: " + type + "\r\n"
                     "Content-Length: " + QByteArray::number(body.size()) + "\r\n"
                     "Cache-Control: no-store\r\n"
                     "Connection: close\r\n\r\n" + body;
    s->write(out);
    s->disconnectFromHost();
}

void RemoteServer::handle(QTcpSocket *s, const Request &r)
{
    if (r.method == "GET" && (r.path == "/" || r.path == "/index.html")) {
        QFile f(QStringLiteral(":/PrivaTV/web/remote.html"));
        f.open(QIODevice::ReadOnly);
        reply(s, 200, f.readAll(), "text/html; charset=utf-8");
        return;
    }
    if (!r.path.startsWith("/api/")) {
        reply(s, 404, "{}");
        return;
    }

    const QByteArray pin = r.headers.value("x-pin", r.query.value("pin"));
    if (pin != m_settings->value("remotePin").toString().toUtf8()) {
        reply(s, 403, R"({"error":"pin"})");
        return;
    }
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
                                      {"version", a["version"].toString()}, {"protected", a["protected"].toBool()}});
        }
        const QJsonObject o{
            {"m3uUrls", QJsonArray::fromStringList(m_settings->value("m3uUrls").toStringList())},
            {"epgUrl", m_settings->value("epgUrl").toString()},
            {"tmdbKey", m_settings->value("tmdbKey").toString()},
            {"streamingServer", m_settings->value("streamingServer").toString()},
            {"addons", addons},
        };
        reply(s, 200, QJsonDocument(o).toJson(QJsonDocument::Compact));
    } else if (r.path == "/api/config" && r.method == "POST") {
        bool reloadTv = false;
        for (const char *k : {"epgUrl", "tmdbKey", "streamingServer"}) {
            if (body.contains(k)) {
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
    } else if (r.path == "/api/addon/install") {
        QPointer<QTcpSocket> sock(s);
        m_addons->install(body["url"].toString(), [this, sock](bool ok, QString msg) {
            if (sock)
                reply(sock, 200, QJsonDocument(QJsonObject{{"ok", ok}, {"message", msg}}).toJson(QJsonDocument::Compact));
        });
    } else if (r.path == "/api/addon/remove") {
        m_addons->remove(body["url"].toString());
        reply(s, 200, R"({"ok":true})");
    } else {
        reply(s, 404, "{}");
    }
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
