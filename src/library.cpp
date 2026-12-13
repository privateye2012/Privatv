#include "library.h"
#include "paths.h"

#include <QDateTime>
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
}

void Library::reload()
{
    m_continue.clear();
    m_favorites.clear();
    QFile f(libraryFile());
    if (f.open(QIODevice::ReadOnly)) {
        const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
        m_continue = o["continue"].toArray().toVariantList();
        m_favorites = o["favorites"].toArray().toVariantList();
    }
    emit changed();
}

QVariantMap Library::data() const
{
    return {{"continue", m_continue}, {"favorites", m_favorites}};
}

void Library::setData(const QVariantMap &data)
{
    m_continue = data.value("continue").toList();
    m_favorites = data.value("favorites").toList();
    save();
    emit changed();
}

void Library::save() const
{
    QFile f(libraryFile());
    if (f.open(QIODevice::WriteOnly))
        f.write(QJsonDocument(QJsonObject{{"continue", QJsonArray::fromVariantList(m_continue)},
                                          {"favorites", QJsonArray::fromVariantList(m_favorites)}})
                    .toJson(QJsonDocument::Compact));
}

void Library::saveProgress(const QVariantMap &item, const QString &videoId, const QString &videoTitle,
                           double position, double duration)
{
    const QString id = item.value("id").toString();
    if (id.isEmpty() || duration <= 0)
        return;
    for (int i = 0; i < m_continue.size(); ++i)
        if (m_continue[i].toMap().value("id") == id)
            m_continue.removeAt(i--);

    // Finished (or barely started) items do not belong in the list.
    const bool finished = position / duration > 0.92;
    if (!finished && position > 30) {
        m_continue.prepend(QVariantMap{
            {"id", id}, {"type", item.value("type")}, {"name", item.value("name")},
            {"poster", item.value("poster")}, {"background", item.value("background")},
            {"videoId", videoId}, {"videoTitle", videoTitle},
            {"position", position}, {"duration", duration},
            {"updated", QDateTime::currentSecsSinceEpoch()},
        });
        while (m_continue.size() > 30)
            m_continue.removeLast();
    }
    save();
    emit changed();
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

void Library::removeProgress(const QString &id)
{
    for (int i = 0; i < m_continue.size(); ++i)
        if (m_continue[i].toMap().value("id") == id)
            m_continue.removeAt(i--);
    save();
    emit changed();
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
            emit changed();
            return false;
        }
    }
    m_favorites.prepend(QVariantMap{{"id", id}, {"type", item.value("type")}, {"name", item.value("name")},
                                    {"poster", item.value("poster")}});
    save();
    emit changed();
    return true;
}
