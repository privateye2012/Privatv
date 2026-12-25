#pragma once
#include <QHash>
#include <QObject>
#include <QTimer>
#include <QVariantMap>

// How each add-on's sources do on this very device: how often they start,
// how long they take, how often they stop to load. The automatic choice
// (Sources.js) puts the add-ons that work best here first, and leaves for
// last a source that did not start a moment ago.
//
// Kept in one small file on the device (never sent anywhere). Titles are not
// written in it: a source is only a short fingerprint.
class SourceStats : public QObject
{
    Q_OBJECT
public:
    explicit SourceStats(QObject *parent = nullptr);
    ~SourceStats() override;

    // {bonus: points for the add-on's record (-30..15), poor: it hardly ever
    // works, failed: this very source did not start in the last hours, slow:
    // it did, or would have, but too slowly}.
    Q_INVOKABLE QVariantMap rate(const QString &addon, const QString &key) const;
    // How long to wait for a direct link of this add-on before trying the
    // next source: about three times what it usually takes here (12-25 s,
    // 18 while not known).
    Q_INVOKABLE double patience(const QString &addon) const;

    // It started, after so many seconds.
    Q_INVOKABLE void started(const QString &addon, const QString &key, double secs);
    // It did not. Counted only when another one starts soon after: when
    // nothing works it is the internet, not the add-ons.
    Q_INVOKABLE void failed(const QString &addon, const QString &key);
    // Too slow for the film: it kept stopping to load. `mbps`: what it takes.
    Q_INVOKABLE void stalled(const QString &addon, const QString &key, double mbps);
    // Left before it started, because another was ready sooner.
    Q_INVOKABLE void late(const QString &addon, const QString &key);

    // Mbps that films arrive at here (0: not known yet), from the best
    // moments of the last ones. atLeast: it could be more (there was no
    // need for it to come any faster).
    Q_INVOKABLE double net() const { return m_net; }
    Q_INVOKABLE void arrived(double mbps, bool atLeast);

    // What each TV's own player takes (DLNA): makers do not say it, and it
    // is found out by sending. {way: how to give it films (see
    // RemoteServer::playOnDlna), bad: kinds of picture and sound that did
    // not open there, good: that did}.
    Q_INVOKABLE QVariantMap tv(const QString &id) const;
    // It played one. refused: not the first way it was given, which was
    // with the subtitles inside.
    Q_INVOKABLE void tvTook(const QString &id, bool inside, const QStringList &kinds, bool refused);
    Q_INVOKABLE void tvRefused(const QString &id, const QStringList &kinds);
    // The person's choice.
    Q_INVOKABLE void setTvWay(const QString &id, const QString &way);

private:
    struct Addon {
        double ok = 0, bad = 0, stalls = 0;     // recent ones weigh more
        double secs = 0;                        // usual time to start
    };
    struct Miss {
        QString addon, key;
        qint64 at = 0;
    };
    struct Tv {
        QString way;                            // chosen
        bool inside = false;                    // it took one with the subtitles inside
        qint64 notInside = 0;                   // when it did not
        QHash<QString, qint64> bad;             // kind -> when
        QStringList good;
    };
    void load();
    void save() const;
    static QString print(const QString &key);
    QHash<QString, Addon> m_addons;
    QHash<QString, qint64> m_failed, m_slow;    // fingerprint -> when
    double m_net = 0;
    QHash<QString, Tv> m_tvs;                   // by fingerprint
    QList<Miss> m_misses;                       // not counted yet
    QTimer m_save;
};
