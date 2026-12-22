#pragma once
#include <QHash>
#include <QSet>
#include <QJSValue>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <functional>

class Accounts;
class AddonShare;
class QJSEngine;
class QNetworkAccessManager;
class Settings;

// Friends: people become friends with an invite code (shown as a QR on the
// Friends screen), talk in chats of two or in groups, send each other
// films and series inside the chat, or straight to a friend's list
// ("recommended by friends"). Everything lives in the same Firestore as
// the accounts (config/firestore.rules):
//
//   people/<uid>                   my name and invite code (only I read it)
//   codes/<code>                   uid, name: read only by knowing the code
//   requests/<to>/items/<from>     name, via (the code of "to"), at: a friend request
//   blocks/<uid>/items/<other>     name, at: who I blocked (only I read it)
//   friendships/<a>_<b>            members, names, at (made by accepting a request)
//   chats/<id>                     members, names, title, group, last, lastFrom, at
//   chats/<id>/messages/<m>        from, name, text, kind (text, title), type, id, title, poster, year, at
//   recs/<uid>/items/<r>           from, fromName, type, id, name, poster, year, note, at
//
// Firestore has no push over REST: the lists are read every minute (and
// when the Friends screen opens), an open chat every few seconds.
class Social : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool available READ available NOTIFY accountChanged)   // signed in and the cloud is set
    Q_PROPERTY(bool cloud READ cloud CONSTANT)                         // the cloud is set (login possible)
    Q_PROPERTY(QString myCode READ myCode NOTIFY meChanged)
    Q_PROPERTY(QString myName READ myName NOTIFY meChanged)
    Q_PROPERTY(QString inviteLink READ inviteLink NOTIFY meChanged)
    Q_PROPERTY(QVariantList friends READ friends NOTIFY friendsChanged)
    Q_PROPERTY(QVariantList chats READ chats NOTIFY chatsChanged)
    Q_PROPERTY(QVariantList recs READ recs NOTIFY recsChanged)
    Q_PROPERTY(QVariantList requests READ requests NOTIFY requestsChanged)   // asking to be my friends
    Q_PROPERTY(QVariantList sent READ sent NOTIFY requestsChanged)           // I asked, no answer yet
    Q_PROPERTY(QVariantList blocked READ blocked NOTIFY blockedChanged)
    Q_PROPERTY(QVariantMap notice READ notice NOTIFY requestsChanged)        // the request to show now
    Q_PROPERTY(int unreadChats READ unreadChats NOTIFY unreadChanged)
    Q_PROPERTY(int newRecs READ newRecs NOTIFY unreadChanged)
    Q_PROPERTY(int unread READ unread NOTIFY unreadChanged)
    Q_PROPERTY(QString openChat READ openChat NOTIFY openChatChanged)
    Q_PROPERTY(QVariantList messages READ messages NOTIFY messagesChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(QString pendingCode READ pendingCode NOTIFY pendingCodeChanged)   // from a jimmytv://amigo link
    Q_PROPERTY(bool canScan READ canScan CONSTANT)                    // the camera can read a QR here

public:
    Social(Settings *settings, Accounts *accounts, QNetworkAccessManager *nam, QObject *parent = nullptr);
    void setEngine(QJSEngine *engine) { m_engine = engine; }

    bool available() const;
    bool cloud() const;
    QString myCode() const { return m_code; }
    QString myName() const;
    QString inviteLink() const;
    QVariantList friends() const { return m_friends; }
    QVariantList chats() const { return m_chats; }
    QVariantList recs() const { return m_recs; }
    QVariantList requests() const { return m_requests; }
    QVariantList sent() const { return m_sent; }
    QVariantList blocked() const { return m_blocked; }
    QVariantMap notice() const;
    int unreadChats() const;
    int newRecs() const;
    int unread() const { return unreadChats() + newRecs() + int(m_requests.size()); }
    QString openChat() const { return m_open; }
    QVariantList messages() const { return m_messages; }
    bool busy() const { return m_busy > 0; }
    QString pendingCode() const { return m_pending; }
    bool canScan() const;

    // Reads friends, chats and recommendations again now.
    Q_INVOKABLE void refresh();
    Q_INVOKABLE void setName(const QString &name);
    // A new invite code: the old one (and its QR) stops working.
    Q_INVOKABLE void newCode(const QJSValue &callback);

    // Who a code belongs to: callback({ok, uid, name, code, error}); error:
    // off, signin, code, self, already (a friend), network.
    Q_INVOKABLE void lookupCode(const QString &code, const QJSValue &callback);
    // Asks them to be friends (after lookupCode): callback({ok, accepted, error}).
    // If they had asked first, it is simply accepted. error: sent, refused, network.
    Q_INVOKABLE void sendRequest(const QString &uid, const QString &name, const QString &code,
                                 const QJSValue &callback);
    Q_INVOKABLE void cancelRequest(const QString &uid);
    // A request I received: callback({ok}).
    Q_INVOKABLE void accept(const QString &uid, const QJSValue &callback);
    Q_INVOKABLE void decline(const QString &uid);
    // Not shown again now (it stays in Amigos until answered).
    Q_INVOKABLE void dismissNotice(const QString &uid);
    Q_INVOKABLE void removeFriend(const QString &uid, const QJSValue &callback);
    // Blocking ends the friendship, drops their request, hides their chat
    // and recommendations, and stops them asking again. callback({ok}).
    Q_INVOKABLE void block(const QString &uid, const QString &name, const QJSValue &callback);
    Q_INVOKABLE void unblock(const QString &uid, const QJSValue &callback);
    Q_INVOKABLE bool isBlocked(const QString &uid) const;

    // The chat with one friend (made when missing): callback({ok, id}).
    Q_INVOKABLE void chatWith(const QString &uid, const QJSValue &callback);
    // A group with these friends: callback({ok, id}).
    Q_INVOKABLE void createGroup(const QString &title, const QStringList &uids, const QJSValue &callback);
    Q_INVOKABLE void leaveGroup(const QString &chatId, const QJSValue &callback);
    Q_INVOKABLE void renameGroup(const QString &chatId, const QString &title, const QJSValue &callback);

    // Shows a chat: its messages are read every few seconds until closed.
    Q_INVOKABLE void open(const QString &chatId);
    Q_INVOKABLE void close();
    Q_INVOKABLE QVariantMap chat(const QString &chatId) const;
    Q_INVOKABLE void send(const QString &chatId, const QString &text, const QJSValue &callback);
    // A film or series in a chat; item: {type, id, name, poster, year}.
    Q_INVOKABLE void sendTitle(const QString &chatId, const QVariantMap &item, const QString &note,
                               const QJSValue &callback);
    // Straight to the friend's list ("recommended by friends").
    Q_INVOKABLE void recommend(const QString &uid, const QVariantMap &item, const QString &note,
                               const QJSValue &callback);
    Q_INVOKABLE void removeRec(const QString &docId);
    Q_INVOKABLE void markRecsSeen();

    // Share codes ("Partilhar com um amigo", between houses): what is
    // picked in the share dialog (AddonShare's kit) is kept for 7 days under
    // an 8-letter code. makeShare -> {ok, code, error}; a new one replaces
    // the last made here (which is deleted). redeemShare(code) -> {ok, error:
    // off/signin/code/self/busy/nothing/network}: on ok, the "Receber"
    // question (Share.offer) shows on this TV.
    void setShare(AddonShare *share) { m_share = share; }
    Q_INVOKABLE void makeShare(const QJSValue &callback);
    Q_INVOKABLE void redeemShare(const QString &text, const QJSValue &callback);
    Q_INVOKABLE static QString shareLink(const QString &code) { return QStringLiteral("jimmytv://partilha/") + code; }

    // Opens the camera to read a friend's QR (Android): codeScanned(code).
    Q_INVOKABLE void scan();
    // A link (jimmytv://amigo/CODE, or the code alone) from outside;
    // jimmytv://partilha/CODE gives shareLinked(code).
    Q_INVOKABLE void handleLink(const QString &link);
    Q_INVOKABLE void clearPending();
    // Pulls the code out of what a QR holds; empty when it is not one.
    Q_INVOKABLE static QString codeFrom(const QString &text);

private slots:
    // What the camera read ("!cancel" or "!error" when it did not).
    void handleScan(const QString &text);

protected:
    // Notes when the person last pressed a key or touched the screen: the
    // lists are not read while nobody uses the app (a box stays on all day).
    bool eventFilter(QObject *watched, QEvent *event) override;

signals:
    void accountChanged();
    void meChanged();
    void friendsChanged();
    void chatsChanged();
    void recsChanged();
    void requestsChanged();
    // Something new from a friend while the app is open, for the card and
    // the chime: {kind: "message", chatId, title, group, fromName, text}
    // or {kind: "rec", fromName, name, poster, type, id}. Not for what was
    // already there when the app started, nor for the chat that is open.
    void incoming(const QVariantMap &what);
    void blockedChanged();
    void unreadChanged();
    void openChatChanged();
    void messagesChanged();
    void busyChanged();
    void pendingCodeChanged();
    void codeScanned(const QString &code);
    void titleLinked(const QString &type, const QString &id, bool play);   // from the TV's home screen
    void shareLinked(const QString &code);      // a share code from a link or the camera
    void scanFailed(const QString &why);

private:
    using Reply = std::function<void(int, const QJsonDocument &)>;
    void request(const QByteArray &verb, const QString &url, const QJsonObject *body, Reply done);
    void commit(const QJsonArray &writes, std::function<void(bool, int)> done);
    QString docName(const QString &path) const;
    QString root() const;
    QString uid() const;
    void call(const QJSValue &callback, const QVariant &v);
    void loadMe();
    void makeCode(const QString &old, std::function<void(bool)> done);
    void loadFriends();
    void loadChats();
    void loadRecs();
    void loadRequests();
    void loadBlocked();
    void dropFrom(const QString &uid);   // their chat, recommendations and request leave the lists
    void loadMessages();
    void query(const QString &parent, const QJsonObject &structuredQuery,
               std::function<void(bool, QVariantList)> done);
    void setBusy(bool on);
    void reset();
    void loadSeen();
    void saveSeen() const;
    QJsonObject titleFields(const QVariantMap &item) const;
    static QString randomId(int n, const char *alphabet);
    static QString pairOf(const QString &a, const QString &b);
    static QVariant decode(const QJsonObject &v);
    static QVariantMap decodeFields(const QJsonObject &fields);
    static QJsonObject encode(const QVariant &v);
    static QJsonObject encodeFields(const QVariantMap &m);

    Settings *m_settings;
    Accounts *m_accounts;
    AddonShare *m_share = nullptr;
    QString m_lastShare;            // the share code made last (replaced by the next one)
    QNetworkAccessManager *m_nam;
    QJSEngine *m_engine = nullptr;

    QString m_code;
    QVariantList m_friends, m_chats, m_recs, m_messages, m_requests, m_sent, m_blocked;
    QSet<QString> m_dismissed;   // requests not to pop up again in this session
    QString m_open;
    QString m_pending;
    int m_busy = 0;
    bool m_meLoaded = false;
    QHash<QString, qint64> m_seen;   // chat id -> last message seen (ms)
    QHash<QString, qint64> m_lastAt; // chat id -> its last message already told about
    bool m_chatsKnown = false;
    bool m_recsKnown = false;       // the first list (what was there before) is told about by the badge only
    qint64 m_recsSeen = 0;
    QTimer m_slow, m_fast;
    qint64 m_lastInput = 0;
    QString m_msgCursor, m_recCursor;   // newest message / recommendation read (RFC 3339)
};
