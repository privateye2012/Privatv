#include "addonmanager.h"
#include "filmnet.h"
#include "paths.h"
#include "settings.h"
#include "subclean.h"
#include "tmdb.h"
#include "torrentengine.h"

#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QTimer>
#include <QUrlQuery>
#include <QRegularExpression>
#include <QElapsedTimer>
#include <QStringDecoder>
#include <QSet>
#include <QJSEngine>
#include <QDateTime>
#include <QJsonDocument>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QUrl>
#include <QSaveFile>
#include <atomic>
#include <cstdio>
#include <algorithm>
#include <mutex>
#include <memory>

namespace {

const char *kCinemeta = "https://v3-cinemeta.strem.io/manifest.json";
const char *kOpenSubtitles = "https://opensubtitles-v3.strem.io/manifest.json";

// Used until the real manifest has been downloaded, so the home screen has
// rows to show on the very first start.
const char *kCinemetaFallback = R"({
  "id": "com.linvo.cinemeta", "version": "3.0.0", "name": "Cinemeta",
  "description": "The official add-on for movie and series catalogs",
  "resources": ["catalog", "meta"], "types": ["movie", "series"], "idPrefixes": ["tt"],
  "catalogs": [
    {"type": "movie", "id": "top", "name": "Popular", "extra": [{"name": "genre", "options": ["Action","Adventure","Animation","Biography","Comedy","Crime","Documentary","Drama","Family","Fantasy","History","Horror","Mystery","Romance","Sci-Fi","Sport","Thriller","War","Western"]}, {"name": "search"}, {"name": "skip"}]},
    {"type": "series", "id": "top", "name": "Popular", "extra": [{"name": "genre", "options": ["Action","Adventure","Animation","Biography","Comedy","Crime","Documentary","Drama","Family","Fantasy","History","Horror","Mystery","Romance","Sci-Fi","Sport","Thriller","War","Western"]}, {"name": "search"}, {"name": "skip"}]},
    {"type": "movie", "id": "imdbRating", "name": "Featured", "extra": [{"name": "skip"}]},
    {"type": "series", "id": "imdbRating", "name": "Featured", "extra": [{"name": "skip"}]}
  ]
})";

const char *kOpenSubtitlesFallback = R"({
  "id": "org.stremio.opensubtitlesv3", "version": "1.0.0", "name": "OpenSubtitles v3",
  "description": "Subtitles from OpenSubtitles",
  "resources": ["subtitles"], "types": ["movie", "series"], "idPrefixes": ["tt"], "catalogs": []
})";

// TheSubtitleDB: a second source of subtitles next to OpenSubtitles, free,
// with no key or account (github.com/thesubtitledb/subtitledb-stremio).
const char *kSubDbId = "org.thesubtitledb.stremio";
const char *kSubDbBase = "https://api.thesubtitledb.org/integrations/stremio/";
const char *kSubDbFallback = R"({
  "id": "org.thesubtitledb.stremio", "version": "0.2.2", "name": "TheSubtitleDB",
  "description": "Subtitles from TheSubtitleDB, a corpus of over ten million files.",
  "resources": ["subtitles"], "types": ["movie", "series"], "idPrefixes": ["tt"], "catalogs": []
})";

QStringList toStringList(const QJsonValue &v)
{
    QStringList out;
    for (const QJsonValue &x : v.toArray())
        out << x.toString();
    return out;
}

// A list's titles, without what only a title's own page shows (it asks for
// it again). Cinemeta sends every episode of every series with its lists:
// ten times the size of all the rest, and each row carried it to the screen,
// the memory and the disk.
QJsonArray slim(const QJsonArray &metas, const QString &type = QString())
{
    QJsonArray out;
    for (const QJsonValue &v : metas) {
        QJsonObject m = v.toObject();
        if (m["type"].toString().isEmpty() && !type.isEmpty())
            m["type"] = type;
        const QString t = m["type"].toString();
        if (t == QLatin1String("series") || t == QLatin1String("movie"))
            m.remove("videos");
        for (const char *k : {"links", "popularities", "popularity", "affiliates", "slug", "behaviorHints", "app_extras",
                              "credits_cast", "credits_crew"})
            m.remove(QLatin1String(k));
        out.append(m);
    }
    return out;
}

} // namespace

AddonManager::AddonManager(Settings *settings, Tmdb *tmdb, QNetworkAccessManager *nam, QObject *parent)
    : QObject(parent), m_settings(settings), m_tmdb(tmdb), m_nam(nam)
{
    load();
    // Read on the side, while the rest of the app starts: see rowCache().
    m_rowReading = std::async(std::launch::async, [path = Paths::cacheDir() + QStringLiteral("/home-rows.json")] {
        QFile f(path);
        QJsonObject rows;
        if (f.open(QIODevice::ReadOnly))
            rows = QJsonDocument::fromJson(f.readAll()).object();
        if (f.size() > 1024 * 1024)         // kept by a version that did not slim them
            for (auto it = rows.begin(); it != rows.end(); ++it)
                it.value() = slim(it.value().toArray());
        return rows;
    });
    m_side.setMaxThreadCount(2);
    m_rowSave.setSingleShot(true);
    m_rowSave.setInterval(3000);
    connect(&m_rowSave, &QTimer::timeout, this, &AddonManager::saveRowCache);
    // Other add-ons can give other details.
    connect(this, &AddonManager::addonsChanged, this, [this] { m_metaCache.clear(); m_streams.clear(); });
}

QJsonObject &AddonManager::rowCache()
{
    if (m_rowReading.valid())
        m_rowCache = m_rowReading.get();
    return m_rowCache;
}

void AddonManager::saveRowCache()
{
    // Keep it small: at most 60 rows.
    QJsonObject &rows = rowCache();
    while (rows.size() > 60)
        rows.remove(rows.begin().key());
    // (A megabyte or two: not worth stopping the screen for.)
    m_side.start([rows = rows, path = Paths::cacheDir() + QStringLiteral("/home-rows.json")] {
        static std::mutex one;
        const std::lock_guard<std::mutex> hold(one);
        QSaveFile f(path);              // whole or not at all: boxes get unplugged
        if (f.open(QIODevice::WriteOnly)) {
            f.write(QJsonDocument(rows).toJson(QJsonDocument::Compact));
            f.commit();
        }
    });
}

QString AddonManager::normalizeUrl(QString url)
{
    url = url.trimmed();
    if (url.startsWith(QLatin1String("stremio://")))
        url = QStringLiteral("https://") + url.mid(10);
    if (!url.startsWith(QLatin1String("http")))
        url.prepend(QStringLiteral("https://"));
    if (!url.endsWith(QLatin1String("manifest.json"))) {
        if (!url.endsWith(QLatin1Char('/')))
            url += QLatin1Char('/');
        url += QStringLiteral("manifest.json");
    }
    return url;
}

QString AddonManager::baseOf(const QString &transportUrl)
{
    QString b = transportUrl;
    if (b.endsWith(QLatin1String("/manifest.json")))
        b.chop(int(strlen("/manifest.json")));
    return b;
}

bool AddonManager::supports(const QJsonObject &m, const QString &resource, const QString &type,
                            const QString &id)
{
    for (const QJsonValue &r : m["resources"].toArray()) {
        QString name;
        QStringList types, prefixes;
        if (r.isString()) {
            name = r.toString();
            types = toStringList(m["types"]);
            prefixes = toStringList(m["idPrefixes"]);
        } else {
            const QJsonObject o = r.toObject();
            name = o["name"].toString();
            types = toStringList(o.contains("types") ? o["types"] : m["types"]);
            prefixes = toStringList(o.contains("idPrefixes") ? o["idPrefixes"] : m["idPrefixes"]);
        }
        if (name != resource)
            continue;
        if (!type.isEmpty() && !types.isEmpty() && !types.contains(type))
            continue;
        if (!id.isEmpty() && !prefixes.isEmpty()) {
            bool ok = false;
            for (const QString &p : prefixes)
                ok = ok || id.startsWith(p);
            if (!ok)
                continue;
        }
        return true;
    }
    return false;
}

