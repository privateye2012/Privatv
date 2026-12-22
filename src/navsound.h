#pragma once
#include <QObject>
#include <QByteArray>
#include <atomic>
#include <condition_variable>
#include <mutex>
#include <thread>

class Settings;

// Short interface sounds when moving around the menus (arrows), choosing
// (OK) and going back. Played from a worker thread (ALSA; on Android,
// JimmySound.java), so a key press never waits for audio. The output stays
// open, silent, for a few seconds after each: a TV or soundbar on HDMI takes
// longer to wake up than these sounds last, and swallowed them. Off while a film is playing
// ("suppressed", set from QML) and when the "navSounds" setting is off.
// Also the chime of a friend's message (its own setting, "friendSound";
// on Android, the phone's own notification sound).
class NavSound : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool suppressed READ suppressed WRITE setSuppressed NOTIFY suppressedChanged)
    // A trailer is about to play behind the page: let go of the output
    // between sounds (some boxes only let one program at a time use it).
    Q_PROPERTY(bool sharing READ sharing WRITE setSharing NOTIFY sharingChanged)

public:
    enum Kind { Move, Select, Back, Message };
    Q_ENUM(Kind)

    NavSound(Settings *settings, QObject *parent = nullptr);
    ~NavSound() override;

    bool suppressed() const { return m_suppressed; }
    void setSuppressed(bool s);
    bool sharing() const { return m_sharing; }
    void setSharing(bool s);

    // Plays one of the sounds (if enabled). Callable from QML too.
    Q_INVOKABLE void play(int kind);

signals:
    void suppressedChanged();
    void sharingChanged();

protected:
    bool eventFilter(QObject *obj, QEvent *ev) override;

private:
    void run();
    static QByteArray synth(Kind kind);

    Settings *m_settings;
    std::atomic<bool> m_suppressed{false};      // read by the worker too
    bool m_sharing = false;
    QByteArray m_pcm[4];

    std::thread m_thread;
    std::mutex m_mutex;
    std::condition_variable m_cv;
    int m_pending = -1;     // only the latest request is kept
    QString m_device;       // (these three under the mutex)
    bool m_shared = false;
    bool m_quit = false;
};
