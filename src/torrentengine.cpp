#include "torrentengine.h"
#include "filmnet.h"
#include "tvfile.h"
#include "tvstream.h"
#include "netguard.h"
#include "playback.h"
#include "lan.h"
#include "paths.h"
#include "settings.h"
#include "subclean.h"
#include "net.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSet>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QMessageAuthenticationCode>
#include <QMutex>
#include <QPointer>
#include <QRandomGenerator>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTimer>
#include <QUrl>
#include <QUrlQuery>
#include <QProcess>

#include <algorithm>
#include <atomic>
#include <csignal>
#include <exception>
#include <sys/types.h>
#ifdef Q_OS_LINUX
#include <sys/resource.h>
#include <sys/syscall.h>
#include <unistd.h>
#endif

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/address.hpp>
#include <libtorrent/alert.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/session_params.hpp>
#include <libtorrent/settings_pack.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/torrent_status.hpp>

namespace lt = libtorrent;

namespace {

const qint64 kSendBuffer = 2 * 1024 * 1024;   // bytes queued on a socket at most
const qint64 kReadAhead = 96 * 1024 * 1024;   // downloaded ahead of the viewer
const int kMetadataTimeoutMs = 120 * 1000;
qint64 idleMs()                                 // keep a torrent this long after playback
{
    static const qint64 v = qEnvironmentVariableIsSet("PRIVATV_TORRENT_IDLE_MS")
                                ? qEnvironmentVariableIntValue("PRIVATV_TORRENT_IDLE_MS") : 2 * 60 * 1000;
    return v;
}

const char *kTrackers[] = {
    "udp://tracker.opentrackr.org:1337/announce",
    "udp://open.demonii.com:1337/announce",
    "udp://open.stealth.si:80/announce",
    "udp://tracker.torrent.eu.org:451/announce",
    "udp://exodus.desync.com:6969/announce",
    "udp://tracker.openbittorrent.com:6969/announce",
};

QByteArray mimeFor(const QString &name)
{
    const QString ext = QFileInfo(name).suffix().toLower();
    if (ext == QLatin1String("mp4") || ext == QLatin1String("m4v"))
        return "video/mp4";
    if (ext == QLatin1String("webm"))
        return "video/webm";
    if (ext == QLatin1String("avi"))
        return "video/x-msvideo";
    if (ext == QLatin1String("ts"))
        return "video/mp2t";
    if (ext == QLatin1String("mov"))
        return "video/quicktime";
    return "video/x-matroska";
}

bool isVideo(const QString &name)
{
    static const QStringList exts = {"mkv", "mp4", "m4v", "avi", "webm", "mov", "ts", "wmv", "mpg", "mpeg"};
    return exts.contains(QFileInfo(name).suffix().toLower());
}

// Headers smart TVs (DLNA) look for before they agree to play.
const QByteArray kDlnaHeaders = "transferMode.dlna.org: Streaming\r\n"
                                "contentFeatures.dlna.org: DLNA.ORG_OP=01;DLNA.ORG_CI=0;"
                                "DLNA.ORG_FLAGS=01700000000000000000000000000000\r\n";

struct Request {
    QByteArray method, path;
    QByteArray extraHeaders; // e.g. subtitles for Samsung TVs
    QUrlQuery query;
    QHash<QByteArray, QByteArray> headers;
};

// "bytes=100-" / "bytes=100-200" / "bytes=-500" -> [first, last] or false.
bool parseRange(const QByteArray &h, qint64 size, qint64 &first, qint64 &last)
{
    if (!h.startsWith("bytes="))
        return false;
    const QByteArray spec = h.mid(6).split(',').value(0).trimmed();
    const qsizetype dash = spec.indexOf('-');
    if (dash < 0)
        return false;
    const QByteArray a = spec.left(dash), b = spec.mid(dash + 1);
    if (a.isEmpty()) {
        first = qMax<qint64>(0, size - b.toLongLong());
        last = size - 1;
    } else {
        first = a.toLongLong();
        last = b.isEmpty() ? size - 1 : qMin(b.toLongLong(), size - 1);
    }
    return first <= last && first < size;
}

void simpleReply(QTcpSocket *s, int status, const QByteArray &text, const QByteArray &body = {})
{
    s->write("HTTP/1.1 " + QByteArray::number(status) + ' ' + text + "\r\n"
             "Content-Type: application/json\r\nAccess-Control-Allow-Origin: *\r\n"
             "Content-Length: " + QByteArray::number(body.size()) + "\r\nConnection: close\r\n\r\n" + body);
    s->disconnectFromHost();
}

// ---------------------------------------------------------------- http proxy

// Relays an http(s) link with byte ranges, for devices that cannot open it
// themselves (HTTPS on old TVs, links that need special headers). When the
// link is cut halfway (most servers do it to a film left paused), it goes on
// from the same byte: the TV must not think that the film is over.
class ProxyStream : public QObject
{
public:
    // mime: what it is, when that is known better than the server says.
    ProxyStream(QTcpSocket *sock, const QUrl &url, const QStringList &headers, const Request &req, const QByteArray &mime = {})
        : QObject(sock), m_nam(new Net(this)), m_sock(sock), m_url(url), m_headers(headers), m_mime(mime),
          m_extra(req.extraHeaders), m_range(req.headers.value("range")), m_head(req.method == "HEAD")
    {
        // (Not every server knows "HEAD": its first byte says the same.)
        if (m_head)
            m_range = "bytes=0-0";
        connect(sock, &QTcpSocket::bytesWritten, this, &ProxyStream::pump);
        connect(sock, &QTcpSocket::disconnected, this, [this] { m_watch.stop(); drop(); });
        m_watch.setInterval(1000);
        connect(&m_watch, &QTimer::timeout, this, [this] {
            if (!m_reply || !FilmNet::stalled(m_reply, m_quiet.elapsed()))
                return;
            if (m_sentHead)
                over();
            else
                finished();
        });
        m_far = !FilmNet::here(url);
        if (m_far)
            m_watch.start();
        ask();
    }
    ~ProxyStream() override { drop(); }

private:
    void drop()
    {
        if (!m_reply)
            return;
        disconnect(m_reply, nullptr, this, nullptr);
        m_reply->abort();
        m_reply->deleteLater();
        m_reply = nullptr;
    }
    void ask()
    {
        m_quiet.start();
        m_reply = m_nam->get(FilmNet::request(m_url, m_headers, m_range));
        m_reply->setReadBufferSize(reserve());
        connect(m_reply, &QNetworkReply::metaDataChanged, this, &ProxyStream::sendHead);
        connect(m_reply, &QNetworkReply::readyRead, this, [this] { m_quiet.start(); pump(); });
        connect(m_reply, &QNetworkReply::finished, this, &ProxyStream::finished);
    }
    // "bytes 100-199/5000"
    bool contentRange(qint64 *first, qint64 *last, qint64 *whole = nullptr) const
    {
        const QByteArray r = m_reply->rawHeader("Content-Range").trimmed();
        const qsizetype dash = r.indexOf('-'), slash = r.indexOf('/');
        bool a = false, b = false;
        if (!r.startsWith("bytes ") || dash < 0 || slash < dash)
            return false;
        *first = r.mid(6, dash - 6).trimmed().toLongLong(&a);
        *last = r.mid(dash + 1, slash - dash - 1).trimmed().toLongLong(&b);
        if (whole)
            *whole = r.mid(slash + 1).trimmed().toLongLong();
        return a && b;
    }
    void sendHead()
    {
        const int status = m_reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        if (status == 0 || (status >= 300 && status < 400))
            return;
        if (FilmNet::stale(m_url, m_reply) && !m_sentHead) {
            disconnect(m_reply, nullptr, this, nullptr);
            QTimer::singleShot(0, this, [this] { drop(); ask(); });
            return;
        }
        if (m_sentHead) {
            // Asked again halfway: only the very next byte will do.
            qint64 first = 0, last = 0;
            m_good = status == 206 && contentRange(&first, &last) && first == m_next;
            return;
        }
        if (m_head && status == 206) {
            qint64 first = 0, last = 0, whole = 0;
            contentRange(&first, &last, &whole);
            m_sentHead = true;
            m_sock->write("HTTP/1.1 200 OK\r\nAccept-Ranges: bytes\r\n"
                          + (whole > 0 ? "Content-Length: " + QByteArray::number(whole) + "\r\n" : QByteArray()) + "Content-Type: " + type()
                          + "\r\n" + kDlnaHeaders + m_extra + "Access-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n");
            QTimer::singleShot(0, this, &ProxyStream::over);
            return;
        }
        m_sentHead = m_good = true;
        if (status == 206) {
            if (!contentRange(&m_next, &m_last))
                m_last = -1;
        } else if (status == 200) {
            m_last = m_reply->header(QNetworkRequest::ContentLengthHeader).toLongLong() - 1;
        }
        QByteArray head = "HTTP/1.1 " + QByteArray::number(status) + ' '
                          + m_reply->attribute(QNetworkRequest::HttpReasonPhraseAttribute).toByteArray() + "\r\n";
        for (const char *h : {"Content-Length", "Content-Range", "Accept-Ranges"})
            if (m_reply->hasRawHeader(h))
                head += QByteArray(h) + ": " + m_reply->rawHeader(h) + "\r\n";
        head += "Content-Type: " + type() + "\r\n";
        if (status == 206 && !m_reply->hasRawHeader("Accept-Ranges"))
            head += "Accept-Ranges: bytes\r\n";
        head += kDlnaHeaders + m_extra + "Access-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n";
        m_sock->write(head);
        if (m_head)
            QTimer::singleShot(0, this, &ProxyStream::over);
    }
    QByteArray type() const
    {
        const QByteArray said = m_reply->rawHeader("Content-Type");
        return !m_mime.isEmpty() ? m_mime : said.isEmpty() ? QByteArray("application/octet-stream") : said;
    }
    void pump()
    {
        if (!m_reply || !m_sentHead || !m_good || m_head)
            return;
        while (m_reply->bytesAvailable() && m_sock->bytesToWrite() < kSendBuffer) {
            // (Full: it is the TV that is not reading.)
            if (m_reply->bytesAvailable() > m_reply->readBufferSize() / 2)
                m_quiet.start();
            const QByteArray b = m_reply->read(256 * 1024);
            if (b.isEmpty())
                break;
            m_next += b.size();
            m_given += b.size();
            m_tries = 0;
            m_sock->write(b);
            if (m_reply->readBufferSize() != reserve())
                m_reply->setReadBufferSize(reserve());
        }
        if (m_reply->isFinished() && !m_reply->bytesAvailable())
            over();
    }
    void finished()
    {
        if (!m_sentHead) {
            const bool again = FilmNet::stale(m_url, m_reply);
            drop();
            if (again)
                ask();
            else
                simpleReply(m_sock, 502, "Bad Gateway");
            return;
        }
        if (m_good)
            pump();
        else
            over();
    }
    void over()
    {
        drop();
        if (m_head || m_next > m_last) {
            m_sock->disconnectFromHost();
            return;
        }
        if (++m_tries > FilmNet::kTries) {
            m_sock->abort();                    // (not as if it had ended there)
            return;
        }
        QTimer::singleShot(300 << qMin(m_tries, 4), this, [this] {
            if (m_reply || m_sock->state() != QAbstractSocket::ConnectedState)
                return;
            m_good = false;
            m_range = "bytes=" + QByteArray::number(m_next) + '-' + QByteArray::number(m_last);
            ask();
        });
    }

