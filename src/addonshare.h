#pragma once

#include <QDateTime>
#include <QJsonArray>
#include <QObject>
#include <QQuickImageProvider>
#include <QVariantList>
#include <functional>

class AddonManager;
class QNetworkAccessManager;
class QUdpSocket;
class Settings;

// Sharing add-ons with a friend.
//
// The TV shows a QR code. The friend reads it with the phone and gets a
// page (served by this box) with the add-ons: send them straight to a JIMMY
// on the same Wi-Fi (it asks on its TV before installing), or copy the links
// and paste them later in their own JIMMY (phone remote → Extensões). If the
// friend's JIMMY is signed in to an account, they end up in that account too.
//
// Add-ons set up with personal details (keys, logins: they live in the
// add-on's link) are never shared.
class AddonShare : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList offer READ offer NOTIFY offerChanged)       // waiting for an answer on this TV
    Q_PROPERTY(QString offerFrom READ offerFrom NOTIFY offerChanged)

public:
    AddonShare(Settings *settings, AddonManager *addons, QNetworkAccessManager *nam, QObject *parent = nullptr);

    // A new share: {url (for the QR), shared: [names], skipped: [names]}.
    Q_INVOKABLE QVariantMap start();
    Q_INVOKABLE void stop();

    // This TV's answer to an offer from another JIMMY.
    Q_INVOKABLE void accept();
    Q_INVOKABLE void decline();

    QVariantList offer() const { return m_offer; }
    QString offerFrom() const { return m_offerFrom; }

    // Used by the remote server.
    bool validToken(const QString &token) const;
    QJsonArray shareable(QStringList *skipped = nullptr) const;
    QString deviceName() const;
    // Other JIMMYs on this network: [{name, url}].
    void discover(std::function<void(QJsonArray)> done);
    void send(const QString &token, const QString &target, std::function<void(bool)> done);
    // Another JIMMY offers add-ons: ask on the TV.
    bool receiveOffer(const QString &from, const QJsonArray &addons);

    static bool isPersonal(const QString &transportUrl);

signals:
    void offerChanged();
    void installed(int count);

private:
    void onDatagrams();

    Settings *m_settings;
    AddonManager *m_addons;
    QNetworkAccessManager *m_nam;
    QUdpSocket *m_udp;
    QString m_token;
    QDateTime m_expires;
    QStringList m_found;            // URLs of JIMMYs found on the network
    QVariantList m_offer;
    QString m_offerFrom;
};

// image://qr/<text>: the text as a QR code (black on white).
class QrImageProvider : public QQuickImageProvider
{
public:
    QrImageProvider() : QQuickImageProvider(QQuickImageProvider::Image) {}
    QImage requestImage(const QString &id, QSize *size, const QSize &requested) override;
};
