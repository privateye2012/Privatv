#pragma once
#include <QObject>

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

signals:
    void activeChanged();

private:
    Playback() = default;
    bool m_active = false;
};
