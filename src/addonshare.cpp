#include "addonshare.h"

#include "addonmanager.h"
#include "lan.h"
#include "settings.h"

#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkInterface>
#include <QNetworkReply>
#include <QPainter>
#include <QRandomGenerator>
#include <QSet>
#include <QSysInfo>
#include <QTimer>
#include <QUdpSocket>
#include <QUrl>
#include <memory>

#include "../third_party/qrcodegen/qrcodegen.hpp"

namespace {
constexpr quint16 kPort = 41237;           // JIMMYs find each other here
const QByteArray kAsk = "JIMMY?";
const QByteArray kHere = "JIMMY!";

struct Discovery {
    QJsonArray found;
    std::function<void(QJsonArray)> done;
};
std::shared_ptr<Discovery> g_discovery;
} // namespace

AddonShare::AddonShare(Settings *settings, AddonManager *addons, QNetworkAccessManager *nam, QObject *parent)
    : QObject(parent), m_settings(settings), m_addons(addons), m_nam(nam), m_udp(new QUdpSocket(this))
{
    m_udp->bind(QHostAddress::AnyIPv4, kPort, QUdpSocket::ShareAddress | QUdpSocket::ReuseAddressHint);
    connect(m_udp, &QUdpSocket::readyRead, this, &AddonShare::onDatagrams);
}

QString AddonShare::deviceName() const
{
    const QString n = m_settings->value("deviceName").toString().trimmed();
    return n.isEmpty() ? QStringLiteral("JIMMY · ") + QSysInfo::machineHostName() : n;
}

// An add-on set up with personal details carries them in its link
// (…/realdebrid=KEY|…/manifest.json, a long encoded blob, user=…): keep those.
bool AddonShare::isPersonal(const QString &transportUrl)
{
    const QUrl u(transportUrl);
    if (!u.userName().isEmpty() || !u.password().isEmpty() || u.hasQuery())
        return true;
    QStringList parts = u.path(QUrl::FullyEncoded).split(QLatin1Char('/'), Qt::SkipEmptyParts);
    if (!parts.isEmpty() && parts.last().endsWith(QLatin1String(".json")))
        parts.removeLast();
    for (const QString &p : parts) {
        if (p.length() >= 24 || p.contains(QLatin1Char('=')) || p.contains(QLatin1String("%7B"), Qt::CaseInsensitive)
            || p.contains(QLatin1Char('|')) || p.contains(QLatin1String("%7C"), Qt::CaseInsensitive))
            return true;
    }
    return false;
}

QJsonArray AddonShare::shareable(QStringList *skipped) const
{
    QJsonArray out;
    for (const QVariant &v : m_addons->addons()) {
        const QVariantMap a = v.toMap();
        const QString url = a.value("transportUrl").toString();
        if (url.isEmpty())
            continue;
        if (isPersonal(url)) {
            if (skipped)
                skipped->append(a.value("name").toString());
            continue;
        }
        out.append(QJsonObject{{"name", a.value("name").toString()}, {"transportUrl", url}, {"id", a.value("id").toString()},
                               {"logo", a.value("logo").toString()}, {"description", a.value("description").toString()}});
    }
    return out;
}

QVariantMap AddonShare::start()
{
    static const char chars[] = "abcdefghjkmnpqrstuvwxyz23456789";
    m_token.clear();
    for (int i = 0; i < 10; ++i)
        m_token += QLatin1Char(chars[QRandomGenerator::global()->bounded(int(sizeof chars) - 1)]);
    m_expires = QDateTime::currentDateTimeUtc().addSecs(30 * 60);
    QStringList skipped;
    QStringList names;
    for (const QJsonValue &v : shareable(&skipped))
        names << v.toObject()["name"].toString();
    const int port = m_settings->value("remotePort").toInt() > 0 ? m_settings->value("remotePort").toInt() : 8080;
    return {{"url", QStringLiteral("http://%1:%2/share/%3").arg(Lan::address()).arg(port).arg(m_token)},
            {"shared", names}, {"skipped", skipped},
            {"remoteOn", m_settings->value("remoteEnabled").toBool()}};
}

void AddonShare::stop()
{
    m_token.clear();
}

bool AddonShare::validToken(const QString &token) const
{
    return !m_token.isEmpty() && token == m_token && QDateTime::currentDateTimeUtc() < m_expires;
}

void AddonShare::onDatagrams()
{
    while (m_udp->hasPendingDatagrams()) {
        QByteArray data;
        data.resize(int(m_udp->pendingDatagramSize()));
        QHostAddress from;
        quint16 port = 0;
        m_udp->readDatagram(data.data(), data.size(), &from, &port);
        const QString ip = QHostAddress(from.toIPv4Address()).toString();
        bool self = from.isLoopback();
        for (const QHostAddress &a : QNetworkInterface::allAddresses())
            if (a.protocol() == QAbstractSocket::IPv4Protocol && a.toIPv4Address() == from.toIPv4Address())
                self = true;
        if (data == kAsk) {
            if (self || !m_settings->value("remoteEnabled").toBool())
                continue;
            const QJsonObject me{{"name", deviceName()}, {"port", m_settings->value("remotePort").toInt()}};
            m_udp->writeDatagram(kHere + QJsonDocument(me).toJson(QJsonDocument::Compact), from, port);
        } else if (data.startsWith(kHere) && g_discovery && !self) {
            const QJsonObject o = QJsonDocument::fromJson(data.mid(kHere.size())).object();
            const QString url = QStringLiteral("http://%1:%2").arg(ip).arg(o["port"].toInt() > 0 ? o["port"].toInt() : 8080);
            bool dup = false;
            for (const QJsonValue &v : g_discovery->found)
                dup = dup || v.toObject()["url"].toString() == url;
            if (!dup)
                g_discovery->found.append(QJsonObject{{"name", o["name"].toString()}, {"url", url}});
        }
    }
}