    QNetworkAccessManager *m_nam;
    QTcpSocket *m_sock;
    QUrl m_url;
    QStringList m_headers;
    QByteArray m_mime, m_extra, m_range;
    QNetworkReply *m_reply = nullptr;
    QTimer m_watch;
    QElapsedTimer m_quiet;                      // since something came
    qint64 m_next = 0, m_last = -1;             // the bytes of the file still to give
    qint64 m_given = 0;
    qint64 reserve() const { return m_far && m_given > FilmNet::kPlaying ? FilmNet::kDeep : FilmNet::kShallow; }
    int m_tries = 0;
    bool m_head, m_sentHead = false, m_good = false, m_far = false;
};

// ---------------------------------------------------------------- subtitles

// Any .srt/.vtt (UTF-8 or Latin-1) -> clean UTF-8 SRT or WebVTT, optionally
// shifted (the web player restarts the video at the seek position).
QByteArray convertSubtitle(const QByteArray &raw, bool vtt, double shiftSecs, double scale, bool clean)
{
    QString text = QString::fromUtf8(raw);
    if (text.contains(QChar::ReplacementCharacter))
        text = QString::fromLatin1(raw);
    if (text.startsWith(QChar(0xFEFF)))
        text.remove(0, 1);
    text.replace(QStringLiteral("\r\n"), QStringLiteral("\n")).replace(QLatin1Char('\r'), QLatin1Char('\n'));
    static const QRegularExpression timeRe(
        QStringLiteral("(?:(\\d+):)?(\\d{1,2}):(\\d{2})[,.](\\d{3})\\s*-->\\s*(?:(\\d+):)?(\\d{1,2}):(\\d{2})[,.](\\d{3})"));
    auto fmt = [vtt](qint64 ms) {
        ms = qMax<qint64>(0, ms);
        return QStringLiteral("%1:%2:%3%4%5").arg(ms / 3600000, 2, 10, QLatin1Char('0'))
            .arg((ms / 60000) % 60, 2, 10, QLatin1Char('0')).arg((ms / 1000) % 60, 2, 10, QLatin1Char('0'))
            .arg(vtt ? QLatin1Char('.') : QLatin1Char(',')).arg(ms % 1000, 3, 10, QLatin1Char('0'));
    };
    const qint64 shift = qint64(shiftSecs * 1000);
    QString out = vtt ? QStringLiteral("WEBVTT\n\n") : QString();
    int n = 0;
    for (const QString &block : text.split(QRegularExpression(QStringLiteral("\n\\s*\n")), Qt::SkipEmptyParts)) {
        const QStringList lines = block.split(QLatin1Char('\n'));
        int ti = -1;
        for (int i = 0; i < lines.size() && i < 3; ++i)
            if (lines[i].contains(QStringLiteral("-->"))) { ti = i; break; }
        if (ti < 0)
            continue;
        const auto m = timeRe.match(lines[ti]);
        if (!m.hasMatch())
            continue;
        auto ms = [&m](int o) {
            return (m.captured(o).toLongLong() * 3600 + m.captured(o + 1).toLongLong() * 60 + m.captured(o + 2).toLongLong())
                       * 1000 + m.captured(o + 3).toLongLong();
        };
        const qint64 a = qint64(ms(1) * scale) - shift, b = qint64(ms(5) * scale) - shift;
        if (b <= 0)
            continue;
        QString body = lines.mid(ti + 1).join(QLatin1Char('\n')).trimmed();
        if (clean)
            body = SubClean::text(body);
        if (body.isEmpty())
            continue;
        if (!vtt)
            out += QString::number(++n) + QLatin1Char('\n');
        out += fmt(a) + QStringLiteral(" --> ") + fmt(b) + QLatin1Char('\n') + body + QStringLiteral("\n\n");
    }
    return out.toUtf8();
}

// Nothing but the network: a playlist must not read the box's files.
QStringList ffmpegInput(const QStringList &headers)
{
    QStringList input{QStringLiteral("-protocol_whitelist"), QStringLiteral("http,https,tcp,tls,httpproxy,crypto,hls,data")};
    if (!headers.isEmpty())
        input << QStringLiteral("-headers") << headers.join(QStringLiteral("\r\n")) + QStringLiteral("\r\n");
    return input;
}

// ---------------------------------------------------------------- remux

// Repackages any video (MKV, AVI...) as fragmented MP4 that TV browsers
// play, without re-encoding the picture (full quality, little CPU). Only
// audio that browsers cannot play (AC3, DTS...) is converted to AAC.
class RemuxStream : public QObject
{
public:
    RemuxStream(QTcpSocket *sock, const QStringList &args) : QObject(sock), m_sock(sock)
    {
        m_proc.setProcessChannelMode(QProcess::SeparateChannels);
        m_proc.setStandardErrorFile(QProcess::nullDevice());
        connect(&m_proc, &QProcess::readyReadStandardOutput, this, &RemuxStream::pump);
        connect(sock, &QTcpSocket::bytesWritten, this, &RemuxStream::pump);
        connect(&m_proc, &QProcess::finished, this, [this] {
            pump();
            if (m_sock)
                m_sock->disconnectFromHost();
        });
        connect(sock, &QTcpSocket::disconnected, this, [this] { stop(); });
        sock->write("HTTP/1.1 200 OK\r\nContent-Type: video/mp4\r\nAccess-Control-Allow-Origin: *\r\n"
                    "Cache-Control: no-store\r\nConnection: close\r\n\r\n");
        m_proc.start(QStringLiteral("ffmpeg"), args);
    }
    ~RemuxStream() override { stop(); }

private:
    void stop()
    {
        if (m_proc.state() != QProcess::NotRunning) {
            if (m_paused)
                ::kill(pid_t(m_proc.processId()), SIGCONT);
            m_proc.kill();
            m_proc.waitForFinished(2000);
        }
    }
    void pump()
    {
        if (!m_sock)
            return;
        while (m_proc.bytesAvailable() && m_sock->bytesToWrite() < kSendBuffer)
            m_sock->write(m_proc.read(256 * 1024));
        // The TV is paused or slow: pause ffmpeg too instead of filling RAM.
        const qint64 queued = m_proc.bytesAvailable() + m_sock->bytesToWrite();
        const pid_t pid = pid_t(m_proc.processId());
        if (pid > 0 && !m_paused && queued > 24 * 1024 * 1024) {
            ::kill(pid, SIGSTOP);
            m_paused = true;
        } else if (pid > 0 && m_paused && queued < 6 * 1024 * 1024) {
            ::kill(pid, SIGCONT);
            m_paused = false;
        }
    }

