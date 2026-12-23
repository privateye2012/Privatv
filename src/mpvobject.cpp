#include <cmath>
#include "mpvobject.h"
#include "diagnostics.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QOpenGLContext>
#include <QStandardPaths>
#include <QOpenGLFramebufferObject>
#include <QPointer>
#include <QSet>
#include <QQuickWindow>
#include <mpv/client.h>
#include <mpv/render_gl.h>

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

void *getProcAddress(void *, const char *name)
{
    QOpenGLContext *ctx = QOpenGLContext::currentContext();
    return ctx ? reinterpret_cast<void *>(ctx->getProcAddress(QByteArray(name))) : nullptr;
}

class MpvRenderer : public QQuickFramebufferObject::Renderer
{
public:
    explicit MpvRenderer(MpvObject *item) : m_item(item), m_mpv(item->handle()) {}

    ~MpvRenderer() override
    {
        // The render context must go before the mpv core; m_mpv keeps the
        // core alive until this point even if the item is already gone.
        if (m_ctx)
            mpv_render_context_free(m_ctx);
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
        QOpenGLFramebufferObject *fbo = framebufferObject();
        mpv_opengl_fbo mpfbo{static_cast<int>(fbo->handle()), fbo->width(), fbo->height(), 0};
        int flipY = 0;
        int wait = androidVideo() ? 0 : 1;
        mpv_render_param params[] = {
            {MPV_RENDER_PARAM_OPENGL_FBO, &mpfbo},
            {MPV_RENDER_PARAM_FLIP_Y, &flipY},
            // By default this waits until it is time to show the frame,
            // and the whole app with it: on a TV with a slow processor it
            // stood still. (The other half: video-timing-offset, below.)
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
        QMetaObject::invokeMethod(self->m_item.data(), "update", Qt::QueuedConnection);
    }

    QPointer<MpvObject> m_item;
    std::shared_ptr<mpv_handle> m_mpv;
    mpv_render_context *m_ctx = nullptr;
};

} // namespace

bool MpvObject::s_noHwdec = false;

MpvObject::MpvObject(QQuickItem *parent) : QQuickFramebufferObject(parent)
{
    mpv_handle *h = mpv_create();
    if (!h)
        qFatal("PrivaTV: mpv_create failed");
    m_mpv.reset(h, [](mpv_handle *p) { mpv_terminate_destroy(p); });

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
    if (androidVideo())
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
    mpv_observe_property(h, PropHwdec, "hwdec-current", MPV_FORMAT_STRING);
    mpv_observe_property(h, PropVoConfigured, "vo-configured", MPV_FORMAT_FLAG);
    // How far the video is already loaded (seconds, in film time).
    mpv_observe_property(h, PropCacheTime, "demuxer-cache-time", MPV_FORMAT_DOUBLE);

    mpv_set_wakeup_callback(h, [](void *ctx) {
        QMetaObject::invokeMethod(static_cast<MpvObject *>(ctx), "processEvents", Qt::QueuedConnection);
    }, this);

}

