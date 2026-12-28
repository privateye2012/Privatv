#include "alerts.h"
#include "addonmanager.h"
#include "library.h"
#include "playback.h"
#include "settings.h"

#include <QDateTime>
#include <QSet>
#include <memory>

static const qint64 kDay = 24LL * 3600 * 1000;

Alerts::Alerts(AddonManager *addons, Library *library, Settings *settings, QObject *parent)
    : QObject(parent), m_addons(addons), m_library(library), m_settings(settings)
{
    connect(m_settings, &Settings::valueChanged, this, [this](const QString &key, const QVariant &) {
        if (key == QLatin1String("alertEpisodes"))
            emit changed();
    });
    m_timer.setSingleShot(true);
    connect(&m_timer, &QTimer::timeout, this, &Alerts::check);
    // A while after start-up (not during it), then every 6 hours.
    m_timer.start(90 * 1000);
    connect(m_library, &Library::alertsReplaced, this, &Alerts::changed);
}

QVariantMap Alerts::data() const { return m_library->alertsData(); }

void Alerts::store(const QVariantMap &d)
{
    m_library->setAlertsData(d);
    emit changed();
}

bool Alerts::episodesOn() const { return m_settings->value("alertEpisodes").toBool(); }
bool Alerts::shows(const QVariantMap &a) const
{
    return a.value("kind") == QLatin1String("episode") && episodesOn();
}

QVariantList Alerts::inbox() const
{
    QVariantList out;
    for (const QVariant &v : data().value("inbox").toList())
        if (shows(v.toMap()))
            out.append(v);
    return out;
}

int Alerts::unread() const
{
    int n = 0;
    for (const QVariant &v : inbox())
        if (!v.toMap().value("read").toBool())
            ++n;
    return n;
}

void Alerts::markAllRead()
{
    QVariantMap d = data();
    QVariantList in = d.value("inbox").toList();
    bool any = false;
    for (QVariant &v : in) {
        QVariantMap m = v.toMap();
        if (!m.value("read").toBool()) {
            m["read"] = true;
            v = m;
            any = true;
        }
    }
    if (!any)
        return;
    d["inbox"] = in;
    store(d);
}

void Alerts::remove(const QString &id, const QString &kind)
{
    QVariantMap d = data();
    QVariantList in = d.value("inbox").toList();
    for (int i = 0; i < in.size(); ++i) {
        const QVariantMap m = in[i].toMap();
        if (m.value("id") == id && (kind.isEmpty() || m.value("kind") == kind))
            in.removeAt(i--);
    }
    d["inbox"] = in;
    store(d);
}

void Alerts::clear()
{
    // Only the kinds shown: the others stay for when they are turned on.
    QVariantMap d = data();
    QVariantList in = d.value("inbox").toList();
    for (int i = 0; i < in.size(); ++i)
        if (shows(in[i].toMap()))
            in.removeAt(i--);
    d["inbox"] = in;
    store(d);
}

void Alerts::checkNow()
{
    m_timer.stop();
    check();
}

void Alerts::push(QVariantMap alert)
{
    alert["at"] = QDateTime::currentMSecsSinceEpoch();
    alert["read"] = false;
    QVariantMap d = data();
    QVariantList in = d.value("inbox").toList();
    // One alert per title and kind: the newest replaces the old one.
    for (int i = 0; i < in.size(); ++i) {
        const QVariantMap m = in[i].toMap();
        if (m.value("id") == alert.value("id") && m.value("kind") == alert.value("kind"))
            in.removeAt(i--);
    }
    in.prepend(alert);
    while (in.size() > 50)
        in.removeLast();
    d["inbox"] = in;
    store(d);
    emit newAlert(alert);
}

void Alerts::check()
{
    // Never while a film plays (the network and the processor are for it).
    if (Playback::isActive() || m_busy) {
        m_timer.start(10 * 60 * 1000);
        return;
    }
    if (episodesOn())
        checkEpisodes();
    m_timer.start(6 * 3600 * 1000);
}

// ------------------------------------------------------------ episodes

void Alerts::checkEpisodes()
{
    // The series followed: being watched, favourites, with episodes seen.
    QStringList ids;
    QSet<QString> seen;
    auto add = [&](const QVariantList &list) {
        for (const QVariant &v : list) {
            const QVariantMap m = v.toMap();
            const QString id = m.value("id").toString();
            if (m.value("type") != QLatin1String("series") || id.isEmpty() || seen.contains(id) || ids.size() >= 25)
                continue;
            seen.insert(id);
            ids << id;
        }
    };
    add(m_library->continueWatching());
    add(m_library->favorites());
    add(m_library->watchedList());
    if (ids.isEmpty())
        return;

    m_busy = true;
    auto left = std::make_shared<int>(ids.size());
    for (const QString &id : ids) {
        m_addons->loadMeta(QStringLiteral("series"), id, std::function<void(QVariant)>([this, id, left](QVariant v) {
            const QVariantMap meta = v.toMap();
            const qint64 now = QDateTime::currentMSecsSinceEpoch();
            // The newest episode already out.
            QVariantMap latest;
            qint64 latestAt = 0;
            for (const QVariant &ev : meta.value("videos").toList()) {
                const QVariantMap e = ev.toMap();
                if (e.value("season").toInt() <= 0)
                    continue;
                const QDateTime at = QDateTime::fromString(e.value("released").toString(), Qt::ISODate);
                if (!at.isValid() || at.toMSecsSinceEpoch() > now)
                    continue;
                if (at.toMSecsSinceEpoch() > latestAt) {
                    latestAt = at.toMSecsSinceEpoch();
                    latest = e;
                }
            }
            if (latestAt > 0) {
                QVariantMap d = data();
                QVariantMap last = d.value("lastEp").toMap();
                const bool known = last.contains(id);
                const qint64 before = last.value(id).toLongLong();
                if (latestAt != before) {
                    last[id] = latestAt;
                    d["lastEp"] = last;
                    m_library->setAlertsData(d);
                }
                // The first look at a series only learns where it is.
                if (known && latestAt > before && now - latestAt < 14 * kDay
                    && !m_library->isWatched(id, latest.value("id").toString())) {
                    push(QVariantMap{{"kind", "episode"}, {"id", id}, {"type", "series"},
                                     {"name", meta.value("name")}, {"poster", meta.value("poster")},
                                     {"background", meta.value("background")}, {"videoId", latest.value("id")},
                                     {"season", latest.value("season")}, {"episode", latest.value("episode")},
                                     {"title", latest.value("name", latest.value("title"))}});
                }
            }
            if (--*left == 0) {
                m_busy = false;
                emit changed();
            }
        }));
    }
}