    QPointer<QTcpSocket> m_sock;
    QProcess m_proc;
    bool m_paused = false;
};

} // namespace

// ---------------------------------------------------------------- the torrents

// The torrents and what is read of them live on a thread of their own:
// libtorrent makes who asks wait for it, and a TV's or a box's slow disk
// makes who reads wait too (seconds, while a film is being written to it).
// On the interface's thread that stood the loading game and the menus still.
class TorrentCore : public QObject
{
public:
    explicit TorrentCore(const QString &dir) : m_dir(dir) {}

    struct Torrent {
        lt::torrent_handle handle;
        int streams = 0;
        qint64 lastUse = 0;
        qint64 keepUntil = 0;       // not dropped before this (next episode)
        bool prioritised = false;
    };

    // --- from any thread
    std::atomic<bool> hot{false}, playing{false};
    int uploadLimit() const { return (playing ? 256 : 32) * 1024; }     // bytes a second
    void applyLimits() { QMetaObject::invokeMethod(this, [this] { limits(); }); }
    // What was last known of it; asked again for the next time.
    QVariantMap told(const QString &hash)
    {
        QMutexLocker lock(&m_mutex);
        if (!m_asked.contains(hash)) {
            m_asked.insert(hash);
            QMetaObject::invokeMethod(this, [this, hash] { tell(hash); }, Qt::QueuedConnection);
        }
        return m_told.value(hash);
    }

    // --- only on its own
    void begin();
    void end();
    void stop();                // (and ready to begin again)
    void serve(QTcpSocket *s, const QString &hash, int fileIdx, const Request &req, const QStringList &trackers, const QStringList &peers);
    void stats(QTcpSocket *s, const QString &hash);
    std::shared_ptr<Torrent> torrent(const QString &infoHash, const QStringList &trackers, const QStringList &peers = {});
    void release(const QString &infoHash);
    void warm(const QString &url, qint64 keepMs = 0);
    void letGo(const QString &hash);

private:
    void limits();
    bool watching() const;      // is a video being watched by torrent?
    void ensureSession();
    void housekeeping();
    QVariantMap tell(const QString &hash);

    QString m_dir;
    std::unique_ptr<lt::session> m_session;
    bool m_sending = false;
    QHash<QString, std::shared_ptr<Torrent>> m_torrents;
    QMutex m_mutex;
    QHash<QString, QVariantMap> m_told;
    QSet<QString> m_asked;
};

namespace {

// ---------------------------------------------------------------- torrent stream

class TorrentStream : public QObject
{
public:
    TorrentStream(TorrentCore *core, QTcpSocket *sock, const QString &hash, int fileIdx,
                  const Request &req, const QStringList &trackers, const QStringList &peers)
        : QObject(sock), m_core(core), m_sock(sock), m_hash(hash), m_fileIdx(fileIdx),
          m_head(req.method == "HEAD"), m_range(req.headers.value("range")), m_extra(req.extraHeaders)
    {
        m_t = core->torrent(hash, trackers, peers);
        m_clock.start();
        connect(&m_timer, &QTimer::timeout, this, &TorrentStream::tick);
        connect(sock, &QTcpSocket::bytesWritten, this, &TorrentStream::tick);
        m_timer.start(100);
        tick();
    }
    ~TorrentStream() override
    {
        // Let the pieces this viewer asked for go back to normal.
        try {
            if (m_t && m_t->handle.is_valid())
                for (int p : m_scheduled)
                    m_t->handle.reset_piece_deadline(lt::piece_index_t(p));
        } catch (const std::exception &) {
            // The torrent went in the meantime: nothing to put back.
        }
        m_core->release(m_hash);
    }

private:
    void tick()
    {
        if (!m_sock || m_sock->state() != QAbstractSocket::ConnectedState || !m_t)
            return;
        // libtorrent throws when a torrent is gone (or is being closed):
        // uncaught, that would close the whole app. The player gets a
        // dropped connection instead, and opens it again.
        try {
            if (!m_started)
                start();
            else
                pump();
        } catch (const std::exception &e) {
            qWarning("torrent: %s", e.what());
            m_timer.stop();
            m_sock->abort();
        }
    }

    void start()
    {
        lt::torrent_handle &h = m_t->handle;
        if (!h.is_valid()) {
            simpleReply(m_sock, 500, "Error");
            return;
        }
        if (!h.status(lt::torrent_handle::query_torrent_file).has_metadata) {
            if (m_clock.elapsed() > kMetadataTimeoutMs) {
                m_timer.stop();
                simpleReply(m_sock, 504, "Gateway Timeout", R"({"error":"no peers"})");
            }
            return;
        }
        m_info = h.torrent_file();
        const lt::file_storage &fs = m_info->files();
        if (m_fileIdx < 0 || m_fileIdx >= fs.num_files()) {
            // Pick the biggest video file.
            qint64 best = -1;
            for (int i = 0; i < fs.num_files(); ++i) {
                const lt::file_index_t fi(i);
                const qint64 sz = fs.file_size(fi);
                if (isVideo(QString::fromStdString(fs.file_name(fi).to_string())) && sz > best) {
                    best = sz;
                    m_fileIdx = i;
                }
            }
            if (m_fileIdx < 0)
                m_fileIdx = 0;
        }
        if (!m_t->prioritised) {
            // Download nothing by default; the viewer's position decides.
            h.prioritize_pieces(std::vector<lt::download_priority_t>(m_info->num_pieces(), lt::dont_download));
            m_t->prioritised = true;
        }
        const lt::file_index_t fi(m_fileIdx);
        m_size = fs.file_size(fi);
        m_path = QString::fromStdString(h.status(lt::torrent_handle::query_save_path).save_path) + QLatin1Char('/')
                 + QString::fromStdString(fs.file_path(fi));
        m_lastPieceOfFile = int(static_cast<int>(fs.map_file(fi, qMax<qint64>(0, m_size - 1), 1).piece));

        qint64 first = 0, last = m_size - 1;
        const bool partial = parseRange(m_range, m_size, first, last);
        if (!m_range.isEmpty() && !partial) {
            m_sock->write("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */"
                          + QByteArray::number(m_size) + "\r\nConnection: close\r\n\r\n");
            m_sock->disconnectFromHost();
            return;
        }
        m_pos = first;
        m_end = last;
        QByteArray head = partial ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n";
        head += "Content-Type: " + mimeFor(m_path) + "\r\n"
                "Accept-Ranges: bytes\r\n"
                "Content-Length: " + QByteArray::number(last - first + 1) + "\r\n";
        if (partial)
            head += "Content-Range: bytes " + QByteArray::number(first) + '-' + QByteArray::number(last) + '/'
                    + QByteArray::number(m_size) + "\r\n";
        head += kDlnaHeaders + m_extra + "Access-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n";
        m_sock->write(head);
        m_started = true;
        // The end of a file often holds the index players read first.
        schedule(int(static_cast<int>(fs.map_file(fi, m_pos, 1).piece)));
        if (m_head) {
            m_sock->disconnectFromHost();
            return;
        }
        pump();
    }

