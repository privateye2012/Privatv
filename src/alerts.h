#pragma once
#include <QObject>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <functional>

class AddonManager;
class Library;
class Settings;

// Alerts the box raises by itself:
//  - a new episode of a series you follow (favourite, being watched, or
//    with episodes seen) is out;
//  - a film you asked about is now available in the quality you wanted
//    (from the stream add-ons you have installed).
// Checked a while after start-up and then every 6 hours, never while a
// film plays. Kept in the profile (and the account) like the library.
class Alerts : public QObject
{
    Q_OBJECT
    // Newest first: {kind: "episode"|"quality", id, type, name, poster,
    // background, videoId, season, episode, quality, at (ms), read}.
    Q_PROPERTY(QVariantList inbox READ inbox NOTIFY changed)
    Q_PROPERTY(int unread READ unread NOTIFY changed)
    // Films waiting for a quality: {id, type, name, poster, quality, added}.
    Q_PROPERTY(QVariantList watching READ watching NOTIFY changed)

public:
    Alerts(AddonManager *addons, Library *library, Settings *settings, QObject *parent = nullptr);

    // The kinds turned on in Definições (the others are kept, not shown).
    bool episodesOn() const;
    bool qualityOn() const;
    bool shows(const QVariantMap &alert) const;

    QVariantList inbox() const;
    int unread() const;
    QVariantList watching() const;

    // "" when there is no quality alert on that film.
    Q_INVOKABLE QString qualityFor(const QString &id) const;
    // quality: "720p", "1080p", "4K", or "" to remove. Checks at once: if
    // it is there already, qualityNow() is emitted and nothing is kept.
    Q_INVOKABLE void setQualityAlert(const QVariantMap &meta, const QString &quality);
    Q_INVOKABLE void markAllRead();
    Q_INVOKABLE void remove(const QString &id, const QString &kind);
    Q_INVOKABLE void clear();
    Q_INVOKABLE void checkNow();

    // 0 none/unknown, 1 720p, 2 1080p, 3 4K (camera recordings count as 0).
    static int qualityRank(const QString &text);
    static int rankOf(const QString &quality);

signals:
    void changed();
    void newAlert(const QVariantMap &alert);
    void qualityNow(const QString &id, const QString &quality);
    void qualityChecked(const QString &id, const QString &best);   // after setQualityAlert

private:
    void check();
    void checkEpisodes();
    void checkQualities();
    void bestQuality(const QVariantMap &item, std::function<void(int, QString)> done);
    void push(QVariantMap alert);
    QVariantMap data() const;
    void store(const QVariantMap &d);

    AddonManager *m_addons;
    Library *m_library;
    Settings *m_settings;
    QTimer m_timer;
    bool m_busy = false;
};
