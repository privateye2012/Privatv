#pragma once
#include <QDir>
#include <QStandardPaths>
#include <QString>

// Where PrivaTV keeps its data. Everything that belongs to a user lives
// under profiles/<id>/ so that real accounts can be added later without
// changing the storage layout.
namespace Paths {

inline QString dataDir()
{
    QString d = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
    QDir().mkpath(d);
    return d;
}

inline QString cacheDir()
{
    QString d = QStandardPaths::writableLocation(QStandardPaths::CacheLocation);
    QDir().mkpath(d);
    return d;
}

inline QString profileDir(const QString &profileId = QStringLiteral("local"))
{
    QString d = dataDir() + QStringLiteral("/profiles/") + profileId;
    QDir().mkpath(d);
    return d;
}

} // namespace Paths
