// The cast of a title with things to tell about each person, for the screen
// shown while it opens (Tmdb::castFacts). Who is in it: TMDB with a key,
// otherwise Wikidata. The facts: Wikidata and the introduction of the
// person's Wikipedia article, in the content language. Only public, neutral
// facts are read (birthday, birthplace, awards, height, languages,
// instruments).
#include "tmdb.h"

#include <QJSEngine>
#include <QJsonDocument>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QRegularExpression>
#include <QUrl>
#include <QUrlQuery>

static constexpr int kPeople = 8;

namespace {

// The values of a property, without the ones marked as wrong.
QList<QJsonObject> claims(const QJsonValue &entity, const char *property)
{
    QList<QJsonObject> out;
    for (const QJsonValue &c : entity["claims"][QLatin1String(property)].toArray())
        if (c["rank"].toString() != QLatin1String("deprecated"))
            out << c.toObject();
    return out;
}
QJsonValue valueOf(const QJsonObject &claim) { return claim["mainsnak"].toObject()["datavalue"].toObject()["value"]; }

QStringList items(const QJsonValue &entity, const char *property)
{
    QStringList out;
    for (const QJsonObject &c : claims(entity, property)) {
        const QString q = valueOf(c)["id"].toString();
        if (!q.isEmpty() && !out.contains(q))
            out << q;
    }
    return out;
}

// "1995-12-27", or "1995" when only the year is known; "" otherwise.
QString date(const QJsonValue &v)
{
    const QString t = v["time"].toString();      // +1995-12-27T00:00:00Z
    const int precision = v["precision"].toInt();
    if (!t.startsWith(QLatin1Char('+')) || precision < 9)
        return {};
    return precision >= 11 ? t.mid(1, 10) : t.mid(1, 4);
}

QString label(const QJsonValue &entity, const QStringList &languages)
{
    for (const QString &l : languages) {
        const QString t = entity["labels"][l]["value"].toString();
        if (!t.isEmpty())
            return t;
    }
    return {};
}

// What an article's introduction says after "X is an actor...", without
// what is between brackets; a couple of sentences.
QString fromIntro(QString text)
{
    static const QRegularExpression brackets(QStringLiteral("\\s*(\\([^()]*\\)|\\[[^\\[\\]]*\\])"));
    static const QRegularExpression stop(QStringLiteral("(?<=[\\p{Ll}\\d\"»”]{2})\\.\\s+(?=[\\p{Lu}\"«“])"));
    for (int before = -1; before != text.size();) {
        before = text.size();
        text.remove(brackets);
    }
    const QStringList all = text.simplified().split(stop, Qt::SkipEmptyParts);
    QString out;
    for (int i = 1; i < all.size(); ++i) {
        QString s = all[i].trimmed();
        if (!s.endsWith(QLatin1Char('.')))
            s += QLatin1Char('.');
        if (out.size() + s.size() > 240)
            break;
        out += (out.isEmpty() ? QString() : QStringLiteral(" ")) + s;
    }
    return out.size() >= 40 ? out : QString();
}

} // namespace

// One title being looked up.
struct Tmdb::CastJob {
    QString lang, variant;
    QString premiere;
    QList<QVariantMap> people;      // name, character, photo, tmdb, item
    std::function<void(QVariantList)> done;
    void finish() const
    {
        QVariantList out;
        for (QVariantMap p : people) {
            p.remove(QStringLiteral("tmdb"));
            p.remove(QStringLiteral("item"));
            p.remove(QStringLiteral("role"));
            if (!p.value(QStringLiteral("name")).toString().isEmpty())
                out << p;
        }
        done(out);
    }
};

void Tmdb::castFacts(const QString &type, const QString &id, const QStringList &names, const QJSValue &callback)
{
    const QString ck = language() + QLatin1Char('|') + id;
    QJSValue cb = callback;
    auto reply = [this, cb](const QVariantList &people) mutable {
        if (cb.isCallable() && m_engine)
            cb.call({m_engine->toScriptValue(people)});
    };
    if (m_castFacts.contains(ck)) {
        reply(m_castFacts.value(ck));
        return;
    }
    auto job = std::make_shared<CastJob>();
    job->lang = language().section(QLatin1Char('-'), 0, 0);
    job->variant = language().toLower();
    job->done = [this, ck, names, reply](const QVariantList &people) mutable {
        if (!people.isEmpty()) {
            m_castFacts.insert(ck, people);
            reply(people);
            return;
        }
        // Nobody knew: at least the names the add-on gave.
        QVariantList plainNames;
        for (const QString &n : names.mid(0, kPeople))
            if (!n.trimmed().isEmpty())
                plainNames << QVariantMap{{"name", n.trimmed()}};
        reply(plainNames);
    };
    if (enabled() && (id.startsWith(QLatin1String("tt")) || id.startsWith(QLatin1String("tmdb:")))) {
        auto go = [this, id, job] {
            const auto it = m_cache.constFind(cacheKey(id));
            if (it != m_cache.constEnd() && !it->miss && it->tmdbId)
                castFromTmdb(it->tmdbId, it->isTv, id, job);
            else
                castFromWikidata(id, job);
        };
        if (m_cache.contains(cacheKey(id)))
            go();
        else
            lookup(id, type, go);
    } else {
        castFromWikidata(id, job);
    }
}

