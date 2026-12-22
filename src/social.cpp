#include "social.h"
#include "accounts.h"
#include "addonshare.h"
#include "paths.h"
#include "settings.h"

#include <QUrl>
#include <QCoreApplication>
#include <QDateTime>
#include <QEvent>
#include <QFile>
#include <QGuiApplication>
#include <QJSEngine>
#include <QJsonArray>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QPointer>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QUrlQuery>
#include <algorithm>

#ifdef Q_OS_ANDROID
#include <QJniEnvironment>
#include <QJniObject>
#include <QtCore/qcoreapplication_platform.h>
#endif

// Invite codes: no 0/O, 1/I/L, so they can be read aloud and typed on a remote.
static const char kCodeChars[] = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
static const char kIdChars[] = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
static const int kCodeLen = 8;
static const int kMaxGroup = 8;          // the rules check at most 8 people
static const int kIdleMs = 20 * 60 * 1000;

static qint64 nowMs() { return QDateTime::currentMSecsSinceEpoch(); }
static QJsonObject serverTime() { return {{"fieldPath", "at"}, {"setToServerValue", "REQUEST_TIME"}}; }

#ifdef Q_OS_ANDROID
static QPointer<Social> g_social;
static const char *kHelper = "pt/jimmy/tv/JimmyAndroid";

// Called by JimmyAndroid when the camera read a QR (or gave up).
static void jniScanned(JNIEnv *, jclass, jstring text)
{
    const QString t = QJniObject(text).toString();
    if (g_social)
        QMetaObject::invokeMethod(g_social, "handleScan", Qt::QueuedConnection, Q_ARG(QString, t));
}
#endif

Social::Social(Settings *settings, Accounts *accounts, QNetworkAccessManager *nam, QObject *parent)
    : QObject(parent), m_settings(settings), m_accounts(accounts), m_nam(nam)
{
    m_lastInput = nowMs();
    loadSeen();
    m_slow.setInterval(2 * 60 * 1000);
    connect(&m_slow, &QTimer::timeout, this, [this] {
        if (nowMs() - m_lastInput < kIdleMs)
            refresh();
    });
    m_slow.start();
    m_fast.setInterval(5000);
    connect(&m_fast, &QTimer::timeout, this, [this] {
        if (!m_open.isEmpty() && nowMs() - m_lastInput < kIdleMs)
            loadMessages();
    });
    connect(m_accounts, &Accounts::currentChanged, this, [this] {
        reset();
        emit accountChanged();
        QTimer::singleShot(2000, this, &Social::refresh);
    });
    connect(m_settings, &Settings::valueChanged, this, [this](const QString &key, const QVariant &) {
        if (key == QLatin1String("socialName"))
            emit meChanged();
    });
    qApp->installEventFilter(this);
    QTimer::singleShot(6000, this, &Social::refresh);

#ifdef Q_OS_ANDROID
    g_social = this;
    static const JNINativeMethod methods[] = {
        {"scanned", "(Ljava/lang/String;)V", reinterpret_cast<void *>(jniScanned)}};
    QJniEnvironment env;
    env.registerNativeMethods(kHelper, methods, 1);
    // A jimmytv://amigo/<code> link that opened (or came back to) the app.
    auto takeLink = [this] {
        const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
        const QString link = QJniObject::callStaticObjectMethod(kHelper, "takeLink",
                                                                "(Landroid/content/Context;)Ljava/lang/String;",
                                                                ctx.object()).toString();
        if (!link.isEmpty())
            handleLink(link);
    };
    QTimer::singleShot(1500, this, takeLink);
    connect(qApp, &QGuiApplication::applicationStateChanged, this, [takeLink](Qt::ApplicationState s) {
        if (s == Qt::ApplicationActive)
            takeLink();
    });
#endif
}

bool Social::eventFilter(QObject *watched, QEvent *event)
{
    switch (event->type()) {
    case QEvent::KeyPress:
    case QEvent::TouchBegin:
    case QEvent::MouseButtonPress: {
        const qint64 now = nowMs();
        const bool wasIdle = now - m_lastInput >= kIdleMs;
        m_lastInput = now;
        if (wasIdle)   // back after a while: catch up now, not in two minutes
            QTimer::singleShot(0, this, &Social::refresh);
        break;
    }
    default:
        break;
    }
    return QObject::eventFilter(watched, event);
}

// ------------------------------------------------------------ who

bool Social::cloud() const { return m_accounts->loginAvailable(); }

bool Social::available() const { return cloud() && !m_accounts->uid().isEmpty(); }

QString Social::uid() const { return m_accounts->uid(); }

QString Social::myName() const
{
    QString n = m_settings->value("socialName").toString().simplified();
    if (n.isEmpty())
        n = m_accounts->current().value("email").toString().section(QLatin1Char('@'), 0, 0);
    if (n.isEmpty())
        n = QStringLiteral("Jimmy");
    return n.left(40);
}

QString Social::inviteLink() const
{
    return m_code.isEmpty() ? QString() : QStringLiteral("jimmytv://amigo/") + m_code;
}

bool Social::canScan() const
{
#ifdef Q_OS_ANDROID
    const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
    return QJniObject::callStaticMethod<jboolean>(kHelper, "canScan", "(Landroid/content/Context;)Z", ctx.object());
#else
    return false;
#endif
}

void Social::reset()
{
    m_code.clear();
    m_meLoaded = false;
    m_friends.clear();
    m_chats.clear();
    m_recs.clear();
    m_requests.clear();
    m_blocked.clear();
    m_dismissed.clear();
    m_messages.clear();
    m_open.clear();
    m_lastAt.clear();
    m_chatsKnown = false;
    m_recsKnown = false;
    m_msgCursor.clear();
    m_recCursor.clear();
    m_fast.stop();
    loadSeen();
    emit meChanged();
    emit friendsChanged();
    emit chatsChanged();
    emit recsChanged();
    emit requestsChanged();
    emit blockedChanged();
    emit messagesChanged();
    emit openChatChanged();
    emit unreadChanged();
}

// What was already seen, per account, on this device only.
static QString seenFile(const QString &uid)
{
    return Paths::dataDir() + QStringLiteral("/friends-seen-") + uid + QStringLiteral(".json");
}

