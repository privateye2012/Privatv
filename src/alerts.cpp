#include "alerts.h"
#include "addonmanager.h"
#include "library.h"
#include "playback.h"
#include "settings.h"

#include <QDateTime>
#include <QRegularExpression>
#include <QSet>
#include <memory>

static const qint64 kDay = 24LL * 3600 * 1000;

Alerts::Alerts(AddonManager *addons, Library *library, Settings *settings, QObject *parent)
    : QObject(parent), m_addons(addons), m_library(library), m_settings(settings)
{
    connect(m_settings, &Settings::valueChanged, this, [this](const QString &key, const QVariant &) {
        if (key == QLatin1String("alertEpisodes") || key == QLatin1String("alertQuality"))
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
bool Alerts::qualityOn() const { return m_settings->value("alertQuality").toBool(); }
bool Alerts::shows(const QVariantMap &a) const
{
    return a.value("kind") == QLatin1String("quality") ? qualityOn() : episodesOn();
}

QVariantList Alerts::inbox() const
{
    QVariantList out;
    for (const QVariant &v : data().value("inbox").toList())
        if (shows(v.toMap()))
            out.append(v);
    return out;
}
QVariantList Alerts::watching() const
{
    return qualityOn() ? data().value("watch").toList() : QVariantList();
}

int Alerts::unread() const
{
    int n = 0;
    for (const QVariant &v : inbox())
        if (!v.toMap().value("read").toBool())
            ++n;
    return n;
}

int Alerts::rankOf(const QString &q)
{
    return q == QLatin1String("4K") ? 3 : q == QLatin1String("1080p") ? 2 : q == QLatin1String("720p") ? 1 : 0;
}

int Alerts::qualityRank(const QString &text)
{
    const QString t = text.toLower();
    // Filmed in the cinema: never what anyone is waiting for.
    static const QRegularExpression cam(QStringLiteral("\\b(cam|camrip|hdcam|ts|hdts|telesync|tc|telecine)\\b"));
    if (cam.match(t).hasMatch())
        return 0;
    if (t.contains(QLatin1String("2160")) || t.contains(QLatin1String("4k")) || t.contains(QLatin1String("uhd")))
        return 3;
    if (t.contains(QLatin1String("1080")))
        return 2;
    if (t.contains(QLatin1String("720")))
        return 1;
    return 0;
}

QString Alerts::qualityFor(const QString &id) const
{
    for (const QVariant &v : watching())
        if (v.toMap().value("id") == id)
            return v.toMap().value("quality").toString();
    return QString();
}

void Alerts::setQualityAlert(const QVariantMap &meta, const QString &quality)
{
    const QString id = meta.value("id").toString();
    if (id.isEmpty())
        return;
    QVariantMap d = data();
    QVariantList watch = d.value("watch").toList();
    for (int i = 0; i < watch.size(); ++i)
        if (watch[i].toMap().value("id") == id)
            watch.removeAt(i--);
    if (!quality.isEmpty()) {
        watch.append(QVariantMap{{"id", id}, {"type", meta.value("type")}, {"name", meta.value("name")},
                                 {"poster", meta.value("poster")}, {"background", meta.value("background")},
                                 {"quality", quality}, {"added", QDateTime::currentMSecsSinceEpoch()}});
    }
    d["watch"] = watch;
    store(d);
    if (quality.isEmpty())
        return;
    // Maybe it's there already.
    const QVariantMap item = watch.last().toMap();
    bestQuality(item, [this, id, quality](int best, QString) {
        static const QStringList names{QString(), QStringLiteral("720p"), QStringLiteral("1080p"), QStringLiteral("4K")};
        emit qualityChecked(id, names.value(best));
        if (best >= rankOf(quality) && qualityFor(id) == quality) {
            QVariantMap d = data();
            QVariantList w = d.value("watch").toList();
            for (int i = 0; i < w.size(); ++i)
                if (w[i].toMap().value("id") == id)
                    w.removeAt(i--);
            d["watch"] = w;
            store(d);
            emit qualityNow(id, names.value(best));
        }
    });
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
    if (qualityOn())
        checkQualities();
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

// ------------------------------------------------------------ qualities

void Alerts::bestQuality(const QVariantMap &item, std::function<void(int, QString)> done)
{
    auto best = std::make_shared<int>(0);
    auto from = std::make_shared<QString>();
    m_addons->loadStreams(
        item.value("type").toString(), item.value("id").toString(),
        [best, from](QVariantMap group) {
            for (const QVariant &v : group.value("streams").toList()) {
                const QVariantMap s = v.toMap();
                const int r = qualityRank(s.value("name").toString() + QLatin1Char(' ') + s.value("title").toString());
                if (r > *best) {
                    *best = r;
                    *from = group.value("addonName").toString();
                }
            }
        },
        [best, from, done] { done(*best, *from); });
}

void Alerts::checkQualities()
{
    static const QStringList names{QString(), QStringLiteral("720p"), QStringLiteral("1080p"), QStringLiteral("4K")};
    const QVariantList watch = watching();
    for (const QVariant &v : watch) {
        const QVariantMap item = v.toMap();
        // Waited half a year: it's not coming.
        if (QDateTime::currentMSecsSinceEpoch() - item.value("added").toLongLong() > 180 * kDay) {
            setQualityAlert(item, QString());
            continue;
        }
        bestQuality(item, [this, item](int best, QString from) {
            const QString id = item.value("id").toString();
            const QString wanted = item.value("quality").toString();
            if (best < rankOf(wanted) || qualityFor(id) != wanted)
                return;
            QVariantMap d = data();
            QVariantList w = d.value("watch").toList();
            for (int i = 0; i < w.size(); ++i)
                if (w[i].toMap().value("id") == id)
                    w.removeAt(i--);
            d["watch"] = w;
            m_library->setAlertsData(d);
            push(QVariantMap{{"kind", "quality"}, {"id", id}, {"type", item.value("type")},
                             {"name", item.value("name")}, {"poster", item.value("poster")},
                             {"background", item.value("background")}, {"quality", names.value(best)},
                             {"addonName", from}});
        });
    }
}
