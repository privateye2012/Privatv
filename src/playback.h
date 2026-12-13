#pragma once
#include <QObject>
#include <QVariantMap>
#include <QDateTime>

// "A film is on": set from QML while the player is open. Background work
// that uses the network (account sync, update checks, looking for TVs...)
// waits until it is over, so the film has the whole connection.
class Playback : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)

public:
    static Playback *instance() { static Playback p; return &p; }
    static bool isActive() { return instance()->m_active; }

    bool active() const { return m_active; }
    void setActive(bool a)
    {
        if (a == m_active)
            return;
        m_active = a;
        emit activeChanged();
    }

    // What the player shows (title, poster, position...), for the phone.
    Q_INVOKABLE void report(const QVariantMap &info) { m_info = info; }
    static QVariantMap info() { return isActive() ? instance()->m_info : QVariantMap(); }
    // The phone asks the player for something: "toggle", "seek" (to value
    // seconds), "stop".
    void requestControl(const QString &action, double value) { emit control(action, value); }

    // The last key from the remote, keyboard or phone (for "are you still
    // watching?" and the screensaver).
    void touchInput() { m_lastInput = QDateTime::currentMSecsSinceEpoch(); emit input(); }
    Q_INVOKABLE double idleSeconds() const { return (QDateTime::currentMSecsSinceEpoch() - m_lastInput) / 1000.0; }

signals:
    void activeChanged();
    void input();
    void control(const QString &action, double value);

private:
    Playback() = default;
    bool m_active = false;
    QVariantMap m_info;
    qint64 m_lastInput = QDateTime::currentMSecsSinceEpoch();
};