void Social::loadSeen()
{
    m_seen.clear();
    m_recsSeen = 0;
    m_sent.clear();
    if (uid().isEmpty())
        return;
    QFile f(seenFile(uid()));
    if (!f.open(QIODevice::ReadOnly))
        return;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    const QJsonObject chats = o["chats"].toObject();
    for (auto it = chats.begin(); it != chats.end(); ++it)
        m_seen[it.key()] = qint64(it.value().toDouble());
    m_recsSeen = qint64(o["recs"].toDouble());
    // Requests I sent, until answered (Firestore cannot list them for me).
    for (const QJsonValue &v : o["sent"].toArray())
        if (nowMs() - qint64(v.toObject()["at"].toDouble()) < 60LL * 24 * 3600 * 1000)
            m_sent << v.toObject().toVariantMap();
}

void Social::saveSeen() const
{
    if (uid().isEmpty())
        return;
    QJsonObject chats;
    for (auto it = m_seen.begin(); it != m_seen.end(); ++it)
        chats[it.key()] = double(it.value());
    QFile f(seenFile(uid()));
    if (f.open(QIODevice::WriteOnly | QIODevice::Truncate))
        f.write(QJsonDocument(QJsonObject{{"chats", chats}, {"recs", double(m_recsSeen)},
                                          {"sent", QJsonArray::fromVariantList(m_sent)}})
                    .toJson(QJsonDocument::Compact));
}

int Social::unreadChats() const
{
    int n = 0;
    for (const QVariant &c : m_chats)
        if (c.toMap().value("unread").toBool())
            ++n;
    return n;
}

int Social::newRecs() const
{
    int n = 0;
    for (const QVariant &r : m_recs)
        if (r.toMap().value("at").toLongLong() > m_recsSeen)
            ++n;
    return n;
}

void Social::setBusy(bool on)
{
    const bool was = busy();
    m_busy = std::max(0, m_busy + (on ? 1 : -1));
    if (was != busy())
        emit busyChanged();
}

// ------------------------------------------------------------ plumbing

QString Social::root() const { return m_accounts->firestoreRoot(); }

QString Social::docName(const QString &path) const
{
    return QStringLiteral("projects/") + m_accounts->projectId() + QStringLiteral("/databases/(default)/documents/") + path;
}

void Social::request(const QByteArray &verb, const QString &url, const QJsonObject *body, Reply done)
{
    const QJsonObject copy = body ? *body : QJsonObject();
    const bool hasBody = body != nullptr;
    m_accounts->authorize([=](const QString &token) {
        if (token.isEmpty()) {
            done(401, QJsonDocument());
            return;
        }
        QUrl u(url);
        if (!m_accounts->apiKey().isEmpty()) {
            QUrlQuery q(u);
            q.addQueryItem(QStringLiteral("key"), m_accounts->apiKey());
            u.setQuery(q);
        }
        QNetworkRequest req(u);
        req.setTransferTimeout(15000);
        req.setRawHeader("Authorization", "Bearer " + token.toUtf8());
        QNetworkReply *r;
        if (hasBody) {
            req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
            r = m_nam->sendCustomRequest(req, verb, QJsonDocument(copy).toJson(QJsonDocument::Compact));
        } else {
            r = m_nam->sendCustomRequest(req, verb);
        }
        connect(r, &QNetworkReply::finished, this, [r, done] {
            r->deleteLater();
            const int status = r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            const QByteArray data = r->readAll();
            if (status != 200 && status != 404)
                qWarning("Social: %d %s", status, data.left(300).constData());
            done(status, QJsonDocument::fromJson(data));
        });
    });
}

void Social::commit(const QJsonArray &writes, std::function<void(bool, int)> done)
{
    const QJsonObject body{{"writes", writes}};
    request("POST", root() + QStringLiteral(":commit"), &body, [done](int status, const QJsonDocument &) {
        done(status == 200, status);
    });
}

void Social::query(const QString &parent, const QJsonObject &structuredQuery, std::function<void(bool, QVariantList)> done)
{
    const QJsonObject body{{"structuredQuery", structuredQuery}};
    request("POST", parent + QStringLiteral(":runQuery"), &body, [done](int status, const QJsonDocument &d) {
        QVariantList rows;
        for (const QJsonValue &v : d.array()) {
            const QJsonObject doc = v.toObject()["document"].toObject();
            if (doc.isEmpty())
                continue;
            QVariantMap m = decodeFields(doc["fields"].toObject());
            m["docId"] = doc["name"].toString().section(QLatin1Char('/'), -1);
            m["atRaw"] = doc["fields"].toObject()["at"].toObject()["timestampValue"].toString();
            rows << m;
        }
        done(status == 200, rows);
    });
}

void Social::call(const QJSValue &callback, const QVariant &v)
{
    QJSValue cb = callback;
    if (cb.isCallable() && m_engine)
        cb.call({m_engine->toScriptValue(v)});
}

QVariant Social::decode(const QJsonObject &v)
{
    if (v.contains("stringValue")) return v["stringValue"].toString();
    if (v.contains("integerValue")) return v["integerValue"].toString().toLongLong();
    if (v.contains("doubleValue")) return v["doubleValue"].toDouble();
    if (v.contains("booleanValue")) return v["booleanValue"].toBool();
    if (v.contains("timestampValue"))
        return QDateTime::fromString(v["timestampValue"].toString(), Qt::ISODateWithMs).toMSecsSinceEpoch();
    if (v.contains("arrayValue")) {
        QVariantList l;
        for (const QJsonValue &x : v["arrayValue"].toObject()["values"].toArray())
            l << decode(x.toObject());
        return l;
    }
    if (v.contains("mapValue"))
        return decodeFields(v["mapValue"].toObject()["fields"].toObject());
    return QVariant();
}

QVariantMap Social::decodeFields(const QJsonObject &fields)
{
    QVariantMap m;
    for (auto it = fields.begin(); it != fields.end(); ++it)
        m[it.key()] = decode(it.value().toObject());
    return m;
}

QJsonObject Social::encode(const QVariant &v)
{
    switch (v.typeId()) {
    case QMetaType::Bool: return {{"booleanValue", v.toBool()}};
    case QMetaType::Int:
    case QMetaType::LongLong:
    case QMetaType::UInt:
    case QMetaType::ULongLong: return {{"integerValue", QString::number(v.toLongLong())}};
    case QMetaType::Double: return {{"doubleValue", v.toDouble()}};
    case QMetaType::QVariantList:
    case QMetaType::QStringList: {
        QJsonArray a;
        for (const QVariant &x : v.toList())
            a << encode(x);
        return {{"arrayValue", QJsonObject{{"values", a}}}};
    }
    case QMetaType::QVariantMap:
        return {{"mapValue", QJsonObject{{"fields", encodeFields(v.toMap())}}}};
    default: return {{"stringValue", v.toString()}};
    }
}

QJsonObject Social::encodeFields(const QVariantMap &m)
{
    QJsonObject o;
    for (auto it = m.begin(); it != m.end(); ++it)
        o[it.key()] = encode(it.value());
    return o;
}

