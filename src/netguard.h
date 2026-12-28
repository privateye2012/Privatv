#pragma once
#include <QByteArray>
#include <QDateTime>
#include <QHash>
#include <QHostAddress>
#include <QNetworkInterface>
#include <QSet>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTimer>
#include <QUrl>

// Who may talk to the app's two small servers (the phone remote, and the one
// that hands video to TVs). They are for the home network only:
//  - the other side has a home-network address (a router that opens the port
//    to the internet by mistake opens nothing);
//  - the address typed in the browser is this box's (its number, or a name
//    only a home network has): a web page that points its own name at the box
//    ("DNS rebinding") is turned away;
//  - a page of another site cannot make requests in the visitor's name, nor
//    use an address of ours as if it were a picture or a video of its own;
//  - nobody keeps connections open by the hundred.
namespace NetGuard {

inline bool homePeer(const QHostAddress &address)
{
    bool v4 = false;
    const quint32 a = address.toIPv4Address(&v4);
    if (!v4 && (address.isLoopback() || address.isLinkLocal() || address.isUniqueLocalUnicast()))
        return true;
    if (v4 && ((a >> 24) == 127 || (a >> 24) == 10 || (a >> 20) == 0xAC1 || (a >> 16) == 0xC0A8 || (a >> 16) == 0xA9FE
           || (a >> 22) == (0x64400000u >> 22)))     // 100.64/10: Tailscale and the like
        return true;
    // Some networks give every device a public address (always so in IPv6):
    // the ones on this same network.
    const QHostAddress peer = v4 ? QHostAddress(a) : address;
    for (const QNetworkInterface &i : QNetworkInterface::allInterfaces())
        for (const QNetworkAddressEntry &e : i.addressEntries())
            if (e.ip().protocol() == peer.protocol() && e.prefixLength() >= (v4 ? 16 : 48)
                && peer.isInSubnet(e.ip(), e.prefixLength()))
                return true;
    return false;
}

inline bool homeName(QString host)
{
    host = host.toLower();
    if (host.startsWith(QLatin1Char('[')))
        host = host.mid(1, host.size() - 2);
    if (host.endsWith(QLatin1Char('.')))
        host.chop(1);
    QHostAddress ip;
    if (ip.setAddress(host))
        return homePeer(ip);
    if (host.isEmpty() || !host.contains(QLatin1Char('.')))
        return !host.isEmpty();
    for (const char *end : {".local", ".lan", ".home", ".internal", ".localdomain", ".home.arpa", ".fritz.box", ".ts.net"})
        if (host.endsWith(QLatin1String(end)))
            return true;
    return false;
}

// (Some TVs send no Host at all: they are not browsers, so nothing to fear.)
inline bool allowed(const QHash<QByteArray, QByteArray> &headers)
{
    const QByteArray host = headers.value("host");
    if (!host.isEmpty() && !homeName(QUrl(QStringLiteral("http://") + QString::fromLatin1(host)).host()))
        return false;
    const QByteArray origin = headers.value("origin");
    if (!origin.isEmpty() && !homeName(QUrl(QString::fromLatin1(origin)).host()))
        return false;
    // (Said by today's browsers, but only of addresses on the same device.)
    return headers.value("sec-fetch-site") != "cross-site" || headers.value("sec-fetch-mode") == "navigate";
}

// Takes the next connection, or nullptr when it is not to be served.
inline QTcpSocket *accept(QTcpServer *server, int most, int mostEach)
{
    QTcpSocket *s = server->nextPendingConnection();
    if (!s)
        return nullptr;
    int all = 0, his = 0;
    for (QTcpSocket *o : server->findChildren<QTcpSocket *>(QString(), Qt::FindDirectChildrenOnly))
        if (o->state() == QAbstractSocket::ConnectedState) {
            ++all;
            his += o->peerAddress() == s->peerAddress();
        }
    if (!homePeer(s->peerAddress()) || all > most || his > mostEach) {
        s->abort();
        s->deleteLater();
        return nullptr;
    }
    // A request that never ends (or never starts) is hung up on.
    QTimer::singleShot(15000, s, [s] {
        if (!s->property("asked").toBool())
            s->abort();
    });
    return s;
}

inline bool same(const QByteArray &a, const QByteArray &b)
{
    if (a.size() != b.size())
        return false;
    int d = 0;
    for (qsizetype i = 0; i < a.size(); ++i)
        d |= a[i] ^ b[i];
    return d == 0;
}

// Wrong codes: after five from one address, it waits half a minute, then
// one minute, two, four... up to half an hour. And after thirty in an hour,
// from whatever addresses, only those that already got in may go on trying.
class Tries
{
public:
    // Seconds still to wait; 0 when it may try.
    int wait(const QHostAddress &who) const
    {
        const auto it = m_of.constFind(who.toString());
        qint64 left = it == m_of.constEnd() ? 0 : it->until - now();
        if (m_all >= 30 && !m_known.contains(who.toString()))
            left = qMax(left, m_since + kHour - now());
        return left > 0 ? int(left / 1000) + 1 : 0;
    }
    // (The same wrong one again is a page left open since the PIN changed,
    // not a guess.)
    void wrong(const QHostAddress &who, const QByteArray &code)
    {
        if (m_of.value(who.toString()).last == code)
            return;
        if (now() - m_since > kHour) {
            m_since = now();
            m_all = 0;
        }
        ++m_all;
        if (m_of.size() > 300)
            m_of.clear();
        One &o = m_of[who.toString()];
        if (o.until && now() - o.until > 6 * kHour)
            o = One();
        o.last = code;
        if (++o.count >= 5)
            o.until = now() + qMin<qint64>(1800, 30ll << qMin(6, o.count - 5)) * 1000;
    }
    void right(const QHostAddress &who)
    {
        m_of.remove(who.toString());
        if (m_known.size() < 200)
            m_known.insert(who.toString());
    }

private:
    static constexpr qint64 kHour = 3600 * 1000;
    struct One { int count = 0; qint64 until = 0; QByteArray last; };
    static qint64 now() { return QDateTime::currentMSecsSinceEpoch(); }
    QHash<QString, One> m_of;
    QSet<QString> m_known;
    int m_all = 0;
    qint64 m_since = 0;
};

} // namespace NetGuard