    // Is this piece downloaded? Asking libtorrent waits for its thread: one
    // question for all the pieces, at most ten times a second.
    bool have(int piece)
    {
        const lt::piece_index_t pi(piece);
        if (m_have.size() > piece && m_have.get_bit(pi))
            return true;
        if (m_haveClock.isValid() && m_haveClock.elapsed() < 90)
            return false;
        m_have = m_t->handle.status(lt::torrent_handle::query_pieces).pieces;
        m_haveClock.start();
        return m_have.size() > piece && m_have.get_bit(pi);
    }

    void schedule(int piece)
    {
        if (piece == m_lastScheduled)
            return;
        m_lastScheduled = piece;
        lt::torrent_handle &h = m_t->handle;
        const int window = int(qBound(qint64(4), kReadAhead / qint64(m_info->piece_length()), qint64(400)));
        const int last = qMin(piece + window, m_lastPieceOfFile);
        int urgent = 0;
        std::vector<std::pair<lt::piece_index_t, lt::download_priority_t>> wanted;
        for (int p = piece; p <= last; ++p) {
            const lt::piece_index_t pi(p);
            if (have(p))
                continue;
            wanted.emplace_back(pi, lt::top_priority);
        }
        if (!wanted.empty())
            h.prioritize_pieces(wanted);
        for (const auto &w : wanted) {
            const int p = static_cast<int>(w.first);
            if (urgent < 8 && !m_scheduled.contains(p)) {
                h.set_piece_deadline(w.first, 100 + urgent * 200);
                m_scheduled.insert(p);
            }
            ++urgent;
        }
        h.resume();
    }

    void pump()
    {
        const lt::file_storage &fs = m_info->files();
        const lt::file_index_t fi(m_fileIdx);
        if (!m_file.isOpen()) {
            m_file.setFileName(m_path);
        }
        // A little at a time (bytesWritten comes back for more).
        qint64 budget = 512 * 1024;
        while (m_pos <= m_end && budget > 0 && m_sock->bytesToWrite() < kSendBuffer) {
            const lt::peer_request r = fs.map_file(fi, m_pos, 1);
            const int piece = int(static_cast<int>(r.piece));
            schedule(piece);
            if (!have(piece))
                return; // wait for it (the timer comes back)
            if (!m_file.isOpen() && !m_file.open(QIODevice::ReadOnly))
                return;
            const qint64 leftInPiece = qint64(m_info->piece_size(r.piece)) - r.start;
            const qint64 n = qMin(qMin(m_end - m_pos + 1, leftInPiece), budget);
            m_file.seek(m_pos);
            const QByteArray data = m_file.read(n);
            if (data.isEmpty())
                return;
            m_sock->write(data);
            m_pos += data.size();
            budget -= data.size();
        }
        if (m_pos > m_end) {
            m_timer.stop();
            m_sock->disconnectFromHost();
        }
    }

    TorrentCore *m_core;
    QPointer<QTcpSocket> m_sock;
    QString m_hash;
    int m_fileIdx;
    bool m_head;
    QByteArray m_range, m_extra;
    std::shared_ptr<TorrentCore::Torrent> m_t;
    std::shared_ptr<const lt::torrent_info> m_info;
    QTimer m_timer;
    QElapsedTimer m_clock;
    QFile m_file;
    QString m_path;
    QSet<int> m_scheduled;
    lt::typed_bitfield<lt::piece_index_t> m_have;
    QElapsedTimer m_haveClock;
    qint64 m_size = 0, m_pos = 0, m_end = -1;
    int m_lastPieceOfFile = 0, m_lastScheduled = -1;
    bool m_started = false;
};

} // namespace

void TorrentCore::begin()
{
#ifdef Q_OS_LINUX
    // Checking and writing what arrives is a lot of work for a TV's
    // processor: the screen and the player come first (libtorrent's own
    // threads take this from the one that makes them).
    setpriority(PRIO_PROCESS, id_t(syscall(SYS_gettid)), 4);
#endif
    QDir(m_dir).removeRecursively(); // left-overs from last time
    QDir().mkpath(m_dir);
    auto *timer = new QTimer(this);
    connect(timer, &QTimer::timeout, this, &TorrentCore::housekeeping);
    timer->start(1000);
}

void TorrentCore::stop()
{
    end();
    QDir().mkpath(m_dir);
}

void TorrentCore::end()
{
    qDeleteAll(findChildren<QTcpSocket *>(QString(), Qt::FindDirectChildrenOnly));
    if (m_session) {
        for (const auto &t : std::as_const(m_torrents))
            m_session->remove_torrent(t->handle, lt::session::delete_files);
        m_session.reset();
    }
    m_torrents.clear();
    QDir(m_dir).removeRecursively();
}

void TorrentCore::serve(QTcpSocket *s, const QString &hash, int fileIdx, const Request &req, const QStringList &trackers, const QStringList &peers)
{
    new TorrentStream(this, s, hash, fileIdx, req, trackers, peers);
}

void TorrentCore::stats(QTcpSocket *s, const QString &hash)
{
    simpleReply(s, 200, "OK", QJsonDocument(QJsonObject::fromVariantMap(tell(hash))).toJson(QJsonDocument::Compact));
}

QVariantMap TorrentCore::tell(const QString &hash)
{
    const auto t = m_torrents.value(hash);
    QVariantMap m;
    if (t && t->handle.is_valid()) {
        try {
            const lt::torrent_status st = t->handle.status(lt::torrent_handle::query_name);
            m = {{"peers", st.num_peers},
                 {"seeds", st.num_seeds},
                 {"downloadSpeed", qint64(st.download_payload_rate)},
                 {"hasMetadata", st.has_metadata},
                 {"name", QString::fromStdString(st.name)}};
        } catch (const std::exception &) {
            // (Gone meanwhile.)
        }
    }
    QMutexLocker lock(&m_mutex);
    m_asked.remove(hash);
    if (m.isEmpty())
        m_told.remove(hash);
    else
        m_told.insert(hash, m);
    return m;
}

void TorrentCore::letGo(const QString &hash)
{
    if (m_torrents.contains(hash))
        m_torrents[hash]->keepUntil = 0;
}

bool TorrentCore::watching() const
{
    return std::any_of(m_torrents.cbegin(), m_torrents.cend(), [](const auto &t) { return t->streams > 0; });
}

void TorrentCore::limits()
{
    if (!m_session)
        return;
    lt::settings_pack sp;
    sp.set_int(lt::settings_pack::upload_rate_limit, uploadLimit());
    sp.set_int(lt::settings_pack::connections_limit, hot ? 50 : 120);
    // Nothing is sent to anyone but while a video is being watched. (The
    // others are not hung up on: libtorrent would wait a minute before
    // calling them again, and so would a film closed and opened again.)
    m_sending = watching();
    sp.set_int(lt::settings_pack::unchoke_slots_limit, m_sending ? 8 : 0);
    m_session->apply_settings(std::move(sp));
}