QString Social::randomId(int n, const char *alphabet)
{
    const int k = int(strlen(alphabet));
    QString s;
    for (int i = 0; i < n; ++i)
        s += QLatin1Char(alphabet[QRandomGenerator::system()->bounded(k)]);
    return s;
}

QString Social::pairOf(const QString &a, const QString &b)
{
    return a < b ? a + QLatin1Char('_') + b : b + QLatin1Char('_') + a;
}

// A new document, with the server's time in "at" (the rules want it).
static QJsonObject createWrite(const QString &name, const QJsonObject &fields)
{
    return {{"update", QJsonObject{{"name", name}, {"fields", fields}}},
            {"currentDocument", QJsonObject{{"exists", false}}},
            {"updateTransforms", QJsonArray{serverTime()}}};
}

static QJsonObject updateWrite(const QString &name, const QJsonObject &fields, bool stamp)
{
    QJsonArray mask;
    for (auto it = fields.begin(); it != fields.end(); ++it)
        mask << it.key();
    QJsonObject w{{"update", QJsonObject{{"name", name}, {"fields", fields}}},
                  {"updateMask", QJsonObject{{"fieldPaths", mask}}},
                  {"currentDocument", QJsonObject{{"exists", true}}}};
    if (stamp)
        w["updateTransforms"] = QJsonArray{serverTime()};
    return w;
}

// ------------------------------------------------------------ me

void Social::refresh()
{
    if (!available())
        return;
    if (!m_meLoaded)
        loadMe();
    loadBlocked();
    loadRequests();
    loadFriends();
    loadChats();
    loadRecs();
}

void Social::loadMe()
{
    const QString me = uid();
    request("GET", root() + QStringLiteral("/people/") + me, nullptr, [this, me](int status, const QJsonDocument &d) {
        if (me != uid())
            return;
        if (status == 200) {
            const QVariantMap m = decodeFields(d.object()["fields"].toObject());
            m_code = m.value("code").toString();
            m_meLoaded = true;
            emit meChanged();
            if (m_code.size() != kCodeLen)
                makeCode(QString(), [](bool) {});
            else if (m.value("name").toString() != myName())
                setName(m_settings->value("socialName").toString());
        } else if (status == 404) {
            m_meLoaded = true;
            makeCode(QString(), [](bool) {});
        }
    });
}

void Social::makeCode(const QString &old, std::function<void(bool)> done)
{
    const QString me = uid();
    const QString code = randomId(kCodeLen, kCodeChars);
    const QJsonArray writes{
        QJsonObject{{"update", QJsonObject{{"name", docName(QStringLiteral("codes/") + code)},
                                           {"fields", encodeFields({{"uid", me}, {"name", myName()}})}}},
                    {"currentDocument", QJsonObject{{"exists", false}}}},
        QJsonObject{{"update", QJsonObject{{"name", docName(QStringLiteral("people/") + me)},
                                           {"fields", encodeFields({{"name", myName()}, {"code", code}})}}}}};
    setBusy(true);
    commit(writes, [this, me, code, old, done](bool ok, int) {
        setBusy(false);
        if (me != uid())
            return;
        if (ok) {
            m_code = code;
            emit meChanged();
            if (!old.isEmpty())   // the old QR stops working
                commit(QJsonArray{QJsonObject{{"delete", docName(QStringLiteral("codes/") + old)}}}, [](bool, int) {});
        }
        done(ok);
    });
}

void Social::newCode(const QJSValue &callback)
{
    if (!available()) {
        call(callback, QVariantMap{{"ok", false}, {"error", cloud() ? "signin" : "off"}});
        return;
    }
    makeCode(m_code, [this, callback](bool ok) {
        call(callback, QVariantMap{{"ok", ok}, {"error", ok ? "" : "network"}});
    });
}

void Social::setName(const QString &name)
{
    m_settings->set("socialName", name.simplified().left(40));
    emit meChanged();
    if (!available() || m_code.isEmpty())
        return;
    const QString me = uid();
    const QJsonArray writes{
        QJsonObject{{"update", QJsonObject{{"name", docName(QStringLiteral("people/") + me)},
                                           {"fields", encodeFields({{"name", myName()}, {"code", m_code}})}}}},
        QJsonObject{{"update", QJsonObject{{"name", docName(QStringLiteral("codes/") + m_code)},
                                           {"fields", encodeFields({{"uid", me}, {"name", myName()}})}}}}};
    commit(writes, [](bool, int) {});
}

// ------------------------------------------------------------ friends

QString Social::codeFrom(const QString &text)
{
    QString t = text.trimmed();
    const int slash = t.lastIndexOf(QLatin1Char('/'));
    if (slash >= 0)
        t = t.mid(slash + 1);
    t = t.toUpper().remove(QRegularExpression(QStringLiteral("[^A-Z0-9]")));
    if (t.size() != kCodeLen)
        return QString();
    for (const QChar c : t)
        if (!strchr(kCodeChars, c.toLatin1()))
            return QString();
    return t;
}

void Social::lookupCode(const QString &text, const QJSValue &callback)
{
    if (!available()) {
        call(callback, QVariantMap{{"ok", false}, {"error", cloud() ? "signin" : "off"}});
        return;
    }
    const QString code = codeFrom(text);
    if (code.isEmpty()) {
        call(callback, QVariantMap{{"ok", false}, {"error", "code"}});
        return;
    }
    if (code == m_code) {
        call(callback, QVariantMap{{"ok", false}, {"error", "self"}});
        return;
    }
    const QString me = uid();
    setBusy(true);
    request("GET", root() + QStringLiteral("/codes/") + code, nullptr, [=](int status, const QJsonDocument &d) {
        setBusy(false);
        if (status != 200) {
            call(callback, QVariantMap{{"ok", false}, {"error", status == 404 ? "code" : "network"}});
            return;
        }
        const QVariantMap c = decodeFields(d.object()["fields"].toObject());
        const QString other = c.value("uid").toString();
        const QString name = c.value("name").toString();
        QString error;
        if (other == me)
            error = QStringLiteral("self");
        for (const QVariant &f : m_friends)
            if (f.toMap().value("uid") == other)
                error = QStringLiteral("already");
        call(callback, QVariantMap{{"ok", error.isEmpty()}, {"error", error}, {"uid", other}, {"name", name},
                                   {"code", code}, {"blocked", isBlocked(other)}});
    });
}

