#include "tvstream.h"

#ifndef PRIVATV_TVSTREAM

namespace TvStream {
bool available() { return false; }
void probe(QObject *, const QString &, const QStringList &, std::function<void(QByteArray)>) {}
void seek(QObject *, const QString &, const QStringList &, double, std::function<void(double)>) {}
void serve(QTcpSocket *, const QString &, const QStringList &, double, int) {}
} // namespace TvStream

#else

#include <QCoreApplication>
#include <QElapsedTimer>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPointer>
#include <QTcpSocket>
#include <QTimer>

#include <cmath>
#include <condition_variable>
#include <deque>
#include <memory>
#include <mutex>
#include <queue>
#include <thread>
#include <vector>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/channel_layout.h>
#include <libavutil/dovi_meta.h>
#include <libavutil/pixdesc.h>
#include <libswresample/swresample.h>
}

#ifdef Q_OS_ANDROID
#include <media/NdkMediaCodec.h>
#include <media/NdkMediaFormat.h>
#endif

namespace {

constexpr int kRate = 48000;                    // of the sound made here
constexpr int kVideoScale = 90000;              // the picture's clock, ticks per second
constexpr qsizetype kAhead = 6 * 1024 * 1024;   // made and not sent yet

// Pictures are decoded a few places before their turn: the film starts this
// much into the stream, so that no time in it is below zero.
int behindOf(const AVStream *s) { return qBound(0, s->codecpar->video_delay, 8); }
qint64 stepOf(const AVStream *s)
{
    const double rate = av_q2d(s->avg_frame_rate.num ? s->avg_frame_rate : s->r_frame_rate);
    return qRound64(kVideoScale / (rate > 1 && rate < 400 ? rate : 25.0));
}
double leadOf(const AVStream *s) { return double(behindOf(s) * stepOf(s)) / kVideoScale; }

struct PacketFree { void operator()(AVPacket *p) const { av_packet_free(&p); } };
struct FrameFree { void operator()(AVFrame *f) const { av_frame_free(&f); } };
using Packet = std::unique_ptr<AVPacket, PacketFree>;
using Frame = std::unique_ptr<AVFrame, FrameFree>;

// ----------------------------------------------------------------- input

struct Input {
    AVFormatContext *fc = nullptr;
    QString key;                                // address and headers
    int video = -1;
    std::vector<int> audios;
    std::deque<Packet> held;                    // read while looking for the start
    double at = -1;                             // where `held` begins (asked for)
    double start = 0;                           // and the picture there
    bool fresh = true;                          // nothing read yet
    bool cut = false;                           // given up in the middle of reading
    QElapsedTimer since;                        // the last answer from the network

