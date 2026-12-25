#include <cmath>
#include "mpvobject.h"
#include "diagnostics.h"
#include "subclean.h"
#include "videolayer.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QOpenGLContext>
#include <QStandardPaths>
#include <QOpenGLFramebufferObject>
#include <QOpenGLFunctions>
#include <QQuickOpenGLUtils>
#include <QPointer>
#include <QSet>
#include <QQuickWindow>
#include <QSGNode>
#include <mpv/client.h>
#include <mpv/render_gl.h>
#include <condition_variable>
#include <mutex>
#include <thread>

// Android (or, to try the same on a PC, PRIVATV_ANDROID_VIDEO=1).
static bool androidVideo()
{
#ifdef Q_OS_ANDROID
    return true;
#else
    static const bool on = qEnvironmentVariableIsSet("PRIVATV_ANDROID_VIDEO");
    return on;
#endif
}

namespace {

enum ObservedProp : uint64_t {
    PropTimePos = 1,
    PropDuration,
    PropPause,
    PropPausedForCache,
    PropCacheState,
    PropIdle,
    PropTrackList,
    PropHwdec,
    PropVoConfigured,
    PropCacheTime,
    PropWidth,
    PropHeight,
    PropSubText,
    AskAlive = 100,
    AskPicture,
    ToldPicture,
    AskChosen,
    AskFirst = 1000,        // and on: MpvObject::ask()
    LoadReply = 1ull << 40, // and on: MpvObject::start()
};

QVariant nodeToVariant(const mpv_node *n)
{
    switch (n->format) {
    case MPV_FORMAT_STRING:
        return QString::fromUtf8(n->u.string);
    case MPV_FORMAT_FLAG:
        return n->u.flag != 0;
    case MPV_FORMAT_INT64:
        return QVariant::fromValue<qlonglong>(n->u.int64);
    case MPV_FORMAT_DOUBLE:
        return n->u.double_;
    case MPV_FORMAT_NODE_ARRAY: {
        QVariantList list;
        for (int i = 0; i < n->u.list->num; ++i)
            list.append(nodeToVariant(&n->u.list->values[i]));
        return list;
    }
    case MPV_FORMAT_NODE_MAP: {
        QVariantMap map;
        for (int i = 0; i < n->u.list->num; ++i)
            map.insert(QString::fromUtf8(n->u.list->keys[i]), nodeToVariant(&n->u.list->values[i]));
        return map;
    }
    default:
        return {};
    }
}

// The tracks, with only what is used of the thirty things mpv says of each:
// the pages look at them many times.
QVariantList tracksOf(const mpv_node *n)
{
    static const QSet<QByteArray> used{"id", "type", "title", "lang", "selected", "external", "external-filename", "codec", "albumart", "image",
                                       "demux-w", "demux-h", "demux-fps", "demux-channel-count", "dolby-vision-profile"};
    QVariantList out;
    if (n->format != MPV_FORMAT_NODE_ARRAY)
        return out;
    for (int i = 0; i < n->u.list->num; ++i) {
        const mpv_node &t = n->u.list->values[i];
        QVariantMap m;
        for (int k = 0; t.format == MPV_FORMAT_NODE_MAP && k < t.u.list->num; ++k)
            if (used.contains(QByteArray::fromRawData(t.u.list->keys[k], qsizetype(qstrlen(t.u.list->keys[k])))))
                m.insert(QString::fromUtf8(t.u.list->keys[k]), nodeToVariant(&t.u.list->values[k]));
        out.append(m);
    }
    return out;
}

void *getProcAddress(void *, const char *name)
{
    QOpenGLContext *ctx = QOpenGLContext::currentContext();
    return ctx ? reinterpret_cast<void *>(ctx->getProcAddress(QByteArray(name))) : nullptr;
}

class MpvRenderer : public QQuickFramebufferObject::Renderer
{
public:
    explicit MpvRenderer(MpvObject *item)
        : m_item(item), m_mpv(item->handle()), m_stuck(item->stuckFlag()), m_wanted(item->wantedFlag()) {}

    // The film's next pictures, drawn as part of the frame that is already
    // being made: see MpvObject::updatePaintNode().
    void synchronize(QQuickFramebufferObject *item) override
    {
        if (item->window() == m_window)
            return;
        QObject::disconnect(m_link);
        m_window = item->window();
        m_link = QObject::connect(m_window, &QQuickWindow::beforeRendering, &m_here, [this] {
            if (!m_wanted->exchange(false) || !framebufferObject())
                return;
            framebufferObject()->bind();
            render();
            QOpenGLFramebufferObject::bindDefault();
        }, Qt::DirectConnection);
    }

    ~MpvRenderer() override
    {
        // The render context must go before the mpv core; m_mpv keeps the
        // core alive until this point even if the item is already gone.
        // (That waits for mpv: one that no longer answers is left behind.)
        if (m_ctx && !*m_stuck)
            mpv_render_context_free(m_ctx);
        else if (m_ctx)
            new std::shared_ptr<mpv_handle>(m_mpv);
    }

    QOpenGLFramebufferObject *createFramebufferObject(const QSize &size) override
    {
        if (!m_ctx) {
            mpv_opengl_init_params gl{getProcAddress, nullptr};
            mpv_render_param params[] = {
                {MPV_RENDER_PARAM_API_TYPE, const_cast<char *>(MPV_RENDER_API_TYPE_OPENGL)},
                {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl},
                {MPV_RENDER_PARAM_INVALID, nullptr},
            };
            if (mpv_render_context_create(&m_ctx, m_mpv.get(), params) < 0) {
                qWarning("PrivaTV: could not create the mpv render context");
                m_ctx = nullptr;
            } else {
                mpv_render_context_set_update_callback(m_ctx, &MpvRenderer::onUpdate, this);
            }
            if (m_item)
                QMetaObject::invokeMethod(m_item, &MpvObject::placeReady, Qt::QueuedConnection);
        }
        return QQuickFramebufferObject::Renderer::createFramebufferObject(size);
    }