void Social::sendRequest(const QString &other, const QString &name, const QString &code, const QJSValue &callback)
{
    if (!available() || other.isEmpty()) {
        call(callback, QVariantMap{{"ok", false}, {"error", "network"}});
        return;
    }
    // They asked first: that is a yes from both.
    for (const QVariant &r : m_requests) {
        if (r.toMap().value("uid") == other) {
            accept(other, callback);
            return;
        }
    }
    const QString me = uid();
    const auto sendIt = [=] {
        setBusy(true);
        commit(QJsonArray{createWrite(docName(QStringLiteral("requests/%1/items/%2").arg(other, me)),
                                      encodeFields({{"name", myName()}, {"via", codeFrom(code)}}))},
               [=](bool ok, int st) {
            setBusy(false);
            const bool again = !ok && st == 409;   // asked before, no answer yet
            if (ok || again) {
                bool have = false;
                for (const QVariant &x : m_sent)
                    have = have || x.toMap().value("uid") == other;
                if (!have) {
                    m_sent << QVariantMap{{"uid", other}, {"name", name}, {"at", nowMs()}};
                    saveSeen();
                    emit requestsChanged();
                }
            }
            // 403: refused by the rules (the code changed, or they blocked us).
            call(callback, QVariantMap{{"ok", ok || again}, {"accepted", false},
                                       {"error", ok ? "" : again ? "sent" : st == 403 ? "refused" : "network"}});
        });
    };
    // Someone I had blocked: asking them again unblocks them.
    if (isBlocked(other))
        unblock(other, QJSValue());
    sendIt();
}

void Social::cancelRequest(const QString &other)
{
    for (int i = 0; i < m_sent.size(); ++i)
        if (m_sent[i].toMap().value("uid") == other)
            m_sent.removeAt(i--);
    saveSeen();
    emit requestsChanged();
    if (available())
        commit(QJsonArray{QJsonObject{{"delete", docName(QStringLiteral("requests/%1/items/%2").arg(other, uid()))}}},
               [](bool, int) {});
}

void Social::loadRequests()
{
    const QString me = uid();
    const QJsonObject q{{"from", QJsonArray{QJsonObject{{"collectionId", "items"}}}}, {"limit", 50}};
    query(root() + QStringLiteral("/requests/") + me, q, [this, me](bool ok, const QVariantList &rows) {
        if (!ok || me != uid())
            return;
        QVariantList list;
        for (const QVariant &v : rows) {
            const QVariantMap m = v.toMap();
            const QString from = m.value("docId").toString();
            if (isBlocked(from))
                continue;
            list << QVariantMap{{"uid", from}, {"name", m.value("name")}, {"at", m.value("at")}};
        }
        std::sort(list.begin(), list.end(), [](const QVariant &a, const QVariant &b) {
            return a.toMap().value("at").toLongLong() > b.toMap().value("at").toLongLong();
        });
        if (list != m_requests) {
            m_requests = list;
            emit requestsChanged();
            emit unreadChanged();
        }
    });
}

QVariantMap Social::notice() const
{
    for (const QVariant &r : m_requests)
        if (!m_dismissed.contains(r.toMap().value("uid").toString()))
            return r.toMap();
    return {};
}

void Social::dismissNotice(const QString &other)
{
    m_dismissed.insert(other);
    emit requestsChanged();
}

static void removeUid(QVariantList &list, const QString &uid)
{
    for (int i = 0; i < list.size(); ++i)
        if (list[i].toMap().value("uid") == uid)
            list.removeAt(i--);
}

void Social::accept(const QString &other, const QJSValue &callback)
{
    if (!available()) {
        call(callback, QVariantMap{{"ok", false}});
        return;
    }
    const QString me = uid();
    QString name;
    for (const QVariant &r : m_requests)
        if (r.toMap().value("uid") == other)
            name = r.toMap().value("name").toString();
    const QVariantMap fields{{"members", QVariantList{me, other}},
                             {"names", QVariantMap{{me, myName()}, {other, name}}}};
    // The friendship and, in the same go, the request is answered.
    const QJsonArray writes{
        createWrite(docName(QStringLiteral("friendships/") + pairOf(me, other)), encodeFields(fields)),
        QJsonObject{{"delete", docName(QStringLiteral("requests/%1/items/%2").arg(me, other))}}};
    setBusy(true);
    commit(writes, [=](bool ok, int st) {
        setBusy(false);
        const bool already = !ok && st == 409;
        if (ok || already) {
            removeUid(m_requests, other);
            removeUid(m_sent, other);
            saveSeen();
            m_friends << QVariantMap{{"uid", other}, {"name", name}, {"since", nowMs()}};
            emit friendsChanged();
            emit requestsChanged();
            emit unreadChanged();
            loadFriends();
        }
        call(callback, QVariantMap{{"ok", ok || already}, {"accepted", true}, {"name", name},
                                   {"error", ok || already ? "" : "network"}});
    });
}

void Social::decline(const QString &other)
{
    removeUid(m_requests, other);
    emit requestsChanged();
    emit unreadChanged();
    if (available())
        commit(QJsonArray{QJsonObject{{"delete", docName(QStringLiteral("requests/%1/items/%2").arg(uid(), other))}}},
               [](bool, int) {});
}

// ------------------------------------------------------------ blocking

bool Social::isBlocked(const QString &other) const
{
    for (const QVariant &b : m_blocked)
        if (b.toMap().value("uid") == other)
            return true;
    return false;
}

void Social::loadBlocked()
{
    const QString me = uid();
    const QJsonObject q{{"from", QJsonArray{QJsonObject{{"collectionId", "items"}}}}, {"limit", 300}};
    query(root() + QStringLiteral("/blocks/") + me, q, [this, me](bool ok, const QVariantList &rows) {
        if (!ok || me != uid())
            return;
        QVariantList list;
        for (const QVariant &v : rows) {
            const QVariantMap m = v.toMap();
            list << QVariantMap{{"uid", m.value("docId")}, {"name", m.value("name")}, {"at", m.value("at")}};
        }
        if (list != m_blocked) {
            m_blocked = list;
            emit blockedChanged();
            for (const QVariant &b : m_blocked)
                dropFrom(b.toMap().value("uid").toString());
        }
    });
}

void Social::dropFrom(const QString &other)
{
    const int requests = m_requests.size(), friends = m_friends.size(), recs = m_recs.size(), chats = m_chats.size();
    removeUid(m_requests, other);
    removeUid(m_friends, other);
    for (int i = 0; i < m_recs.size(); ++i)
        if (m_recs[i].toMap().value("from") == other)
            m_recs.removeAt(i--);
    for (int i = 0; i < m_chats.size(); ++i)
        if (m_chats[i].toMap().value("other") == other)
            m_chats.removeAt(i--);
    if (requests != m_requests.size()) emit requestsChanged();
    if (friends != m_friends.size()) emit friendsChanged();
    if (recs != m_recs.size()) emit recsChanged();
    if (chats != m_chats.size()) emit chatsChanged();
    emit unreadChanged();
}