QString AddonManager::resourceUrl(const Addon &a, const QString &resource, const QString &type,
                                  const QString &id, const QString &extra) const
{
    QString u = baseOf(a.transportUrl) + QLatin1Char('/') + resource + QLatin1Char('/') + type + QLatin1Char('/')
                + QString::fromUtf8(QUrl::toPercentEncoding(id, ":"));
    if (!extra.isEmpty())
        u += QLatin1Char('/') + extra;
    return u + QStringLiteral(".json");
}

void AddonManager::getJson(const QString &url, std::function<void(QJsonObject, QString)> done)
{
    QNetworkRequest req{QUrl(url)};
    req.setTransferTimeout(20000);
    req.setAttribute(QNetworkRequest::CacheLoadControlAttribute, QNetworkRequest::PreferNetwork);
    QNetworkReply *reply = m_nam->get(req);
    // (An answer without end would fill the box's memory.)
    connect(reply, &QNetworkReply::downloadProgress, reply, [reply](qint64 got, qint64) {
        if (got > 24 * 1024 * 1024)
            reply->abort();
    });
    connect(reply, &QNetworkReply::finished, this, [this, reply, done] {
        reply->deleteLater();
        if (reply->error() != QNetworkReply::NoError) {
            // (Without the address: it may carry a key.)
            const int code = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            done({}, code >= 400 ? QStringLiteral("HTTP %1").arg(code) : reply->errorString().section(QStringLiteral("://"), 0, 0));
            return;
        }
        const QByteArray data = reply->readAll();
        const auto read = [](const QByteArray &json) {
            QJsonParseError err;
            const QJsonDocument doc = QJsonDocument::fromJson(json, &err);
            return std::make_pair(doc.object(), doc.isObject() ? QString() : err.errorString());
        };
        if (data.size() < 24 * 1024) {
            const auto got = read(data);
            done(got.first, got.second);
            return;
        }
        // A big answer (a list of series is half a megabyte) is read on the
        // side: on a slow box the screen would stop for it. `done` stays
        // here: what it holds of the QML side cannot even be copied there.
        const int n = m_nextReading++;
        m_reading.insert(n, done);
        m_side.start([this, n, data, read] {
            const auto got = read(data);
            QMetaObject::invokeMethod(this, [this, n, got] {
                if (const auto then = m_reading.take(n))
                    then(got.first, got.second);
            }, Qt::QueuedConnection);
        });
    });
}

// ---------------------------------------------------------------- browse

// What "Descobrir" offers: only official add-ons, chosen here and kept in
// the app (no list fetched from elsewhere, so nothing can turn up that the
// app would then be suggesting). Anything else can still be installed by
// pasting its address.
static QJsonArray builtinCollection()
{
    auto e = [](const char *url, const char *id, const char *name, const char *desc, QJsonArray types,
                QJsonArray resources = {}) {
        return QJsonObject{{"transportUrl", url},
                           {"manifest", QJsonObject{{"id", id}, {"name", name}, {"description", desc},
                                                    {"types", types}, {"resources", resources}}}};
    };
    return {
        e(kCinemeta, "com.linvo.cinemeta", "Cinemeta", "The official add-on for movie and series catalogs", {"movie", "series"}),
        e("https://opensubtitles-v3.strem.io/manifest.json", "org.stremio.opensubtitlesv3", "OpenSubtitles v3",
          "Subtitles in many languages", {"movie", "series"}, {"subtitles"}),
        e("https://api.thesubtitledb.org/integrations/stremio/manifest.json", kSubDbId, "TheSubtitleDB",
          "Subtitles in many languages, no account needed", {"movie", "series"}, {"subtitles"}),
        e("https://watchhub.strem.io/manifest.json", "org.stremio.watchhub", "WatchHub",
          "Where to watch legally (Netflix, HBO Max, Disney+...)", {"movie", "series"}),
        e("https://v3-channels.strem.io/manifest.json", "com.linvo.stremiochannels", "YouTube",
          "YouTube channels and videos", {"channel"}),
    };
}

QVariantList AddonManager::markInstalled(const QJsonArray &collection) const
{
    QVariantList out;
    for (const QJsonValue &v : collection) {
        const QJsonObject d = v.toObject();
        const QJsonObject m = d["manifest"].toObject();
        const QString url = d["transportUrl"].toString();
        if (url.isEmpty() || m["name"].toString().isEmpty())
            continue;
        bool installed = false;
        for (const Addon &a : m_addons)
            installed = installed || a.transportUrl == url || (!m["id"].toString().isEmpty() && a.manifest["id"] == m["id"]);
        const QJsonObject hints = m["behaviorHints"].toObject();
        if (hints["adult"].toBool())
            continue;
        // Categories for browsing: from the types and resources it declares.
        const QStringList types = toStringList(m["types"]);
        QStringList resources;
        for (const QJsonValue &r : m["resources"].toArray())
            resources << (r.isObject() ? r.toObject()["name"].toString() : r.toString());
        const QString text = (m["name"].toString() + " " + m["description"].toString()).toLower();
        QStringList cats;
        if (types.contains("movie")) cats << "movie";
        if (types.contains("series")) cats << "series";
        if (types.contains("anime") || text.contains("anime") || text.contains("kitsu") || text.contains("myanimelist"))
            cats << "anime";
        if (resources.contains("subtitles") || text.contains("subtitle") || text.contains("legenda"))
            cats << "subtitles";
        if (types.contains("tv") || types.contains("channel") || text.contains("live tv") || text.contains("iptv"))
            cats << "tv";
        out.append(QVariantMap{
            {"transportUrl", url},
            {"id", m["id"].toString()},
            {"name", m["name"].toString()},
            {"description", m["description"].toString()},
            {"version", m["version"].toString()},
            {"logo", m["logo"].toString()},
            {"types", toStringList(m["types"])},
            {"installed", installed},
            {"needsSetup", hints["configurationRequired"].toBool()},
            {"categories", cats},
        });
    }
    return out;
}

void AddonManager::browse(const QJSValue &callback)
{
    QJSValue cb = callback;
    browse([this, cb](QVariantList list) { call(cb, {QVariant(list)}); });
}

void AddonManager::browse(std::function<void(QVariantList)> done)
{
    done(markInstalled(builtinCollection()));
}

void AddonManager::call(QJSValue cb, const QVariantList &args)
{
    if (!cb.isCallable() || !m_engine)
        return;
    QJSValueList jsArgs;
    for (const QVariant &a : args)
        jsArgs << m_engine->toScriptValue(a);
    QJSValue r = cb.call(jsArgs);
    if (r.isError())
        qWarning("PrivaTV: QML callback error: %s", qPrintable(r.toString()));
}

// ---------------------------------------------------------------- storage

// Its address carries the languages to look for (base64url of a small JSON,
// as its configure page makes it): those of Definições → Legendas.
static QString subDbUrl(const Settings *settings)
{
    const QHash<QString, QString> map = {{"por", "pt"}, {"pt", "pt"}, {"pt-PT", "pt"}, {"pob", "pb"}, {"pb", "pb"},
                                         {"eng", "en"}, {"en", "en"}, {"spa", "es"}, {"es", "es"},
                                         {"fre", "fr"}, {"fr", "fr"}};
    QStringList langs;
    const QString all = settings->value("subLang").toString() + QLatin1Char(',') + settings->value("subLang2").toString();
    for (const QString &raw : all.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
        const QString code = map.value(raw.trimmed());
        if (!code.isEmpty() && !langs.contains(code))
            langs << code;
    }
    if (langs.isEmpty())
        langs = {"pt", "pb", "en"};
    const QJsonObject cfg{{"l", QJsonArray::fromStringList(langs)}, {"h", "include"}, {"n", 100}};
    const QByteArray seg = QJsonDocument(cfg).toJson(QJsonDocument::Compact)
                               .toBase64(QByteArray::Base64UrlEncoding | QByteArray::OmitTrailingEquals);
    return QLatin1String(kSubDbBase) + QString::fromLatin1(seg) + QStringLiteral("/manifest.json");
}

