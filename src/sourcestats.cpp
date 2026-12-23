#include "sourcestats.h"
#include "paths.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>

static constexpr qint64 kFailedFor = 12ll * 3600 * 1000;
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
}

void SourceStats::save() const
{
    QJsonObject addons, failed;
    for (auto it = m_addons.begin(); it != m_addons.end(); ++it)
        addons.insert(it.key(), QJsonObject{{"ok", it->ok}, {"bad", it->bad}, {"stalls", it->stalls}, {"secs", it->secs}});
    for (auto it = m_failed.begin(); it != m_failed.end(); ++it)
        if (now() - it.value() < kFailedFor)
            failed.insert(it.key(), double(it.value()));
    Paths::write(file(), QJsonDocument(QJsonObject{{"addons", addons}, {"failed", failed}}).toJson(QJsonDocument::Compact));
}

QVariantMap SourceStats::rate(const QString &addon, const QString &key) const
{
    QVariantMap out{{"bonus", 0.0}, {"poor", false}, {"failed", false}};
    const auto f = m_failed.constFind(print(key));
    out["failed"] = !key.isEmpty() && f != m_failed.constEnd() && now() - f.value() < kFailedFor;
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

void SourceStats::stalled(const QString &addon, const QString &key)
{
    if (addon.isEmpty())
        return;
    m_addons[addon].stalls += 1;
    if (!key.isEmpty())
        m_failed.insert(print(key), now());
    m_save.start();
}
