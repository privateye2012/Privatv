#include "dlna.h"
#include "playback.h"
#include "systemcontrol.h"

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
    return QStringLiteral("%1:%2:%3").arg(t / 3600, 2, 10, QLatin1Char('0')).arg((t / 60) % 60, 2, 10, QLatin1Char('0'))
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
    if (!SystemControl::sendsToTv())
        return;                         // (no one here asks for them)
    m_udp->bind(QHostAddress(QHostAddress::AnyIPv4), 0);
    connect(m_udp, &QUdpSocket::readyRead, this, &Dlna::onDatagrams);
    // TVs come and go (standby): look again from time to time.
    auto *timer = new QTimer(this);
    connect(timer, &QTimer::timeout, this, [this] { if (!Playback::isActive()) discover(); });
    timer->start(5 * 60 * 1000);
    QTimer::singleShot(1500, this, &Dlna::discover);
    // (A TV given by its address: where the network finds none, in tests.)
    const QString known = qEnvironmentVariable("PRIVATV_DLNA");
    if (!known.isEmpty())
        QTimer::singleShot(1500, this, [this, known] { describe(known, QString()); });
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
    if (!SystemControl::sendsToTv())
        return;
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

void Dlna::describe(const QString &location, const QString &usn, int again)
{
    QNetworkRequest req{QUrl(location)};
    req.setTransferTimeout(5000);
    QNetworkReply *reply = m_nam->get(req);
    connect(reply, &QNetworkReply::finished, this, [this, reply, location, usn, again] {
        reply->deleteLater();
        const QByteArray xml = reply->error() == QNetworkReply::NoError ? reply->readAll() : QByteArray();
        if (xml.isEmpty()) {
            // It is there but did not answer (the phone changing networks, a
            // TV waking up): asked again, or it would be missing for minutes.
            m_seen.remove(location);
            if (again > 0)
                QTimer::singleShot(3000, this, [this, location, usn, again] { describe(location, usn, again - 1); });
            return;
        }
        Device d;
        d.id = usn.isEmpty() ? location : usn;
        d.location = location;
        QUrl base(location);
        const QString urlBase = element(xml, QStringLiteral("URLBase"));
        if (!urlBase.isEmpty())
            base = QUrl(urlBase);

        QXmlStreamReader r(xml);
        QString serviceType, manager;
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
                    else if (serviceType.startsWith(QLatin1String("urn:schemas-upnp-org:service:ConnectionManager")))
                        manager = ctl;
                }
            } else if (r.isEndElement() && r.name() == QLatin1String("service")) {
                inService = false;
            }
        }
        if (d.avTransport.isEmpty())
            return; // not something that can play videos
        if (d.name.isEmpty())
            d.name = QUrl(location).host();
        d.plays = m_devices.value(d.id).plays;
        m_devices.insert(d.id, d);
        emit devicesChanged();
        if (manager.isEmpty() || !d.plays.isEmpty())
            return;
        soap(manager, QStringLiteral("urn:schemas-upnp-org:service:ConnectionManager:1"), QStringLiteral("GetProtocolInfo"), QString(),
             [this, id = d.id](bool ok, const QString &xml) {
                 if (!ok || !m_devices.contains(id))
                     return;
                 QStringList kinds;
                 for (const QString &p : element(xml.toUtf8(), QStringLiteral("Sink")).split(QLatin1Char(','))) {
                     const QString kind = p.section(QLatin1Char(':'), 2, 2).trimmed().toLower();
                     if (kind.startsWith(QLatin1String("video/")) && !kinds.contains(kind) && kinds.size() < 60)
                         kinds << kind;
                 }
                 m_devices[id].plays = kinds.join(QLatin1Char(' '));
                 qInfo("TV %s (%s): %s", qPrintable(m_devices[id].name.left(40)), qPrintable(m_devices[id].model.left(40)),
                       kinds.isEmpty() ? "não diz que filmes abre" : qPrintable(m_devices[id].plays));
             });
    });
}