    ~Input()
    {
        held.clear();
        if (fc)
            avformat_close_input(&fc);
    }
    static int interrupt(void *o)
    {
        auto *in = static_cast<Input *>(o);
        if (in->since.elapsed() < 40000)
            return 0;
        in->cut = true;
        return 1;
    }
};

QString keyOf(const QString &src, const QStringList &headers) { return src + QLatin1Char('\n') + headers.join(QLatin1Char('\n')); }

// The film that was just looked at stays open for a moment: starting it, or
// going to another point of it, does not connect again.
std::mutex g_lock;
std::condition_variable g_kept;
std::unique_ptr<Input> g_open;
quint64 g_turn = 0;
QString g_busy;                                 // the one being sent right now

void forget(quint64 turn)
{
    std::unique_ptr<Input> old;                 // (closed outside the lock)
    std::lock_guard<std::mutex> l(g_lock);
    if (g_turn == turn)
        old = std::move(g_open);
}

void keep(std::unique_ptr<Input> in)
{
    std::unique_ptr<Input> old;
    {
        std::lock_guard<std::mutex> l(g_lock);
        old = std::move(g_open);
        g_busy.clear();
        if (in && !in->cut)
            g_open = std::move(in);
        const quint64 turn = ++g_turn;
        QMetaObject::invokeMethod(qApp, [turn] {
            QTimer::singleShot(45000, qApp, [turn] { std::thread(forget, turn).detach(); });
        });
    }
    g_kept.notify_all();
}

std::unique_ptr<Input> take(const QString &src, const QStringList &headers, bool toSend = false)
{
    const QString key = keyOf(src, headers);
    {
        std::unique_lock<std::mutex> l(g_lock);
        // (The TV has just let go of it, to go to another point.)
        if (!g_open && g_busy == key)
            g_kept.wait_for(l, std::chrono::milliseconds(500), [] { return g_open || g_busy.isEmpty(); });
        if (toSend)
            g_busy = key;
        if (g_open && g_open->key == key) {
            g_open->since.start();
            return std::move(g_open);
        }
    }
    auto in = std::make_unique<Input>();
    in->key = key;
    in->fc = avformat_alloc_context();
    if (!in->fc)
        return nullptr;
    in->fc->interrupt_callback = {&Input::interrupt, in.get()};
    in->since.start();
    AVDictionary *o = nullptr;
    // Nothing but the network: a playlist must not read the phone's files.
    av_dict_set(&o, "protocol_whitelist", "http,https,tcp,tls,httpproxy,crypto,hls,data", 0);
    av_dict_set(&o, "reconnect", "1", 0);
    av_dict_set(&o, "reconnect_streamed", "1", 0);
    av_dict_set(&o, "reconnect_delay_max", "8", 0);
    if (!headers.isEmpty())
        av_dict_set(&o, "headers", (headers.join(QStringLiteral("\r\n")) + QStringLiteral("\r\n")).toUtf8().constData(), 0);
    const int opened = avformat_open_input(&in->fc, src.toUtf8().constData(), nullptr, &o);
    av_dict_free(&o);
    if (opened < 0)
        return nullptr;                         // (fc was freed and cleared by it)
    in->since.start();
    in->fc->max_analyze_duration = 4 * AV_TIME_BASE;
    if (avformat_find_stream_info(in->fc, nullptr) < 0)
        return nullptr;
    for (unsigned i = 0; i < in->fc->nb_streams; ++i) {
        const AVStream *s = in->fc->streams[i];
        if (s->codecpar->codec_type == AVMEDIA_TYPE_VIDEO && in->video < 0 && !(s->disposition & AV_DISPOSITION_ATTACHED_PIC))
            in->video = int(i);
        else if (s->codecpar->codec_type == AVMEDIA_TYPE_AUDIO)
            in->audios.push_back(int(i));
    }
    return in;
}

QByteArray describe(const Input &in)
{
    QJsonArray streams;
    for (unsigned i = 0; i < in.fc->nb_streams; ++i) {
        const AVStream *s = in.fc->streams[i];
        const char *type = av_get_media_type_string(s->codecpar->codec_type);
        if (!type || (s->disposition & AV_DISPOSITION_ATTACHED_PIC))
            continue;
        QJsonObject tags;
        const AVDictionaryEntry *t = nullptr;
        while ((t = av_dict_get(s->metadata, "", t, AV_DICT_IGNORE_SUFFIX)))
            if (!qstricmp(t->key, "language") || !qstricmp(t->key, "title"))
                tags.insert(QString::fromUtf8(t->key).toLower(), QString::fromUtf8(t->value));
        QJsonObject o{{"index", int(i)}, {"codec_type", type}, {"codec_name", avcodec_get_name(s->codecpar->codec_id)},
                      {"tags", tags}};
        if (s->codecpar->codec_type == AVMEDIA_TYPE_VIDEO) {
            o.insert("width", s->codecpar->width);
            o.insert("height", s->codecpar->height);
            // (As ffprobe says them.)
            if (const char *profile = avcodec_profile_name(s->codecpar->codec_id, s->codecpar->profile))
                o.insert("profile", profile);
            if (const char *pixels = av_get_pix_fmt_name(AVPixelFormat(s->codecpar->format)))
                o.insert("pix_fmt", pixels);
            for (int k = 0; k < s->codecpar->nb_coded_side_data; ++k) {
                const AVPacketSideData &d = s->codecpar->coded_side_data[k];
                if (d.type == AV_PKT_DATA_DOVI_CONF && d.size >= sizeof(AVDOVIDecoderConfigurationRecord))
                    o.insert("side_data_list", QJsonArray{QJsonObject{
                        {"dv_profile", reinterpret_cast<const AVDOVIDecoderConfigurationRecord *>(d.data)->dv_profile}}});
            }
        } else if (s->codecpar->codec_type == AVMEDIA_TYPE_AUDIO) {
            o.insert("channels", s->codecpar->ch_layout.nb_channels);
        }
        streams.append(o);
    }
    QJsonObject format{{"format_name", in.fc->iformat->name}};
    if (in.fc->duration > 0)
        format.insert("duration", QString::number(double(in.fc->duration) / AV_TIME_BASE, 'f', 3));
    return QJsonDocument(QJsonObject{{"streams", streams}, {"format", format}}).toJson(QJsonDocument::Compact);
}

double begins(const Input &in) { return in.fc->start_time != AV_NOPTS_VALUE ? double(in.fc->start_time) / AV_TIME_BASE : 0; }

double seconds(const Input &in, const AVPacket *p, int64_t ts)
{
    return double(ts) * av_q2d(in.fc->streams[p->stream_index]->time_base) - begins(in);
}

Packet next(Input &in)
{
    Packet p(av_packet_alloc());
    in.since.start();
    in.fresh = false;
    if (av_read_frame(in.fc, p.get()) < 0)
        return nullptr;
    return p;
}

// Goes to the last picture before `at` that depends on no other, and reads
// up to it.
bool seekTo(Input &in, double at)
{
    if (in.at == at)
        return true;                            // just asked where it starts
    in.held.clear();
    in.at = -1;
    if (at > 0 || !in.fresh) {
        const int64_t t = int64_t((at + begins(in)) * AV_TIME_BASE);
        in.since.start();
        if (av_seek_frame(in.fc, -1, t, AVSEEK_FLAG_BACKWARD) < 0 && at > 0)
            return false;
    }
    std::deque<Packet> sound;
    for (int n = 0; n < 20000; ++n) {
        Packet p = next(in);
        if (!p)
            return false;
        if (p->stream_index != in.video) {
            sound.push_back(std::move(p));
            if (sound.size() > 4000)
                sound.pop_front();
            continue;
        }
        const int64_t ts = p->pts != AV_NOPTS_VALUE ? p->pts : p->dts;
        if (!(p->flags & AV_PKT_FLAG_KEY) || ts == AV_NOPTS_VALUE)
            continue;
        in.start = qMax(0.0, seconds(in, p.get(), ts));
        in.held = std::move(sound);
        in.held.push_back(std::move(p));
        in.at = at;
        return true;
    }
    return false;
}

// ------------------------------------------------------------------- mp4

struct Out {
    QByteArray b;
    void u8(int v) { b.append(char(v)); }
    void u16(int v) { u8(v >> 8); u8(v); }
    void u24(quint32 v) { u8(int(v >> 16)); u16(int(v & 0xffff)); }
    void u32(quint32 v) { u16(int(v >> 16)); u16(int(v & 0xffff)); }
    void u64(quint64 v) { u32(quint32(v >> 32)); u32(quint32(v)); }
    void zeros(int n) { b.append(n, '\0'); }
    qsizetype open(const char *type)
    {
        const qsizetype at = b.size();
        u32(0);
        b.append(type, 4);
        return at;
    }
    qsizetype open(const char *type, int version, quint32 flags)
    {
        const qsizetype at = open(type);
        u8(version);
        u24(flags);
        return at;
    }
    void put32(qsizetype at, quint32 v)
    {
        for (int i = 0; i < 4; ++i)
            b[at + i] = char(v >> (24 - 8 * i));
    }
    void close(qsizetype at) { put32(at, quint32(b.size() - at)); }
};

struct Sample {
    QByteArray data;
    qint64 dts = 0, pts = 0;                    // in the track's ticks
    quint32 duration = 0;
    bool key = true;
};

struct Track {
    int id = 1;
    bool video = true;
    int scale = kVideoScale;
    int width = 0, height = 0, channels = 2;
    char entry[5] = "avc1";
    char configType[5] = "avcC";
    QByteArray config;                          // avcC / hvcC / av1C, or the AAC description
    AVRational aspect{1, 1};
    int primaries = 2, transfer = 2, matrix = 2;
    bool fullRange = false;
    std::vector<Sample> samples;                // of the piece being made
    bool waiting = false;
    Sample last;                                // its duration comes with the next one

