#pragma once
#include <QObject>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <functional>

class AddonManager;
class Library;
class Settings;

// Alerts the box raises by itself: a new episode of a series you follow
// (favourite, being watched, or with episodes seen) is out.
// Checked a while after start-up and then every 6 hours, never while a
// film plays. Kept in the profile (and the account) like the library.
class Alerts : public QObject
{
    Q_OBJECT
    // Newest first: {kind: "episode", id, type, name, poster,
    // background, videoId, season, episode, at (ms), read}.
    Q_PROPERTY(QVariantList inbox READ inbox NOTIFY changed)
    Q_PROPERTY(int unread READ unread NOTIFY changed)

public:
    Alerts(AddonManager *addons, Library *library, Settings *settings, QObject *parent = nullptr);

    // As chosen in Definições (turned off, they are kept, not shown).
    bool episodesOn() const;
    bool shows(const QVariantMap &alert) const;

    QVariantList inbox() const;
    int unread() const;

    Q_INVOKABLE void markAllRead();
    Q_INVOKABLE void remove(const QString &id, const QString &kind);
    Q_INVOKABLE void clear();
    Q_INVOKABLE void checkNow();

signals:
    void changed();
    void newAlert(const QVariantMap &alert);

private:
    void check();
    void checkEpisodes();
    void push(QVariantMap alert);
    QVariantMap data() const;
    void store(const QVariantMap &d);

    AddonManager *m_addons;
    Library *m_library;
    Settings *m_settings;
    QTimer m_timer;
    bool m_busy = false;
};
