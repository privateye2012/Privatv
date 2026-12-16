#pragma once
#include <QHash>
#include <QJSValue>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <functional>

class Accounts;
class QJSEngine;
class QNetworkAccessManager;
class Settings;

// Jimmy's arcade: the monthly ranking of each game, kept in Firestore.
//
//   boards/<yyyy-mm>_<game>/scores/<uid>   name, score, level, ticks, won, at
//   boards/<yyyy-mm>_<game>/replays/<uid>  seed, inputs, ... (to watch it again)
//   winners/<yyyy-mm>_<game>               the winner of a past month
//   members/<uid>                          prizes won (written by the admin)
//   config/public                          sponsor, prize, support, organizer (console only)
//   admins/<uid>                           who may give the prizes
//
// Only each person's best of the month is kept; the rules (config/
// firestore.rules) check the month, the numbers and that the replay goes
// with the score. Everyone plays the same course in a month (the seed comes
// from the month), so only skill counts. The first of each game at the end
// of the month wins the prize set in config/public (if any): the admin
// watches the winner's game (it replays exactly) and gives it from the app.
class Arcade : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString month READ month NOTIFY monthChanged)           // "2026-12" (UTC)
    Q_PROPERTY(QString lastMonth READ lastMonth NOTIFY monthChanged)
    Q_PROPERTY(int daysLeft READ daysLeft NOTIFY monthChanged)
    Q_PROPERTY(qint64 endsAt READ endsAt NOTIFY monthChanged)
    Q_PROPERTY(bool online READ online NOTIFY accountChanged)          // scores go to the ranking
    Q_PROPERTY(bool isAdmin READ isAdmin NOTIFY accountChanged)
    Q_PROPERTY(int prizes READ prizes NOTIFY accountChanged)          // prizes won by this account
    // config/public: prize, sponsorName, sponsorText, sponsorUrl, sponsorUntil,
    // supportText, supportUrl, supportMbway, organizer, contact. Empty: not set.
    // The support* ones also come from config/support.json (built in) or
    // /etc/privatv/support.json; Firestore's, when set, win.
    Q_PROPERTY(QVariantMap config READ config NOTIFY configChanged)
    Q_PROPERTY(bool sponsored READ sponsored NOTIFY configChanged)     // a sponsor, not past its date
    Q_PROPERTY(bool canSupport READ canSupport NOTIFY configChanged)   // a way to donate is set
    // The online ranking is off unless config/public has ranking = true:
    // then nothing of the arcade goes to Firestore, records stay on the box.
    Q_PROPERTY(bool rankingOn READ rankingOn NOTIFY configChanged)
    Q_PROPERTY(bool limited READ limited NOTIFY limitedChanged)        // Firestore's free daily quota is used up
    Q_PROPERTY(QString playerName READ playerName NOTIFY nameChanged)
    Q_PROPERTY(QString uid READ uid NOTIFY accountChanged)
    Q_PROPERTY(int revision READ revision NOTIFY changed)              // a ranking changed

public:
    Arcade(Settings *settings, Accounts *accounts, QNetworkAccessManager *nam, QObject *parent = nullptr);
    void setEngine(QJSEngine *engine) { m_engine = engine; }

    QString month() const;
    QString lastMonth() const;
    int daysLeft() const;
    qint64 endsAt() const;
    bool online() const;
    bool isAdmin() const { return m_admin; }
    int prizes() const { return m_prizes; }
    QVariantMap config() const;
    bool sponsored() const;
    bool canSupport() const;
    bool rankingOn() const;
    bool limited() const { return m_limited; }
    QString playerName() const;
    QString uid() const;
    int revision() const { return m_revision; }

    // Best of this month on this profile (also when not signed in).
    Q_INVOKABLE int localBest(const QString &game) const;
    // Best ever on this profile.
    Q_INVOKABLE int record(const QString &game) const;
    // A game played while a film opened (not the month's course, so not
    // for the ranking): only the profile's record.
    Q_INVOKABLE void keepRecord(const QString &game, int score) { saveLocal(game, score); }

    // The first `limit` of a game in a month: callback([{uid, name, score,
    // level, won, at, me}]), best first. Kept for 2 minutes unless fresh.
    Q_INVOKABLE void top(const QString &game, const QString &month, int limit, bool fresh, const QJSValue &callback);
    // Mine this month: callback({score, level, rank}) (rank 0: none).
    Q_INVOKABLE void mine(const QString &game, const QJSValue &callback);
    // A game that ended: result {score, level, ticks, seed, inputs, ver, won}.
    // callback({ok, record, online, rank, error}); record: a new best.
    Q_INVOKABLE void submit(const QString &game, const QVariantMap &result, const QJSValue &callback);
    // To watch again: callback({ok, seed, inputs, ticks, score, level, ver}).
    Q_INVOKABLE void replay(const QString &month, const QString &game, const QString &uid, const QJSValue &callback);
    // The winners of a month: callback([{game, uid, name, score}]).
    Q_INVOKABLE void winners(const QString &month, const QJSValue &callback);
    // Admin: give the month's prize to the first of a game. callback({ok, error}).
    Q_INVOKABLE void award(const QString &month, const QString &game, const QString &uid, const QString &name,
                           int score, const QJSValue &callback);
    // The name shown in the ranking (2 to 20 letters).
    Q_INVOKABLE bool setPlayerName(const QString &name);
    Q_INVOKABLE QString randomName() const;
    Q_INVOKABLE void refreshAccount();
    Q_INVOKABLE void loadConfig();

signals:
    void monthChanged();
    void accountChanged();
    void nameChanged();
    void changed();
    void configChanged();
    void limitedChanged();

private:
    using Reply = std::function<void(int status, const QJsonDocument &doc)>;
    void send(const QByteArray &verb, const QString &url, const QJsonObject *body, const QString &token, Reply done);
    void call(const QJSValue &callback, const QVariant &value);
    QString docName(const QString &path) const;    // projects/p/databases/(default)/documents/<path>
    QString board(const QString &game, const QString &month) const { return month + QLatin1Char('_') + game; }
    void count(const QString &game, int score, std::function<void(int)> done);
    void saveLocal(const QString &game, int score);
    QString defaultName() const;
    static QVariantMap fromFields(const QJsonObject &fields);
    static QJsonObject value(const QVariant &v);

    Settings *m_settings;
    Accounts *m_accounts;
    QNetworkAccessManager *m_nam;
    QJSEngine *m_engine = nullptr;
    bool m_admin = false;
    int m_prizes = 0;
    QVariantMap m_config;
    QVariantMap m_support;          // support.json: how to donate, without Firestore
    bool m_sponsored = false;
    bool m_limited = false;
    int m_revision = 0;
    QString m_month;
    QTimer m_clock;
    struct Cached { qint64 at = 0; QVariantList rows; };
    QHash<QString, Cached> m_cache;
};