MpvObject::~MpvObject()
{
    // Stop callbacks into this object; the core itself is released when the
    // renderer lets go of its reference.
    mpv_set_wakeup_callback(m_mpv.get(), nullptr, nullptr);
    command({"stop"});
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
                m_position = has ? *static_cast<double *>(p->data) : 0;
                emit positionChanged();
                break;
            case PropDuration:
                m_duration = has ? *static_cast<double *>(p->data) : 0;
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
                m_tracks = has ? nodeToVariant(static_cast<mpv_node *>(p->data)).toList() : QVariantList();
                emit tracksChanged();
                break;
            case PropHwdec:
                m_hwdecCurrent = has ? QString::fromUtf8(*static_cast<char **>(p->data)) : QString();
                emit hwdecCurrentChanged();
                break;
            case PropVoConfigured:
                m_videoReady = has && *static_cast<int *>(p->data);
                emit videoReadyChanged();
                break;
            }
            break;
        }
        case MPV_EVENT_FILE_LOADED:
            emit fileLoaded();
            break;
        case MPV_EVENT_LOG_MESSAGE: {
            auto *m = static_cast<mpv_event_log_message *>(ev->data);
            qWarning("mpv[%s] %s", m->prefix, QByteArray(m->text).trimmed().constData());
            break;
        }
        case MPV_EVENT_PLAYBACK_RESTART: {
            // The window may already be set up from the previous file (no
            // change to observe): the first frame is the sign it is up.
            int vo = 0;
            if (!m_videoReady && mpv_get_property(m_mpv.get(), "vo-configured", MPV_FORMAT_FLAG, &vo) >= 0 && vo) {
                m_videoReady = true;
                emit videoReadyChanged();
            }
            break;
        }
        case MPV_EVENT_END_FILE: {
            auto *e = static_cast<mpv_event_end_file *>(ev->data);
            if (e->reason == MPV_END_FILE_REASON_EOF)
                emit endOfFile();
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
    auto set = [this](const char *name, const QString &v) {
        mpv_set_property_string(m_mpv.get(), name, v.toUtf8().constData());
    };
    QString hwdec = s.value("hwdec", "auto-safe").toString();
    // deploy/hwdec.sh installed an ffmpeg that talks to the H6's video
    // decoder (v4l2-request): "Automática" then means that decoder, straight
    // to the screen if possible, else copied, else whatever mpv finds.
    if (hwdec == QLatin1String("auto-safe") && qEnvironmentVariableIsSet("PRIVATV_V4L2REQUEST"))
        // The copy mode: the direct one ("drm") hands the frames to the
        // Mali GPU as they are, and on the H6 that shows a red picture.
        hwdec = QStringLiteral("drm-copy,auto-safe");
#ifdef Q_OS_ANDROID
    // Android's hardware decoder (MediaCodec), copied into the picture mpv
    // draws inside the app; "no" stays software.
    if (hwdec != QLatin1String("no"))
        hwdec = s_noHwdec ? QStringLiteral("no") : QStringLiteral("mediacodec-copy");
#endif
    set("hwdec", hwdec);
    set("alang", s.value("audioLang").toString());
    QString slang = s.value("subLang").toString();
    const QString second = s.value("subLang2").toString();
    if (!second.isEmpty() && second != QLatin1String("none"))
        slang += QLatin1Char(',') + second;
    set("slang", slang);
    set("sid", s.value("autoSubs", true).toBool() ? "auto" : "no");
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
    set("audio-spdif", s.value("passthrough", false).toBool() ? "ac3,eac3,dts,dts-hd,truehd" : "");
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
    mpv_set_property_string(m_mpv.get(), "af",
                            chain.isEmpty() ? "" : ("lavfi=[" + chain + "]").toUtf8().constData());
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
    mpv_set_property(m_mpv.get(), "http-header-fields", MPV_FORMAT_NODE, &node);
}

// Only what is video from the network: an add-on or a playlist from the
// internet must not make mpv open the device's own files, or its special
// addresses (edl://, lavfi://, memory://...).
static bool playable(const QString &url)
{
    static const QSet<QString> ok{"http", "https", "rtmp", "rtmps", "rtmpe", "rtmpt", "rtsp", "rtsps", "rtp",
                                  "udp", "srt", "mms", "mmsh", "mmst", "ftp", "ftps"};
    // (The trailer behind the menus goes straight to yt-dlp.)
    if (url.startsWith(QLatin1String("ytdl://https://www.youtube.com/")))
        return true;
    return ok.contains(url.section(QStringLiteral("://"), 0, 0).toLower()) && url.contains(QStringLiteral("://"));
}

void MpvObject::play(const QString &url, double startSeconds)
{
    if (!playable(url)) {
        qWarning("PrivaTV: address of a kind that is not played");
        QMetaObject::invokeMethod(this, [this] { emit playbackError(QString()); }, Qt::QueuedConnection);
        return;
    }
    mpv_set_property_string(m_mpv.get(), "start",
                            startSeconds > 1 ? QByteArray::number(startSeconds, 'f', 1).constData() : "none");
    // Subtitle timing fixes belong to one video only.
    mpv_set_property_string(m_mpv.get(), "sub-delay", "0");
    mpv_set_property_string(m_mpv.get(), "sub-speed", "1");
    // A new file (another quality, the next episode): no picture until
    // it shows its first frame, so the loading screen (and the game) comes up.
    if (m_videoReady) {
        m_videoReady = false;
        emit videoReadyChanged();
    }
    command({"loadfile", url, "replace"});
    mpv_set_property_string(m_mpv.get(), "pause", "no");
}

