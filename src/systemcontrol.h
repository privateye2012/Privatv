#pragma once
#include <QObject>
#include <QStringList>
#include <QVariantList>
#include <functional>

// Wi-Fi and Bluetooth for the settings page, so the box can be set up with
// the remote alone. Wi-Fi goes through NetworkManager (nmcli) and Bluetooth
// through BlueZ (bluetoothctl), which is what Armbian uses. Every command
// runs in the background so the interface never freezes.
class SystemControl : public QObject
{
    Q_OBJECT
    // Wi-Fi
    // A touch screen (a phone or tablet, not a TV box or Android TV): the
    // player draws its buttons bigger, for fingers.
    Q_PROPERTY(bool touchScreen READ touchScreen CONSTANT)
    // Films go from here to a TV without JIMMY: from an Android phone or
    // tablet only (a box or an Android TV already is the TV).
    Q_PROPERTY(bool sendsToTv READ sendsToTv CONSTANT)
    // An Android TV: a film is on a layer of its own, under the app's.
    Q_PROPERTY(bool filmLayer READ filmLayer CONSTANT)
    // What the device's own decoder takes, and what its screen shows: {hevc,
    // hevc10, uhd, av1, hdr, screen: lines, weak: a slow box}. The choice of
    // sources (Sources.js) counts on it.
    Q_PROPERTY(QVariantMap video READ video CONSTANT)
    // There is something behind the app to go to. (On the box there is not:
    // it is all there is, and it would be opened again.)
    Q_PROPERTY(bool canLeave READ canLeave CONSTANT)
    Q_PROPERTY(bool wifiAvailable READ wifiAvailable CONSTANT)
    Q_PROPERTY(bool wifiEnabled READ wifiEnabled NOTIFY wifiChanged)
    Q_PROPERTY(bool wifiBusy READ wifiBusy NOTIFY wifiChanged)
    Q_PROPERTY(QString wifiStatus READ wifiStatus NOTIFY wifiChanged)
    Q_PROPERTY(QVariantList networks READ networks NOTIFY wifiChanged)
    // Bluetooth
    Q_PROPERTY(bool btAvailable READ btAvailable NOTIFY btChanged)
    Q_PROPERTY(bool btPowered READ btPowered NOTIFY btChanged)
    Q_PROPERTY(bool btScanning READ btScanning NOTIFY btChanged)
    Q_PROPERTY(QVariantList btDevices READ btDevices NOTIFY btChanged)
    // Hottest thermal zone in °C (-1 when the board exposes none).
    Q_PROPERTY(int temperature READ temperature NOTIFY temperatureChanged)
    Q_PROPERTY(bool hot READ hot NOTIFY temperatureChanged)
    // Internet speed test: "", "running", "done" or "error".
    Q_PROPERTY(QString speedState READ speedState NOTIFY speedChanged)
    Q_PROPERTY(double speedMbps READ speedMbps NOTIFY speedChanged)
    // The quality that speed comfortably carries: 4K, 1080p, 720p or SD.
    Q_PROPERTY(QString speedQuality READ speedQuality NOTIFY speedChanged)

public:
    static bool touchScreen();
    static bool sendsToTv();
    static bool filmLayer();
    static QVariantMap video();
    static bool canLeave();
    // Closes the app; only hidden, if something has to go on.
    Q_INVOKABLE void leave(bool hideOnly);
    // Android TV: the screen at the film's rate (24, 25, 50...), so that it
    // moves evenly; 0 = as it was.
    Q_INVOKABLE void matchRate(double fps);
    int temperature() const { return m_temp; }
    bool hot() const { return m_temp >= 80; }
    QString speedState() const { return m_speedState; }
    double speedMbps() const { return m_speedMbps; }
    QString speedQuality() const;
    Q_INVOKABLE void speedTest();
    explicit SystemControl(QObject *parent = nullptr);

    bool wifiAvailable() const { return m_hasNmcli; }
    bool wifiEnabled() const { return m_wifiEnabled; }
    bool wifiBusy() const { return m_wifiBusy; }
    QString wifiStatus() const { return m_wifiStatus; }
    QVariantList networks() const { return m_networks; }

    bool btAvailable() const { return m_btAvailable; }
    bool btPowered() const { return m_btPowered; }
    bool btScanning() const { return m_btScanning; }
    QVariantList btDevices() const { return m_btDevices; }

    Q_INVOKABLE void refreshWifi(bool rescan = false);
    Q_INVOKABLE void setWifiEnabled(bool on);
    Q_INVOKABLE void connectWifi(const QString &ssid, const QString &password);
    Q_INVOKABLE void disconnectWifi();
    Q_INVOKABLE void forgetWifi(const QString &ssid);

    Q_INVOKABLE void refreshBluetooth();
    Q_INVOKABLE void setBtPowered(bool on);
    Q_INVOKABLE void scanBluetooth();
    // Pairs (if needed), trusts and connects; disconnects if connected.
    Q_INVOKABLE void toggleBtDevice(const QString &mac);
    Q_INVOKABLE void forgetBtDevice(const QString &mac);
    // Whose work is in the app, and under which licence each part is.
    Q_INVOKABLE static QString licences();

signals:
    void speedChanged();
    void temperatureChanged();
    void wifiChanged();
    void btChanged();
    // Shown as a toast: key is an I18n string, detail is a name or error.
    void message(const QString &key, const QString &detail, bool ok);

private:
    void readTemperature();
    int m_temp = -1;
    bool m_warned = false;
    QString m_speedState;
    double m_speedMbps = 0;
    class QNetworkAccessManager *m_nam = nullptr;
    void run(const QString &program, const QStringList &args, int timeoutMs,
             std::function<void(int code, QString out)> done);
    void loadBtDevices(const QStringList &macs);

    bool m_hasNmcli = false, m_hasBtctl = false;
    bool m_wifiEnabled = false, m_wifiBusy = false;
    QString m_wifiStatus;
    QVariantList m_networks;
    bool m_btAvailable = false, m_btPowered = false, m_btScanning = false;
    QVariantList m_btDevices;
};
