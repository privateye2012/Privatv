#include "tvfile.h"
#include "filmnet.h"

#include <QElapsedTimer>
#include <QHash>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QPointer>
#include <QRegularExpression>
#include <QTcpSocket>
#include <QTimer>
#include <QtEndian>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <map>

// Everything read here comes from outside: each size is checked before it is
// believed.

namespace {

constexpr qint64 kPartMost = 24 * 1024 * 1024;      // an index longer than this is not one
constexpr size_t kSamplesMost = 4000000;

// ---------------------------------------------------------------- Matroska

enum : quint32 {
    Ebml = 0x1A45DFA3, Segment = 0x18538067, SeekHead = 0x114D9B74, Info = 0x1549A966, Tracks = 0x1654AE6B,
    Cues = 0x1C53BB6B, ClusterId = 0x1F43B675,
};

// Big-endian number of up to 8 bytes.
quint64 number(QByteArrayView v)
{
    quint64 n = 0;
    for (qsizetype i = 0; i < v.size() && i < 8; ++i)
        n = n << 8 | quint8(v[i]);
    return n;
}

struct El {
    quint32 id = 0;
    qint64 size = 0;                // -1: until the next one of its kind
    int head = 0;                   // bytes before what is in it
};
bool readEl(QByteArrayView v, El *e)
{
    if (v.isEmpty())
        return false;
    const quint8 a = quint8(v[0]);
    const int il = a & 0x80 ? 1 : a & 0x40 ? 2 : a & 0x20 ? 3 : a & 0x10 ? 4 : 0;
    if (!il || v.size() <= il)
        return false;
    e->id = quint32(number(v.first(il)));
    const quint8 b = quint8(v[il]);
    int sl = 1;
    while (sl <= 8 && !(b & (0x80 >> (sl - 1))))
        ++sl;
    if (sl > 8 || v.size() < il + sl)
        return false;
    const quint64 most = (quint64(1) << (7 * sl)) - 1;
    const quint64 n = number(v.sliced(il, sl)) & most;
    e->size = n == most ? -1 : qint64(n);
    e->head = il + sl;
    return true;
}
// Each element inside another. each(id, all of it, what is in it)
template<typename F> void within(QByteArrayView v, F each)
{
    El e;
    while (readEl(v, &e) && e.size >= 0 && e.size <= v.size() - e.head) {
        each(e.id, v.first(e.head + e.size), v.sliced(e.head, e.size));
        v = v.sliced(e.head + e.size);
    }
}

QByteArray be(quint64 n, int bytes)
{
    QByteArray b(bytes, '\0');
    for (int i = 0; i < bytes; ++i)
        b[bytes - 1 - i] = char(n >> (8 * i));
    return b;
}
QByteArray idBytes(quint32 id) { return be(id, id > 0xffffff ? 4 : id > 0xffff ? 3 : id > 0xff ? 2 : 1); }
QByteArray sizeBytes(qint64 n, int width = 0)
{
    if (!width)
        width = n < 0x7f ? 1 : n < 0x3fff ? 2 : n < 0x1fffff ? 3 : n < 0xfffffff ? 4 : 8;
    return be(quint64(n) | quint64(1) << (7 * width), width);
}
QByteArray el(quint32 id, const QByteArray &in) { return idBytes(id) + sizeBytes(in.size()) + in; }
QByteArray num(quint32 id, quint64 n, int bytes = 0)
{
    if (!bytes)
        for (bytes = 1; bytes < 8 && n >> (8 * bytes); ++bytes) { }
    return el(id, be(n, bytes));
}
QByteArray real(quint32 id, double d)
{
    quint64 n;
    memcpy(&n, &d, 8);
    return el(id, be(n, 8));
}
// (Two bytes at least.)
QByteArray nothing(qint64 bytes)
{
    if (bytes < 2)
        return {};
    const int width = bytes < 100 ? 1 : 8;
    return "\xEC" + sizeBytes(bytes - 1 - width, width) + QByteArray(bytes - 1 - width, '\0');
}

int roomFor(double seconds) { return int(qBound(420.0, 300 + 130 * seconds, 32000.0)); }

struct Entry { double time; qsizetype piece; qint64 plus; };    // a point to jump to

} // namespace

// ------------------------------------------------------------- what is made

int TvFile::madeSize(const Piece &p) const
{
    switch (p.kind()) {
    case Head: return int(m_head.size());
    case Room: return m_rooms[p.which()].size;
    case Cluster: return 22;
    case Block: return 9;
    case Run: break;
    }
    return 0;
}

QByteArray TvFile::made(const Piece &p) const
{
    switch (p.kind()) {
    case Head: return m_head;
    case Room: return room(m_rooms[p.which()]);
    case Cluster: {
        const Group &g = m_groups[p.which()];
        return idBytes(ClusterId) + sizeBytes(g.size, 8) + num(0xE7, quint64(g.time), 8);
    }
    case Block: {
        const quint32 w = p.which();
        return "\xA3" + sizeBytes(p.len + 4, 4) + sizeBytes(w >> 16 & 0x7f, 1) + be(w & 0xffff, 2) + QByteArray(1, w >> 23 & 1 ? '\x80' : '\0');
    }
    case Run: break;
    }
    return {};
}

QByteArray TvFile::room(const Space &s) const
{
    const auto units = [this](double secs) { return qint64(std::llround(secs * 1e9 / m_scale)); };
    QByteArray out, group;
    const bool inside = s.group >= 0 || s.hide;
    qint64 base = s.hide ? s.time : s.group < 0 ? units(s.from) : m_groups[size_t(s.group)].time;
    if (s.hide)
        out = idBytes(ClusterId) + (s.total < 0 ? QByteArray("\x01\xff\xff\xff\xff\xff\xff\xff") : sizeBytes(s.total, 8)) + num(0xE7, quint64(s.time), 8);
    const auto close = [&] {
        if (inside)
            out += group;
        else if (!group.isEmpty())
            out += idBytes(ClusterId) + sizeBytes(group.size() + 10, 8) + num(0xE7, quint64(qMax<qint64>(0, base)), 8) + group;
        group.clear();
    };
    const qint64 a = qint64(s.from * 1000), b = qint64(s.to * 1000);
    auto it = std::lower_bound(m_cues.begin(), m_cues.end(), a, [](const Cue &c, qint64 t) { return c.from < t; });
    for (; it != m_cues.end() && it->from < b; ++it) {
        const qint64 t = units(it->from / 1000.0);
        if (t - base > 32700) {
            if (inside)
                break;
            close();
            base = t;
        }
        const QByteArray g = el(0xA0, el(0xA1, sizeBytes(m_track, 1) + be(quint64(t - base) & 0xffff, 2) + QByteArray(1, '\0') + it->text)
                                          + num(0x9B, quint64(qMax<qint64>(1, units((it->to - it->from) / 1000.0)))));
        // (Room for what closes this one and for the filling after it.)
        if (out.size() + group.size() + g.size() + 22 + 9 > s.size)
            break;
        group += g;
    }
    close();
    if (s.hide)
        return out + nothing(s.size - out.size() - 2) + "\xEC" + sizeBytes(s.hide, 1);
    return out + nothing(s.size - out.size());
}

