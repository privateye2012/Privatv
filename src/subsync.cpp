#include "subsync.h"

#include <QProcessEnvironment>
#include <QRegularExpression>
#include <QTimer>
#include <QtMath>
#include <algorithm>
#include <cmath>

namespace {

constexpr double kFrame = 0.01;      // 10 ms per voice-activity value
constexpr double kBefore = 90;       // listen from 1.5 min before the current point…
constexpr double kLength = 105;      // …to a little after (mostly downloaded already on torrents)
constexpr double kMaxShift = 60;     // look for offsets up to ±60 s
constexpr int kAudioDeadline = 12000; // ms: then go with the audio there is, if enough…
constexpr int kPatience = 60000;     // …else keep listening (slow torrents) up to 1 min
constexpr int kDeadline = 65000;     // ms: the whole attempt, answer or not
constexpr double kMinAudio = 40;     // seconds of audio needed to decide
constexpr int kRate = 8000;

} // namespace

SubSync::SubSync(QObject *parent) : QObject(parent) {}

void SubSync::setStatus(const QString &s)
{
    if (m_status == s)
        return;
    m_status = s;
    emit statusChanged();
}

QProcess *SubSync::ffmpeg(const QStringList &args)
{
    auto *p = new QProcess(this);
    // The JIMMY service may point LD_LIBRARY_PATH at its own ffmpeg build
    // (deploy/hwdec.sh): the ffmpeg command must use the system libraries.
    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.remove(QStringLiteral("LD_LIBRARY_PATH"));
    p->setProcessEnvironment(env);
    p->setProgram(QStringLiteral("ffmpeg"));
    p->setArguments(QStringList{"-nostdin", "-hide_banner", "-loglevel", "error"} + args);
    return p;
}

void SubSync::start(const QString &media, const QString &subtitle, double position)
{
    cancel();
    if (media.isEmpty() || subtitle.isEmpty()) {
        emit finished(false, 0, 1, QStringLiteral("noSub"));
        return;
    }
    m_running = true;
    emit runningChanged();
    setStatus(QStringLiteral("listening"));
    m_pcm.clear();
    m_srt.clear();
    m_audioDone = m_subDone = false;
    m_windowStart = std::max(0.0, position - kBefore);

    // Speech sits roughly between 250 Hz and 3 kHz: filtering out the rest
    // keeps music and effects from looking like dialogue.
    m_audio = ffmpeg({"-ss", QString::number(m_windowStart, 'f', 2), "-t", QString::number(kLength),
                      "-i", media, "-vn", "-sn", "-dn", "-ac", "1", "-ar", QString::number(kRate),
                      "-af", "highpass=f=250,lowpass=f=3000", "-f", "s16le", "-"});
    connect(m_audio, &QProcess::readyReadStandardOutput, this, [this] { m_pcm += m_audio->readAllStandardOutput(); });
    connect(m_audio, &QProcess::finished, this, [this] {
        if (!m_audio) return;
        m_pcm += m_audio->readAllStandardOutput();
        m_audioDone = true;
        tryFinish();
    });
    connect(m_audio, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) fail(QStringLiteral("noFfmpeg"));
    });

    // Any subtitle format ffmpeg knows (SRT, VTT, ASS…) comes out as SRT.
    m_sub = ffmpeg({"-i", subtitle, "-f", "srt", "-"});
    connect(m_sub, &QProcess::finished, this, [this] {
        if (!m_sub) return;
        m_srt = QString::fromUtf8(m_sub->readAllStandardOutput());
        m_subDone = true;
        tryFinish();
    });

    m_audio->start();
    m_sub->start();

    // At 12 s go on with the audio heard so far (the part around the
    // current point is usually there by then). On a slow torrent there may
    // not be enough yet: keep listening, checking every 3 s, up to 1 min.
    const int run = ++m_run;
    m_started.start();
    QTimer::singleShot(kAudioDeadline, this, [this, run] { audioCheck(run); });
    QTimer::singleShot(kDeadline, this, [this, run] {
        if (m_running && run == m_run)
            fail(QStringLiteral("timeout"));
    });
}

