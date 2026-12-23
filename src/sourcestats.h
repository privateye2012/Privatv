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
    // works, failed: this very source did not start in the last hours}.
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
    // Too slow for the film: it kept stopping to load.
    Q_INVOKABLE void stalled(const QString &addon, const QString &key);

private:
    struct Addon {
        double ok = 0, bad = 0, stalls = 0;     // recent ones weigh more
        double secs = 0;                        // usual time to start
    };
    struct Miss {
        QString addon, key;
        qint64 at = 0;
    };
    void load();
    void save() const;
    static QString print(const QString &key);
    QHash<QString, Addon> m_addons;
    QHash<QString, qint64> m_failed;            // fingerprint -> when
    QList<Miss> m_misses;                       // not counted yet
    QTimer m_save;
};