// The beginning of a cluster of the original: made part of ours, that takes
// its place with the subtitles first.
void TvFile::look(Space &s, QByteArrayView v) const
{
    s.looked = true;
    El e;
    if (!readEl(v, &e) || e.id != ClusterId)
        return;
    qsizetype at = e.head;
    bool timed = false;
    El in;
    while (at < v.size() && readEl(v.sliced(at), &in) && (in.id == 0xBF || in.id == 0xE7 || in.id == 0xA7 || in.id == 0xAB)
           && in.size >= 0 && in.size <= 8 && at + in.head + in.size <= v.size()) {
        if (in.id == 0xE7) {
            s.time = qint64(number(v.sliced(at + in.head, in.size)));
            timed = true;
        }
        at += in.head + in.size;
    }
    // (Times inside a cluster do not go further than this from its own.)
    if (!timed || at > 120 || s.to * 1e9 / m_scale - double(s.time) > 32700 || double(s.time) - s.from * 1e9 / m_scale > 32700)
        return;
    s.hide = int(at);
    s.total = e.size < 0 ? -1 : s.size - 12 + e.head + e.size;
}

void TvFile::setSubtitles(const QByteArray &srt, double shift, double scale)
{
    static const QRegularExpression times(QStringLiteral("(\\d+):(\\d+):(\\d+),(\\d+) --> (\\d+):(\\d+):(\\d+),(\\d+)"));
    static const QRegularExpression tags(QStringLiteral("<[^>\\n]*>|\\{[^}\\n]*\\}"));
    m_cues.clear();
    for (const QString &block : QString::fromUtf8(srt).split(QStringLiteral("\n\n"), Qt::SkipEmptyParts)) {
        const QStringList lines = block.trimmed().split(QLatin1Char('\n'));
        const auto m = times.match(lines.value(1));
        if (!m.hasMatch())
            continue;
        const auto ms = [&](int i) {
            const double t = m.captured(i).toInt() * 3600.0 + m.captured(i + 1).toInt() * 60 + m.captured(i + 2).toInt() + m.captured(i + 3).toInt() / 1000.0;
            return qint64((t * scale + shift) * 1000);
        };
        Cue c{ms(1), ms(5), lines.mid(2).join(QLatin1Char('\n')).remove(tags).trimmed().left(300).toUtf8()};
        if (c.to > c.from && c.to > 0 && !c.text.isEmpty()) {
            c.from = qMax<qint64>(0, c.from);
            m_cues.push_back(std::move(c));
        }
    }
    std::stable_sort(m_cues.begin(), m_cues.end(), [](const Cue &a, const Cue &b) { return a.from < b.from; });
}

// ------------------------------------------------------------- making it

// Sound that a TV's own player knows, whatever the brand. (DTS and TrueHD
// need a licence that many no longer pay; FLAC, Opus and Vorbis, luck.)
static bool anyTvKnows(const QByteArray &codec)
{
    return codec.startsWith("A_AAC") || codec == "A_AC3" || codec == "A_EAC3" || codec == "A_MPEG/L3" || codec == "A_MPEG/L2";
}

class TvFileMaker : public QObject
{
public:
    using Done = std::function<void(std::shared_ptr<TvFile>)>;
    TvFileMaker(QNetworkAccessManager *nam, const QUrl &src, const QStringList &headers, const QStringList &langs, Done done)
        : QObject(nam), m_nam(nam), m_langs(langs), m_done(std::move(done)), m_file(std::make_shared<TvFile>())
    {
        m_file->m_src = src;
        m_file->m_headers = headers;
        QTimer::singleShot(30000, this, [this] { fail("demorou"); });
        fetch(0, 512 * 1024, [this] {
            if (m_buf.startsWith("\x1A\x45\xDF\xA3"))
                mkvBegin();
            else if (m_buf.mid(4, 4) == "ftyp")
                mp4Walk();
            else
                fail("não é MKV nem MP4");
        });
    }

    static QNetworkRequest request(const TvFile &f, const QByteArray &range)
    {
        return FilmNet::request(f.m_src, f.m_headers, "bytes=" + range);
    }

private:
    void fail(const char *why)
    {
        qInfo("TV: sem legendas dentro do filme (%s)", why);
        finish(nullptr);
    }
    void finish(std::shared_ptr<TvFile> f)
    {
        if (!m_done)
            return;
        const Done done = std::move(m_done);
        m_done = nullptr;
        if (m_reply)
            m_reply->abort();
        deleteLater();
        done(std::move(f));
    }

    // Bytes of the original: m_buf holds what is there from m_from on.
    void fetch(qint64 from, qint64 len, std::function<void()> then)
    {
        if (++m_asked > 60 || len > kPartMost)
            return fail("índice fora do normal");
        if (m_total >= 0)
            len = qMin(len, m_total - from);
        if (from < 0 || len <= 0)
            return fail("ficheiro cortado");
        auto *r = m_nam->get(request(*m_file, QByteArray::number(from) + '-' + QByteArray::number(from + len - 1)));
        m_reply = r;
        connect(r, &QNetworkReply::metaDataChanged, this, [r] {
            // (No jumping in it: the TV could not either.)
            if (r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt() == 200)
                r->abort();
        });
        connect(r, &QNetworkReply::finished, this, [this, r, from, len, then = std::move(then)] {
            r->deleteLater();
            if (!m_done)
                return;
            if (FilmNet::stale(m_file->m_src, r))
                return fetch(from, len, then);
            const QByteArray range = r->rawHeader("Content-Range");
            const qint64 total = range.mid(range.lastIndexOf('/') + 1).toLongLong();
            if (r->error() != QNetworkReply::NoError || r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt() != 206 || total <= 0)
                return fail("não abre aos bocados");
            m_total = total;
            m_buf = r->readAll();
            m_from = from;
            if (m_buf.size() < qMin(len, total - from))
                return fail("ficheiro cortado");
            then();
        });
    }
    bool have(qint64 at, qint64 len) const
    {
        return at >= m_from && at + qMin(len, qMax<qint64>(0, m_total - at)) <= m_from + m_buf.size() && at < m_from + m_buf.size();
    }
    QByteArrayView view(qint64 at) const { return QByteArrayView(m_buf).sliced(at - m_from); }

