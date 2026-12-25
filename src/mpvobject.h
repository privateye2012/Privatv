#pragma once
#include <QJSValue>
#include <QQuickFramebufferObject>
#include <QElapsedTimer>
#include <QTimer>
#include <QVariant>
#include <atomic>
#include <memory>

class VideoLayer;
struct mpv_handle;

// Video item for QML backed by libmpv (the same engine Stremio uses on
// desktop). mpv draws straight into the scene with OpenGL, so there is no
// extra window and no extra copy of each frame.
//
// On an Android TV the film has a layer of its own under the app instead
// (VideoLayer): the TV's decoder draws to it by itself. The menus and the
// game keep going whatever happens to the film, and 4K costs nothing.
//
// Nothing here waits for mpv: when it stands still (a decoder or the sound
// of a TV that does not answer), the app must not stand still with it.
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
    // The player's page asks for it (a trailer behind a menu stays inside
    // the app). Once, when it is made.
    Q_PROPERTY(bool ownLayer READ layered WRITE setOwnLayer NOTIFY wayChanged)
    // The film is on its own layer, under this item: whatever is behind it
    // in the page (and the window) must be see-through.
    Q_PROPERTY(bool layered READ layered NOTIFY wayChanged)
    // The subtitle to show now, when the layer can only hold the picture
    // (the page draws it). Empty when mpv draws them.
    Q_PROPERTY(QString subText READ subText NOTIFY subTextChanged)
    // How the picture fills its place: "fit" (whole, with black bars), "fill"
    // (cut until there are none) or "stretch".
    Q_PROPERTY(QString fit READ fit WRITE setFit NOTIFY fitChanged)
    // How many times wider than its place the picture is made (1 = just as
    // wide; less, with bars at its sides). The box's mpv measures the
    // subtitles by the picture, and not by the screen. (1 too when that is not
    // so, or when it does not draw them.)
    Q_PROPERTY(double shape READ shape NOTIFY shapeChanged)

public:
    static bool layerSupported();
    bool isAndroidVideo() const;
    void setOwnLayer(bool on);
    bool layered() const { return m_way != InApp; }
    QString subText() const { return m_way == Direct ? m_subText : QString(); }
    QString fit() const { return m_fit; }
    void setFit(const QString &fit);
    double shape() const { return m_shape; }
    explicit MpvObject(QQuickItem *parent = nullptr);
    ~MpvObject() override;

    void placeReady();              // there is where to draw the film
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
    // 1 = as it was made.
    Q_INVOKABLE void setSpeed(double speed);
    // Live TV: start at the newest part of the stream (not a few segments
    // behind) and keep only a short buffer, so it stays live.
    Q_INVOKABLE void setLive(bool live);
    // The headers a link needs ("Name: value"), one by one: a comma inside
    // one ("KHTML, like Gecko") is part of it.
    Q_INVOKABLE void setHeaders(const QStringList &headers);
    Q_INVOKABLE void play(const QString &url, double startSeconds = 0);
    // One that TrailerFinder found: {video, audio, agent, sub, lang}.
    Q_INVOKABLE void playTrailer(const QVariantMap &trailer);
    Q_INVOKABLE void stop();
    Q_INVOKABLE void togglePause();
    Q_INVOKABLE void setPaused(bool paused);
    // Android: the film is there but does not move, or shows nothing:
    // another way to draw it, another decoder, another sound output. False
    // when there is nothing left to try.
    Q_INVOKABLE bool unstick();
    Q_INVOKABLE void seekRelative(double seconds);
    Q_INVOKABLE void seekAbsolute(double seconds);
    Q_INVOKABLE void addSubtitle(const QString &url, const QString &title, const QString &lang);
    Q_INVOKABLE void setTrack(const QString &type, const QVariant &id); // type: aid|sid|vid
    Q_INVOKABLE void command(const QStringList &args);
    Q_INVOKABLE void setProp(const QString &name, const QVariant &value);
    // Calls back with the property's value (undefined if there is none).
    Q_INVOKABLE void ask(const QString &name, const QJSValue &callback);
    // Seconds since the film was opened, moved, paused or resumed: right
    // after that it stops to load, and it is no fault of the source.
    Q_INVOKABLE double sinceJump() const;

    std::shared_ptr<mpv_handle> handle() const { return m_mpv; }
    std::shared_ptr<std::atomic<bool>> stuckFlag() const { return m_stuck; }
    std::shared_ptr<std::atomic<bool>> wantedFlag() const { return m_wanted; }

