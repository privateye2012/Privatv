#pragma once
#include <QJSValue>
#include <QJsonObject>
#include <QObject>
#include <QTimer>
#include <QVariantMap>
#include <functional>

class AddonManager;
class Library;
class QJSEngine;
class QNetworkAccessManager;
class QNetworkReply;
class Settings;

// Accounts: sign in (e-mail + password) so add-ons, favourites, "continue
// watching" and preferences follow the person from device to device; or
// carry on as a guest, with everything kept only on this device.
//
// The accounts live in a Firebase project (free "Spark" plan: no card, no
// bills) set in config/cloud.json. Each account is one Firestore document
// users/<uid> that only that account can read or write.
//
// Profiles on disk: profiles/local (the guest) and profiles/u_<uid>.
class Accounts : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantMap current READ current NOTIFY currentChanged)
    Q_PROPERTY(bool loginAvailable READ loginAvailable CONSTANT)
    Q_PROPERTY(bool welcome READ welcome NOTIFY currentChanged)       // show the first-run screen
    Q_PROPERTY(QString syncState READ syncState NOTIFY syncChanged)   // "", syncing, ok, error, expired
    Q_PROPERTY(qint64 lastSync READ lastSync NOTIFY syncChanged)      // ms since epoch
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)

public:
    Accounts(Settings *settings, Library *library, AddonManager *addons, QNetworkAccessManager *nam,
             QObject *parent = nullptr);
    void setEngine(QJSEngine *engine) { m_engine = engine; }

    // Before anything reads the profile folder: pick the signed-in account.
    static void selectProfileAtStartup();

    QVariantMap current() const;
    bool loginAvailable() const;
    bool welcome() const;
    QString syncState() const { return m_syncState; }
    qint64 lastSync() const { return m_lastSync; }
    bool busy() const { return m_busy; }

    // Calls back with {ok, error}: error is one of off, email, wrong, exists,
    // weak, many, network, unknown.
    Q_INVOKABLE void signIn(const QString &email, const QString &password, bool create, const QJSValue &callback);
    void signIn(const QString &email, const QString &password, bool create, std::function<void(bool, QString)> done);
    Q_INVOKABLE void resetPassword(const QString &email, const QJSValue &callback);
    void resetPassword(const QString &email, std::function<void(bool, QString)> done);
    Q_INVOKABLE void continueAsGuest();
    Q_INVOKABLE void signOut();
    Q_INVOKABLE void syncNow();

    // Subtitle timing fixes shared by everyone ("the community"): one per
    // person for a subtitle on a given video file, read by all. videoKey
    // names the file (torrent hash and file, or the release file name),
    // subUrl the subtitle from the add-on.
    // fixes: callback({count, delay, speed}) with the median of all (count 0: none).
    Q_INVOKABLE void subtitleFixes(const QString &videoKey, const QString &subUrl, const QJSValue &callback);
    // share: callback({ok, error}); error: off, signin, network.
    Q_INVOKABLE void shareSubtitleFix(const QString &videoKey, const QString &subUrl, double delay, double speed,
                                      const QString &videoId, const QString &lang, const QJSValue &callback);

    // Intros marked by everyone for an episode (videoId): callback({count,
    // start, end}) with the median of all (count 0: none).
    Q_INVOKABLE void introMarks(const QString &videoId, const QJSValue &callback);
    // Ours, shared: callback({ok, error}); error: off, signin, network.
    Q_INVOKABLE void shareIntro(const QString &videoId, double start, double end, const QJSValue &callback);

    // For the other cloud parts (the arcade): who is signed in, where the
    // Firestore documents are, and a fresh token (empty when signed out).
    QString uid() const { return m_uid; }
    QString projectId() const { return m_project; }
    QString apiKey() const { return m_apiKey; }
    QString firestoreRoot() const;     // .../v1/projects/<p>/databases/(default)/documents
    void authorize(std::function<void(const QString &token)> done);

signals:
    void currentChanged();
    void syncChanged();
    void busyChanged();

private:
    enum Section { Addons, Library_, Prefs, SectionCount };
    static const char *sectionName(int s);

    QString introsUrl(const QString &videoId) const;
    void loadAccountFile();
    void saveAccountFile() const;
    void loadSyncFile();
    void saveSyncFile() const;
    void switchProfile(const QString &id);
    void markDirty(int section);
    void setBusy(bool b);
    void setSync(const QString &state);

    // Firebase plumbing.
    QString authUrl(const QString &method) const;
    QString tokenUrl() const;
    QString docUrl() const;
    QString fixesUrl(const QString &videoKey, const QString &subUrl) const;
    void post(const QString &url, const QJsonObject &body, std::function<void(int, QJsonObject)> done);
    void withToken(std::function<void(bool)> done);
    // Who votes on subtitle fixes: the signed-in account, or else this
    // device's own anonymous identity (Firebase anonymous sign-in), so a
    // fix is shared without anyone making an account. done(uid, token);
    // both empty when it cannot (no network, anonymous sign-in off).
    void withVoter(std::function<void(QString, QString)> done);
    QString voterUid() const { return m_uid.isEmpty() ? m_anonUid : m_uid; }
    void loadAnon();
    void saveAnon() const;
    void fetchDoc(std::function<void(int, QJsonObject)> done);
    void sync(std::function<void(bool)> done = nullptr);
    QJsonObject sectionValue(int s) const;
    void applySection(int s, const QJsonValue &v);
    static QString errorCode(const QJsonObject &reply);

    Settings *m_settings;
    Library *m_library;
    AddonManager *m_addons;
    QNetworkAccessManager *m_nam;
    QJSEngine *m_engine = nullptr;

    QString m_apiKey, m_project, m_emulator;
    // Signed-in account (empty uid: guest).
    QString m_uid, m_email, m_refreshToken, m_idToken;
    qint64 m_tokenExpiry = 0;
    bool m_guestChosen = false;
    // This device's anonymous identity (votes only; never the library).
    QString m_anonUid, m_anonRefresh, m_anonToken;
    qint64 m_anonExpiry = 0;

    qint64 m_ts[SectionCount] = {0, 0, 0};
    bool m_dirty[SectionCount] = {false, false, false};
    bool m_applying = false;          // changes coming from the cloud: not local edits
    bool m_syncing = false;
    bool m_again = false;             // something changed during a sync
    QString m_syncState;
    qint64 m_lastSync = 0;
    bool m_busy = false;
    QTimer m_pushTimer, m_pullTimer;
};
