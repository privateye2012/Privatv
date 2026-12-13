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

// The profile in use: "local" for a guest (data only on this device),
// "u_<id>" for a signed-in account.
inline QString &activeProfile()
{
    static QString id = QStringLiteral("local");
    return id;
}

inline QString profileDir(const QString &profileId = QString())
{
    QString d = dataDir() + QStringLiteral("/profiles/") + (profileId.isEmpty() ? activeProfile() : profileId);
    QDir().mkpath(d);
    return d;
}

} // namespace Paths