void Social::block(const QString &other, const QString &name, const QJSValue &callback)
{
    if (!available() || other.isEmpty() || other == uid()) {
        call(callback, QVariantMap{{"ok", false}});
        return;
    }
    const QString me = uid();
    // Blocked, no longer friends, and their request (if any) gone: one go.
    const QJsonArray writes{
        QJsonObject{{"update", QJsonObject{{"name", docName(QStringLiteral("blocks/%1/items/%2").arg(me, other))},
                                           {"fields", encodeFields({{"name", name.left(40)}})}}},
                    {"updateTransforms", QJsonArray{serverTime()}}},
        QJsonObject{{"delete", docName(QStringLiteral("friendships/") + pairOf(me, other))}},
        QJsonObject{{"delete", docName(QStringLiteral("requests/%1/items/%2").arg(me, other))}}};
    setBusy(true);
    commit(writes, [=](bool ok, int) {
        setBusy(false);
        if (ok) {
            removeUid(m_blocked, other);
            m_blocked << QVariantMap{{"uid", other}, {"name", name}, {"at", nowMs()}};
            removeUid(m_sent, other);
            saveSeen();
            emit blockedChanged();
            dropFrom(other);
            if (!m_open.isEmpty() && chat(m_open).isEmpty())
                close();
        }
        call(callback, QVariantMap{{"ok", ok}});
    });
}

void Social::unblock(const QString &other, const QJSValue &callback)
{
    if (!available()) {
        call(callback, QVariantMap{{"ok", false}});
        return;
    }
    commit(QJsonArray{QJsonObject{{"delete", docName(QStringLiteral("blocks/%1/items/%2").arg(uid(), other))}}},
           [=](bool ok, int) {
        if (ok) {
            removeUid(m_blocked, other);
            emit blockedChanged();
            loadChats();
        }
        call(callback, QVariantMap{{"ok", ok}});
    });
}

void Social::removeFriend(const QString &other, const QJSValue &callback)
{
    if (!available())
        return;
    commit(QJsonArray{QJsonObject{{"delete", docName(QStringLiteral("friendships/") + pairOf(uid(), other))}}},
           [this, other, callback](bool ok, int) {
        if (ok) {
            for (int i = 0; i < m_friends.size(); ++i)
                if (m_friends[i].toMap().value("uid") == other)
                    m_friends.removeAt(i--);
            emit friendsChanged();
        }
        call(callback, QVariantMap{{"ok", ok}});
    });
}

static QJsonObject membersQuery(const QString &collection, const QString &me)
{
    return {{"from", QJsonArray{QJsonObject{{"collectionId", collection}}}},
            {"where", QJsonObject{{"fieldFilter", QJsonObject{
                {"field", QJsonObject{{"fieldPath", "members"}}}, {"op", "ARRAY_CONTAINS"},
                {"value", QJsonObject{{"stringValue", me}}}}}}},
            {"limit", 100}};
}

void Social::loadFriends()
{
    const QString me = uid();
    query(root(), membersQuery(QStringLiteral("friendships"), me), [this, me](bool ok, const QVariantList &rows) {
        if (!ok || me != uid())
            return;
        QVariantList list;
        for (const QVariant &v : rows) {
            const QVariantMap m = v.toMap();
            QString other;
            for (const QVariant &u : m.value("members").toList())
                if (u.toString() != me)
                    other = u.toString();
            if (other.isEmpty() || isBlocked(other))
                continue;
            list << QVariantMap{{"uid", other}, {"name", m.value("names").toMap().value(other).toString()},
                                {"since", m.value("at")}};
        }
        std::sort(list.begin(), list.end(), [](const QVariant &a, const QVariant &b) {
            return a.toMap().value("name").toString().localeAwareCompare(b.toMap().value("name").toString()) < 0;
        });
        // Requests I sent that were accepted.
        bool pruned = false;
        for (const QVariant &f : list)
            for (int i = 0; i < m_sent.size(); ++i)
                if (m_sent[i].toMap().value("uid") == f.toMap().value("uid")) {
                    m_sent.removeAt(i--);
                    pruned = true;
                }
        if (pruned) {
            saveSeen();
            emit requestsChanged();
        }
        if (list != m_friends) {
            m_friends = list;
            emit friendsChanged();
        }
    });
}

// ------------------------------------------------------------ chats

static QString friendName(const QVariantList &friends, const QString &uid)
{
    for (const QVariant &f : friends)
        if (f.toMap().value("uid") == uid)
            return f.toMap().value("name").toString();
    return QString();
}

void Social::loadChats()
{
    const QString me = uid();
    query(root(), membersQuery(QStringLiteral("chats"), me), [this, me](bool ok, const QVariantList &rows) {
        if (!ok || me != uid())
            return;
        QVariantList list;
        for (const QVariant &v : rows) {
            QVariantMap m = v.toMap();
            const QString id = m.value("docId").toString();
            const bool group = m.value("group").toBool();
            const QVariantMap names = m.value("names").toMap();
            QStringList others;
            QString other;
            for (const QVariant &u : m.value("members").toList()) {
                if (u.toString() == me)
                    continue;
                other = u.toString();
                const QString n = friendName(m_friends, other);
                others << (n.isEmpty() ? names.value(other).toString() : n);
            }
            if (!group && isBlocked(other))
                continue;
            m["id"] = id;
            m["other"] = group ? QString() : other;
            m["people"] = others.join(QStringLiteral(", "));
            if (!group || m.value("title").toString().isEmpty())
                m["title"] = group ? others.join(QStringLiteral(", ")) : others.value(0);
            m["count"] = others.size() + 1;
            const QString from = m.value("lastFrom").toString();
            m["unread"] = id != m_open && !from.isEmpty() && from != me && m.value("at").toLongLong() > m_seen.value(id);
            list << m;
        }
        std::sort(list.begin(), list.end(), [](const QVariant &a, const QVariant &b) {
            return a.toMap().value("at").toLongLong() > b.toMap().value("at").toLongLong();
        });
        // A message that came in since the last look: the card (and chime).
        for (const QVariant &v : list) {
            const QVariantMap c = v.toMap();
            const QString id = c.value("id").toString();
            const qint64 at = c.value("at").toLongLong();
            const QString from = c.value("lastFrom").toString();
            const bool fresh = m_chatsKnown && at > m_lastAt.value(id, 0) && c.value("unread").toBool();
            m_lastAt[id] = at;
            if (!fresh)
                continue;
            QString fromName = friendName(m_friends, from);
            if (fromName.isEmpty())
                fromName = c.value("names").toMap().value(from).toString();
            emit incoming(QVariantMap{{"kind", "message"}, {"chatId", id}, {"title", c.value("title")},
                                      {"group", c.value("group")}, {"fromName", fromName}, {"text", c.value("last")}});
        }
        m_chatsKnown = true;
        if (list != m_chats) {
            m_chats = list;
            emit chatsChanged();
            emit unreadChanged();
        }
    });
}

