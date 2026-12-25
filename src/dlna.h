#pragma once
#include <QHash>
#include <QObject>
#include <QVariantList>
#include <functional>

class QNetworkAccessManager;
class QUdpSocket;

// Sends videos to smart TVs on the network that have no PrivaTV app
// (Hisense VIDAA, Samsung, LG, Sony, Philips, Android TV...). Almost every
// smart TV has a built-in DLNA/UPnP "media renderer": we find it with SSDP
// and tell it which URL to play; the TV's own player does the decoding, so
// 4K/HDR files play at full quality.
class Dlna : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList devices READ devices NOTIFY devicesChanged)

public:
    explicit Dlna(QObject *parent = nullptr);

    QVariantList devices() const; // [{id, name, model}]
    Q_INVOKABLE void discover();

    struct Film {
        QString url, title, mime, subtitles;
        double length = 0;          // seconds, if known: many TVs never find out
        QString about;              // what is in it, for the log
        bool restart = false;       // closing the TV's player first
    };
    // One film after another goes into the player the TV has open: closing it
    // each time makes some (Hisense) ask for permission again.
    void cast(const QString &id, const Film &film, std::function<void(bool, QString)> done);
    // action: play, pause, stop, seek (value = seconds)
    void control(const QString &id, const QString &action, double value, std::function<void(bool, QString)> done);
    // state: as UPnP says it; "ERROR" when the TV could not play it, whether
    // it says so or only closes it without having moved; "OLD" while it still
    // shows the film before; "" when there is nothing to say.
    // What the TV itself calls a kind of file (mkv, mp4, avi, ts), when it
    // says which ones it plays.
    QByteArray mimeFor(const QString &id, const QString &ending) const;
    void position(const QString &id, std::function<void(double pos, double dur, QString state)> done);

signals:
    void devicesChanged();

private:
    struct Device {
        QString id, name, model, location, avTransport, renderingControl;
        QString plays;              // the kinds of files, as it says them
    };
    struct Now {
        double pos = 0, dur = 0;
        QString state, status, uri;
    };
    struct Sent {                   // to each TV
        Film film;
        QString before;             // the address of the one it had
        double beforeAt = -1;       // where that one was, and when
        qint64 when = 0;
        int turn = 0;
        bool opening = false;       // it has not taken the new one yet
        qint64 given = 0;           // when it took it
        bool opened = false, moved = false;
        qint64 closed = 0;          // since when it says that it is stopped
    };
    void onDatagrams();
    void ask(const QString &controlUrl, std::function<void(Now)> done);
    void load(const QString &id, int turn, bool swap, std::function<void(bool, QString)> done);
    void describe(const QString &location, const QString &usn, int again = 3);
    void soap(const QString &controlUrl, const QString &service, const QString &action, const QString &args,
              std::function<void(bool, QString)> done, int timeoutMs = 8000);

    QNetworkAccessManager *m_nam;
    QUdpSocket *m_udp;
    QHash<QString, Device> m_devices;
    QHash<QString, Sent> m_sent;
    QHash<QString, qint64> m_seen; // location -> last description fetch
};