void TorrentCore::ensureSession()
{
    if (m_session)
        return;
    lt::settings_pack sp;
    sp.set_int(lt::settings_pack::alert_mask, lt::alert_category::error);
    sp.set_str(lt::settings_pack::user_agent, "PrivaTV/1.0");
    sp.set_int(lt::settings_pack::connections_limit, hot ? 50 : 120);
    sp.set_bool(lt::settings_pack::enable_dht, true);
    sp.set_bool(lt::settings_pack::enable_lsd, true);
    sp.set_bool(lt::settings_pack::enable_upnp, true);
    sp.set_bool(lt::settings_pack::enable_natpmp, true);
    sp.set_bool(lt::settings_pack::strict_end_game_mode, false);
    // With nothing wanted for a moment (only the part being watched is
    // downloaded) libtorrent hangs up on every full source, and waits a
    // minute before calling again: keep them.
    sp.set_bool(lt::settings_pack::close_redundant_connections, false);
    sp.set_int(lt::settings_pack::request_timeout, 10);
    sp.set_int(lt::settings_pack::piece_timeout, 10);
    // Find peers sooner when a video starts.
    sp.set_int(lt::settings_pack::connection_speed, 60);
    sp.set_int(lt::settings_pack::torrent_connect_boost, 40);
    // Sending to other peers is kept modest while a film plays: on most
    // home connections a full upload slows the download down (and so the
    // film), and it costs the box CPU. With nothing playing, next to nothing
    // (0 would be "as much as it can").
    sp.set_int(lt::settings_pack::upload_rate_limit, uploadLimit());
    sp.set_int(lt::settings_pack::unchoke_slots_limit, 0);      // (see limits())
    sp.set_int(lt::settings_pack::allowed_fast_set_size, 0);    // (nor a few parts "for free")
    m_sending = false;
    m_session = std::make_unique<lt::session>(lt::session_params(sp));
}

std::shared_ptr<TorrentCore::Torrent> TorrentCore::torrent(const QString &infoHash, const QStringList &trackers,
                                                           const QStringList &peers)
{
    auto it = m_torrents.find(infoHash);
    if (it != m_torrents.end()) {
        (*it)->streams++;
        (*it)->lastUse = QDateTime::currentMSecsSinceEpoch();
        return *it;
    }
    ensureSession();
    lt::error_code ec;
    lt::add_torrent_params atp = lt::parse_magnet_uri("magnet:?xt=urn:btih:" + infoHash.toStdString(), ec);
    auto t = std::make_shared<Torrent>();
    if (ec)
        return t; // invalid handle: the stream answers with an error
    // A folder of its own each time: the same torrent opened again (the next
    // episode of a season pack) must not land in the one still being deleted.
    static int serial = 0;
    atp.save_path = (m_dir + QLatin1Char('/') + QString::number(++serial)).toStdString();
    for (const char *tr : kTrackers)
        atp.trackers.push_back(tr);
    for (const QString &tr : trackers)
        atp.trackers.push_back(tr.toStdString());
    for (const QString &pe : peers) {
        // "host:port" peers given in the link (magnet x.pe).
        const qsizetype c = pe.lastIndexOf(QLatin1Char(':'));
        lt::error_code aec;
        const auto addr = lt::make_address(pe.left(c).toStdString(), aec);
        if (c > 0 && !aec)
            atp.peers.emplace_back(addr, std::uint16_t(pe.mid(c + 1).toUInt()));
    }
    atp.flags &= ~lt::torrent_flags::auto_managed;
    atp.flags &= ~lt::torrent_flags::paused;
    t->handle = m_session->add_torrent(std::move(atp), ec);
    t->streams = 1;
    t->lastUse = QDateTime::currentMSecsSinceEpoch();
    m_torrents.insert(infoHash, t);
    return t;
}

void TorrentCore::release(const QString &infoHash)
{
    auto it = m_torrents.find(infoHash);
    if (it == m_torrents.end())
        return;
    (*it)->streams = qMax(0, (*it)->streams - 1);
    (*it)->lastUse = QDateTime::currentMSecsSinceEpoch();
}

void TorrentCore::housekeeping()
{
    if (!m_session)
        return;
    std::vector<lt::alert *> alerts;
    m_session->pop_alerts(&alerts); // only drained; the streams poll the state
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    const bool streaming = watching();
    if (streaming != m_sending)
        limits();
    for (auto it = m_torrents.begin(); it != m_torrents.end();) {
        // During a film, other torrents (sources warmed up or tried before)
        // go at once: the one playing gets the whole connection. (With none
        // playing, between two episodes, they wait: it may be the same one.)
        const bool idle = now - (*it)->lastUse > (playing && streaming ? 3000 : idleMs());
        if ((*it)->streams == 0 && idle && now > (*it)->keepUntil) {
            if ((*it)->handle.is_valid())
                m_session->remove_torrent((*it)->handle, lt::session::delete_files);
            {
                QMutexLocker lock(&m_mutex);
                m_told.remove(it.key());
            }
            it = m_torrents.erase(it);
        } else {
            ++it;
        }
    }
}

void TorrentCore::warm(const QString &url, qint64 keepMs)
{
    const QUrl u(url);
    if (u.host() != QLatin1String("127.0.0.1") && u.host() != QLatin1String("localhost"))
        return;
    const QString hash = u.path().section(QLatin1Char('/'), 1, 1).toLower();
    if (hash.size() != 40 && hash.size() != 32)
        return;
    const int idx = u.path().section(QLatin1Char('/'), 2, 2).toInt();
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    if (m_torrents.contains(hash)) {
        m_torrents[hash]->lastUse = now;
        if (keepMs)
            m_torrents[hash]->keepUntil = now + keepMs;
        return;
    }
    QStringList trackers;
    for (const auto &kv : QUrlQuery(u).queryItems(QUrl::FullyDecoded))
        if (kv.first == QLatin1String("tr"))
            trackers << kv.second;
    std::shared_ptr<Torrent> t = torrent(hash, trackers);
    release(hash);                       // not playing: housekeeping may drop it later
    if (keepMs)
        t->keepUntil = now + keepMs;
    if (!t->handle.is_valid())
        return;
    // Once the metadata is in, ask for the start and the end of the video.
    auto timer = new QTimer(this);
    auto tries = std::make_shared<int>(0);
    timer->start(500);
    connect(timer, &QTimer::timeout, this, [timer, t, idx, tries] {
        if (++*tries > 240 || !t->handle.is_valid() || t->streams > 0 || t->prioritised) {
            timer->deleteLater();
            return;
        }
        try {
            auto info = t->handle.torrent_file();
            if (!info)
                return;
            timer->deleteLater();
            const lt::file_storage &fs = info->files();
            int fileIdx = idx >= 0 && idx < fs.num_files() ? idx : -1;
            qint64 best = -1;
            for (int i = 0; fileIdx < 0 && i < fs.num_files(); ++i) {
                const lt::file_index_t fi(i);
                if (isVideo(QString::fromStdString(fs.file_name(fi).to_string())) && fs.file_size(fi) > best)
                    best = fs.file_size(fi);
            }
            for (int i = 0; fileIdx < 0 && i < fs.num_files(); ++i)
                if (fs.file_size(lt::file_index_t(i)) == best)
                    fileIdx = i;
            if (fileIdx < 0)
                return;
            const lt::file_index_t fi(fileIdx);
            const qint64 size = fs.file_size(fi);
            t->handle.prioritize_pieces(std::vector<lt::download_priority_t>(info->num_pieces(), lt::dont_download));
            t->prioritised = true;
            const int first = int(static_cast<int>(fs.map_file(fi, 0, 1).piece));
            const int head = int(static_cast<int>(fs.map_file(fi, qMin<qint64>(size - 1, 12 * 1024 * 1024), 1).piece));
            const int tailStart = int(static_cast<int>(fs.map_file(fi, qMax<qint64>(0, size - 3 * 1024 * 1024), 1).piece));
            const int last = int(static_cast<int>(fs.map_file(fi, qMax<qint64>(0, size - 1), 1).piece));
            for (int p = first; p <= head; ++p)
                t->handle.piece_priority(lt::piece_index_t(p), lt::top_priority);
            for (int p = tailStart; p <= last; ++p)
                t->handle.piece_priority(lt::piece_index_t(p), lt::top_priority);
            t->handle.resume();
        } catch (const std::exception &) {
            timer->deleteLater();       // (gone meanwhile)
        }
    });
}

