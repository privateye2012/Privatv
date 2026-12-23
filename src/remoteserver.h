#pragma once
#include "netguard.h"
#include <QObject>
#include <QHash>
#include <QJsonObject>
#include <QPointer>
#include <QTcpSocket>
#include <QStringList>
#include <QVariantMap>

class QTcpServer;
class QTcpSocket;
class AddonManager;
class Dlna;
class Iptv;
class Settings;
class TorrentEngine;

// Phone remote. Serves a small web page on the local network: open
// http://<box-ip>:8080 on the phone and you get a TV-style remote (arrows,
// OK, back, play/pause, volume, typing) plus a page to paste add-on URLs,
// M3U playlists and the TMDB key, which is much easier than typing them
// with a remote. Every request needs the PIN shown on the TV.
class RemoteServer : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QStringList addresses READ addresses NOTIFY stateChanged)
    Q_PROPERTY(bool running READ running NOTIFY stateChanged)

public:
    RemoteServer(Settings *settings, AddonManager *addons, Iptv *iptv, TorrentEngine *engine, Dlna *dlna,
                 QObject *parent = nullptr);

    void setAi(class AiAssistant *ai) { m_ai = ai; }
    void setAccounts(class Accounts *accounts) { m_accounts = accounts; }
    void setShare(class AddonShare *share) { m_share = share; }
    void setSources(class SourceStats *sources) { m_sources = sources; }
    void setLibrary(class Library *library) { m_library = library; }
    QStringList addresses() const;
    bool running() const;

    Q_INVOKABLE void restart();

signals:
    void stateChanged();
    void connected();
    // The phone asked to play something on this box.
    void playRequested(const QVariantMap &params);

private:
    struct Request {
        QByteArray method, path, body;
        QHash<QByteArray, QByteArray> query, headers;
    };
    void onReadyRead(QTcpSocket *s);
    void handle(QTcpSocket *s, const Request &r);
    void reply(QTcpSocket *s, int status, const QByteArray &body,
               const QByteArray &type = "application/json; charset=utf-8");
    void sendKey(const QByteArray &name);
    void sendText(const QString &text);
    bool handleOpen(QTcpSocket *s, const Request &r);
    bool handleCast(QTcpSocket *s, const Request &r, const QJsonObject &body);
    void replyJson(QTcpSocket *s, const QJsonValue &v);
    void pushToReceiver(const QString &id, const QJsonObject &cmd);

    // TV browsers that opened /tv and wait for something to play (like a
    // Chromecast): they long-poll for commands sent from the phone.
    struct Receiver {
        QString name;
        qint64 lastSeen = 0;
        QList<QJsonObject> queue;
        QPointer<QTcpSocket> waiting;
        QJsonObject status;
    };
    QHash<QString, Receiver> m_receivers;

    Settings *m_settings;
    AddonManager *m_addons;
    Iptv *m_iptv;
    TorrentEngine *m_engine;
    Dlna *m_dlna;
    class AiAssistant *m_ai = nullptr;
    class Accounts *m_accounts = nullptr;
    class AddonShare *m_share = nullptr;
    class Library *m_library = nullptr;
    class SourceStats *m_sources = nullptr;
    bool handleShare(QTcpSocket *s, const Request &r);
    QTcpServer *m_server = nullptr;
    NetGuard::Tries m_tries;          // wrong PINs, by phone
    NetGuard::Tries m_codeTries;      // wrong share codes
    qint64 m_lastOffer = 0;
};