    void render() override
    {
        if (!m_ctx)
            return;
        QQuickWindow *win = m_item ? m_item->window() : nullptr;
        if (win)
            win->beginExternalCommands();
        // mpv counts on OpenGL as it is at the start. What Qt drew last may
        // leave it mixing colours: with dark words last (the chosen line of a
        // menu) the film came out nearly black.
        QQuickOpenGLUtils::resetOpenGLState();
        if (QOpenGLContext *gl = QOpenGLContext::currentContext())
            gl->functions()->glDisable(GL_CULL_FACE);
        QOpenGLFramebufferObject *fbo = framebufferObject();
        mpv_opengl_fbo mpfbo{static_cast<int>(fbo->handle()), fbo->width(), fbo->height(), 0};
        int flipY = 0;
        int wait = 0;
        mpv_render_param params[] = {
            {MPV_RENDER_PARAM_OPENGL_FBO, &mpfbo},
            {MPV_RENDER_PARAM_FLIP_Y, &flipY},
            // By default this waits until it is time to show the frame,
            // and the whole app with it: on a TV or a box with a slow
            // processor it stood still. (The other half: video-timing-offset, below.)
            {MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &wait},
            {MPV_RENDER_PARAM_INVALID, nullptr},
        };
        Diagnostics::drawingVideo(true);
        mpv_render_context_render(m_ctx, params);
        Diagnostics::drawingVideo(false);
        if (win)
            win->endExternalCommands();
    }

private:
    static void onUpdate(void *ctx)
    {
        auto *self = static_cast<MpvRenderer *>(ctx);
        QMetaObject::invokeMethod(self->m_item.data(), "frameComing", Qt::QueuedConnection);
    }

    QPointer<MpvObject> m_item;
    std::shared_ptr<mpv_handle> m_mpv;
    std::shared_ptr<std::atomic<bool>> m_stuck, m_wanted;
    mpv_render_context *m_ctx = nullptr;
    QPointer<QQuickWindow> m_window;
    QMetaObject::Connection m_link;
    QObject m_here;             // lives and dies with the drawing thread's side
};

} // namespace

bool MpvObject::s_noHwdec = false;
bool MpvObject::s_noDirect = false;
bool MpvObject::s_noLayer = false;

bool MpvObject::layerSupported() { return androidVideo() && VideoLayer::supported(); }

MpvObject::MpvObject(QQuickItem *parent) : QQuickFramebufferObject(parent)
{
    mpv_handle *h = mpv_create();
    if (!h)
        qFatal("PrivaTV: mpv_create failed");
    // Ending can take a while (closing the sound, the decoder...) and the
    // last to let go is the app or what draws it: neither waits for it.
    m_surfaces = std::make_shared<QList<std::shared_ptr<void>>>();
    m_mpv.reset(h, [surfaces = m_surfaces](mpv_handle *p) {
        if (QCoreApplication::closingDown() || !QCoreApplication::instance())
            mpv_terminate_destroy(p);
        else
            std::thread([p, surfaces] { mpv_terminate_destroy(p); surfaces->clear(); }).detach();
    });

    mpv_set_option_string(h, "vo", "libmpv");
    // PRIVATV_MPV_DEBUG=1 prints mpv's own log, to diagnose playback.
    const bool debug = qEnvironmentVariableIsSet("PRIVATV_MPV_DEBUG");
    mpv_set_option_string(h, "terminal", debug ? "yes" : "no");
    mpv_set_option_string(h, "msg-level", debug ? "all=v" : "all=warn");
    mpv_set_option_string(h, "osc", "no");
    mpv_set_option_string(h, "input-default-bindings", "no");
    mpv_set_option_string(h, "input-vo-keyboard", "no");
    mpv_set_option_string(h, "keep-open", "no");
    mpv_set_option_string(h, "network-timeout", "20");
    // Keep RAM use low on a 2 GB box.
    mpv_set_option_string(h, "demuxer-max-bytes", "64MiB");
    mpv_set_option_string(h, "demuxer-max-back-bytes", "16MiB");
    mpv_set_option_string(h, "cache", "yes");
    // Start sooner: probe the stream for less time (network sources and
    // torrents spend seconds here otherwise) and only wait for a little
    // data before the first frame.
    mpv_set_option_string(h, "demuxer-lavf-analyzeduration", "1");
    mpv_set_option_string(h, "cache-pause-initial", "no");
    mpv_set_option_string(h, "cache-pause-wait", "2");
    // YouTube is only for trailers: do not ask yt-dlp about other links.
    mpv_set_option_string(h, "script-opts", "ytdl_hook-try_ytdl_first=no");
    // mpv's own little programs (each one a thread, started with every film)
    // that this app has no use for. (Those a version does not have: ignored.)
    for (const char *o : {"load-stats-overlay", "load-osd-console", "load-console", "load-auto-profiles", "load-select",
                          "load-positioning", "load-commands", "load-context-menu"})
        mpv_set_option_string(h, o, "no");
#ifdef Q_OS_ANDROID
    mpv_set_option_string(h, "ytdl", "no");      // (there is no yt-dlp there)
#endif
    mpv_set_option_string(h, "video-timing-offset", "0");
    // PRIVATV_MPV_AO=null: play without sound (machines with no audio device).
    if (qEnvironmentVariableIsSet("PRIVATV_MPV_AO"))
        mpv_set_option_string(h, "ao", qgetenv("PRIVATV_MPV_AO").constData());
#ifdef Q_OS_ANDROID
    // Android's own audio output (AudioTrack also sends AC3/DTS to a soundbar).
    mpv_set_option_string(h, "ao", "audiotrack,opensles");
    // Android has no fontconfig: libass finds no font and the subtitles
    // load but draw nothing. Give mpv one of the phone's own fonts as its
    // default (subfont.ttf in its config folder), as mpv-android does.
    {
        const QString dir = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + QStringLiteral("/mpv");
        QDir().mkpath(dir + QStringLiteral("/fonts"));
        const QString font = dir + QStringLiteral("/subfont.ttf");
        if (!QFile::exists(font) || QFileInfo(font).size() == 0) {
            QStringList tries;
            for (const char *f : {"Roboto-Regular.ttf", "RobotoStatic-Regular.ttf", "NotoSans-Regular.ttf",
                                  "DroidSans.ttf", "Roboto-Medium.ttf"})
                tries << QStringLiteral("/system/fonts/") + QLatin1String(f);
            // Phones without those names: any plain (not bold or italic) font.
            for (const QFileInfo &fi : QDir(QStringLiteral("/system/fonts")).entryInfoList({"*Regular.ttf", "*.ttf"}, QDir::Files))
                if (!fi.fileName().contains(QLatin1String("Emoji")) && !fi.fileName().contains(QLatin1String("Bold"))
                    && !fi.fileName().contains(QLatin1String("Italic")))
                    tries << fi.absoluteFilePath();
            for (const QString &src : std::as_const(tries)) {
                if (QFileInfo(src).size() > 10000) {
                    QFile::remove(font);
                    QFile::copy(src, font);
                    QFile::copy(src, dir + QStringLiteral("/fonts/") + QFileInfo(src).fileName());
                    if (QFileInfo(font).size() > 0)
                        break;
                }
            }
        }
        mpv_set_option_string(h, "config", "yes");
        mpv_set_option_string(h, "config-dir", dir.toUtf8().constData());
        mpv_set_option_string(h, "sub-fonts-dir", (dir + QStringLiteral("/fonts")).toUtf8().constData());
        // No fontconfig on Android: libass then uses only that folder and
        // subfont.ttf, instead of looking for a system it cannot find.
        mpv_set_option_string(h, "sub-font-provider", "none");
        if (!QFile::exists(font))
            qWarning("PrivaTV: no font found for the subtitles");
    }
    // mpv's warnings into the app's log (Definições → Sobre → Diagnóstico).
    mpv_request_log_messages(h, debug ? "v" : "warn");
#endif

    if (mpv_initialize(h) < 0)
        qFatal("PrivaTV: mpv_initialize failed");

    mpv_observe_property(h, PropTimePos, "time-pos", MPV_FORMAT_DOUBLE);
    mpv_observe_property(h, PropDuration, "duration", MPV_FORMAT_DOUBLE);
    mpv_observe_property(h, PropPause, "pause", MPV_FORMAT_FLAG);
    mpv_observe_property(h, PropPausedForCache, "paused-for-cache", MPV_FORMAT_FLAG);
    mpv_observe_property(h, PropCacheState, "cache-buffering-state", MPV_FORMAT_INT64);
    mpv_observe_property(h, PropIdle, "idle-active", MPV_FORMAT_FLAG);
    mpv_observe_property(h, PropTrackList, "track-list", MPV_FORMAT_NODE);
    mpv_observe_property(h, PropWidth, "dwidth", MPV_FORMAT_INT64);
    mpv_observe_property(h, PropHeight, "dheight", MPV_FORMAT_INT64);
    mpv_observe_property(h, PropHwdec, "hwdec-current", MPV_FORMAT_STRING);
    mpv_observe_property(h, PropVoConfigured, "vo-configured", MPV_FORMAT_FLAG);
    // How far the video is already loaded (seconds, in film time).
    mpv_observe_property(h, PropCacheTime, "demuxer-cache-time", MPV_FORMAT_DOUBLE);

    mpv_set_wakeup_callback(h, [](void *ctx) {
        QMetaObject::invokeMethod(static_cast<MpvObject *>(ctx), "processEvents", Qt::QueuedConnection);
    }, this);

    m_positionLate.setInterval(400);
    m_positionLate.setSingleShot(true);
    connect(&m_positionLate, &QTimer::timeout, this, [this] {
        if (m_position != m_saidPosition && m_saidAt.elapsed() >= 400)
            sayPosition();
    });
    m_saidAt.start();
    m_tracksLate.setInterval(60);
    m_tracksLate.setSingleShot(true);
    connect(&m_tracksLate, &QTimer::timeout, this, &MpvObject::tracksChanged);
    m_watch.setInterval(1000);
    connect(&m_watch, &QTimer::timeout, this, &MpvObject::watch);
    m_watch.start();
}