    // -------------------------------------------------------- from an MKV
    void mkvBegin()
    {
        El e;
        if (!readEl(m_buf, &e) || e.size < 0 || e.size > 4096)
            return fail("cabeçalho estranho");
        m_ebml = m_buf.first(e.head + e.size);
        El s;
        if (!readEl(QByteArrayView(m_buf).sliced(m_ebml.size()), &s) || s.id != Segment)
            return fail("cabeçalho estranho");
        m_data = m_at = m_ebml.size() + s.head;
        m_end = s.size < 0 ? m_total : qMin(m_total, m_data + s.size);
        mkvWalk();
    }
    // What comes before the pictures, one element after the other.
    void mkvWalk()
    {
        while (m_at < m_end) {
            if (!have(m_at, 12))
                return fetch(m_at, 256 * 1024, [this] { mkvWalk(); });
            El e;
            if (!readEl(view(m_at), &e))
                return fail("elemento estranho");
            if (e.id == ClusterId) {
                m_first = m_at;
                return mkvIndex();
            }
            if (e.size < 0)
                return fail("elemento sem tamanho");
            if (e.id == SeekHead || e.id == Info || e.id == Tracks || e.id == Cues) {
                if (!have(m_at, e.head + e.size))
                    return fetch(m_at, e.head + e.size, [this] { mkvWalk(); });
                mkvPart(e);
            }
            m_at += e.head + e.size;
        }
        fail("sem imagens");
    }
    void mkvPart(const El &e)
    {
        if (view(m_at).size() < e.head + e.size)
            return;
        const QByteArray in = view(m_at).sliced(e.head, e.size).toByteArray();
        if (e.id == Info)
            m_info = in;
        else if (e.id == Tracks)
            m_tracks = in;
        else if (e.id == Cues) {
            m_index = in;
            m_indexAt = m_at;
        } else
            within(in, [this](quint32 id, QByteArrayView, QByteArrayView s) {
                if (id != 0x4DBB)
                    return;
                quint32 what = 0;
                qint64 pos = -1;
                within(s, [&](quint32 i, QByteArrayView, QByteArrayView v) {
                    if (i == 0x53AB)
                        what = quint32(number(v));
                    else if (i == 0x53AC)
                        pos = qint64(number(v));
                });
                if (pos > 0 && pos < m_end - m_data)
                    m_seek[what].append(m_data + pos);
            });
    }
    void mkvIndex()
    {
        if (m_info.isEmpty() || m_tracks.isEmpty())
            return fail("faltam as faixas");
        if (!m_index.isEmpty())
            return mkvMake();
        // At the end of the file: where it says, or where another list says.
        for (quint32 id : {quint32(Cues), quint32(SeekHead)}) {
            for (qint64 at : m_seek.value(id)) {
                if (at < m_first || m_looked.contains(at))
                    continue;
                m_at = at;
                if (!have(at, 12))
                    return fetch(at, 512 * 1024, [this] { mkvIndex(); });
                El e;
                if (!readEl(view(at), &e) || e.id != id || e.size < 0) {
                    m_looked.append(at);
                    continue;
                }
                if (!have(at, e.head + e.size))
                    return fetch(at, e.head + e.size, [this] { mkvIndex(); });
                m_looked.append(at);
                mkvPart(e);
                return mkvIndex();
            }
        }
        fail("sem índice");
    }
    void mkvMake()
    {
        TvFile &f = *m_file;
        double duration = 0;
        QByteArray info;
        within(m_info, [&](quint32 id, QByteArrayView all, QByteArrayView v) {
            if (id == 0xBF)                     // (a sum of what was there)
                return;
            info += all;
            if (id == 0x2AD7B1 && number(v) > 0)
                f.m_scale = double(number(v));
            if (id == 0x4489 && v.size() == 4) {
                const quint32 n = quint32(number(v));
                float x;
                memcpy(&x, &n, 4);
                duration = double(x);
            } else if (id == 0x4489 && v.size() == 8) {
                const quint64 n = number(v);
                memcpy(&duration, &n, 8);
            }
        });
        const double unit = f.m_scale / 1e9;
        if (!(duration > 0) || !(duration * unit < 48 * 3600))
            return fail("sem duração");

        // The tracks: the same, with ours as the subtitles to show.
        struct Track { quint64 number = 0; int type = 0; QByteArray lang = "eng", codec, name, rest, all; };
        std::vector<Track> tracks;
        within(m_tracks, [&](quint32 id, QByteArrayView all, QByteArrayView entry) {
            if (id != 0xAE)
                return;
            Track t;
            t.all = all.toByteArray();
            within(entry, [&](quint32 i, QByteArrayView part, QByteArrayView v) {
                if (i == 0xD7)
                    t.number = number(v);
                else if (i == 0x83)
                    t.type = int(number(v));
                else if (i == 0x22B59C)
                    t.lang = v.toByteArray();
                else if (i == 0x86)
                    t.codec = v.toByteArray();
                else if (i == 0x536E)
                    t.name = v.toByteArray().toLower();
                if (i != 0x88 && i != 0x55AA && i != 0xBF)
                    t.rest += part;
            });
            tracks.push_back(std::move(t));
        });
        quint64 video = 0;
        f.m_track = 1;
        for (const Track &t : tracks) {
            if (t.type == 1 && !video)
                video = t.number;
            f.m_track = qMax(f.m_track, int(qMin<quint64>(t.number, 1000)) + 1);
        }
        if (!video || video > 126 || f.m_track > 126)
            return fail("faixas fora do normal");
        const Track *voice = nullptr, *first = nullptr;
        for (const Track &t : tracks)
            if (!first && t.type == 2)
                first = &t;
        // In that language; and there, one that any TV knows, if there is one.
        const auto find = [&](const QByteArray &lang) {
            for (const bool any : {false, true})
                for (const Track &t : tracks)
                    if (!voice && t.type == 2 && t.lang == lang
                        && (any || (anyTvKnows(t.codec) && !t.name.contains("comment"))))
                        voice = &t;
        };
        for (const QString &l : m_langs)
            find(l.toLatin1());
        if (!voice && first && !anyTvKnows(first->codec))
            find(first->lang);
        QByteArray list, others;
        for (const Track &t : tracks)
            if (t.type == 1)
                list += t.all;
        if (voice)
            list += el(0xAE, voice->rest + num(0x88, 1));
        for (const Track &t : tracks) {
            if (t.type == 1 || &t == voice)
                continue;
            if (t.type == 2)
                list += voice ? el(0xAE, t.rest + num(0x88, 0)) : t.all;
            else
                others += t.type == 17 ? el(0xAE, t.rest + num(0x88, 0) + num(0x55AA, 0)) : t.all;
        }
        list += ours() + others;

        // Where the film may be cut: the clusters the index knows.
        std::map<qint64, double> marks;
        for (const bool any : {false, true}) {
            within(m_index, [&](quint32 id, QByteArrayView, QByteArrayView point) {
                if (id != 0xBB)
                    return;
                double time = -1;
                within(point, [&](quint32 i, QByteArrayView, QByteArrayView v) {
                    if (i == 0xB3)
                        time = double(number(v)) * unit;
                    if (i != 0xB7 || time < 0)
                        return;
                    quint64 track = 0;
                    qint64 pos = -1;
                    within(v, [&](quint32 j, QByteArrayView, QByteArrayView w) {
                        if (j == 0xF7)
                            track = number(w);
                        else if (j == 0xF1)
                            pos = qint64(number(w));
                    });
                    if ((track == video || any) && pos >= m_first - m_data && pos < m_end - m_data && time < duration * unit + 60
                        && !marks.count(m_data + pos))
                        marks[m_data + pos] = time;
                });
            });
            if (!marks.empty())
                break;
        }
        if (marks.empty() || marks.size() > 200000)
            return fail("índice vazio");
        marks.emplace(m_first, 0);
        const qint64 lastMark = marks.rbegin()->first;
        qint64 end = m_end;
        if (m_indexAt > lastMark)
            end = qMin(end, m_indexAt);
        for (const auto &positions : std::as_const(m_seek))
            for (qint64 p : positions)
                if (p > lastMark)
                    end = qMin(end, p);

        std::vector<Entry> points;
        f.m_pieces.push_back({});
        double time = -1, room = -10;
        qint64 run = -1;
        const auto runTo = [&](qint64 to) {
            for (qint64 at = run; run >= 0 && at < to;) {
                const quint32 n = quint32(qMin<qint64>(to - at, 1 << 30));
                f.m_pieces.push_back({0, at, n, quint32(TvFile::Run) << 29});
                at += n;
            }
        };
        for (const auto &[pos, when] : marks) {
            if (when <= time)                   // (going back in time: only passed by)
                continue;
            time = when;
            if (time - room < 2) {
                points.push_back({time / unit, -1, pos});
                continue;
            }
            runTo(pos);
            run = pos;
            room = time;
            if (!f.m_rooms.empty())
                f.m_rooms.back().to = time;
            points.push_back({time / unit, qsizetype(f.m_pieces.size()), 0});
            f.m_pieces.push_back({0, 0, 0, quint32(TvFile::Room) << 29 | quint32(f.m_rooms.size())});
            f.m_rooms.push_back({time, time, 0});
        }
        runTo(end);
        f.m_rooms.back().to = duration * unit + 2;
        layOut(m_ebml, info, list, points, video);
    }