void Dlna::soap(const QString &controlUrl, const QString &service, const QString &action, const QString &args,
                std::function<void(bool, QString)> done, int timeoutMs)
{
    const QString body = QStringLiteral(
        "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
        "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
        "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body>"
        "<u:%1 xmlns:u=\"%2\">%3</u:%1></s:Body></s:Envelope>").arg(action, service, args);
    QNetworkRequest req{QUrl(controlUrl)};
    req.setTransferTimeout(timeoutMs);
    req.setHeader(QNetworkRequest::ContentTypeHeader, QByteArray("text/xml; charset=\"utf-8\""));
    req.setRawHeader("SOAPAction", QStringLiteral("\"%1#%2\"").arg(service, action).toUtf8());
    QNetworkReply *reply = m_nam->post(req, body.toUtf8());
    connect(reply, &QNetworkReply::finished, this, [reply, done] {
        reply->deleteLater();
        const QByteArray out = reply->readAll();
        const bool ok = reply->error() == QNetworkReply::NoError;
        if (done)
            // (Refused: the number UPnP gives the reason comes first.)
            done(ok, ok ? QString::fromUtf8(out)
                        : QStringList{element(out, QStringLiteral("errorCode")), element(out, QStringLiteral("errorDescription")),
                                      reply->errorString()}.join(QLatin1Char(' ')).trimmed());
    });
}

QByteArray Dlna::mimeFor(const QString &id, const QString &ending) const
{
    static const QHash<QString, QByteArrayList> names{
        {"mkv", {"video/x-matroska", "video/x-mkv", "video/mkv", "video/matroska"}},
        {"mp4", {"video/mp4", "video/x-mp4"}},
        {"avi", {"video/x-msvideo", "video/avi", "video/x-avi", "video/divx", "video/x-divx"}},
        {"ts", {"video/vnd.dlna.mpeg-tts", "video/mp2t", "video/mpeg"}},
        {"wmv", {"video/x-ms-wmv"}},
        {"flv", {"video/x-flv"}},
    };
    const QByteArrayList all = names.value(ending, {"video/x-matroska"});
    const QStringList plays = m_devices.value(id).plays.split(QLatin1Char(' '));
    for (const QByteArray &m : all)
        if (plays.contains(QLatin1String(m)))
            return m;
    return all.first();
}

void Dlna::cast(const QString &id, const Film &film, std::function<void(bool, QString)> done)
{
    auto it = m_devices.constFind(id);
    if (it == m_devices.constEnd()) {
        done(false, QStringLiteral("TV não encontrada"));
        return;
    }
    const QString ctl = it->avTransport;
    Sent &s = m_sent[id];
    const int turn = ++s.turn;
    s.before = s.film.url;
    s.beforeAt = -1;
    s.film = film;
    s.opening = true;
    s.opened = s.moved = false;
    s.closed = 0;
    qInfo("TV: enviado %s", qPrintable(film.about));
    // Whatever another app left there is stopped first (some TVs refuse a
    // new film otherwise); one of ours is only changed.
    const auto stopFirst = [this, id, ctl, turn, done] {
        soap(ctl, kAvTransport, QStringLiteral("Stop"), QStringLiteral("<InstanceID>0</InstanceID>"),
             [this, id, turn, done](bool, QString) { load(id, turn, false, done); });
    };
    if (film.restart || s.before.isEmpty()) {
        stopFirst();
        return;
    }
    ask(ctl, [this, id, turn, stopFirst, done](const Now &n) {
        Sent &s = m_sent[id];
        static const QStringList open{QStringLiteral("PLAYING"), QStringLiteral("PAUSED_PLAYBACK"), QStringLiteral("TRANSITIONING")};
        if (s.turn == turn && open.contains(n.state) && (!n.uri.contains(QLatin1String("://")) || n.uri == s.before)) {
            s.beforeAt = n.pos;
            s.when = QDateTime::currentMSecsSinceEpoch();
            load(id, turn, true, done);
        } else {
            stopFirst();
        }
    });
}