MpvObject::~MpvObject()
{
    // Stop callbacks into this object; the core itself is released when the
    // renderer lets go of its reference.
    mpv_set_wakeup_callback(m_mpv.get(), nullptr, nullptr);
    command({"stop"});
}

// ------------------------------------------------------------ the layer

void MpvObject::setOwnLayer(bool on)
{
    if (!on || m_layer || !layerSupported() || (s_noDirect && s_noLayer))
        return;
    m_way = s_noDirect ? Layer : Direct;
    mpv_handle *h = m_mpv.get();
    setAsync("vo", QStringLiteral("null"));
    mpv_observe_property(h, PropSubText, "sub-text", MPV_FORMAT_STRING);
    m_placeWait.setSingleShot(true);
    m_placeWait.setInterval(1500);
    connect(&m_placeWait, &QTimer::timeout, this, &MpvObject::placeReady);
    m_layerWait.setSingleShot(true);
    m_layerWait.setInterval(4000);
    connect(&m_layerWait, &QTimer::timeout, this, [this] {
        qWarning("vídeo: a TV não deu a camada para o filme; dentro da app");
        s_noDirect = s_noLayer = true;
        useWay(InApp);
    });
    // The layer goes (the app left the screen): mpv must have let go of it
    // by the time this returns, but a mpv that does not answer must not
    // hold Android up either.
    std::weak_ptr<mpv_handle> weak = m_mpv;
    m_layer = new VideoLayer([weak, letGo = m_letGo] {
        *letGo = true;
        struct Done { std::mutex m; std::condition_variable c; bool yes = false; };
        auto done = std::make_shared<Done>();
        std::thread([weak, done] {
            if (auto mpv = weak.lock()) {
                int yes = 1;
                mpv_set_property(mpv.get(), "pause", MPV_FORMAT_FLAG, &yes);
                mpv_set_property_string(mpv.get(), "vid", "no");
                mpv_set_property_string(mpv.get(), "vo", "null");
            }
            std::lock_guard<std::mutex> lock(done->m);
            done->yes = true;
            done->c.notify_all();
        }).detach();
        std::unique_lock<std::mutex> lock(done->m);
        done->c.wait_for(lock, std::chrono::milliseconds(1000), [done] { return done->yes; });
    }, this);
    m_surfaces->append(m_layer->stays());
    connect(m_layer, &VideoLayer::changed, this, &MpvObject::layerChanged);
    m_pictureCheck.setSingleShot(true);
    m_pictureCheck.setInterval(400);
    connect(&m_pictureCheck, &QTimer::timeout, this, &MpvObject::checkPicture);
    emit wayChanged();
}

QSGNode *MpvObject::updatePaintNode(QSGNode *node, UpdatePaintNodeData *data)
{
    if (m_way != InApp)
        return nullptr;
    // Qt asks for one more frame of the whole screen each time it goes
    // through here, so each picture of the film cost two: it only prepares
    // the place (the first time, and for another size), and the renderer
    // puts the next pictures there by itself.
    const QSizeF size = QSizeF(width(), height()) * window()->effectiveDevicePixelRatio();
    if (node && size == m_placeSize) {
        *m_wanted = true;
        node->markDirty(QSGNode::DirtyMaterial);
        return node;
    }
    m_placeSize = size;
    *m_wanted = false;
    return QQuickFramebufferObject::updatePaintNode(node, data);
}

void MpvObject::geometryChange(const QRectF &now, const QRectF &before)
{
    QQuickFramebufferObject::geometryChange(now, before);
    placeLayer();
    measure();
}

void MpvObject::measure()
{
    // (Since 0.38 by the screen: nothing to make up for.)
    static const bool byPicture = mpv_client_api_version() < MPV_MAKE_VERSION(2, 3);
    double shape = 1;
    if (byPicture && m_way != Direct && m_fit != QLatin1String("stretch") && !m_picture.isEmpty() && width() > 0 && height() > 0)
        shape = (double(m_picture.width()) / m_picture.height()) / (width() / height());
    if (qAbs(shape - m_shape) < 0.005)
        return;
    m_shape = shape;
    emit shapeChanged();
}