void SubSync::audioCheck(int run)
{
    {
        if (!m_running || run != m_run || m_audioDone)
            return;
        if (m_audio)
            m_pcm += m_audio->readAllStandardOutput();
        if (m_pcm.size() < kRate * 2 * kMinAudio && m_started.elapsed() < kPatience) {
            setStatus(QStringLiteral("waiting"));
            QTimer::singleShot(3000, this, [this, run] { audioCheck(run); });
            return;
        }
        if (m_audio) {
            m_pcm += m_audio->readAllStandardOutput();
            m_audio->disconnect(this);
            m_audio->kill();
            m_audio->deleteLater();
            m_audio.clear();
        }
        m_audioDone = true;
        tryFinish();
    }
}

void SubSync::cancel()
{
    for (QProcess *p : {m_audio.data(), m_sub.data()}) {
        if (!p) continue;
        p->disconnect(this);
        p->kill();
        p->deleteLater();
    }
    m_audio.clear();
    m_sub.clear();
    if (m_running) {
        m_running = false;
        emit runningChanged();
    }
    setStatus(QString());
}

void SubSync::fail(const QString &message)
{
    cancel();
    emit finished(false, 0, 1, message);
}

void SubSync::tryFinish()
{
    if (!m_audioDone || !m_subDone)
        return;
    setStatus(QStringLiteral("matching"));
    const QByteArray pcm = m_pcm;
    const QString srt = m_srt;
    const double start = m_windowStart;
    cancel();

    const auto cues = parseSrt(srt);
    if (cues.size() < 5) {
        emit finished(false, 0, 1, cues.isEmpty() ? QStringLiteral("noSub") : QStringLiteral("unsure"));
        return;
    }
    if (pcm.size() < kRate * 2 * kMinAudio) {
        emit finished(false, 0, 1, QStringLiteral("noAudio"));
        return;
    }
    const Result r = match(voiceActivity(pcm, kRate), start, cues);
    if (!r.ok)
        emit finished(false, 0, 1, QStringLiteral("unsure"));
    else
        emit finished(true, r.delay, r.speed, QString());
}

QVector<QPair<double, double>> SubSync::parseSrt(const QString &text)
{
    static const QRegularExpression re(
        QStringLiteral("(\\d+):(\\d\\d):(\\d\\d)[,.](\\d{1,3})\\s*-->\\s*(\\d+):(\\d\\d):(\\d\\d)[,.](\\d{1,3})"));
    auto secs = [](const QRegularExpressionMatch &m, int i) {
        const QString ms = m.captured(i + 3).leftJustified(3, QLatin1Char('0'));
        return m.captured(i).toDouble() * 3600 + m.captured(i + 1).toDouble() * 60
             + m.captured(i + 2).toDouble() + ms.toDouble() / 1000.0;
    };
    QVector<QPair<double, double>> cues;
    auto it = re.globalMatch(text);
    while (it.hasNext()) {
        const auto m = it.next();
        const double a = secs(m, 1), b = secs(m, 5);
        if (b > a && b - a < 20)
            cues.append({a, b});
    }
    std::sort(cues.begin(), cues.end());
    return cues;
}

QVector<float> SubSync::voiceActivity(const QByteArray &pcm16, int rate)
{
    const auto *s = reinterpret_cast<const qint16 *>(pcm16.constData());
    const int samples = int(pcm16.size() / 2);
    const int per = int(rate * kFrame);
    const int n = samples / per;
    QVector<float> energy(n);
    for (int f = 0; f < n; ++f) {
        double sum = 0;
        for (int i = 0; i < per; ++i) {
            const double v = s[f * per + i];
            sum += v * v;
        }
        energy[f] = float(10 * std::log10(sum / per + 1));
    }
    if (n == 0)
        return energy;

    // Threshold between the quiet floor and the loud parts of this piece.
    QVector<float> sorted = energy;
    std::sort(sorted.begin(), sorted.end());
    const float floor = sorted[int(n * 0.15)];
    const float loud = sorted[std::min(n - 1, int(n * 0.95))];
    const float thr = floor + 0.4f * (loud - floor);

    QVector<float> act(n);
    for (int f = 0; f < n; ++f)
        act[f] = std::clamp((energy[f] - thr) / 6.0f + 0.5f, 0.0f, 1.0f);

    // Speech comes in syllables: smooth over ~150 ms so gaps between
    // words still count as talking.
    QVector<float> out(n);
    const int w = 7;
    double run = 0;
    for (int f = 0; f < n + w; ++f) {
        if (f < n) run += act[f];
        if (f - 2 * w - 1 >= 0) run -= act[f - 2 * w - 1];
        const int c = f - w;
        if (c >= 0 && c < n)
            out[c] = float(run / (2 * w + 1));
    }
    return out;
}

