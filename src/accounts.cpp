#include "accounts.h"
#include "playback.h"
#include "addonmanager.h"
#include "library.h"
#include "paths.h"
#include "settings.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QJSEngine>
#include <QJsonArray>
#include <QJsonDocument>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QUrlQuery>
#include <algorithm>
#include <cmath>
#include <memory>

static qint64 nowMs() { return QDateTime::currentMSecsSinceEpoch(); }
static QString accountFile() { return Paths::dataDir() + QStringLiteral("/account.json"); }
static QString anonFile() { return Paths::dataDir() + QStringLiteral("/voter.json"); }
static QString syncFile() { return Paths::profileDir() + QStringLiteral("/sync.json"); }

const char *Accounts::sectionName(int s)
{
    switch (s) {
    case Addons: return "addons";
    case Library_: return "library";
    default: return "settings";
    }
}

// ---------------------------------------------------------------- setup

void Accounts::selectProfileAtStartup()
{
    QFile f(accountFile());
    if (!f.open(QIODevice::ReadOnly))
        return;
    const QString uid = QJsonDocument::fromJson(f.readAll())["uid"].toString();
    if (!uid.isEmpty())
        Paths::activeProfile() = QStringLiteral("u_") + uid;
}

Accounts::Accounts(Settings *settings, Library *library, AddonManager *addons, QNetworkAccessManager *nam,
                   QObject *parent)
    : QObject(parent), m_settings(settings), m_library(library), m_addons(addons), m_nam(nam)
{
    // The project: /etc/privatv/cloud.json (set on the box) or the one
    // built in (config/cloud.json); the environment wins, for tests.
    for (const QString &path : {QStringLiteral("/etc/privatv/cloud.json"), QStringLiteral(":/PrivaTV/config/cloud.json")}) {
        QFile f(path);
        if (!f.open(QIODevice::ReadOnly))
            continue;
        const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
        if (o["firebaseApiKey"].toString().isEmpty())
            continue;
        m_apiKey = o["firebaseApiKey"].toString();
        m_project = o["firebaseProjectId"].toString();
        break;
    }
    if (qEnvironmentVariableIsSet("PRIVATV_FIREBASE_API_KEY"))
        m_apiKey = qEnvironmentVariable("PRIVATV_FIREBASE_API_KEY");
    if (qEnvironmentVariableIsSet("PRIVATV_FIREBASE_PROJECT"))
        m_project = qEnvironmentVariable("PRIVATV_FIREBASE_PROJECT");
    m_emulator = qEnvironmentVariable("PRIVATV_FIREBASE_EMULATOR");   // tests: host of the emulators

    loadAccountFile();
    loadSyncFile();

    // Local changes: send them a moment later (several edits, one upload).
    m_pushTimer.setSingleShot(true);
    connect(&m_pushTimer, &QTimer::timeout, this, [this] {
        if (Playback::isActive()) return;    // sent when the film ends
        sync();
    });
    connect(m_library, &Library::changed, this, [this] { markDirty(Library_); });
    connect(m_addons, &AddonManager::addonsChanged, this, [this] { markDirty(Addons); });
    connect(m_settings, &Settings::valueChanged, this, [this](const QString &key) {
        if (!Settings::isDeviceKey(key))
            markDirty(Prefs);
    });

    // Changes made on other devices. Every look is a Firestore read, so not
    // too often (the free plan has 50 000 a day for everyone): changes made
    // here go up a few seconds after they are made, and a sync also runs at
    // start and after each film.
    m_pullTimer.setInterval(15 * 60 * 1000);
    connect(&m_pullTimer, &QTimer::timeout, this, [this] { if (!Playback::isActive()) sync(); });
    // The film is over: catch up (changes made meanwhile, here or elsewhere).
    connect(Playback::instance(), &Playback::activeChanged, this, [this] {
        if (!Playback::isActive() && !m_uid.isEmpty())
            m_pushTimer.start(4000);
    });
    m_pullTimer.start();
    if (!m_uid.isEmpty())
        QTimer::singleShot(2000, this, [this] { sync(); });
}

bool Accounts::loginAvailable() const
{
    return !m_apiKey.isEmpty() && !m_project.isEmpty();
}

bool Accounts::welcome() const
{
    return m_uid.isEmpty() && !m_guestChosen;
}

