#include "systemcontrol.h"
#include "mpvobject.h"
#include "net.h"
#include <QDir>
#include <QElapsedTimer>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QFile>
#include <QGuiApplication>
#include <QInputDevice>
#ifdef Q_OS_ANDROID
#include <QJniObject>
#include <QtCore/qcoreapplication_platform.h>
#endif

#include <QProcess>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QTimer>
#include <memory>

QString SystemControl::licences()
{
    QFile f(QStringLiteral(":/PrivaTV/licenses/AVISOS.txt"));
    return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.readAll()) : QString();
}

namespace {

// nmcli -t separates fields with ':' and escapes ':' inside values as '\:'.
QStringList splitTerse(const QString &line)
{
    QStringList out;
    QString cur;
    for (int i = 0; i < line.size(); ++i) {
        const QChar c = line[i];
        if (c == QLatin1Char('\\') && i + 1 < line.size()) {
            cur += line[++i];
        } else if (c == QLatin1Char(':')) {
            out << cur;
            cur.clear();
        } else {
            cur += c;
        }
    }
    out << cur;
    return out;
}

QString field(const QString &text, const QString &name)
{
    const QRegularExpression re(QStringLiteral("^\\s*%1:\\s*(.*)$").arg(QRegularExpression::escape(name)),
                                QRegularExpression::MultilineOption);
    return re.match(text).captured(1).trimmed();
}

const QRegularExpression kMac(QStringLiteral("^[0-9A-F]{2}(:[0-9A-F]{2}){5}$"), QRegularExpression::CaseInsensitiveOption);

} // namespace

SystemControl::SystemControl(QObject *parent) : QObject(parent)
{
    m_hasNmcli = !QStandardPaths::findExecutable(QStringLiteral("nmcli")).isEmpty();
    m_hasBtctl = !QStandardPaths::findExecutable(QStringLiteral("bluetoothctl")).isEmpty();
    // Fill both sections shortly after start-up (not during it).
    QTimer::singleShot(3000, this, [this] {
        refreshWifi(false);
        refreshBluetooth();
    });
    readTemperature();
    auto *thermal = new QTimer(this);
    connect(thermal, &QTimer::timeout, this, &SystemControl::readTemperature);
    thermal->start(30000);
}

void SystemControl::readTemperature()
{
    // The hottest of the thermal zones (on the H6: CPU, GPU, DDR).
    int best = -1;
    const QDir dir(QStringLiteral("/sys/class/thermal"));
    for (const QString &zone : dir.entryList({QStringLiteral("thermal_zone*")}, QDir::Dirs | QDir::System)) {
        QFile f(dir.filePath(zone + QStringLiteral("/temp")));
        if (!f.open(QIODevice::ReadOnly))
            continue;
        bool ok = false;
        const int milli = f.readAll().trimmed().toInt(&ok);
        if (ok && milli > 0)
            best = qMax(best, milli / 1000);
    }
    if (best != m_temp) {
        m_temp = best;
        emit temperatureChanged();
        if (m_temp < 75)
            m_warned = false;
        if (m_temp >= 85 && !m_warned) {
            m_warned = true;
            emit message(QStringLiteral("boxHot"), QString::number(m_temp) + QStringLiteral(" °C"), false);
        }
    }
}

void SystemControl::run(const QString &program, const QStringList &args, int timeoutMs,
                        std::function<void(int, QString)> done)
{
    auto *p = new QProcess(this);
    auto finished = std::make_shared<bool>(false);
    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert(QStringLiteral("LANG"), QStringLiteral("C"));
    env.insert(QStringLiteral("LC_ALL"), QStringLiteral("C"));
    p->setProcessEnvironment(env);
    p->setProcessChannelMode(QProcess::MergedChannels);
    connect(p, &QProcess::finished, this, [p, done, finished](int code, QProcess::ExitStatus st) {
        if (*finished)
            return;
        *finished = true;
        done(st == QProcess::NormalExit ? code : -1, QString::fromUtf8(p->readAll()));
        p->deleteLater();
    });
    connect(p, &QProcess::errorOccurred, this, [p, done, finished](QProcess::ProcessError e) {
        if (e != QProcess::FailedToStart || *finished)
            return;
        *finished = true;
        done(-1, QString());
        p->deleteLater();
    });
    QTimer::singleShot(timeoutMs, p, [p] {
        if (p->state() != QProcess::NotRunning)
            p->kill(); // finished() then reports what we got so far
    });
    p->start(program, args);
}