// ---------------------------------------------------------------- engine

TorrentEngine::TorrentEngine(Settings *settings, QObject *parent)
    : QObject(parent), m_settings(settings)
{
    m_nam = new Net(this); // no disk cache: video must not fill it
    m_core = new TorrentCore(Paths::cacheDir() + QStringLiteral("/torrents"));
    m_core->moveToThread(&m_thread);
    m_thread.setObjectName(QStringLiteral("torrents"));
    connect(&m_thread, &QThread::started, m_core, &TorrentCore::begin);
    m_thread.start();
    m_token = QByteArray::number(QRandomGenerator::system()->generate64(), 36)
              + QByteArray::number(QRandomGenerator::system()->generate64(), 36);

    // Listen where the streaming-server setting points, if it is this box.
    const QUrl server(settings->value("streamingServer").toString());
    const QString host = server.host();
    if (host == QLatin1String("127.0.0.1") || host == QLatin1String("localhost") || host.isEmpty()) {
        m_server = new QTcpServer(this);
        const quint16 port = quint16(server.port(11470));
        if (!m_server->listen(QHostAddress::AnyIPv4, port))
            qWarning("PrivaTV: built-in streaming server not started on port %u (%s); "
                     "another one is probably running there and will be used.",
                     port, qPrintable(m_server->errorString()));
        connect(m_server, &QTcpServer::newConnection, this, [this] {
            while (m_server->hasPendingConnections())
                if (QTcpSocket *s = NetGuard::accept(m_server, 200, 60))
                    onConnection(s);
        });
    }

    // Turned off: what there is stops, and nothing more is sent to anyone.
    connect(settings, &Settings::valueChanged, this, [this](const QString &key, const QVariant &v) {
        if (key == QLatin1String("torrentsOn") && !v.toBool())
            QMetaObject::invokeMethod(m_core, [core = m_core] { core->stop(); });
    });

    auto *timer = new QTimer(this);
    connect(timer, &QTimer::timeout, this, [this] {
        if (!m_tvFiles.isEmpty() && QDateTime::currentMSecsSinceEpoch() - m_tvFileUse > 8 * 3600 * 1000)
            m_tvFiles.clear();
    });
    timer->start(5 * 60 * 1000);
    connect(Playback::instance(), &Playback::activeChanged, this, [this] {
        m_core->playing = Playback::isActive();
        m_core->applyLimits();
    });
}

TorrentEngine::~TorrentEngine()
{
    QMetaObject::invokeMethod(m_core, [this] { m_core->end(); }, Qt::BlockingQueuedConnection);
    m_thread.quit();
    m_thread.wait();
    delete m_core;
}

void TorrentEngine::setHot(bool hot)
{
    if (hot == m_core->hot)
        return;
    m_core->hot = hot;
    m_core->applyLimits();
}

// The one asking goes to the torrents' thread, with what it asked. (Later,
// not from inside its own signal.)
void TorrentEngine::handOver(QTcpSocket *s, std::function<void(QTcpSocket *)> then)
{
    disconnect(s, &QTcpSocket::readyRead, this, nullptr);
    QMetaObject::invokeMethod(s, [this, s, then = std::move(then)] {
        s->setParent(nullptr);
        s->moveToThread(&m_thread);
        QMetaObject::invokeMethod(m_core, [core = m_core, s, then] {
            // (As NetGuard::accept, for the ones that are here.)
            int all = 0, his = 0;
            for (QTcpSocket *o : core->findChildren<QTcpSocket *>(QString(), Qt::FindDirectChildrenOnly)) {
                ++all;
                his += o->peerAddress() == s->peerAddress();
            }
            s->setParent(core);
            if (all > 200 || his > 60) {
                s->abort();
                s->deleteLater();
                return;
            }
            // (Whatever else it says is of no interest.)
            QObject::connect(s, &QTcpSocket::readyRead, s, [s] { s->readAll(); });
            if (s->state() == QAbstractSocket::ConnectedState)
                then(s);
            else
                s->deleteLater();
        });
    }, Qt::QueuedConnection);
}

bool TorrentEngine::running() const
{
    return m_server && m_server->isListening();
}

quint16 TorrentEngine::port() const
{
    return running() ? m_server->serverPort() : 11470;
}