    void add(Sample s)
    {
        if (waiting) {
            const qint64 d = s.dts - last.dts;
            last.duration = quint32(qBound<qint64>(1, d, 10LL * scale));
            samples.push_back(std::move(last));
        }
        last = std::move(s);
        waiting = true;
    }
};

void matrix(Out &o)
{
    for (quint32 v : {0x10000u, 0u, 0u, 0u, 0x10000u, 0u, 0u, 0u, 0x40000000u})
        o.u32(v);
}

void describeTrack(Out &o, const Track &t)
{
    const auto stsd = o.open("stsd", 0, 0);
    o.u32(1);
    const auto entry = o.open(t.video ? t.entry : "mp4a");
    o.zeros(6);
    o.u16(1);
    if (t.video) {
        o.zeros(16);
        o.u16(t.width);
        o.u16(t.height);
        o.u32(0x480000);
        o.u32(0x480000);
        o.u32(0);
        o.u16(1);
        o.zeros(32);
        o.u16(24);
        o.u16(0xffff);
        const auto c = o.open(t.configType);
        o.b.append(t.config);
        o.close(c);
        if (t.aspect.num > 0 && t.aspect.den > 0 && t.aspect.num != t.aspect.den) {
            const auto p = o.open("pasp");
            o.u32(quint32(t.aspect.num));
            o.u32(quint32(t.aspect.den));
            o.close(p);
        }
        if (t.primaries != 2 || t.transfer != 2 || t.matrix != 2) {      // (HDR says so here)
            const auto p = o.open("colr");
            o.b.append("nclx", 4);
            o.u16(t.primaries);
            o.u16(t.transfer);
            o.u16(t.matrix);
            o.u8(t.fullRange ? 0x80 : 0);
            o.close(p);
        }
    } else {
        o.zeros(8);
        o.u16(t.channels);
        o.u16(16);
        o.u32(0);
        o.u32(quint32(t.scale < 65536 ? t.scale : 0) << 16);
        const auto e = o.open("esds", 0, 0);
        const int n = int(t.config.size());
        o.u8(3); o.u8(3 + 2 + 13 + 2 + n + 3);
        o.u16(t.id); o.u8(0);
        o.u8(4); o.u8(13 + 2 + n);
        o.u8(0x40); o.u8(0x15); o.u24(0); o.u32(0); o.u32(0);
        o.u8(5); o.u8(n);
        o.b.append(t.config);
        o.u8(6); o.u8(1); o.u8(2);
        o.close(e);
    }
    o.close(entry);
    o.close(stsd);
}

QByteArray beginning(const std::vector<Track *> &tracks)
{
    Out o;
    const auto ftyp = o.open("ftyp");
    o.b.append("iso5", 4);
    o.u32(512);
    o.b.append("iso5iso6mp41", 12);
    o.close(ftyp);
    const auto moov = o.open("moov");
    const auto mvhd = o.open("mvhd", 0, 0);
    o.u32(0); o.u32(0); o.u32(1000); o.u32(0);
    o.u32(0x10000); o.u16(0x100); o.zeros(10);
    matrix(o);
    o.zeros(24);
    o.u32(quint32(tracks.size()) + 1);
    o.close(mvhd);
    for (const Track *t : tracks) {
        const auto trak = o.open("trak");
        const auto tkhd = o.open("tkhd", 0, 3);
        o.u32(0); o.u32(0); o.u32(quint32(t->id)); o.u32(0); o.u32(0);
        o.zeros(8);
        o.u16(0); o.u16(0); o.u16(t->video ? 0 : 0x100); o.u16(0);
        matrix(o);
        const bool wide = t->aspect.num > 0 && t->aspect.den > 0;
        o.u32(quint32(wide ? qint64(t->width) * t->aspect.num / t->aspect.den : t->width) << 16);
        o.u32(quint32(t->height) << 16);
        o.close(tkhd);
        const auto mdia = o.open("mdia");
        const auto mdhd = o.open("mdhd", 0, 0);
        o.u32(0); o.u32(0); o.u32(quint32(t->scale)); o.u32(0); o.u16(0x55c4); o.u16(0);
        o.close(mdhd);
        const auto hdlr = o.open("hdlr", 0, 0);
        o.u32(0);
        o.b.append(t->video ? "vide" : "soun", 4);
        o.zeros(12);
        o.b.append("JIMMY", 6);
        o.close(hdlr);
        const auto minf = o.open("minf");
        if (t->video) {
            const auto h = o.open("vmhd", 0, 1);
            o.zeros(8);
            o.close(h);
        } else {
            const auto h = o.open("smhd", 0, 0);
            o.zeros(4);
            o.close(h);
        }
        const auto dinf = o.open("dinf");
        const auto dref = o.open("dref", 0, 0);
        o.u32(1);
        const auto url = o.open("url ", 0, 1);
        o.close(url);
        o.close(dref);
        o.close(dinf);
        const auto stbl = o.open("stbl");
        describeTrack(o, *t);
        for (const char *empty : {"stts", "stsc", "stco"}) {
            const auto e = o.open(empty, 0, 0);
            o.u32(0);
            o.close(e);
        }
        const auto stsz = o.open("stsz", 0, 0);
        o.u32(0); o.u32(0);
        o.close(stsz);
        o.close(stbl);
        o.close(minf);
        o.close(mdia);
        o.close(trak);
    }
    const auto mvex = o.open("mvex");
    for (const Track *t : tracks) {
        const auto trex = o.open("trex", 0, 0);
        o.u32(quint32(t->id)); o.u32(1); o.u32(0); o.u32(0); o.u32(0);
        o.close(trex);
    }
    o.close(mvex);
    o.close(moov);
    return o.b;
}

QByteArray piece(const std::vector<Track *> &tracks, quint32 number)
{
    Out o;
    const auto moof = o.open("moof");
    const auto mfhd = o.open("mfhd", 0, 0);
    o.u32(number);
    o.close(mfhd);
    std::vector<qsizetype> offsets;
    std::vector<qsizetype> sizes;
    for (const Track *t : tracks) {
        if (t->samples.empty())
            continue;
        const auto traf = o.open("traf");
        const auto tfhd = o.open("tfhd", 0, 0x020000);      // places counted from the moof
        o.u32(quint32(t->id));
        o.close(tfhd);
        const auto tfdt = o.open("tfdt", 1, 0);
        o.u64(quint64(qMax<qint64>(0, t->samples.front().dts)));
        o.close(tfdt);
        const auto trun = o.open("trun", 1, 0x000001 | 0x000100 | 0x000200 | 0x000400 | 0x000800);
        o.u32(quint32(t->samples.size()));
        offsets.push_back(o.b.size());
        o.u32(0);
        qsizetype total = 0;
        for (const Sample &s : t->samples) {
            o.u32(s.duration);
            o.u32(quint32(s.data.size()));
            o.u32(s.key ? 0x02000000 : 0x01010000);
            o.u32(quint32(qint32(s.pts - s.dts)));
            total += s.data.size();
        }
        sizes.push_back(total);
        o.close(trun);
        o.close(traf);
    }
    o.close(moof);
    qsizetype total = 0;
    for (qsizetype s : sizes)
        total += s;
    qsizetype at = o.b.size() + 8;
    for (size_t i = 0; i < offsets.size(); ++i) {
        o.put32(offsets[i], quint32(at));
        at += sizes[i];
    }
    o.b.reserve(at);
    o.u32(quint32(total + 8));
    o.b.append("mdat", 4);
    for (Track *t : tracks) {
        for (const Sample &s : t->samples)
            o.b.append(s.data);
        t->samples.clear();
    }
    return o.b;
}

// ----------------------------------------------------------------- picture

// "00 00 01" between the pieces (television, HLS) or their sizes (MKV, MP4)?
bool startCodes(const uint8_t *d, int n) { return n > 4 && d[0] == 0 && d[1] == 0 && (d[2] == 1 || (d[2] == 0 && d[3] == 1)); }

template<typename F> void eachUnit(const uint8_t *d, int n, F f)
{
    int start = -1;
    for (int i = 0; i + 2 < n; ++i) {
        if (d[i] || d[i + 1] || d[i + 2] != 1)
            continue;
        if (start >= 0)
            f(d + start, (i > 0 && d[i - 1] == 0 ? i - 1 : i) - start);
        start = i + 3;
        i += 2;
    }
    if (start >= 0 && start < n)
        f(d + start, n - start);
}

QByteArray sized(const uint8_t *d, int n)
{
    Out o;
    o.b.reserve(n + 16);
    eachUnit(d, n, [&o](const uint8_t *u, int size) {
        o.u32(quint32(size));
        o.b.append(reinterpret_cast<const char *>(u), size);
    });
    return o.b;
}

bool picture(Track &t, const AVStream *s, bool *convert)
{
    const AVCodecParameters *c = s->codecpar;
    t.width = c->width;
    t.height = c->height;
    t.aspect = c->sample_aspect_ratio.num > 0 ? c->sample_aspect_ratio : AVRational{1, 1};
    t.primaries = c->color_primaries;
    t.transfer = c->color_trc;
    t.matrix = c->color_space;
    t.fullRange = c->color_range == AVCOL_RANGE_JPEG;
    *convert = false;
    const QByteArray extra(reinterpret_cast<const char *>(c->extradata), c->extradata_size);
    if (c->codec_id == AV_CODEC_ID_H264) {
        qstrcpy(t.entry, "avc1");
        qstrcpy(t.configType, "avcC");
        if (extra.size() > 6 && extra[0] == 1) {
            t.config = extra;
            return true;
        }
        if (!startCodes(c->extradata, c->extradata_size))
            return false;
        QByteArray sps, pps;
        eachUnit(c->extradata, c->extradata_size, [&](const uint8_t *u, int n) {
            if ((u[0] & 0x1f) == 7 && sps.isEmpty())
                sps = QByteArray(reinterpret_cast<const char *>(u), n);
            else if ((u[0] & 0x1f) == 8 && pps.isEmpty())
                pps = QByteArray(reinterpret_cast<const char *>(u), n);
        });
        if (sps.size() < 4 || pps.isEmpty())
            return false;
        Out o;
        o.u8(1); o.u8(sps[1]); o.u8(sps[2]); o.u8(sps[3]); o.u8(0xff);
        o.u8(0xe1); o.u16(int(sps.size())); o.b.append(sps);
        o.u8(1); o.u16(int(pps.size())); o.b.append(pps);
        t.config = o.b;
        *convert = true;
        return true;
    }
    if (c->codec_id == AV_CODEC_ID_HEVC && extra.size() > 22 && extra[0] == 1) {
        qstrcpy(t.entry, "hvc1");
        qstrcpy(t.configType, "hvcC");
        t.config = extra;
        return true;
    }
    if (c->codec_id == AV_CODEC_ID_AV1 && extra.size() > 3 && uint8_t(extra[0]) == 0x81) {
        qstrcpy(t.entry, "av01");
        qstrcpy(t.configType, "av1C");
        t.config = extra;
        return true;
    }
    return false;                               // (DivX, VC-1...: no browser plays them)
}

// ------------------------------------------------------------------- sound

// 16-bit stereo in, AAC out, 1024 samples at a time.
class Aac
{
public:
    using Done = std::function<void(QByteArray, qint64 at)>;     // at: in samples
    explicit Aac(Done done) : m_done(std::move(done)) {}
    ~Aac();
    bool open();
    void feed(const int16_t *stereo, qint64 at);                 // exactly 1024
    void finish();
    static int late();

private:
    void drain(bool wait);
    Done m_done;
#ifdef Q_OS_ANDROID
    AMediaCodec *m_codec = nullptr;
#else
    AVCodecContext *m_codec = nullptr;
#endif
};

#ifdef Q_OS_ANDROID
bool Aac::open()
{
    m_codec = AMediaCodec_createEncoderByType("audio/mp4a-latm");
    if (!m_codec)
        return false;
    AMediaFormat *f = AMediaFormat_new();
    AMediaFormat_setString(f, AMEDIAFORMAT_KEY_MIME, "audio/mp4a-latm");
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_SAMPLE_RATE, kRate);
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_CHANNEL_COUNT, 2);
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_BIT_RATE, 192000);
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_AAC_PROFILE, 2);
    AMediaFormat_setInt32(f, "max-input-size", 16384);
    const bool ok = AMediaCodec_configure(m_codec, f, nullptr, nullptr, AMEDIACODEC_CONFIGURE_FLAG_ENCODE) == AMEDIA_OK
                    && AMediaCodec_start(m_codec) == AMEDIA_OK;
    AMediaFormat_delete(f);
    return ok;
}
Aac::~Aac()
{
    if (m_codec) {
        AMediaCodec_stop(m_codec);
        AMediaCodec_delete(m_codec);
    }
}
// (Until the end of the sound; or, not waiting, what there is by now.)
void Aac::drain(bool wait)
{
    for (int64_t patience = wait ? 200000 : 0;;) {
        AMediaCodecBufferInfo info;
        const ssize_t i = AMediaCodec_dequeueOutputBuffer(m_codec, &info, patience);
        if (i == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED || i == AMEDIACODEC_INFO_OUTPUT_BUFFERS_CHANGED)
            continue;
        if (i < 0)
            return;
        size_t size = 0;
        const uint8_t *d = AMediaCodec_getOutputBuffer(m_codec, size_t(i), &size);
        if (d && info.size > 0 && !(info.flags & AMEDIACODEC_BUFFER_FLAG_CODEC_CONFIG))
            m_done(QByteArray(reinterpret_cast<const char *>(d) + info.offset, info.size),
                   (info.presentationTimeUs * kRate + 500000) / 1000000);
        AMediaCodec_releaseOutputBuffer(m_codec, size_t(i), false);
        if (info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM)
            return;
    }
}
void Aac::feed(const int16_t *stereo, qint64 at)
{
    // (It only takes more once what it has ready is taken from it.)
    for (int tries = 0; tries < 1000; ++tries) {
        const ssize_t i = AMediaCodec_dequeueInputBuffer(m_codec, tries ? 1000 : 0);
        if (i >= 0) {
            size_t size = 0;
            uint8_t *d = AMediaCodec_getInputBuffer(m_codec, size_t(i), &size);
            const size_t want = 1024 * 2 * sizeof(int16_t);
            if (d && size >= want)
                memcpy(d, stereo, want);
            AMediaCodec_queueInputBuffer(m_codec, size_t(i), 0, d && size >= want ? want : 0,
                                         uint64_t(at * 1000000 / kRate), 0);
            break;
        }
        drain(false);
    }
    drain(false);
}
void Aac::finish()
{
    const ssize_t i = AMediaCodec_dequeueInputBuffer(m_codec, 100000);
    if (i >= 0)
        AMediaCodec_queueInputBuffer(m_codec, size_t(i), 0, 0, 0, AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM);
    drain(true);
}
#else
bool Aac::open()
{
    const AVCodec *c = avcodec_find_encoder(AV_CODEC_ID_AAC);
    if (!c || !(m_codec = avcodec_alloc_context3(c)))
        return false;
    m_codec->sample_rate = kRate;
    m_codec->sample_fmt = AV_SAMPLE_FMT_FLTP;
    m_codec->bit_rate = 192000;
    m_codec->time_base = {1, kRate};
    av_channel_layout_default(&m_codec->ch_layout, 2);
    return avcodec_open2(m_codec, c, nullptr) >= 0;
}
Aac::~Aac() { avcodec_free_context(&m_codec); }
void Aac::drain(bool)
{
    Packet p(av_packet_alloc());
    while (avcodec_receive_packet(m_codec, p.get()) >= 0) {
        if (p->pts >= 0)
            m_done(QByteArray(reinterpret_cast<const char *>(p->data), p->size), p->pts);
        av_packet_unref(p.get());
    }
}
void Aac::feed(const int16_t *stereo, qint64 at)
{
    Frame f(av_frame_alloc());
    f->nb_samples = 1024;
    f->format = AV_SAMPLE_FMT_FLTP;
    f->sample_rate = kRate;
    f->pts = at;
    av_channel_layout_default(&f->ch_layout, 2);
    if (av_frame_get_buffer(f.get(), 0) < 0)
        return;
    for (int i = 0; i < 1024; ++i)
        for (int ch = 0; ch < 2; ++ch)
            reinterpret_cast<float *>(f->data[ch])[i] = stereo[i * 2 + ch] / 32768.f;
    avcodec_send_frame(m_codec, f.get());
    drain(false);
}
void Aac::finish()
{
    avcodec_send_frame(m_codec, nullptr);
    drain(true);
}
#endif

