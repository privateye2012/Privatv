#include "tmdb.h"
#include "paths.h"
#include "settings.h"
#include "translator.h"

#include <QFile>
#include <QJSEngine>
#include <QJsonDocument>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QProcess>
#include <QThreadPool>
#include <QMutex>
#include <QRegularExpression>
#include <QSet>
#include <QStandardPaths>
#include <QUrlQuery>
#include <memory>

static const char *kApi = "https://api.themoviedb.org/3";
static const char *kPosterBase = "https://image.tmdb.org/t/p/w342";
static const char *kBackdropBase = "https://image.tmdb.org/t/p/w780";
static const int kMaxWaitMs = 6000;
// Bumped when what is cached changes, so old entries are fetched again.
static const char *kCacheVersion = "v2|";

// ---------------------------------------------------------------- helpers

// Lower case, no accents, only letters and digits separated by one space.
static QString plain(const QString &s)
{
    const QString d = s.normalized(QString::NormalizationForm_D).toLower();
    QString out;
    out.reserve(d.size());
    for (const QChar c : d) {
        if (c.category() == QChar::Mark_NonSpacing)
            continue;
        out += c.isLetterOrNumber() ? c : QChar(' ');
    }
    return out.simplified();
}

static bool hasWords(const QString &haystack, const QString &needle)
{
    return (QLatin1Char(' ') + haystack + QLatin1Char(' ')).contains(QLatin1Char(' ') + needle + QLatin1Char(' '));
}

// The closest language when a text is missing in the chosen one.
static QString neighbour(const QString &lang)
{
    if (lang == QLatin1String("pt-PT")) return QStringLiteral("pt-BR");
    if (lang == QLatin1String("pt-BR")) return QStringLiteral("pt-PT");
    if (lang == QLatin1String("es-ES")) return QStringLiteral("es-MX");
    if (lang == QLatin1String("fr-FR")) return QStringLiteral("fr-CA");
    return QString();
}

static bool supportedId(const QString &id)
{
    return id.startsWith(QLatin1String("tt")) || id.startsWith(QLatin1String("tmdb:"));
}

// Shortens a text at the end of a sentence.
static QString clip(QString t, int max)
{
    t = t.trimmed();
    if (t.size() <= max)
        return t;
    const int dot = t.lastIndexOf(QLatin1String(". "), max);
    if (dot > max / 3)
        return t.left(dot + 1);
    const int sp = t.lastIndexOf(QLatin1Char(' '), max);
    return t.left(sp > 0 ? sp : max) + QStringLiteral("…");
}

// Picks a synopsis from a Wikipedia article in plain text: a short
// "Sinopse"/"Premissa" section if there is one, otherwise the first
// paragraph of the plot (the rest would give away the ending), otherwise
// the introduction.
static QString pickSynopsis(const QString &article)
{
    static const QRegularExpression head(QStringLiteral("^=+\\s*(.*?)\\s*=+\\s*$"),
                                         QRegularExpression::MultilineOption);
    QString intro;
    QList<QPair<QString, QString>> sections;
    QString title;
    int last = 0;
    bool first = true;
    auto it = head.globalMatch(article);
    while (it.hasNext()) {
        const auto m = it.next();
        const QString body = article.mid(last, m.capturedStart() - last);
        if (first)
            intro = body;
        else
            sections.append({title, body});
        first = false;
        title = m.captured(1);
        last = m.capturedEnd();
    }
    if (first)
        intro = article;
    else
        sections.append({title, article.mid(last)});

    auto paragraphs = [](const QString &body) {
        QStringList out;
        for (const QString &p : body.split(QLatin1Char('\n'), Qt::SkipEmptyParts))
            if (p.trimmed().size() > 40)
                out << p.trimmed();
        return out;
    };
    static const QStringList shortNames{"sinopse", "premissa", "resumo", "synopsis", "premise",
                                        "sinopsis", "resume", "argumento"};
    static const QStringList plotNames{"enredo", "trama", "plot", "historia", "intrigue",
                                       "argument", "storyline"};
    for (const auto &s : sections) {
        const QString n = plain(s.first);
        for (const QString &want : shortNames)
            if (n == want || n.startsWith(want + QLatin1Char(' '))) {
                const QStringList p = paragraphs(s.second);
                if (!p.isEmpty())
                    return clip(p.mid(0, 2).join(QLatin1Char('\n')), 700);
            }
    }
    for (const auto &s : sections) {
        const QString n = plain(s.first);
        for (const QString &want : plotNames)
            if (n == want || n.startsWith(want + QLatin1Char(' '))) {
                const QStringList p = paragraphs(s.second);
                if (!p.isEmpty())
                    return clip(p.first(), 600);
            }
    }
    const QStringList p = paragraphs(intro);
    return p.isEmpty() ? QString() : clip(p.mid(0, 2).join(QLatin1Char('\n')), 600);
}