    QByteArray ours() const
    {
        return el(0xAE, num(0xD7, quint64(m_file->m_track)) + num(0x73C5, 0x4A494D4D59) + num(0x83, 17) + num(0xB9, 1) + num(0x88, 1)
                            + num(0x55AA, 1) + num(0x9C, 0) + el(0x22B59C, "por") + el(0x536E, "JIMMY") + el(0x86, "S_TEXT/UTF8"));
    }

    // The beginning, with an index of the new places, and where each piece is.
    void layOut(const QByteArray &ebml, const QByteArray &info, const QByteArray &tracks, const std::vector<Entry> &points, quint64 video)
    {
        TvFile &f = *m_file;
        f.m_rooms.front().from = 0;
        for (TvFile::Space &s : f.m_rooms)
            s.size = roomFor(s.to - s.from);
        for (const TvFile::Space &s : f.m_rooms)
            if (s.group >= 0)
                f.m_groups[size_t(s.group)].size += s.size;
        const qint64 data = ebml.size() + 12;
        const auto head = [&](bool real) {
            QByteArray cues;
            size_t p = 0;
            for (const Entry &e : points) {
                qint64 at = 0;
                if (real && e.piece >= 0) {
                    at = f.m_pieces[size_t(e.piece)].at;
                } else if (real) {
                    while (p + 1 < f.m_pieces.size() && !(f.m_pieces[p].kind() == TvFile::Run && e.plus >= f.m_pieces[p].src && e.plus < f.m_pieces[p].src + f.m_pieces[p].len))
                        ++p;
                    at = f.m_pieces[p].at + e.plus - f.m_pieces[p].src;
                }
                cues += el(0xBB, num(0xB3, quint64(e.time), 8) + el(0xB7, num(0xF7, video, 1) + num(0xF1, quint64(qMax<qint64>(0, at - data)), 8)));
            }
            const QByteArray i = el(Info, info), t = el(Tracks, tracks), c = el(Cues, cues);
            const auto seek = [](quint32 id, qint64 pos) { return el(0x4DBB, el(0x53AB, idBytes(id)) + num(0x53AC, quint64(pos), 8)); };
            const qint64 sk = el(SeekHead, seek(Info, 0) + seek(Tracks, 0) + seek(Cues, 0)).size();
            return ebml + idBytes(Segment) + sizeBytes(real ? f.m_size - data : 0, 8)
                   + el(SeekHead, seek(Info, sk) + seek(Tracks, sk + i.size()) + seek(Cues, sk + i.size() + t.size())) + i + t + c;
        };
        f.m_head = head(false);
        qint64 at = 0;
        for (TvFile::Piece &p : f.m_pieces) {
            p.at = at;
            at += f.madeSize(p) + p.len;
        }
        f.m_size = at;
        const QByteArray whole = head(true);
        if (whole.size() != f.m_head.size())
            return fail("contas erradas");
        f.m_head = whole;
        f.m_pieces.shrink_to_fit();
        finish(m_file);
    }