// ---------------------------------------------------------------- Wi-Fi

void SystemControl::refreshWifi(bool rescan)
{
    if (!m_hasNmcli)
        return;
    if (rescan) {
        m_wifiBusy = true;
        emit wifiChanged();
    }
    run("nmcli", {"-t", "-f", "WIFI", "radio"}, 5000, [this, rescan](int, QString out) {
        m_wifiEnabled = out.trimmed().startsWith(QLatin1String("enabled"));
        // Saved networks: no password needed for them.
        run("nmcli", {"-t", "-f", "NAME,TYPE", "connection", "show"}, 5000, [this, rescan](int, QString saved) {
            QStringList known;
            for (const QString &line : saved.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                const QStringList f = splitTerse(line);
                if (f.value(1) == QLatin1String("802-11-wireless"))
                    known << f.value(0);
            }
            run("nmcli", {"-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY", "device", "wifi", "list", "--rescan",
                          rescan ? "yes" : "auto"},
                20000, [this, known](int, QString list) {
                QHash<QString, QVariantMap> best;
                for (const QString &line : list.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                    const QStringList f = splitTerse(line);
                    const QString ssid = f.value(1);
                    if (ssid.isEmpty())
                        continue; // hidden networks
                    const int signal = f.value(2).toInt();
                    const bool active = f.value(0).trimmed() == QLatin1String("*");
                    QVariantMap cur = best.value(ssid);
                    if (!cur.isEmpty() && cur["signal"].toInt() >= signal && !active)
                        continue;
                    const QString sec = f.value(3).trimmed();
                    best.insert(ssid, QVariantMap{{"ssid", ssid}, {"signal", signal},
                                                  {"secure", !sec.isEmpty() && sec != QLatin1String("--")},
                                                  {"active", active || cur.value("active").toBool()},
                                                  {"known", known.contains(ssid)}});
                }
                QVariantList nets;
                for (const QVariantMap &m : std::as_const(best))
                    nets << m;
                std::sort(nets.begin(), nets.end(), [](const QVariant &a, const QVariant &b) {
                    const QVariantMap x = a.toMap(), y = b.toMap();
                    if (x["active"].toBool() != y["active"].toBool())
                        return x["active"].toBool();
                    return x["signal"].toInt() > y["signal"].toInt();
                });
                m_networks = nets.mid(0, 25);
                // Status line: which network, which address, or cable.
                run("nmcli", {"-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "device"}, 5000, [this](int, QString devs) {
                    QString wifiDev, wifiConn;
                    bool cable = false;
                    for (const QString &line : devs.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                        const QStringList f = splitTerse(line);
                        if (f.value(2) != QLatin1String("connected"))
                            continue;
                        if (f.value(1) == QLatin1String("wifi")) {
                            wifiDev = f.value(0);
                            wifiConn = f.value(3);
                        } else if (f.value(1) == QLatin1String("ethernet")) {
                            cable = true;
                        }
                    }
                    if (wifiDev.isEmpty()) {
                        m_wifiStatus = cable ? QStringLiteral("cable") : QString();
                        m_wifiBusy = false;
                        emit wifiChanged();
                        return;
                    }
                    run("nmcli", {"-g", "IP4.ADDRESS", "device", "show", wifiDev}, 5000, [this, wifiConn](int, QString ip) {
                        m_wifiStatus = wifiConn + QStringLiteral("  ·  ") + ip.trimmed().section(QLatin1Char('/'), 0, 0);
                        m_wifiBusy = false;
                        emit wifiChanged();
                    });
                });
            });
        });
    });
}

void SystemControl::setWifiEnabled(bool on)
{
    if (!m_hasNmcli)
        return;
    m_wifiBusy = true;
    emit wifiChanged();
    run("nmcli", {"radio", "wifi", on ? "on" : "off"}, 10000, [this, on](int, QString) {
        QTimer::singleShot(on ? 4000 : 500, this, [this] { refreshWifi(true); });
    });
}

void SystemControl::connectWifi(const QString &ssid, const QString &password)
{
    if (!m_hasNmcli || ssid.isEmpty())
        return;
    m_wifiBusy = true;
    emit wifiChanged();
    emit message(QStringLiteral("connecting"), ssid, true);
    QStringList args{"--wait", "40", "device", "wifi", "connect", ssid};
    if (!password.isEmpty())
        args << "password" << password;
    run("nmcli", args, 45000, [this, ssid](int code, QString out) {
        if (code == 0) {
            emit message(QStringLiteral("connectedTo"), ssid, true);
        } else {
            const bool badPassword = out.contains(QLatin1String("Secrets were required"))
                                     || out.contains(QLatin1String("802-1X")) || out.contains(QLatin1String("password"));
            emit message(badPassword ? QStringLiteral("wrongPassword") : QStringLiteral("connectFailed"), ssid, false);
            if (badPassword) // do not keep a profile with a wrong password
                run("nmcli", {"connection", "delete", "id", ssid}, 5000, [](int, QString) {});
        }
        refreshWifi(false);
    });
}

