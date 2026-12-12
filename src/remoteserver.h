#pragma once
#include <QObject>
#include <QHash>
#include <QStringList>

class QTcpServer;
class QTcpSocket;
class AddonManager;
class Iptv;
class Settings;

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
    RemoteServer(Settings *settings, AddonManager *addons, Iptv *iptv, QObject *parent = nullptr);

    QStringList addresses() const;
    bool running() const;

    Q_INVOKABLE void restart();

signals:
    void stateChanged();
    void connected();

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

    Settings *m_settings;
    AddonManager *m_addons;
    Iptv *m_iptv;
    QTcpServer *m_server = nullptr;
};