    // -------------------------------------------------------- from an MP4
    void mp4Walk()
    {
        while (m_at < m_total) {
            if (!have(m_at, 16))
                return fetch(m_at, 256 * 1024, [this] { mp4Walk(); });
            const QByteArrayView v = view(m_at);
            if (v.size() < 8)
                break;
            qint64 size = qint64(number(v.first(4)));
            const QByteArray type = v.sliced(4, 4).toByteArray();
            if (size == 1 && v.size() >= 16)
                size = qint64(number(v.sliced(8, 8)));
            if (size == 0)
                size = m_total - m_at;
            if (size < 8 || size > m_total - m_at || type == "moof")
                break;
            if (type == "moov") {
                if (!have(m_at, size))
                    return fetch(m_at, size, [this] { mp4Walk(); });
                return mp4Make(view(m_at).sliced(8, size - 8));
            }
            m_at += size;
        }
        fail("MP4 sem índice");
    }
    template<typename F> static void boxes(QByteArrayView v, F each)
    {
        while (v.size() >= 8) {
            qint64 size = qint64(number(v.first(4)));
            qint64 head = 8;
            if (size == 1 && v.size() >= 16) {
                size = qint64(number(v.sliced(8, 8)));
                head = 16;
            }
            if (size == 0)
                size = v.size();
            if (size < head || size > v.size())
                return;
            each(v.sliced(4, 4).toByteArray(), v.sliced(head, size - head));
            v = v.sliced(size);
        }
    }
    struct Mp4Track {
        QByteArray kind, lang = "und", entry;
        quint32 scale = 0;
        double shift = 0;                       // seconds
        QByteArrayView stts, ctts, stss, stsz, stsc, stco, co64;
        bool hasStss = false;
    };
    struct Sample { qint64 src; qint64 time; quint32 size; quint8 track; bool key; };

    void mp4Make(QByteArrayView moov)
    {
        std::vector<Mp4Track> traks;
        quint32 movieScale = 1000;
        bool pieces = false;
        boxes(moov, [&](const QByteArray &type, QByteArrayView v) {
            if (type == "mvhd" && v.size() >= 24)
                movieScale = quint32(number(v.sliced(v[0] ? 20 : 12, 4)));
            pieces = pieces || type == "mvex";
        });
        boxes(moov, [&](const QByteArray &type, QByteArrayView trak) {
            if (type != "trak")
                return;
            Mp4Track t;
            double empty = 0;
            qint64 media = 0;
            boxes(trak, [&](const QByteArray &a, QByteArrayView v) {
                if (a == "edts")
                    boxes(v, [&](const QByteArray &b, QByteArrayView e) {
                        if (b != "elst" || e.size() < 8)
                            return;
                        const int w = e[0] ? 8 : 4;
                        const quint64 n = number(e.sliced(4, 4));
                        for (quint64 i = 0; i < n && i < 2 && 8 + qint64(i + 1) * (2 * w + 4) <= e.size(); ++i) {
                            const QByteArrayView x = e.sliced(8 + qint64(i) * (2 * w + 4));
                            const qint64 at = w == 8 ? qint64(number(x.sliced(8, 8))) : qint64(qint32(quint32(number(x.sliced(4, 4)))));
                            if (at >= 0) {
                                media = at;
                                break;
                            }
                            if (movieScale)
                                empty += double(number(x.first(w))) / movieScale;
                        }
                    });
                if (a != "mdia")
                    return;
                boxes(v, [&](const QByteArray &b, QByteArrayView m) {
                    if (b == "mdhd" && m.size() >= (m[0] ? 34 : 22)) {
                        t.scale = quint32(number(m.sliced(m[0] ? 20 : 12, 4)));
                        const quint32 l = quint32(number(m.sliced(m[0] ? 32 : 20, 2)));
                        for (int k = 0; k < 3; ++k)
                            t.lang[k] = char((l >> (10 - 5 * k) & 31) + 0x60);
                    } else if (b == "hdlr" && m.size() >= 12) {
                        t.kind = m.sliced(8, 4).toByteArray();
                    } else if (b == "minf") {
                        boxes(m, [&](const QByteArray &c, QByteArrayView s) {
                            if (c != "stbl")
                                return;
                            boxes(s, [&](const QByteArray &d, QByteArrayView x) {
                                if (x.size() < 8)
                                    return;
                                if (d == "stsd")
                                    t.entry = x.sliced(8).toByteArray();
                                else if (d == "stts")
                                    t.stts = x;
                                else if (d == "ctts")
                                    t.ctts = x;
                                else if (d == "stss") {
                                    t.stss = x;
                                    t.hasStss = true;
                                } else if (d == "stsz")
                                    t.stsz = x;
                                else if (d == "stsc")
                                    t.stsc = x;
                                else if (d == "stco")
                                    t.stco = x;
                                else if (d == "co64")
                                    t.co64 = x;
                            });
                        });
                    }
                });
            });
            if (t.scale)
                t.shift = empty - double(media) / t.scale;
            traks.push_back(std::move(t));
        });
        if (pieces)
            return fail("MP4 aos bocados");

        TvFile &f = *m_file;
        f.m_scale = 1000000;
        std::vector<Sample> all;
        struct Out { int number; QByteArray entry; QByteArray lang; bool video; };
        std::vector<Out> outs;
        double seconds = 0;
        bool hadSound = false, sound = false, video = false;
        for (const Mp4Track &t : traks) {
            const bool pic = t.kind == "vide";
            if ((!pic && t.kind != "soun") || (pic && video))
                continue;
            hadSound = hadSound || !pic;
            const int n = int(outs.size()) + 1;
            double length = 0, frame = 0;
            std::vector<Sample> mine;
            if (n > 120 || !samples(t, quint8(n), pic, mine, &length, &frame)) {
                if (pic)
                    return fail("imagem sem índice");
                continue;
            }
            const QByteArray entry = describe(t.entry, pic, frame);
            if (entry.isEmpty()) {
                if (pic)
                    return fail("imagem de outro tipo");
                continue;
            }
            // (Cut from a longer one: what comes before its beginning is not to be seen.)
            if (std::any_of(mine.begin(), mine.end(), [](const Sample &x) { return x.time < -150; }))
                return fail("MP4 cortado de outro");
            all.insert(all.end(), mine.begin(), mine.end());
            if (all.size() > kSamplesMost)
                return fail("índice fora do normal");
            seconds = qMax(seconds, length);
            outs.push_back({n, entry, t.lang, pic});
            (pic ? video : sound) = true;
        }
        if (!video || (hadSound && !sound) || all.empty())
            return fail("nada que se saiba juntar");
        // (Picture first when both start at the same place; in the order they
        // are in the file, or the original would be read back and forth.)
        std::stable_sort(all.begin(), all.end(), [](const Sample &a, const Sample &b) { return a.src < b.src; });

        const int v = std::find_if(outs.begin(), outs.end(), [](const Out &o) { return o.video; })->number;
        std::vector<Entry> points;
        f.m_pieces.reserve(all.size() + all.size() / 40 + 16);
        f.m_pieces.push_back({});
        qint64 group = 0, reached[128] = {};
        for (size_t i = 0; i < all.size(); ++i) {
            const Sample &s = all[i];
            const bool first = f.m_groups.empty();
            const bool key = s.track == v && s.key;
            const qint64 rel = s.time - group;
            if (first || (key && rel >= 1000) || rel > 5000 || rel < -30000) {
                if (key || first)
                    points.push_back({double(s.time), qsizetype(f.m_pieces.size()), 0});
                group = qMax<qint64>(0, s.time);
                f.m_pieces.push_back({0, 0, 0, quint32(TvFile::Cluster) << 29 | quint32(f.m_groups.size())});
                f.m_groups.push_back({10, group});
                const double at = double(s.time) / 1000, since = first ? 100 : at - f.m_rooms.back().from;
                if (since >= 10 || (key && since >= 2)) {
                    if (!first)
                        f.m_rooms.back().to = at;
                    f.m_pieces.push_back({0, 0, 0, quint32(TvFile::Room) << 29 | quint32(f.m_rooms.size())});
                    f.m_rooms.push_back({at, at, 0, int(f.m_groups.size()) - 1});
                }
            }
            reached[s.track] = s.time;
            for (const Out &o : outs)           // (picture and sound far apart: no TV reads that)
                if (reached[o.number] > 0 && qAbs(reached[o.number] - s.time) > 20000)
                    return fail("imagem e som longe um do outro");
            f.m_groups.back().size += 9 + s.size;
            f.m_pieces.push_back({0, s.src, s.size,
                                  quint32(TvFile::Block) << 29 | quint32(s.key) << 23 | quint32(s.track) << 16 | (quint32(s.time - group) & 0xffff)});
        }
        f.m_rooms.back().to = seconds + 2;

        f.m_track = int(outs.size()) + 1;
        const Out *voice = nullptr;
        for (const QString &l : m_langs)
            for (const Out &o : outs)
                if (!voice && !o.video && o.lang == l.toLatin1())
                    voice = &o;
        QByteArray list;
        for (const int pass : {0, 1, 2})
            for (const Out &o : outs)
                if ((o.video ? 0 : &o == voice ? 1 : 2) == pass)
                    list += el(0xAE, num(0xD7, quint64(o.number)) + num(0x73C5, quint64(o.number) + 100) + num(0x9C, 0)
                                         + num(0x88, o.video || !voice || &o == voice ? 1 : 0) + el(0x22B59C, o.lang) + o.entry);
        const QByteArray ebml = el(Ebml, num(0x4286, 1) + num(0x42F7, 1) + num(0x42F2, 4) + num(0x42F3, 8) + el(0x4282, "matroska")
                                             + num(0x4287, 4) + num(0x4285, 2));
        const QByteArray info = num(0x2AD7B1, 1000000) + real(0x4489, seconds * 1000) + el(0x4D80, "JIMMY") + el(0x5741, "JIMMY");
        layOut(ebml, info, list + ours(), points, quint64(v));
    }

