#pragma once
#include <QQuickFramebufferObject>
#include <QVariant>
#include <memory>

struct mpv_handle;

// Video item for QML backed by libmpv (the same engine Stremio uses on
// desktop). mpv draws straight into the scene with OpenGL, so there is no
// extra window and no extra copy of each frame.
class MpvObject : public QQuickFramebufferObject
{
    Q_OBJECT
    Q_PROPERTY(double position READ position NOTIFY positionChanged)
    Q_PROPERTY(double duration READ duration NOTIFY durationChanged)
    Q_PROPERTY(bool paused READ paused NOTIFY pausedChanged)
    Q_PROPERTY(bool buffering READ buffering NOTIFY bufferingChanged)
    Q_PROPERTY(int bufferingPercent READ bufferingPercent NOTIFY bufferingChanged)
    // End of what is already loaded ahead, in seconds of the video.
    Q_PROPERTY(double cachedUntil READ cachedUntil NOTIFY cachedUntilChanged)
    Q_PROPERTY(bool idle READ idle NOTIFY idleChanged)
    Q_PROPERTY(QVariantList tracks READ tracks NOTIFY tracksChanged)
    Q_PROPERTY(QString hwdecCurrent READ hwdecCurrent NOTIFY hwdecCurrentChanged)
    // True once the video output shows frames (until then: loading screen).
    Q_PROPERTY(bool videoReady READ videoReady NOTIFY videoReadyChanged)
    Q_PROPERTY(bool androidVideo READ isAndroidVideo CONSTANT)

public:
    bool isAndroidVideo() const;
    explicit MpvObject(QQuickItem *parent = nullptr);
    ~MpvObject() override;

    Renderer *createRenderer() const override;

    double position() const { return m_position; }
    double duration() const { return m_duration; }
    bool paused() const { return m_paused; }
    bool buffering() const { return m_buffering; }
    int bufferingPercent() const { return m_bufferingPercent; }
    double cachedUntil() const { return m_cachedUntil; }
    bool idle() const { return m_idle; }
    QVariantList tracks() const { return m_tracks; }
    QString hwdecCurrent() const { return m_hwdecCurrent; }
    bool videoReady() const { return m_videoReady; }

    Q_INVOKABLE void applySettings(const QVariantMap &s);
    // Clearer voices: "off", "clear" or "night" (also quiets loud scenes).
    Q_INVOKABLE void setVoice(const QString &mode);
    // Live TV: start at the newest part of the stream (not a few segments
    // behind) and keep only a short buffer, so it stays live.
    Q_INVOKABLE void setLive(bool live);
    // The headers a link needs ("Name: value"), one by one: a comma inside
    // one ("KHTML, like Gecko") is part of it.
    Q_INVOKABLE void setHeaders(const QStringList &headers);
    Q_INVOKABLE void play(const QString &url, double startSeconds = 0);
    Q_INVOKABLE void stop();
    Q_INVOKABLE void togglePause();
    Q_INVOKABLE void setPaused(bool paused);
    // Android: the film is there but does not move; another way (1, 2...).
    // False when there is nothing left to try.
    Q_INVOKABLE bool unstick(int step);
    Q_INVOKABLE void seekRelative(double seconds);
    Q_INVOKABLE void seekAbsolute(double seconds);
    Q_INVOKABLE void addSubtitle(const QString &url, const QString &title, const QString &lang);
    Q_INVOKABLE void setTrack(const QString &type, const QVariant &id); // type: aid|sid|vid
    Q_INVOKABLE void command(const QStringList &args);
    Q_INVOKABLE void setProp(const QString &name, const QVariant &value);
    Q_INVOKABLE QVariant getProp(const QString &name) const;

    std::shared_ptr<mpv_handle> handle() const { return m_mpv; }

signals:
    void positionChanged();
    void durationChanged();
    void pausedChanged();
    void bufferingChanged();
    void cachedUntilChanged();
    void idleChanged();
    void tracksChanged();
    void hwdecCurrentChanged();
    void videoReadyChanged();
    void fileLoaded();
    void endOfFile();
    void playbackError(const QString &message);

private slots:
    void processEvents();

private:
    std::shared_ptr<mpv_handle> m_mpv;
    double m_position = 0;
    double m_duration = 0;
    bool m_paused = false;
    bool m_buffering = false;
    bool m_pausedForCache = false;
    bool m_live = false;
    static bool s_noHwdec;          // Android: this TV's decoder gave no picture
    QString m_cacheSecs = QStringLiteral("30");
    int m_bufferingPercent = 0;
    double m_cachedUntil = 0;
    bool m_idle = true;
    QVariantList m_tracks;
    QString m_hwdecCurrent;
    bool m_videoReady = false;
};
