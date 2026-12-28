#pragma once
#include <QHash>
#include <QMap>
#include <functional>
#include <QObject>
#include <QSet>
#include <QStringList>
#include <QThread>
#include <QVariantMap>
#include <memory>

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
    // (always: plain http ones too)
    QString lanUrl(const QString &url, const QStringList &headers = {}, bool always = false);
    // An address the TVs and phones may ask this box to fetch for them.
    void allow(const QString &url);
    // The same without saying which: "jimmy:<number>", which only the engine
    // knows how to open. For whoever has not typed the PIN (an add-on's links
    // may carry the person's own key).
    QString ticket(const QString &url, const QStringList &headers = {});
    // Where a TV's browser plays it from.
    QString ticketUrl(const QString &ticket) const;
    // The engine only takes the torrents the app itself asks for: anyone on
    // the Wi-Fi, or a web page, could otherwise make this device download and
    // share whatever they want. Each address carries this.
    static QString keyFor(const QByteArray &secret, const QString &infoHash);
    // What is in a film, as "ffprobe -print_format json" says it; "" when it
    // does not open.
    void probe(QObject *context, const QString &url, const QStringList &headers, std::function<void(QByteArray)> done);
    // For a TV's own player: the film with room for subtitles inside
    // (tvfile.h), and its address. "" when that cannot be made of it.
    void makeTvFile(const QString &url, const QStringList &headers, const QStringList &audioLangs, const QByteArray &mime,
                    std::function<void(QString)> done);
    // The film as it is, at an address any TV understands: with a name that
    // ends in what it is, and saying so.
    QString asIsTvFile(const QString &url, const QStringList &headers, const QByteArray &mime, const QString &ending);
    // What to write in it from now on ("": nothing).
    void setTvSubtitles(const QString &url, double delay, double speed, std::function<void()> done);
    // The same subtitles beside the film, for the TVs that look there: the
    // film's name, ending in .srt.
    QString besideTvFile();
    void dropTvFiles() { m_tvFiles.clear(); m_tvReads = {}; }
    // What the TV has read of the last film given to it.
    struct TvReads {
        qint64 first = 0, last = 0;     // when (0: not yet)
        qint64 bytes = 0;
        bool subtitles = false;         // the ones beside it
    };
    TvReads tvReads() const { return m_tvReads; }

    // Peers, speed and progress for the player's loading screen: as they
    // were the last time it was asked (nothing waits for libtorrent).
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

    QByteArray token() const { return m_token; }

signals:
    void runningChanged();

public:
    // A hot box: fewer peer connections (less CPU), until it cools down.
    void setHot(bool hot);

private:
    void onConnection(QTcpSocket *s);
    void handOver(QTcpSocket *s, std::function<void(QTcpSocket *)> then);

    Settings *m_settings;
    QTcpServer *m_server = nullptr;
    QNetworkAccessManager *m_nam = nullptr;
    class TorrentCore *m_core;  // the torrents, on their own thread
    QThread m_thread;
    QByteArray m_token;
    QString m_spare;
    QSet<QString> m_given;      // see allow()
    struct Ticket { QString url; QStringList headers; };
    QHash<QString, Ticket> m_tickets;
    QHash<QString, QString> m_ticketOf;
    bool on() const;            // the person said yes to torrents
    struct ForTv {
        std::shared_ptr<class TvFile> made;                 // or, as it is:
        QString url;
        QStringList headers;
        QByteArray mime;
        QString subtitle;
        bool beside = false;                                // the TV was told of them
        double delay = 0, speed = 1;
        QString address;
    };
    QString give(ForTv film, const QString &ending);
    QMap<int, ForTv> m_tvFiles;                             // the one on the TV and the one before
    TvReads m_tvReads;
    int m_tvFileLast = 0;
    qint64 m_tvFileUse = 0;
    int m_tvSubsTurn = 0;
};
