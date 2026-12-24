#pragma once
#include <QByteArray>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QUrl>
#include <functional>
#include <memory>
#include <vector>

class QNetworkAccessManager;
class QTcpSocket;

// A film with subtitles inside, for a TV's own player: many (Hisense...) do
// not look at subtitles that come beside the film. The file does not exist:
// it is the original, an MKV or an MP4, with a new beginning and a little
// room every few seconds where the subtitles go. Each request of the TV is
// answered from the original as it comes: nothing is copied nor converted,
// and the TV jumps in it as in any other.
//
// The room is always the same size, so the subtitles may change (another
// language, another timing) while the TV is playing.
class TvFile
{
public:
    // done(nullptr): not one of those, or it has no index.
    static void open(QNetworkAccessManager *nam, const QUrl &src, const QStringList &headers, const QStringList &audioLangs,
                     std::function<void(std::shared_ptr<TvFile>)> done);

    // Clean SRT; what shows at t comes at t * scale + shift (seconds).
    void setSubtitles(const QByteArray &srt, double shift, double scale);

    qint64 size() const { return m_size; }
    // Bytes first...last, until the socket closes.
    static void serve(QNetworkAccessManager *nam, QTcpSocket *socket, std::shared_ptr<TvFile> file, qint64 first, qint64 last);

private:
    friend class TvFileMaker;
    friend class TvFileStream;
    struct Cue {
        qint64 from = 0, to = 0;    // ms
        QByteArray text;
    };
    // The file, in order: something made here and then `len` bytes of the
    // original from `src` on.
    enum Kind : quint32 { Head, Room, Run, Cluster, Block };
    struct Piece {                  // (an MP4 has half a million: small)
        qint64 at = 0, src = 0;
        quint32 len = 0;
        quint32 what = 0;           // the kind (3 bits), and which one; of a Block its key, track and time
        Kind kind() const { return Kind(what >> 29); }
        quint32 which() const { return what & 0x1fffffff; }
    };
    struct Space {                  // room for the subtitles of from...to
        double from = 0, to = 0;    // seconds
        int size = 0;
        int group = -1;             // inside this cluster we make; or
        // inside the one that follows it in the original, whose beginning is
        // hidden (looked at when it goes by): or, if that is odd, by itself.
        bool looked = false;
        int hide = 0;
        qint64 total = 0, time = 0; // of the new cluster
    };
    void look(Space &s, QByteArrayView original) const;
    struct Group { qint64 size = 0, time = 0; };
    QByteArray made(const Piece &p) const;
    int madeSize(const Piece &p) const;
    QByteArray room(const Space &s) const;

    QUrl m_src;
    QStringList m_headers;
    QByteArray m_head;
    std::vector<Piece> m_pieces;
    std::vector<Space> m_rooms;
    std::vector<Group> m_groups;
    std::vector<Cue> m_cues;
    double m_scale = 1000000;       // nanoseconds in the film's unit of time
    int m_track = 0;                // the subtitles'
    qint64 m_size = 0;
};
