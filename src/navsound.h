#pragma once
#include <QObject>
#include <QByteArray>
#include <condition_variable>
#include <mutex>
#include <thread>

class Settings;

// Short interface sounds when moving around the menus (arrows), choosing
// (OK) and going back. Played straight to ALSA from a worker thread, so a
// key press never waits for audio. Off while a film is playing
// ("suppressed", set from QML) and when the "navSounds" setting is off.
// Also the chime of a friend's message (its own setting, "friendSound";
// on Android, the phone's own notification sound).
class NavSound : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool suppressed READ suppressed WRITE setSuppressed NOTIFY suppressedChanged)

public:
    enum Kind { Move, Select, Back, Message };
    Q_ENUM(Kind)

    NavSound(Settings *settings, QObject *parent = nullptr);
    ~NavSound() override;

    bool suppressed() const { return m_suppressed; }
    void setSuppressed(bool s);

    // Plays one of the sounds (if enabled). Callable from QML too.
    Q_INVOKABLE void play(int kind);

signals:
    void suppressedChanged();

protected:
    bool eventFilter(QObject *obj, QEvent *ev) override;

private:
    void run();
    static QByteArray synth(Kind kind);

    Settings *m_settings;
    bool m_suppressed = false;
    QByteArray m_pcm[4];

    std::thread m_thread;
    std::mutex m_mutex;
    std::condition_variable m_cv;
    int m_pending = -1;     // only the latest request is kept
    bool m_quit = false;
};
