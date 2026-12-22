#include "navsound.h"
#include "settings.h"

#include <QKeyEvent>
#include <QWindow>
#include <cmath>

#ifdef PRIVATV_HAVE_ALSA
#include <alsa/asoundlib.h>
#endif
#ifdef Q_OS_ANDROID
#include <QJniEnvironment>
#include <QJniObject>
#include <QtCore/qcoreapplication_platform.h>
#endif

static constexpr int kRate = 48000;
static constexpr int kFrame = 4;                 // stereo, 16 bit
static constexpr int kStep = kRate / 50;         // 20 ms at a time
static constexpr int kWakeMs = 220;              // silence before the first sound
static constexpr int kHoldMs = 4000;             // stays open after the last one

#if defined(PRIVATV_HAVE_ALSA) || defined(Q_OS_ANDROID)
#define NAVSOUND_OUTPUT
namespace {

// The sound output, used only by the worker thread. write() waits until
// there is room, which paces it.
#ifdef Q_OS_ANDROID
class Output
{
public:
    ~Output() { close(); }
    bool isOpen() const { return m_track.isValid(); }
    bool open(const QString &)
    {
        m_track = QJniObject::callStaticObjectMethod("pt/jimmy/tv/JimmySound", "open", "(I)Landroid/media/AudioTrack;",
                                                     jint(kRate));
        return m_track.isValid();
    }
    bool write(const char *data, int frames)
    {
        QJniEnvironment env;
        jbyteArray a = env->NewByteArray(frames * kFrame);
        if (!a)
            return false;
        env->SetByteArrayRegion(a, 0, frames * kFrame, reinterpret_cast<const jbyte *>(data));
        const bool ok = QJniObject::callStaticMethod<jboolean>("pt/jimmy/tv/JimmySound", "write",
                                                               "(Landroid/media/AudioTrack;[B)Z", m_track.object(), a);
        env->DeleteLocalRef(a);
        return ok;
    }
    void close(bool = false)
    {
        if (!isOpen())
            return;
        QJniObject::callStaticMethod<void>("pt/jimmy/tv/JimmySound", "close", "(Landroid/media/AudioTrack;)V",
                                           m_track.object());
        m_track = QJniObject();
    }

private:
    QJniObject m_track;
};
#else
class Output
{
public:
    ~Output() { close(); }
    bool isOpen() const { return m_pcm; }
    bool open(const QString &dev)
    {
        // An HDMI output named directly may not take this format: through
        // ALSA's converter then.
        return tryOpen(dev) || tryOpen(QStringLiteral("plug:SLAVE=\"%1\"").arg(dev));
    }
    bool write(const char *data, int frames)
    {
        while (frames > 0) {
            snd_pcm_sframes_t w = snd_pcm_writei(m_pcm, data, snd_pcm_uframes_t(frames));
            if (w < 0 && snd_pcm_recover(m_pcm, int(w), 1) < 0)
                return false;
            if (w > 0) {
                data += w * kFrame;
                frames -= int(w);
            }
        }
        return true;
    }
    void close(bool now = false)
    {
        if (!m_pcm)
            return;
        if (now)
            snd_pcm_drop(m_pcm);
        else
            snd_pcm_drain(m_pcm);
        snd_pcm_close(m_pcm);
        m_pcm = nullptr;
    }

private:
    bool tryOpen(const QString &dev)
    {
        // (Not blocking: in use by someone else is "no", not a wait.)
        if (snd_pcm_open(&m_pcm, dev.toUtf8().constData(), SND_PCM_STREAM_PLAYBACK, SND_PCM_NONBLOCK) < 0) {
            m_pcm = nullptr;
            return false;
        }
        snd_pcm_nonblock(m_pcm, 0);
        if (snd_pcm_set_params(m_pcm, SND_PCM_FORMAT_S16_LE, SND_PCM_ACCESS_RW_INTERLEAVED, 2, kRate, 1, 60000) < 0) {
            snd_pcm_close(m_pcm);
            m_pcm = nullptr;
            return false;
        }
        return true;
    }
    snd_pcm_t *m_pcm = nullptr;
};
#endif

} // namespace
#endif

NavSound::NavSound(Settings *settings, QObject *parent)
    : QObject(parent), m_settings(settings)
{
    m_pcm[Move] = synth(Move);
    m_pcm[Select] = synth(Select);
    m_pcm[Back] = synth(Back);
    m_pcm[Message] = synth(Message);
#ifdef NAVSOUND_OUTPUT
    m_thread = std::thread([this] { run(); });
#endif
}

NavSound::~NavSound()
{
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_quit = true;
    }
    m_cv.notify_all();
    if (m_thread.joinable())
        m_thread.join();
}

void NavSound::setSharing(bool s)
{
    if (m_sharing == s)
        return;
    m_sharing = s;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_shared = s;
    }
    emit sharingChanged();
}

void NavSound::setSuppressed(bool s)
{
    if (m_suppressed == s)
        return;
    m_suppressed = s;
    m_cv.notify_all();
    emit suppressedChanged();
}

