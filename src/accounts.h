#pragma once
#include <QJSValue>
#include <QObject>
#include <QVariantMap>

// Account layer. For now there is only the local profile, with no login.
// Every piece of user data already lives under a profile id, so adding a
// real provider later (a PrivaTV server, a Stremio account...) means
// implementing login() for it and syncing the profile folder, without
// changing the rest of the app.
class Accounts : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantMap current READ current NOTIFY currentChanged)
    Q_PROPERTY(QVariantList providers READ providers CONSTANT)
    Q_PROPERTY(bool loginAvailable READ loginAvailable CONSTANT)

public:
    explicit Accounts(QObject *parent = nullptr);

    QVariantMap current() const { return m_current; }
    QVariantList providers() const;
    bool loginAvailable() const { return false; }

    Q_INVOKABLE bool login(const QString &provider, const QString &user, const QString &password);
    Q_INVOKABLE void logout();

signals:
    void currentChanged();

private:
    QVariantMap m_current;
};