void SystemControl::disconnectWifi()
{
    if (!m_hasNmcli)
        return;
    run("nmcli", {"-t", "-f", "DEVICE,TYPE", "device"}, 5000, [this](int, QString out) {
        for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
            const QStringList f = splitTerse(line);
            if (f.value(1) == QLatin1String("wifi")) {
                run("nmcli", {"device", "disconnect", f.value(0)}, 10000, [this](int, QString) { refreshWifi(false); });
                return;
            }
        }
    });
}

void SystemControl::forgetWifi(const QString &ssid)
{
    if (!m_hasNmcli)
        return;
    run("nmcli", {"connection", "delete", "id", ssid}, 10000, [this, ssid](int code, QString) {
        emit message(code == 0 ? QStringLiteral("forgotten") : QStringLiteral("failed"), ssid, code == 0);
        refreshWifi(false);
    });
}

// ---------------------------------------------------------------- Bluetooth

void SystemControl::refreshBluetooth()
{
    if (!m_hasBtctl)
        return;
    // Without a running bluetoothd, bluetoothctl waits forever: keep it short.
    run("bluetoothctl", {"show"}, 4000, [this](int, QString out) {
        const bool had = m_btAvailable;
        m_btAvailable = out.contains(QLatin1String("Controller"));
        m_btPowered = field(out, QStringLiteral("Powered")) == QLatin1String("yes");
        if (!m_btAvailable) {
            m_btDevices.clear();
            emit btChanged();
            return;
        }
        if (had != m_btAvailable)
            emit btChanged();
        run("bluetoothctl", {"devices"}, 4000, [this](int, QString list) {
            QStringList macs;
            for (const QString &line : list.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
                const QString mac = line.section(QLatin1Char(' '), 1, 1);
                if (line.startsWith(QLatin1String("Device ")) && kMac.match(mac).hasMatch())
                    macs << mac;
            }
            loadBtDevices(macs);
        });
    });
}

void SystemControl::loadBtDevices(const QStringList &macs)
{
    if (macs.isEmpty()) {
        m_btDevices.clear();
        emit btChanged();
        return;
    }
    auto results = std::make_shared<QVector<QVariantMap>>(macs.size());
    auto pending = std::make_shared<int>(int(macs.size()));
    for (int i = 0; i < macs.size() && i < 40; ++i) {
        const QString mac = macs[i];
        run("bluetoothctl", {"info", mac}, 4000, [this, i, mac, results, pending](int, QString info) {
            QString name = field(info, QStringLiteral("Alias"));
            if (name.isEmpty())
                name = field(info, QStringLiteral("Name"));
            (*results)[i] = QVariantMap{
                {"mac", mac},
                {"name", name.isEmpty() ? mac : name},
                {"paired", field(info, QStringLiteral("Paired")) == QLatin1String("yes")},
                {"connected", field(info, QStringLiteral("Connected")) == QLatin1String("yes")},
                {"icon", field(info, QStringLiteral("Icon"))},
            };
            if (--*pending > 0)
                return;
            QVariantList list;
            for (const QVariantMap &m : *results)
                if (!m.isEmpty() && m["name"].toString() != m["mac"].toString().replace(QLatin1Char(':'), QLatin1Char('-')))
                    list << m;
            // Connected first, then paired, then by name.
            std::sort(list.begin(), list.end(), [](const QVariant &a, const QVariant &b) {
                const QVariantMap x = a.toMap(), y = b.toMap();
                const int rx = x["connected"].toBool() * 2 + x["paired"].toBool();
                const int ry = y["connected"].toBool() * 2 + y["paired"].toBool();
                if (rx != ry)
                    return rx > ry;
                return x["name"].toString().localeAwareCompare(y["name"].toString()) < 0;
            });
            m_btDevices = list;
            emit btChanged();
        });
    }
    if (macs.size() > 40)
        *pending -= int(macs.size()) - 40;
}

