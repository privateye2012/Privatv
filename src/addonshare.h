#pragma once

#include <QDateTime>
#include <QJSValue>
#include <QJsonArray>
#include <QJsonObject>
#include <QObject>
#include <QQuickImageProvider>
#include <QVariantList>
#include <functional>

class AddonManager;
class QJSEngine;
class Library;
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
    // The rest of an offer: {settings: n, favorites: n, picks: n} (0 = not offered).
    Q_PROPERTY(QVariantMap offerParts READ offerParts NOTIFY offerChanged)
    Q_PROPERTY(bool offerPending READ offerPending NOTIFY offerChanged)

public:
    AddonShare(Settings *settings, AddonManager *addons, Library *library, QNetworkAccessManager *nam,
               QObject *parent = nullptr);

    // A new share: {url (for the QR), shared: [names], skipped: [names],
    // settings, favorites, picks (counts)}. include: {addons, settings,
    // favorites, picks: bool} says what goes (missing = add-ons only).
    Q_INVOKABLE QVariantMap start(const QVariantMap &include = QVariantMap());
    // Change what goes while the code is on screen (same code).
    Q_INVOKABLE QVariantMap setInclude(const QVariantMap &include);
    Q_INVOKABLE void stop();

    // The code a friend's JIMMY shows, on this same Wi-Fi: find it and ask
    // here what to take. callback({ok, error: code|busy|nothing}).
    Q_INVOKABLE void receiveCode(const QString &code, const QJSValue &callback);
    // An account's share code is on screen: it works on this Wi-Fi as well.
    void setCode(const QString &code);

    // This TV's answer to an offer from another JIMMY.
    // choose: {addons, settings, favorites, picks: bool}; missing = yes.
    Q_INVOKABLE void accept(const QVariantMap &choose = QVariantMap());
    Q_INVOKABLE void decline();

    QVariantList offer() const { return m_offer; }
    QString offerFrom() const { return m_offerFrom; }
    QVariantMap offerParts() const;
    bool offerPending() const { return !m_offer.isEmpty() || !m_offerSettings.isEmpty() || !m_offerFavorites.isEmpty() || !m_offerPicks.isEmpty(); }

    void setEngine(QJSEngine *engine) { m_engine = engine; }

    // Used by the remote server.
    bool validToken(const QString &token) const;
    QJsonArray shareable(QStringList *skipped = nullptr) const;
    // Everything that goes with this share: {addons, settings, favorites, picks}.
    QJsonObject kit() const;
    QString deviceName() const;
    // Other JIMMYs on this network: [{name, url}].
    void discover(std::function<void(QJsonArray)> done);
    void send(const QString &token, const QString &target, std::function<void(bool)> done);
    // Another JIMMY offers add-ons: ask on the TV.
    bool receiveOffer(const QString &from, const QJsonObject &kit);
    // Settings that make sense on another person's TV (no keys, logins or
    // things that depend on the box itself).
    static const QStringList &sharedSettings();

    static bool isPersonal(const QString &transportUrl);

signals:
    void offerChanged();
    void installed(int count);

private:
    void onDatagrams();

    QJSEngine *m_engine = nullptr;
    Settings *m_settings;
    AddonManager *m_addons;
    Library *m_library;
    QVariantMap m_include;
    QVariantMap m_offerSettings;
    QVariantList m_offerFavorites;
    QVariantList m_offerPicks;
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
