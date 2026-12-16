#include "arcade.h"
#include "accounts.h"
#include "settings.h"

#include <QDateTime>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QTimeZone>
#include <QJSEngine>
#include <QJsonArray>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QUrlQuery>

static const QStringList kGames{QStringLiteral("voa"), QStringLiteral("corre"), QStringLiteral("chuva"),
                                QStringLiteral("neve")};

static qint64 nowMs() { return QDateTime::currentMSecsSinceEpoch(); }

Arcade::Arcade(Settings *settings, Accounts *accounts, QNetworkAccessManager *nam, QObject *parent)
    : QObject(parent), m_settings(settings), m_accounts(accounts), m_nam(nam)
{
    m_month = month();
    // How to donate ("Apoiar o JIMMY"): the box's own file, else the built-in one.
    for (const QString &path : {QStringLiteral("/etc/privatv/support.json"), QStringLiteral(":/PrivaTV/config/support.json")}) {
        QFile f(path);
        if (!f.open(QIODevice::ReadOnly))
            continue;
        const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
        for (const char *key : {"supportUrl", "supportMbway", "supportText"})
            if (!o[key].toString().trimmed().isEmpty())
                m_support[key] = o[key].toString().trimmed();
        if (!m_support.isEmpty())
            break;
    }
    // A new month starts a new ranking.
    m_clock.setInterval(60 * 1000);
    connect(&m_clock, &QTimer::timeout, this, [this] {
        const QString m = month();
        if (m != m_month) {
            m_month = m;
            m_cache.clear();
            ++m_revision;
            emit changed();
        }
        emit monthChanged();
        if (sponsored() != m_sponsored) {   // the sponsor's time ended
            m_sponsored = sponsored();
            emit configChanged();
        }
    });
    m_clock.start();
    connect(m_accounts, &Accounts::currentChanged, this, [this] {
        m_cache.clear();
        m_admin = false;
        m_prizes = 0;
        emit accountChanged();
        emit nameChanged();
        refreshAccount();
    });
    connect(m_settings, &Settings::valueChanged, this, [this](const QString &key, const QVariant &) {
        if (key == QLatin1String("arcadeName"))
            emit nameChanged();
    });
    QTimer::singleShot(5000, this, &Arcade::refreshAccount);
    QTimer::singleShot(3000, this, &Arcade::loadConfig);
    // A new sponsor or prize shows up within a few hours.
    auto *again = new QTimer(this);
    again->setInterval(6 * 3600 * 1000);
    connect(again, &QTimer::timeout, this, &Arcade::loadConfig);
    again->start();
}

// ------------------------------------------------------------ config

void Arcade::loadConfig()
{
    const QString root = m_accounts->firestoreRoot();
    if (m_accounts->projectId().isEmpty() || root.isEmpty())
        return;
    send("GET", root + QStringLiteral("/config/public"), nullptr, QString(), [this](int status, const QJsonDocument &d) {
        if (status != 200 && status != 404)
            return;     // offline: keep what we had
        QVariantMap c;
        if (status == 200) {
            c = fromFields(d.object()["fields"].toObject());
            // A plain date ("2027-01-31") as the sponsor's last day.
            const QVariant until = c.value("sponsorUntil");
            if (until.typeId() == QMetaType::QString && !until.toString().isEmpty()) {
                const QDate day = QDate::fromString(until.toString().left(10), Qt::ISODate);
                c["sponsorUntil"] = day.isValid() ? QDateTime(day.addDays(1), QTime(0, 0), Qt::UTC).toMSecsSinceEpoch() : 0;
            }
            for (auto it = c.begin(); it != c.end(); ++it)
                if (it.value().typeId() == QMetaType::QString)
                    it.value() = it.value().toString().trimmed();
        }
        if (c != m_config) {
            const bool was = rankingOn();
            m_config = c;
            m_sponsored = sponsored();
            emit configChanged();
            if (was != rankingOn()) {
                m_cache.clear();
                emit accountChanged();
                ++m_revision;
                emit changed();
                refreshAccount();
            }
        }
    });
}

bool Arcade::sponsored() const
{
    if (m_config.value("sponsorName").toString().isEmpty())
        return false;
    const qint64 until = m_config.value("sponsorUntil").toLongLong();
    return until <= 0 || nowMs() < until;
}