QVariantMap Accounts::current() const
{
    if (m_uid.isEmpty())
        return {{"id", "local"}, {"name", ""}, {"email", ""}, {"provider", "local"}, {"signedIn", false}};
    return {{"id", m_uid}, {"name", m_email}, {"email", m_email}, {"provider", "jimmy"}, {"signedIn", true}};
}

void Accounts::loadAccountFile()
{
    QFile f(accountFile());
    if (!f.open(QIODevice::ReadOnly))
        return;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    m_uid = o["uid"].toString();
    m_email = o["email"].toString();
    m_refreshToken = o["refreshToken"].toString();
    m_guestChosen = o["welcomeDone"].toBool();
}

void Accounts::loadAnon()
{
    if (!m_anonUid.isEmpty())
        return;
    QFile f(anonFile());
    if (!f.open(QIODevice::ReadOnly))
        return;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    m_anonUid = o["uid"].toString();
    m_anonRefresh = o["refreshToken"].toString();
}

void Accounts::saveAnon() const
{
    QFile f(anonFile());
    if (!f.open(QIODevice::WriteOnly))
        return;
    f.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);
    f.write(QJsonDocument(QJsonObject{{"uid", m_anonUid}, {"refreshToken", m_anonRefresh}}).toJson(QJsonDocument::Compact));
}

void Accounts::withVoter(std::function<void(QString, QString)> done)
{
    if (!m_uid.isEmpty()) {
        withToken([this, done](bool ok) { done(ok ? m_uid : QString(), ok ? m_idToken : QString()); });
        return;
    }
    loadAnon();
    if (!m_anonToken.isEmpty() && nowMs() < m_anonExpiry) {
        done(m_anonUid, m_anonToken);
        return;
    }
    auto took = [this, done](const QString &uid, const QString &token, const QString &refresh, qint64 secs) {
        m_anonUid = uid;
        m_anonToken = token;
        m_anonRefresh = refresh;
        m_anonExpiry = nowMs() + (secs - 120) * 1000;
        saveAnon();
        done(m_anonUid, m_anonToken);
    };
    // A new anonymous identity (once per device).
    auto signUp = [this, took, done] {
        post(authUrl(QStringLiteral("signUp")), {{"returnSecureToken", true}},
             [took, done](int status, const QJsonObject &o) {
            if (status != 200) {
                qWarning("Accounts: anonymous sign-in failed (%d) %s", status,
                         qPrintable(o["error"].toObject()["message"].toString()));
                done(QString(), QString());
                return;
            }
            took(o["localId"].toString(), o["idToken"].toString(), o["refreshToken"].toString(),
                 o["expiresIn"].toString().toLongLong());
        });
    };
    if (m_anonRefresh.isEmpty()) {
        signUp();
        return;
    }
    post(tokenUrl(), {{"grant_type", "refresh_token"}, {"refresh_token", m_anonRefresh}},
         [this, took, signUp](int status, const QJsonObject &o) {
        if (status != 200) {
            // The identity was removed: make a new one.
            m_anonUid.clear(); m_anonRefresh.clear();
            signUp();
            return;
        }
        took(o["user_id"].toString().isEmpty() ? m_anonUid : o["user_id"].toString(),
             o["id_token"].toString(), o["refresh_token"].toString(), o["expires_in"].toString().toLongLong());
    });
}

void Accounts::saveAccountFile() const
{
    QFile f(accountFile());
    if (!f.open(QIODevice::WriteOnly))
        return;
    f.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);   // holds the session
    f.write(QJsonDocument(QJsonObject{{"uid", m_uid}, {"email", m_email}, {"refreshToken", m_refreshToken},
                                      {"welcomeDone", m_guestChosen}})
                .toJson(QJsonDocument::Compact));
}

void Accounts::loadSyncFile()
{
    for (int s = 0; s < SectionCount; ++s) {
        m_ts[s] = 0;
        m_dirty[s] = false;
    }
    if (m_uid.isEmpty())
        return;
    QFile f(syncFile());
    if (!f.open(QIODevice::ReadOnly))
        return;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    m_lastSync = qint64(o["last"].toDouble());
    for (int s = 0; s < SectionCount; ++s) {
        m_ts[s] = qint64(o["ts"][sectionName(s)].toDouble());
        m_dirty[s] = o["dirty"][sectionName(s)].toBool();
    }
}