    // Where each picture (or bit of sound) is, how long it is and when.
    static bool samples(const Mp4Track &t, quint8 track, bool video, std::vector<Sample> &out, double *length, double *frame)
    {
        const auto count = [](QByteArrayView b, qint64 each, qint64 at = 4) {
            const quint64 n = b.size() >= at + 4 ? number(b.sliced(at, 4)) : 0;
            return n <= quint64(b.size() - at - 4) / quint64(each) ? n : 0;
        };
        if (!t.scale || t.stsz.size() < 12)
            return false;
        const quint32 same = quint32(number(t.stsz.sliced(4, 4)));
        const quint64 n = same ? number(t.stsz.sliced(8, 4)) : count(t.stsz, 4, 8);
        const bool wide = !t.co64.isEmpty();
        const QByteArrayView co = wide ? t.co64 : t.stco;
        const quint64 chunks = count(co, wide ? 8 : 4), runs = count(t.stsc, 12), steps = count(t.stts, 8);
        if (!n || n > kSamplesMost || !chunks || !runs || !steps)
            return false;
        const quint64 offsets = count(t.ctts, 8), keys = count(t.stss, 4);
        const auto u32 = [](QByteArrayView b, quint64 at) { return qFromBigEndian<quint32>(b.data() + at); };
        out.reserve(n);
        quint64 i = 0, step = 0, stepLeft = u32(t.stts, 8), off = 0, offLeft = offsets ? u32(t.ctts, 8) : 0, key = 0;
        qint64 dts = 0;
        for (quint64 r = 0; r < runs && i < n; ++r) {
            const quint64 a = u32(t.stsc, 8 + r * 12), b = r + 1 < runs ? u32(t.stsc, 8 + (r + 1) * 12) : chunks + 1;
            const quint32 per = u32(t.stsc, 12 + r * 12);
            for (quint64 c = a; c < b && c <= chunks && c > 0 && i < n; ++c) {
                qint64 at = wide ? qFromBigEndian<qint64>(co.data() + 8 + (c - 1) * 8) : qint64(u32(co, 8 + (c - 1) * 4));
                for (quint32 k = 0; k < per && i < n; ++k, ++i) {
                    while (!stepLeft && step + 1 < steps)
                        stepLeft = u32(t.stts, 8 + ++step * 8);
                    while (offsets && !offLeft && off + 1 < offsets)
                        offLeft = u32(t.ctts, 8 + ++off * 8);
                    const quint32 size = same ? same : u32(t.stsz, 12 + i * 4);
                    const qint64 shift = offsets && offLeft ? qint64(qint32(u32(t.ctts, 12 + off * 8))) : 0;
                    while (key < keys && u32(t.stss, 8 + key * 4) < i + 1)
                        ++key;
                    const bool whole = !video || !t.hasStss || (key < keys && u32(t.stss, 8 + key * 4) == i + 1);
                    if (at < 0 || size > (1u << 27))
                        return false;
                    const double secs = double(dts + shift) / t.scale + t.shift;
                    if (qAbs(secs) > 48 * 3600)
                        return false;
                    out.push_back({at, qint64(std::llround(secs * 1000)), size, track, whole});
                    at += size;
                    dts += u32(t.stts, 12 + step * 8);
                    if (stepLeft)
                        --stepLeft;
                    if (offLeft)
                        --offLeft;
                }
            }
        }
        *length = double(dts) / t.scale;
        *frame = i ? *length / double(i) : 0;
        return i == n;
    }
    // The same track, as an MKV says it.
    static QByteArray describe(const QByteArray &entry, bool video, double frame)
    {
        QByteArray out, type, priv;
        boxes(entry, [&](const QByteArray &fourcc, QByteArrayView v) {
            if (!out.isEmpty() || v.size() < (video ? 78 : 28))
                return;
            type = fourcc;
            const auto part = [&](QByteArrayView in, const char *name) {
                QByteArray found;
                boxes(in, [&](const QByteArray &b, QByteArrayView x) { if (found.isEmpty() && b == name) found = x.toByteArray(); });
                return found;
            };
            if (video) {
                const quint64 w = number(v.sliced(24, 2)), h = number(v.sliced(26, 2));
                const QByteArrayView in = v.sliced(78);
                QByteArray codec;
                if (type == "avc1" || type == "avc3") {
                    codec = "V_MPEG4/ISO/AVC";
                    priv = part(in, "avcC");
                } else if (type == "hvc1" || type == "hev1") {
                    codec = "V_MPEGH/ISO/HEVC";
                    priv = part(in, "hvcC");
                } else if (type == "av01") {
                    codec = "V_AV1";
                    priv = part(in, "av1C");
                }
                if (codec.isEmpty() || priv.isEmpty() || !w || !h)
                    return;
                QByteArray size = num(0xB0, w) + num(0xBA, h);
                const QByteArray pasp = part(in, "pasp");
                const quint64 px = pasp.size() >= 8 ? number(QByteArrayView(pasp).first(4)) : 1, py = pasp.size() >= 8 ? number(QByteArrayView(pasp).sliced(4, 4)) : 1;
                if (px != py && px && py && px < 65536 && py < 65536)
                    size += num(0x54B0, qMax<quint64>(1, w * px / py)) + num(0x54BA, h);
                out = num(0x83, 1) + el(0x86, codec) + el(0x63A2, priv) + (frame > 0.005 && frame < 1 ? num(0x23E383, quint64(frame * 1e9)) : QByteArray())
                      + el(0xE0, size);
                return;
            }
            const int version = int(number(v.sliced(8, 2)));
            const quint64 channels = number(v.sliced(16, 2));
            const double rate = double(number(v.sliced(24, 2)));
            const qsizetype more = version == 1 ? 16 : 0;
            if (version > 1 || v.size() < 28 + more)
                return;
            const QByteArrayView in = v.sliced(28 + more);
            QByteArray codec;
            if (type == "ac-3")
                codec = "A_AC3";
            else if (type == "ec-3")
                codec = "A_EAC3";
            else if (type == "mp4a") {
                QByteArray es = part(in, "esds");
                if (es.isEmpty())
                    es = part(QByteArrayView(part(in, "wave")), "esds");
                const int kind = aac(es, &priv);
                codec = kind == 0x40 && priv.size() >= 2 ? QByteArray("A_AAC") : kind == 0x69 || kind == 0x6B ? QByteArray("A_MPEG/L3") : QByteArray();
                if (codec != "A_AAC")
                    priv.clear();
            }
            if (codec.isEmpty() || rate < 1)
                return;
            out = num(0x83, 2) + el(0x86, codec) + (priv.isEmpty() ? QByteArray() : el(0x63A2, priv))
                  + el(0xE1, real(0xB5, rate) + num(0x9F, qMax<quint64>(1, channels)));
        });
        return out;
    }
    // The kind of sound in an "mp4a", and how its decoder starts.
    static int aac(const QByteArray &esds, QByteArray *config)
    {
        qsizetype i = 4;
        int kind = 0;
        while (i + 2 <= esds.size()) {
            const int tag = quint8(esds[i++]);
            qsizetype len = 0;
            for (int k = 0; k < 4 && i < esds.size(); ++k) {
                const quint8 b = quint8(esds[i++]);
                len = len << 7 | (b & 0x7f);
                if (!(b & 0x80))
                    break;
            }
            if (tag == 3 && i + 3 <= esds.size()) {
                const quint8 flags = quint8(esds[i + 2]);
                i += 3 + (flags & 0x80 ? 2 : 0) + (flags & 0x20 ? 2 : 0);
            } else if (tag == 4 && i + 13 <= esds.size()) {
                kind = quint8(esds[i]);
                i += 13;
            } else if (tag == 5) {
                *config = esds.mid(i, qMin<qsizetype>(len, 64));
                return kind;
            } else {
                i += len;
            }
        }
        return kind;
    }

