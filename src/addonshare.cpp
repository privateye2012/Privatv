#include "addonshare.h"

#include "addonmanager.h"
#include "lan.h"
#include "library.h"
#include "settings.h"

#include <QJSEngine>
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

AddonShare::AddonShare(Settings *settings, AddonManager *addons, Library *library, QNetworkAccessManager *nam,
                       QObject *parent)
    : QObject(parent), m_settings(settings), m_addons(addons), m_library(library), m_nam(nam), m_udp(new QUdpSocket(this))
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

const QStringList &AddonShare::sharedSettings()
{
    static const QStringList keys{
        "language", "contentLanguage", "uiScale",
        "subScale", "subColor", "subUpright", "subFont", "subBold", "audioLang", "subLang", "subLang2", "autoSubs",
        "quality", "seekStep", "animations", "navSounds"};
    return keys;
}

static bool wants(const QVariantMap &m, const char *key, bool def)
{
    return m.contains(QLatin1String(key)) ? m.value(QLatin1String(key)).toBool() : def;
}

QJsonObject AddonShare::kit() const
{
    QJsonObject out;
    if (wants(m_include, "addons", true))
        out["addons"] = shareable();
    if (wants(m_include, "settings", false)) {
        QJsonObject set;
        for (const QString &k : sharedSettings())
            if (m_settings->value(k).isValid())
                set[k] = QJsonValue::fromVariant(m_settings->value(k));
        out["settings"] = set;
    }
    auto item = [](const QVariantMap &m) {
        return QJsonObject{{"id", m.value("id").toString()}, {"type", m.value("type").toString()},
                           {"name", m.value("name").toString()}, {"poster", m.value("poster").toString()}};
    };
    if (wants(m_include, "favorites", false) && m_library) {
        QJsonArray favs;
        for (const QVariant &v : m_library->favorites())
            if (favs.size() < 60)
                favs.append(item(v.toMap()));
        out["favorites"] = favs;
    }
    if (wants(m_include, "picks", false) && m_library) {
        // What I have been watching: the latest first.
        QJsonArray picks;
        QSet<QString> seen;
        QVariantList all = m_library->continueWatching();
        all += m_library->watchedList();
        for (const QVariant &v : all) {
            const QVariantMap m = v.toMap();
            const QString id = m.value("id").toString();
            if (id.isEmpty() || seen.contains(id) || picks.size() >= 30)
                continue;
            seen.insert(id);
            picks.append(item(m));
        }
        out["picks"] = picks;
    }
    return out;
}

QVariantMap AddonShare::setInclude(const QVariantMap &include)
{
    m_include = include;
    QStringList skipped;
    QStringList names;
    const QJsonObject k = kit();
    for (const QJsonValue &v : shareable(&skipped))
        names << v.toObject()["name"].toString();
    const int port = m_settings->value("remotePort").toInt() > 0 ? m_settings->value("remotePort").toInt() : 8080;
    return {{"code", m_token}, {"url", QStringLiteral("http://%1:%2/share/%3").arg(Lan::address()).arg(port).arg(m_token)},
            {"shared", wants(m_include, "addons", true) ? names : QStringList()}, {"skipped", skipped},
            {"addonCount", names.size()},
            {"favoriteCount", m_library ? m_library->favorites().size() : 0},
            {"settings", k.contains("settings")}, {"favorites", k["favorites"].toArray().size()},
            {"picks", k["picks"].toArray().size()},
            {"remoteOn", m_settings->value("remoteEnabled").toBool()}};
}

QVariantMap AddonShare::start(const QVariantMap &include)
{
    // Like the account's share codes (Social::codeFrom): short enough to type.
    static const char chars[] = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
    m_token.clear();
    for (int i = 0; i < 8; ++i)
        m_token += QLatin1Char(chars[QRandomGenerator::system()->bounded(int(sizeof chars) - 1)]);
    m_expires = QDateTime::currentDateTimeUtc().addSecs(30 * 60);
    return setInclude(include);
}

void AddonShare::stop()
{
    m_token.clear();
}

bool AddonShare::validToken(const QString &token) const
{
    return !m_token.isEmpty() && token.compare(m_token, Qt::CaseInsensitive) == 0 && QDateTime::currentDateTimeUtc() < m_expires;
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
    QJsonObject body = kit();
    body["from"] = deviceName();
    QNetworkReply *r = m_nam->post(req, QJsonDocument(body).toJson(QJsonDocument::Compact));
    connect(r, &QNetworkReply::finished, this, [r, done] {
        r->deleteLater();
        done(r->error() == QNetworkReply::NoError
             && QJsonDocument::fromJson(r->readAll()).object()["ok"].toBool());
    });
}

void AddonShare::setCode(const QString &code)
{
    if (!m_token.isEmpty())           // (closed meanwhile: nothing is shared)
        m_token = code;
}

