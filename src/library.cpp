#include "library.h"
#include <QDate>
#include "paths.h"
#include "playback.h"

#include <QDateTime>
#include <algorithm>
#include <limits>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>

static QString libraryFile()
{
    return Paths::profileDir() + QStringLiteral("/library.json");
}

Library::Library(QObject *parent) : QObject(parent)
{
    reload();
    // The film is over: the menus catch up with what changed meanwhile.
    connect(Playback::instance(), &Playback::activeChanged, this, [this] {
        if (!Playback::isActive() && m_deferred)
            touch();
    });
}

void Library::reload()
{
    m_continue.clear();
    m_favorites.clear();
    m_later.clear();
    m_intros.clear();
    m_stats.clear();
    m_alerts.clear();
    QFile f(libraryFile());
    if (f.open(QIODevice::ReadOnly)) {
        const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
        m_continue = o["continue"].toArray().toVariantList();
        m_favorites = o["favorites"].toArray().toVariantList();
        m_later = o["later"].toArray().toVariantList();
        m_intros = o["intros"].toObject().toVariantMap();
        m_stats = o["stats"].toObject().toVariantMap();
        m_alerts = o["alerts"].toObject().toVariantMap();
        m_watched = o["watched"].toObject().toVariantMap();
        m_subs = o["subs"].toObject().toVariantMap();
        m_picks = o["picks"].toArray().toVariantList();
    } else {
        m_picks.clear();
        m_watched.clear();
        m_subs.clear();
    }
    emit alertsReplaced();
    touch();
}

QVariantMap Library::data() const
{
    return {{"continue", m_continue}, {"favorites", m_favorites}, {"later", m_later}, {"intros", m_intros}, {"stats", m_stats}, {"alerts", m_alerts}, {"watched", m_watched}, {"subs", m_subs}, {"picks", m_picks}};
}

void Library::setData(const QVariantMap &data)
{
    m_continue = data.value("continue").toList();
    m_favorites = data.value("favorites").toList();
    m_watched = data.value("watched").toMap();
    // An older JIMMY sends no subtitles: keep ours instead of wiping them.
    if (data.contains("subs"))
        m_subs = data.value("subs").toMap();
    if (data.contains("picks"))
        m_picks = data.value("picks").toList();
    if (data.contains("later"))
        m_later = data.value("later").toList();
    if (data.contains("intros"))
        m_intros = data.value("intros").toMap();
    if (data.contains("alerts")) {
        m_alerts = data.value("alerts").toMap();
        emit alertsReplaced();
    }
    if (data.contains("stats")) {
        // Several boxes count on their own: keep the larger of each.
        const QVariantMap other = data.value("stats").toMap();
        QVariantMap days = m_stats.value("days").toMap();
        const QVariantMap od = other.value("days").toMap();
        for (auto it = od.begin(); it != od.end(); ++it)
            days[it.key()] = qMax(days.value(it.key()).toDouble(), it.value().toDouble());
        m_stats["days"] = days;
        m_stats["total"] = qMax(m_stats.value("total").toDouble(), other.value("total").toDouble());
        emit statsChanged();
    }
    save();
    touch();
}

void Library::save() const
{
    QFile f(libraryFile());
    if (f.open(QIODevice::WriteOnly))
        f.write(QJsonDocument(QJsonObject{{"continue", QJsonArray::fromVariantList(m_continue)},
                                {"watched", QJsonObject::fromVariantMap(m_watched)},
                                {"subs", QJsonObject::fromVariantMap(m_subs)},
                                {"picks", QJsonArray::fromVariantList(m_picks)},
                                {"later", QJsonArray::fromVariantList(m_later)},
                                {"intros", QJsonObject::fromVariantMap(m_intros)},
                                {"stats", QJsonObject::fromVariantMap(m_stats)},
                                {"alerts", QJsonObject::fromVariantMap(m_alerts)},
                                          {"favorites", QJsonArray::fromVariantList(m_favorites)}})
                    .toJson(QJsonDocument::Compact));
}

