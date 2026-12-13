#include "dlna.h"
#include "playback.h"

#include <QDateTime>
#include <QNetworkAccessManager>
#include <QNetworkDatagram>
#include <QNetworkReply>
#include <QTimer>
#include <QUdpSocket>
#include <QUrl>
#include <QXmlStreamReader>

namespace {

const char *kAvTransport = "urn:schemas-upnp-org:service:AVTransport:1";

QString xmlEscape(const QString &s)
{
    return s.toHtmlEscaped().replace(QLatin1Char('\''), QStringLiteral("&apos;"));
}

QString hms(double secs)
{
    const qint64 t = qMax<qint64>(0, qint64(secs));
    return QStringLiteral("%1:%2:%3").arg(t / 3600).arg((t / 60) % 60, 2, 10, QLatin1Char('0'))
        .arg(t % 60, 2, 10, QLatin1Char('0'));
}

double seconds(const QString &s)
{
    const QStringList p = s.split(QLatin1Char(':'));
    if (p.size() != 3)
        return 0;
    return p[0].toDouble() * 3600 + p[1].toDouble() * 60 + p[2].toDouble();
}

// Value of the first element with this local name.
QString element(const QByteArray &xml, const QString &name)
{
    QXmlStreamReader r(xml);
    while (!r.atEnd()) {
        r.readNext();
        if (r.isStartElement() && r.name() == name)
            return r.readElementText(QXmlStreamReader::IncludeChildElements).trimmed();
    }
    return {};
}

} // namespace

Dlna::Dlna(QObject *parent)
    : QObject(parent), m_nam(new QNetworkAccessManager(this)), m_udp(new QUdpSocket(this))
{
    m_udp->bind(QHostAddress(QHostAddress::AnyIPv4), 0);
    connect(m_udp, &QUdpSocket::readyRead, this, &Dlna::onDatagrams);
    // TVs come and go (standby): look again from time to time.
    auto *timer = new QTimer(this);
    connect(timer, &QTimer::timeout, this, [this] { if (!Playback::isActive()) discover(); });
    timer->start(5 * 60 * 1000);
    QTimer::singleShot(1500, this, &Dlna::discover);
}

QVariantList Dlna::devices() const
{
    QVariantList out;
    for (const Device &d : m_devices)
        out.append(QVariantMap{{"id", d.id}, {"name", d.name}, {"model", d.model}});
    return out;
}

void Dlna::discover()
{
    for (const char *st : {kAvTransport, "urn:schemas-upnp-org:device:MediaRenderer:1"}) {
        const QByteArray msg = QByteArray("M-SEARCH * HTTP/1.1\r\n"
                                          "HOST: 239.255.255.250:1900\r\n"
                                          "MAN: \"ssdp:discover\"\r\n"
                                          "MX: 2\r\n"
                                          "ST: ") + st + "\r\n\r\n";
        m_udp->writeDatagram(msg, QHostAddress(QStringLiteral("239.255.255.250")), 1900);
    }
}

void Dlna::onDatagrams()
{
    while (m_udp->hasPendingDatagrams()) {
        const QByteArray data = m_udp->receiveDatagram().data();
        QString location, usn;
        for (const QByteArray &line : data.split('\n')) {
            const qsizetype c = line.indexOf(':');
            if (c < 0)
                continue;
            const QByteArray key = line.left(c).trimmed().toLower();
            if (key == "location")
                location = QString::fromUtf8(line.mid(c + 1).trimmed());
            else if (key == "usn")
                usn = QString::fromUtf8(line.mid(c + 1).trimmed());
        }
        if (location.isEmpty())
            continue;
        const qint64 now = QDateTime::currentMSecsSinceEpoch();
        if (now - m_seen.value(location) < 60 * 1000)
            continue;
        m_seen.insert(location, now);
        describe(location, usn.section(QStringLiteral("::"), 0, 0));
    }
}

