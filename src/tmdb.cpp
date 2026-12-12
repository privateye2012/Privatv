#include "tmdb.h"
#include "paths.h"
#include "settings.h"

#include <QFile>
#include <QJSEngine>
#include <QJsonDocument>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QUrlQuery>
#include <memory>

static const char *kApi = "https://api.themoviedb.org/3";
static const char *kPosterBase = "https://image.tmdb.org/t/p/w342";
static const char *kBackdropBase = "https://image.tmdb.org/t/p/w780";
static const int kMaxWaitMs = 6000;

Tmdb::Tmdb(Settings *settings, QNetworkAccessManager *nam, QObject *parent)
    : QObject(parent), m_settings(settings), m_nam(nam)
{
    m_saveTimer.setSingleShot(true);
    m_saveTimer.setInterval(3000);
    connect(&m_saveTimer, &QTimer::timeout, this, [this] {
        QJsonObject root;
        for (auto it = m_cache.begin(); it != m_cache.end(); ++it) {
            const Entry &e = it.value();
            root.insert(it.key(), QJsonObject{{"t", e.title}, {"o", e.overview}, {"p", e.poster},
                                              {"b", e.background}, {"i", double(e.tmdbId)},
                                              {"tv", e.isTv}, {"m", e.miss}});
        }
        QFile f(Paths::cacheDir() + QStringLiteral("/tmdb-cache.json"));
        if (f.open(QIODevice::WriteOnly))
            f.write(QJsonDocument(root).toJson(QJsonDocument::Compact));
    });
    loadCache();
    connect(m_settings, &Settings::valueChanged, this, [this](const QString &key) {
        if (key == QLatin1String("tmdbKey"))
            emit enabledChanged();
    });
}

bool Tmdb::enabled() const
{
    return !m_settings->value("tmdbKey").toString().trimmed().isEmpty();
}

QString Tmdb::language() const
{
    QString l = m_settings->value("contentLanguage").toString();
    return l.isEmpty() ? QStringLiteral("pt-PT") : l;
}

QString Tmdb::cacheKey(const QString &id) const
{
    return language() + QLatin1Char('|') + id;
}

void Tmdb::loadCache()
{
    QFile f(Paths::cacheDir() + QStringLiteral("/tmdb-cache.json"));
    if (!f.open(QIODevice::ReadOnly))
        return;
    const QJsonObject root = QJsonDocument::fromJson(f.readAll()).object();
    for (auto it = root.begin(); it != root.end(); ++it) {
        const QJsonObject o = it.value().toObject();
        m_cache.insert(it.key(), Entry{o["t"].toString(), o["o"].toString(), o["p"].toString(),
                                       o["b"].toString(), qint64(o["i"].toDouble()), o["tv"].toBool(),
                                       o["m"].toBool()});
    }
}

void Tmdb::scheduleSave()
{
    if (!m_saveTimer.isActive())
        m_saveTimer.start();
}

static bool supportedId(const QString &id)
{
    return id.startsWith(QLatin1String("tt")) || id.startsWith(QLatin1String("tmdb:"));
}

void Tmdb::lookup(const QString &id, const QString &type, std::function<void()> done)
{
    const QString key = m_settings->value("tmdbKey").toString().trimmed();
    const bool isSeries = type == QLatin1String("series") || type == QLatin1String("tv");

    QUrl url;
    if (id.startsWith(QLatin1String("tmdb:"))) {
        url = QUrl(QString::fromLatin1(kApi) + (isSeries ? "/tv/" : "/movie/") + id.mid(5));
    } else {
        url = QUrl(QString::fromLatin1(kApi) + "/find/" + id);
    }
    QUrlQuery q;
    q.addQueryItem("language", language());
    if (!id.startsWith(QLatin1String("tmdb:")))
        q.addQueryItem("external_source", "imdb_id");
    // Accept both the short "API key" and the long "read access token".
    const bool bearer = key.startsWith(QLatin1String("eyJ"));
    if (!bearer)
        q.addQueryItem("api_key", key);
    url.setQuery(q);

    QNetworkRequest req(url);
    if (bearer)
        req.setRawHeader("Authorization", "Bearer " + key.toUtf8());
    req.setTransferTimeout(kMaxWaitMs);

    const QString ck = cacheKey(id);
    QNetworkReply *reply = m_nam->get(req);
    connect(reply, &QNetworkReply::finished, this, [this, reply, ck, isSeries, done] {
        reply->deleteLater();
        Entry e;
        if (reply->error() == QNetworkReply::NoError) {
            QJsonObject o = QJsonDocument::fromJson(reply->readAll()).object();
            bool tv = isSeries;
            if (o.contains("movie_results") || o.contains("tv_results")) {
                QJsonArray a = o[isSeries ? "tv_results" : "movie_results"].toArray();
                if (a.isEmpty()) {
                    a = o[isSeries ? "movie_results" : "tv_results"].toArray();
                    tv = !isSeries;
                }
                o = a.isEmpty() ? QJsonObject() : a.first().toObject();
            }
            if (o.isEmpty()) {
                e.miss = true;
            } else {
                e.title = o.value(o.contains("title") ? "title" : "name").toString();
                e.tmdbId = qint64(o["id"].toDouble());
                e.isTv = tv;
                e.overview = o["overview"].toString();
                const QString p = o["poster_path"].toString();
                const QString b = o["backdrop_path"].toString();
                if (!p.isEmpty())
                    e.poster = QString::fromLatin1(kPosterBase) + p;
                if (!b.isEmpty())
                    e.background = QString::fromLatin1(kBackdropBase) + b;
            }
            m_cache.insert(ck, e);
            scheduleSave();
        } else if (reply->error() == QNetworkReply::ContentNotFoundError) {
            e.miss = true;
            m_cache.insert(ck, e);
            scheduleSave();
        }
        done();
    });
}