void Accounts::saveSyncFile() const
{
    if (m_uid.isEmpty())
        return;
    QJsonObject ts, dirty;
    for (int s = 0; s < SectionCount; ++s) {
        ts[sectionName(s)] = double(m_ts[s]);
        dirty[sectionName(s)] = m_dirty[s];
    }
    QFile f(syncFile());
    if (f.open(QIODevice::WriteOnly))
        f.write(QJsonDocument(QJsonObject{{"ts", ts}, {"dirty", dirty}, {"last", double(m_lastSync)}})
                    .toJson(QJsonDocument::Compact));
}

void Accounts::switchProfile(const QString &id)
{
    m_applying = true;
    Paths::activeProfile() = id;
    m_settings->reloadProfile();
    m_addons->reload();
    m_library->reload();
    m_applying = false;
    loadSyncFile();
}

void Accounts::markDirty(int section)
{
    if (m_applying || m_uid.isEmpty())
        return;
    m_dirty[section] = true;
    m_ts[section] = nowMs();
    saveSyncFile();
    if (m_syncing)
        m_again = true;
    else
        m_pushTimer.start(3000);
}

void Accounts::setBusy(bool b)
{
    if (m_busy == b)
        return;
    m_busy = b;
    emit busyChanged();
}

void Accounts::setSync(const QString &state)
{
    m_syncState = state;
    emit syncChanged();
}

// ---------------------------------------------------------------- Firebase

QString Accounts::authUrl(const QString &method) const
{
    const QString base = m_emulator.isEmpty() ? QStringLiteral("https://identitytoolkit.googleapis.com")
                                              : QStringLiteral("http://%1:9099/identitytoolkit.googleapis.com").arg(m_emulator);
    return base + QStringLiteral("/v1/accounts:") + method + QStringLiteral("?key=") + m_apiKey;
}

QString Accounts::tokenUrl() const
{
    const QString base = m_emulator.isEmpty() ? QStringLiteral("https://securetoken.googleapis.com")
                                              : QStringLiteral("http://%1:9099/securetoken.googleapis.com").arg(m_emulator);
    return base + QStringLiteral("/v1/token?key=") + m_apiKey;
}

QString Accounts::docUrl() const
{
    const QString base = m_emulator.isEmpty() ? QStringLiteral("https://firestore.googleapis.com/v1")
                                              : QStringLiteral("http://%1:8085/v1").arg(m_emulator);
    return base + QStringLiteral("/projects/") + m_project + QStringLiteral("/databases/(default)/documents/users/") + m_uid;
}

QString Accounts::firestoreRoot() const
{
    const QString base = m_emulator.isEmpty() ? QStringLiteral("https://firestore.googleapis.com/v1")
                                              : QStringLiteral("http://%1:8085/v1").arg(m_emulator);
    return base + QStringLiteral("/projects/") + m_project + QStringLiteral("/databases/(default)/documents");
}

void Accounts::authorize(std::function<void(const QString &)> done)
{
    if (m_uid.isEmpty() || !loginAvailable()) {
        done(QString());
        return;
    }
    withToken([this, done](bool ok) { done(ok ? m_idToken : QString()); });
}

static int statusOf(QNetworkReply *r)
{
    return r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();   // 0: no connection
}

void Accounts::post(const QString &url, const QJsonObject &body, std::function<void(int, QJsonObject)> done)
{
    QNetworkRequest req{QUrl(url)};
    req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    req.setTransferTimeout(20000);
    QNetworkReply *r = m_nam->post(req, QJsonDocument(body).toJson(QJsonDocument::Compact));
    connect(r, &QNetworkReply::finished, this, [r, done] {
        r->deleteLater();
        done(statusOf(r), QJsonDocument::fromJson(r->readAll()).object());
    });
}

QString Accounts::errorCode(const QJsonObject &reply)
{
    const QString m = reply["error"].toObject()["message"].toString();
    if (m.isEmpty()) return QStringLiteral("network");
    if (m.startsWith(QLatin1String("EMAIL_EXISTS"))) return QStringLiteral("exists");
    if (m.startsWith(QLatin1String("WEAK_PASSWORD")) || m.startsWith(QLatin1String("MISSING_PASSWORD")))
        return QStringLiteral("weak");
    if (m.startsWith(QLatin1String("INVALID_EMAIL")) || m.startsWith(QLatin1String("MISSING_EMAIL")))
        return QStringLiteral("email");
    if (m.startsWith(QLatin1String("TOO_MANY_ATTEMPTS"))) return QStringLiteral("many");
    if (m.startsWith(QLatin1String("EMAIL_NOT_FOUND")) || m.startsWith(QLatin1String("INVALID_PASSWORD"))
        || m.startsWith(QLatin1String("INVALID_LOGIN_CREDENTIALS")) || m.startsWith(QLatin1String("USER_DISABLED")))
        return QStringLiteral("wrong");
    return QStringLiteral("unknown");
}