void Library::saveProgress(const QVariantMap &item, const QString &videoId, const QString &videoTitle,
                           double position, double duration)
{
    const QString id = item.value("id").toString();
    if (id.isEmpty() || duration <= 0)
        return;
    countTime(videoId.isEmpty() ? id : videoId, position);
    QVariantMap source = m_pendingSource.value(id);
    // Started: it leaves "Ver mais tarde" for "Continuar a ver".
    for (int i = 0; i < m_later.size(); ++i)
        if (m_later[i].toMap().value("id") == id)
            m_later.removeAt(i--);
    for (int i = 0; i < m_continue.size(); ++i)
        if (m_continue[i].toMap().value("id") == id) {
            if (source.isEmpty())
                source = m_continue[i].toMap().value("source").toMap();
            m_continue.removeAt(i--);
        }

    // Finished (or barely started) items do not belong in the list.
    const bool finished = position / duration > 0.92;
    if (finished)
        addWatched(item, {videoId.isEmpty() ? id : videoId}, item.value("type") != QLatin1String("series"));
    if (!finished && position > 30) {
        m_pendingSource.remove(id);
        m_continue.prepend(QVariantMap{
            {"id", id}, {"type", item.value("type")}, {"name", item.value("name")},
            {"poster", item.value("poster")}, {"background", item.value("background")},
            {"videoId", videoId}, {"videoTitle", videoTitle},
            {"position", position}, {"duration", duration},
            {"updated", QDateTime::currentSecsSinceEpoch()},
            {"source", source},
        });
        while (m_continue.size() > 30)
            m_continue.removeLast();
    }
    save();
    touch();
}

double Library::progress(const QString &videoId) const
{
    for (const QVariant &v : m_continue) {
        const QVariantMap m = v.toMap();
        if (m.value("videoId") == videoId)
            return m.value("position").toDouble();
    }
    return 0;
}

void Library::rememberSource(const QString &id, const QVariantMap &source)
{
    if (!id.isEmpty())
        m_pendingSource.insert(id, source);
}

QVariantMap Library::lastSource(const QString &id) const
{
    if (m_pendingSource.contains(id))
        return m_pendingSource.value(id);
    for (const QVariant &v : m_continue) {
        const QVariantMap m = v.toMap();
        if (m.value("id") == id)
            return m.value("source").toMap();
    }
    return {};
}

void Library::removeProgress(const QString &id)
{
    m_pendingSource.remove(id);
    for (int i = 0; i < m_continue.size(); ++i)
        if (m_continue[i].toMap().value("id") == id)
            m_continue.removeAt(i--);
    save();
    touch();
}

void Library::saveSubtitle(const QString &videoId, const QVariantMap &state)
{
    if (videoId.isEmpty())
        return;
    QVariantMap s = state;
    s.insert("updated", QDateTime::currentSecsSinceEpoch());
    if (m_subs.value(videoId).toMap().value("sub") == s.value("sub")
        && m_subs.value(videoId).toMap().value("delay") == s.value("delay")
        && m_subs.value(videoId).toMap().value("speed") == s.value("speed"))
        return;
    m_subs.insert(videoId, s);
    // Only the most recent 300 titles/episodes.
    while (m_subs.size() > 300) {
        QString oldest;
        qint64 when = std::numeric_limits<qint64>::max();
        for (auto it = m_subs.cbegin(); it != m_subs.cend(); ++it) {
            const qint64 u = it.value().toMap().value("updated").toLongLong();
            if (u < when) { when = u; oldest = it.key(); }
        }
        m_subs.remove(oldest);
    }
    save();
    touch();
}

void Library::saveIntro(const QString &videoId, double start, double end)
{
    if (videoId.isEmpty())
        return;
    m_intros[videoId] = QVariantMap{{"start", start}, {"end", end}};
    // Only the latest few hundred.
    while (m_intros.size() > 500)
        m_intros.erase(m_intros.begin());
    save();
}

QVariantMap Library::introFor(const QString &videoId) const
{
    return m_intros.value(videoId).toMap();
}

QVariantMap Library::subtitleFor(const QString &videoId) const
{
    return m_subs.value(videoId).toMap();
}

bool Library::isFavorite(const QString &id) const
{
    for (const QVariant &v : m_favorites)
        if (v.toMap().value("id") == id)
            return true;
    return false;
}