// Where the picture goes: the TV's decoder fills the layer, so the layer
// takes the film's shape; mpv draws its own black bars.
void MpvObject::placeLayer()
{
    if (!m_layer || !window() || width() < 1 || height() < 1)
        return;
    QRectF r = mapRectToScene(QRectF(0, 0, width(), height()));
    if (m_way == Direct && !m_picture.isEmpty()) {
        const QSizeF s = QSizeF(m_picture).scaled(r.size(), m_fit == QLatin1String("fill") ? Qt::KeepAspectRatioByExpanding
                                                            : m_fit == QLatin1String("stretch") ? Qt::IgnoreAspectRatio : Qt::KeepAspectRatio);
        r = QRectF(r.center() - QPointF(s.width() / 2, s.height() / 2), s);
    }
    const qreal d = window()->effectiveDevicePixelRatio();
    m_layer->place(QRectF(r.topLeft() * d, r.size() * d).toRect());
}

void MpvObject::setFit(const QString &fit)
{
    if (fit == m_fit)
        return;
    m_fit = fit;
    setAsync("panscan", fit == QLatin1String("fill") ? QStringLiteral("1") : QStringLiteral("0"));
    setAsync("keepaspect", fit == QLatin1String("stretch") ? QStringLiteral("no") : QStringLiteral("yes"));
    placeLayer();
    measure();
    emit fitChanged();
}

void MpvObject::setSpeed(double speed)
{
    m_speed = qBound(0.25, speed, 4.0);
    applyPassthrough();
    setAsync("speed", QString::number(m_speed));
}

// Dolby and DTS go to the soundbar whole: faster or slower they cannot.
void MpvObject::applyPassthrough()
{
    setAsync("audio-spdif", m_passthrough && qFuzzyCompare(m_speed, 1) ? QStringLiteral("ac3,eac3,dts,dts-hd,truehd") : QString());
}

void MpvObject::layerChanged()
{
    if (m_way == InApp)
        return;
    if (!m_layer->surface())
        return;             // (already let go of)
    if (m_way == Layer)
        setAsync("android-surface-size", QStringLiteral("%1x%2").arg(m_layer->size().width()).arg(m_layer->size().height()));
    if (m_surfaces->last() == m_layer->holds())
        return;             // only its size
    m_layerWait.stop();
    m_surfaces->append(m_layer->holds());
    applyWay();
    placeLayer();
    if (!m_waitingUrl.isEmpty())
        start(std::exchange(m_waitingUrl, QString()), m_waitingStart);
}

void MpvObject::useWay(Way way)
{
    if (way == m_way)
        return;
    m_way = way;
    applyWay();
    placeLayer();
    measure();
    emit wayChanged();
    emit subTextChanged();
    update();
    if (way == InApp && !m_waitingUrl.isEmpty())
        start(std::exchange(m_waitingUrl, QString()), m_waitingStart);
}

// Everything of the picture is taken down first and made again with the new
// way (the film goes on from the same place).
void MpvObject::applyWay()
{
    if (m_way != InApp && !m_layer->surface())
        return;             // when it comes
    m_wantsPicture = false;
    *m_letGo = false;
    setAsync("vid", QStringLiteral("no"));
    QString hwdec = m_hwdec;
    if (androidVideo() && hwdec != QLatin1String("no"))
        hwdec = m_way == Direct ? QStringLiteral("mediacodec")
              : s_noHwdec ? QStringLiteral("no") : QStringLiteral("mediacodec-copy");
#ifdef Q_OS_ANDROID
    setAsync("hwdec", hwdec);
    setAsync("hwdec-codecs", m_way == Direct ? QStringLiteral("all") : QStringLiteral("h264,vc1,hevc,vp8,vp9,av1"));
    if (m_way != InApp) {
        int64_t wid = m_layer->surface();
        mpv_set_property_async(m_mpv.get(), 0, "wid", MPV_FORMAT_INT64, &wid);
        setAsync("gpu-context", QStringLiteral("android"));
        setAsync("android-surface-size", QStringLiteral("%1x%2").arg(m_layer->size().width()).arg(m_layer->size().height()));
    }
    setAsync("vo", m_way == InApp ? QStringLiteral("libmpv") : m_way == Direct ? QStringLiteral("mediacodec_embed") : QStringLiteral("gpu"));
#else
    setAsync("vo", m_way == InApp ? QStringLiteral("libmpv") : QStringLiteral("null"));
#endif
    const char *yes = "auto";
    mpv_set_property_async(m_mpv.get(), ToldPicture, "vid", MPV_FORMAT_STRING, &yes);
    // Paused, the new picture's first frame can wait for a time that does not
    // come, with the sound standing still (black until play): going to where
    // the film already is starts both afresh.
    if (m_paused && m_duration > 0)
        command({"seek", "0", "relative+exact"});
}

// The TV's decoder does not take this film's kind of video: mpv gives up on
// the picture and goes on with the sound. Drawn by mpv instead, then (only
// this film). Asked of mpv itself, and only with the film open: a decoder can
// take its time to start, and what is known here of the tracks is older.
void MpvObject::checkPicture()
{
    if (m_way == Direct && m_wantsPicture && m_loaded && !*m_letGo && !s_noLayer)
        mpv_get_property_async(m_mpv.get(), AskChosen, "vid", MPV_FORMAT_STRING);
}

void MpvObject::noPicture()
{
    if (m_way != Direct || !m_wantsPicture || !m_loaded || *m_letGo || s_noLayer)
        return;
    for (const QVariant &v : std::as_const(m_tracks)) {
        const QVariantMap t = v.toMap();
        if (t["type"] != QLatin1String("video") || t["albumart"].toBool() || t["image"].toBool())
            continue;
        qWarning("vídeo: a TV não descodifica este; desenhado pelo leitor");
        useWay(Layer);
        return;
    }
}

// mpv is asked something every second: one that no longer answers is stuck
// in the TV's decoder or sound, and nothing asked of it will be done.
// mpv says where the film is with every picture, a moment after it: the
// whole screen was drawn again for it (twice for each picture of the film),
// even with nothing on top. Four times a second is plenty, and together with
// the next picture. (position() is always the latest.)
void MpvObject::sayPosition()
{
    m_saidPosition = m_position;
    m_saidAt.start();
    emit positionChanged();
}

void MpvObject::frameComing()
{
    if (m_position != m_saidPosition && m_saidAt.elapsed() >= 240)
        sayPosition();
    update();
}