void SystemControl::setBtPowered(bool on)
{
    if (!m_btAvailable)
        return;
    run("bluetoothctl", {"power", on ? "on" : "off"}, 6000, [this](int, QString) { refreshBluetooth(); });
}

void SystemControl::scanBluetooth()
{
    if (!m_btAvailable || m_btScanning)
        return;
    m_btScanning = true;
    emit btChanged();
    auto start = [this] {
        // The scan lasts while bluetoothctl runs; found devices stay listed.
        run("bluetoothctl", {"--timeout", "15", "scan", "on"}, 18000, [this](int, QString) {
            m_btScanning = false;
            refreshBluetooth();
        });
        // Show devices as they appear.
        for (int s : {5000, 10000})
            QTimer::singleShot(s, this, [this] { refreshBluetooth(); });
    };
    if (!m_btPowered)
        run("bluetoothctl", {"power", "on"}, 6000, [start](int, QString) { start(); });
    else
        start();
}

void SystemControl::toggleBtDevice(const QString &mac)
{
    if (!kMac.match(mac).hasMatch())
        return;
    QVariantMap dev;
    for (const QVariant &v : std::as_const(m_btDevices))
        if (v.toMap()["mac"] == mac)
            dev = v.toMap();
    const QString name = dev.value("name", mac).toString();
    if (dev["connected"].toBool()) {
        run("bluetoothctl", {"disconnect", mac}, 10000, [this, name](int code, QString) {
            emit message(QStringLiteral("disconnected"), name, code == 0);
            refreshBluetooth();
        });
        return;
    }
    emit message(QStringLiteral("connecting"), name, true);
    auto connectNow = [this, mac, name] {
        run("bluetoothctl", {"trust", mac}, 6000, [this, mac, name](int, QString) {
            run("bluetoothctl", {"connect", mac}, 20000, [this, name](int, QString out) {
                const bool ok = out.contains(QLatin1String("Connection successful"));
                emit message(ok ? QStringLiteral("connectedTo") : QStringLiteral("connectFailed"), name, ok);
                refreshBluetooth();
            });
        });
    };
    if (dev["paired"].toBool()) {
        connectNow();
        return;
    }
    run("bluetoothctl", {"--agent", "NoInputNoOutput", "pair", mac}, 30000, [this, name, connectNow](int, QString out) {
        if (out.contains(QLatin1String("Pairing successful")) || out.contains(QLatin1String("AlreadyExists"))) {
            connectNow();
        } else {
            emit message(QStringLiteral("pairFailed"), name, false);
            refreshBluetooth();
        }
    });
}

void SystemControl::forgetBtDevice(const QString &mac)
{
    if (!kMac.match(mac).hasMatch())
        return;
    run("bluetoothctl", {"remove", mac}, 8000, [this](int code, QString) {
        emit message(code == 0 ? QStringLiteral("forgotten") : QStringLiteral("failed"), QString(), code == 0);
        refreshBluetooth();
    });
}

// ---------------------------------------------------------------- speed test

QString SystemControl::speedQuality() const
{
    // Room for the bit-rate swings of a real film, not just its average.
    if (m_speedMbps >= 40)
        return QStringLiteral("4K");
    if (m_speedMbps >= 15)
        return QStringLiteral("1080p");
    if (m_speedMbps >= 6)
        return QStringLiteral("720p");
    return QStringLiteral("SD");
}

void SystemControl::speedTest()
{
    if (m_speedState == QLatin1String("running"))
        return;
    if (!m_nam)
        m_nam = new Net(this);
    QString url = qEnvironmentVariable("PRIVATV_SPEEDTEST_URL");
    if (url.isEmpty())
        url = QStringLiteral("https://speed.cloudflare.com/__down?bytes=200000000");
    QNetworkRequest req{QUrl(url)};
    req.setAttribute(QNetworkRequest::CacheLoadControlAttribute, QNetworkRequest::AlwaysNetwork);
    req.setAttribute(QNetworkRequest::CacheSaveControlAttribute, false);
    req.setTransferTimeout(15000);
    m_speedState = QStringLiteral("running");
    m_speedMbps = 0;
    emit speedChanged();

    QNetworkReply *reply = m_nam->get(req);
    auto clock = std::make_shared<QElapsedTimer>();
    auto bytes = std::make_shared<qint64>(0);
    auto finished = std::make_shared<bool>(false);
    auto finish = [this, reply, clock, bytes, finished](bool failed) {
        if (*finished)
            return;
        *finished = true;
        const qint64 ms = clock->isValid() ? clock->elapsed() : 0;
        // Too little data means the measure is meaningless.
        if (failed && *bytes < 1000000) {
            m_speedState = QStringLiteral("error");
        } else {
            m_speedMbps = ms > 0 ? double(*bytes) * 8.0 / 1000.0 / double(ms) : 0;
            m_speedState = QStringLiteral("done");
        }
        emit speedChanged();
        reply->abort();
        reply->deleteLater();
    };
    // The clock starts with the first byte, so the connection set-up
    // doesn't count; 8 s of data is plenty.
    connect(reply, &QNetworkReply::readyRead, this, [this, reply, clock, bytes, finish] {
        if (!clock->isValid()) {
            clock->start();
            reply->readAll();
            QTimer::singleShot(8000, this, [finish] { finish(false); });
            return;
        }
        *bytes += reply->readAll().size();
    });
    connect(reply, &QNetworkReply::finished, this, [reply, finish] {
        finish(reply->error() != QNetworkReply::NoError);
    });
}