QVariantMap Social::chat(const QString &chatId) const
{
    for (const QVariant &c : m_chats)
        if (c.toMap().value("id") == chatId)
            return c.toMap();
    return {};
}

void Social::chatWith(const QString &other, const QJSValue &callback)
{
    if (!available()) {
        call(callback, QVariantMap{{"ok", false}, {"error", cloud() ? "signin" : "off"}});
        return;
    }
    const QString me = uid();
    const QString id = QStringLiteral("d_") + pairOf(me, other);
    if (!chat(id).isEmpty()) {
        call(callback, QVariantMap{{"ok", true}, {"id", id}});
        return;
    }
    const QVariantMap fields{{"members", QVariantList{me, other}},
                             {"names", QVariantMap{{me, myName()}, {other, friendName(m_friends, other)}}},
                             {"title", QString()}, {"group", false}, {"last", QString()}, {"lastFrom", QString()}};
    setBusy(true);
    commit(QJsonArray{createWrite(docName(QStringLiteral("chats/") + id), encodeFields(fields))},
           [=](bool ok, int st) {
        setBusy(false);
        const bool there = ok || st == 409 || st == 400;   // made before, by either of us
        if (there && chat(id).isEmpty()) {
            QVariantMap c = fields;
            c["id"] = id;
            c["other"] = other;
            c["title"] = friendName(m_friends, other);
            c["people"] = c["title"];
            c["count"] = 2;
            c["at"] = nowMs();
            c["unread"] = false;
            m_chats.prepend(c);
            emit chatsChanged();
        }
        call(callback, QVariantMap{{"ok", there}, {"id", id}, {"error", there ? "" : "network"}});
        loadChats();
    });
}

void Social::createGroup(const QString &title, const QStringList &uids, const QJSValue &callback)
{
    if (!available()) {
        call(callback, QVariantMap{{"ok", false}, {"error", cloud() ? "signin" : "off"}});
        return;
    }
    const QString me = uid();
    QVariantList members{me};
    QVariantMap names{{me, myName()}};
    for (const QString &u : uids) {
        if (u == me || members.contains(u) || members.size() >= kMaxGroup)
            continue;
        members << u;
        names[u] = friendName(m_friends, u);
    }
    if (members.size() < 2) {
        call(callback, QVariantMap{{"ok", false}, {"error", "empty"}});
        return;
    }
    const QString id = QStringLiteral("g_") + randomId(16, kIdChars);
    const QVariantMap fields{{"members", members}, {"names", names}, {"title", title.simplified().left(60)},
                             {"group", true}, {"last", QString()}, {"lastFrom", QString()}};
    setBusy(true);
    commit(QJsonArray{createWrite(docName(QStringLiteral("chats/") + id), encodeFields(fields))}, [=](bool ok, int) {
        setBusy(false);
        call(callback, QVariantMap{{"ok", ok}, {"id", id}, {"error", ok ? "" : "network"}});
        if (ok)
            loadChats();
    });
}

void Social::leaveGroup(const QString &chatId, const QJSValue &callback)
{
    QVariantMap c = chat(chatId);
    if (!available() || c.isEmpty() || !c.value("group").toBool()) {
        call(callback, QVariantMap{{"ok", false}});
        return;
    }
    QVariantList members = c.value("members").toList();
    members.removeAll(uid());
    commit(QJsonArray{updateWrite(docName(QStringLiteral("chats/") + chatId), encodeFields({{"members", members}}), true)},
           [this, chatId, callback](bool ok, int) {
        if (ok) {
            for (int i = 0; i < m_chats.size(); ++i)
                if (m_chats[i].toMap().value("id") == chatId)
                    m_chats.removeAt(i--);
            if (m_open == chatId)
                close();
            emit chatsChanged();
            emit unreadChanged();
        }
        call(callback, QVariantMap{{"ok", ok}});
    });
}

void Social::renameGroup(const QString &chatId, const QString &title, const QJSValue &callback)
{
    if (!available())
        return;
    commit(QJsonArray{updateWrite(docName(QStringLiteral("chats/") + chatId),
                                  encodeFields({{"title", title.simplified().left(60)}}), true)},
           [this, callback](bool ok, int) {
        call(callback, QVariantMap{{"ok", ok}});
        loadChats();
    });
}

void Social::open(const QString &chatId)
{
    if (m_open != chatId) {
        m_open = chatId;
        m_messages.clear();
        m_msgCursor.clear();
        emit openChatChanged();
        emit messagesChanged();
    }
    loadMessages();
    m_fast.start();
}

void Social::close()
{
    if (m_open.isEmpty())
        return;
    m_open.clear();
    m_messages.clear();
    m_msgCursor.clear();
    m_fast.stop();
    emit openChatChanged();
    emit messagesChanged();
}