void Tmdb::castFromTmdb(qint64 tmdbId, bool isTv, const QString &id, std::shared_ptr<CastJob> job)
{
    QUrlQuery q{{"language", language()}, {"append_to_response", "credits"}};
    QNetworkReply *r = m_nam->get(request((isTv ? "/tv/" : "/movie/") + QString::number(tmdbId), q));
    connect(r, &QNetworkReply::finished, this, [this, r, id, job] {
        r->deleteLater();
        const QJsonObject o = r->error() == QNetworkReply::NoError ? QJsonDocument::fromJson(r->readAll()).object()
                                                                   : QJsonObject();
        job->premiere = o[o.contains("release_date") ? "release_date" : "first_air_date"].toString();
        QStringList ids;
        for (const QJsonValue &c : o["credits"]["cast"].toArray()) {
            if (job->people.size() == kPeople)
                break;
            const QString pic = c["profile_path"].toString();
            const QString pid = QString::number(qint64(c["id"].toDouble()));
            job->people << QVariantMap{{"name", c["name"].toString()}, {"character", c["character"].toString()},
                                       {"photo", pic.isEmpty() ? QString() : "https://image.tmdb.org/t/p/h632" + pic},
                                       {"tmdb", pid}};
            ids << "P4985=" + pid;
        }
        if (ids.isEmpty())
            return castFromWikidata(id, job);
        // The same people on Wikidata (property P4985: TMDB person).
        QUrl u(wikidataApi());
        u.setQuery(QUrlQuery{{"action", "query"}, {"list", "search"}, {"format", "json"},
                             {"srlimit", QString::number(kPeople)},
                             {"srsearch", "haswbstatement:" + ids.join(QLatin1Char('|'))}});
        getJson(u, [this, job](bool, const QJsonObject &o) {
            QStringList found;
            for (const QJsonValue &s : o["query"]["search"].toArray())
                found << s["title"].toString();
            castPeople(found, job);
        });
    });
}

void Tmdb::castFromWikidata(const QString &id, std::shared_ptr<CastJob> job)
{
    if (!id.startsWith(QLatin1String("tt")))
        return job->finish();
    QUrl u1(wikidataApi());
    u1.setQuery(QUrlQuery{{"action", "query"}, {"list", "search"}, {"format", "json"},
                          {"srlimit", "1"}, {"srsearch", "haswbstatement:P345=" + id}});
    getJson(u1, [this, job](bool, const QJsonObject &o) {
        const QString q = o["query"]["search"][0]["title"].toString();
        if (q.isEmpty())
            return job->finish();
        QUrl u2(wikidataApi());
        u2.setQuery(QUrlQuery{{"action", "wbgetentities"}, {"format", "json"}, {"ids", q}, {"props", "claims"}});
        getJson(u2, [this, job, q](bool, const QJsonObject &o) {
            const QJsonValue film = o["entities"][q];
            for (const char *p : {"P577", "P580"})      // published; started
                for (const QJsonObject &c : claims(film, p)) {
                    const QString d = date(valueOf(c));
                    if (d.size() == 10 && (job->premiere.isEmpty() || d < job->premiere))
                        job->premiere = d;
                }
            QStringList found;
            for (const QJsonObject &c : claims(film, "P161")) {       // cast member
                const QString item = valueOf(c)["id"].toString();
                if (item.isEmpty() || found.contains(item))
                    continue;
                const QJsonValue with = c["qualifiers"];
                job->people << QVariantMap{{"item", item},
                                           {"character", with["P4633"][0]["datavalue"]["value"].toString()},
                                           {"role", with["P453"][0]["datavalue"]["value"]["id"].toString()}};
                found << item;
                if (found.size() == kPeople)
                    break;
            }
            castPeople(found, job);
        });
    });
}