QVariantMap Arcade::config() const
{
    QVariantMap c = m_config;
    for (auto it = m_support.begin(); it != m_support.end(); ++it)
        if (c.value(it.key()).toString().isEmpty())
            c[it.key()] = it.value();
    return c;
}

bool Arcade::canSupport() const
{
    const QVariantMap c = config();
    return !c.value("supportUrl").toString().isEmpty() || !c.value("supportMbway").toString().isEmpty();
}

// ------------------------------------------------------------ month

QString Arcade::month() const { return QDateTime::currentDateTimeUtc().toString(QStringLiteral("yyyy-MM")); }

QString Arcade::lastMonth() const
{
    const QDate d = QDateTime::currentDateTimeUtc().date();
    return QDate(d.year(), d.month(), 1).addMonths(-1).toString(QStringLiteral("yyyy-MM"));
}

qint64 Arcade::endsAt() const
{
    const QDate d = QDateTime::currentDateTimeUtc().date();
    return QDateTime(QDate(d.year(), d.month(), 1).addMonths(1), QTime(0, 0), Qt::UTC).toMSecsSinceEpoch();
}

int Arcade::daysLeft() const
{
    return int((endsAt() - nowMs() + 86399999) / 86400000);
}

// ------------------------------------------------------------ who

bool Arcade::online() const { return rankingOn() && !m_accounts->uid().isEmpty() && m_accounts->loginAvailable(); }

bool Arcade::rankingOn() const
{
    const QVariant v = m_config.value("ranking");
    return v.toBool() || v.toString().toLower() == QLatin1String("true");
}
QString Arcade::uid() const { return m_accounts->uid(); }

QString Arcade::defaultName() const
{
    // The same fun name every time for the same account: "Cão Veloz 27".
    static const char *who[] = {"Cão", "Rafeiro", "Cachorro", "Galgo", "Patudo", "Lobo"};
    static const char *how[] = {"Veloz", "Feliz", "Esperto", "Valente", "Guloso", "Saltitão", "Matreiro", "Traquinas"};
    const QString id = uid().isEmpty() ? QStringLiteral("local") : uid();
    quint32 h = 2166136261u;
    for (QChar c : id) {
        h ^= c.unicode();
        h *= 16777619u;
    }
    return QStringLiteral("%1 %2 %3").arg(QString::fromUtf8(who[h % 6]), QString::fromUtf8(how[(h / 6) % 8]))
        .arg((h / 48) % 90 + 10);
}

QString Arcade::randomName() const
{
    static const char *who[] = {"Cão", "Rafeiro", "Cachorro", "Galgo", "Patudo", "Lobo", "Farejador", "Pantufa"};
    static const char *how[] = {"Veloz", "Feliz", "Esperto", "Valente", "Guloso", "Saltitão", "Matreiro",
                                "Traquinas", "Dorminhoco", "Atrevido", "Campeão", "Relâmpago"};
    auto *r = QRandomGenerator::global();
    return QStringLiteral("%1 %2 %3").arg(QString::fromUtf8(who[r->bounded(8)]), QString::fromUtf8(how[r->bounded(12)]))
        .arg(r->bounded(10, 100));
}

QString Arcade::playerName() const
{
    const QString n = m_settings->value("arcadeName").toString().trimmed();
    return n.isEmpty() ? defaultName() : n;
}

bool Arcade::setPlayerName(const QString &name)
{
    QString n = name.simplified();
    n.remove(QRegularExpression(QStringLiteral("[\\x00-\\x1f<>]")));
    if (n.size() < 2 || n.size() > 20)
        return false;
    m_settings->set("arcadeName", n);
    if (!online())
        return true;
    // The scores of this month take the new name.
    m_accounts->authorize([this, n](const QString &token) {
        if (token.isEmpty())
            return;
        for (const QString &g : kGames) {
            QUrl url(m_accounts->firestoreRoot() + QStringLiteral("/boards/") + board(g, month())
                     + QStringLiteral("/scores/") + uid());
            QUrlQuery q;
            q.addQueryItem(QStringLiteral("updateMask.fieldPaths"), QStringLiteral("name"));
            q.addQueryItem(QStringLiteral("currentDocument.exists"), QStringLiteral("true"));
            url.setQuery(q);
            const QJsonObject body{{"fields", QJsonObject{{"name", value(n)}}}};
            send("PATCH", url.toString(), &body, token, [this](int status, const QJsonDocument &) {
                if (status == 200) {
                    m_cache.clear();
                    ++m_revision;
                    emit changed();
                }
            });
        }
    });
    return true;
}