void MpvObject::watch()
{
    if (*m_stuck)
        return;
    if (m_unanswered == 0) {
        m_unanswered = 1;
        mpv_get_property_async(m_mpv.get(), AskAlive, "pid", MPV_FORMAT_INT64);
    } else if (++m_unanswered > 7) {
        *m_stuck = true;
        m_watch.stop();
        qWarning("vídeo: o leitor deixou de responder: %s", qPrintable(pictureInfo()));
        // The next player does it another way.
        if (m_way == Direct)
            s_noDirect = true;
        else
            s_noHwdec = true;
        emit stuck();
    }
}

void MpvObject::setAsync(const char *name, const QString &value)
{
    const QByteArray v = value.toUtf8();
    const char *p = v.constData();
    mpv_set_property_async(m_mpv.get(), 0, name, MPV_FORMAT_STRING, &p);
}

void MpvObject::ask(const QString &name, const QJSValue &callback)
{
    const quint64 id = AskFirst + m_nextAsk++;
    m_asked.insert(id, callback);
    mpv_get_property_async(m_mpv.get(), id, name.toUtf8().constData(), MPV_FORMAT_NODE);
}

QQuickFramebufferObject::Renderer *MpvObject::createRenderer() const
{
    return new MpvRenderer(const_cast<MpvObject *>(this));
}

void MpvObject::processEvents()
{
    while (true) {
        mpv_event *ev = mpv_wait_event(m_mpv.get(), 0);
        if (ev->event_id == MPV_EVENT_NONE)
            break;
        switch (ev->event_id) {
        case MPV_EVENT_PROPERTY_CHANGE: {
            auto *p = static_cast<mpv_event_property *>(ev->data);
            const bool has = p->format != MPV_FORMAT_NONE && p->data;
            switch (ev->reply_userdata) {
            case PropTimePos:
                m_toldPosition = has ? *static_cast<double *>(p->data) : 0;
                // (The film before this one may still be saying where it is.)
                if (!m_loaded)
                    break;
                m_position = m_toldPosition;
                if (has)
                    m_lastPosition = m_position;
                if (std::abs(m_position - m_saidPosition) > 1)
                    sayPosition();
                else if (!m_positionLate.isActive())
                    m_positionLate.start();
                break;
            case PropDuration:
                m_duration = has ? *static_cast<double *>(p->data) : 0;
                if (has)
                    m_lastDuration = m_duration;
                emit durationChanged();
                break;
            case PropPause:
                m_paused = has && *static_cast<int *>(p->data);
                emit pausedChanged();
                break;
            case PropPausedForCache:
                m_pausedForCache = has && *static_cast<int *>(p->data);
                m_buffering = m_pausedForCache;
                emit bufferingChanged();
                break;
            case PropCacheTime: {
                const double t = has ? *static_cast<double *>(p->data) : 0;
                // Only worth a repaint when it moves by a visible amount.
                if (std::abs(t - m_cachedUntil) >= 0.5 || t == 0) {
                    m_cachedUntil = t;
                    emit cachedUntilChanged();
                }
                break;
            }
            case PropCacheState:
                m_bufferingPercent = has ? int(*static_cast<int64_t *>(p->data)) : 0;
                emit bufferingChanged();
                break;
            case PropIdle:
                m_idle = has && *static_cast<int *>(p->data);
                emit idleChanged();
                break;
            case PropTrackList:
                m_tracks = has ? tracksOf(static_cast<mpv_node *>(p->data)) : QVariantList();
                // (Ten subtitles that come together are told once.)
                if (!m_tracksLate.isActive())
                    m_tracksLate.start();
                if (m_way == Direct)
                    m_pictureCheck.start();
                // Subtitles that are pictures (Blu-ray, DVD): only mpv can
                // draw them.
                if (m_way == Direct && !s_noLayer)
                    for (const QVariant &v : std::as_const(m_tracks)) {
                        const QVariantMap t = v.toMap();
                        static const QStringList pictures{"hdmv_pgs_subtitle", "dvd_subtitle", "dvb_subtitle", "xsub"};
                        if (t["type"] == QLatin1String("sub") && t["selected"].toBool() && pictures.contains(t["codec"].toString())) {
                            m_backFromLayer = true;
                            QMetaObject::invokeMethod(this, [this] { if (m_way == Direct) useWay(Layer); }, Qt::QueuedConnection);
                            break;
                        }
                    }
                break;
            case PropWidth:
            case PropHeight:
                if (has) {
                    const int v = int(*static_cast<int64_t *>(p->data));
                    if (ev->reply_userdata == PropWidth) m_picture.setWidth(v); else m_picture.setHeight(v);
                    placeLayer();
                    measure();
                }
                break;
            case PropSubText: {
                QString t = has ? QString::fromUtf8(*static_cast<char **>(p->data)).trimmed() : QString();
                if (m_cleanSubs)
                    t = SubClean::text(t);
                if (t != m_subText) {
                    m_subText = t;
                    emit subTextChanged();
                }
                break;
            }
            case PropHwdec:
                m_hwdecCurrent = has ? QString::fromUtf8(*static_cast<char **>(p->data)) : QString();
                emit hwdecCurrentChanged();
#ifdef Q_OS_ANDROID
                // A kind of video the TV's decoder does not take: mpv
                // decodes and draws it (only this film).
                if (m_way == Direct && m_hwdecCurrent == QLatin1String("no"))
                    QMetaObject::invokeMethod(this, [this] { if (m_way == Direct) useWay(Layer); }, Qt::QueuedConnection);
#endif
                break;
            case PropVoConfigured:
                setVideoReady(m_loaded && has && *static_cast<int *>(p->data));
                break;
            }
            break;
        }
        case MPV_EVENT_COMMAND_REPLY:
            if (ev->reply_userdata == LoadReply + m_loads) {
                m_entry = 0;
                if (ev->error >= 0) {
                    const QVariantMap r = nodeToVariant(&static_cast<mpv_event_command *>(ev->data)->result).toMap();
                    m_entry = r.value(QStringLiteral("playlist_entry_id")).toLongLong();
                }
                m_ordered = false;
                if (ev->error < 0)
                    emit playbackError(QString::fromUtf8(mpv_error_string(ev->error)));
            }
            break;
        case MPV_EVENT_START_FILE:
            m_opening = static_cast<mpv_event_start_file *>(ev->data)->playlist_entry_id;
            m_toldPosition = 0;
            break;
        case MPV_EVENT_FILE_LOADED:
            if (!wanted(m_opening))
                break;
            m_loaded = true;
            m_sinceJump.start();
            if (m_toldPosition > 0) {
                m_position = m_lastPosition = m_toldPosition;
                sayPosition();
            }
            if (m_way == Direct)
                m_pictureCheck.start();
            if (m_tracksLate.isActive()) {
                m_tracksLate.stop();
                emit tracksChanged();
            }
            emit fileLoaded();
            break;
        case MPV_EVENT_LOG_MESSAGE: {
            auto *m = static_cast<mpv_event_log_message *>(ev->data);
            qWarning("mpv[%s] %s", m->prefix, QByteArray(m->text).trimmed().constData());
            break;
        }
        case MPV_EVENT_PLAYBACK_RESTART: {
            m_sinceJump.start();
            // The window may already be set up from the previous file (no
            // change to observe): the first frame is the sign it is up.
            if (!m_videoReady)
                mpv_get_property_async(m_mpv.get(), AskPicture, "vo-configured", MPV_FORMAT_FLAG);
            break;
        }
        case MPV_EVENT_SET_PROPERTY_REPLY:
            if (ev->reply_userdata == ToldPicture && m_way == Direct) {
                m_wantsPicture = true;
                m_pictureCheck.start();
            }
            break;
        case MPV_EVENT_GET_PROPERTY_REPLY: {
            auto *p = static_cast<mpv_event_property *>(ev->data);
            const bool has = ev->error >= 0 && p && p->format != MPV_FORMAT_NONE && p->data;
            if (ev->reply_userdata == AskAlive) {
                m_unanswered = 0;
            } else if (ev->reply_userdata == AskChosen) {
                if (has && qstrcmp(*static_cast<char **>(p->data), "no") == 0)
                    QMetaObject::invokeMethod(this, &MpvObject::noPicture, Qt::QueuedConnection);
            } else if (ev->reply_userdata == AskPicture) {
                if (m_loaded && has && *static_cast<int *>(p->data))
                    setVideoReady(true);
            } else {
                QJSValue cb = m_asked.take(ev->reply_userdata);
                const QVariant v = has ? nodeToVariant(static_cast<mpv_node *>(p->data)) : QVariant();
                if (cb.isCallable())
                    cb.call({v.metaType().id() == QMetaType::QString ? QJSValue(v.toString())
                             : v.canConvert<double>() && v.isValid() ? QJSValue(v.toDouble()) : QJSValue()});
            }
            break;
        }
        case MPV_EVENT_END_FILE: {
            auto *e = static_cast<mpv_event_end_file *>(ev->data);
            if (!wanted(e->playlist_entry_id))
                break;
            if (e->reason == MPV_END_FILE_REASON_EOF)
                qInfo("fim do vídeo aos %.0f s de %.0f", m_lastPosition, m_lastDuration);
            if (e->reason == MPV_END_FILE_REASON_EOF)
                emit endOfFile(m_lastPosition, m_lastDuration);
            else if (e->reason == MPV_END_FILE_REASON_ERROR)
                emit playbackError(QString::fromUtf8(mpv_error_string(e->error)));
            break;
        }
        default:
            break;
        }
    }
}