bool Library::toggleFavorite(const QVariantMap &item)
{
    const QString id = item.value("id").toString();
    for (int i = 0; i < m_favorites.size(); ++i) {
        if (m_favorites[i].toMap().value("id") == id) {
            m_favorites.removeAt(i);
            save();
            touch();
            return false;
        }
    }
    m_favorites.prepend(QVariantMap{{"id", id}, {"type", item.value("type")}, {"name", item.value("name")},
                                    {"poster", item.value("poster")}});
    save();
    touch();
    return true;
}

void Library::countTime(const QString &videoId, double position)
{
    // Saved every 10 s while playing: the time since the last save counts,
    // unless it jumped (a seek, the end).
    const double last = m_lastPos.value(videoId, -1);
    m_lastPos[videoId] = position;
    if (last < 0)
        return;
    const double delta = position - last;
    if (delta <= 0 || delta > 30)
        return;
    const QString today = QDate::currentDate().toString(Qt::ISODate);
    QVariantMap days = m_stats.value("days").toMap();
    days[today] = days.value(today).toDouble() + delta;
    // Two months of days are plenty.
    const QString oldest = QDate::currentDate().addDays(-60).toString(Qt::ISODate);
    for (auto it = days.begin(); it != days.end();)
        it = it.key() < oldest ? days.erase(it) : std::next(it);
    m_stats["days"] = days;
    m_stats["total"] = m_stats.value("total").toDouble() + delta;
    emit statsChanged();
}

QVariantMap Library::stats() const
{
    const QVariantMap days = m_stats.value("days").toMap();
    const QDate today = QDate::currentDate();
    QVariantList last7;
    double week = 0;
    for (int i = 6; i >= 0; --i) {
        const double s = days.value(today.addDays(-i).toString(Qt::ISODate)).toDouble();
        last7 << s;
        week += s;
    }
    // Days in a row with something watched (today may still be empty).
    int streak = 0;
    for (int i = days.value(today.toString(Qt::ISODate)).toDouble() > 0 ? 0 : 1; i < 60; ++i) {
        if (days.value(today.addDays(-i).toString(Qt::ISODate)).toDouble() < 60)
            break;
        ++streak;
    }
    return {{"total", m_stats.value("total").toDouble()}, {"week", week}, {"last7", last7}, {"streak", streak}};
}

bool Library::isLater(const QString &id) const
{
    for (const QVariant &v : m_later)
        if (v.toMap().value("id") == id)
            return true;
    return false;
}

bool Library::toggleLater(const QVariantMap &item)
{
    const QString id = item.value("id").toString();
    for (int i = 0; i < m_later.size(); ++i) {
        if (m_later[i].toMap().value("id") == id) {
            m_later.removeAt(i);
            save();
            touch();
            return false;
        }
    }
    // Added at the end: the list is watched in the order it was made.
    m_later.append(QVariantMap{{"id", id}, {"type", item.value("type")}, {"name", item.value("name")},
                               {"poster", item.value("poster")}, {"background", item.value("background")}});
    save();
    touch();
    return true;
}

void Library::touch()
{
    // While a film plays the progress is saved every 10 s: telling the
    // hidden menus each time would redraw their rows and posters behind the
    // video for nothing. They are told once, when the film ends.
    if (Playback::isActive()) {
        m_deferred = true;
        return;
    }
    m_deferred = false;
    ++m_revision;
    emit changed();
}

void Library::addWatched(const QVariantMap &item, const QStringList &videoIds, bool whole)
{
    const QString id = item.value("id").toString();
    QVariantMap w = m_watched.value(id).toMap();
    QStringList videos = w.value("videos").toStringList();
    for (const QString &v : videoIds)
        if (!v.isEmpty() && !videos.contains(v))
            videos << v;
    w["type"] = item.value("type");
    w["name"] = item.value("name");
    w["poster"] = item.value("poster");
    w["videos"] = videos;
    w["all"] = whole || w.value("all").toBool();
    w["updated"] = QDateTime::currentSecsSinceEpoch();
    m_watched[id] = w;
}

QVariantMap Library::state(const QString &id) const
{
    QVariantMap st{{"favorite", isFavorite(id)}, {"later", isLater(id)}, {"watching", false}, {"progress", 0.0},
                   {"watched", false}, {"episodesWatched", 0}};
    for (const QVariant &v : m_continue) {
        const QVariantMap m = v.toMap();
        if (m.value("id") == id) {
            const double d = m.value("duration").toDouble();
            st["watching"] = true;
            st["progress"] = d > 0 ? m.value("position").toDouble() / d : 0.0;
            break;
        }
    }
    const QVariantMap w = m_watched.value(id).toMap();
    if (!w.isEmpty()) {
        st["watched"] = w.value("all").toBool();
        st["episodesWatched"] = w.value("videos").toList().size();
    }
    return st;
}