void TorrentEngine::onConnection(QTcpSocket *s)
{
    connect(s, &QTcpSocket::disconnected, s, &QObject::deleteLater);
    connect(s, &QTcpSocket::readyRead, this, [this, s] {
        if (s->property("handled").toBool()) {
            s->readAll();
            return;
        }
        QByteArray buf = s->property("buf").toByteArray() + s->readAll();
        if (buf.size() > 64 * 1024) {
            s->abort();
            return;
        }
        const qsizetype end = buf.indexOf("\r\n\r\n");
        if (end < 0) {
            s->setProperty("buf", buf);
            return;
        }
        s->setProperty("handled", true);
        s->setProperty("asked", true);
        Request r;
        const QList<QByteArray> lines = buf.left(end).split('\n');
        const QList<QByteArray> first = lines.value(0).trimmed().split(' ');
        r.method = first.value(0);
        const QByteArray target = first.value(1);
        const qsizetype q = target.indexOf('?');
        r.path = QByteArray::fromPercentEncoding(q < 0 ? target : target.left(q));
        if (q >= 0)
            r.query = QUrlQuery(QString::fromUtf8(target.mid(q + 1)));
        for (int i = 1; i < lines.size(); ++i) {
            const qsizetype c = lines[i].indexOf(':');
            if (c > 0)
                r.headers.insert(lines[i].left(c).trimmed().toLower(), lines[i].mid(c + 1).trimmed());
        }
        if (r.method != "GET" && r.method != "HEAD") {
            simpleReply(s, 405, "Method Not Allowed");
            return;
        }

        if (!NetGuard::allowed(r.headers)) {
            simpleReply(s, 403, "Forbidden");
            return;
        }

        if (r.path == "/ping") {
            simpleReply(s, 200, "OK", R"({"ok":true,"engine":"privatv"})");
            return;
        }
        const QString sub = r.query.queryItemValue("sub", QUrl::FullyDecoded);
        if (!sub.isEmpty() && !sub.contains(QLatin1Char('\r')) && !sub.contains(QLatin1Char('\n')))
            r.extraHeaders = "CaptionInfo.sec: " + sub.toUtf8() + "\r\n";
        const bool film = r.path == "/probe" || r.path == "/remux" || r.path == "/seek";
        QString wanted;
        QStringList hdrs;
        if (r.path == "/sub" || film || r.path == "/proxy") {
            // Only addresses this app itself handed out: a device in the
            // house cannot use the box to reach any other.
            wanted = r.query.queryItemValue(film ? "src" : "u", QUrl::FullyDecoded);
            hdrs = r.query.allQueryItemValues("h", QUrl::FullyDecoded);
            const auto known = m_tickets.constFind(wanted);
            if (known != m_tickets.constEnd()) {
                wanted = known->url;
                hdrs = known->headers;
            }
            if (!NetGuard::same(r.query.queryItemValue("t").toUtf8(), m_token)
                || (known == m_tickets.constEnd() && !m_given.contains(wanted))) {
                simpleReply(s, 403, "Forbidden");
                return;
            }
        }
        const auto giveSubtitle = [this, s](const QString &from, bool vtt, double shift, double scale, bool head) {
            QNetworkRequest nr{QUrl(from)};
            nr.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);
            nr.setTransferTimeout(15000);
            QNetworkReply *reply = m_nam->get(nr);
            QPointer<QTcpSocket> sock(s);
            connect(reply, &QNetworkReply::finished, this, [this, reply, sock, vtt, shift, scale, head] {
                reply->deleteLater();
                if (!sock)
                    return;
                const QByteArray body = convertSubtitle(reply->readAll(), vtt, shift, scale, m_settings->value("subClean").toBool());
                sock->write("HTTP/1.1 200 OK\r\nContent-Type: " + QByteArray(vtt ? "text/vtt" : "application/x-subrip")
                            + "; charset=utf-8\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: "
                            + QByteArray::number(body.size()) + "\r\nConnection: close\r\n\r\n" + (head ? QByteArray() : body));
                sock->disconnectFromHost();
            });
        };
        if (r.path == "/sub") {
            // ?u=<subtitle url>&fmt=vtt|srt&shift=<seconds>
            giveSubtitle(wanted, r.query.queryItemValue("fmt") != QLatin1String("srt"),
                         r.query.queryItemValue("shift").toDouble(), 1, r.method == "HEAD");
            return;
        }
        if (film) {
            const QString &src = wanted;
            const QUrl su(src);
            if (su.scheme() != QLatin1String("http") && su.scheme() != QLatin1String("https")) {
                simpleReply(s, 400, "Bad Request");
                return;
            }
            const double ss = r.query.queryItemValue("ss").toDouble();
            const int audio = r.query.queryItemValue("audio").toInt();
            const auto startsAt = [](double t) { return "{\"start\":" + QByteArray::number(t, 'f', 3) + "}"; };
            if (r.path == "/probe") {
                QPointer<QTcpSocket> sock(s);
                probe(s, src, hdrs, [sock](const QByteArray &json) { if (sock) simpleReply(sock, 200, "OK", json); });
                return;
            }
            if (TvStream::available()) {
                QPointer<QTcpSocket> sock(s);
                if (r.path == "/seek")
                    TvStream::seek(s, src, hdrs, ss, [sock, startsAt](double t) { simpleReply(sock, 200, "OK", startsAt(t)); });
                else
                    TvStream::serve(s, src, hdrs, ss, audio);
                return;
            }
            const QStringList input = ffmpegInput(hdrs);
            if (r.path == "/seek") {
                // Copied pictures start at the last whole one before `ss`:
                // the page needs to know where, for its subtitles.
                auto *proc = new QProcess(s);
                QPointer<QTcpSocket> sock(s);
                connect(proc, &QProcess::finished, s, [proc, sock, ss, startsAt] {
                    bool ok = false;
                    const double t = proc->readAllStandardOutput().split('\n').value(0).split(',').value(0).trimmed().toDouble(&ok);
                    if (sock)
                        simpleReply(sock, 200, "OK", startsAt(ok && t <= ss + 1 ? qMax(0.0, t) : ss));
                });
                QTimer::singleShot(12000, proc, [proc] { proc->kill(); });
                proc->start(QStringLiteral("ffprobe"),
                            QStringList{"-v", "quiet", "-select_streams", "v:0", "-read_intervals",
                                        QString::number(ss, 'f', 1) + QStringLiteral("%+#1"), "-show_entries",
                                        "packet=pts_time", "-of", "csv=p=0"} + input + QStringList{src});
                return;
            }
            const bool copyAudio = r.query.queryItemValue("acopy") == QLatin1String("1");
            QStringList args{"-hide_banner", "-loglevel", "error", "-nostdin"};
            if (ss > 0)
                args << "-ss" << QString::number(ss, 'f', 1);
            args << input << "-i" << src << "-map" << "0:v:0" << "-map" << QStringLiteral("0:a:%1?").arg(audio)
                 << "-c:v" << "copy";
            if (copyAudio)
                args << "-c:a" << "copy";
            else
                args << "-c:a" << "aac" << "-ac" << "2" << "-b:a" << "192k";
            args << "-sn" << "-dn" << "-f" << "mp4" << "-movflags" << "frag_keyframe+empty_moov+default_base_moof"
                 << "pipe:1";
            new RemuxStream(s, args);
            return;
        }
        if (r.path == "/proxy") {
            const QUrl url(wanted);
            if (url.scheme() != QLatin1String("http") && url.scheme() != QLatin1String("https")) {
                simpleReply(s, 400, "Bad Request");
                return;
            }
            new ProxyStream(s, url, hdrs, r);
            return;
        }
        // /film/<token>/<number>/<name>: for a TV's own player, a film with
        // the subtitles inside, one as it is, or the subtitles beside it
        if (r.path.startsWith("/film/")) {
            const QList<QByteArray> parts = r.path.mid(6).split('/');
            const int number = parts.value(1).toInt();
            const ForTv film = m_tvFiles.value(number);
            const bool subtitles = parts.value(2).endsWith(".srt");
            if (!NetGuard::same(parts.value(0), m_token) || !m_tvFiles.contains(number) || (subtitles && film.subtitle.isEmpty())) {
                simpleReply(s, 404, "Not Found");
                return;
            }
            m_tvFileUse = QDateTime::currentMSecsSinceEpoch();
            if (subtitles) {
                m_tvReads.subtitles = m_tvReads.subtitles || r.method == "GET";
                giveSubtitle(film.subtitle, false, -film.delay, film.speed, r.method == "HEAD");
                return;
            }
            if (number == m_tvFileLast)
                connect(s, &QTcpSocket::bytesWritten, this, [this, number](qint64 n) {
                    if (number != m_tvFileLast)
                        return;
                    m_tvReads.last = QDateTime::currentMSecsSinceEpoch();
                    if (!m_tvReads.first)
                        m_tvReads.first = m_tvReads.last;
                    m_tvReads.bytes += n;
                });
            // (Samsung asks the film where its subtitles are.)
            const QByteArray extra = film.beside && !film.subtitle.isEmpty()
                                         ? "CaptionInfo.sec: " + film.address.toUtf8() + "srt\r\n" : QByteArray();
            if (!film.made) {
                r.extraHeaders = extra;
                new ProxyStream(s, QUrl(film.url), film.headers, r, film.mime);
                return;
            }
            const auto file = film.made;
            const qint64 size = file->size();
            const QByteArray range = r.headers.value("range");
            qint64 first = 0, last = size - 1;
            const bool partial = parseRange(range, size, first, last);
            if (!range.isEmpty() && !partial) {
                s->write("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */" + QByteArray::number(size)
                         + "\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                s->disconnectFromHost();
                return;
            }
            QByteArray head = partial ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n";
            head += "Content-Type: " + film.mime + "\r\nAccept-Ranges: bytes\r\nContent-Length: " + QByteArray::number(last - first + 1) + "\r\n";
            if (partial)
                head += "Content-Range: bytes " + QByteArray::number(first) + '-' + QByteArray::number(last) + '/' + QByteArray::number(size) + "\r\n";
            s->write(head + kDlnaHeaders + extra + "Connection: close\r\n\r\n");
            if (r.method == "HEAD")
                s->disconnectFromHost();
            else
                TvFile::serve(s, file, first, last);
            return;
        }
        // /<infoHash>/<fileIdx>[/anything]  or  /<infoHash>/stats.json
        const QList<QByteArray> parts = r.path.mid(1).split('/');
        const QString hash = QString::fromLatin1(parts.value(0)).toLower();
        static const QRegularExpression hex(QStringLiteral("^[0-9a-f]{40}$"));
        if (!hex.match(hash).hasMatch() || parts.size() < 2) {
            simpleReply(s, 404, "Not Found");
            return;
        }
        const QByteArray secret = m_settings->value("engineKey").toString().toLatin1();
        if (!on() || secret.isEmpty() || !NetGuard::same(r.query.queryItemValue("k").toLatin1(), keyFor(secret, hash).toLatin1())) {
            simpleReply(s, 403, "Forbidden");
            return;
        }
        if (parts.value(1) == "stats.json") {
            handOver(s, [core = m_core, hash](QTcpSocket *sock) { core->stats(sock, hash); });
            return;
        }
        bool ok = false;
        const int idx = parts.value(1).toInt(&ok);
        if (!ok) {
            simpleReply(s, 404, "Not Found");
            return;
        }
        const QStringList trackers = r.query.allQueryItemValues("tr", QUrl::FullyDecoded), peers = r.query.allQueryItemValues("pe");
        handOver(s, [core = m_core, hash, idx, r, trackers, peers](QTcpSocket *sock) { core->serve(sock, hash, idx, r, trackers, peers); });
    });
}

bool TorrentEngine::on() const { return m_settings->value("torrentsOn").toBool(); }