void Dlna::load(const QString &id, int turn, bool swap, std::function<void(bool, QString)> done)
{
    const Sent s = m_sent.value(id);
    if (s.turn != turn) {
        done(false, QString());         // (another was sent in the meantime)
        return;
    }
    const Film &f = s.film;
    const QString ctl = m_devices.value(id).avTransport;
    // (Its length: a TV that does not know it does not let anyone jump.)
    // (Different brands read subtitles from different places: give all.)
    const QString beside = xmlEscape(f.subtitles);
    QString res = QStringLiteral("<res%1%4 protocolInfo=\"http-get:*:%2:DLNA.ORG_OP=01;DLNA.ORG_CI=0;"
                                 "DLNA.ORG_FLAGS=01700000000000000000000000000000\">%3</res>")
                      .arg(f.length > 0 ? QStringLiteral(" duration=\"%1.000\"").arg(hms(f.length)) : QString(),
                           f.mime, xmlEscape(f.url),
                           beside.isEmpty() ? QString()
                                            : QStringLiteral(" pv:subtitleFileType=\"SRT\" pv:subtitleFileUri=\"%1\"").arg(beside));
    if (!beside.isEmpty())
        res += QStringLiteral("<res protocolInfo=\"http-get:*:text/srt:*\">%1</res>"
                              "<res protocolInfo=\"http-get:*:application/x-subrip:*\">%1</res>"
                              "<sec:CaptionInfoEx sec:type=\"srt\">%1</sec:CaptionInfoEx>"
                              "<sec:CaptionInfo sec:type=\"srt\">%1</sec:CaptionInfo>").arg(beside);
    const QString didl = QStringLiteral(
        "<DIDL-Lite xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\" "
        "xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\" "
        "xmlns:sec=\"http://www.sec.co.kr/\" xmlns:pv=\"http://www.pv.com/pvns/\"><item id=\"0\" parentID=\"-1\" restricted=\"1\">"
        "<dc:title>%1</dc:title><upnp:class>object.item.videoItem.movie</upnp:class>%2</item></DIDL-Lite>")
                             .arg(xmlEscape(f.title), res);
    const QString args = QStringLiteral("<InstanceID>0</InstanceID><CurrentURI>%1</CurrentURI>"
                                        "<CurrentURIMetaData>%2</CurrentURIMetaData>")
                             .arg(xmlEscape(f.url), xmlEscape(didl));
    // (A TV that asks for permission may only answer once it has it.)
    constexpr int patience = 90000;
    soap(ctl, kAvTransport, QStringLiteral("SetAVTransportURI"), args, [this, id, ctl, turn, swap, done](bool ok, QString err) {
        if (m_sent.value(id).turn != turn) {
            done(false, QString());
            return;
        }
        if (!ok && swap) {
            qInfo("TV: não troca de filme sem parar (%s)", qPrintable(err));
            soap(ctl, kAvTransport, QStringLiteral("Stop"), QStringLiteral("<InstanceID>0</InstanceID>"),
                 [this, id, turn, done](bool, QString) { load(id, turn, false, done); });
            return;
        }
        m_sent[id].opening = false;
        m_sent[id].given = QDateTime::currentMSecsSinceEpoch();
        if (!ok) {
            m_sent[id].film = {};
            qInfo("TV: não quis o filme (%s)", qPrintable(err));
            done(false, err);
            return;
        }
        soap(ctl, kAvTransport, QStringLiteral("Play"), QStringLiteral("<InstanceID>0</InstanceID><Speed>1</Speed>"),
             // (Already playing the new one, some refuse to be told again.)
             [swap, done](bool ok2, QString err2) { done(ok2 || swap, ok2 ? QString() : err2); }, patience);
    }, patience);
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
    else if (action == QLatin1String("seek")) {
        const QString ctl = it->avTransport;
        const QString to = QStringLiteral("<Target>%1</Target>").arg(hms(value));
        soap(ctl, kAvTransport, QStringLiteral("Seek"), inst + QStringLiteral("<Unit>REL_TIME</Unit>") + to,
             [this, ctl, inst, to, done](bool ok, QString err) {
                 if (ok) {
                     done(true, QString());
                     return;
                 }
                 // (The other way of saying the same, for the TVs that want that one.)
                 soap(ctl, kAvTransport, QStringLiteral("Seek"), inst + QStringLiteral("<Unit>ABS_TIME</Unit>") + to,
                      [done, err](bool ok2, QString) {
                          if (!ok2)
                              qInfo("TV: não saltou (%s)", qPrintable(err));
                          done(ok2, ok2 ? QString() : err);
                      }, 20000);
             }, 20000);
    } else if (action == QLatin1String("volume") && !it->renderingControl.isEmpty())
        soap(it->renderingControl, QStringLiteral("urn:schemas-upnp-org:service:RenderingControl:1"),
             QStringLiteral("SetVolume"),
             inst + QStringLiteral("<Channel>Master</Channel><DesiredVolume>%1</DesiredVolume>").arg(int(value)), done);
    else
        done(false, QStringLiteral("ação desconhecida"));
}

