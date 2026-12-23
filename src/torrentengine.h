#pragma once
#include <QHash>
#include <QObject>
#include <QSet>
#include <QStringList>
#include <QVariantMap>
#include <memory>

#include <libtorrent/torrent_handle.hpp>

namespace libtorrent { class session; }
class QNetworkAccessManager;
class QTcpServer;
class QTcpSocket;
class Settings;

// Built-in streaming server: plays torrents from add-ons while they
// download, so no external server is needed.
//
// It speaks the same URLs as Stremio's streaming server
// (http://<box>:11470/<infoHash>/<fileIdx>), supports byte ranges (seeking)
// and only downloads the part of the file being watched plus a window ahead,
// so it works on a box with little storage. Downloads are deleted a couple
// of minutes after playback stops.
//
// It also proxies plain http(s) links (/proxy) so smart TVs that cannot do
// HTTPS or custom headers can still play them (DLNA casting).
class TorrentEngine : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool running READ running NOTIFY runningChanged)

public:
    TorrentEngine(Settings *settings, QObject *parent = nullptr);
    ~TorrentEngine() override;

    bool running() const;
    quint16 port() const;

    // A URL other devices on the network can play: torrent URLs get the
    // box's address; other links go through the proxy (with their headers).
    QString lanUrl(const QString &url, const QStringList &headers = {});
    // An address the TVs and phones may ask this box to fetch for them.
    void allow(const QString &url);

    // Peers, speed and progress for the player's loading screen.
    Q_INVOKABLE QVariantMap stats(const QString &url) const;
    // Start a source before it is played (the best one on a movie's page):
    // get its metadata and the first and last megabytes, so OK starts fast.
    // Forgotten after a couple of minutes if it is not played.
    Q_INVOKABLE void warm(const QString &url);
    // The next episode, while the current one ends: warmed like above but
    // kept for a couple of minutes even during playback.
    Q_INVOKABLE void warmNext(const QString &url);
    // The second best source, while the first takes long to start: if that
    // one gives up, this one is ready. dropSpare() once a film is playing.
    Q_INVOKABLE void warmSpare(const QString &url);
    Q_INVOKABLE void dropSpare();

    // Used by the streaming connections.
    struct Torrent {
        libtorrent::torrent_handle handle;
        int streams = 0;
        qint64 lastUse = 0;
        qint64 keepUntil = 0;       // not dropped before this (next episode)
        bool prioritised = false;
    };
    std::shared_ptr<Torrent> torrent(const QString &infoHash, const QStringList &trackers,
                                     const QStringList &peers = {});
    void release(const QString &infoHash);
    QNetworkAccessManager *nam() const { return m_nam; }
    QByteArray token() const { return m_token; }

signals:
    void runningChanged();

public:
    // A hot box: fewer peer connections (less CPU), until it cools down.
    void setHot(bool hot) { if (hot != m_hot) { m_hot = hot; applyPlaybackLimits(); } }

private:
    bool m_hot = false;
    void applyPlaybackLimits();
    void onConnection(QTcpSocket *s);
    void ensureSession();
    void housekeeping();

    Settings *m_settings;
    QTcpServer *m_server = nullptr;
    QNetworkAccessManager *m_nam = nullptr;
    std::unique_ptr<libtorrent::session> m_session;
    QHash<QString, std::shared_ptr<Torrent>> m_torrents;
    QString m_dir;
    QByteArray m_token;
    QString m_spare;
    QSet<QString> m_given;      // see allow()
};