void Accounts::withToken(std::function<void(bool)> done)
{
    if (!m_idToken.isEmpty() && nowMs() < m_tokenExpiry) {
        done(true);
        return;
    }
    post(tokenUrl(), {{"grant_type", "refresh_token"}, {"refresh_token", m_refreshToken}},
         [this, done](int status, const QJsonObject &o) {
        if (status != 200) {
            // 400: the session ended (password changed, account removed).
            if (status == 400)
                m_syncState = QStringLiteral("expired");
            done(false);
            return;
        }
        m_idToken = o["id_token"].toString();
        m_refreshToken = o["refresh_token"].toString();
        m_tokenExpiry = nowMs() + (o["expires_in"].toString().toLongLong() - 120) * 1000;
        saveAccountFile();
        done(true);
    });
}

void Accounts::fetchDoc(std::function<void(int, QJsonObject)> done)
{
    withToken([this, done](bool ok) {
        if (!ok) {
            done(-1, {});
            return;
        }
        QNetworkRequest req{QUrl(docUrl())};
        req.setRawHeader("Authorization", "Bearer " + m_idToken.toUtf8());
        req.setTransferTimeout(20000);
        QNetworkReply *r = m_nam->get(req);
        connect(r, &QNetworkReply::finished, this, [r, done] {
            r->deleteLater();
            done(statusOf(r), QJsonDocument::fromJson(r->readAll()).object());
        });
    });
}

QJsonObject Accounts::sectionValue(int s) const
{
    switch (s) {
    case Addons: return QJsonObject{{"list", m_addons->exportList()}};
    case Library_: return QJsonObject::fromVariantMap(m_library->data());
    default: return QJsonObject::fromVariantMap(m_settings->profileValues());
    }
}

void Accounts::applySection(int s, const QJsonValue &v)
{
    const QJsonObject o = v.toObject();
    switch (s) {
    case Addons: m_addons->importList(o["list"].toArray()); break;
    case Library_: m_library->setData(o.toVariantMap()); break;
    default: m_settings->applyProfileValues(o.toVariantMap()); break;
    }
}

