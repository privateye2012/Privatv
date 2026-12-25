#include "sourcestats.h"
#include "paths.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>

static constexpr qint64 kFailedFor = 12ll * 3600 * 1000;
static constexpr qint64 kSlowFor = 6ll * 3600 * 1000;
static constexpr qint64 kTvFor = 30ll * 24 * 3600 * 1000;  // (TVs are updated)
static constexpr double kFade = 0.96;       // the last fifty or so count

static QString file() { return Paths::dataDir() + QStringLiteral("/sources.json"); }
static qint64 now() { return QDateTime::currentMSecsSinceEpoch(); }

QString SourceStats::print(const QString &key)
{
    return QString::fromLatin1(QCryptographicHash::hash(key.toUtf8(), QCryptographicHash::Sha256).toHex().left(16));
}

SourceStats::SourceStats(QObject *parent) : QObject(parent)
{
    load();
    m_save.setSingleShot(true);
    m_save.setInterval(5000);
    connect(&m_save, &QTimer::timeout, this, &SourceStats::save);
}

SourceStats::~SourceStats()
{
    if (m_save.isActive())
        save();
}

void SourceStats::load()
{
    QFile f(file());
    if (!f.open(QIODevice::ReadOnly))
        return;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    const QJsonObject addons = o["addons"].toObject();
    for (auto it = addons.begin(); it != addons.end(); ++it) {
        const QJsonObject a = it.value().toObject();
        m_addons.insert(it.key(), Addon{a["ok"].toDouble(), a["bad"].toDouble(), a["stalls"].toDouble(), a["secs"].toDouble()});
    }
    const QJsonObject failed = o["failed"].toObject();
    for (auto it = failed.begin(); it != failed.end(); ++it)
        if (now() - qint64(it.value().toDouble()) < kFailedFor)
            m_failed.insert(it.key(), qint64(it.value().toDouble()));
    const QJsonObject slow = o["slow"].toObject();
    for (auto it = slow.begin(); it != slow.end(); ++it)
        if (now() - qint64(it.value().toDouble()) < kSlowFor)
            m_slow.insert(it.key(), qint64(it.value().toDouble()));
    m_net = qBound(0.0, o["net"].toDouble(), 2000.0);
    const QJsonObject tvs = o["tvs"].toObject();
    for (auto it = tvs.begin(); it != tvs.end(); ++it) {
        const QJsonObject t = it.value().toObject();
        Tv tv{t["way"].toString(), t["inside"].toBool(), qint64(t["notInside"].toDouble()), {}, {}};
        const QJsonObject bad = t["bad"].toObject();
        for (auto b = bad.begin(); b != bad.end(); ++b)
            tv.bad.insert(b.key(), qint64(b.value().toDouble()));
        for (const QJsonValue &g : t["good"].toArray())
            tv.good << g.toString();
        m_tvs.insert(it.key(), tv);
    }
}

void SourceStats::save() const
{
    QJsonObject addons, failed, slow;
    for (auto it = m_addons.begin(); it != m_addons.end(); ++it)
        addons.insert(it.key(), QJsonObject{{"ok", it->ok}, {"bad", it->bad}, {"stalls", it->stalls}, {"secs", it->secs}});
    for (auto it = m_failed.begin(); it != m_failed.end(); ++it)
        if (now() - it.value() < kFailedFor)
            failed.insert(it.key(), double(it.value()));
    for (auto it = m_slow.begin(); it != m_slow.end(); ++it)
        if (now() - it.value() < kSlowFor)
            slow.insert(it.key(), double(it.value()));
    QJsonObject tvs;
    for (auto it = m_tvs.begin(); it != m_tvs.end(); ++it) {
        QJsonObject bad;
        for (auto b = it->bad.begin(); b != it->bad.end(); ++b)
            if (now() - b.value() < kTvFor)
                bad.insert(b.key(), double(b.value()));
        tvs.insert(it.key(), QJsonObject{{"way", it->way}, {"inside", it->inside}, {"notInside", double(it->notInside)}, {"bad", bad},
                                         {"good", QJsonArray::fromStringList(it->good)}});
    }
    Paths::write(file(), QJsonDocument(QJsonObject{{"addons", addons}, {"failed", failed}, {"slow", slow}, {"net", m_net}, {"tvs", tvs}}).toJson(QJsonDocument::Compact));
}

QVariantMap SourceStats::tv(const QString &id) const
{
    const Tv t = m_tvs.value(print(id));
    QStringList bad;
    for (auto it = t.bad.begin(); it != t.bad.end(); ++it)
        if (now() - it.value() < kTvFor)
            bad << it.key();
    const bool notInside = !t.inside && now() - t.notInside < kTvFor;
    return {{"way", !t.way.isEmpty() ? t.way : notInside ? QStringLiteral("beside") : QStringLiteral("inside")}, {"bad", bad}, {"good", t.good}};
}