void Arcade::refreshAccount()
{
    if (!online())
        return;
    m_accounts->authorize([this](const QString &token) {
        if (token.isEmpty())
            return;
        const QString root = m_accounts->firestoreRoot();
        send("GET", root + QStringLiteral("/admins/") + uid(), nullptr, token, [this](int status, const QJsonDocument &) {
            const bool admin = status == 200;
            if (admin != m_admin) {
                m_admin = admin;
                emit accountChanged();
            }
        });
        send("GET", root + QStringLiteral("/members/") + uid(), nullptr, token, [this](int status, const QJsonDocument &d) {
            const int n = status == 200 ? fromFields(d.object()["fields"].toObject()).value("prizes").toInt() : 0;
            if (n != m_prizes) {
                m_prizes = n;
                emit accountChanged();
            }
        });
    });
}

// ------------------------------------------------------------ local bests

int Arcade::localBest(const QString &game) const
{
    const QJsonObject all = QJsonDocument::fromJson(m_settings->value("arcadeBests").toString().toUtf8()).object();
    return all[month()].toObject()[game].toInt();
}

int Arcade::record(const QString &game) const
{
    const QJsonObject all = QJsonDocument::fromJson(m_settings->value("arcadeBests").toString().toUtf8()).object();
    int best = all["all"].toObject()[game].toInt();
    for (auto it = all.begin(); it != all.end(); ++it)
        best = qMax(best, it.value().toObject()[game].toInt());
    return best;
}

void Arcade::saveLocal(const QString &game, int score)
{
    QJsonObject all = QJsonDocument::fromJson(m_settings->value("arcadeBests").toString().toUtf8()).object();
    QJsonObject cur = all[month()].toObject();
    QJsonObject ever = all["all"].toObject();
    if (score <= cur[game].toInt() && score <= ever[game].toInt())
        return;
    cur[game] = qMax(score, cur[game].toInt());
    ever[game] = qMax(score, ever[game].toInt());
    // The best ever, this month and the one before.
    QJsonObject keep;
    keep["all"] = ever;
    keep[month()] = cur;
    if (all.contains(lastMonth()))
        keep[lastMonth()] = all[lastMonth()];
    m_settings->set("arcadeBests", QString::fromUtf8(QJsonDocument(keep).toJson(QJsonDocument::Compact)));
}

// ------------------------------------------------------------ plumbing

void Arcade::send(const QByteArray &verb, const QString &url, const QJsonObject *body, const QString &token, Reply done)
{
    QUrl u(url);
    if (!m_accounts->apiKey().isEmpty()) {
        QUrlQuery q(u);
        q.addQueryItem(QStringLiteral("key"), m_accounts->apiKey());
        u.setQuery(q);
    }
    QNetworkRequest req(u);
    req.setTransferTimeout(15000);
    if (!token.isEmpty())
        req.setRawHeader("Authorization", "Bearer " + token.toUtf8());
    QNetworkReply *r;
    if (body) {
        req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
        r = m_nam->sendCustomRequest(req, verb, QJsonDocument(*body).toJson(QJsonDocument::Compact));
    } else {
        r = m_nam->sendCustomRequest(req, verb);
    }
    connect(r, &QNetworkReply::finished, this, [this, r, done] {
        r->deleteLater();
        const int status = r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        // 429: the free daily quota is used up (it comes back the next day).
        if ((status == 429) != m_limited && (status == 429 || status == 200)) {
            m_limited = status == 429;
            emit limitedChanged();
        }
        const QByteArray data = r->readAll();
        if (status != 200 && status != 404)
            qWarning("Arcade: %d %s", status, data.left(300).constData());
        done(status, QJsonDocument::fromJson(data));
    });
}

