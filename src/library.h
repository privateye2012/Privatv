#pragma once
#include <QObject>
#include <QHash>
#include <QVariantList>

// The profile's own data: "continue watching" and favourites. Stored as
// JSON in the profile folder; when accounts arrive this is what gets
// synchronised.
class Library : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList continueWatching READ continueWatching NOTIFY changed)
    Q_PROPERTY(QVariantList favorites READ favorites NOTIFY changed)
    // "Ver mais tarde": titles to watch, left when one starts playing.
    Q_PROPERTY(QVariantList later READ later NOTIFY changed)
    // Bumped on every change: bind to it to refresh badges.
    Q_PROPERTY(int revision READ revision NOTIFY changed)
    // Seen titles, most recent first: {id, type, name, poster, all, episodes}.
    Q_PROPERTY(QVariantList watched READ watchedList NOTIFY changed)
    // Titles friends suggested (shared from their JIMMY): [{from, at, items}].
    Q_PROPERTY(QVariantList picks READ picks NOTIFY changed)
    // Time spent watching: {total (s), days: {"2026-12-14": s}, week (s),
    // streak (days in a row up to today), last7: [s x 7, oldest first]}.
    Q_PROPERTY(QVariantMap stats READ stats NOTIFY statsChanged)

public:
    explicit Library(QObject *parent = nullptr);

    QVariantList continueWatching() const { return m_continue; }
    QVariantList favorites() const { return m_favorites; }
    QVariantList later() const { return m_later; }
    Q_INVOKABLE bool isLater(const QString &id) const;
    Q_INVOKABLE bool toggleLater(const QVariantMap &item);
    QVariantList picks() const { return m_picks; }
    // From a friend: favourites added to ours (returns how many were new),
    // and their suggestions as a row on the home screen.
    int addFavorites(const QVariantList &items);
    void addPicks(const QString &from, const QVariantList &items);
    Q_INVOKABLE void removePicks(const QString &from);

    Q_INVOKABLE void saveProgress(const QVariantMap &item, const QString &videoId, const QString &videoTitle,
                                  double position, double duration);
    Q_INVOKABLE double progress(const QString &videoId) const;
    // The source last played for a title (and which episode), so the
    // sources row can land on it: {videoId, url, name, title, addonName}.
    Q_INVOKABLE void rememberSource(const QString &id, const QVariantMap &source);
    Q_INVOKABLE QVariantMap lastSource(const QString &id) const;
    Q_INVOKABLE void removeProgress(const QString &id);
    // The subtitle chosen for a film or episode and its timing, so it comes
    // back the same on any device: {sub: {kind: ext|emb|none, url, lang,
    // title, index}, delay, speed}.
    Q_INVOKABLE void saveSubtitle(const QString &videoId, const QVariantMap &state);
    Q_INVOKABLE QVariantMap subtitleFor(const QString &videoId) const;
    // The intro we marked on an episode: {start, end} (empty: none).
    Q_INVOKABLE void saveIntro(const QString &videoId, double start, double end);
    Q_INVOKABLE QVariantMap introFor(const QString &videoId) const;
    Q_INVOKABLE bool isFavorite(const QString &id) const;
    Q_INVOKABLE bool toggleFavorite(const QVariantMap &item);
    int revision() const { return m_revision; }
    QVariantMap stats() const;
    // The alerts' own data (inbox, quality watch list, last episodes seen),
    // kept here so it follows the profile and the account.
    QVariantMap alertsData() const { return m_alerts; }
    void setAlertsData(const QVariantMap &d) { m_alerts = d; save(); }
    QVariantList watchedList() const;
private:
    QHash<QString, QVariantMap> m_pendingSource;   // played, progress not saved yet
public:

    // Everything a poster needs: {favorite, watching, progress (0..1), watched,
    // episodesWatched}. A title is "watched" when a movie was seen to the end;
    // a series when its episodes were (or it was marked by hand).
    Q_INVOKABLE QVariantMap state(const QString &id) const;
    Q_INVOKABLE bool isWatched(const QString &id, const QString &videoId = QString()) const;
    // videoId empty: the whole title (every episode of a series in meta.videos).
    Q_INVOKABLE void setWatched(const QVariantMap &meta, const QString &videoId, bool watched);

    // For syncing between devices and switching profile.
    QVariantMap data() const;
    void setData(const QVariantMap &data);
    void reload();

signals:
    void changed();
    void statsChanged();
    void alertsReplaced();   // new data from the account

private:
    void save() const;
    void touch();
    void addWatched(const QVariantMap &item, const QStringList &videoIds, bool whole);
    QVariantList m_continue;
    QVariantMap m_watched;
    QVariantMap m_subs;      // videoId -> {sub, delay, speed, updated}   // id -> {type, name, poster, videos: [ids], all: bool, updated}
    int m_revision = 0;
    bool m_deferred = false;   // changed while a film played
    QVariantList m_favorites;
    QVariantList m_later;
    QVariantMap m_intros;    // videoId -> {start, end}
    QVariantMap m_stats;     // {total, days: {date: seconds}}
    QVariantMap m_alerts;
    QHash<QString, double> m_lastPos;   // videoId -> position at the last save
    void countTime(const QString &videoId, double position);
    QVariantList m_picks;
};
