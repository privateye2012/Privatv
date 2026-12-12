#pragma once
#include <QHash>
#include <QObject>
#include <QVariantList>
#include <functional>

class QNetworkAccessManager;
class QUdpSocket;

// Sends videos to smart TVs on the network that have no PrivaTV app
// (Hisense VIDAA, Samsung, LG, Sony, Philips, Android TV...). Almost every
// smart TV has a built-in DLNA/UPnP "media renderer": we find it with SSDP
// and tell it which URL to play; the TV's own player does the decoding, so
// 4K/HDR files play at full quality.
class Dlna : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList devices READ devices NOTIFY devicesChanged)

public:
    explicit Dlna(QObject *parent = nullptr);

    QVariantList devices() const; // [{id, name, model}]
    Q_INVOKABLE void discover();

    // action: play, pause, stop, seek (value = seconds)
    void cast(const QString &id, const QString &url, const QString &title, const QString &mime,
              const QString &subtitleUrl, std::function<void(bool, QString)> done);
    void control(const QString &id, const QString &action, double value, std::function<void(bool, QString)> done);
    void position(const QString &id, std::function<void(double pos, double dur, QString state)> done);

signals:
    void devicesChanged();

private:
    struct Device {
        QString id, name, model, location, avTransport, renderingControl;
    };
    void onDatagrams();
    void describe(const QString &location, const QString &usn);
    void soap(const QString &controlUrl, const QString &service, const QString &action, const QString &args,
              std::function<void(bool, QString)> done);

    QNetworkAccessManager *m_nam;
    QUdpSocket *m_udp;
    QHash<QString, Device> m_devices;
    QHash<QString, qint64> m_seen; // location -> last description fetch
};