void SourceStats::tvTook(const QString &id, bool inside, const QStringList &kinds, bool refused)
{
    if (m_tvs.size() > 30)
        m_tvs.clear();
    Tv &t = m_tvs[print(id)];
    if (inside)
        t.inside = true;
    else if (refused)
        t.notInside = now();
    for (const QString &k : kinds) {
        t.bad.remove(k);
        if (!t.good.contains(k) && t.good.size() < 40)
            t.good << k;
    }
    m_save.start();
}

void SourceStats::tvRefused(const QString &id, const QStringList &kinds)
{
    if (m_tvs.size() > 30)
        m_tvs.clear();
    Tv &t = m_tvs[print(id)];
    // (What it has shown before is not what it did not like in this one.)
    for (const QString &k : kinds)
        if (!t.good.contains(k) && t.bad.size() < 40)
            t.bad.insert(k, now());
    m_save.start();
}

void SourceStats::setTvWay(const QString &id, const QString &way)
{
    m_tvs[print(id)].way = way;
    m_save.start();
}

QVariantMap SourceStats::rate(const QString &addon, const QString &key) const
{
    QVariantMap out{{"bonus", 0.0}, {"poor", false}, {"failed", false}, {"slow", false}};
    const auto f = m_failed.constFind(print(key));
    out["failed"] = !key.isEmpty() && f != m_failed.constEnd() && now() - f.value() < kFailedFor;
    const auto s = m_slow.constFind(print(key));
    out["slow"] = !key.isEmpty() && s != m_slow.constEnd() && now() - s.value() < kSlowFor;
    const auto it = m_addons.constFind(addon);
    if (it == m_addons.constEnd())
        return out;
    const double tries = it->ok + it->bad;
    // Starts out believed to work two times in three; its own record takes
    // over as it grows.
    const double works = (it->ok + 2) / (tries + 3);
    double bonus = (works - 2.0 / 3) * 45;
    if (it->ok >= 1) {
        bonus -= qBound(0.0, (it->secs - 6) * 0.7, 12.0);
        bonus -= qMin(12.0, it->stalls / qMax(1.0, it->ok) * 20);
    }
    out["bonus"] = qBound(-30.0, bonus, 15.0);
    out["poor"] = tries >= 4 && works < 0.35;
    return out;
}

double SourceStats::patience(const QString &addon) const
{
    const auto it = m_addons.constFind(addon);
    if (it == m_addons.constEnd() || it->ok < 3)
        return 18;
    return qBound(12.0, it->secs * 3, 25.0);
}

void SourceStats::started(const QString &addon, const QString &key, double secs)
{
    if (addon.isEmpty())
        return;
    // The ones that did not start just before this one did: now they count.
    for (const Miss &m : std::as_const(m_misses)) {
        if (now() - m.at > 5 * 60 * 1000)
            continue;
        Addon &a = m_addons[m.addon];
        a.ok *= kFade;
        a.bad = a.bad * kFade + 1;
        a.stalls *= kFade;
        if (!m.key.isEmpty())
            m_failed.insert(print(m.key), m.at);
    }
    m_misses.clear();
    Addon &a = m_addons[addon];
    a.secs = a.ok < 1 ? secs : a.secs * 0.75 + secs * 0.25;
    a.ok = a.ok * kFade + 1;
    a.bad *= kFade;
    a.stalls *= kFade;
    m_failed.remove(print(key));
    if (m_failed.size() > 400)
        m_failed.clear();
    m_save.start();
}

void SourceStats::failed(const QString &addon, const QString &key)
{
    if (addon.isEmpty())
        return;
    m_misses.append({addon, key, now()});
    while (m_misses.size() > 30)
        m_misses.removeFirst();
}

void SourceStats::stalled(const QString &addon, const QString &key, double mbps)
{
    if (addon.isEmpty())
        return;
    m_addons[addon].stalls += 1;
    // (That much did not get here, whatever the best moments were.)
    if (mbps > 1)
        m_net = m_net > 0 ? qMin(m_net, mbps) : mbps;
    late(addon, key);
}

void SourceStats::late(const QString &addon, const QString &key)
{
    if (addon.isEmpty() || key.isEmpty())
        return;
    if (m_slow.size() > 400)
        m_slow.clear();
    m_slow.insert(print(key), now());
    m_save.start();
}

void SourceStats::arrived(double mbps, bool atLeast)
{
    if (!(mbps > 0.5) || (atLeast && mbps <= qMax(25.0, m_net)))
        return;
    // Quickly up (it can do it), slowly down (that place may be the slow one).
    m_net = m_net <= 0 ? mbps : mbps > m_net ? (m_net + mbps) / 2 : m_net * 0.85 + mbps * 0.15;
    m_save.start();
}
