#pragma once
#include <QHostAddress>
#include <QNetworkInterface>
#include <QString>
#include <QUrl>
#include <algorithm>
#include <utility>

// Helpers for things on the local network (phone, smart TVs).
namespace Lan {

// The mobile network, a VPN...: often with a "private" address too, but no
// TV or phone in the house can reach it.
inline bool outside(const QString &nif)
{
    for (const char *n : {"rmnet", "r_rmnet", "rev_rmnet", "ccmni", "pdp", "wwan", "seth_", "clat", "v4-", "tun", "tap",
                          "ppp", "ipsec", "wg", "docker", "veth", "virbr", "dummy", "p2p"})
        if (nif.startsWith(QLatin1String(n)))
            return true;
    return false;
}

// The device's address on the home network (first private IPv4 found; a
// mobile network's only when there is no other).
inline QString address()
{
    QString fallback;
    QList<QNetworkInterface> all = QNetworkInterface::allInterfaces();
    std::stable_partition(all.begin(), all.end(), [](const QNetworkInterface &n) { return !outside(n.name()); });
    for (const QNetworkInterface &nif : std::as_const(all)) {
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
