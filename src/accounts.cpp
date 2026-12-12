#include "accounts.h"

Accounts::Accounts(QObject *parent) : QObject(parent)
{
    m_current = {{"id", "local"}, {"name", "Local"}, {"provider", "local"}, {"signedIn", false}};
}

QVariantList Accounts::providers() const
{
    return {
        QVariantMap{{"id", "local"}, {"name", "Local"}, {"available", true}},
    };
}

bool Accounts::login(const QString &provider, const QString &user, const QString &password)
{
    // No provider supports login yet.
    Q_UNUSED(provider)
    Q_UNUSED(user)
    Q_UNUSED(password)
    return false;
}

void Accounts::logout()
{
    m_current = {{"id", "local"}, {"name", "Local"}, {"provider", "local"}, {"signedIn", false}};
    emit currentChanged();
}