// How late this device's encoder puts the sound (in samples): each has its
// own way, and Android does not tell. A click is sent through it, once, and
// looked for in what comes out.
int Aac::late()
{
    static const int samples = [] {
        constexpr int click = 6 * 1024 + 300, frames = 16;
#ifdef Q_OS_ANDROID
        constexpr int usual = 2048;             // Android's own encoder
#else
        constexpr int usual = 0;
#endif
        std::vector<std::pair<QByteArray, qint64>> out;
        {
            Aac aac([&out](QByteArray d, qint64 at) { out.emplace_back(std::move(d), at); });
            if (!aac.open())
                return usual;
            std::vector<int16_t> pcm(frames * 1024 * 2);
            for (int i = 0; i < 48; ++i)
                pcm[size_t(click + i) * 2] = pcm[size_t(click + i) * 2 + 1] = i / 12 % 2 ? -24000 : 24000;
            for (int i = 0; i < frames; ++i)
                aac.feed(pcm.data() + i * 2048, i * 1024);
            aac.finish();
        }
        const AVCodec *c = avcodec_find_decoder(AV_CODEC_ID_AAC);
        AVCodecContext *dec = c ? avcodec_alloc_context3(c) : nullptr;
        if (!dec)
            return usual;
        dec->sample_rate = kRate;
        av_channel_layout_default(&dec->ch_layout, 2);
        dec->extradata = static_cast<uint8_t *>(av_mallocz(2 + AV_INPUT_BUFFER_PADDING_SIZE));
        memcpy(dec->extradata, "\x11\x90", 2);
        dec->extradata_size = 2;
        float loudest = 0;
        qint64 found = -1;
        if (avcodec_open2(dec, c, nullptr) >= 0) {
            Packet p(av_packet_alloc());
            Frame f(av_frame_alloc());
            for (const auto &[data, at] : out) {
                if (av_new_packet(p.get(), int(data.size())) < 0)
                    break;
                memcpy(p->data, data.constData(), size_t(data.size()));
                p->pts = at;
                if (avcodec_send_packet(dec, p.get()) >= 0)
                    while (avcodec_receive_frame(dec, f.get()) >= 0) {
                        if (f->format == AV_SAMPLE_FMT_FLTP)
                            for (int i = 0; i < f->nb_samples; ++i) {
                                const float v = std::abs(reinterpret_cast<const float *>(f->data[0])[i]);
                                if (v > loudest) {
                                    loudest = v;
                                    found = at + i;
                                }
                            }
                        av_frame_unref(f.get());
                    }
                av_packet_unref(p.get());
            }
        }
        avcodec_free_context(&dec);
        // (The middle of the click, give or take the sound's own ripple.)
        const qint64 by = found - (click + 24);
        const bool sure = loudest > 0.2f && by > -64 && by < 8192;
        qInfo("som para a TV: o codificador atrasa %lld amostras%s", qlonglong(by), sure ? "" : " (não é de fiar)");
        return !sure ? usual : by < 64 ? 0 : int(by);
    }();
    return samples;
}