void Dlna::describe(const QString &location, const QString &usn)
{
    QNetworkRequest req{QUrl(location)};
    req.setTransferTimeout(5000);
    QNetworkReply *reply = m_nam->get(req);
    connect(reply, &QNetworkReply::finished, this, [this, reply, location, usn] {
        reply->deleteLater();
        const QByteArray xml = reply->readAll();
        Device d;
        d.id = usn.isEmpty() ? location : usn;
        d.location = location;
        QUrl base(location);
        const QString urlBase = element(xml, QStringLiteral("URLBase"));
        if (!urlBase.isEmpty())
            base = QUrl(urlBase);

        QXmlStreamReader r(xml);
        QString serviceType;
        bool inService = false;
        while (!r.atEnd()) {
            r.readNext();
            if (r.isStartElement()) {
                if (r.name() == QLatin1String("friendlyName") && d.name.isEmpty())
                    d.name = r.readElementText().trimmed();
                else if (r.name() == QLatin1String("modelName") && d.model.isEmpty())
                    d.model = r.readElementText().trimmed();
                else if (r.name() == QLatin1String("service"))
                    inService = true, serviceType.clear();
                else if (inService && r.name() == QLatin1String("serviceType"))
                    serviceType = r.readElementText().trimmed();
                else if (inService && r.name() == QLatin1String("controlURL")) {
                    const QString ctl = base.resolved(QUrl(r.readElementText().trimmed())).toString();
                    if (serviceType.startsWith(QLatin1String("urn:schemas-upnp-org:service:AVTransport")))
                        d.avTransport = ctl;
                    else if (serviceType.startsWith(QLatin1String("urn:schemas-upnp-org:service:RenderingControl")))
                        d.renderingControl = ctl;
                }
            } else if (r.isEndElement() && r.name() == QLatin1String("service")) {
                inService = false;
            }
        }
        if (d.avTransport.isEmpty())
            return; // not something that can play videos
        if (d.name.isEmpty())
            d.name = QUrl(location).host();
        m_devices.insert(d.id, d);
        emit devicesChanged();
    });
}

void Dlna::soap(const QString &controlUrl, const QString &service, const QString &action, const QString &args,
                std::function<void(bool, QString)> done)
{
    const QString body = QStringLiteral(
        "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
        "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
        "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body>"
        "<u:%1 xmlns:u=\"%2\">%3</u:%1></s:Body></s:Envelope>").arg(action, service, args);
    QNetworkRequest req{QUrl(controlUrl)};
    req.setTransferTimeout(8000);
    req.setHeader(QNetworkRequest::ContentTypeHeader, QByteArray("text/xml; charset=\"utf-8\""));
    req.setRawHeader("SOAPAction", QStringLiteral("\"%1#%2\"").arg(service, action).toUtf8());
    QNetworkReply *reply = m_nam->post(req, body.toUtf8());
    connect(reply, &QNetworkReply::finished, this, [reply, done] {
        reply->deleteLater();
        const QByteArray out = reply->readAll();
        const bool ok = reply->error() == QNetworkReply::NoError;
        if (done)
            done(ok, ok ? QString::fromUtf8(out) : element(out, QStringLiteral("errorDescription")) + QLatin1Char(' ')
                                                        + reply->errorString());
    });
}