// Soft, short tones: a tick for moving, a rising pair for OK, a falling
// pair for back. Quiet on purpose; they sit under the TV's own volume.
QByteArray NavSound::synth(Kind kind)
{
    struct Tone { double freq; double ms; };
    QList<Tone> tones;
    double gain = 0.26;
    switch (kind) {
    case Move:   tones = {{1750, 28}}; gain = 0.22; break;
    case Select: tones = {{880, 45}, {1320, 70}}; break;
    case Back:   tones = {{1100, 45}, {740, 70}}; break;
    case Message: tones = {{988, 110}, {1319, 240}}; gain = 0.26; break;   // a friend wrote
    }
    QByteArray out;
    for (const Tone &t : tones) {
        const int n = int(kRate * t.ms / 1000.0);
        const int attack = kRate / 1000 * 2;     // 2 ms, avoids a click
        for (int i = 0; i < n; ++i) {
            const double time = double(i) / kRate;
            double env = std::exp(-time * 1000.0 / (t.ms * 0.35));
            if (i < attack)
                env *= double(i) / attack;
            // A little second harmonic makes it rounder than a pure sine.
            const double s = std::sin(2 * M_PI * t.freq * time) + 0.25 * std::sin(4 * M_PI * t.freq * time);
            const qint16 v = qint16(std::lround(s / 1.25 * env * gain * 32767));
            out.append(reinterpret_cast<const char *>(&v), 2);     // left
            out.append(reinterpret_cast<const char *>(&v), 2);     // right
        }
    }
    // Some silence at the end so the last samples are not cut by drain.
    out.append(QByteArray(kRate / 100 * kFrame, 0));
    return out;
}

void NavSound::play(int kind)
{
    if (kind == Message && (m_suppressed || m_settings->value("friendSound").toBool() == false))
        return;
#ifdef Q_OS_ANDROID
    if (kind == Message) {
        const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
        QJniObject::callStaticMethod<void>("pt/jimmy/tv/JimmyAndroid", "notifySound",
                                           "(Landroid/content/Context;)V", ctx.object());
        return;
    }
#endif
#ifdef NAVSOUND_OUTPUT
    if (kind < Move || kind > Message || m_suppressed)
        return;
    if (kind != Message && !m_settings->value("navSounds").toBool())
        return;
    {
        // Same output as the films ("auto" = the system default).
        QString dev = m_settings->value("audioDevice").toString();
        if (dev.startsWith(QLatin1String("alsa/")))
            dev = dev.mid(5);
        if (dev.isEmpty() || dev == QLatin1String("auto"))
            dev = QStringLiteral("default");
        std::lock_guard<std::mutex> lock(m_mutex);
        m_device = dev;
        m_pending = kind;
    }
    m_cv.notify_one();
#else
    Q_UNUSED(kind)
#endif
}

void NavSound::run()
{
#ifdef NAVSOUND_OUTPUT
    Output out;
    int idle = 0;       // ms since the last sound
    const QByteArray silence(kStep * kFrame, 0);
    for (;;) {
        int kind;
        QString dev;
        bool sharing;
        {
            std::unique_lock<std::mutex> lock(m_mutex);
            if (!out.isOpen())
                m_cv.wait(lock, [this] { return m_quit || m_pending >= 0; });
            if (m_quit)
                return;
            kind = m_pending;
            dev = m_device;
            sharing = m_shared;
            m_pending = -1;
        }
        // A film starts: the output is the player's, at once.
        if (m_suppressed) {
            out.close(true);
            continue;
        }
        if (kind < 0) {
            idle += 20;
            if (sharing || idle > kHoldMs)
                out.close();
            else if (!out.write(silence.constData(), kStep))
                out.close(true);
            continue;
        }
        idle = 0;
        if (!out.isOpen()) {
            if (!out.open(dev))
                continue;
            for (int ms = 0; ms < kWakeMs; ms += 20)
                out.write(silence.constData(), kStep);
        }
        const QByteArray &data = m_pcm[kind];
        if (!out.write(data.constData(), int(data.size() / kFrame)))
            out.close(true);
    }
#endif
}

bool NavSound::eventFilter(QObject *obj, QEvent *ev)
{
    // Every key reaches the window first, then the focused item: look at
    // it only once, at the window.
    if (ev->type() == QEvent::KeyPress && qobject_cast<QWindow *>(obj)) {
        switch (static_cast<QKeyEvent *>(ev)->key()) {
        case Qt::Key_Up: case Qt::Key_Down: case Qt::Key_Left: case Qt::Key_Right:
        case Qt::Key_Tab: case Qt::Key_Backtab:
            play(Move);
            break;
        case Qt::Key_Return: case Qt::Key_Enter: case Qt::Key_Select:
            play(Select);
            break;
        case Qt::Key_Escape: case Qt::Key_Back:
            play(Back);
            break;
        default:
            break;
        }
    }
    return QObject::eventFilter(obj, ev);
}