// Everyone has it, unless they took it out themselves (Extensões → Remover).
bool AddonManager::ensureSubDb()
{
    if (m_settings->value("subDbRemoved").toBool())
        return false;
    for (const Addon &a : m_addons)
        if (a.manifest["id"].toString() == QLatin1String(kSubDbId))
            return false;
    // Right after OpenSubtitles (or at the end).
    int at = m_addons.size();
    for (int i = 0; i < m_addons.size(); ++i)
        if (m_addons[i].transportUrl == QLatin1String(kOpenSubtitles))
            at = i + 1;
    m_addons.insert(at, {subDbUrl(m_settings), QJsonDocument::fromJson(kSubDbFallback).object()});
    return true;
}

void AddonManager::load()
{
    QFile f(Paths::profileDir() + QStringLiteral("/addons.json"));
    if (f.open(QIODevice::ReadOnly)) {
        for (const QJsonValue &v : QJsonDocument::fromJson(f.readAll()).array()) {
            const QJsonObject o = v.toObject();
            m_addons.append({o["transportUrl"].toString(), o["manifest"].toObject()});
        }
    }
    if (m_addons.isEmpty()) {
        m_addons.append({kCinemeta, QJsonDocument::fromJson(kCinemetaFallback).object()});
        m_addons.append({kOpenSubtitles, QJsonDocument::fromJson(kOpenSubtitlesFallback).object()});
        ensureSubDb();
        save();
    } else if (ensureSubDb()) {
        save();
    }
}

QJsonArray AddonManager::exportList() const
{
    QJsonArray arr;
    for (const Addon &a : m_addons)
        arr.append(QJsonObject{{"transportUrl", a.transportUrl}, {"manifest", a.manifest}});
    return arr;
}

void AddonManager::importList(const QJsonArray &list)
{
    QList<Addon> next;
    for (const QJsonValue &v : list) {
        const QJsonObject o = v.toObject();
        if (!o["transportUrl"].toString().isEmpty())
            next.append({o["transportUrl"].toString(), o["manifest"].toObject()});
    }
    if (next.isEmpty())
        return;
    m_addons = next;
    ensureSubDb();
    save();
    emit addonsChanged();
}

void AddonManager::reload()
{
    m_addons.clear();
    load();
    emit addonsChanged();
}

void AddonManager::save() const
{
    const QJsonArray arr = exportList();
    Paths::write(Paths::profileDir() + QStringLiteral("/addons.json"), QJsonDocument(arr).toJson());
}

QVariantList AddonManager::addons() const
{
    QVariantList out;
    for (const Addon &a : m_addons) {
        const QJsonObject &m = a.manifest;
        // Gives videos to play (not only catalogs, information or subtitles).
        bool streams = false;
        for (const QJsonValue &r : m["resources"].toArray())
            streams = streams || r.toString() == QLatin1String("stream")
                      || r.toObject()["name"].toString() == QLatin1String("stream");
        out.append(QVariantMap{
            {"streams", streams},
            {"transportUrl", a.transportUrl},
            {"id", m["id"].toString()},
            {"name", m["name"].toString()},
            {"description", m["description"].toString()},
            {"version", m["version"].toString()},
            {"logo", m["logo"].toString()},
            {"types", toStringList(m["types"])},
            {"protected", a.transportUrl == QLatin1String(kCinemeta)},
            {"configurable", m["behaviorHints"].toObject()["configurable"].toBool()
                                 || m["behaviorHints"].toObject()["configurationRequired"].toBool()},
        });
    }
    return out;
}

void AddonManager::install(const QString &url, const QJSValue &callback)
{
    QJSValue cb = callback;
    install(url, [this, cb](bool ok, QString message) { call(cb, {ok, message}); });
}

void AddonManager::install(const QString &url, std::function<void(bool, QString)> done)
{
    QString transportUrl = normalizeUrl(url);
    // TheSubtitleDB from Descobrir: with this app's subtitle languages.
    if (transportUrl.startsWith(QLatin1String(kSubDbBase))) {
        m_settings->set("subDbRemoved", false);
        if (transportUrl == QLatin1String(kSubDbBase) + QStringLiteral("manifest.json"))
            transportUrl = subDbUrl(m_settings);
    }
    getJson(transportUrl, [this, transportUrl, done](QJsonObject m, QString err) {
        if (!err.isEmpty() || m["id"].toString().isEmpty() || !m.contains("resources")) {
            done(false, err.isEmpty() ? QStringLiteral("manifest") : err);
            return;
        }
        bool replaced = false;
        for (Addon &a : m_addons) {
            if (a.transportUrl == transportUrl || a.manifest["id"] == m["id"]) {
                a = {transportUrl, m};
                replaced = true;
                break;
            }
        }
        if (!replaced)
            m_addons.append({transportUrl, m});
        save();
        emit addonsChanged();
        done(true, m["name"].toString());
    });
}

void AddonManager::remove(const QString &transportUrl)
{
    for (int i = 0; i < m_addons.size(); ++i) {
        if (m_addons[i].transportUrl == transportUrl && transportUrl != QLatin1String(kCinemeta)) {
            if (m_addons[i].manifest["id"].toString() == QLatin1String(kSubDbId))
                m_settings->set("subDbRemoved", true);
            m_addons.removeAt(i);
            save();
            emit addonsChanged();
            return;
        }
    }
}

void AddonManager::move(const QString &transportUrl, int delta)
{
    for (int i = 0; i < m_addons.size(); ++i) {
        if (m_addons[i].transportUrl != transportUrl)
            continue;
        const int j = qBound(0, i + delta, int(m_addons.size()) - 1);
        if (i != j) {
            m_addons.move(i, j);
            save();
            emit addonsChanged();
        }
        return;
    }
}

void AddonManager::refreshManifests()
{
    for (const Addon &a : m_addons) {
        const QString url = a.transportUrl;
        getJson(url, [this, url](QJsonObject m, QString err) {
            if (!err.isEmpty() || m["id"].toString().isEmpty())
                return;
            for (Addon &x : m_addons) {
                if (x.transportUrl == url && x.manifest != m) {
                    x.manifest = m;
                    save();
                    emit addonsChanged();
                }
            }
        });
    }
}

// ---------------------------------------------------------------- catalogs

namespace {
// The genre extra of a catalog (empty object if it has none). Years
// (Cinemeta's "New" catalog) are not genres.
QJsonObject genreExtra(const QJsonObject &c)
{
    for (const QJsonValue &e : c["extra"].toArray()) {
        const QJsonObject x = e.toObject();
        if (x["name"].toString() != QLatin1String("genre"))
            continue;
        const QJsonArray opts = x["options"].toArray();
        if (!opts.isEmpty() && opts[0].toString().toInt() > 1800)
            return {};
        return x;
    }
    return {};
}
} // namespace

QVariantList AddonManager::boardCatalogs(const QString &type, const QString &genre) const
{
    QVariantList out;
    for (const Addon &a : m_addons) {
        for (const QJsonValue &cv : a.manifest["catalogs"].toArray()) {
            const QJsonObject c = cv.toObject();
            if (!type.isEmpty() && c["type"].toString() != type)
                continue;
            if (!genre.isEmpty()) {
                const QJsonObject g = genreExtra(c);
                if (g.isEmpty() || !g["options"].toArray().contains(genre))
                    continue;
            } else {
                bool required = false;
                for (const QJsonValue &e : c["extra"].toArray())
                    required = required || e.toObject()["isRequired"].toBool();
                for (const QJsonValue &e : c["extraRequired"].toArray())
                    required = required || !e.toString().isEmpty();
                if (required)
                    continue;
            }
            out.append(QVariantMap{
                {"addon", a.transportUrl},
                {"addonName", a.manifest["name"].toString()},
                {"type", c["type"].toString()},
                {"id", c["id"].toString()},
                {"name", c["name"].toString()},
                {"genre", genre},
            });
        }
    }
    return out;
}