void Arcade::call(const QJSValue &callback, const QVariant &v)
{
    QJSValue cb = callback;
    if (cb.isCallable() && m_engine)
        cb.call({m_engine->toScriptValue(v)});
}

QString Arcade::docName(const QString &path) const
{
    return QStringLiteral("projects/") + m_accounts->projectId() + QStringLiteral("/databases/(default)/documents/") + path;
}

QVariantMap Arcade::fromFields(const QJsonObject &fields)
{
    QVariantMap m;
    for (auto it = fields.begin(); it != fields.end(); ++it) {
        const QJsonObject v = it.value().toObject();
        if (v.contains("integerValue")) m[it.key()] = v["integerValue"].toString().toLongLong();
        else if (v.contains("doubleValue")) m[it.key()] = v["doubleValue"].toDouble();
        else if (v.contains("booleanValue")) m[it.key()] = v["booleanValue"].toBool();
        else if (v.contains("timestampValue"))
            m[it.key()] = QDateTime::fromString(v["timestampValue"].toString(), Qt::ISODateWithMs).toMSecsSinceEpoch();
        else m[it.key()] = v["stringValue"].toString();
    }
    return m;
}

QJsonObject Arcade::value(const QVariant &v)
{
    switch (v.typeId()) {
    case QMetaType::Bool: return {{"booleanValue", v.toBool()}};
    case QMetaType::Int:
    case QMetaType::LongLong:
    case QMetaType::UInt:
    case QMetaType::Double: return {{"integerValue", QString::number(qint64(v.toDouble()))}};
    default: return {{"stringValue", v.toString()}};
    }
}

static QJsonObject nowAt() { return {{"fieldPath", "at"}, {"setToServerValue", "REQUEST_TIME"}}; }

// ------------------------------------------------------------ rankings

void Arcade::top(const QString &game, const QString &mon, int limit, bool fresh, const QJSValue &callback)
{
    const QString key = board(game, mon) + QLatin1Char('/') + QString::number(limit);
    const auto it = m_cache.constFind(key);
    // 10 minutes: a ranking does not change that fast, and every look costs reads.
    if (!fresh && it != m_cache.constEnd() && nowMs() - it->at < 600000) {
        call(callback, it->rows);
        return;
    }
    if (!rankingOn() || !m_accounts->loginAvailable()) {
        call(callback, QVariantList());
        return;
    }
    const QJsonObject body{{"structuredQuery", QJsonObject{
        {"from", QJsonArray{QJsonObject{{"collectionId", "scores"}}}},
        {"orderBy", QJsonArray{QJsonObject{{"field", QJsonObject{{"fieldPath", "score"}}}, {"direction", "DESCENDING"}}}},
        {"limit", limit}}}};
    m_accounts->authorize([=](const QString &token) {
        send("POST", m_accounts->firestoreRoot() + QStringLiteral("/boards/") + board(game, mon) + QStringLiteral(":runQuery"),
             &body, token, [=](int status, const QJsonDocument &d) {
            QVariantList rows;
            for (const QJsonValue &v : d.array()) {
                const QJsonObject doc = v.toObject()["document"].toObject();
                if (doc.isEmpty())
                    continue;
                QVariantMap m = fromFields(doc["fields"].toObject());
                m["uid"] = doc["name"].toString().section(QLatin1Char('/'), -1);
                m["me"] = m["uid"] == uid();
                rows << m;
            }
            // The same score: whoever got there first.
            std::stable_sort(rows.begin(), rows.end(), [](const QVariant &a, const QVariant &b) {
                const QVariantMap x = a.toMap(), y = b.toMap();
                if (x["score"].toLongLong() != y["score"].toLongLong())
                    return x["score"].toLongLong() > y["score"].toLongLong();
                return x["at"].toLongLong() < y["at"].toLongLong();
            });
            if (status == 200)
                m_cache[key] = Cached{nowMs(), rows};
            call(callback, rows);
        });
    });
}