// Reads the people's own items, the names of what they mention (places,
// awards...) and the start of their articles.
void Tmdb::castPeople(const QStringList &found, std::shared_ptr<CastJob> job)
{
    if (found.isEmpty())
        return job->finish();
    // (Names of people are often only under "mul", for every language.)
    const QStringList languages{job->variant, job->lang, QStringLiteral("mul"), QStringLiteral("en")};
    QUrl u(wikidataApi());
    u.setQuery(QUrlQuery{{"action", "wbgetentities"}, {"format", "json"}, {"ids", found.join(QLatin1Char('|'))},
                         {"props", "labels|claims|sitelinks"}, {"sitefilter", job->lang + "wiki"},
                         {"languages", languages.join(QLatin1Char('|'))}});
    getJson(u, [this, job, found, languages](bool ok, const QJsonObject &o) {
        if (!ok)
            return job->finish();
        QStringList mentioned, articles;
        auto mention = [&mentioned](const QStringList &l) {
            for (const QString &q : l)
                if (!q.isEmpty() && !mentioned.contains(q))
                    mentioned << q;
            return l;
        };
        for (QVariantMap &p : job->people) {
            QJsonValue e;
            for (const QString &q : found) {
                const QJsonValue c = o["entities"][q];
                bool same = p.value("item").toString() == q;
                if (!same && p.contains("tmdb"))
                    for (const QJsonObject &t : claims(c, "P4985"))
                        same = same || valueOf(t).toString() == p.value("tmdb").toString();
                if (same) {
                    e = c;
                    p["item"] = q;
                    break;
                }
            }
            if (!e.isObject())
                continue;
            if (p.value("name").toString().isEmpty())
                p["name"] = label(e, languages);
            if (p.value("photo").toString().isEmpty()) {
                const auto pics = claims(e, "P18");
                if (!pics.isEmpty())
                    p["photo"] = commonsPicture(valueOf(pics.first()).toString());
            }
            const auto born = claims(e, "P569");
            if (!born.isEmpty())
                p["born"] = date(valueOf(born.first()));
            p["premiere"] = job->premiere;
            p["place"] = mention(items(e, "P19").mid(0, 1));
            p["role"] = mention({p.value("role").toString()}).first();
            const QStringList awards = items(e, "P166");
            p["awardCount"] = awards.size();
            p["awards"] = mention(awards.mid(0, 2));
            // Said in the present: only of someone alive.
            if (claims(e, "P570").isEmpty()) {
                p["languages"] = mention(items(e, "P1412").mid(0, 4));
                p["instruments"] = mention(items(e, "P1303").mid(0, 2));
                for (const QJsonObject &c : claims(e, "P2048")) {
                    const QJsonValue v = valueOf(c);
                    double h = v["amount"].toString().toDouble();
                    if (v["unit"].toString().endsWith(QLatin1String("/Q174728")))
                        h /= 100;                   // centimetres
                    else if (!v["unit"].toString().endsWith(QLatin1String("/Q11573")))
                        continue;                   // neither metres
                    if (h > 0.5 && h < 2.6)
                        p["height"] = h;
                }
            }
            const QString article = e["sitelinks"][job->lang + "wiki"]["title"].toString();
            if (!article.isEmpty())
                articles << article;
        }

        auto left = std::make_shared<int>(2);
        auto one = [left, job] { if (--*left == 0) job->finish(); };

        QUrl names(wikidataApi());
        names.setQuery(QUrlQuery{{"action", "wbgetentities"}, {"format", "json"}, {"props", "labels"},
                                 {"ids", mentioned.mid(0, 50).join(QLatin1Char('|'))},
                                 {"languages", languages.join(QLatin1Char('|'))}});
        auto named = [job, languages, one](bool, const QJsonObject &o) {
            // Common words only in the language; names of places and
            // characters may stay as they are elsewhere.
            const QStringList own = languages.mid(0, 2);
            auto labels = [&o](const QVariant &ids, const QStringList &in) {
                QStringList out;
                for (const QString &q : ids.toStringList()) {
                    const QString t = label(o["entities"][q], in);
                    if (!t.isEmpty())
                        out << t;
                }
                return out;
            };
            for (QVariantMap &p : job->people) {
                p["place"] = labels(p.value("place"), languages).value(0);
                p["awards"] = labels(p.value("awards"), own);
                p["languages"] = labels(p.value("languages"), own);
                p["instruments"] = labels(p.value("instruments"), own);
                if (p.value("character").toString().isEmpty())
                    p["character"] = labels(QStringList{p.value("role").toString()}, languages).value(0);
            }
            one();
        };
        if (mentioned.isEmpty())
            named(true, {});
        else
            getJson(names, named);

        if (articles.isEmpty())
            return one();
        QUrl intros(wikipediaApi(job->lang));
        intros.setQuery(QUrlQuery{{"action", "query"}, {"format", "json"}, {"formatversion", "2"},
                                  {"prop", "extracts|pageprops"}, {"ppprop", "wikibase_item"}, {"exintro", "1"},
                                  {"explaintext", "1"}, {"exlimit", "max"}, {"redirects", "1"},
                                  {"titles", articles.join(QLatin1Char('|'))}});
        getJson(intros, [job, one](bool, const QJsonObject &o) {
            for (const QJsonValue &page : o["query"]["pages"].toArray())
                for (QVariantMap &p : job->people)
                    if (p.value("item").toString() == page["pageprops"]["wikibase_item"].toString())
                        p["bio"] = fromIntro(page["extract"].toString());
            one();
        });
    });
}