QVariantList AddonManager::tvCatalogs() const
{
    QVariantList out;
    for (const Addon &a : m_addons) {
        for (const QJsonValue &cv : a.manifest["catalogs"].toArray()) {
            const QJsonObject c = cv.toObject();
            const QString type = c["type"].toString();
            if (type != QLatin1String("tv") && type != QLatin1String("channel"))
                continue;
            QStringList required;
            for (const QJsonValue &e : c["extra"].toArray())
                if (e.toObject()["isRequired"].toBool())
                    required << e.toObject()["name"].toString();
            for (const QJsonValue &e : c["extraRequired"].toArray())
                required << e.toString();
            required.removeAll(QString());
            const bool needsGenre = required.removeAll(QStringLiteral("genre")) > 0;
            if (!required.isEmpty())
                continue;       // search only
            QStringList genres;
            if (!needsGenre)
                genres << QString();
            for (const QJsonValue &o : genreExtra(c)["options"].toArray())
                if (!o.toString().isEmpty() && !genres.contains(o.toString()) && genres.size() < 40)
                    genres << o.toString();
            for (const QString &g : std::as_const(genres))
                out.append(QVariantMap{
                    {"addon", a.transportUrl},
                    {"addonName", a.manifest["name"].toString()},
                    {"addonLogo", a.manifest["logo"].toString()},
                    {"type", type},
                    {"id", c["id"].toString()},
                    {"name", c["name"].toString()},
                    {"genre", g},
                });
        }
    }
    return out;
}

QStringList AddonManager::genres(const QString &type) const
{
    QStringList out;
    for (const Addon &a : m_addons)
        for (const QJsonValue &cv : a.manifest["catalogs"].toArray()) {
            const QJsonObject c = cv.toObject();
            if (c["type"].toString() != type)
                continue;
            for (const QJsonValue &o : genreExtra(c)["options"].toArray())
                if (!o.toString().isEmpty() && !out.contains(o.toString()))
                    out << o.toString();
        }
    return out;
}

void AddonManager::loadCatalog(const QString &transportUrl, const QString &type, const QString &id, int skip,
                               const QJSValue &callback)
{
    loadCatalogGenre(transportUrl, type, id, skip, QString(), callback);
}

void AddonManager::loadCatalogGenre(const QString &transportUrl, const QString &type, const QString &id, int skip,
                                    const QString &genre, const QJSValue &callback)
{
    QJSValue cb = callback;
    if (skip > 0) {
        loadCatalogJson(transportUrl, type, id, skip, [this, cb](QJsonArray items) { call(cb, {QVariant(items)}); }, genre);
        return;
    }
    // First page: answer at once from the disk copy, then refresh from the
    // network and answer again only if something changed.
    const QString key = transportUrl + QLatin1Char('|') + type + QLatin1Char('|') + id + QLatin1Char('|') + genre
                        + QLatin1Char('|') + m_tmdb->language();
    const QJsonArray cached = rowCache().value(key).toArray();
    if (!cached.isEmpty())
        call(cb, {QVariant(cached)});
    loadCatalogJson(transportUrl, type, id, 0, [this, cb, key, cached](QJsonArray items) {
        QJsonArray fresh;
        for (int i = 0; i < qMin(40, int(items.size())); ++i)
            fresh.append(items[i]);
        if (items.isEmpty()) {
            if (cached.isEmpty())
                call(cb, {QVariant(items)});
            return;
        }
        if (fresh == cached)
            return;
        m_rowCache.remove(key);
        m_rowCache.insert(key, fresh);
        m_rowSave.start();
        call(cb, {QVariant(items)});
    }, genre);
}

void AddonManager::loadCatalog(const QString &transportUrl, const QString &type, const QString &id, int skip,
                               std::function<void(QVariantList)> cb, const QString &genre)
{
    loadCatalogJson(transportUrl, type, id, skip, [cb](QJsonArray items) { cb(items.toVariantList()); }, genre);
}

void AddonManager::loadCatalogJson(const QString &transportUrl, const QString &type, const QString &id, int skip,
                                   std::function<void(QJsonArray)> cb, const QString &genre)
{
    for (const Addon &a : m_addons) {
        if (a.transportUrl != transportUrl)
            continue;
        QStringList extras;
        if (!genre.isEmpty())
            extras << QStringLiteral("genre=") + QString::fromUtf8(QUrl::toPercentEncoding(genre));
        if (skip > 0)
            extras << QStringLiteral("skip=%1").arg(skip);
        getJson(resourceUrl(a, "catalog", type, id, extras.join(QLatin1Char('&'))), [this, cb, type](QJsonObject o, QString) {
            m_tmdb->enrichList(slim(o["metas"].toArray(), type), cb);
        });
        return;
    }
    cb(QJsonArray());
}

void AddonManager::search(const QString &query, const QJSValue &onGroup)
{
    QJSValue cb = onGroup;
    search(query, std::function<void(QVariantMap)>([this, cb](QVariantMap g) { call(cb, {g}); }));
}

void AddonManager::search(const QString &query, std::function<void(QVariantMap)> onGroup)
{
    const QString q = query.trimmed();
    if (q.isEmpty())
        return;
    for (const Addon &a : m_addons) {
        for (const QJsonValue &cv : a.manifest["catalogs"].toArray()) {
            const QJsonObject c = cv.toObject();
            bool searchable = false;
            for (const QJsonValue &e : c["extra"].toArray())
                searchable = searchable || e.toObject()["name"].toString() == QLatin1String("search");
            for (const QJsonValue &e : c["extraSupported"].toArray())
                searchable = searchable || e.toString() == QLatin1String("search");
            if (!searchable)
                continue;
            const QString type = c["type"].toString();
            const QString name = c["name"].toString();
            const QString addonName = a.manifest["name"].toString();
            const QString extra = QStringLiteral("search=") + QString::fromUtf8(QUrl::toPercentEncoding(q));
            auto cb = onGroup;
            getJson(resourceUrl(a, "catalog", type, c["id"].toString(), extra),
                    [this, cb, type, name, addonName](QJsonObject o, QString) {
                        const QJsonArray metas = slim(o["metas"].toArray(), type);
                        if (metas.isEmpty())
                            return;
                        m_tmdb->enrichList(metas, [=](QJsonArray items) {
                            cb(QVariantMap{{"type", type}, {"name", name}, {"addonName", addonName},
                                           {"items", items.toVariantList()}});
                        });
                    });
        }
    }
}

void AddonManager::searchQuick(const QString &query, const QString &type,
                               std::function<void(QVariantList)> onItems, std::function<void()> onDone)
{
    const QString q = query.trimmed();
    auto pending = std::make_shared<int>(0);
    auto finished = [pending, onDone] {
        if (--*pending == 0)
            onDone();
    };
    QList<QPair<QString, QString>> urls;   // url, catalog type
    if (!q.isEmpty()) {
        for (const Addon &a : m_addons) {
            for (const QJsonValue &cv : a.manifest["catalogs"].toArray()) {
                const QJsonObject c = cv.toObject();
                bool searchable = false;
                for (const QJsonValue &e : c["extra"].toArray())
                    searchable = searchable || e.toObject()["name"].toString() == QLatin1String("search");
                for (const QJsonValue &e : c["extraSupported"].toArray())
                    searchable = searchable || e.toString() == QLatin1String("search");
                const QString ct = c["type"].toString();
                if (!searchable || (!type.isEmpty() && ct != type))
                    continue;
                urls.append({resourceUrl(a, "catalog", ct, c["id"].toString(),
                                         QStringLiteral("search=") + QString::fromUtf8(QUrl::toPercentEncoding(q))),
                             ct});
            }
        }
    }
    if (urls.isEmpty()) {
        QTimer::singleShot(0, this, onDone);
        return;
    }
    *pending = int(urls.size());
    for (const auto &u : urls) {
        const QString ct = u.second;
        getJson(u.first, [onItems, finished, ct](QJsonObject o, QString) {
            QVariantList items;
            for (const QJsonValue &v : o["metas"].toArray()) {
                QJsonObject m = v.toObject();
                if (m["type"].toString().isEmpty())
                    m["type"] = ct;
                items << m.toVariantMap();
            }
            if (!items.isEmpty())
                onItems(items);
            finished();
        });
    }
}

void AddonManager::enrich(const QVariantList &items, std::function<void(QVariantList)> done)
{
    m_tmdb->enrichList(QJsonArray::fromVariantList(items), [done](QJsonArray out) { done(out.toVariantList()); });
}

// ---------------------------------------------------------------- meta

void AddonManager::loadMeta(const QString &type, const QString &id, const QJSValue &callback)
{
    QJSValue cb = callback;
    loadMeta(type, id, std::function<void(QVariant)>([this, cb](QVariant m) { call(cb, {m}); }));
}