void MpvObject::applySettings(const QVariantMap &s)
{
    auto set = [this](const char *name, const QString &v) { setAsync(name, v); };
    QString hwdec = s.value("hwdec", "auto-safe").toString();
    // deploy/hwdec.sh installed an ffmpeg that talks to the H6's video
    // decoder (v4l2-request): "Automática" then means that decoder, straight
    // to the screen if possible, else copied, else whatever mpv finds.
    if (hwdec == QLatin1String("auto-safe") && qEnvironmentVariableIsSet("PRIVATV_V4L2REQUEST"))
        // The copy mode: the direct one ("drm") hands the frames to the
        // Mali GPU as they are, and on the H6 that shows a red picture.
        hwdec = QStringLiteral("drm-copy,auto-safe");
    m_hwdec = hwdec;
    if (hwdec == QLatin1String("no") && m_way == Direct)
        useWay(Layer);
#ifdef Q_OS_ANDROID
    // Android's hardware decoder (MediaCodec), copied into the picture mpv
    // draws; "no" stays software. (Direct: see applyWay().)
    if (hwdec != QLatin1String("no"))
        hwdec = m_way == Direct ? QStringLiteral("mediacodec")
              : s_noHwdec ? QStringLiteral("no") : QStringLiteral("mediacodec-copy");
#else
    if (s_noHwdec || m_softTried)
        hwdec = QStringLiteral("no");
#endif
    set("hwdec", hwdec);
    set("alang", s.value("audioLang").toString());
    QString slang = s.value("subLang").toString();
    const QString second = s.value("subLang2").toString();
    if (!second.isEmpty() && second != QLatin1String("none"))
        slang += QLatin1Char(',') + second;
    set("slang", slang);
    set("sid", s.value("autoSubs", true).toBool() ? "auto" : "no");
    // Only when the film does not speak one's language. (The forced ones,
    // for what is said in another, show all the same; mpv 0.37 calls it "no".)
    set("subs-with-matching-audio", s.value("subForeign").toBool() ? "no" : "yes");
    if (s.value("subForeign").toBool())
        set("subs-with-matching-audio", "forced");
    // (Those inside the video. The others come clean from AddonManager.)
    m_cleanSubs = s.value("subClean").toBool();
    set("sub-filter-sdh", m_cleanSubs ? "yes" : "no");
    set("sub-scale", QString::number(s.value("subScale", 1.0).toDouble()));
    set("sub-color", s.value("subColor", "#FFFFFF").toString());
    // Letter shape. "Upright" strips the italics (and other styling) that
    // many .srt files put on every line; the font and bold then apply to all.
    set("sub-font", s.value("subFont", "sans-serif").toString());
    set("sub-bold", s.value("subBold", false).toBool() ? "yes" : "no");
    if (s.value("subUpright", true).toBool()) {
        set("sub-italic", "no");
        set("sub-ass-override", "strip");
    }
    // How the letters stand out: a normal outline, or a thicker one with a
    // soft shadow (easier to read over bright scenes). (mpv 0.37 on the box
    // cannot draw a dark band behind .srt subtitles.)
    const bool strong = s.value("subStyle", "outline").toString() == QLatin1String("strong");
    set("sub-border-size", strong ? "4.5" : "3");
    set("sub-shadow-offset", strong ? "2.5" : "0");
    set("sub-back-color", "#A0000000");
    // Sound straight to a soundbar or receiver (Dolby, DTS) over HDMI.
    m_passthrough = s.value("passthrough", false).toBool();
    applyPassthrough();
    m_cacheSecs = QString::number(s.value("cacheSecs", 30).toInt());
    if (!m_live) {
        set("cache-secs", m_cacheSecs);
        set("demuxer-readahead-secs", m_cacheSecs);
    }
#ifndef Q_OS_ANDROID
    set("audio-device", s.value("audioDevice", "auto").toString());
#endif
    setVoice(s.value("voice", "off").toString());

    if (s.value("lowPower", true).toBool()) {
        // Settings that make the biggest difference on a weak CPU/GPU.
        set("scale", "bilinear");
        set("dscale", "bilinear");
        set("cscale", "bilinear");
        set("dither-depth", "no");
        set("correct-downscaling", "no");
        set("linear-downscaling", "no");
        set("sigmoid-upscaling", "no");
        set("deband", "no");
        set("hdr-compute-peak", "no");
        set("vd-lavc-fast", "yes");
        set("vd-lavc-skiploopfilter", "all");
        set("framedrop", "decoder+vo");
        // Seek to the nearest keyframe (resume, ← →): much faster on a weak CPU.
        set("hr-seek", "no");
        // The video kept in memory: enough for the read-ahead above, but
        // well under mpv's 200 MB default, which a 2 GB box feels.
        set("demuxer-max-bytes", "96MiB");
        set("demuxer-max-back-bytes", "16MiB");
    } else {
        set("scale", "spline36");
        set("dscale", "mitchell");
        set("cscale", "spline36");
        set("dither-depth", "auto");
        set("correct-downscaling", "yes");
        set("linear-downscaling", "yes");
        set("vd-lavc-fast", "no");
        set("vd-lavc-skiploopfilter", "default");
        set("framedrop", "vo");
        set("hr-seek", "default");
        set("demuxer-max-bytes", "150MiB");
        set("demuxer-max-back-bytes", "50MiB");
    }
}