// ---------------------------------------------------------------- cache

Tmdb::Tmdb(Settings *settings, QNetworkAccessManager *nam, QObject *parent)
    : QObject(parent), m_settings(settings), m_nam(nam), m_translator(new Translator(nam, this))
{
    m_saveTimer.setSingleShot(true);
    m_saveTimer.setInterval(3000);
    connect(&m_saveTimer, &QTimer::timeout, this, [this] {
        // (Hundreds of texts: made and written away from the screen's thread.)
        QThreadPool::globalInstance()->start([cache = m_cache, known = m_wiki, videos = m_trailers] {
            static QMutex one;
            QMutexLocker l(&one);
            QJsonObject root;
            for (auto it = cache.cbegin(); it != cache.cend(); ++it) {
                const Entry &e = it.value();
                root.insert(it.key(), QJsonObject{{"t", e.title}, {"o", e.overview}, {"p", e.poster},
                                                  {"b", e.background}, {"i", double(e.tmdbId)},
                                                  {"tv", e.isTv}, {"m", e.miss}});
            }
            Paths::write(Paths::cacheDir() + QStringLiteral("/tmdb-cache.json"), QJsonDocument(root).toJson(QJsonDocument::Compact));

            QJsonObject wiki, trailers;
            for (auto it = known.cbegin(); it != known.cend(); ++it)
                wiki.insert(it.key(), QJsonObject{{"t", it->text}, {"l", it->label}});
            for (auto it = videos.cbegin(); it != videos.cend(); ++it)
                trailers.insert(it.key(), QJsonObject::fromVariantMap(it.value()));
            Paths::write(Paths::cacheDir() + QStringLiteral("/language-cache.json"),
                         QJsonDocument(QJsonObject{{"wiki", wiki}, {"trailers", trailers}}).toJson(QJsonDocument::Compact));
        });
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
    return QLatin1String(kCacheVersion) + language() + QLatin1Char('|') + id;
}

void Tmdb::loadCache()
{
    QFile f(Paths::cacheDir() + QStringLiteral("/tmdb-cache.json"));
    if (f.open(QIODevice::ReadOnly)) {
        const QJsonObject root = QJsonDocument::fromJson(f.readAll()).object();
        // Automatic cleanup: a cache that grew too big is started afresh.
        if (root.size() > 4000)
            return;
        for (auto it = root.begin(); it != root.end(); ++it) {
            // Entries from older versions kept English synopses: drop them.
            if (!it.key().startsWith(QLatin1String(kCacheVersion)))
                continue;
            const QJsonObject o = it.value().toObject();
            m_cache.insert(it.key(), Entry{o["t"].toString(), o["o"].toString(), o["p"].toString(),
                                           o["b"].toString(), qint64(o["i"].toDouble()), o["tv"].toBool(),
                                           o["m"].toBool()});
        }
    }
    QFile g(Paths::cacheDir() + QStringLiteral("/language-cache.json"));
    if (g.open(QIODevice::ReadOnly)) {
        const QJsonObject root = QJsonDocument::fromJson(g.readAll()).object();
        const QJsonObject wiki = root["wiki"].toObject();
        for (auto it = wiki.begin(); it != wiki.end(); ++it)
            m_wiki.insert(it.key(), Wiki{it.value().toObject()["t"].toString(), it.value().toObject()["l"].toString()});
        const QJsonObject trailers = root["trailers"].toObject();
        for (auto it = trailers.begin(); it != trailers.end(); ++it)
            m_trailers.insert(it.key(), it.value().toObject().toVariantMap());
    }
}

void Tmdb::scheduleSave()
{
    if (!m_saveTimer.isActive())
        m_saveTimer.start();
}

// ---------------------------------------------------------------- TMDB

QNetworkRequest Tmdb::request(const QString &path, QUrlQuery q) const
{
    const QString key = m_settings->value("tmdbKey").toString().trimmed();
    // Accept both the short "API key" and the long "read access token".
    const bool bearer = key.startsWith(QLatin1String("eyJ"));
    if (!bearer)
        q.addQueryItem("api_key", key);
    QUrl url(QString::fromLatin1(kApi) + path);
    url.setQuery(q);
    QNetworkRequest req(url);
    if (bearer)
        req.setRawHeader("Authorization", "Bearer " + key.toUtf8());
    req.setTransferTimeout(kMaxWaitMs);
    return req;
}

void Tmdb::lookup(const QString &id, const QString &type, std::function<void()> done)
{
    const bool isSeries = type == QLatin1String("series") || type == QLatin1String("tv");
    QUrlQuery q;
    q.addQueryItem("language", language());
    QString path;
    if (id.startsWith(QLatin1String("tmdb:"))) {
        path = (isSeries ? "/tv/" : "/movie/") + id.mid(5);
    } else {
        path = "/find/" + id;
        q.addQueryItem("external_source", "imdb_id");
    }

    const QString ck = cacheKey(id);
    const QString alt = neighbour(language());
    QNetworkReply *reply = m_nam->get(request(path, q));
    connect(reply, &QNetworkReply::finished, this, [this, reply, ck, isSeries, alt, done] {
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
            // Not translated into pt-PT? Brazilian Portuguese is much closer
            // than the English the add-on gives (and the same for es/fr).
            if (!e.miss && e.overview.isEmpty() && !alt.isEmpty()) {
                QUrlQuery q2;
                q2.addQueryItem("language", alt);
                QNetworkReply *r2 = m_nam->get(request((e.isTv ? "/tv/" : "/movie/") + QString::number(e.tmdbId), q2));
                connect(r2, &QNetworkReply::finished, this, [this, r2, ck, e, done]() mutable {
                    r2->deleteLater();
                    if (r2->error() == QNetworkReply::NoError)
                        e.overview = QJsonDocument::fromJson(r2->readAll())["overview"].toString();
                    m_cache.insert(ck, e);
                    scheduleSave();
                    done();
                });
                return;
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

// ---------------------------------------------------------------- Wikipedia

// Tests point the Wikidata/Wikipedia requests at a local server.
QString Tmdb::wikidataApi()
{
    const QString t = qEnvironmentVariable("PRIVATV_WIKI_TEST");
    return t.isEmpty() ? QStringLiteral("https://www.wikidata.org/w/api.php") : t + "/wikidata/w/api.php";
}
QString Tmdb::wikipediaApi(const QString &lang)
{
    const QString t = qEnvironmentVariable("PRIVATV_WIKI_TEST");
    return t.isEmpty() ? QStringLiteral("https://%1.wikipedia.org/w/api.php").arg(lang)
                       : t + "/wiki-" + lang + "/w/api.php";
}

QString Tmdb::commonsPicture(const QString &file)
{
    const QString t = qEnvironmentVariable("PRIVATV_WIKI_TEST");
    return (t.isEmpty() ? QStringLiteral("https://commons.wikimedia.org") : t) + "/wiki/Special:FilePath/"
           + QString::fromLatin1(QUrl::toPercentEncoding(file)) + "?width=500";
}

void Tmdb::getJson(const QUrl &url, std::function<void(bool, QJsonObject)> done)
{
    QNetworkRequest req(url);
    // Wikimedia asks every client to identify itself (no personal data).
    req.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("JIMMY/1.0 (media centre)"));
    req.setTransferTimeout(8000);
    QNetworkReply *r = m_nam->get(req);
    connect(r, &QNetworkReply::finished, this, [r, done] {
        r->deleteLater();
        if (r->error() != QNetworkReply::NoError) {
            done(false, {});
            return;
        }
        done(true, QJsonDocument::fromJson(r->readAll()).object());
    });
}

void Tmdb::whoIs(const QString &name, std::function<void(QStringList)> done)
{
    const QString lang = language().section(QLatin1Char('-'), 0, 0);
    QUrl u(wikidataApi());
    u.setQuery(QUrlQuery{{"action", "wbsearchentities"}, {"format", "json"}, {"type", "item"}, {"limit", "6"},
                         {"search", QString::fromLatin1(QUrl::toPercentEncoding(name))}, {"language", lang}, {"uselang", lang}});
    getJson(u, [done](bool, const QJsonObject &o) {
        static const QRegularExpression item(QStringLiteral("^Q\\d+$"));
        QStringList out;
        for (const QJsonValue &v : o["search"].toArray())
            if (item.match(v["id"].toString()).hasMatch())
                out << QStringLiteral("wd:") + v["id"].toString();
        done(out);
    });
}

void Tmdb::sparql(const QString &query, std::function<void(QJsonArray)> done)
{
    const QString test = qEnvironmentVariable("PRIVATV_WIKI_TEST");
    QUrl u(test.isEmpty() ? QStringLiteral("https://query.wikidata.org/sparql") : test + QStringLiteral("/sparql"));
    u.setQuery(QUrlQuery{{"format", "json"}, {"query", QString::fromLatin1(QUrl::toPercentEncoding(query))}});
    getJson(u, [done](bool, const QJsonObject &o) { done(o["results"]["bindings"].toArray()); });
}

void Tmdb::wikiInfo(const QString &id, std::function<void(Wiki)> done)
{
    const QString lang = language().section(QLatin1Char('-'), 0, 0);
    const QString ck = lang + QLatin1Char('|') + id;
    auto cached = m_wiki.constFind(ck);
    if (cached != m_wiki.constEnd()) {
        done(*cached);
        return;
    }
    if (!id.startsWith(QLatin1String("tt"))) {
        done({});
        return;
    }
    // Several screens may ask at once: one lookup, every caller answered.
    auto &waiting = m_wikiWaiting[ck];
    waiting.append(done);
    if (waiting.size() > 1)
        return;
    auto finish = [this, ck](const Wiki &w, bool store) {
        if (store) {
            m_wiki.insert(ck, w);
            scheduleSave();
        }
        const auto callers = m_wikiWaiting.take(ck);
        for (const auto &f : callers)
            f(w);
    };

    // 1. The Wikidata item with this IMDb id (property P345).
    QUrl u1(wikidataApi());
    u1.setQuery(QUrlQuery{{"action", "query"}, {"list", "search"}, {"format", "json"},
                          {"srlimit", "1"}, {"srsearch", "haswbstatement:P345=" + id}});
    getJson(u1, [this, lang, finish](bool ok, const QJsonObject &o) {
        if (!ok)
            return finish({}, false);
        const QString q = o["query"]["search"][0]["title"].toString();
        if (q.isEmpty())
            return finish({}, true);

        // 2. Its title in the language and the matching Wikipedia article.
        const QString variant = language().toLower();
        QUrl u2(wikidataApi());
        u2.setQuery(QUrlQuery{{"action", "wbgetentities"}, {"format", "json"}, {"ids", q},
                              {"props", "sitelinks|labels"}, {"sitefilter", lang + "wiki"},
                              {"languages", lang + "|" + variant}});
        getJson(u2, [this, q, lang, variant, finish](bool ok, const QJsonObject &o) {
            if (!ok)
                return finish({}, false);
            const QJsonValue ent = o["entities"][q];
            Wiki w;
            w.label = ent["labels"][variant]["value"].toString();
            if (w.label.isEmpty())
                w.label = ent["labels"][lang]["value"].toString();
            const QString article = ent["sitelinks"][lang + "wiki"]["title"].toString();
            if (article.isEmpty())
                return finish(w, true);

            // 3. The article as plain text.
            QUrl u3(wikipediaApi(lang));
            u3.setQuery(QUrlQuery{{"action", "query"}, {"format", "json"}, {"formatversion", "2"},
                                  {"prop", "extracts"}, {"explaintext", "1"}, {"redirects", "1"},
                                  {"exsectionformat", "wiki"}, {"titles", article}});
            getJson(u3, [w, finish](bool ok, const QJsonObject &o) mutable {
                if (!ok)
                    return finish(w, false);
                w.text = pickSynopsis(o["query"]["pages"][0]["extract"].toString());
                finish(w, true);
            });
        });
    });
}

void Tmdb::describe(const QString &type, const QString &id, const QString &current,
                    const QJSValue &callback, bool passing)
{
    QJSValue cb = callback;
    describe(type, id, current, std::function<void(QString)>([cb](const QString &text) mutable {
        if (cb.isCallable())
            cb.call({QJSValue(text)});
    }), passing);
}

void Tmdb::describe(const QString &type, const QString &id, const QString &current,
                    std::function<void(QString)> reply, bool passing)
{
    // English is wanted, or the add-on already speaks the language.
    if (language().startsWith(QLatin1String("en")) || (!current.trimmed().isEmpty() && !Translator::english(current))) {
        reply(QString());
        return;
    }
    auto viaWiki = [this, id, current, reply, passing] {
        wikiInfo(id, [this, current, reply, passing](const Wiki &w) {
            if (!w.text.isEmpty() || current.trimmed().isEmpty())
                reply(w.text);
            else
                m_translator->translate(clip(current, 1000), language(), reply, passing);
        });
    };
    if (enabled() && supportedId(id)) {
        auto check = [this, id, current, reply, viaWiki] {
            auto it = m_cache.constFind(cacheKey(id));
            // TMDB already gave the translation: as a rule it is the text
            // shown, but not where only the add-on's details came.
            if (it != m_cache.constEnd() && !it->miss && !it->overview.isEmpty())
                reply(it->overview == current ? QString() : it->overview);
            else
                viaWiki();
        };
        if (m_cache.contains(cacheKey(id)))
            check();
        else
            lookup(id, type, check);
    } else {
        viaWiki();
    }
}

QString Tmdb::described(const QString &id, const QString &current) const
{
    if (language().startsWith(QLatin1String("en")) || !Translator::english(current))
        return current;
    const auto it = m_cache.constFind(cacheKey(id));
    if (enabled() && it != m_cache.constEnd() && !it->miss && !it->overview.isEmpty())
        return it->overview;
    const QString wiki = m_wiki.value(language().section(QLatin1Char('-'), 0, 0) + QLatin1Char('|') + id).text;
    if (!wiki.isEmpty())
        return wiki;
    const QString made = m_translator->known(clip(current, 1000), language());
    return made.isEmpty() ? current : made;
}

// ---------------------------------------------------------------- episodes

void Tmdb::seasonFromTmdb(const QString &id, int season, std::function<void(QVariantMap)> reply)
{
    const QString key = language() + QLatin1Char('|') + id + QLatin1Char('|') + QString::number(season);
    auto known = m_seasons.constFind(key);
    if (known != m_seasons.constEnd()) {
        reply(*known);
        return;
    }
    if (!enabled() || id.isEmpty()) {
        reply({});
        return;
    }
    auto fetchSeason = [this, id, season, key, reply]() mutable {
        auto it = m_cache.constFind(cacheKey(id));
        if (it == m_cache.constEnd() || it->miss || !it->isTv || !it->tmdbId) {
            reply({});
            return;
        }
        const QString path = QStringLiteral("/tv/%1/season/%2").arg(it->tmdbId).arg(season);
        QUrlQuery q;
        q.addQueryItem("language", language());
        QNetworkReply *r = m_nam->get(request(path, q));
        connect(r, &QNetworkReply::finished, this, [this, r, key, reply, path]() mutable {
            r->deleteLater();
            QVariantMap out;
            bool missing = false;
            if (r->error() != QNetworkReply::NoError) {
                reply(out);
                return;
            }
            for (const QJsonValue &v : QJsonDocument::fromJson(r->readAll())["episodes"].toArray()) {
                const QJsonObject e = v.toObject();
                QVariantMap m;
                if (e["runtime"].toInt() > 0)
                    m["runtime"] = e["runtime"].toInt();
                m["name"] = e["name"].toString();
                m["overview"] = e["overview"].toString();
                if (!e["still_path"].toString().isEmpty())
                    m["still"] = QStringLiteral("https://image.tmdb.org/t/p/w300") + e["still_path"].toString();
                missing = missing || m["overview"].toString().isEmpty();
                out.insert(QString::number(e["episode_number"].toInt()), m);
            }
            // Synopses not translated into pt-PT: Brazilian Portuguese is
            // much closer than the English the add-on gives.
            const QString alt = neighbour(language());
            if (!missing || alt.isEmpty()) {
                m_seasons.insert(key, out);
                reply(out);
                return;
            }
            QUrlQuery q2;
            q2.addQueryItem("language", alt);
            QNetworkReply *r2 = m_nam->get(request(path, q2));
            connect(r2, &QNetworkReply::finished, this, [this, r2, key, reply, out]() mutable {
                r2->deleteLater();
                if (r2->error() == QNetworkReply::NoError) {
                    for (const QJsonValue &v : QJsonDocument::fromJson(r2->readAll())["episodes"].toArray()) {
                        const QJsonObject e = v.toObject();
                        const QString n = QString::number(e["episode_number"].toInt());
                        QVariantMap m = out.value(n).toMap();
                        if (m.value("overview").toString().isEmpty() && !e["overview"].toString().isEmpty())
                            m["overview"] = e["overview"].toString();
                        out.insert(n, m);
                    }
                }
                m_seasons.insert(key, out);
                reply(out);
            });
        });
    };
    if (m_cache.contains(cacheKey(id)))
        fetchSeason();
    else
        lookup(id, QStringLiteral("series"), fetchSeason);
}

void Tmdb::episodeInfo(const QString &id, int season, const QVariantList &episodes, const QJSValue &callback)
{
    QJSValue cb = callback;
    episodeInfo(id, season, episodes, std::function<void(QVariantMap)>([this, cb](const QVariantMap &m) mutable {
        if (cb.isCallable() && m_engine)
            cb.call({m_engine->toScriptValue(m)});
    }));
}

void Tmdb::episodeInfo(const QString &id, int season, const QVariantList &episodes, std::function<void(QVariantMap)> reply)
{
    seasonFromTmdb(id, season, [this, episodes, season, reply](const QVariantMap &known) {
        struct Wanted { QString number, text; };
        QList<Wanted> wanted;
        const QString lang = language();
        if (!lang.startsWith(QLatin1String("en"))) {
            int in = 0, out = 0;
            for (const QVariant &v : episodes) {
                const QVariantMap e = v.toMap();
                if (e.value("season").toInt() != season)
                    continue;
                const QString number = QString::number(e.value("episode", e.value("number")).toInt());
                const QString text = e.value("overview", e.value("description")).toString().simplified();
                if (text.isEmpty())
                    continue;
                (Translator::english(text) ? in : out)++;
                if (known.value(number).toMap().value("overview").toString().isEmpty())
                    wanted << Wanted{number, clip(text, 600)};
            }
            // The season speaks one language; "Harry returns home." says
            // too little by itself.
            if (in <= out)
                wanted.clear();
        }
        auto all = std::make_shared<QVariantMap>(known);
        auto left = std::make_shared<int>(int(wanted.size()));
        auto put = [all](const QString &number, const QString &text) {
            QVariantMap m = all->value(number).toMap();
            m["overview"] = text;
            all->insert(number, m);
        };
        // Those made before are there at once.
        for (int i = int(wanted.size()) - 1; i >= 0; --i) {
            const QString made = m_translator->known(wanted[i].text, lang);
            if (made.isEmpty())
                continue;
            put(wanted[i].number, made);
            wanted.removeAt(i);
            --*left;
        }
        reply(*all);
        if (wanted.isEmpty())
            return;
        // The others as they come, a few at a time.
        auto *soon = new QTimer(this);
        soon->setSingleShot(true);
        soon->setInterval(250);
        connect(soon, &QTimer::timeout, this, [all, left, reply, soon] {
            reply(*all);
            if (*left <= 0)
                soon->deleteLater();
        });
        for (const Wanted &w : std::as_const(wanted))
            m_translator->translate(w.text, lang, [put, left, soon, n = w.number](const QString &made) {
                if (!made.isEmpty())
                    put(n, made);
                --*left;
                if (!soon->isActive())
                    soon->start();
            });
    });
}

// ---------------------------------------------------------------- trailers

void Tmdb::trailer(const QString &type, const QString &id, const QString &name,
                   const QString &year, const QJSValue &callback)
{
    QJSValue cb = callback;
    const QString lang = language();
    const QString ck = lang + QLatin1Char('|') + id;
    auto reply = [this, cb, ck](const QVariantMap &m, bool store) mutable {
        if (store) {
            m_trailers.insert(ck, m);
            scheduleSave();
        }
        if (!cb.isCallable() || !m_engine)
            return;
        cb.call({m.isEmpty() ? QJSValue(QJSValue::NullValue) : m_engine->toScriptValue(m)});
    };
    auto known = m_trailers.constFind(ck);
    if (known != m_trailers.constEnd()) {
        reply(*known, false);
        return;
    }
    const bool series = type == QLatin1String("series") || type == QLatin1String("tv");
    const bool english = lang.startsWith(QLatin1String("en"));
    const QString year4 = year.left(4);

    // YouTube search with the title in the language and the original one.
    auto search = [this, name, year4, series, reply](const QString &local) mutable {
        QStringList titles;
        if (!local.isEmpty())
            titles << local;
        if (!name.isEmpty() && plain(name) != plain(local))
            titles << name;
        if (titles.isEmpty())
            return reply({}, false);
        searchYoutube(titles, year4, series, [reply](const QVariantMap &m, bool searched) mutable {
            reply(m, searched);
        });
    };

    if (enabled() && supportedId(id)) {
        QStringList langs{lang};
        if (!neighbour(lang).isEmpty())
            langs << neighbour(lang);
        auto go = [this, id, langs, english, search, reply]() mutable {
            auto it = m_cache.constFind(cacheKey(id));
            if (it == m_cache.constEnd() || it->miss || it->tmdbId == 0) {
                if (english)
                    return reply({}, false);
                // TMDB does not know it: Wikipedia may still give the title.
                wikiInfo(id, [search](const Wiki &w) mutable { search(w.label); });
                return;
            }
            const QString title = it->title;
            findVideos(it->tmdbId, it->isTv, langs, [english, title, search, reply](const QVariantMap &m) mutable {
                if (!m.isEmpty())
                    reply(m, true);
                else if (english)
                    reply({}, false);
                else
                    search(title);
            });
        };
        if (m_cache.contains(cacheKey(id)))
            go();
        else
            lookup(id, type, go);
    } else if (english) {
        reply({}, false);
    } else {
        wikiInfo(id, [search](const Wiki &w) mutable { search(w.label); });
    }
}

void Tmdb::englishTrailer(const QString &type, const QString &id, const QJSValue &callback)
{
    QJSValue cb = callback;
    const QString ck = QStringLiteral("en-bg|") + id;
    auto reply = [this, cb, ck](const QVariantMap &m, bool store) mutable {
        if (store) {
            m_trailers.insert(ck, m);
            scheduleSave();
        }
        if (cb.isCallable() && m_engine)
            cb.call({m.isEmpty() ? QJSValue(QJSValue::NullValue) : m_engine->toScriptValue(m)});
    };
    auto known = m_trailers.constFind(ck);
    if (known != m_trailers.constEnd()) {
        reply(*known, false);
        return;
    }
    if (!enabled() || !supportedId(id)) {
        reply({}, false);
        return;
    }
    auto go = [this, id, reply]() mutable {
        auto it = m_cache.constFind(cacheKey(id));
        if (it == m_cache.constEnd() || it->miss || it->tmdbId == 0)
            return reply({}, false);
        findVideos(it->tmdbId, it->isTv, {QStringLiteral("en-US")}, [reply](const QVariantMap &m) mutable {
            reply(m, true);
        });
    };
    if (m_cache.contains(cacheKey(id)))
        go();
    else
        lookup(id, type, go);
}

// Dubbed or subtitled, from the words in a video's title.
static QString kindOf(const QString &p)
{
    static const QStringList dub{"dobrado", "dublado", "versao portuguesa", "doblado", "doblaje",
                                 "castellano", "vf", "version francaise"};
    static const QStringList sub{"legendado", "legendas", "legenda", "subtitulado", "subtitulos",
                                 "vostfr", "sous titres"};
    for (const QString &w : sub)
        if (hasWords(p, w))
            return QStringLiteral("sub");
    for (const QString &w : dub)
        if (hasWords(p, w))
            return QStringLiteral("dub");
    return QString();
}

void Tmdb::findVideos(qint64 tmdbId, bool isTv, QStringList languages,
                      std::function<void(QVariantMap)> done)
{
    if (languages.isEmpty()) {
        done({});
        return;
    }
    const QString lang = languages.takeFirst();
    const QString region = language().section(QLatin1Char('-'), 1);
    QUrlQuery q;
    q.addQueryItem("language", lang);
    QNetworkReply *reply = m_nam->get(request((isTv ? "/tv/" : "/movie/") + QString::number(tmdbId) + "/videos", q));
    connect(reply, &QNetworkReply::finished, this, [=] {
        reply->deleteLater();
        const QJsonArray results = QJsonDocument::fromJson(reply->readAll())["results"].toArray();
        // Prefer the region (Portugal), an official trailer, then a teaser.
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
            if (!region.isEmpty() && r["iso_3166_1"].toString() == region)
                score += 3;
            if (score > bestScore) {
                bestScore = score;
                best = r;
            }
        }
        if (best.isEmpty()) {
            findVideos(tmdbId, isTv, languages, done);
            return;
        }
        const QString found = best["iso_639_1"].toString() + QLatin1Char('-') + best["iso_3166_1"].toString();
        done(QVariantMap{{"key", best["key"].toString()},
                         {"name", best["name"].toString()},
                         {"language", found.size() == 5 ? found : lang},
                         {"kind", kindOf(plain(best["name"].toString()))}});
    });
}

void Tmdb::ytSearch(const QString &query, std::function<void(QJsonArray)> done)
{
    const QString exe = QStandardPaths::findExecutable(QStringLiteral("yt-dlp"));
    if (exe.isEmpty()) {
        done({});
        return;
    }
    auto *p = new QProcess(this);
    auto answered = std::make_shared<bool>(false);
    auto answer = [p, done, answered](const QJsonArray &a) {
        if (*answered)
            return;
        *answered = true;
        done(a);
        p->deleteLater();
    };
    connect(p, &QProcess::finished, this, [p, answer] {
        answer(QJsonDocument::fromJson(p->readAllStandardOutput())["entries"].toArray());
    });
    connect(p, &QProcess::errorOccurred, this, [answer](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart)
            answer({});
    });
    QTimer::singleShot(30000, p, [p] { p->kill(); });
    p->setProcessChannelMode(QProcess::SeparateChannels);
    p->start(exe, {"--ignore-config", "--no-warnings", "--flat-playlist", "-J", "ytsearch10:" + query});
}

void Tmdb::searchYoutube(const QStringList &titles, const QString &year, bool series,
                         std::function<void(QVariantMap, bool)> done)
{
    const QString lang = language();
    const QString base = lang.section(QLatin1Char('-'), 0, 0);
    const QString t = titles.first() + (year.isEmpty() ? QString() : QLatin1Char(' ') + year);
    QStringList queries;
    // Words that mark a trailer in the language, with how much each counts.
    QList<QPair<QString, int>> marks;
    if (base == QLatin1String("pt")) {
        const bool br = lang == QLatin1String("pt-BR");
        queries << t + (series ? " série" : "") + " trailer legendado português"
                << t + (series ? " série" : "") + (br ? " trailer dublado" : " trailer dobrado português");
        marks = {{"dobrado", br ? 4 : 7}, {"versao portuguesa", br ? 4 : 7}, {"dublado", br ? 7 : 4},
                 {"legendado", 5}, {"legendas", 4}, {"legenda", 3}, {"pt pt", br ? 1 : 4},
                 {"portugal", br ? 1 : 4}, {"portugues", 3}, {"brasil", br ? 3 : 0},
                 {"nos audiovisuais", br ? 0 : 3}, {"big picture films", br ? 0 : 3},
                 {"cinemundo", br ? 0 : 3}, {"lusomundo", br ? 0 : 3}};
    } else if (base == QLatin1String("es")) {
        queries << t + " tráiler español" << t + " tráiler subtitulado";
        marks = {{"doblado", 6}, {"castellano", 6}, {"espanol", 4}, {"subtitulado", 5},
                 {"subtitulos", 4}, {"latino", lang == QLatin1String("es-ES") ? 1 : 4}};
    } else if (base == QLatin1String("fr")) {
        queries << t + " bande annonce vf" << t + " bande annonce vostfr";
        marks = {{"vf", 6}, {"version francaise", 6}, {"vostfr", 5}, {"francais", 3},
                 {"bande annonce", 2}};
    } else {
        done({}, false);
        return;
    }

    struct State {
        int pending = 0;
        QList<QJsonArray> results;
    };
    auto st = std::make_shared<State>();
    st->pending = queries.size();
    st->results.resize(queries.size());

    auto pick = [st, titles, year, marks, lang, done] {
        // Words of each title that must appear in the video's title.
        static const QSet<QString> small{"o", "a", "os", "as", "de", "do", "da", "dos", "das", "e",
                                         "the", "of", "and", "el", "la", "los", "las", "le", "les",
                                         "du", "des", "un", "uma", "um", "an", "in", "em", "y", "et"};
        QList<QStringList> want;
        for (const QString &title : titles) {
            QStringList w;
            for (const QString &x : plain(title).split(QLatin1Char(' '), Qt::SkipEmptyParts))
                if (!small.contains(x))
                    w << x;
            if (w.isEmpty())
                w = plain(title).split(QLatin1Char(' '), Qt::SkipEmptyParts);
            if (!w.isEmpty())
                want << w;
        }
        static const QStringList bad{"reacao", "reaction", "react", "review", "critica", "analise",
                                     "explicado", "explained", "fan made", "fanmade", "concept",
                                     "parodia", "parody", "resumo", "making of", "bastidores",
                                     "entrevista", "interview", "filme completo", "full movie",
                                     "pelicula completa", "film complet", "breakdown", "easter eggs",
                                     "ending", "final explicado", "teoria", "theory", "gameplay"};
        static const QRegularExpression yearRe(QStringLiteral("\\b(19|20)\\d\\d\\b"));

        QSet<QString> seen;
        QJsonObject best;
        int bestScore = 0;
        QString bestPlain;
        bool any = false;
        for (const QJsonArray &list : st->results) {
            for (const QJsonValue &v : list) {
                const QJsonObject e = v.toObject();
                const QString vid = e["id"].toString();
                if (vid.isEmpty() || seen.contains(vid))
                    continue;
                seen.insert(vid);
                any = true;
                const QString title = plain(e["title"].toString());
                const QString p = title + QLatin1Char(' ') + plain(e["channel"].toString());
                if (!(hasWords(title, "trailer") || hasWords(title, "teaser") || hasWords(title, "trailler")
                      || hasWords(title, "bande annonce") || hasWords(title, "avance")))
                    continue;
                bool rejected = false;
                for (const QString &b : bad)
                    if (hasWords(title, b)) { rejected = true; break; }
                if (rejected)
                    continue;
                const double dur = e["duration"].toDouble();
                if (dur > 0 && (dur < 20 || dur > 360))
                    continue;
                // The film's name must be in the video's title.
                double match = 0;
                for (const QStringList &w : want) {
                    int n = 0;
                    for (const QString &x : w)
                        if (hasWords(title, x))
                            ++n;
                    match = qMax(match, double(n) / w.size());
                }
                if (match < 0.75)
                    continue;
                // Another year in the title: a remake or another season.
                if (!year.isEmpty()) {
                    bool other = false, same = false;
                    auto it = yearRe.globalMatch(title);
                    while (it.hasNext()) {
                        const int y = it.next().captured(0).toInt();
                        if (qAbs(y - year.toInt()) <= 1) same = true; else other = true;
                    }
                    if (other && !same)
                        continue;
                }
                int inLang = 0;
                for (const auto &m : marks)
                    if (hasWords(p, m.first))
                        inLang += m.second;
                if (inLang == 0)
                    continue;           // not in the language: keep looking
                int score = inLang * 2 + int(match * 4);
                if (hasWords(title, "oficial") || hasWords(title, "official") || hasWords(title, "officiel"))
                    score += 2;
                if (dur >= 60 && dur <= 240)
                    score += 1;
                if (score > bestScore) {
                    bestScore = score;
                    best = e;
                    bestPlain = p;
                }
            }
        }
        if (best.isEmpty()) {
            done({}, any);
            return;
        }
        QString l = lang;
        if (lang.startsWith(QLatin1String("pt")))
            l = hasWords(bestPlain, "dublado") || hasWords(bestPlain, "brasil") ? QStringLiteral("pt-BR")
                : QStringLiteral("pt-PT");
        done(QVariantMap{{"key", best["id"].toString()},
                         {"name", best["title"].toString()},
                         {"language", l},
                         {"kind", kindOf(bestPlain)}},
             true);
    };

    for (int i = 0; i < queries.size(); ++i) {
        ytSearch(queries[i], [st, i, pick](const QJsonArray &a) {
            st->results[i] = a;
            if (--st->pending == 0)
                pick();
        });
    }
}