void AddonManager::shrink()
{
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    m_streams.removeIf([now](auto it) { return it.value()->done && now > it.value()->until; });
    m_where.removeIf([now](auto it) { return now - it.value().at > 10 * 60 * 1000; });
    // Titles' details: the last ones opened. (A series' can be a thousand
    // episodes long.)
    QList<qint64> when;
    for (const MetaEntry &e : std::as_const(m_metaCache))
        when << e.at;
    std::sort(when.begin(), when.end(), std::greater<>());
    const qint64 since = qMax(now - 30 * 60 * 1000, when.value(9, 0));
    m_metaCache.removeIf([since](auto it) { return it.value().at < since; });
}

void AddonManager::prefetchMeta(const QString &type, const QString &id)
{
    if (!id.isEmpty())
        loadMeta(type, id, std::function<void(QVariant)>([](QVariant) {}));
}

void AddonManager::loadMeta(const QString &type, const QString &id, std::function<void(QVariant)> done)
{
    const QString key = type + QLatin1Char('|') + id;
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    auto hit = m_metaCache.constFind(key);
    if (hit != m_metaCache.constEnd() && now - hit->at < 30 * 60 * 1000) {
        done(hit->meta);
        return;
    }
    // Already on its way (prefetched): wait for that answer.
    auto waiting = m_metaWaiting.find(key);
    if (waiting != m_metaWaiting.end()) {
        waiting->append(done);
        return;
    }
    m_metaWaiting.insert(key, {done});
    auto cb = [this, key](QVariant m) {
        if (m.isValid()) {
            if (m_metaCache.size() > 40) {
                // Drop the oldest.
                auto oldest = m_metaCache.begin();
                for (auto it = m_metaCache.begin(); it != m_metaCache.end(); ++it)
                    if (it->at < oldest->at)
                        oldest = it;
                m_metaCache.erase(oldest);
            }
            m_metaCache.insert(key, {m, QDateTime::currentMSecsSinceEpoch()});
        }
        const auto callers = m_metaWaiting.take(key);
        for (const auto &c : callers)
            c(m);
    };
    // Ask each add-on that handles this id in order; the first answer wins.
    auto candidates = std::make_shared<QList<Addon>>();
    for (const Addon &a : m_addons)
        if (supports(a.manifest, "meta", type, id))
            candidates->append(a);

    auto tryNext = std::make_shared<std::function<void(int)>>();
    *tryNext = [this, candidates, tryNext, cb, type, id](int i) {
        if (i >= candidates->size()) {
            cb(QVariant());
            *tryNext = nullptr; // break the reference cycle
            return;
        }
        getJson(resourceUrl(candidates->at(i), "meta", type, id), [=](QJsonObject o, QString) {
            const QJsonObject meta = o["meta"].toObject();
            if (meta.isEmpty()) {
                (*tryNext)(i + 1);
                return;
            }
            m_tmdb->enrichOne(meta, [=](QJsonObject m) {
                cb(m.toVariantMap());
                *tryNext = nullptr;
            });
        });
    };
    (*tryNext)(0);
}

// ---------------------------------------------------------------- for you

void AddonManager::newEpisodes(const QVariantList &series, const QJSValue &callback)
{
    QJSValue cb = callback;
    QStringList ids;
    for (const QVariant &v : series)
        ids << v.toMap().value("id").toString();
    const QString key = ids.join(QLatin1Char(','));
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    if (key == m_newEpisodesKey && now - m_newEpisodesAt < 6 * 3600 * 1000) {
        call(cb, {QVariant(m_newEpisodes)});
        return;
    }
    if (ids.isEmpty()) {
        call(cb, {QVariant(QVariantList())});
        return;
    }
    auto found = std::make_shared<QList<QVariantMap>>();
    auto left = std::make_shared<int>(ids.size());
    const QDateTime today = QDateTime::currentDateTimeUtc();
    for (const QString &id : ids) {
        loadMeta(QStringLiteral("series"), id, std::function<void(QVariant)>([=](QVariant v) {
            QVariantMap meta = v.toMap();
            QVariantMap best;
            QDateTime bestAt;
            for (const QVariant &ev : meta.value("videos").toList()) {
                const QVariantMap e = ev.toMap();
                if (e.value("season").toInt() <= 0)
                    continue;
                const QDateTime at = QDateTime::fromString(e.value("released").toString(), Qt::ISODate);
                if (!at.isValid() || at > today || at.daysTo(today) > 30)
                    continue;
                if (!bestAt.isValid() || at > bestAt) {
                    bestAt = at;
                    best = QVariantMap{{"id", e.value("id")}, {"season", e.value("season").toInt()},
                                       {"episode", e.value("episode").toInt()}, {"released", at.toMSecsSinceEpoch()}};
                }
            }
            if (!best.isEmpty()) {
                meta.remove("videos");   // heavy, and the detail page reloads it
                meta["type"] = QStringLiteral("series");
                meta["newEpisode"] = best;
                found->append(meta);
            }
            if (--*left > 0)
                return;
            std::sort(found->begin(), found->end(), [](const QVariantMap &a, const QVariantMap &b) {
                return a.value("newEpisode").toMap().value("released").toLongLong()
                       > b.value("newEpisode").toMap().value("released").toLongLong();
            });
            QVariantList out;
            for (const QVariantMap &m : *found)
                out << m;
            m_newEpisodes = out;
            m_newEpisodesKey = key;
            m_newEpisodesAt = QDateTime::currentMSecsSinceEpoch();
            call(cb, {QVariant(out)});
        }));
    }
}

void AddonManager::whereToWatch(const QString &type, const QString &id, const QJSValue &callback)
{
    QJSValue cb = callback;
    const bool series = type == QLatin1String("series");
    if (!id.startsWith(QLatin1String("tt")) || (!series && type != QLatin1String("movie"))) {
        call(cb, {QVariant(QVariantList())});
        return;
    }
    const QString key = type + QLatin1Char('|') + id;
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    auto known = m_where.constFind(key);
    if (known != m_where.constEnd() && now - known->at < 24 * 3600 * 1000) {
        call(cb, {QVariant(known->list)});
        return;
    }
    // A series is asked about its first episode: WatchHub answers per video.
    const QString url = QStringLiteral("https://watchhub.strem.io/stream/%1/%2.json")
                            .arg(type, series ? id + QStringLiteral(":1:1") : id);
    getJson(url, [this, cb, key](QJsonObject o, QString err) mutable {
        QVariantList out;
        QSet<QString> seen;
        for (const QJsonValue &v : o["streams"].toArray()) {
            const QJsonObject s = v.toObject();
            const QString name = s["name"].toString().trimmed();
            if (name.isEmpty() || seen.contains(name.toLower()))
                continue;
            seen.insert(name.toLower());
            out << QVariantMap{{"name", name}, {"kind", s["title"].toString()},
                               {"url", s["externalUrl"].toString()}};
        }
        if (err.isEmpty())
            m_where.insert(key, Where{out, QDateTime::currentMSecsSinceEpoch()});
        call(cb, {QVariant(out)});
    });
}

void AddonManager::recommendFor(const QString &type, const QString &id, const QStringList &exclude,
                                const QJSValue &callback)
{
    QJSValue cb = callback;
    loadMeta(type, id, std::function<void(QVariant)>([=](QVariant v) {
        const QStringList genres = v.toMap().value("genres").toStringList();
        // The most telling genre first: broad ones only when nothing else.
        static const QStringList broad{QStringLiteral("Drama"), QStringLiteral("Comedy"),
                                       QStringLiteral("Action"), QStringLiteral("Adventure")};
        QStringList order;
        for (const QString &g : genres)
            if (!broad.contains(g))
                order << g;
        for (const QString &g : genres)
            if (broad.contains(g))
                order << g;
        for (const QString &g : order) {
            const QVariantList cats = boardCatalogs(type, g);
            if (cats.isEmpty())
                continue;
            const QVariantMap c = cats.first().toMap();
            loadCatalog(c.value("addon").toString(), type, c.value("id").toString(), 0,
                        std::function<void(QVariantList)>([=](QVariantList items) {
                            QVariantList out;
                            for (const QVariant &it : items)
                                if (!exclude.contains(it.toMap().value("id").toString()))
                                    out << it;
                            call(cb, {QVariantMap{{"genre", g}, {"items", out}}});
                        }), g);
            return;
        }
        call(cb, {QVariantMap{{"genre", QString()}, {"items", QVariantList()}}});
    }));
}