void Social::loadMessages()
{
    if (m_open.isEmpty() || !available())
        return;
    const QString id = m_open;
    const QString me = uid();
    QJsonObject q{{"from", QJsonArray{QJsonObject{{"collectionId", "messages"}}}}};
    if (m_msgCursor.isEmpty()) {
        q["orderBy"] = QJsonArray{QJsonObject{{"field", QJsonObject{{"fieldPath", "at"}}}, {"direction", "DESCENDING"}}};
        q["limit"] = 80;
    } else {   // only what came after the newest one we have
        q["where"] = QJsonObject{{"fieldFilter", QJsonObject{
            {"field", QJsonObject{{"fieldPath", "at"}}}, {"op", "GREATER_THAN"},
            {"value", QJsonObject{{"timestampValue", m_msgCursor}}}}}};
        q["orderBy"] = QJsonArray{QJsonObject{{"field", QJsonObject{{"fieldPath", "at"}}}, {"direction", "ASCENDING"}}};
        q["limit"] = 80;
    }
    query(root() + QStringLiteral("/chats/") + id, q, [this, id, me](bool ok, QVariantList rows) {
        if (!ok || id != m_open || me != uid())
            return;
        std::sort(rows.begin(), rows.end(), [](const QVariant &a, const QVariant &b) {
            return a.toMap().value("atRaw").toString() < b.toMap().value("atRaw").toString();
        });
        bool changed = false;
        // Messages sent from here show at once; the real one replaces it.
        for (int i = 0; i < m_messages.size(); ++i) {
            const QString docId = m_messages[i].toMap().value("docId").toString();
            for (const QVariant &r : rows)
                if (r.toMap().value("docId") == docId) {
                    m_messages.removeAt(i--);
                    changed = true;
                    break;
                }
        }
        for (QVariant r : rows) {
            QVariantMap m = r.toMap();
            if (m.value("atRaw").toString() > m_msgCursor)
                m_msgCursor = m.value("atRaw").toString();
            if (isBlocked(m.value("from").toString()))   // in a group with someone blocked
                continue;
            m["mine"] = m.value("from") == me;
            m_messages << m;
            changed = true;
            if (m.value("atRaw").toString() > m_msgCursor)
                m_msgCursor = m.value("atRaw").toString();
        }
        if (!changed)
            return;
        emit messagesChanged();
        // Seen: up to the newest message.
        qint64 last = 0;
        for (const QVariant &m : m_messages)
            last = std::max(last, m.toMap().value("at").toLongLong());
        if (last > m_seen.value(id)) {
            m_seen[id] = last;
            saveSeen();
        }
        for (int i = 0; i < m_chats.size(); ++i) {
            QVariantMap c = m_chats[i].toMap();
            if (c.value("id") == id && c.value("unread").toBool()) {
                c["unread"] = false;
                m_chats[i] = c;
                emit chatsChanged();
                emit unreadChanged();
            }
        }
    });
}

void Social::send(const QString &chatId, const QString &text, const QJSValue &callback)
{
    const QString t = text.trimmed().left(2000);
    if (!available() || t.isEmpty()) {
        call(callback, QVariantMap{{"ok", false}});
        return;
    }
    QVariantMap fields{{"from", uid()}, {"name", myName()}, {"text", t}, {"kind", "text"}};
    const QString msgId = randomId(20, kIdChars);
    const QJsonArray writes{
        createWrite(docName(QStringLiteral("chats/%1/messages/%2").arg(chatId, msgId)), encodeFields(fields)),
        updateWrite(docName(QStringLiteral("chats/") + chatId),
                    encodeFields({{"last", t.left(120)}, {"lastFrom", uid()}}), true)};
    if (chatId == m_open) {
        QVariantMap local = fields;
        local["docId"] = msgId;
        local["at"] = nowMs();
        local["mine"] = true;
        local["pending"] = true;
        m_messages << local;
        emit messagesChanged();
    }
    commit(writes, [this, chatId, msgId, callback](bool ok, int) {
        if (!ok && chatId == m_open) {
            for (int i = 0; i < m_messages.size(); ++i) {
                QVariantMap m = m_messages[i].toMap();
                if (m.value("docId") == msgId) {
                    m["failed"] = true;
                    m["pending"] = false;
                    m_messages[i] = m;
                    emit messagesChanged();
                }
            }
        }
        call(callback, QVariantMap{{"ok", ok}});
        if (ok) {
            if (chatId == m_open)
                loadMessages();
            loadChats();
        }
    });
}

QJsonObject Social::titleFields(const QVariantMap &item) const
{
    return encodeFields({{"type", item.value("type").toString().left(20)},
                         {"id", item.value("id").toString().left(120)},
                         {"poster", item.value("poster").toString().left(500)},
                         {"year", item.value("year").toString().left(12)}});
}

void Social::sendTitle(const QString &chatId, const QVariantMap &item, const QString &note, const QJSValue &callback)
{
    if (!available()) {
        call(callback, QVariantMap{{"ok", false}});
        return;
    }
    const QString name = item.value("name").toString().left(200);
    QJsonObject f = titleFields(item);
    f["from"] = encode(uid());
    f["name"] = encode(myName());
    f["text"] = encode(note.trimmed().left(2000));
    f["kind"] = encode(QStringLiteral("title"));
    f["title"] = encode(name);
    const QString msgId = randomId(20, kIdChars);
    const QJsonArray writes{
        createWrite(docName(QStringLiteral("chats/%1/messages/%2").arg(chatId, msgId)), f),
        updateWrite(docName(QStringLiteral("chats/") + chatId),
                    encodeFields({{"last", (QStringLiteral("🎬 ") + name).left(120)}, {"lastFrom", uid()}}), true)};
    commit(writes, [this, chatId, callback](bool ok, int) {
        call(callback, QVariantMap{{"ok", ok}});
        if (ok) {
            if (chatId == m_open)
                loadMessages();
            loadChats();
        }
    });
}

// ------------------------------------------------------------ recommendations

void Social::recommend(const QString &other, const QVariantMap &item, const QString &note, const QJSValue &callback)
{
    if (!available()) {
        call(callback, QVariantMap{{"ok", false}});
        return;
    }
    QJsonObject f = titleFields(item);
    f["from"] = encode(uid());
    f["fromName"] = encode(myName());
    f["name"] = encode(item.value("name").toString().left(200));
    f["note"] = encode(note.trimmed().left(300));
    const QString id = randomId(20, kIdChars);
    commit(QJsonArray{createWrite(docName(QStringLiteral("recs/%1/items/%2").arg(other, id)), f)},
           [this, callback](bool ok, int) { call(callback, QVariantMap{{"ok", ok}}); });
}

void Social::loadRecs()
{
    const QString me = uid();
    QJsonObject q{{"from", QJsonArray{QJsonObject{{"collectionId", "items"}}}},
                  {"orderBy", QJsonArray{QJsonObject{{"field", QJsonObject{{"fieldPath", "at"}}},
                                                     {"direction", m_recCursor.isEmpty() ? "DESCENDING" : "ASCENDING"}}}},
                  {"limit", 60}};
    if (!m_recCursor.isEmpty())
        q["where"] = QJsonObject{{"fieldFilter", QJsonObject{
            {"field", QJsonObject{{"fieldPath", "at"}}}, {"op", "GREATER_THAN"},
            {"value", QJsonObject{{"timestampValue", m_recCursor}}}}}};
    query(root() + QStringLiteral("/recs/") + me, q, [this, me](bool ok, const QVariantList &rows) {
        if (!ok || me != uid())
            return;
        const bool first = !m_recsKnown;           // what was there before: no card
        m_recsKnown = true;
        if (rows.isEmpty())
            return;
        QVariantList list = m_recs;
        for (const QVariant &r : rows) {
            QVariantMap m = r.toMap();
            bool have = false;
            for (const QVariant &x : list)
                have = have || x.toMap().value("docId") == m.value("docId");
            if (have)
                continue;
            if (m.value("atRaw").toString() > m_recCursor)
                m_recCursor = m.value("atRaw").toString();
            if (isBlocked(m.value("from").toString()))
                continue;
            const QString name = friendName(m_friends, m.value("from").toString());
            if (!name.isEmpty())
                m["fromName"] = name;
            list << m;
            if (!first)
                emit incoming(QVariantMap{{"kind", "rec"}, {"fromName", m.value("fromName")}, {"name", m.value("name")},
                                          {"poster", m.value("poster")}, {"type", m.value("type")}, {"id", m.value("id")}});
        }
        std::sort(list.begin(), list.end(), [](const QVariant &a, const QVariant &b) {
            return a.toMap().value("at").toLongLong() > b.toMap().value("at").toLongLong();
        });
        if (list != m_recs) {
            m_recs = list;
            emit recsChanged();
            emit unreadChanged();
        }
    });
}

