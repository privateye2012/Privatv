#pragma once
#include <QHash>
#include <QJSValue>
#include <QJsonArray>
#include <QJsonObject>
#include <QObject>
#include <QTimer>
#include <QVariantMap>
#include <functional>
#include <memory>

class QNetworkAccessManager;
class QNetworkRequest;
class QUrlQuery;
class Translator;
class Settings;
class QJSEngine;

// Puts titles, synopses, posters, backgrounds and trailers in the language
// chosen in the settings (Portuguese from Portugal by default).
//  - With a TMDB key: The Movie Database, falling back to the closest
//    language (pt-PT <-> pt-BR) when a synopsis has not been translated.
//  - Without a key, or when TMDB has no translation: the synopsis comes from
//    Wikipedia in that language (found through the IMDb id on Wikidata), and
//    if it has none the add-on's English one is translated (Translator).
//  - Trailers: a TMDB video in the language, otherwise a YouTube search for
//    a dubbed or subtitled trailer (yt-dlp). The page then falls back to the
//    original trailer with automatic subtitles in the language.
// Everything is cached on disk, so each title is only looked up once.
class Tmdb : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool enabled READ enabled NOTIFY enabledChanged)
public:
    Tmdb(Settings *settings, QNetworkAccessManager *nam, QObject *parent = nullptr);
    void setEngine(QJSEngine *engine) { m_engine = engine; }

    // Calls back with {key, name, language, kind: "dub"|"sub"|""} of a
    // YouTube video in the content language, or null when there is none.
    Q_INVOKABLE void trailer(const QString &type, const QString &id, const QString &name,
                             const QString &year, const QJSValue &callback);
    // The original English trailer (for the picture behind a title): {key}
    // or null. Only TMDB; the page falls back to the add-on's trailer.
    Q_INVOKABLE void englishTrailer(const QString &type, const QString &id, const QJSValue &callback);

    // Calls back with a synopsis in the content language when the one the
    // item already has is not in that language (no TMDB key, or TMDB has no
    // translation); with "" when there is nothing better.
    // `current` is the synopsis shown now: one not in English is kept.
    // `passing`: the title is only being passed by (see Translator).
    Q_INVOKABLE void describe(const QString &type, const QString &id, const QString &current,
                              const QJSValue &callback, bool passing = false);
    void describe(const QString &type, const QString &id, const QString &current,
                  std::function<void(QString)> done, bool passing = false);
    // The same, only with what is already known (`current` if nothing is).
    Q_INVOKABLE QString described(const QString &id, const QString &current) const;

    // The cast, each with what there is to tell about them (castfacts.cpp):
    // [{name, character, photo, born, place, premiere, awards, awardCount,
    // height, languages, instruments, bio}]; only {name} of `names` when
    // nobody knows the title.
    Q_INVOKABLE void castFacts(const QString &type, const QString &id, const QStringList &names,
                               const QJSValue &callback);

    // The content language, e.g. "pt-PT".
    Q_INVOKABLE QString language() const;
    // Each episode of a season in the chosen language, as {episodeNumber:
    // {runtime (minutes), name, overview, still}}: from TMDB (with a key),
    // and the synopses it does not have, translated from the add-on's
    // (`episodes`, as they came in the title's details). Calls back more
    // than once: with what there is, and again as the rest comes.
    Q_INVOKABLE void episodeInfo(const QString &id, int season, const QVariantList &episodes, const QJSValue &callback);
    void episodeInfo(const QString &id, int season, const QVariantList &episodes, std::function<void(QVariantMap)> reply);

    bool enabled() const;
    Translator *translator() const { return m_translator; }
    void enrichList(const QJsonArray &items, std::function<void(QJsonArray)> done);
    void enrichOne(const QJsonObject &item, std::function<void(QJsonObject)> done);

    // Wikipedia and Wikidata, for whoever needs them (LocalJimmy).
    void getJson(const QUrl &url, std::function<void(bool ok, QJsonObject)> done);
    static QString wikidataApi();
    static QString wikipediaApi(const QString &lang);
    // The Wikidata items ("wd:Q2263") someone's name may be.
    void whoIs(const QString &name, std::function<void(QStringList)> done);
    // A question to Wikidata's query service: its rows ([] when it fails).
    void sparql(const QString &query, std::function<void(QJsonArray)> done);

signals:
    void enabledChanged();

private:
    struct Entry {
        QString title, overview, poster, background;
        qint64 tmdbId = 0;
        bool isTv = false;
        bool miss = false;
    };
    struct Wiki {
        QString text;   // synopsis
        QString label;  // title in the language (for the trailer search)
    };
    QString cacheKey(const QString &id) const;
    QNetworkRequest request(const QString &path, QUrlQuery query) const;
    void lookup(const QString &id, const QString &type, std::function<void()> done);
    QJsonObject apply(QJsonObject item) const;
    void loadCache();
    void scheduleSave();
    void wikiInfo(const QString &id, std::function<void(Wiki)> done);
    void seasonFromTmdb(const QString &id, int season, std::function<void(QVariantMap)> reply);
    static QString commonsPicture(const QString &file);
    struct CastJob;
    void castFromTmdb(qint64 tmdbId, bool isTv, const QString &id, std::shared_ptr<CastJob> job);
    void castFromWikidata(const QString &id, std::shared_ptr<CastJob> job);
    void castPeople(const QStringList &found, std::shared_ptr<CastJob> job);
    void findVideos(qint64 tmdbId, bool isTv, QStringList languages,
                    std::function<void(QVariantMap)> done);
    void searchYoutube(const QStringList &titles, const QString &year, bool series,
                       std::function<void(QVariantMap, bool searched)> done);
    void ytSearch(const QString &query, std::function<void(QJsonArray)> done);

    Settings *m_settings;
    QNetworkAccessManager *m_nam;
    Translator *m_translator;
    QHash<QString, Entry> m_cache;
    QHash<QString, Wiki> m_wiki;                 // "pt|tt123"
    QHash<QString, QList<std::function<void(Wiki)>>> m_wikiWaiting;
    QHash<QString, QVariantMap> m_trailers;      // "pt-PT|tt123"
    QHash<QString, QVariantList> m_castFacts;    // "pt-PT|tt123"
    QTimer m_saveTimer;
    QJSEngine *m_engine = nullptr;
    QHash<QString, QVariantMap> m_seasons;    // "pt-PT|tt123|1": as episodeInfo gives it
};