// The film's sound: passed on when it is AAC already, or made into it.
class Sound
{
public:
    ~Sound()
    {
        avcodec_free_context(&m_dec);
        swr_free(&m_swr);
    }
    bool open(Track &t, const AVStream *s)
    {
        m_track = &t;
        m_stream = s;
        const AVCodecParameters *c = s->codecpar;
        t.video = false;
        if (c->codec_id == AV_CODEC_ID_AAC && c->sample_rate > 0) {
            t.scale = c->sample_rate;
            t.channels = c->ch_layout.nb_channels;
            t.config = QByteArray(reinterpret_cast<const char *>(c->extradata), c->extradata_size);
            m_adts = t.config.isEmpty();
            if (!m_adts)
                return true;
            // (Each packet of a broadcast says it by itself: said once here.)
            static const int rates[] = {96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000};
            int r = 0;
            while (r < 12 && rates[r] != c->sample_rate)
                ++r;
            if (r < 12) {
                const int v = (2 << 11) | (r << 7) | (qMin(t.channels, 7) << 3);
                t.config.append(char(v >> 8)).append(char(v));
                return true;
            }
        }
        const AVCodec *dec = avcodec_find_decoder(c->codec_id);
        if (!dec || !(m_dec = avcodec_alloc_context3(dec)))
            return false;
        avcodec_parameters_to_context(m_dec, c);
        m_dec->pkt_timebase = s->time_base;
        if (avcodec_open2(m_dec, dec, nullptr) < 0)
            return false;
        t.scale = kRate;
        t.channels = 2;
        t.config = QByteArray("\x11\x90", 2);       // AAC-LC, 48 kHz, stereo
        const int late = Aac::late();
        m_aac = std::make_unique<Aac>([this, late](QByteArray d, qint64 at) {
            if (at < late)
                return;         // (what the encoder puts before the sound)
            Sample x;
            x.data = std::move(d);
            x.dts = x.pts = at - late;
            m_track->add(std::move(x));
        });
        return m_aac->open();
    }
    // `zero`: the film's second where this stream begins.
    void packet(const AVPacket *p, double zero, double begins)
    {
        const double tb = av_q2d(m_stream->time_base);
        const int64_t ts = p->pts != AV_NOPTS_VALUE ? p->pts : p->dts;
        if (!m_dec) {
            if (ts == AV_NOPTS_VALUE)
                return;
            const double at = double(ts) * tb - begins - zero;
            if (at < 0)
                return;
            int skip = 0;
            if (m_adts && p->size > 7 && p->data[0] == 0xff && (p->data[1] & 0xf0) == 0xf0)
                skip = p->data[1] & 1 ? 7 : 9;
            Sample x;
            x.data = QByteArray(reinterpret_cast<const char *>(p->data) + skip, p->size - skip);
            x.dts = x.pts = qRound64(at * m_track->scale);
            m_track->add(std::move(x));
            return;
        }
        if (avcodec_send_packet(m_dec, p) < 0)
            return;
        Frame f(av_frame_alloc());
        while (avcodec_receive_frame(m_dec, f.get()) >= 0) {
            const int64_t t = f->best_effort_timestamp;
            if (t != AV_NOPTS_VALUE)
                decoded(f.get(), qRound64((double(t) * tb - begins - zero) * kRate));
            else if (m_clock >= 0)
                decoded(f.get(), m_clock + m_fifo.size() / 2);
            av_frame_unref(f.get());
        }
    }
    void finish() { if (m_aac) m_aac->finish(); }

private:
    void decoded(const AVFrame *f, qint64 at)
    {
        if (!m_swr || f->sample_rate != m_rate || f->format != m_format || f->ch_layout.nb_channels != m_channels) {
            swr_free(&m_swr);
            AVChannelLayout two, from;
            av_channel_layout_default(&two, 2);
            if (f->ch_layout.order == AV_CHANNEL_ORDER_UNSPEC)
                av_channel_layout_default(&from, f->ch_layout.nb_channels);
            else if (av_channel_layout_copy(&from, &f->ch_layout) < 0)
                return;
            const int made = swr_alloc_set_opts2(&m_swr, &two, AV_SAMPLE_FMT_S16, kRate, &from, AVSampleFormat(f->format),
                                                 f->sample_rate, 0, nullptr);
            av_channel_layout_uninit(&from);
            if (made < 0 || swr_init(m_swr) < 0) {
                swr_free(&m_swr);
                return;
            }
            m_rate = f->sample_rate;
            m_format = f->format;
            m_channels = f->ch_layout.nb_channels;
        }
        const int room = swr_get_out_samples(m_swr, f->nb_samples);
        std::vector<int16_t> pcm(size_t(qMax(0, room)) * 2);
        uint8_t *out = reinterpret_cast<uint8_t *>(pcm.data());
        const int n = swr_convert(m_swr, &out, room, const_cast<const uint8_t **>(f->extended_data), f->nb_samples);
        if (n <= 0)
            return;
        qint64 skip = 0;
        if (m_clock < 0) {
            // From the picture's first moment on, not before.
            skip = qMin<qint64>(n, qMax<qint64>(0, -at));
            if (skip == n)
                return;
            m_clock = at + skip;
        } else {
            // A hole in the film's sound (or a jump back): the clock follows.
            const qint64 ahead = at - (m_clock + qint64(m_fifo.size() / 2));
            if (ahead > kRate / 12 && ahead < 20 * kRate)
                m_fifo.insert(m_fifo.end(), size_t(ahead) * 2, 0);
        }
        m_fifo.insert(m_fifo.end(), pcm.begin() + skip * 2, pcm.begin() + n * 2);
        size_t used = 0;
        while (m_fifo.size() - used >= 2048) {
            m_aac->feed(m_fifo.data() + used, m_clock);
            used += 2048;
            m_clock += 1024;
        }
        m_fifo.erase(m_fifo.begin(), m_fifo.begin() + qsizetype(used));
    }