void Arcade::count(const QString &game, int score, std::function<void(int)> done)
{
    const QJsonObject body{{"structuredAggregationQuery", QJsonObject{
        {"structuredQuery", QJsonObject{
            {"from", QJsonArray{QJsonObject{{"collectionId", "scores"}}}},
            {"where", QJsonObject{{"fieldFilter", QJsonObject{
                {"field", QJsonObject{{"fieldPath", "score"}}}, {"op", "GREATER_THAN"},
                {"value", QJsonObject{{"integerValue", QString::number(score)}}}}}}}}},
        {"aggregations", QJsonArray{QJsonObject{{"alias", "n"}, {"count", QJsonObject{}}}}}}}};
    m_accounts->authorize([=](const QString &token) {
        send("POST", m_accounts->firestoreRoot() + QStringLiteral("/boards/") + board(game, month())
                     + QStringLiteral(":runAggregationQuery"),
             &body, token, [done](int status, const QJsonDocument &d) {
            if (status != 200) {
                done(0);
                return;
            }
            const QJsonObject r = d.array().first().toObject()["result"].toObject()["aggregateFields"].toObject();
            done(r["n"].toObject()["integerValue"].toString().toInt() + 1);
        });
    });
}

void Arcade::mine(const QString &game, const QJSValue &callback)
{
    if (!online()) {
        call(callback, QVariantMap{{"score", localBest(game)}, {"level", 0}, {"rank", 0}});
        return;
    }
    m_accounts->authorize([=](const QString &token) {
        send("GET", m_accounts->firestoreRoot() + QStringLiteral("/boards/") + board(game, month())
                    + QStringLiteral("/scores/") + uid(),
             nullptr, token, [=](int status, const QJsonDocument &d) {
            if (status != 200) {
                call(callback, QVariantMap{{"score", localBest(game)}, {"level", 0}, {"rank", 0}});
                return;
            }
            const QVariantMap f = fromFields(d.object()["fields"].toObject());
            const int score = f["score"].toInt();
            count(game, score, [=](int rank) {
                call(callback, QVariantMap{{"score", score}, {"level", f["level"]}, {"rank", rank}});
            });
        });
    });
}

void Arcade::submit(const QString &game, const QVariantMap &r, const QJSValue &callback)
{
    const int score = r["score"].toInt();
    const bool localRecord = score > localBest(game);
    saveLocal(game, score);
    if (!kGames.contains(game) || !online() || score <= 0) {
        call(callback, QVariantMap{{"ok", true}, {"record", localRecord}, {"online", online()}, {"rank", 0}});
        return;
    }
    m_accounts->authorize([=](const QString &token) {
        if (token.isEmpty()) {
            call(callback, QVariantMap{{"ok", false}, {"record", localRecord}, {"online", false}, {"error", "network"}});
            return;
        }
        const QString b = board(game, month());
        const QString scorePath = QStringLiteral("boards/") + b + QStringLiteral("/scores/") + uid();
        // Only when it beats the best already in the ranking.
        send("GET", m_accounts->firestoreRoot() + QLatin1Char('/') + scorePath, nullptr, token,
             [=](int status, const QJsonDocument &d) {
            if (status != 200 && status != 404) {
                call(callback, QVariantMap{{"ok", false}, {"record", localRecord}, {"online", true}, {"error", "network"}});
                return;
            }
            const int old = status == 200 ? fromFields(d.object()["fields"].toObject())["score"].toInt() : 0;
            if (score <= old) {
                count(game, old, [=](int rank) {
                    call(callback, QVariantMap{{"ok", true}, {"record", false}, {"online", true}, {"rank", rank}, {"best", old}});
                });
                return;
            }
            const QJsonObject replayFields{
                {"score", value(score)}, {"ticks", value(r["ticks"])}, {"seed", value(r["seed"])},
                {"inputs", value(r["inputs"].toString())}, {"ver", value(r["ver"])}, {"level", value(r["level"])}};
            const QJsonObject scoreFields{
                {"name", value(playerName())}, {"score", value(score)}, {"level", value(r["level"])},
                {"ticks", value(r["ticks"])}, {"won", value(r["won"].toBool())}};
            const QJsonObject body{{"writes", QJsonArray{
                QJsonObject{{"update", QJsonObject{{"name", docName(QStringLiteral("boards/") + b + QStringLiteral("/replays/") + uid())},
                                                   {"fields", replayFields}}},
                            {"updateTransforms", QJsonArray{nowAt()}}},
                QJsonObject{{"update", QJsonObject{{"name", docName(scorePath)}, {"fields", scoreFields}}},
                            {"updateTransforms", QJsonArray{nowAt()}}}}}};
            send("POST", m_accounts->firestoreRoot() + QStringLiteral(":commit"), &body, token,
                 [=](int st, const QJsonDocument &) {
                if (st != 200) {
                    call(callback, QVariantMap{{"ok", false}, {"record", true}, {"online", true}, {"error", st == 403 ? "refused" : "network"}});
                    return;
                }
                m_cache.clear();
                ++m_revision;
                emit changed();
                count(game, score, [=](int rank) {
                    call(callback, QVariantMap{{"ok", true}, {"record", true}, {"online", true}, {"rank", rank}, {"best", score}});
                });
            });
        });
    });
}