// Newer sections from the cloud come in; sections changed here go up.
// Each section (add-ons, library, preferences) is kept whole: the most
// recent change wins.
void Accounts::sync(std::function<void(bool)> done)
{
    if (m_uid.isEmpty() || !loginAvailable()) {
        if (done) done(false);
        return;
    }
    if (m_syncing) {
        m_again = true;
        if (done) QTimer::singleShot(0, this, [done] { done(false); });
        return;
    }
    m_syncing = true;
    m_pushTimer.stop();
    setSync(QStringLiteral("syncing"));
    auto finish = [this, done](bool ok) {
        m_syncing = false;
        if (ok) {
            m_lastSync = nowMs();
            saveSyncFile();
        }
        setSync(ok ? QStringLiteral("ok") : (m_syncState == QLatin1String("expired") ? m_syncState : QStringLiteral("error")));
        if (m_again) {
            m_again = false;
            m_pushTimer.start(1000);
        }
        if (done) done(ok);
    };

    fetchDoc([this, finish](int status, const QJsonObject &doc) {
        if (status != 200 && status != 404) {
            finish(false);
            return;
        }
        const QJsonObject fields = doc["fields"].toObject();
        m_applying = true;
        for (int s = 0; s < SectionCount; ++s) {
            const QString name = QLatin1String(sectionName(s));
            const qint64 cloudTs = fields[name + "Ts"].toObject()["integerValue"].toString().toLongLong();
            if (!m_dirty[s] && cloudTs > m_ts[s] && fields.contains(name)) {
                applySection(s, QJsonDocument::fromJson(fields[name].toObject()["stringValue"].toString().toUtf8()).object());
                m_ts[s] = cloudTs;
            }
        }
        m_applying = false;

        QJsonObject out;
        QStringList mask;
        auto pushed = std::make_shared<QHash<int, qint64>>();
        for (int s = 0; s < SectionCount; ++s) {
            const QString name = QLatin1String(sectionName(s));
            const bool missing = !fields.contains(name);
            if (!m_dirty[s] && !missing)
                continue;
            if (m_ts[s] == 0)
                m_ts[s] = nowMs();
            out[name] = QJsonObject{{"stringValue", QString::fromUtf8(QJsonDocument(sectionValue(s)).toJson(QJsonDocument::Compact))}};
            out[name + "Ts"] = QJsonObject{{"integerValue", QString::number(m_ts[s])}};
            mask << name << name + "Ts";
            pushed->insert(s, m_ts[s]);
        }
        if (mask.isEmpty()) {
            finish(true);
            return;
        }
        out["email"] = QJsonObject{{"stringValue", m_email}};
        mask << QStringLiteral("email");

        QUrl url(docUrl());
        QString q;
        for (const QString &f : mask)
            q += (q.isEmpty() ? "" : "&") + QStringLiteral("updateMask.fieldPaths=") + f;
        url.setQuery(q);
        QNetworkRequest req(url);
        req.setRawHeader("Authorization", "Bearer " + m_idToken.toUtf8());
        req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
        req.setTransferTimeout(30000);
        QNetworkReply *r = m_nam->sendCustomRequest(req, "PATCH",
                                                    QJsonDocument(QJsonObject{{"fields", out}}).toJson(QJsonDocument::Compact));
        connect(r, &QNetworkReply::finished, this, [this, r, pushed, finish] {
            r->deleteLater();
            const int st = statusOf(r);
            if (st != 200) {
                qWarning("Accounts: upload failed (%d) %s", st, r->readAll().left(300).constData());
                finish(false);
                return;
            }
            // Only what did not change again while uploading.
            for (auto it = pushed->begin(); it != pushed->end(); ++it)
                if (m_ts[it.key()] == it.value())
                    m_dirty[it.key()] = false;
            finish(true);
        });
    });
}

void Accounts::syncNow()
{
    sync();
}

// ---------------------------------------------------------------- sign in / out

void Accounts::signIn(const QString &email, const QString &password, bool create, const QJSValue &callback)
{
    QJSValue cb = callback;
    signIn(email, password, create, std::function<void(bool, QString)>([this, cb](bool ok, const QString &error) mutable {
        if (cb.isCallable() && m_engine)
            cb.call({m_engine->toScriptValue(QVariantMap{{"ok", ok}, {"error", error}})});
    }));
}

void Accounts::signIn(const QString &email, const QString &password, bool create, std::function<void(bool, QString)> done)
{
    if (!loginAvailable()) {
        done(false, QStringLiteral("off"));
        return;
    }
    if (m_busy) {
        done(false, QStringLiteral("unknown"));
        return;
    }
    setBusy(true);
    post(authUrl(create ? QStringLiteral("signUp") : QStringLiteral("signInWithPassword")),
         {{"email", email.trimmed()}, {"password", password}, {"returnSecureToken", true}},
         [this, done](int status, const QJsonObject &o) {
        if (status != 200) {
            setBusy(false);
            done(false, status == 0 ? QStringLiteral("network") : errorCode(o));
            return;
        }
        m_uid = o["localId"].toString();
        m_email = o["email"].toString();
        m_refreshToken = o["refreshToken"].toString();
        m_idToken = o["idToken"].toString();
        m_tokenExpiry = nowMs() + (o["expiresIn"].toString().toLongLong() - 120) * 1000;
        m_guestChosen = true;
        saveAccountFile();

        const QString pid = QStringLiteral("u_") + m_uid;
        const bool fresh = !QFile::exists(Paths::profileDir(pid) + QStringLiteral("/sync.json"));
        fetchDoc([this, done, pid, fresh](int st, const QJsonObject &doc) {
            const bool cloudEmpty = st == 404 || (st == 200 && doc["fields"].toObject().isEmpty());
            // A new account starts with what the guest had on this device.
            if (fresh && cloudEmpty) {
                for (const char *f : {"addons.json", "library.json", "settings.ini"}) {
                    const QString to = Paths::profileDir(pid) + "/" + f;
                    QFile::remove(to);
                    QFile::copy(Paths::profileDir(QStringLiteral("local")) + "/" + f, to);
                }
            }
            switchProfile(pid);
            emit currentChanged();
            sync([this, done](bool) {
                setBusy(false);
                done(true, QString());
            });
        });
    });
}