// ---------------------------------------------------------------- streams

// A torrent's name as 40 hexadecimal digits (some add-ons write it in base
// 32); empty when it is no such thing.
static QString torrentName(QString hash)
{
    hash = hash.trimmed().toLower();
    static const QRegularExpression hex(QStringLiteral("^[0-9a-f]{40}$")), b32(QStringLiteral("^[a-z2-7]{32}$"));
    if (hex.match(hash).hasMatch())
        return hash;
    if (!b32.match(hash).hasMatch())
        return {};
    QByteArray out;
    quint32 bits = 0;
    int n = 0;
    for (const QChar c : std::as_const(hash)) {
        bits = (bits << 5) | quint32(c.isDigit() ? c.unicode() - '2' + 26 : c.unicode() - 'a');
        n += 5;
        if (n >= 8) {
            n -= 8;
            out.append(char((bits >> n) & 0xFF));
        }
    }
    return QString::fromLatin1(out.toHex());
}

// Filmed in a cinema, or a copy that left the studio before its time: never
// a copy anyone may give, so it is not shown nor played, whoever offers it.
static bool neverLegal(const QJsonObject &s)
{
    static const QRegularExpression sizes(QStringLiteral("\\d+(?:[.,]\\d+)?\\s*(?:t|g|m|k)i?b(?:ps|/s)?\\b"));
    static const QRegularExpression endings(QStringLiteral("\\.(?:mkv|mp4|m4v|avi|ts|m2ts|mov|wmv|webm|srt)(?=[\\s)\\]\"]|$)"));
    static const QRegularExpression sure(QStringLiteral(
        "\\bhd-?cam(rip)?\\b|\\bcam-?rip\\b|\\bhd-?ts\\b|\\b(hd)?ts-?rip\\b|telesync|telecine|\\bhdtc\\b|screener|\\bdvdscr\\b|workprint"));
    // (Short words that also mean other things: not when it says it is
    // something else.)
    static const QRegularExpression maybe(QStringLiteral("\\b(?:cam|ts|tc|scr|r5|p(?:re)?-?dvd(?:rip)?)\\b"));
    static const QRegularExpression other(QStringLiteral("remux|blu-?ray|\\bb[dr]-?rip|web-?dl|\\bweb\\b|web-?rip|amzn|\\bnf\\b|dsnp|hmax|atvp|hdtv"));
    QString t = (s["name"].toString() + QLatin1String(" \n ") + s["title"].toString() + QLatin1String(" \n ") + s["description"].toString()
                 + QLatin1String(" \n ") + s["behaviorHints"].toObject()["filename"].toString()).toLower();
    t.replace(sizes, QStringLiteral(" "));
    t.replace(endings, QStringLiteral(" "));
    return sure.match(t).hasMatch() || (maybe.match(t).hasMatch() && !other.match(t).hasMatch());
}

QJsonObject AddonManager::toStream(const QJsonObject &s, const QString &addonName, const QString &server, const QByteArray &engineKey)
{
    if (neverLegal(s))
        return {};
    QString url, kind, key;
    if (s["url"].toString().startsWith(QLatin1String("magnet:"))) {
        // A torrent given as a magnet link: the same as any other.
        const QUrlQuery q(QUrl(s["url"].toString()));
        QJsonObject t = s;
        t.remove("url");
        t["infoHash"] = q.queryItemValue("xt").section(QLatin1Char(':'), -1);
        QJsonArray from;
        for (const QString &tr : q.allQueryItemValues("tr", QUrl::FullyDecoded))
            from.append(QStringLiteral("tracker:") + tr);
        t["sources"] = from;
        return toStream(t, addonName, server, engineKey);
    }
    if (s.contains("url")) {
        url = s["url"].toString();
        kind = QStringLiteral("url");
        // Only addresses of the network (never the device's own files).
        static const QRegularExpression net(QStringLiteral("^(https?|rtmp[a-z]?|rtsps?|rtp|udp|srt|mms[a-z]?|ftps?)://"),
                                            QRegularExpression::CaseInsensitiveOption);
        if (!net.match(url).hasMatch())
            return {};
    } else if (s.contains("infoHash")) {
        const QString hash = torrentName(s["infoHash"].toString());
        if (hash.isEmpty())
            return {};
        if (server.isEmpty())
            return {};
        // -1: no file given, the engine picks the biggest video file.
        const int idx = s.contains("fileIdx") && !s["fileIdx"].isNull() ? s["fileIdx"].toInt() : -1;
        url = server + QLatin1Char('/') + hash + QLatin1Char('/') + QString::number(idx);
        key = QStringLiteral("t:") + hash + QLatin1Char('/') + QString::number(idx);
        // (The app's own engine only opens what the app asks for.)
        QStringList trackers;
        const QString host = QUrl(server).host();
        if (host == QLatin1String("127.0.0.1") || host == QLatin1String("localhost"))
            trackers << QStringLiteral("k=") + TorrentEngine::keyFor(engineKey, hash);
        for (const QJsonValue &v : s["sources"].toArray()) {
            const QString src = v.toString();
            if (src.startsWith(QLatin1String("tracker:")))
                trackers << QStringLiteral("tr=") + QString::fromUtf8(QUrl::toPercentEncoding(src.mid(8)));
        }
        if (!trackers.isEmpty())
            url += QLatin1Char('?') + trackers.mid(0, 21).join(QLatin1Char('&'));
        kind = QStringLiteral("torrent");
    } else if (s.contains("ytId")) {
        url = QStringLiteral("https://www.youtube.com/watch?v=") + s["ytId"].toString();
        kind = QStringLiteral("youtube");
    } else {
        return {}; // externalUrl and others cannot be played here
    }

    QStringList headers;
    const QJsonObject hints = s["behaviorHints"].toObject();
    const QJsonObject req = hints["proxyHeaders"].toObject()["request"].toObject();
    for (auto it = req.begin(); it != req.end(); ++it)
        headers << it.key() + QStringLiteral(": ") + it.value().toString();

    QString title = s["title"].toString();
    if (title.isEmpty())
        title = s["description"].toString();
    // The same source next time, even when its address changes every time.
    if (key.isEmpty())
        key = QStringLiteral("u:") + addonName + QLatin1Char('|') + s["name"].toString() + QLatin1Char('|') + title
              + QLatin1Char('|') + hints["filename"].toString() + (title.isEmpty() ? url : QString());
    return {
        {"key", key},
        {"size", hints["videoSize"].toDouble()},
        {"file", hints["filename"].toString()},
        {"binge", hints["bingeGroup"].toString()},
        {"addonName", addonName},
        {"name", s["name"].toString().isEmpty() ? addonName : s["name"].toString()},
        {"title", title},
        {"url", url},
        {"kind", kind},
        {"headers", QJsonArray::fromStringList(headers)},
    };
}

void AddonManager::loadStreams(const QString &type, const QString &videoId, const QJSValue &onGroup,
                               const QJSValue &onDone)
{
    auto p = std::make_shared<Pieces>();
    p->give = onGroup;
    p->end = onDone;
    loadStreams(type, videoId, std::function<void(QVariantMap)>([this, p](QVariantMap m) {
        // Each one is looked at by the page (what it is, how good it is),
        // and an add-on may bring hundreds: together they stop a TV for a
        // second. `more`: others of the same add-on come right behind.
        const QVariantList all = m["streams"].toList();
        for (qsizetype i = 0; i < all.size() || i == 0; i += 14)
            p->left.append(QVariantMap{{"addonName", m["addonName"]}, {"streams", all.mid(i, 14)}, {"more", i + 14 < all.size()},
                                       {"held", i ? 0 : m["held"].toInt()}});
        if (!p->busy)
            givePieces(p);
    }), std::function<void()>([this, p] {
        p->done = true;
        if (!p->busy)
            givePieces(p);
    }));
}