void MpvObject::setVoice(const QString &mode)
{
    // Everything is mixed to stereo first (5.1 films included), then
    // dialoguenhance pulls the centre (where the voices are) out of it and
    // raises it, and that centre goes back into both speakers. "clear" then
    // evens the level slowly so quiet speech isn't lost; "night" also
    // squeezes explosions and music down. Measured: well under 1% of one
    // core, audio only, so the picture is never touched.
    static const QString base = QStringLiteral(
        "aformat=channel_layouts=stereo,"
        "dialoguenhance=original=1:enhance=%1:voice=2,"
        "pan=stereo|FL=FL+FC|FR=FR+FC,");
    QString chain;
    if (mode == QLatin1String("clear"))
        chain = base.arg(QStringLiteral("1.5")) + QStringLiteral("dynaudnorm=f=300:g=15:p=0.9:m=8");
    else if (mode == QLatin1String("night"))
        chain = base.arg(QStringLiteral("2"))
                + QStringLiteral("acompressor=threshold=-24dB:ratio=4:attack=10:release=300:makeup=3,"
                                 "dynaudnorm=f=250:g=11:p=0.9:m=12");
    setAsync("af", chain.isEmpty() ? QString() : "lavfi=[" + chain + "]");
}

void MpvObject::setHeaders(const QStringList &headers)
{
    QList<QByteArray> clean;
    for (const QString &h : headers)
        if (h.contains(QLatin1Char(':')) && !h.contains(QLatin1Char('\r')) && !h.contains(QLatin1Char('\n')))
            clean << h.toUtf8();
    std::vector<mpv_node> values(size_t(clean.size()));
    for (qsizetype i = 0; i < clean.size(); ++i) {
        values[size_t(i)].format = MPV_FORMAT_STRING;
        values[size_t(i)].u.string = clean[i].data();
    }
    mpv_node_list list{int(values.size()), values.data(), nullptr};
    mpv_node node;
    node.format = MPV_FORMAT_NODE_ARRAY;
    node.u.list = &list;
    mpv_set_property_async(m_mpv.get(), 0, "http-header-fields", MPV_FORMAT_NODE, &node);
}

// Only what is video from the network: an add-on or a playlist from the
// internet must not make mpv open the device's own files, or its special
// addresses (edl://, lavfi://, memory://...).
static bool playable(const QString &url)
{
    static const QSet<QString> ok{"http", "https", "rtmp", "rtmps", "rtmpe", "rtmpt", "rtsp", "rtsps", "rtp",
                                  "udp", "srt", "mms", "mmsh", "mmst", "ftp", "ftps"};
    return ok.contains(url.section(QStringLiteral("://"), 0, 0).toLower()) && url.contains(QStringLiteral("://"));
}

void MpvObject::play(const QString &url, double startSeconds)
{
    if (!playable(url)) {
        qWarning("PrivaTV: address of a kind that is not played");
        QMetaObject::invokeMethod(this, [this] { emit playbackError(QString()); }, Qt::QueuedConnection);
        return;
    }
    open(url, startSeconds);
}

// YouTube has the video and the sound apart: mpv is given both as one film.
void MpvObject::playTrailer(const QVariantMap &t)
{
    QString all;
    for (const char *part : {"video", "audio"}) {
        const QString u = t.value(QLatin1String(part)).toString();
        if (u.isEmpty())
            continue;
        if (!playable(u))
            return play(QString());
        all += (all.isEmpty() ? QStringLiteral("edl://") : QStringLiteral(";!new_stream;"))
             + QStringLiteral("!no_clip;!no_chapters;%%1%%2").arg(u.toUtf8().size()).arg(u);
    }
    if (all.isEmpty())
        return play(QString());
    setAsync("ytdl", QStringLiteral("no"));
    const QString agent = t.value(QStringLiteral("agent")).toString();
    if (!agent.isEmpty())
        setAsync("user-agent", agent);
    open(all, 0);
}

void MpvObject::open(const QString &url, double startSeconds)
{
    // Another film: what did not suit the last one may suit this one.
    m_soundTried = false;
    if (std::exchange(m_softTried, false))
        setAsync("hwdec", s_noHwdec ? QStringLiteral("no") : m_hwdec);
    m_backFromLayer = false;
    if (m_way == Layer && !s_noDirect && m_hwdec != QLatin1String("no"))
        useWay(Direct);
    // A new file (another quality, the next episode): no picture until
    // it shows its first frame, so the loading screen (and the game) comes up.
    setVideoReady(false);
    m_loaded = false;
    m_ordered = true;
    // (The layer takes a moment to be there, the first time.)
    if (m_way != InApp && !m_layer->surface()) {
        m_waitingUrl = url;
        m_waitingStart = startSeconds;
        m_layerWait.start();
        return;
    }
    start(url, startSeconds);
}

void MpvObject::placeReady()
{
    m_placeReady = true;
    m_placeWait.stop();
    if (m_way == InApp && !m_waitingUrl.isEmpty())
        start(std::exchange(m_waitingUrl, QString()), m_waitingStart);
}

