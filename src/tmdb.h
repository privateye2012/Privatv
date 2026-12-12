#pragma once
#include <QHash>
#include <QJSValue>
#include <QJsonArray>
#include <QJsonObject>
#include <QObject>
#include <QTimer>
#include <functional>

class QNetworkAccessManager;
class Settings;

// Replaces titles, synopses, posters and backgrounds coming from Stremio
// add-ons with the versions in the chosen language (Portuguese by default),
// using The Movie Database. Results are cached on disk, so each title is
// only looked up once.
class QJSEngine;

class Tmdb : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool enabled READ enabled NOTIFY enabledChanged)
public:
    Tmdb(Settings *settings, QNetworkAccessManager *nam, QObject *parent = nullptr);
    void setEngine(QJSEngine *engine) { m_engine = engine; }

    // Finds the best trailer, trying the content language first (pt-PT),
    // then Brazilian Portuguese (usually dubbed) and finally English.
    // Calls back with {key, name, language} of a YouTube video, or null.
    Q_INVOKABLE void trailer(const QString &type, const QString &id, const QJSValue &callback);

    bool enabled() const;
    void enrichList(const QJsonArray &items, std::function<void(QJsonArray)> done);
    void enrichOne(const QJsonObject &item, std::function<void(QJsonObject)> done);

private:
    struct Entry {
        QString title, overview, poster, background;
        qint64 tmdbId = 0;
        bool isTv = false;
        bool miss = false;
    };
    QString language() const;
    QString cacheKey(const QString &id) const;
    void lookup(const QString &id, const QString &type, std::function<void()> done);
    QJsonObject apply(QJsonObject item) const;
    void loadCache();
    void scheduleSave();

    Settings *m_settings;
    QNetworkAccessManager *m_nam;
    QHash<QString, Entry> m_cache;
    QTimer m_saveTimer;
    QJSEngine *m_engine = nullptr;

signals:
    void enabledChanged();

private:
    void findVideos(qint64 tmdbId, bool isTv, QStringList languages, QJSValue cb);
};