    Track *m_track = nullptr;
    const AVStream *m_stream = nullptr;
    bool m_adts = false;
    AVCodecContext *m_dec = nullptr;
    SwrContext *m_swr = nullptr;
    int m_rate = 0, m_format = -1, m_channels = 0;
    std::unique_ptr<Aac> m_aac;
    std::vector<int16_t> m_fifo;
    qint64 m_clock = -1;                        // the first sample in the queue
};

// ---------------------------------------------------------------- the work

// Between the thread that makes the pieces and the socket's.
struct Pipe {
    std::mutex lock;
    std::condition_variable room;
    std::deque<QByteArray> ready;
    qsizetype size = 0;
    bool gone = false, over = false;

    // false: nobody is listening any more.
    bool give(QByteArray b, const std::function<void()> &wake)
    {
        {
            std::unique_lock<std::mutex> l(lock);
            room.wait(l, [this] { return gone || size < kAhead; });
            if (gone)
                return false;
            size += b.size();
            ready.push_back(std::move(b));
        }
        wake();
        return true;
    }
};

void make(Input &in, int audio, const std::function<bool(QByteArray)> &give)
{
    Track video, sound;
    std::vector<Track *> tracks{&video};
    const AVStream *vs = in.fc->streams[in.video];
    bool convert = false;
    if (!picture(video, vs, &convert))
        return;
    Sound s;
    int as = audio >= 0 && audio < int(in.audios.size()) ? in.audios[size_t(audio)] : in.audios.empty() ? -1 : in.audios[0];
    if (as >= 0) {
        sound.id = 2;
        if (s.open(sound, in.fc->streams[as]))
            tracks.push_back(&sound);
        else
            as = -1;
    }
    // Streams nobody will see are not even read.
    for (unsigned i = 0; i < in.fc->nb_streams; ++i)
        in.fc->streams[i]->discard = int(i) == in.video || int(i) == as ? AVDISCARD_DEFAULT : AVDISCARD_ALL;
    if (!give(beginning(tracks)))
        return;

    // The order the pictures are decoded in is not the one they are shown
    // in, and MKV only tells the second: the first is made out of it.
    const int behind = behindOf(vs);
    const qint64 step = stepOf(vs);
    std::priority_queue<qint64, std::vector<qint64>, std::greater<>> times;
    qint64 lastDts = -1;
    const qint64 lead = behind * step;
    const double zero = in.start - leadOf(vs);
    int early = behind;
    const auto addPicture = [&](Sample x, qint64 dts) {
        x.dts = qMax(dts, lastDts + 1);
        lastDts = x.dts;
        video.add(std::move(x));
    };

    quint32 number = 0;
    qint64 pieceStart = 0;
    const double begin = begins(in);
    const double tb = av_q2d(vs->time_base);
    const auto send = [&] {
        bool any = false;
        for (const Track *t : tracks)
            any = any || !t->samples.empty();
        return !any || give(piece(tracks, ++number));
    };
    for (;;) {
        Packet p;
        if (!in.held.empty()) {
            p = std::move(in.held.front());
            in.held.pop_front();
        } else {
            in.at = -1;
            p = next(in);
        }
        if (!p)
            break;
        if (p->stream_index == as) {
            s.packet(p.get(), zero, begin);
            continue;
        }
        if (p->stream_index != in.video || p->size <= 0)
            continue;
        const int64_t ts = p->pts != AV_NOPTS_VALUE ? p->pts : p->dts;
        if (ts == AV_NOPTS_VALUE)
            continue;
        Sample x;
        x.key = p->flags & AV_PKT_FLAG_KEY;
        x.pts = qRound64((double(ts) * tb - begin - zero) * kVideoScale);
        // (Pictures shown before the first whole one lean on what is not here.)
        if (x.pts < lead)
            continue;
        x.data = convert ? sized(p->data, p->size) : QByteArray(reinterpret_cast<const char *>(p->data), p->size);
        times.push(x.pts);
        if (early > 0) {
            addPicture(std::move(x), lead - early * step);
            --early;
        } else {
            const qint64 dts = times.top();
            times.pop();
            addPicture(std::move(x), dts);
        }
        // A piece a second (the first ones shorter: it starts sooner).
        if (lastDts - pieceStart >= (number < 3 ? kVideoScale / 3 : kVideoScale)) {
            pieceStart = lastDts;
            if (!send())
                return;
        }
    }
    s.finish();
    for (Track *t : tracks) {
        if (!t->waiting)
            continue;
        t->last.duration = t->video ? quint32(step) : 1024;
        t->samples.push_back(std::move(t->last));
        t->waiting = false;
    }
    send();
}