void MpvObject::start(const QString &url, double startSeconds)
{
    // Drawn inside the app: mpv gives up on a film (all of it) when it opens
    // before the first frame of this page is drawn.
    if (m_way == InApp && !m_placeReady) {
        m_waitingUrl = url;
        m_waitingStart = startSeconds;
        m_placeWait.start();
        return;
    }
    m_loaded = false;
    m_lastPosition = m_lastDuration = 0;
    if (m_position != 0) {
        m_position = 0;
        sayPosition();
    }
    setAsync("start", startSeconds > 1 ? QString::number(startSeconds, 'f', 1) : QStringLiteral("none"));
    // Subtitle timing fixes belong to one video only.
    setAsync("sub-delay", QStringLiteral("0"));
    setAsync("sub-speed", QStringLiteral("1"));
    // What mpv still has to say about the film before this one (it ended, it
    // failed, it is open) must not be taken for this one's: until mpv has
    // answered this order, and then by the number it gives each film.
    m_ordered = true;
    const QByteArray address = url.toUtf8();
    const char *load[] = {"loadfile", address.constData(), "replace", nullptr};
    mpv_command_async(m_mpv.get(), LoadReply + ++m_loads, load);
    m_sinceJump.start();
    setAsync("pause", QStringLiteral("no"));
}

void MpvObject::setLive(bool live)
{
    m_live = live;
    setAsync("demuxer-lavf-o", live ? QStringLiteral("live_start_index=-1,http_persistent=0") : QString());
    setAsync("cache-pause-wait", live ? QStringLiteral("1") : QStringLiteral("2"));
    setAsync("cache-secs", live ? QStringLiteral("6") : m_cacheSecs);
    setAsync("demuxer-readahead-secs", live ? QStringLiteral("6") : m_cacheSecs);
}

void MpvObject::stop()
{
    m_waitingUrl.clear();
    m_layerWait.stop();
    m_placeWait.stop();
    command({"stop"});
}

bool MpvObject::isAndroidVideo() const { return androidVideo(); }

// Without waiting for the player (it may be busy opening the sound or the
// decoder, and the app would stand still with it).
void MpvObject::setPaused(bool paused)
{
    m_sinceJump.start();
    command({"set", "pause", paused ? "yes" : "no"});
}

void MpvObject::setVideoReady(bool ready)
{
    if (ready == m_videoReady)
        return;
    m_videoReady = ready;
    if (ready)
        qWarning("vídeo: %s", qPrintable(pictureInfo()));
    emit videoReadyChanged();
}

// For the log (Definições → Sobre → Diagnóstico).
QString MpvObject::pictureInfo() const
{
    QString video;
    for (const QVariant &v : m_tracks) {
        const QVariantMap t = v.toMap();
        if (t["type"] == QLatin1String("video"))
            video = QStringLiteral("%1 %2x%3").arg(t["codec"].toString(), t["demux-w"].toString(), t["demux-h"].toString());
    }
    return QStringLiteral("%1, %2, descodificador %3")
        .arg(video, m_way == InApp ? QStringLiteral("na app") : m_way == Direct ? QStringLiteral("direto") : QStringLiteral("camada"),
             m_hwdecCurrent.isEmpty() ? QStringLiteral("?") : m_hwdecCurrent);
}

// The decoders of some TVs take the film and never give a picture, and mpv
// only changes by itself when they say so.
bool MpvObject::unstick()
{
    qWarning("vídeo parado aos %.1f s (carregado até %.1f): %s", m_position, m_cachedUntil, qPrintable(pictureInfo()));
    if (m_way == Direct) {
        s_noDirect = true;
        useWay(Layer);
        return true;
    }
    // Drawing on the layer only for the subtitles, and it did not work.
    if (m_way == Layer && m_backFromLayer) {
        s_noLayer = true;
        useWay(Direct);
        return true;
    }
    if (androidVideo() && !s_noHwdec && m_hwdec != QLatin1String("no")) {
        s_noHwdec = true;
        applyWay();
        return true;
    }
    // The Linux box: without its decoder, only for this film (the processor
    // is not enough for every one).
    if (!androidVideo() && !m_softTried && !m_hwdecCurrent.isEmpty() && m_hwdecCurrent != QLatin1String("no")) {
        m_softTried = true;
        setAsync("hwdec", QStringLiteral("no"));
        applyWay();
        return true;
    }
    if (!m_soundTried) {
        m_soundTried = true;
        if (androidVideo())
            setAsync("ao", QStringLiteral("opensles,audiotrack"));
        command({"ao-reload"});
        return true;
    }
    return false;
}

double MpvObject::sinceJump() const { return m_sinceJump.isValid() ? m_sinceJump.elapsed() / 1000.0 : 1e6; }

void MpvObject::togglePause()
{
    m_sinceJump.start();
    command({"cycle", "pause"});
}

void MpvObject::seekRelative(double seconds)
{
    m_sinceJump.start();
    command({"seek", QString::number(seconds), "relative"});
}

void MpvObject::seekAbsolute(double seconds)
{
    m_sinceJump.start();
    command({"seek", QString::number(seconds), "absolute"});
}

void MpvObject::addSubtitle(const QString &url, const QString &title, const QString &lang)
{
    command({"sub-add", url, "auto", title, lang});
}

void MpvObject::setTrack(const QString &type, const QVariant &id)
{
    setProp(type, id.toString());
}

void MpvObject::command(const QStringList &args)
{
    QList<QByteArray> bytes;
    bytes.reserve(args.size());
    for (const QString &a : args)
        bytes.append(a.toUtf8());
    std::vector<const char *> argv;
    for (const QByteArray &b : bytes)
        argv.push_back(b.constData());
    argv.push_back(nullptr);
    mpv_command_async(m_mpv.get(), 0, argv.data());
}

void MpvObject::setProp(const QString &name, const QVariant &value)
{
    const QByteArray n = name.toUtf8();
    mpv_handle *h = m_mpv.get();
    switch (value.metaType().id()) {
    case QMetaType::Bool: {
        int flag = value.toBool();
        mpv_set_property_async(h, 0, n.constData(), MPV_FORMAT_FLAG, &flag);
        break;
    }
    case QMetaType::Int:
    case QMetaType::LongLong: {
        int64_t v = value.toLongLong();
        mpv_set_property_async(h, 0, n.constData(), MPV_FORMAT_INT64, &v);
        break;
    }
    case QMetaType::Double: {
        double v = value.toDouble();
        mpv_set_property_async(h, 0, n.constData(), MPV_FORMAT_DOUBLE, &v);
        break;
    }
    default:
        setAsync(n.constData(), value.toString());
    }
}