protected:
    QSGNode *updatePaintNode(QSGNode *node, UpdatePaintNodeData *data) override;
    void geometryChange(const QRectF &now, const QRectF &before) override;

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
    void endOfFile(double at, double length);  // where the film was, of how much
    void playbackError(const QString &message);
    void wayChanged();
    void subTextChanged();
    void fitChanged();
    void shapeChanged();
    // mpv itself no longer answers: only a new player helps.
    void stuck();

private slots:
    void processEvents();

private:
    // InApp: mpv draws inside the app's own scene. Direct: the TV's decoder
    // draws to the layer. Layer: mpv draws to the layer (any kind of video
    // and of subtitle, but more work for the TV).
    enum Way { InApp, Direct, Layer };
    void useWay(Way way);
    void applyWay();
    void layerChanged();
    void placeLayer();
    void setAsync(const char *name, const QString &value);
    void open(const QString &url, double startSeconds);
    void start(const QString &url, double startSeconds);
    void watch();
    void checkPicture();
    void noPicture();
    QString pictureInfo() const;
    void setVideoReady(bool ready);

    std::shared_ptr<mpv_handle> m_mpv;
    std::shared_ptr<QList<std::shared_ptr<void>>> m_surfaces;   // kept until mpv has ended
    std::shared_ptr<std::atomic<bool>> m_stuck = std::make_shared<std::atomic<bool>>(false);
    VideoLayer *m_layer = nullptr;
    Way m_way = InApp;
    QString m_hwdec;                // as in the settings
    QSize m_picture;                // the film's shape
    QString m_subText;
    QString m_fit = QStringLiteral("fit");
    double m_shape = 1;
    void measure();
    bool m_cleanSubs = false;
    bool m_passthrough = false;     // the sound goes to the soundbar as it is
    double m_speed = 1;
    void applyPassthrough();
    QString m_waitingUrl;           // for the layer
    double m_waitingStart = 0;
    QTimer m_layerWait, m_watch, m_pictureCheck;
    QTimer m_placeWait;             // for the app to have where to draw it
    bool m_placeReady = false;
    bool m_loaded = false;                      // the film is open
    bool m_wantsPicture = false;                // mpv was told to show it, and did as told
    std::shared_ptr<std::atomic<bool>> m_letGo = std::make_shared<std::atomic<bool>>(false);  // the layer is going
    int m_unanswered = 0;           // seconds
    bool m_soundTried = false, m_softTried = false, m_backFromLayer = false;
    QHash<quint64, QJSValue> m_asked;
    quint64 m_nextAsk = 0;
    static bool s_noDirect;         // it gave no picture on this TV
    static bool s_noLayer;          // nor did mpv's own drawing on it
    std::shared_ptr<std::atomic<bool>> m_wanted = std::make_shared<std::atomic<bool>>(false);  // a picture to draw
    QSizeF m_placeSize;             // of the place it is drawn in
    double m_position = 0;
    double m_toldPosition = 0;      // by mpv, of whichever film it has open
    quint64 m_loads = 0;            // films ordered so far
    bool m_ordered = false;         // mpv has not answered the last order yet
    qint64 m_entry = 0;             // the number it gave to the last one
    qint64 m_opening = 0;           // and of the one it is opening
    bool wanted(qint64 entry) const { return !m_ordered && entry >= m_entry; }
    QElapsedTimer m_sinceJump;
    double m_lastPosition = 0, m_lastDuration = 0;     // (kept when the film ends)
    double m_saidPosition = 0;      // the last one told to the screen
    QElapsedTimer m_saidAt;
    QTimer m_positionLate;
    QTimer m_tracksLate;
    void sayPosition();
    Q_INVOKABLE void frameComing();
    double m_duration = 0;
    bool m_paused = false;
    bool m_buffering = false;
    bool m_pausedForCache = false;
    bool m_live = false;
    static bool s_noHwdec;          // this TV's (or box's) decoder gave no picture
    QString m_cacheSecs = QStringLiteral("30");
    int m_bufferingPercent = 0;
    double m_cachedUntil = 0;
    bool m_idle = true;
    QVariantList m_tracks;
    QString m_hwdecCurrent;
    bool m_videoReady = false;
};