bool Library::isWatched(const QString &id, const QString &videoId) const
{
    const QVariantMap w = m_watched.value(id).toMap();
    if (w.isEmpty())
        return false;
    if (videoId.isEmpty() || (w.value("all").toBool() && w.value("type") != QLatin1String("series")))
        return w.value("all").toBool();
    return w.value("videos").toStringList().contains(videoId);
}

void Library::setWatched(const QVariantMap &meta, const QString &videoId, bool watched)
{
    const QString id = meta.value("id").toString();
    if (id.isEmpty())
        return;
    const bool series = meta.value("type") == QLatin1String("series");
    QStringList ids;
    if (!videoId.isEmpty()) {
        ids << videoId;
    } else if (series) {
        for (const QVariant &v : meta.value("videos").toList())
            ids << v.toMap().value("id").toString();
    } else {
        ids << id;
    }
    if (watched) {
        addWatched(meta, ids, videoId.isEmpty());
        // Seen to the end: no longer "continue watching" (for that episode).
        for (int i = 0; i < m_continue.size(); ++i) {
            const QVariantMap c = m_continue[i].toMap();
            if (c.value("id") == id && (videoId.isEmpty() || c.value("videoId") == videoId))
                m_continue.removeAt(i--);
        }
    } else {
        QVariantMap w = m_watched.value(id).toMap();
        QStringList videos = w.value("videos").toStringList();
        for (const QString &v : ids)
            videos.removeAll(v);
        w["videos"] = videos;
        w["all"] = false;
        if (videos.isEmpty())
            m_watched.remove(id);
        else
            m_watched[id] = w;
    }
    save();
    touch();
}

QVariantList Library::watchedList() const
{
    QVariantList out;
    for (auto it = m_watched.cbegin(); it != m_watched.cend(); ++it) {
        const QVariantMap w = it.value().toMap();
        out.append(QVariantMap{{"id", it.key()}, {"type", w.value("type")}, {"name", w.value("name")},
                               {"poster", w.value("poster")}, {"all", w.value("all")},
                               {"episodes", w.value("videos").toList().size()},
                               {"updated", w.value("updated")}});
    }
    std::sort(out.begin(), out.end(), [](const QVariant &a, const QVariant &b) {
        return a.toMap().value("updated").toLongLong() > b.toMap().value("updated").toLongLong();
    });
    return out;
}

namespace {
QVariantMap cleanItem(const QVariantMap &m)
{
    return {{"id", m.value("id").toString().left(80)}, {"type", m.value("type").toString().left(20)},
            {"name", m.value("name").toString().left(120)}, {"poster", m.value("poster").toString().left(400)}};
}
} // namespace

int Library::addFavorites(const QVariantList &items)
{
    int added = 0;
    for (const QVariant &v : items) {
        const QVariantMap m = cleanItem(v.toMap());
        if (m.value("id").toString().isEmpty() || isFavorite(m.value("id").toString()))
            continue;
        m_favorites.append(m);
        ++added;
    }
    if (added) {
        save();
        touch();
    }
    return added;
}

void Library::addPicks(const QString &from, const QVariantList &items)
{
    QVariantList list;
    for (const QVariant &v : items) {
        const QVariantMap m = cleanItem(v.toMap());
        if (!m.value("id").toString().isEmpty() && list.size() < 40)
            list << m;
    }
    if (list.isEmpty())
        return;
    removePicks(from);
    m_picks.prepend(QVariantMap{{"from", from.left(60)}, {"at", QDateTime::currentSecsSinceEpoch()}, {"items", list}});
    while (m_picks.size() > 4)        // the last few friends
        m_picks.removeLast();
    save();
    touch();
}

void Library::removePicks(const QString &from)
{
    for (int i = 0; i < m_picks.size(); ++i)
        if (m_picks[i].toMap().value("from") == from)
            m_picks.removeAt(i--);
    save();
    touch();
}
