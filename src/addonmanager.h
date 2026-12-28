#pragma once
#include <QJSValue>
#include <QJsonArray>
#include <QHash>
#include <QJsonObject>
#include <QObject>
#include <QThreadPool>
#include <QTimer>
#include <QVariantList>
#include <functional>
#include <future>
#include <memory>

class QJSEngine;
class QNetworkAccessManager;
class Settings;
class Tmdb;

// Client for Stremio add-ons. It speaks the same open protocol as Stremio
// (manifest.json, catalog, meta, stream, subtitles), so any Stremio add-on
// URL can be installed and works the same way here.
class AddonManager : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList addons READ addons NOTIFY addonsChanged)

public:
    AddonManager(Settings *settings, Tmdb *tmdb, QNetworkAccessManager *nam, QObject *parent = nullptr);
    Tmdb *tmdb() const { return m_tmdb; }
    // For syncing between devices and switching profile.
    QJsonArray exportList() const;
    void importList(const QJsonArray &list);
    void reload();
    void setEngine(QJSEngine *engine) { m_engine = engine; }
    // Keeps only what was used lately (sources and titles' details).
    void shrink();

    QVariantList addons() const;

    Q_INVOKABLE void install(const QString &url, const QJSValue &callback);
    void install(const QString &url, std::function<void(bool, QString)> done);
    Q_INVOKABLE void remove(const QString &transportUrl);
    Q_INVOKABLE void move(const QString &transportUrl, int delta);
    Q_INVOKABLE void refreshManifests();
    // Stremio's official add-on collection (what Stremio shows under Add-ons),
    // with "installed" marked. Falls back to a short built-in list offline.
    Q_INVOKABLE void browse(const QJSValue &callback);
    void browse(std::function<void(QVariantList)> done);

    // Catalogs that can be shown as rows (no required extra like search).
    // With a genre: only the catalogs that can be filtered by it.
    Q_INVOKABLE QVariantList boardCatalogs(const QString &type = QString(), const QString &genre = QString()) const;
    // The genres the catalogs of one type can be filtered by (Action, Comedy...).
    // Live TV catalogs (types "tv" and "channel") for the TV page, add-on by
    // add-on, each followed by its genres as catalogs of their own.
    Q_INVOKABLE QVariantList tvCatalogs() const;
    Q_INVOKABLE QStringList genres(const QString &type) const;
    Q_INVOKABLE void loadCatalog(const QString &transportUrl, const QString &type, const QString &id,
                                 int skip, const QJSValue &callback);
    Q_INVOKABLE void loadCatalogGenre(const QString &transportUrl, const QString &type, const QString &id,
                                      int skip, const QString &genre, const QJSValue &callback);
    Q_INVOKABLE void search(const QString &query, const QJSValue &onGroup);
    // Series (from the library) with an episode out in the last 30 days:
    // calls back with their metas plus newEpisode {id, season, episode,
    // released}, newest first. Remembered for 6 hours.
    Q_INVOKABLE void newEpisodes(const QVariantList &series, const QJSValue &callback);
    // Where a film or series can be watched legally (WatchHub, the official
    // Stremio add-on): calls back with [{name, kind, url}], one per
    // platform (Netflix, Prime Video...), [] when none. Remembered a day.
    Q_INVOKABLE void whereToWatch(const QString &type, const QString &id, const QJSValue &callback);
    // "Because you watched X": titles of X's genre from the first catalog
    // that offers it, without the ids in `exclude`. Calls back with
    // {genre, items}.
    Q_INVOKABLE void recommendFor(const QString &type, const QString &id, const QStringList &exclude,
                                  const QJSValue &callback);
    Q_INVOKABLE void loadMeta(const QString &type, const QString &id, const QJSValue &callback);
    // Starts loading a title's details ahead (a card under focus), so its
    // page opens at once.
    Q_INVOKABLE void prefetchMeta(const QString &type, const QString &id);
    Q_INVOKABLE void loadStreams(const QString &type, const QString &videoId,
                                 const QJSValue &onGroup, const QJSValue &onDone);
    // None of them worked: ask the add-ons again next time.
    Q_INVOKABLE void forgetStreams(const QString &type, const QString &videoId) { m_streams.remove(type + QLatin1Char('|') + videoId); }
    // Whether a direct link has a film to give right now, without fetching
    // it: calls back with true or false in some seconds at most.
    Q_INVOKABLE void checkLink(const QString &url, const QStringList &headers, const QJSValue &callback);
    Q_INVOKABLE void loadSubtitles(const QString &type, const QString &videoId, const QJSValue &callback);
    // The same, telling the add-ons the file's name and size (as Stremio
    // does): OpenSubtitles then also finds subtitles made for that release.
    Q_INVOKABLE void loadSubtitlesFor(const QString &type, const QString &videoId, const QString &filename,
                                      double size, const QJSValue &callback);
    // Downloads one subtitle file into the cache and answers with its path
    // ("" if it failed). mpv then reads a file on disk: no network of its
    // own (on Android its ffmpeg has had trouble with some servers), the
    // right extension for the format and the letters in UTF-8.
    Q_INVOKABLE void fetchSubtitle(const QString &url, const QJSValue &callback);

    // The same calls for C++ (the phone page uses them).
    void loadCatalog(const QString &transportUrl, const QString &type, const QString &id, int skip,
                     std::function<void(QVariantList)> done, const QString &genre = QString());
    void search(const QString &query, std::function<void(QVariantMap)> onGroup);
    // A light search for finding known titles: only catalogs of one type
    // ("movie"/"series", empty = all), raw results without TMDB, and
    // onDone once every catalog has answered (or failed).
    void searchQuick(const QString &query, const QString &type,
                     std::function<void(QVariantList)> onItems, std::function<void()> onDone);
    // Posters and names in the chosen language for a final list.
    void enrich(const QVariantList &items, std::function<void(QVariantList)> done);
    void loadMeta(const QString &type, const QString &id, std::function<void(QVariant)> done);
    void loadStreams(const QString &type, const QString &videoId, std::function<void(QVariantMap)> onGroup,
                     std::function<void()> onDone);
    void loadSubtitles(const QString &type, const QString &videoId, std::function<void(QVariantList)> done,
                       const QString &extra = QString());