void Accounts::resetPassword(const QString &email, const QJSValue &callback)
{
    QJSValue cb = callback;
    resetPassword(email, std::function<void(bool, QString)>([this, cb](bool ok, const QString &error) mutable {
        if (cb.isCallable() && m_engine)
            cb.call({m_engine->toScriptValue(QVariantMap{{"ok", ok}, {"error", error}})});
    }));
}

void Accounts::resetPassword(const QString &email, std::function<void(bool, QString)> done)
{
    if (!loginAvailable()) {
        done(false, QStringLiteral("off"));
        return;
    }
    post(authUrl(QStringLiteral("sendOobCode")), {{"requestType", "PASSWORD_RESET"}, {"email", email.trimmed()}},
         [done](int status, const QJsonObject &o) {
        done(status == 200, status == 200 ? QString() : status == 0 ? QStringLiteral("network") : errorCode(o));
    });
}

void Accounts::continueAsGuest()
{
    m_guestChosen = true;
    saveAccountFile();
    emit currentChanged();
}

void Accounts::signOut()
{
    if (m_uid.isEmpty() || m_busy)
        return;
    setBusy(true);
    auto done = std::make_shared<bool>(false);
    auto finish = [this, done] {
        if (*done)
            return;
        *done = true;
        const QString old = QStringLiteral("u_") + m_uid;
        m_uid.clear();
        m_email.clear();
        m_refreshToken.clear();
        m_idToken.clear();
        m_tokenExpiry = 0;
        saveAccountFile();
        // Back to the guest's own data; nothing of the account stays here.
        switchProfile(QStringLiteral("local"));
        QDir(Paths::profileDir(old)).removeRecursively();
        m_lastSync = 0;
        setSync(QString());
        setBusy(false);
        emit currentChanged();
    };
    // Send what is still waiting first (but never hang on it).
    bool pending = false;
    for (int s = 0; s < SectionCount; ++s)
        pending = pending || m_dirty[s];
    if (pending) {
        sync([finish](bool) { finish(); });
        QTimer::singleShot(10000, this, finish);
    } else {
        finish();
    }
}

// ------------------------------------------------------------ subtitle fixes

QString Accounts::fixesUrl(const QString &videoKey, const QString &subUrl) const
{
    const QByteArray id = QCryptographicHash::hash((videoKey.toLower() + QLatin1Char('|') + subUrl).toUtf8(),
                                                   QCryptographicHash::Sha1).toHex();
    const QString base = m_emulator.isEmpty() ? QStringLiteral("https://firestore.googleapis.com/v1")
                                              : QStringLiteral("http://%1:8085/v1").arg(m_emulator);
    return base + QStringLiteral("/projects/") + m_project + QStringLiteral("/databases/(default)/documents/subfixes/")
           + QString::fromLatin1(id) + QStringLiteral("/votes");
}

static double numberOf(const QJsonObject &field)
{
    if (field.contains("doubleValue")) return field["doubleValue"].toDouble();
    return field["integerValue"].toString().toDouble();
}