void Dlna::cast(const QString &id, const QString &url, const QString &title, const QString &mime,
                const QString &subtitleUrl, std::function<void(bool, QString)> done)
{
    auto it = m_devices.constFind(id);
    if (it == m_devices.constEnd()) {
        done(false, QStringLiteral("TV não encontrada"));
        return;
    }
    const QString ctl = it->avTransport;
    QString res = QStringLiteral("<res protocolInfo=\"http-get:*:%1:DLNA.ORG_OP=01;DLNA.ORG_CI=0;"
                                 "DLNA.ORG_FLAGS=01700000000000000000000000000000\">%2</res>")
                      .arg(mime, xmlEscape(url));
    if (!subtitleUrl.isEmpty()) {
        // Different brands read subtitles from different places: give all.
        res += QStringLiteral("<res protocolInfo=\"http-get:*:text/srt:*\">%1</res>"
                              "<sec:CaptionInfoEx sec:type=\"srt\">%1</sec:CaptionInfoEx>"
                              "<sec:CaptionInfo sec:type=\"srt\">%1</sec:CaptionInfo>").arg(xmlEscape(subtitleUrl));
    }
    const QString didl = QStringLiteral(
        "<DIDL-Lite xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\" "
        "xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\" "
        "xmlns:sec=\"http://www.sec.co.kr/\"><item id=\"0\" parentID=\"-1\" restricted=\"1\">"
        "<dc:title>%1</dc:title><upnp:class>object.item.videoItem.movie</upnp:class>%2</item></DIDL-Lite>")
                             .arg(xmlEscape(title), res);
    const QString args = QStringLiteral("<InstanceID>0</InstanceID><CurrentURI>%1</CurrentURI>"
                                        "<CurrentURIMetaData>%2</CurrentURIMetaData>")
                             .arg(xmlEscape(url), xmlEscape(didl));
    // Stop whatever is playing first: some TVs refuse a new URI otherwise.
    soap(ctl, kAvTransport, QStringLiteral("Stop"), QStringLiteral("<InstanceID>0</InstanceID>"),
         [this, ctl, args, done](bool, QString) {
             soap(ctl, kAvTransport, QStringLiteral("SetAVTransportURI"), args, [this, ctl, done](bool ok, QString err) {
                 if (!ok) {
                     done(false, err);
                     return;
                 }
                 soap(ctl, kAvTransport, QStringLiteral("Play"),
                      QStringLiteral("<InstanceID>0</InstanceID><Speed>1</Speed>"),
                      [done](bool ok2, QString err2) { done(ok2, ok2 ? QString() : err2); });
             });
         });
}

void Dlna::control(const QString &id, const QString &action, double value, std::function<void(bool, QString)> done)
{
    auto it = m_devices.constFind(id);
    if (it == m_devices.constEnd()) {
        done(false, QStringLiteral("TV não encontrada"));
        return;
    }
    const QString inst = QStringLiteral("<InstanceID>0</InstanceID>");
    if (action == QLatin1String("play"))
        soap(it->avTransport, kAvTransport, QStringLiteral("Play"), inst + QStringLiteral("<Speed>1</Speed>"), done);
    else if (action == QLatin1String("pause"))
        soap(it->avTransport, kAvTransport, QStringLiteral("Pause"), inst, done);
    else if (action == QLatin1String("stop"))
        soap(it->avTransport, kAvTransport, QStringLiteral("Stop"), inst, done);
    else if (action == QLatin1String("seek"))
        soap(it->avTransport, kAvTransport, QStringLiteral("Seek"),
             inst + QStringLiteral("<Unit>REL_TIME</Unit><Target>%1</Target>").arg(hms(value)), done);
    else if (action == QLatin1String("volume") && !it->renderingControl.isEmpty())
        soap(it->renderingControl, QStringLiteral("urn:schemas-upnp-org:service:RenderingControl:1"),
             QStringLiteral("SetVolume"),
             inst + QStringLiteral("<Channel>Master</Channel><DesiredVolume>%1</DesiredVolume>").arg(int(value)), done);
    else
        done(false, QStringLiteral("ação desconhecida"));
}

void Dlna::position(const QString &id, std::function<void(double, double, QString)> done)
{
    auto it = m_devices.constFind(id);
    if (it == m_devices.constEnd()) {
        done(0, 0, QString());
        return;
    }
    const QString ctl = it->avTransport;
    const QString inst = QStringLiteral("<InstanceID>0</InstanceID>");
    soap(ctl, kAvTransport, QStringLiteral("GetPositionInfo"), inst, [this, ctl, inst, done](bool ok, QString xml) {
        const double pos = ok ? seconds(element(xml.toUtf8(), QStringLiteral("RelTime"))) : 0;
        const double dur = ok ? seconds(element(xml.toUtf8(), QStringLiteral("TrackDuration"))) : 0;
        soap(ctl, kAvTransport, QStringLiteral("GetTransportInfo"), inst, [pos, dur, done](bool ok2, QString x2) {
            done(pos, dur, ok2 ? element(x2.toUtf8(), QStringLiteral("CurrentTransportState")) : QString());
        });
    });
}