signals:
    void addonsChanged();

private:
    struct Addon {
        QString transportUrl;
        QJsonObject manifest;
    };
    static QString baseOf(const QString &transportUrl);
    static QString normalizeUrl(QString url);
    static bool supports(const QJsonObject &manifest, const QString &resource, const QString &type,
                         const QString &id);
    QString resourceUrl(const Addon &a, const QString &resource, const QString &type, const QString &id,
                        const QString &extra = QString()) const;
    void getJson(const QString &url, std::function<void(QJsonObject, QString)> done);
    void call(QJSValue cb, const QVariantList &args);
    // The sources of a title, kept for a few minutes: the title's page has
    // already asked for them when "Ver" is pressed, and several that ask at
    // once share one request.
    struct Streams {
        QList<QVariantMap> groups;
        bool done = false;
        qint64 until = 0;
        QList<QPair<std::function<void(QVariantMap)>, std::function<void()>>> waiting;
    };
    QHash<QString, std::shared_ptr<Streams>> m_streams;
    static QJsonObject toStream(const QJsonObject &s, const QString &addonName, const QString &server,
                                const QByteArray &engineKey);
    QVariantMap withoutTorrents(QVariantMap group) const;
    // For a page: a few at a time, so that the screen goes on between them.
    struct Pieces {
        QJSValue give, end;
        QList<QVariantMap> left;
        bool done = false, busy = false;
    };
    void givePieces(const std::shared_ptr<Pieces> &p);
    // Work done on the side (of the screen's thread); `then` stays here:
    // what it holds of the QML side cannot even be copied there.
    void aside(std::function<QVariant()> work, std::function<void(const QVariant &)> then);
    QHash<int, std::function<void(const QVariant &)>> m_asideThen;
    bool ensureSubDb();
    void load();
    void save() const;

    static QString onlySpeech(const QString &file);
    static QString keepSubtitle(QByteArray data, const QString &base, const QString &path);
    Settings *m_settings;
    Tmdb *m_tmdb;
    QNetworkAccessManager *m_nam;
    QJSEngine *m_engine = nullptr;
    QList<Addon> m_addons;
    // First page of each catalog, kept on disk so Home shows instantly.
    QHash<int, std::function<void(QJsonObject, QString)>> m_reading;   // answers being read on the side
    int m_nextReading = 0;
    QJsonObject m_rowCache;            // through rowCache()
    std::future<QJsonObject> m_rowReading;
    QJsonObject &rowCache();
    void loadCatalogJson(const QString &transportUrl, const QString &type, const QString &id, int skip,
                         std::function<void(QJsonArray)> done, const QString &genre = QString());
    QVariantList m_newEpisodes;
    QString m_newEpisodesKey;
    qint64 m_newEpisodesAt = 0;
    struct Where { QVariantList list; qint64 at = 0; };
    QHash<QString, Where> m_where;
    // Titles' details for a while (a series' can be large and slow): the
    // answer and when, and the callers waiting for one on its way.
    struct MetaEntry {
        QVariant meta;
        qint64 at = 0;
    };
    QHash<QString, MetaEntry> m_metaCache;
    QHash<QString, QList<std::function<void(QVariant)>>> m_metaWaiting;
    QTimer m_rowSave;
    void saveRowCache();
    QVariantList markInstalled(const QJsonArray &collection) const;
    // Work done beside the screen's thread. Last here, so first to go: it
    // waits for what is still running, which uses the rest of this object.
    QThreadPool m_side;
};