void AddonManager::givePieces(const std::shared_ptr<Pieces> &p)
{
    p->busy = !p->left.isEmpty();
    if (p->busy) {
        call(p->give, {p->left.takeFirst()});
        QTimer::singleShot(p->left.isEmpty() ? 0 : 6, this, [this, p] { givePieces(p); });
    } else if (p->done) {
        call(p->end, {});
    }
}

void AddonManager::aside(std::function<QVariant()> work, std::function<void(const QVariant &)> then)
{
    const int n = m_nextReading++;
    m_asideThen.insert(n, std::move(then));
    m_side.start([this, n, work = std::move(work)] {
        const QVariant got = work();
        QMetaObject::invokeMethod(this, [this, n, got] {
            if (const auto then = m_asideThen.take(n))
                then(got);
        }, Qt::QueuedConnection);
    });
}

// Torrents are off until the person turns them on: what an add-on found is
// then told only in number (`held`), so that they can be asked.
QVariantMap AddonManager::withoutTorrents(QVariantMap group) const
{
    if (m_settings->value("torrentsOn").toBool())
        return group;
    QVariantList streams = group["streams"].toList();
    const qsizetype all = streams.size();
    streams.removeIf([](const QVariant &v) { return v.toMap().value("kind") == QLatin1String("torrent"); });
    group["held"] = int(all - streams.size());
    group["streams"] = streams;
    return group;
}

void AddonManager::loadStreams(const QString &type, const QString &videoId, std::function<void(QVariantMap)> give,
                               std::function<void()> doneCb)
{
    const std::function<void(QVariantMap)> groupCb = [this, give](const QVariantMap &g) { give(withoutTorrents(g)); };
    const QString key = type + QLatin1Char('|') + videoId;
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    m_streams.removeIf([now](auto it) { return it.value()->done && now > it.value()->until; });
    std::shared_ptr<Streams> job = m_streams.value(key);
    if (job) {
        // What there is so far, then the rest as it comes.
        QTimer::singleShot(0, this, [job, groupCb, doneCb] {
            const QList<QVariantMap> sofar = job->groups;
            const bool done = job->done;
            if (!done)
                job->waiting.append({groupCb, doneCb});
            for (const QVariantMap &g : sofar)
                groupCb(g);
            if (done)
                doneCb();
        });
        return;
    }
    job = std::make_shared<Streams>();
    job->waiting.append({groupCb, doneCb});
    m_streams.insert(key, job);

    auto pending = std::make_shared<int>(0);
    auto troubles = std::make_shared<int>(0);
    auto finish = [this, job, key, troubles] {
        job->done = true;
        // Complete: good for ten minutes. An add-on did not answer: a
        // little while only. Nothing at all: not kept.
        job->until = QDateTime::currentMSecsSinceEpoch() + (*troubles ? 45 : 600) * 1000;
        if (job->groups.isEmpty() && m_streams.value(key) == job)
            m_streams.remove(key);
        const auto waiting = std::exchange(job->waiting, {});
        for (const auto &w : waiting)
            w.second();
    };
    for (const Addon &a : m_addons) {
        if (!supports(a.manifest, "stream", type, videoId))
            continue;
        ++*pending;
        const QString addonName = a.manifest["name"].toString();
        const QString url = resourceUrl(a, "stream", type, videoId);
        auto arrived = [this, job, addonName, pending, troubles, finish](const QJsonObject &o, const QString &error) {
            if (!error.isEmpty())
                ++*troubles;
            QString server = m_settings->value("streamingServer").toString().trimmed();
            while (server.endsWith(QLatin1Char('/')))
                server.chop(1);
            aside([list = o["streams"].toArray(), addonName, server, engineKey = m_settings->value("engineKey").toString().toLatin1()]() -> QVariant {
                QVariantList streams;
                for (const QJsonValue &v : list) {
                    const QJsonObject s = toStream(v.toObject(), addonName, server, engineKey);
                    if (!s.isEmpty())
                        streams.append(s.toVariantMap());
                    if (streams.size() >= 400)
                        break;
                }
                return streams;
            }, [job, addonName, pending, finish](const QVariant &got) {
                const QVariantList streams = got.toList();
                if (!streams.isEmpty()) {
                    const QVariantMap group{{"addonName", addonName}, {"streams", streams}};
                    job->groups.append(group);
                    const auto waiting = job->waiting;
                    for (const auto &w : waiting)
                        w.first(group);
                }
                if (--*pending == 0)
                    finish();
            });
        };
        QElapsedTimer clock;
        clock.start();
        getJson(url, [this, url, clock, arrived](QJsonObject o, QString error) {
            // A hiccup (it failed at once): one more time.
            if (!error.isEmpty() && error != QLatin1String("HTTP 404") && clock.elapsed() < 6000) {
                QTimer::singleShot(600, this, [this, url, arrived] {
                    getJson(url, [arrived](QJsonObject o2, QString error2) { arrived(o2, error2); });
                });
                return;
            }
            arrived(o, error);
        });
    }
    if (*pending == 0)
        QTimer::singleShot(0, this, finish);
}

void AddonManager::checkLink(const QString &url, const QStringList &headers, const QJSValue &callback)
{
    QJSValue cb = callback;
    if (!QUrl(url).scheme().startsWith(QLatin1String("http"))) {
        QTimer::singleShot(0, this, [this, cb] { call(cb, {true}); });      // (only by opening it)
        return;
    }
    QNetworkRequest req = FilmNet::request(QUrl(url), headers, "bytes=0-4095");
    req.setAttribute(QNetworkRequest::CacheLoadControlAttribute, QNetworkRequest::AlwaysNetwork);
    req.setAttribute(QNetworkRequest::CacheSaveControlAttribute, false);
    QNetworkReply *reply = m_nam->get(req);
    reply->setReadBufferSize(64 * 1024);        // (some send it whole)
    auto told = std::make_shared<bool>(false);
    auto tell = [this, reply, cb, told](bool good) {
        if (std::exchange(*told, true))
            return;
        reply->deleteLater();
        if (!reply->isFinished())
            reply->abort();
        call(cb, {good});
    };
    auto look = [reply, tell](bool over) {
        const int code = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        if (over && reply->error() == QNetworkReply::InsecureRedirectError)
            return tell(true);              // (the player follows it; only not from here)
        if (code < 200 || code >= 300)
            return over ? tell(false) : void();
        const QByteArray start = reply->peek(4096);
        if (start.size() < 512 && !over)
            return;
        // A page that says what went wrong is no film; and a film is not
        // that small (they send a few seconds that say it).
        const QString type = reply->header(QNetworkRequest::ContentTypeHeader).toString().toLower();
        const QByteArray range = reply->rawHeader("Content-Range");
        const qint64 whole = code == 206 && range.contains('/') ? range.mid(range.lastIndexOf('/') + 1).toLongLong()
                           : code == 200 ? reply->header(QNetworkRequest::ContentLengthHeader).toLongLong() : 0;
        const QByteArray text = start.left(512).trimmed().toLower();
        if (text.startsWith("#extm3u") || text.contains("<mpd"))      // (a list of pieces: small, and a film)
            return tell(true);
        const bool page = type.startsWith(QLatin1String("text/html")) || type.contains(QLatin1String("json"))
                          || text.startsWith("<!doctype") || text.startsWith("<html") || text.startsWith('{');
        tell(!start.isEmpty() && !page && !(whole > 0 && whole < 4 * 1024 * 1024));
    };
    connect(reply, &QNetworkReply::readyRead, this, [look] { look(false); });
    connect(reply, &QNetworkReply::finished, this, [look] { look(true); });
    QTimer::singleShot(9000, reply, [tell] { tell(false); });
}

void AddonManager::loadSubtitles(const QString &type, const QString &videoId, const QJSValue &callback)
{
    QJSValue cb = callback;
    loadSubtitles(type, videoId, std::function<void(QVariantList)>([this, cb](QVariantList l) { call(cb, {QVariant(l)}); }));
}

