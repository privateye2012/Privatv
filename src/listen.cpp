#include "listen.h"

#ifndef PRIVATV_TVSTREAM

namespace Listen {
bool available() { return false; }
std::shared_ptr<Job> start(const QString &, const QStringList &, double, double, int) { return nullptr; }
} // namespace Listen

#else

#include <QElapsedTimer>
#include <cmath>
#include <vector>
#include <thread>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/channel_layout.h>
#include <libswresample/swresample.h>
}
#include <sys/resource.h>
#include <sys/syscall.h>
#include <unistd.h>

namespace {

// Speech sits roughly between 250 Hz and 3 kHz: without the rest, music and
// effects look less like it. (Butterworth, two poles.)
struct Filter {
    double b0, b1, b2, a1, a2, x1 = 0, x2 = 0, y1 = 0, y2 = 0;
    Filter(bool high, double hz, double rate)
    {
        const double w = 2 * M_PI * hz / rate, c = std::cos(w), al = std::sin(w) / std::sqrt(2.0), a0 = 1 + al;
        b0 = (high ? (1 + c) : (1 - c)) / 2 / a0;
        b1 = (high ? -(1 + c) : (1 - c)) / a0;
        b2 = b0;
        a1 = -2 * c / a0;
        a2 = (1 - al) / a0;
    }
    double operator()(double x)
    {
        const double y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
        x2 = x1; x1 = x; y2 = y1; y1 = y;
        return y;
    }
};

struct Watch {
    std::shared_ptr<Listen::Job> job;
    QElapsedTimer since;
    static int look(void *o)
    {
        auto *w = static_cast<Watch *>(o);
        return w->job->stop || w->since.elapsed() > 30000;
    }
};

struct Open {
    AVFormatContext *fc = nullptr;
    AVCodecContext *dec = nullptr;
    SwrContext *swr = nullptr;
    AVPacket *pkt = av_packet_alloc();
    AVFrame *fr = av_frame_alloc();
    ~Open()
    {
        av_packet_free(&pkt);
        av_frame_free(&fr);
        swr_free(&swr);
        avcodec_free_context(&dec);
        if (fc)
            avformat_close_input(&fc);
    }
};

void hear(const std::shared_ptr<Listen::Job> &job, const QByteArray &src, const QByteArray &headers, double from, double length, int rate)
{
    // The film's own decoding and the screen come first.
    ::setpriority(PRIO_PROCESS, id_t(::syscall(SYS_gettid)), 15);
    Watch watch{job, {}};
    watch.since.start();
    Open o;
    o.fc = avformat_alloc_context();
    if (!o.fc || !o.pkt || !o.fr)
        return;
    o.fc->interrupt_callback = {&Watch::look, &watch};
    AVDictionary *opt = nullptr;
    // Nothing but the network: a playlist must not read the device's files.
    av_dict_set(&opt, "protocol_whitelist", "http,https,tcp,tls,httpproxy,crypto,hls,data", 0);
    if (!headers.isEmpty())
        av_dict_set(&opt, "headers", headers.constData(), 0);
    const int opened = avformat_open_input(&o.fc, src.constData(), nullptr, &opt);
    av_dict_free(&opt);
    if (opened < 0)
        return;
    o.fc->max_analyze_duration = 2 * AV_TIME_BASE;
    if (avformat_find_stream_info(o.fc, nullptr) < 0)
        return;
    const AVCodec *codec = nullptr;
    const int which = av_find_best_stream(o.fc, AVMEDIA_TYPE_AUDIO, -1, -1, &codec, 0);
    if (which < 0 || !codec)
        return;
    for (unsigned i = 0; i < o.fc->nb_streams; ++i)
        o.fc->streams[i]->discard = int(i) == which ? AVDISCARD_DEFAULT : AVDISCARD_ALL;
    const AVStream *st = o.fc->streams[which];
    const double base = av_q2d(st->time_base);
    const double zero = o.fc->start_time != AV_NOPTS_VALUE ? double(o.fc->start_time) / AV_TIME_BASE : 0;
    o.dec = avcodec_alloc_context3(codec);
    if (!o.dec || avcodec_parameters_to_context(o.dec, st->codecpar) < 0)
        return;
    o.dec->pkt_timebase = st->time_base;
    o.dec->thread_count = 1;
    if (avcodec_open2(o.dec, codec, nullptr) < 0)
        return;
    if (from > 0.5) {
        const auto at = int64_t((from + zero) * AV_TIME_BASE);
        if (avformat_seek_file(o.fc, -1, INT64_MIN, at, at, 0) < 0 && av_seek_frame(o.fc, -1, at, AVSEEK_FLAG_BACKWARD) < 0)
            return;
    }
    Filter high(true, 250, rate), low(false, 3000, rate);
    double heard = 0;               // where the next sample goes, in seconds from `from`
    int inRate = 0, inFormat = -1;
    AVChannelLayout inLayout{};
    std::vector<int16_t> out;
    const auto give = [&](const int16_t *s, qsizetype n) {
        QMutexLocker l(&job->m);
        job->pcm.append(reinterpret_cast<const char *>(s), n * 2);
        heard += double(n) / rate;
    };
    while (!job->stop && heard < length) {
        watch.since.start();
        if (av_read_frame(o.fc, o.pkt) < 0)
            break;
        if (o.pkt->stream_index != which) {
            av_packet_unref(o.pkt);
            continue;
        }
        const int sent = avcodec_send_packet(o.dec, o.pkt);
        av_packet_unref(o.pkt);
        if (sent < 0 && sent != AVERROR(EAGAIN))
            continue;                   // (a broken piece: the next one)
        while (avcodec_receive_frame(o.dec, o.fr) >= 0) {
            const int64_t ts = o.fr->best_effort_timestamp;
            const double at = ts == AV_NOPTS_VALUE ? heard : double(ts) * base - zero - from;
            const double long_ = o.fr->sample_rate > 0 ? double(o.fr->nb_samples) / o.fr->sample_rate : 0;
            if (at + long_ <= 0) {      // (before the point: a seek lands a little earlier)
                av_frame_unref(o.fr);
                continue;
            }
            if (!o.swr || inRate != o.fr->sample_rate || inFormat != o.fr->format || av_channel_layout_compare(&inLayout, &o.fr->ch_layout) != 0) {
                swr_free(&o.swr);
                AVChannelLayout mono = AV_CHANNEL_LAYOUT_MONO, layout{};
                if (o.fr->ch_layout.order == AV_CHANNEL_ORDER_UNSPEC)
                    av_channel_layout_default(&layout, o.fr->ch_layout.nb_channels);
                else
                    av_channel_layout_copy(&layout, &o.fr->ch_layout);
                const int made = swr_alloc_set_opts2(&o.swr, &mono, AV_SAMPLE_FMT_S16, rate, &layout,
                                                     AVSampleFormat(o.fr->format), o.fr->sample_rate, 0, nullptr);
                av_channel_layout_uninit(&layout);
                if (made < 0 || swr_init(o.swr) < 0)
                    return;
                inRate = o.fr->sample_rate;
                inFormat = o.fr->format;
                av_channel_layout_uninit(&inLayout);
                av_channel_layout_copy(&inLayout, &o.fr->ch_layout);
            }
            // A gap in the sound stays a gap: what comes after is in its place.
            if (at > heard + 0.05 && at < length) {
                const std::vector<int16_t> silence(size_t((at - heard) * rate), 0);
                give(silence.data(), qsizetype(silence.size()));
            }
            out.resize(size_t(swr_get_out_samples(o.swr, o.fr->nb_samples)) + 16);
            auto *to = reinterpret_cast<uint8_t *>(out.data());
            const int n = swr_convert(o.swr, &to, int(out.size()), const_cast<const uint8_t **>(o.fr->extended_data), o.fr->nb_samples);
            av_frame_unref(o.fr);
            if (n <= 0)
                continue;
            for (int i = 0; i < n; ++i)
                out[size_t(i)] = int16_t(std::lround(qBound(-32768.0, low(high(out[size_t(i)])), 32767.0)));
            const int skip = at < heard - 0.05 ? qMin(n, int((heard - at) * rate)) : 0;
            give(out.data() + skip, n - skip);
        }
    }
    av_channel_layout_uninit(&inLayout);
}

} // namespace

namespace Listen {

bool available() { return true; }

std::shared_ptr<Job> start(const QString &src, const QStringList &headers, double from, double length, int rate)
{
    auto job = std::make_shared<Job>();
    const QByteArray h = headers.isEmpty() ? QByteArray() : (headers.join(QStringLiteral("\r\n")) + QStringLiteral("\r\n")).toUtf8();
    std::thread([job, src = src.toUtf8(), h, from, length, rate] {
        hear(job, src, h, from, length, rate);
        job->over = true;
    }).detach();
    return job;
}

} // namespace Listen

#endif