void inThread(std::function<void()> f) { std::thread(std::move(f)).detach(); }

// `done` in the app's own thread, if whoever asked is still there.
template<typename T> void answer(const QPointer<QObject> &who, std::function<void(T)> done, T v)
{
    QMetaObject::invokeMethod(qApp, [who, done = std::move(done), v = std::move(v)] {
        if (who)
            done(v);
    });
}

} // namespace

namespace TvStream {

bool available() { return true; }

void probe(QObject *context, const QString &src, const QStringList &headers, std::function<void(QByteArray)> done)
{
    QPointer<QObject> who(context);
    inThread([=] {
        QByteArray json;
        if (auto in = take(src, headers)) {
            json = describe(*in);
            keep(std::move(in));
        }
        answer<QByteArray>(who, done, json);
    });
}

void seek(QObject *context, const QString &src, const QStringList &headers, double at, std::function<void(double)> done)
{
    QPointer<QObject> who(context);
    inThread([=] {
        double start = at;
        if (auto in = take(src, headers)) {
            for (unsigned i = 0; i < in->fc->nb_streams; ++i)
                in->fc->streams[i]->discard = AVDISCARD_DEFAULT;
            if (in->video >= 0 && seekTo(*in, at)) {
                start = in->start - leadOf(in->fc->streams[in->video]);
                keep(std::move(in));
            }
        }
        answer<double>(who, done, start);
    });
}

void serve(QTcpSocket *socket, const QString &src, const QStringList &headers, double at, int audio)
{
    auto pipe = std::make_shared<Pipe>();
    QPointer<QTcpSocket> sock(socket);
    auto began = std::make_shared<bool>(false);
    const auto pump = [sock, pipe, began] {
        if (!sock)
            return;
        bool over = false;
        while (sock->bytesToWrite() < 2 * 1024 * 1024) {
            QByteArray b;
            {
                std::lock_guard<std::mutex> l(pipe->lock);
                if (pipe->ready.empty()) {
                    over = pipe->over;
                    break;
                }
                b = std::move(pipe->ready.front());
                pipe->ready.pop_front();
                pipe->size -= b.size();
            }
            pipe->room.notify_all();
            if (!*began)
                sock->write("HTTP/1.1 200 OK\r\nContent-Type: video/mp4\r\nAccess-Control-Allow-Origin: *\r\n"
                            "Cache-Control: no-store\r\nConnection: close\r\n\r\n");
            *began = true;
            sock->write(b);
        }
        if (over) {
            if (!*began)        // nothing a browser could play
                sock->write("HTTP/1.1 415 Unsupported Media Type\r\nAccess-Control-Allow-Origin: *\r\n"
                            "Content-Length: 0\r\nConnection: close\r\n\r\n");
            *began = true;
            sock->disconnectFromHost();
        }
    };
    const auto stop = [pipe] {
        {
            std::lock_guard<std::mutex> l(pipe->lock);
            pipe->gone = true;
            pipe->ready.clear();
            pipe->size = 0;
        }
        pipe->room.notify_all();
    };
    QObject::connect(socket, &QTcpSocket::bytesWritten, socket, pump);
    QObject::connect(socket, &QTcpSocket::disconnected, socket, stop);
    QObject::connect(socket, &QObject::destroyed, stop);
    const auto wake = [pump] { QMetaObject::invokeMethod(qApp, pump); };
    inThread([=] {
        if (auto in = take(src, headers, true)) {
            for (unsigned i = 0; i < in->fc->nb_streams; ++i)
                in->fc->streams[i]->discard = AVDISCARD_DEFAULT;
            if (in->video >= 0 && seekTo(*in, at)) {
                make(*in, audio, [&](QByteArray b) { return pipe->give(std::move(b), wake); });
                in->held.clear();
                in->at = -1;
            }
            keep(std::move(in));
        }
        {
            std::lock_guard<std::mutex> l(pipe->lock);
            pipe->over = true;
        }
        wake();
    });
}

} // namespace TvStream

#endif