void Social::removeRec(const QString &docId)
{
    if (!available())
        return;
    for (int i = 0; i < m_recs.size(); ++i)
        if (m_recs[i].toMap().value("docId") == docId)
            m_recs.removeAt(i--);
    emit recsChanged();
    emit unreadChanged();
    commit(QJsonArray{QJsonObject{{"delete", docName(QStringLiteral("recs/%1/items/%2").arg(uid(), docId))}}},
           [](bool, int) {});
}

void Social::markRecsSeen()
{
    qint64 last = m_recsSeen;
    for (const QVariant &r : m_recs)
        last = std::max(last, r.toMap().value("at").toLongLong());
    if (last != m_recsSeen) {
        m_recsSeen = last;
        saveSeen();
        emit unreadChanged();
    }
}

// ------------------------------------------------------------ QR and links

void Social::scan()
{
#ifdef Q_OS_ANDROID
    const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
    QJniObject::callStaticMethod<void>(kHelper, "scanQr", "(Landroid/content/Context;)V", ctx.object());
#else
    emit scanFailed(QStringLiteral("unsupported"));
#endif
}

void Social::handleScan(const QString &text)
{
    if (text.startsWith(QLatin1String("!"))) {   // !cancel, !error
        emit scanFailed(text.mid(1));
        return;
    }
    // jimmytv://partilha/<code>, or http://<box>/share/<code> (no account).
    if ((text.contains(QLatin1String("partilha"), Qt::CaseInsensitive) || text.contains(QLatin1String("/share/")))
        && !codeFrom(text).isEmpty()) {
        emit shareLinked(codeFrom(text));
        return;
    }
    const QString code = codeFrom(text);
    if (code.isEmpty())
        emit scanFailed(QStringLiteral("code"));
    else
        emit codeScanned(code);
}

void Social::handleLink(const QString &link)
{
    // A title chosen on the TV's home screen: jimmytv://ver/<type>/<id>[?play=1].
    const QUrl url(link);
    if (url.host() == QLatin1String("ver")) {
        const QStringList p = url.path(QUrl::FullyEncoded).split(QLatin1Char('/'), Qt::SkipEmptyParts);
        if (p.size() == 2)
            emit titleLinked(QUrl::fromPercentEncoding(p[0].toUtf8()), QUrl::fromPercentEncoding(p[1].toUtf8()),
                             url.query() == QLatin1String("play=1"));
        return;
    }
    if (link.contains(QLatin1String("partilha"), Qt::CaseInsensitive)) {
        const QString share = codeFrom(link);
        if (!share.isEmpty())
            emit shareLinked(share);
        return;
    }
    const QString code = codeFrom(link);
    if (code.isEmpty() || code == m_pending)
        return;
    m_pending = code;
    emit pendingCodeChanged();
}

void Social::clearPending()
{
    if (m_pending.isEmpty())
        return;
    m_pending.clear();
    emit pendingCodeChanged();
}

// ------------------------------------------------------------ share codes

void Social::makeShare(const QJSValue &callback)
{
    if (!available() || !m_share) {
        call(callback, QVariantMap{{"ok", false}, {"error", cloud() ? "signin" : "off"}});
        return;
    }
    const QString code = randomId(kCodeLen, kCodeChars);
    const QString kit = QString::fromUtf8(QJsonDocument(m_share->kit()).toJson(QJsonDocument::Compact));
    const QVariantMap fields{{"owner", uid()}, {"from", myName().left(60)}, {"kit", kit}};
    const QString old = m_lastShare;
    m_lastShare = code;
    commit(QJsonArray{createWrite(docName(QStringLiteral("shares/") + code), encodeFields(fields))},
           [=](bool ok, int) {
        if (!ok && m_lastShare == code)
            m_lastShare = old;
        // The one it replaces was never given to anyone: away with it.
        if (ok && !old.isEmpty())
            commit(QJsonArray{QJsonObject{{"delete", docName(QStringLiteral("shares/") + old)}}}, [](bool, int) {});
        if (ok)
            m_share->setCode(code);
        call(callback, QVariantMap{{"ok", ok}, {"code", ok ? code : QString()}, {"error", ok ? "" : "network"}});
    });
}

void Social::redeemShare(const QString &text, const QJSValue &callback)
{
    if (!available() || !m_share) {
        call(callback, QVariantMap{{"ok", false}, {"error", cloud() ? "signin" : "off"}});
        return;
    }
    const QString code = codeFrom(text);
    if (code.isEmpty()) {
        call(callback, QVariantMap{{"ok", false}, {"error", "code"}});
        return;
    }
    const QString me = uid();
    setBusy(true);
    request("GET", root() + QStringLiteral("/shares/") + code, nullptr, [=](int status, const QJsonDocument &d) {
        setBusy(false);
        if (status != 200) {
            // 403: past its 7 days (the rules no longer let it be read).
            call(callback, QVariantMap{{"ok", false}, {"error", status == 404 || status == 403 ? "code" : "network"}});
            return;
        }
        const QVariantMap m = decodeFields(d.object()["fields"].toObject());
        if (m.value("owner").toString() == me) {
            call(callback, QVariantMap{{"ok", false}, {"error", "self"}});
            return;
        }
        if (m_share->offerPending()) {
            call(callback, QVariantMap{{"ok", false}, {"error", "busy"}});
            return;
        }
        const QJsonObject kit = QJsonDocument::fromJson(m.value("kit").toString().toUtf8()).object();
        const bool ok = m_share->receiveOffer(m.value("from").toString(), kit);
        call(callback, QVariantMap{{"ok", ok}, {"error", ok ? "" : "nothing"}, {"from", m.value("from")}});
    });
}