QJsonObject Tmdb::apply(QJsonObject item) const
{
    const QString id = item["id"].toString();
    auto it = m_cache.constFind(cacheKey(id));
    if (it == m_cache.constEnd() || it->miss)
        return item;
    if (!it->title.isEmpty())
        item["name"] = it->title;
    if (!it->overview.isEmpty())
        item["description"] = it->overview;
    if (!it->poster.isEmpty())
        item["poster"] = it->poster;
    if (!it->background.isEmpty())
        item["background"] = it->background;
    return item;
}

void Tmdb::enrichList(const QJsonArray &items, std::function<void(QJsonArray)> done)
{
    if (!enabled()) {
        done(items);
        return;
    }
    struct State {
        int pending = 0;
        bool finished = false;
        QJsonArray items;
        std::function<void(QJsonArray)> done;
    };
    auto st = std::make_shared<State>();
    st->items = items;
    st->done = std::move(done);

    auto finish = [this, st] {
        if (st->finished)
            return;
        st->finished = true;
        QJsonArray out;
        for (const QJsonValue &v : st->items)
            out.append(apply(v.toObject()));
        st->done(out);
    };

    for (const QJsonValue &v : items) {
        const QJsonObject o = v.toObject();
        const QString id = o["id"].toString();
        if (!supportedId(id) || m_cache.contains(cacheKey(id)))
            continue;
        ++st->pending;
        lookup(id, o["type"].toString(), [st, finish] {
            if (--st->pending == 0)
                finish();
        });
    }
    if (st->pending == 0) {
        finish();
        return;
    }
    // Never keep the screen waiting on a slow lookup.
    QTimer::singleShot(kMaxWaitMs, this, finish);
}

void Tmdb::enrichOne(const QJsonObject &item, std::function<void(QJsonObject)> done)
{
    enrichList(QJsonArray{item}, [done](QJsonArray a) { done(a.first().toObject()); });
}

void Tmdb::trailer(const QString &type, const QString &id, const QJSValue &callback)
{
    QJSValue cb = callback;
    auto fail = [this, cb]() mutable {
        if (cb.isCallable() && m_engine)
            cb.call({QJSValue(QJSValue::NullValue)});
    };
    if (!enabled() || !supportedId(id)) {
        fail();
        return;
    }
    QStringList langs{language(), QStringLiteral("pt-BR"), QStringLiteral("en-US")};
    langs.removeDuplicates();
    auto go = [this, id, langs, cb, fail]() mutable {
        auto it = m_cache.constFind(cacheKey(id));
        if (it == m_cache.constEnd() || it->miss || it->tmdbId == 0) {
            fail();
            return;
        }
        findVideos(it->tmdbId, it->isTv, langs, cb);
    };
    if (m_cache.contains(cacheKey(id)))
        go();
    else
        lookup(id, type, go);
}

void Tmdb::findVideos(qint64 tmdbId, bool isTv, QStringList languages, QJSValue cb)
{
    if (languages.isEmpty()) {
        if (cb.isCallable())
            cb.call({QJSValue(QJSValue::NullValue)});
        return;
    }
    const QString lang = languages.takeFirst();
    const QString key = m_settings->value("tmdbKey").toString().trimmed();
    QUrl url(QString::fromLatin1(kApi) + (isTv ? "/tv/" : "/movie/") + QString::number(tmdbId) + "/videos");
    QUrlQuery q;
    q.addQueryItem("language", lang);
    const bool bearer = key.startsWith(QLatin1String("eyJ"));
    if (!bearer)
        q.addQueryItem("api_key", key);
    url.setQuery(q);
    QNetworkRequest req(url);
    if (bearer)
        req.setRawHeader("Authorization", "Bearer " + key.toUtf8());
    req.setTransferTimeout(kMaxWaitMs);
    QNetworkReply *reply = m_nam->get(req);
    connect(reply, &QNetworkReply::finished, this, [=] {
        reply->deleteLater();
        const QJsonArray results = QJsonDocument::fromJson(reply->readAll())["results"].toArray();
        // Prefer an official trailer, then any trailer, then a teaser.
        QJsonObject best;
        int bestScore = -1;
        for (const QJsonValue &v : results) {
            const QJsonObject r = v.toObject();
            if (r["site"].toString() != QLatin1String("YouTube"))
                continue;
            int score = 0;
            if (r["type"].toString() == QLatin1String("Trailer"))
                score += 4;
            else if (r["type"].toString() == QLatin1String("Teaser"))
                score += 2;
            else
                continue;
            if (r["official"].toBool())
                score += 1;
            if (score > bestScore) {
                bestScore = score;
                best = r;
            }
        }
        if (best.isEmpty()) {
            findVideos(tmdbId, isTv, languages, cb);
            return;
        }
        if (cb.isCallable() && m_engine)
            cb.call({m_engine->toScriptValue(QVariantMap{{"key", best["key"].toString()},
                                                         {"name", best["name"].toString()},
                                                         {"language", lang}})});
    });
}