void Accounts::subtitleFixes(const QString &videoKey, const QString &subUrl, const QJSValue &callback)
{
    QJSValue cb = callback;
    // {count, delay, speed, agree (0-100: how many are within half a
    // second of the delay given), mine (bool), myDelay, mySpeed}.
    auto reply = [this, cb](QVariantMap m) mutable {
        if (cb.isCallable() && m_engine)
            cb.call({m_engine->toScriptValue(m)});
    };
    const QVariantMap none{{"count", 0}, {"delay", 0.0}, {"speed", 1.0}, {"agree", 0}, {"mine", false}};
    if (!loginAvailable() || videoKey.isEmpty() || subUrl.isEmpty()) {
        reply(none);
        return;
    }
    loadAnon();
    const QString me = voterUid();
    QUrl url(fixesUrl(videoKey, subUrl));
    QUrlQuery q;
    q.addQueryItem(QStringLiteral("pageSize"), QStringLiteral("100"));
    if (!m_apiKey.isEmpty())
        q.addQueryItem(QStringLiteral("key"), m_apiKey);
    url.setQuery(q);
    QNetworkRequest req(url);
    req.setTransferTimeout(10000);
    QNetworkReply *r = m_nam->get(req);
    connect(r, &QNetworkReply::finished, this, [r, reply, none, me]() mutable {
        r->deleteLater();
        QVector<double> delays, speeds;
        QVariantMap mine;
        for (const QJsonValue &v : QJsonDocument::fromJson(r->readAll()).object()["documents"].toArray()) {
            const QJsonObject f = v.toObject()["fields"].toObject();
            if (!me.isEmpty() && v.toObject()["name"].toString().endsWith(QLatin1Char('/') + me)) {
                mine["mine"] = true;
                mine["myDelay"] = numberOf(f["delay"].toObject());
                const double ms = numberOf(f["speed"].toObject());
                mine["mySpeed"] = ms > 0 ? ms : 1.0;
            }
            delays << numberOf(f["delay"].toObject());
            const double sp = numberOf(f["speed"].toObject());
            speeds << (sp > 0 ? sp : 1.0);
        }
        if (delays.isEmpty()) {
            QVariantMap m = none;
            m.insert(mine);
            reply(m);
            return;
        }
        // The middle value: one wrong fix does not spoil it for everyone.
        auto median = [](QVector<double> v) {
            std::sort(v.begin(), v.end());
            const int n = v.size();
            return n % 2 ? v[n / 2] : (v[n / 2 - 1] + v[n / 2]) / 2;
        };
        const double d = median(delays), sp = median(speeds);
        // Agreement: the share of votes that give (nearly) the same timing.
        int agree = 0;
        for (int i = 0; i < delays.size(); ++i)
            if (std::abs(delays[i] - d) <= 0.5 && std::abs(speeds[i] - sp) < 0.002)
                ++agree;
        QVariantMap m{{"count", int(delays.size())}, {"delay", d}, {"speed", sp},
                      {"agree", int(std::lround(100.0 * agree / delays.size()))}, {"mine", false}};
        m.insert(mine);
        reply(m);
    });
}

void Accounts::shareSubtitleFix(const QString &videoKey, const QString &subUrl, double delay, double speed,
                                const QString &videoId, const QString &lang, const QJSValue &callback)
{
    QJSValue cb = callback;
    auto reply = [this, cb](bool ok, const QString &error) mutable {
        if (cb.isCallable() && m_engine)
            cb.call({m_engine->toScriptValue(QVariantMap{{"ok", ok}, {"error", error}})});
    };
    if (!loginAvailable() || videoKey.isEmpty() || subUrl.isEmpty()) {
        reply(false, QStringLiteral("off"));
        return;
    }
    if (std::abs(delay) > 600 || speed < 0.8 || speed > 1.25) {
        reply(false, QStringLiteral("off"));
        return;
    }
    withVoter([this, videoKey, subUrl, delay, speed, videoId, lang, reply](QString uid, QString token) mutable {
        if (uid.isEmpty()) {
            reply(false, QStringLiteral("network"));
            return;
        }
        const QJsonObject fields{
            {"delay", QJsonObject{{"doubleValue", delay}}},
            {"speed", QJsonObject{{"doubleValue", speed}}},
            {"at", QJsonObject{{"integerValue", QString::number(nowMs())}}},
            {"videoId", QJsonObject{{"stringValue", videoId.left(120)}}},
            {"lang", QJsonObject{{"stringValue", lang.left(12)}}}};
        QNetworkRequest req{QUrl(fixesUrl(videoKey, subUrl) + QLatin1Char('/') + uid)};
        req.setRawHeader("Authorization", "Bearer " + token.toUtf8());
        req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
        req.setTransferTimeout(15000);
        QNetworkReply *r = m_nam->sendCustomRequest(req, "PATCH",
                                                    QJsonDocument(QJsonObject{{"fields", fields}}).toJson(QJsonDocument::Compact));
        connect(r, &QNetworkReply::finished, this, [r, reply]() mutable {
            r->deleteLater();
            const int st = statusOf(r);
            if (st != 200)
                qWarning("Accounts: sharing a subtitle fix failed (%d) %s", st, r->readAll().left(300).constData());
            reply(st == 200, st == 200 ? QString() : QStringLiteral("network"));
        });
    });
}

// ------------------------------------------------------------ intros