void AddonShare::discover(std::function<void(QJsonArray)> done)
{
    auto d = std::make_shared<Discovery>();
    d->done = std::move(done);
    g_discovery = d;
    // Ask everyone on every network this box is on.
    m_udp->writeDatagram(kAsk, QHostAddress::Broadcast, kPort);
    for (const QNetworkInterface &nif : QNetworkInterface::allInterfaces())
        for (const QNetworkAddressEntry &e : nif.addressEntries())
            if (e.ip().protocol() == QAbstractSocket::IPv4Protocol && !e.broadcast().isNull())
                m_udp->writeDatagram(kAsk, e.broadcast(), kPort);
    QTimer::singleShot(1500, this, [this, d] {
        if (g_discovery == d)
            g_discovery.reset();
        for (const QJsonValue &v : d->found)
            if (!m_found.contains(v.toObject()["url"].toString()))
                m_found << v.toObject()["url"].toString();
        d->done(d->found);
    });
}

void AddonShare::send(const QString &token, const QString &target, std::function<void(bool)> done)
{
    // Only to a JIMMY this box found itself, never to any address.
    if (!validToken(token) || !m_found.contains(target)) {
        done(false);
        return;
    }
    QNetworkRequest req(QUrl(target + QStringLiteral("/api/addon/offer")));
    req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    req.setTransferTimeout(8000);
    const QJsonObject body{{"from", deviceName()}, {"addons", shareable()}};
    QNetworkReply *r = m_nam->post(req, QJsonDocument(body).toJson(QJsonDocument::Compact));
    connect(r, &QNetworkReply::finished, this, [r, done] {
        r->deleteLater();
        done(r->error() == QNetworkReply::NoError
             && QJsonDocument::fromJson(r->readAll()).object()["ok"].toBool());
    });
}

bool AddonShare::receiveOffer(const QString &from, const QJsonArray &addons)
{
    if (!m_offer.isEmpty())
        return false;                 // one question at a time
    // What this JIMMY already has stays as it is (with its own settings):
    // only the add-ons it does not have yet are added.
    QSet<QString> have;
    for (const QVariant &v : m_addons->addons()) {
        have.insert(v.toMap().value("transportUrl").toString());
        have.insert(QStringLiteral("id:") + v.toMap().value("id").toString());
    }
    QVariantList list;
    for (const QJsonValue &v : addons) {
        const QJsonObject o = v.toObject();
        const QString url = o["transportUrl"].toString();
        if (!url.startsWith(QLatin1String("http")) || isPersonal(url) || list.size() >= 40)
            continue;
        list << QVariantMap{{"name", o["name"].toString().left(80)}, {"transportUrl", url},
                            {"logo", o["logo"].toString()},
                            {"installed", have.contains(url) || (!o["id"].toString().isEmpty() && have.contains(QStringLiteral("id:") + o["id"].toString()))}};
    }
    if (list.isEmpty())
        return false;
    m_offerFrom = from.left(60);
    m_offer = list;
    emit offerChanged();
    return true;
}

void AddonShare::accept()
{
    QStringList urls;
    for (const QVariant &v : m_offer)
        if (!v.toMap().value("installed").toBool())
            urls << v.toMap().value("transportUrl").toString();
    m_offer.clear();
    m_offerFrom.clear();
    emit offerChanged();
    // One after the other (each fetches its manifest).
    auto count = std::make_shared<int>(0);
    auto next = std::make_shared<std::function<void(int)>>();
    *next = [this, urls, count, next](int i) {
        if (i >= urls.size()) {
            emit installed(*count);
            *next = nullptr;
            return;
        }
        m_addons->install(urls[i], std::function<void(bool, QString)>([count, next, i](bool ok, QString) {
            if (ok) ++*count;
            if (*next) (*next)(i + 1);
        }));
    };
    (*next)(0);
}

void AddonShare::decline()
{
    m_offer.clear();
    m_offerFrom.clear();
    emit offerChanged();
}

QImage QrImageProvider::requestImage(const QString &id, QSize *size, const QSize &requested)
{
    using qrcodegen::QrCode;
    const QrCode qr = QrCode::encodeText(QUrl::fromPercentEncoding(id.toUtf8()).toUtf8().constData(), QrCode::Ecc::MEDIUM);
    const int border = 3;
    const int modules = qr.getSize() + 2 * border;
    const int want = requested.width() > 0 ? requested.width() : 512;
    const int scale = std::max(1, want / modules);
    QImage img(modules * scale, modules * scale, QImage::Format_RGB32);
    img.fill(Qt::white);
    QPainter p(&img);
    for (int y = 0; y < qr.getSize(); ++y)
        for (int x = 0; x < qr.getSize(); ++x)
            if (qr.getModule(x, y))
                p.fillRect((x + border) * scale, (y + border) * scale, scale, scale, Qt::black);
    p.end();
    if (size)
        *size = img.size();
    return img;
}