SubSync::Result SubSync::match(const QVector<float> &speech, double windowStart,
                               const QVector<QPair<double, double>> &cues)
{
    const int n = speech.size();
    Result best{false, 0, 1, 0};
    if (n < 100 || cues.isEmpty())
        return best;

    // Centre the signal: a line over silence costs as much as a line over
    // speech earns, so busy stretches do not win by themselves.
    double mean = 0;
    for (float v : speech) mean += v;
    mean /= n;
    QVector<double> prefix(n + 1, 0.0);
    for (int i = 0; i < n; ++i)
        prefix[i + 1] = prefix[i] + (speech[i] - mean);

    const double windowEnd = windowStart + n * kFrame;
    auto at = [&](double t) {
        const double x = (t - windowStart) / kFrame;
        if (x <= 0) return prefix[0];
        if (x >= n) return prefix[n];
        const int i = int(x);
        return prefix[i] + (prefix[i + 1] - prefix[i]) * (x - i);
    };
    auto score = [&](const QVector<QPair<double, double>> &cs, double speed, double delay) {
        double s = 0;
        for (const auto &c : cs)
            s += at(c.second * speed + delay) - at(c.first * speed + delay);
        return s;
    };

    // Common frame-rate mix-ups between the subtitle and the video.
    // (23.976 vs 24 is too small to tell apart in a short listen: it only
    // looks like a plain delay, which is what gets fixed.)
    const double speeds[] = {1.0, 25.0 / 23.976, 23.976 / 25.0, 25.0 / 24.0, 24.0 / 25.0};
    const double step = 0.05;
    const int steps = int(2 * kMaxShift / step) + 1;

    double bestScore = -1e18, bestZ = 0, bestRatio = 0;
    for (double speed : speeds) {
        // Only the lines that can land inside the window matter.
        QVector<QPair<double, double>> cs;
        for (const auto &c : cues)
            if (c.second * speed > windowStart - kMaxShift && c.first * speed < windowEnd + kMaxShift)
                cs.append(c);
        if (cs.size() < 5)
            continue;
        QVector<double> sc(steps);
        int bi = 0;
        for (int i = 0; i < steps; ++i) {
            sc[i] = score(cs, speed, -kMaxShift + i * step);
            if (sc[i] > sc[bi]) bi = i;
        }
        // How clearly the best offset stands out from all the others.
        double m = 0, v = 0;
        for (double x : sc) m += x;
        m /= steps;
        for (double x : sc) v += (x - m) * (x - m);
        const double sd = std::sqrt(v / steps) + 1e-9;
        const double z = (sc[bi] - m) / sd;
        // The best offset must also clearly beat any other offset more
        // than 1.5 s away (a second, similar peak means "not sure").
        double second = -1e18;
        for (int i = 0; i < steps; ++i)
            if (std::abs(i - bi) * step > 1.5)
                second = std::max(second, sc[i]);
        const double ratio = second > 0 ? sc[bi] / second : 10.0;
        // Another frame rate has to win clearly: by chance some offset
        // with a wrong speed can score a little higher than the real one.
        const double need = speed == 1.0 || bestScore <= 0 ? bestScore : bestScore * 1.2;
        if (sc[bi] > need) {
            // Fine-tune to 10 ms around the best coarse offset.
            double d0 = -kMaxShift + bi * step, bd = d0, bs = sc[bi];
            for (double d = d0 - step; d <= d0 + step; d += 0.01) {
                const double s = score(cs, speed, d);
                if (s > bs) { bs = s; bd = d; }
            }
            bestScore = bs;
            bestZ = z;
            bestRatio = ratio;
            best.delay = bd;
            best.speed = speed;
        }
    }
    best.confidence = bestZ;
    best.ok = bestScore > 0 && (bestZ >= 4.5 || (bestZ >= 3.0 && bestRatio >= 1.2));
    return best;
}