QString Accounts::introsUrl(const QString &videoId) const
{
    const QByteArray id = QCryptographicHash::hash(videoId.toLower().toUtf8(), QCryptographicHash::Sha1).toHex();
    const QString base = m_emulator.isEmpty() ? QStringLiteral("https://firestore.googleapis.com/v1")
                                              : QStringLiteral("http://%1:8085/v1").arg(m_emulator);
    return base + QStringLiteral("/projects/") + m_project + QStringLiteral("/databases/(default)/documents/intros/")
           + QString::fromLatin1(id) + QStringLiteral("/votes");
}

void Accounts::introMarks(const QString &videoId, const QJSValue &callback)
{
    QJSValue cb = callback;
    auto reply = [this, cb](int count, double start, double end) mutable {
        if (cb.isCallable() && m_engine)
            cb.call({m_engine->toScriptValue(QVariantMap{{"count", count}, {"start", start}, {"end", end}})});
    };
    if (!loginAvailable() || videoId.isEmpty()) {
        reply(0, 0, 0);
        return;
    }
    QUrl url(introsUrl(videoId));
    QUrlQuery q;
    q.addQueryItem(QStringLiteral("pageSize"), QStringLiteral("100"));
    if (!m_apiKey.isEmpty())
        q.addQueryItem(QStringLiteral("key"), m_apiKey);
    url.setQuery(q);
    QNetworkRequest req(url);
    req.setTransferTimeout(10000);
    QNetworkReply *r = m_nam->get(req);
    connect(r, &QNetworkReply::finished, this, [r, reply]() mutable {
        r->deleteLater();
        QVector<double> starts, ends;
        for (const QJsonValue &v : QJsonDocument::fromJson(r->readAll()).object()["documents"].toArray()) {
            const QJsonObject f = v.toObject()["fields"].toObject();
            const double a = numberOf(f["start"].toObject()), b = numberOf(f["end"].toObject());
            if (b > a) {
                starts << a;
                ends << b;
            }
        }
        if (starts.isEmpty()) {
            reply(0, 0, 0);
            return;
        }
        auto median = [](QVector<double> v) {
            std::sort(v.begin(), v.end());
            const int n = v.size();
            return n % 2 ? v[n / 2] : (v[n / 2 - 1] + v[n / 2]) / 2;
        };
        reply(starts.size(), median(starts), median(ends));
    });
}

void Accounts::shareIntro(const QString &videoId, double start, double end, const QJSValue &callback)
{
    QJSValue cb = callback;
    auto reply = [this, cb](bool ok, const QString &error) mutable {
        if (cb.isCallable() && m_engine)
            cb.call({m_engine->toScriptValue(QVariantMap{{"ok", ok}, {"error", error}})});
    };
    if (!loginAvailable() || videoId.isEmpty() || start < 0 || end - start < 5 || end - start > 300 || start > 1800) {
        reply(false, QStringLiteral("off"));
        return;
    }
    if (m_uid.isEmpty()) {
        reply(false, QStringLiteral("signin"));
        return;
    }
    withToken([this, videoId, start, end, reply](bool ok) mutable {
        if (!ok) {
            reply(false, QStringLiteral("network"));
            return;
        }
        const QJsonObject fields{
            {"start", QJsonObject{{"doubleValue", start}}},
            {"end", QJsonObject{{"doubleValue", end}}},
            {"at", QJsonObject{{"integerValue", QString::number(nowMs())}}},
            {"videoId", QJsonObject{{"stringValue", videoId.left(120)}}}};
        QNetworkRequest req{QUrl(introsUrl(videoId) + QLatin1Char('/') + m_uid)};
        req.setRawHeader("Authorization", "Bearer " + m_idToken.toUtf8());
        req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
        req.setTransferTimeout(15000);
        QNetworkReply *r = m_nam->sendCustomRequest(req, "PATCH",
                                                    QJsonDocument(QJsonObject{{"fields", fields}}).toJson(QJsonDocument::Compact));
        connect(r, &QNetworkReply::finished, this, [r, reply]() mutable {
            r->deleteLater();
            const int st = statusOf(r);
            if (st != 200)
                qWarning("Accounts: sharing an intro failed (%d) %s", st, r->readAll().left(300).constData());
            reply(st == 200, st == 200 ? QString() : QStringLiteral("network"));
        });
    });
}
