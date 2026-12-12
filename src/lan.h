#pragma once
#include <QHostAddress>
#include <QNetworkInterface>
#include <QString>
#include <QUrl>

// Helpers for things on the local network (phone, smart TVs).
namespace Lan {

// The box's address on the home network (first private IPv4 found).
inline QString address()
{
    QString fallback;
    for (const QNetworkInterface &nif : QNetworkInterface::allInterfaces()) {
        if (!(nif.flags() & QNetworkInterface::IsUp) || (nif.flags() & QNetworkInterface::IsLoopBack))
            continue;
        for (const QNetworkAddressEntry &e : nif.addressEntries()) {
            const QHostAddress a = e.ip();
            if (a.protocol() != QAbstractSocket::IPv4Protocol)
                continue;
            const quint32 v = a.toIPv4Address();
            const bool priv = (v >> 24) == 10 || (v >> 20) == 0xAC1 || (v >> 16) == 0xC0A8;
            if (priv)
                return a.toString();
            if (fallback.isEmpty())
                fallback = a.toString();
        }
    }
    return fallback.isEmpty() ? QStringLiteral("127.0.0.1") : fallback;
}

// Make a URL served by this box reachable from other devices.
inline QString reachable(const QString &url)
{
    QUrl u(url);
    const QString host = u.host();
    if (host == QLatin1String("127.0.0.1") || host == QLatin1String("localhost"))
        u.setHost(address());
    return u.toString();
}

} // namespace Lan
