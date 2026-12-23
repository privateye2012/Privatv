#pragma once
#include <cstdio>
#include <QDir>
#include <QDirIterator>
#include <QFile>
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

// Writes a file whole or not at all (the box switched off half way leaves
// the old one, not an empty one), readable by this app's user only: they
// hold sessions, keys and add-on links with passwords in them.
// (Not QSaveFile: it waits for the disk, and with a torrent being written
// the picture would stop with it.)
inline bool write(const QString &path, const QByteArray &data)
{
    const QString part = path + QStringLiteral(".new");
    QFile f(part);
    if (!f.open(QIODevice::WriteOnly | QIODevice::Truncate))
        return false;
    f.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    const bool whole = f.write(data) == data.size() && f.flush();
    f.close();
    if (whole && std::rename(QFile::encodeName(part).constData(), QFile::encodeName(path).constData()) == 0)
        return true;
    f.remove();
    return false;
}

// Once at start: what older versions left readable by others.
inline void closeToOthers()
{
    const auto file = QFileDevice::ReadOwner | QFileDevice::WriteOwner;
    QFile::setPermissions(dataDir(), file | QFileDevice::ExeOwner);
    QDirIterator it(dataDir() + QStringLiteral("/profiles"), QDir::Files | QDir::Dirs | QDir::NoDotAndDotDot,
                    QDirIterator::Subdirectories);
    while (it.hasNext()) {
        it.next();
        QFile::setPermissions(it.filePath(), it.fileInfo().isDir() ? file | QFileDevice::ExeOwner : file);
    }
    for (const QFileInfo &f : QDir(dataDir()).entryInfoList({"*.json", "*.ini"}, QDir::Files))
        QFile::setPermissions(f.filePath(), file);
}

} // namespace Paths
