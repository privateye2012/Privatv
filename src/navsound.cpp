#include "navsound.h"
#include "settings.h"

#include <QKeyEvent>
#include <QWindow>
#include <cmath>

#ifdef PRIVATV_HAVE_ALSA
#include <alsa/asoundlib.h>
#endif
#ifdef Q_OS_ANDROID
#include <QJniObject>
#include <QtCore/qcoreapplication_platform.h>
#endif

static constexpr int kRate = 48000;

NavSound::NavSound(Settings *settings, QObject *parent)
    : QObject(parent), m_settings(settings)
{
    m_pcm[Move] = synth(Move);
    m_pcm[Select] = synth(Select);
    m_pcm[Back] = synth(Back);
    m_pcm[Message] = synth(Message);
#ifdef PRIVATV_HAVE_ALSA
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

void NavSound::setSuppressed(bool s)
{
    if (m_suppressed == s)
        return;
    m_suppressed = s;
    emit suppressedChanged();
}

// Soft, short tones: a tick for moving, a rising pair for OK, a falling
// pair for back. Quiet on purpose; they sit under the TV's own volume.
QByteArray NavSound::synth(Kind kind)
{
    struct Tone { double freq; double ms; };
    QList<Tone> tones;
    double gain = 0.16;
    switch (kind) {
    case Move:   tones = {{1750, 28}}; gain = 0.11; break;
    case Select: tones = {{880, 45}, {1320, 70}}; break;
    case Back:   tones = {{1100, 45}, {740, 70}}; break;
    case Message: tones = {{988, 110}, {1319, 240}}; gain = 0.2; break;   // a friend wrote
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
            out.append(reinterpret_cast<const char *>(&v), 2);
        }
    }
    // Some silence at the end so the last samples are not cut by drain.
    out.append(QByteArray(kRate / 100 * 2, 0));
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
#ifdef PRIVATV_HAVE_ALSA
    if (kind < Move || kind > Message || m_suppressed)
        return;
    if (kind != Message && !m_settings->value("navSounds").toBool())
        return;
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_pending = kind;
    }
    m_cv.notify_one();
#else
    Q_UNUSED(kind)
#endif
}

void NavSound::run()
{
#ifdef PRIVATV_HAVE_ALSA
    for (;;) {
        int kind;
        {
            std::unique_lock<std::mutex> lock(m_mutex);
            m_cv.wait(lock, [this] { return m_quit || m_pending >= 0; });
            if (m_quit)
                return;
            kind = m_pending;
            m_pending = -1;
        }
        // Same output as the films ("auto" = the system default). The
        // device is opened per sound and closed straight away, so it is
        // free for the player.
        QString dev = m_settings->value("audioDevice").toString();
        if (dev.startsWith(QLatin1String("alsa/")))
            dev = dev.mid(5);
        if (dev.isEmpty() || dev == QLatin1String("auto"))
            dev = QStringLiteral("default");

        snd_pcm_t *pcm = nullptr;
        if (snd_pcm_open(&pcm, dev.toUtf8().constData(), SND_PCM_STREAM_PLAYBACK, 0) < 0)
            continue;
        if (snd_pcm_set_params(pcm, SND_PCM_FORMAT_S16_LE, SND_PCM_ACCESS_RW_INTERLEAVED,
                               1, kRate, 1, 40000) == 0) {
            const QByteArray &data = m_pcm[kind];
            const auto frames = snd_pcm_uframes_t(data.size() / 2);
            snd_pcm_sframes_t w = snd_pcm_writei(pcm, data.constData(), frames);
            if (w < 0)
                w = snd_pcm_recover(pcm, int(w), 1);
            snd_pcm_drain(pcm);
        }
        snd_pcm_close(pcm);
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