void Arcade::replay(const QString &mon, const QString &game, const QString &who, const QJSValue &callback)
{
    if (!rankingOn()) {
        call(callback, QVariantMap{{"ok", false}});
        return;
    }
    m_accounts->authorize([=](const QString &token) {
        send("GET", m_accounts->firestoreRoot() + QStringLiteral("/boards/") + board(game, mon) + QStringLiteral("/replays/") + who,
             nullptr, token, [=](int status, const QJsonDocument &d) {
            QVariantMap m = status == 200 ? fromFields(d.object()["fields"].toObject()) : QVariantMap();
            m["ok"] = status == 200;
            call(callback, m);
        });
    });
}

void Arcade::winners(const QString &mon, const QJSValue &callback)
{
    if (!rankingOn() || !m_accounts->loginAvailable()) {
        call(callback, QVariantList());
        return;
    }
    const QJsonObject body{{"structuredQuery", QJsonObject{
        {"from", QJsonArray{QJsonObject{{"collectionId", "winners"}}}},
        {"where", QJsonObject{{"fieldFilter", QJsonObject{
            {"field", QJsonObject{{"fieldPath", "month"}}}, {"op", "EQUAL"}, {"value", value(mon)}}}}},
        {"limit", 20}}}};
    m_accounts->authorize([=](const QString &token) {
        send("POST", m_accounts->firestoreRoot() + QStringLiteral(":runQuery"), &body, token,
             [=](int, const QJsonDocument &d) {
            QVariantList rows;
            for (const QJsonValue &v : d.array()) {
                const QJsonObject doc = v.toObject()["document"].toObject();
                if (!doc.isEmpty())
                    rows << fromFields(doc["fields"].toObject());
            }
            call(callback, rows);
        });
    });
}

void Arcade::award(const QString &mon, const QString &game, const QString &who, const QString &name, int score,
                   const QJSValue &callback)
{
    if (!m_admin) {
        call(callback, QVariantMap{{"ok", false}, {"error", "admin"}});
        return;
    }
    m_accounts->authorize([=](const QString &token) {
        const QJsonObject winner{
            {"month", value(mon)}, {"game", value(game)}, {"uid", value(who)}, {"name", value(name)}, {"score", value(score)},
            {"prize", value(m_config.value("prize").toString())}};
        const QJsonObject body{{"writes", QJsonArray{
            // Once per game and month: a second prize is refused.
            QJsonObject{{"update", QJsonObject{{"name", docName(QStringLiteral("winners/") + board(game, mon))}, {"fields", winner}}},
                        {"currentDocument", QJsonObject{{"exists", false}}},
                        {"updateTransforms", QJsonArray{nowAt()}}},
            QJsonObject{{"update", QJsonObject{{"name", docName(QStringLiteral("members/") + who)},
                                               {"fields", QJsonObject{{"lastPrize", value(board(game, mon))}}}}},
                        {"updateMask", QJsonObject{{"fieldPaths", QJsonArray{"lastPrize"}}}},
                        {"updateTransforms", QJsonArray{QJsonObject{{"fieldPath", "prizes"},
                                                                    {"increment", QJsonObject{{"integerValue", "1"}}}}}}}}}};
        send("POST", m_accounts->firestoreRoot() + QStringLiteral(":commit"), &body, token,
             [=](int st, const QJsonDocument &) {
            call(callback, QVariantMap{{"ok", st == 200}, {"error", st == 200 ? "" : st == 409 || st == 400 ? "done" : "network"}});
            if (st == 200)
                refreshAccount();
        });
    });
}