void AddonManager::loadSubtitlesFor(const QString &type, const QString &videoId, const QString &filename,
                                    double size, const QJSValue &callback)
{
    QStringList parts;
    if (size > 0)
        parts << QStringLiteral("videoSize=") + QString::number(qint64(size));
    // Only a real file name (not an address or a number).
    const QString name = filename.section(QLatin1Char('/'), -1).section(QLatin1Char('?'), 0, 0);
    if (name.contains(QLatin1Char('.')) && name.size() > 4)
        parts << QStringLiteral("filename=") + QString::fromUtf8(QUrl::toPercentEncoding(name));
    QJSValue cb = callback;
    const QString extra = parts.join(QLatin1Char('&'));
    // There are hundreds, in every language: the page gets the ones it may
    // choose from.
    const auto give = [this, cb](const QVariantList &all) {
        QString both = m_settings->value("subLang").toString() + QLatin1Char(',') + m_settings->value("subLang2").toString();
        const QStringList wanted = both.remove(QLatin1Char(' ')).split(QLatin1Char(','), Qt::SkipEmptyParts);
        QHash<QString, int> had;
        QVariantList some;
        for (const QVariant &v : all) {
            const QString lang = v.toMap().value("lang").toString();
            if (had[lang]++ < (wanted.contains(lang) ? 40 : 6))
                some.append(v);
        }
        call(cb, {QVariant(some)});
    };
    loadSubtitles(type, videoId, std::function<void(QVariantList)>([this, give, type, videoId, extra](QVariantList l) {
        if (!l.isEmpty() || extra.isEmpty()) {
            give(l);
            return;
        }
        // Nothing with the file's details: ask again without them.
        loadSubtitles(type, videoId, std::function<void(QVariantList)>(give));
    }), extra);
}

void AddonManager::fetchSubtitle(const QString &url, const QJSValue &callback)
{
    QJSValue cb = callback;
    const QUrl u(url);
    if (!u.isValid() || !(u.scheme() == QLatin1String("http") || u.scheme() == QLatin1String("https"))) {
        call(cb, {QString()});
        return;
    }
    const QString dir = Paths::cacheDir() + QStringLiteral("/subs");
    const QString base = dir + QLatin1Char('/')
        + QString::fromLatin1(QCryptographicHash::hash(url.toUtf8(), QCryptographicHash::Sha1).toHex().left(20));
    // (Reading, cleaning and writing them is done on the side: they are ten
    // or so, right when the film opens.)
    const bool clean = m_settings->value("subClean").toBool();
    aside([dir, base, clean]() -> QVariant {
        QDir().mkpath(dir);
        // Once a run: files older than a month go.
        static std::atomic<bool> pruned{false};
        if (!pruned.exchange(true)) {
            const QDateTime old = QDateTime::currentDateTime().addDays(-30);
            for (const QFileInfo &fi : QDir(dir).entryInfoList(QDir::Files))
                if (fi.lastModified() < old)
                    QFile::remove(fi.absoluteFilePath());
        }
        for (const char *ext : {".srt", ".vtt", ".ass", ".ssa", ".sub"}) {
            const QString have = base + QLatin1String(ext);
            if (QFileInfo(have).size() > 0)
                return clean ? onlySpeech(have) : have;
        }
        return QString();
    }, [this, cb, u, base, clean](const QVariant &had) {
        if (!had.toString().isEmpty()) {
            call(cb, {had.toString()});
            return;
        }
        QNetworkRequest req(u);
        req.setTransferTimeout(15000);
        req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);
        QNetworkReply *reply = m_nam->get(req);
        connect(reply, &QNetworkReply::finished, this, [this, reply, cb, base, clean, u] {
            reply->deleteLater();
            const QByteArray data = reply->readAll();
            if (reply->error() != QNetworkReply::NoError || data.trimmed().isEmpty() || data.size() > 8 * 1024 * 1024) {
                qWarning("PrivaTV: subtitle download failed (%s): %s", qPrintable(u.host()),
                         qPrintable(reply->errorString()));
                call(cb, {QString()});
                return;
            }
            aside([data, base, clean, path = u.path().toLower()]() -> QVariant {
                const QString file = keepSubtitle(data, base, path);
                return clean && !file.isEmpty() ? onlySpeech(file) : file;
            }, [this, cb](const QVariant &file) { call(cb, {file.toString()}); });
        });
    });
}

// Written whole or not at all (another one may be reading it).
static bool put(const QString &file, const QByteArray &text)
{
    static std::atomic<int> n{0};
    const QString part = file + QStringLiteral(".part%1").arg(++n);
    QFile f(part);
    const bool ok = f.open(QIODevice::WriteOnly | QIODevice::Truncate) && f.write(text) == text.size() && f.flush();
    f.close();
    if (ok && std::rename(QFile::encodeName(part).constData(), QFile::encodeName(file).constData()) == 0)
        return true;
    QFile::remove(part);
    return false;
}

// A subtitle that arrived, in a file (its name) with its letters right.
QString AddonManager::keepSubtitle(QByteArray data, const QString &base, const QString &path)
{
    // Letters: anything that is not UTF-8 is taken as Windows-1252
    // (what most Portuguese .srt files without UTF-8 are in).
    if (data.startsWith("\xEF\xBB\xBF"))
        data.remove(0, 3);
    QStringDecoder utf8(QStringDecoder::Utf8, QStringDecoder::Flag::Stateless);
    QString text = utf8.decode(data);
    if (utf8.hasError()) {
        QStringDecoder latin(QStringDecoder::Latin1);
        text = latin.decode(data);
        static const char16_t cp1252[32] = {
            0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160,
            0x2039, 0x0152, 0x8D, 0x017D, 0x8F, 0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022,
            0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178};
        for (QChar &c : text)
            if (c.unicode() >= 0x80 && c.unicode() < 0xA0)
                c = QChar(cp1252[c.unicode() - 0x80]);
    }
    // Which format: the address, else what the file starts with.
    const QString head = text.left(400).trimmed();
    QString ext = QStringLiteral(".srt");
    if (path.endsWith(QLatin1String(".vtt")) || head.startsWith(QLatin1String("WEBVTT")))
        ext = QStringLiteral(".vtt");
    else if (head.startsWith(QLatin1String("[Script Info]"), Qt::CaseInsensitive))
        ext = path.endsWith(QLatin1String(".ssa")) ? QStringLiteral(".ssa") : QStringLiteral(".ass");
    else if (head.startsWith(QLatin1Char('{')))
        ext = QStringLiteral(".sub");
    return put(base + ext, text.toUtf8()) ? base + ext : QString();
}

// The same subtitle without the sounds and names told in it, in a file next
// to it (the .ass ones mpv cleans by itself).
QString AddonManager::onlySpeech(const QString &file)
{
    if (!file.endsWith(QLatin1String(".srt")) && !file.endsWith(QLatin1String(".vtt")))
        return file;
    const QString clean = file.chopped(4) + QStringLiteral("-c") + file.right(4);
    if (QFileInfo(clean).size() > 0)
        return clean;
    QFile in(file);
    if (!in.open(QIODevice::ReadOnly))
        return file;
    const QByteArray text = SubClean::file(QString::fromUtf8(in.readAll())).toUtf8();
    return text.size() > 1 && put(clean, text) ? clean : file;
}

void AddonManager::loadSubtitles(const QString &type, const QString &videoId, std::function<void(QVariantList)> cb,
                                 const QString &extra)
{
    struct State {
        int pending = 0;
        QVariantList subs;
        QSet<QString> had;
    };
    auto st = std::make_shared<State>();
    for (const Addon &a : m_addons) {
        if (!supports(a.manifest, "subtitles", type, videoId))
            continue;
        ++st->pending;
        getJson(resourceUrl(a, "subtitles", type, videoId, extra), [=](QJsonObject o, QString) {
            for (const QJsonValue &v : o["subtitles"].toArray()) {
                const QJsonObject s = v.toObject();
                const QString address = s["url"].toString();
                if (address.isEmpty() || st->had.contains(address))
                    continue;
                st->had.insert(address);
                st->subs.append(QVariantMap{{"url", address}, {"lang", s["lang"].toString()}, {"id", s["id"].toString()}});
            }
            if (--st->pending == 0)
                cb(st->subs);
        });
    }
    if (st->pending == 0)
        cb(QVariantList());
}