void AddonShare::receiveCode(const QString &code, const QJSValue &callback)
{
    auto answer = [this, callback](const char *error) {
        QJSValue cb = callback;
        if (!cb.isCallable() || !m_engine)
            return;
        QJSValue o = m_engine->newObject();
        o.setProperty(QStringLiteral("ok"), !*error);
        o.setProperty(QStringLiteral("error"), QString::fromLatin1(error));
        cb.call({o});
    };
    if (code.isEmpty())
        return answer("code");
    if (offerPending())
        return answer("busy");
    discover([this, code, answer](QJsonArray devices) {
        if (devices.isEmpty())
            return answer("code");
        // Ask every JIMMY here: only the one showing this code gives it.
        auto left = std::make_shared<int>(devices.size());
        auto found = std::make_shared<bool>(false);
        for (const QJsonValue &v : devices) {
            QNetworkRequest req(QUrl(v.toObject()["url"].toString() + QStringLiteral("/api/share/") + code
                                     + QStringLiteral("/kit")));
            req.setTransferTimeout(8000);
            QNetworkReply *r = m_nam->get(req);
            connect(r, &QNetworkReply::finished, this, [this, r, left, found, answer] {
                r->deleteLater();
                --*left;
                if (*found)
                    return;
                const QJsonObject o = QJsonDocument::fromJson(r->readAll()).object();
                if (r->error() == QNetworkReply::NoError && o["ok"].toBool()) {
                    *found = true;
                    answer(offerPending() ? "busy" : receiveOffer(o["from"].toString(), o["kit"].toObject()) ? "" : "nothing");
                } else if (*left == 0) {
                    answer("code");
                }
            });
        }
    });
}

bool AddonShare::receiveOffer(const QString &from, const QJsonObject &kit)
{
    if (offerPending())
        return false;                 // one question at a time
    // What this JIMMY already has stays as it is (with its own settings):
    // only the add-ons it does not have yet are added.
    QSet<QString> have;
    for (const QVariant &v : m_addons->addons()) {
        have.insert(v.toMap().value("transportUrl").toString());
        have.insert(QStringLiteral("id:") + v.toMap().value("id").toString());
    }
    QVariantList list;
    for (const QJsonValue &v : kit["addons"].toArray()) {
        const QJsonObject o = v.toObject();
        const QString url = o["transportUrl"].toString();
        if (!url.startsWith(QLatin1String("http")) || isPersonal(url) || list.size() >= 40)
            continue;
        list << QVariantMap{{"name", o["name"].toString().left(80)}, {"transportUrl", url},
                            {"logo", o["logo"].toString()},
                            {"installed", have.contains(url) || (!o["id"].toString().isEmpty() && have.contains(QStringLiteral("id:") + o["id"].toString()))}};
    }
    // Only known settings, and only the ones that would change something.
    QVariantMap set;
    const QJsonObject so = kit["settings"].toObject();
    for (const QString &k : sharedSettings())
        if (so.contains(k) && so[k].toVariant() != m_settings->value(k))
            set.insert(k, so[k].toVariant());
    auto items = [](const QJsonArray &a, int max) {
        QVariantList out;
        for (const QJsonValue &v : a)
            if (v.isObject() && !v.toObject()["id"].toString().isEmpty() && out.size() < max)
                out << v.toObject().toVariantMap();
        return out;
    };
    QVariantList favs;
    for (const QVariant &v : items(kit["favorites"].toArray(), 60))
        if (!m_library || !m_library->isFavorite(v.toMap().value("id").toString()))
            favs << v;
    const QVariantList picks = items(kit["picks"].toArray(), 40);

    bool anyAddon = false;
    for (const QVariant &v : list)
        anyAddon = anyAddon || !v.toMap().value("installed").toBool();
    if (!anyAddon && set.isEmpty() && favs.isEmpty() && picks.isEmpty() && list.isEmpty())
        return false;
    m_offerFrom = from.left(60);
    m_offer = list;
    m_offerSettings = set;
    m_offerFavorites = favs;
    m_offerPicks = picks;
    emit offerChanged();
    return true;
}

QVariantMap AddonShare::offerParts() const
{
    return {{"settings", m_offerSettings.size()}, {"favorites", m_offerFavorites.size()}, {"picks", m_offerPicks.size()}};
}

void AddonShare::accept(const QVariantMap &choose)
{
    QStringList urls;
    if (wants(choose, "addons", true))
        for (const QVariant &v : m_offer)
            if (!v.toMap().value("installed").toBool())
                urls << v.toMap().value("transportUrl").toString();
    if (wants(choose, "settings", true))
        for (auto it = m_offerSettings.cbegin(); it != m_offerSettings.cend(); ++it)
            m_settings->set(it.key(), it.value());
    if (m_library && wants(choose, "favorites", true))
        m_library->addFavorites(m_offerFavorites);
    if (m_library && wants(choose, "picks", true))
        m_library->addPicks(m_offerFrom, m_offerPicks);
    m_offer.clear();
    m_offerSettings.clear();
    m_offerFavorites.clear();
    m_offerPicks.clear();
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
    m_offerSettings.clear();
    m_offerFavorites.clear();
    m_offerPicks.clear();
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