    QNetworkAccessManager *m_nam;
    QStringList m_langs;
    Done m_done;
    std::shared_ptr<TvFile> m_file;
    QPointer<QNetworkReply> m_reply;
    int m_asked = 0;
    QByteArray m_buf;
    qint64 m_from = 0, m_total = -1, m_at = 0;
    // MKV
    QByteArray m_ebml, m_info, m_tracks, m_index;
    QHash<quint32, QList<qint64>> m_seek;
    QList<qint64> m_looked;
    qint64 m_data = 0, m_end = 0, m_first = 0, m_indexAt = -1;
};

void TvFile::open(QNetworkAccessManager *nam, const QUrl &src, const QStringList &headers, const QStringList &audioLangs,
                  std::function<void(std::shared_ptr<TvFile>)> done)
{
    new TvFileMaker(nam, src, headers, audioLangs, std::move(done));
}

// ------------------------------------------------------------- giving it

class TvFileStream : public QObject
{
public:
    TvFileStream(QTcpSocket *sock, std::shared_ptr<TvFile> file, qint64 first, qint64 last)
        : QObject(sock), m_nam(new QNetworkAccessManager(this)), m_sock(sock), m_file(std::move(file)), m_pos(first), m_last(last)
    {
        const auto &p = m_file->m_pieces;
        m_i = size_t(std::upper_bound(p.begin(), p.end(), first, [](qint64 at, const TvFile::Piece &x) { return at < x.at; }) - p.begin()) - 1;
        connect(sock, &QTcpSocket::bytesWritten, this, &TvFileStream::pump);
        connect(sock, &QTcpSocket::disconnected, this, [this] { m_watch.stop(); drop(); });
        QTimer::singleShot(0, this, &TvFileStream::pump);
        // The other end went quiet without a word: the TV would wait for ever.
        m_watch.setInterval(1000);
        connect(&m_watch, &QTimer::timeout, this, [this] {
            if (m_up && FilmNet::stalled(m_up, m_quiet.elapsed()))
                again();
        });
        m_far = !FilmNet::here(m_file->m_src);
        if (m_far)
            m_watch.start();
    }
    ~TvFileStream() override { drop(); }

private:
    static constexpr qint64 kQueue = 2 * 1024 * 1024;
    qint64 reserve() const { return m_far && m_given > FilmNet::kPlaying ? FilmNet::kDeep : FilmNet::kShallow; }
    void drop()
    {
        if (!m_up)
            return;
        disconnect(m_up, nullptr, this, nullptr);
        m_up->abort();
        m_up->deleteLater();
        m_up = nullptr;
    }
    void open(qint64 at)
    {
        drop();
        m_upAt = at;
        m_up = m_nam->get(TvFileMaker::request(*m_file, QByteArray::number(at) + '-'));
        m_up->setReadBufferSize(reserve());
        m_quiet.start();
        connect(m_up, &QNetworkReply::readyRead, this, [this] { m_quiet.start(); pump(); });
        connect(m_up, &QNetworkReply::finished, this, [this] {
            pump();
            // Cut before its time: asked again from there, a few times.
            if (m_up && !m_up->bytesAvailable() && m_pos <= m_last)
                again();
        });
    }
    void again()
    {
        drop();
        if (++m_tries > FilmNet::kTries) {
            m_sock->abort();
            return;
        }
        m_waiting = true;
        QTimer::singleShot(300 << qMin(m_tries, 4), this, [this] {
            m_waiting = false;
            pump();
        });
    }
    // (Anything but the bytes asked for: once more, later.)
    bool answered()
    {
        const int status = m_up->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        if (!status || status == 206 || (status == 200 && m_upAt == 0) || (status >= 300 && status < 400)) {
            if (status == 206 || status == 200)
                FilmNet::stale(m_file->m_src, m_up);        // (to remember where it is)
            return true;
        }
        FilmNet::stale(m_file->m_src, m_up);
        again();
        return false;
    }
    void pump()
    {
        if (m_busy || m_waiting || m_sock->state() != QAbstractSocket::ConnectedState)
            return;
        m_busy = true;
        QByteArray out;
        const auto &pieces = m_file->m_pieces;
        while (m_pos <= m_last && m_sock->bytesToWrite() + out.size() < kQueue) {
            const TvFile::Piece &p = pieces[m_i];
            if (p.kind() == TvFile::Room && !m_file->m_rooms[p.which()].looked) {
                TvFile::Space &s = m_file->m_rooms[p.which()];
                if (s.group >= 0 || m_i + 1 >= pieces.size() || pieces[m_i + 1].kind() != TvFile::Run) {
                    s.looked = true;
                    continue;
                }
                const qint64 src = pieces[m_i + 1].src;
                if (!m_up || m_upAt != src) {
                    open(src);
                    break;
                }
                if (!answered())
                    break;
                const QByteArray b = m_up->peek(qMin<qint64>(64, pieces[m_i + 1].len));
                if (b.size() < qMin<qint64>(64, pieces[m_i + 1].len)) {
                    if (m_up->isFinished())
                        again();
                    break;
                }
                m_file->look(s, b);
            }
            const qint64 before = m_file->madeSize(p), off = m_pos - p.at;
            if (off < before) {
                const QByteArray b = m_file->made(p).mid(off, qMin(before - off, m_last - m_pos + 1));
                out += b;
                m_pos += b.size();
                continue;
            }
            const qint64 left = qMin<qint64>(before + p.len - off, m_last - m_pos + 1);
            if (left <= 0) {
                ++m_i;
                continue;
            }
            const qint64 src = p.src + off - before;
            if (!m_up || m_upAt > src || src - m_upAt > 1024 * 1024) {
                open(src);
                break;
            }
            if (!answered())
                break;
            if (m_upAt < src) {
                const qint64 n = m_up->skip(src - m_upAt);
                if (n <= 0)
                    break;
                m_upAt += n;
                continue;
            }
            // (Full: it is the TV that is not reading.)
            if (m_up->bytesAvailable() > m_up->readBufferSize() / 2)
                m_quiet.start();
            const QByteArray b = m_up->read(qMin<qint64>(left, 256 * 1024));
            if (b.isEmpty())
                break;
            m_tries = 0;
            m_upAt += b.size();
            m_pos += b.size();
            m_given += b.size();
            if (m_up->readBufferSize() != reserve())
                m_up->setReadBufferSize(reserve());
            out += b;
        }
        m_busy = false;
        if (!out.isEmpty())
            m_sock->write(out);
        if (m_pos > m_last) {
            drop();
            m_sock->disconnectFromHost();
        } else if (m_up && m_up->isFinished() && !m_up->bytesAvailable() && m_sock->bytesToWrite() < kQueue && out.isEmpty()) {
            again();
        }
    }

    QNetworkAccessManager *m_nam;
    QTcpSocket *m_sock;
    std::shared_ptr<TvFile> m_file;
    qint64 m_pos, m_last, m_upAt = 0;
    size_t m_i = 0;
    QNetworkReply *m_up = nullptr;
    QTimer m_watch;
    QElapsedTimer m_quiet;          // since something came
    int m_tries = 0;
    qint64 m_given = 0;
    bool m_busy = false, m_waiting = false, m_far = false;
};

void TvFile::serve(QTcpSocket *socket, std::shared_ptr<TvFile> file, qint64 first, qint64 last)
{
    new TvFileStream(socket, std::move(file), first, last);
}