bool SystemControl::filmLayer() { return MpvObject::layerSupported(); }

QVariantMap SystemControl::video()
{
    static const QVariantMap known = [] {
        // In words: "hevc hevc10 uhd av1 hdr weak screen=2160".
        QString said = qEnvironmentVariable("PRIVATV_VIDEO");      // to try others on a PC
        if (said.isEmpty()) {
#if defined(Q_OS_ANDROID)
            const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
            said = QJniObject::callStaticObjectMethod("pt/jimmy/tv/JimmyAndroid", "video", "(Landroid/content/Context;)Ljava/lang/String;",
                                                      ctx.object()).toString();
            if (said.isEmpty())
                said = QStringLiteral("hevc hevc10 uhd");       // (not told: as most of today)
#elif defined(Q_PROCESSOR_ARM)
            // The box: a slow processor, and its decoder's pictures are
            // copied one by one (too much for 4K).
            said = qEnvironmentVariableIsSet("PRIVATV_V4L2REQUEST") ? QStringLiteral("weak hevc") : QStringLiteral("weak");
#else
            said = QStringLiteral("hevc hevc10 uhd av1");
#endif
        }
        QVariantMap out{{"screen", 1080}};
        for (const char *what : {"hevc", "hevc10", "uhd", "av1", "hdr", "weak"})
            out.insert(QLatin1String(what), false);
        for (const QString &w : said.split(QLatin1Char(' '), Qt::SkipEmptyParts)) {
            if (w.startsWith(QLatin1String("screen=")))
                out["screen"] = w.mid(7).toInt();
            else
                out[w] = true;
        }
        qInfo("vídeo neste aparelho: %s", qPrintable(said));
        return out;
    }();
    return known;
}

bool SystemControl::canLeave()
{
    const QString on = QGuiApplication::platformName();
    return !on.startsWith(QLatin1String("eglfs")) && on != QLatin1String("linuxfb");
}

void SystemControl::leave(bool hideOnly)
{
#ifdef Q_OS_ANDROID
    if (hideOnly) {
        const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
        QJniObject::callStaticMethod<void>("pt/jimmy/tv/JimmyAndroid", "hide", "(Landroid/content/Context;)V", ctx.object());
        return;
    }
#else
    Q_UNUSED(hideOnly);
#endif
    QCoreApplication::quit();
}

void SystemControl::matchRate(double fps)
{
#ifdef Q_OS_ANDROID
    const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
    QJniObject::callStaticMethod<void>("pt/jimmy/tv/JimmyAndroid", "matchRate", "(Landroid/content/Context;F)V", ctx.object(), jfloat(fps));
#else
    Q_UNUSED(fps);
#endif
}

bool SystemControl::sendsToTv()
{
#ifdef Q_OS_ANDROID
    return touchScreen();
#else
    return qEnvironmentVariableIntValue("PRIVATV_TOUCH") != 0;      // to try it on a PC
#endif
}

bool SystemControl::touchScreen()
{
    if (qEnvironmentVariableIsSet("PRIVATV_TOUCH"))      // to try the touch layout on a PC
        return qEnvironmentVariableIntValue("PRIVATV_TOUCH") != 0;
#ifdef Q_OS_ANDROID
    const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
    return QJniObject::callStaticMethod<jboolean>("pt/jimmy/tv/JimmyAndroid", "touchScreen",
                                                  "(Landroid/content/Context;)Z", ctx.object());
#endif
    for (const QInputDevice *d : QInputDevice::devices())
        if (d->type() == QInputDevice::DeviceType::TouchScreen)
            return true;
    return false;
}
