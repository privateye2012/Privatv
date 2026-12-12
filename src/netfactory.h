#pragma once
#include <QNetworkAccessManager>
#include <QNetworkDiskCache>
#include <QQmlNetworkAccessManagerFactory>
#include "paths.h"

// Gives QML (posters, logos) a network manager with a disk cache, so images
// are downloaded once and then read from disk. Important on a slow box.
class CachedNamFactory : public QQmlNetworkAccessManagerFactory
{
public:
    QNetworkAccessManager *create(QObject *parent) override
    {
        auto *nam = new QNetworkAccessManager(parent);
        auto *cache = new QNetworkDiskCache(nam);
        cache->setCacheDirectory(Paths::cacheDir() + QStringLiteral("/images"));
        cache->setMaximumCacheSize(300 * 1024 * 1024);
        nam->setCache(cache);
        nam->setTransferTimeout(20000);
        return nam;
    }
};