QString TorrentEngine::keyFor(const QByteArray &secret, const QString &infoHash)
{
    return QString::fromLatin1(QMessageAuthenticationCode::hash(infoHash.toLower().toLatin1(), secret, QCryptographicHash::Sha256).toHex().left(24));
}

QString TorrentEngine::ticket(const QString &url, const QStringList &headers)
{
    if (url.isEmpty())
        return url;
    if (m_tickets.size() > 20000) {
        m_tickets.clear();
        m_ticketOf.clear();
    }
    QString &t = m_ticketOf[url + QLatin1Char('\n') + headers.join(QLatin1Char('\n'))];
    if (t.isEmpty()) {
        t = QStringLiteral("jimmy:") + QString::number(QRandomGenerator::system()->generate64(), 36);
        m_tickets.insert(t, {url, headers});
    }
    return t;
}

QString TorrentEngine::ticketUrl(const QString &ticket) const
{
    const QUrl u(m_tickets.value(ticket).url);
    if (u.host() == QLatin1String("127.0.0.1") || u.host() == QLatin1String("localhost"))
        return Lan::reachable(u.toString(QUrl::FullyEncoded));
    return QStringLiteral("http://%1:%2/proxy?u=%3&t=%4").arg(Lan::address()).arg(port()).arg(ticket, QString::fromLatin1(m_token));
}

void TorrentEngine::allow(const QString &url)
{
    if (url.isEmpty())
        return;
    if (m_given.size() > 20000)
        m_given.clear();
    m_given.insert(url);
}

QString TorrentEngine::lanUrl(const QString &url, const QStringList &headers, bool always)
{
    allow(url);
    const QUrl u(url);
    const QString host = u.host();
    const bool local = host == QLatin1String("127.0.0.1") || host == QLatin1String("localhost");
    if (local)
        return Lan::reachable(url);
    if (!running() || u.scheme() == QLatin1String("rtmp") || u.scheme() == QLatin1String("rtsp"))
        return url;
    // Plain http without headers works as is; https or headers go through us.
    if (u.scheme() == QLatin1String("http") && headers.isEmpty() && !always)
        return url;
    QUrlQuery q;
    q.addQueryItem(QStringLiteral("u"), QString::fromUtf8(QUrl::toPercentEncoding(url)));
    for (const QString &h : headers)
        q.addQueryItem(QStringLiteral("h"), QString::fromUtf8(QUrl::toPercentEncoding(h)));
    q.addQueryItem(QStringLiteral("t"), QString::fromLatin1(m_token));
    QString name = u.fileName();
    if (name.isEmpty())
        name = QStringLiteral("video");
    return QStringLiteral("http://%1:%2/proxy?%3").arg(Lan::address()).arg(port()).arg(q.toString(QUrl::FullyEncoded));
}

void TorrentEngine::probe(QObject *context, const QString &url, const QStringList &headers, std::function<void(QByteArray)> done)
{
    if (TvStream::available()) {
        TvStream::probe(context, url, headers, std::move(done));
        return;
    }
    auto *proc = new QProcess(context);
    connect(proc, &QProcess::finished, context, [proc, done] {
        proc->deleteLater();
        done(proc->readAllStandardOutput());
    });
    connect(proc, &QProcess::errorOccurred, context, [proc, done](QProcess::ProcessError e) {
        if (e != QProcess::FailedToStart)
            return;
        proc->deleteLater();
        done({});
    }, Qt::QueuedConnection);
    QTimer::singleShot(45000, proc, [proc] { proc->kill(); });
    proc->start(QStringLiteral("ffprobe"),
                QStringList{"-v", "quiet", "-print_format", "json", "-show_format", "-show_streams"} + ffmpegInput(headers) + QStringList{url});
}

QString TorrentEngine::give(ForTv film, const QString &ending)
{
    film.address = QStringLiteral("http://%1:%2/film/%3/%4/jimmy.").arg(Lan::address()).arg(port())
                       .arg(QString::fromLatin1(m_token)).arg(++m_tvFileLast);
    const QString address = film.address + ending;
    m_tvFiles.insert(m_tvFileLast, std::move(film));
    m_tvFileUse = QDateTime::currentMSecsSinceEpoch();
    m_tvReads = {};
    // (The TV may still be reading the one before.)
    while (m_tvFiles.size() > 2)
        m_tvFiles.erase(m_tvFiles.begin());
    return address;
}

QString TorrentEngine::asIsTvFile(const QString &url, const QStringList &headers, const QByteArray &mime, const QString &ending)
{
    const QUrl src(url);
    if (!running() || (src.scheme() != QLatin1String("http") && src.scheme() != QLatin1String("https")))
        return url;
    ForTv film;
    film.url = url;
    film.headers = headers;
    film.mime = mime;
    return give(std::move(film), ending);
}

QString TorrentEngine::besideTvFile()
{
    if (m_tvFiles.isEmpty() || m_tvFiles.last().subtitle.isEmpty())
        return QString();
    m_tvFiles.last().beside = true;
    return m_tvFiles.last().address + QStringLiteral("srt");
}

void TorrentEngine::makeTvFile(const QString &url, const QStringList &headers, const QStringList &audioLangs, const QByteArray &mime,
                               std::function<void(QString)> done)
{
    const QUrl src(url);
    if (!running() || (src.scheme() != QLatin1String("http") && src.scheme() != QLatin1String("https"))) {
        done(QString());
        return;
    }
    TvFile::open(m_nam, src, headers, audioLangs, [this, mime, done](std::shared_ptr<TvFile> f) {
        ForTv film;
        film.made = f;
        film.mime = mime;
        done(f ? give(std::move(film), QStringLiteral("mkv")) : QString());
    });
}

void TorrentEngine::setTvSubtitles(const QString &url, double delay, double speed, std::function<void()> done)
{
    if (!m_tvFiles.isEmpty()) {
        ForTv &film = m_tvFiles.last();
        film.subtitle = url;
        film.delay = delay;
        film.speed = speed > 0 ? speed : 1;
    }
    const auto file = m_tvFiles.isEmpty() ? nullptr : m_tvFiles.last().made;
    const int turn = ++m_tvSubsTurn;
    if (!file || url.isEmpty()) {
        if (file)
            file->setSubtitles({}, 0, 1);
        done();
        return;
    }
    QNetworkRequest nr{QUrl(url)};
    nr.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);
    // (The same one again, only at another time: no need to fetch it.)
    nr.setAttribute(QNetworkRequest::CacheLoadControlAttribute, QNetworkRequest::PreferCache);
    nr.setTransferTimeout(15000);
    QNetworkReply *reply = m_nam->get(nr);
    connect(reply, &QNetworkReply::finished, this, [this, reply, file, turn, delay, speed, done] {
        reply->deleteLater();
        if (turn == m_tvSubsTurn && reply->error() == QNetworkReply::NoError)
            file->setSubtitles(convertSubtitle(reply->readAll(), false, 0, 1, m_settings->value("subClean").toBool()), delay, speed > 0 ? speed : 1);
        done();
    });
}

static QString hashIn(const QString &url) { return QUrl(url).path().section(QLatin1Char('/'), 1, 1).toLower(); }

void TorrentEngine::warm(const QString &url)
{
    if (!on())
        return;
    QMetaObject::invokeMethod(m_core, [core = m_core, url] { core->warm(url); });
}

void TorrentEngine::warmNext(const QString &url)
{
    if (!on())
        return;
    QMetaObject::invokeMethod(m_core, [core = m_core, url] { core->warm(url, 3 * 60 * 1000); });
}

void TorrentEngine::warmSpare(const QString &url)
{
    if (!on())
        return;
    m_spare = hashIn(url);
    QMetaObject::invokeMethod(m_core, [core = m_core, url] { core->warm(url, 90 * 1000); });
}

void TorrentEngine::dropSpare()
{
    // (Being played after all: it stays, like any other.)
    if (!m_spare.isEmpty())
        QMetaObject::invokeMethod(m_core, [core = m_core, hash = m_spare] { core->letGo(hash); });
    m_spare.clear();
}

QVariantMap TorrentEngine::stats(const QString &url) const { return m_core->told(hashIn(url)); }
