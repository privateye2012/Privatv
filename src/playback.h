#pragma once
#include <QObject>
#include <QVariantMap>

// "A film is on": set from QML while the player is open. Background work
// that uses the network (account sync, update checks, looking for TVs...)
// waits until it is over, so the film has the whole connection.
class Playback : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)
    // A game is on: a phone turns sideways and stays lit, as for a film.
    Q_PROPERTY(bool sideways READ sideways WRITE setSideways NOTIFY sidewaysChanged)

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

    static bool isSideways() { return instance()->m_sideways; }
    bool sideways() const { return m_sideways; }
    void setSideways(bool s)
    {
        if (s == m_sideways)
            return;
        m_sideways = s;
        emit sidewaysChanged();
    }

    // What the player shows (title, poster, position...), for the phone.
    Q_INVOKABLE void report(const QVariantMap &info) { m_info = info; }
    static QVariantMap info() { return isActive() ? instance()->m_info : QVariantMap(); }
    // The phone asks the player for something: "toggle", "seek" (to value
    // seconds), "stop".
    void requestControl(const QString &action, double value) { emit control(action, value); }


signals:
    void activeChanged();
    void sidewaysChanged();
    void control(const QString &action, double value);

private:
    Playback() = default;
    bool m_active = false;
    bool m_sideways = false;
    QVariantMap m_info;
};