void MpvObject::setLive(bool live)
{
    m_live = live;
    mpv_handle *h = m_mpv.get();
    mpv_set_property_string(h, "demuxer-lavf-o", live ? "live_start_index=-1,http_persistent=0" : "");
    mpv_set_property_string(h, "cache-pause-wait", live ? "1" : "2");
    if (live) {
        mpv_set_property_string(h, "cache-secs", "6");
        mpv_set_property_string(h, "demuxer-readahead-secs", "6");
    } else {
        mpv_set_property_string(h, "cache-secs", m_cacheSecs.toUtf8().constData());
        mpv_set_property_string(h, "demuxer-readahead-secs", m_cacheSecs.toUtf8().constData());
    }
}

void MpvObject::stop()
{
    command({"stop"});
}

bool MpvObject::isAndroidVideo() const { return androidVideo(); }

// Without waiting for the player (it may be busy opening the sound or the
// decoder, and the app would stand still with it).
void MpvObject::setPaused(bool paused)
{
    command({"set", "pause", paused ? "yes" : "no"});
}

// The decoders of some TVs take the film and never give a picture, and mpv
// only changes by itself when they say so. First without them (for the rest
// of this run), then with Android's other sound output.
bool MpvObject::unstick(int step)
{
    if (!androidVideo())
        return false;
    // (Only what is already known here: asking a stuck player would wait.)
    QString video;
    for (const QVariant &t : std::as_const(m_tracks))
        if (t.toMap().value("type") == QLatin1String("video") && t.toMap().value("selected").toBool())
            video = QStringLiteral("%1 %2x%3").arg(t.toMap().value("codec").toString(), t.toMap().value("demux-w").toString(),
                                                   t.toMap().value("demux-h").toString());
    qWarning("vídeo parado aos %.1f s (carregado até %.1f): %s, descodificador %s; tentativa %d", m_position,
             m_cachedUntil, qPrintable(video), qPrintable(m_hwdecCurrent), step);
    if (step == 1) {
        if (s_noHwdec)
            return false;
        s_noHwdec = true;
        command({"set", "hwdec", "no"});
        return true;
    }
    if (step == 2) {
        command({"set", "ao", "opensles,audiotrack"});
        command({"ao-reload"});
        return true;
    }
    return false;
}

void MpvObject::togglePause()
{
    command({"cycle", "pause"});
}

void MpvObject::seekRelative(double seconds)
{
    command({"seek", QString::number(seconds), "relative"});
}

void MpvObject::seekAbsolute(double seconds)
{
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
    switch (value.metaType().id()) {
    case QMetaType::Bool: {
        int flag = value.toBool();
        mpv_set_property(m_mpv.get(), n.constData(), MPV_FORMAT_FLAG, &flag);
        break;
    }
    case QMetaType::Int:
    case QMetaType::LongLong: {
        int64_t v = value.toLongLong();
        mpv_set_property(m_mpv.get(), n.constData(), MPV_FORMAT_INT64, &v);
        break;
    }
    case QMetaType::Double: {
        double v = value.toDouble();
        mpv_set_property(m_mpv.get(), n.constData(), MPV_FORMAT_DOUBLE, &v);
        break;
    }
    default:
        mpv_set_property_string(m_mpv.get(), n.constData(), value.toString().toUtf8().constData());
    }
}

QVariant MpvObject::getProp(const QString &name) const
{
    mpv_node node;
    if (mpv_get_property(m_mpv.get(), name.toUtf8().constData(), MPV_FORMAT_NODE, &node) < 0)
        return {};
    QVariant v = nodeToVariant(&node);
    mpv_free_node_contents(&node);
    return v;
}