void Dlna::ask(const QString &ctl, std::function<void(Now)> done)
{
    const QString inst = QStringLiteral("<InstanceID>0</InstanceID>");
    soap(ctl, kAvTransport, QStringLiteral("GetPositionInfo"), inst, [this, ctl, inst, done](bool ok, QString xml) {
        Now n;
        if (ok) {
            const QByteArray x = xml.toUtf8();
            n.pos = seconds(element(x, QStringLiteral("RelTime")));
            n.dur = seconds(element(x, QStringLiteral("TrackDuration")));
            n.uri = element(x, QStringLiteral("TrackURI"));
        }
        soap(ctl, kAvTransport, QStringLiteral("GetTransportInfo"), inst, [n, done](bool ok2, QString x2) {
            Now m = n;
            if (ok2) {
                m.state = element(x2.toUtf8(), QStringLiteral("CurrentTransportState"));
                m.status = element(x2.toUtf8(), QStringLiteral("CurrentTransportStatus"));
            }
            done(m);
        });
    });
}

void Dlna::position(const QString &id, std::function<void(double, double, QString)> done)
{
    auto it = m_devices.constFind(id);
    const Sent before = m_sent.value(id);
    if (it == m_devices.constEnd() || before.opening) {
        done(0, 0, QString());
        return;
    }
    ask(it->avTransport, [this, id, turn = before.turn, done](const Now &n) {
        Sent &s = m_sent[id];
        if (s.turn != turn || s.opening) {      // (about the one before)
            done(0, 0, QString());
            return;
        }
        // Told to change, and still on the other: it says so by its address,
        // or by going on from where that one was.
        const double since = double(QDateTime::currentMSecsSinceEpoch() - s.when) / 1000;
        const bool named = n.uri.contains(QLatin1String("://"));
        if (s.beforeAt >= 0 && s.before != s.film.url
            && (named ? n.uri == s.before
                      : s.beforeAt > 60 && since < 30 && n.pos > s.beforeAt - 3 && n.pos < s.beforeAt + since + 3)) {
            done(0, 0, QStringLiteral("OLD"));
            return;
        }
        const bool closed = n.state == QLatin1String("STOPPED") || n.state == QLatin1String("NO_MEDIA_PRESENT");
        const qint64 now = QDateTime::currentMSecsSinceEpoch();
        if (!closed) {
            s.opened = s.opened || !n.state.isEmpty();
            s.moved = s.moved || (n.state == QLatin1String("PLAYING") && n.pos >= 1);
            s.closed = 0;
        } else if (!s.closed) {
            s.closed = now;
        }
        // "File not supported": few say it here. Most open it, show that on
        // the screen, and close it without having shown a second of it.
        const bool failed = closed && (n.status == QLatin1String("ERROR_OCCURRED")
                                       || (s.opened && !s.moved && now - s.closed > 1500 && now - s.given < 60000));
        done(n.pos, s.film.length > 0 ? s.film.length : n.dur,
             failed ? QStringLiteral("ERROR") : n.state);
    });
}
