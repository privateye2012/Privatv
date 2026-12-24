#pragma once
#include <QHash>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QStringList>
#include <QUrl>

// How a film is fetched to be passed on to a TV: at the TV's pace, which may
// be hours.
//  - HTTP/1.1 only: over HTTP/2 Qt does not wait for whoever reads, and
//    brings the whole film into memory;
//  - each request of the TV with a manager of its own: one manager opens six
//    connections to the same place at most, and TVs leave some open behind
//    them, so that the seventh would wait for ever;
//  - where an address led is remembered: add-ons' links often go through a
//    slow page that sends them on, and a TV asks many times.
namespace FilmNet {

constexpr int kTries = 10;              // times in a row that it is asked again
// Kept ready for the TV: little while it only looks around in the film, and
// half a minute of it once it is playing, so that a source that stops for a
// moment does not stop the picture.
constexpr qint64 kShallow = 2 * 1024 * 1024, kDeep = 24 * 1024 * 1024, kPlaying = 8 * 1024 * 1024;

inline QHash<QUrl, QUrl> &leadsTo()
{
    static QHash<QUrl, QUrl> known;
    return known;
}

inline QNetworkRequest request(const QUrl &url, const QStringList &headers, const QByteArray &range = {})
{
    QNetworkRequest r(leadsTo().value(url, url));
    r.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);
    r.setAttribute(QNetworkRequest::Http2AllowedAttribute, false);
    for (const QString &h : headers) {
        const qsizetype c = h.indexOf(QLatin1Char(':'));
        if (c > 0)
            r.setRawHeader(h.left(c).trimmed().toUtf8(), h.mid(c + 1).trimmed().toUtf8());
    }
    r.setRawHeader("Accept-Encoding", "identity");      // (or its length is lost, and jumping with it)
    if (!range.isEmpty())
        r.setRawHeader("Range", range);
    return r;
}

// What came of asking for `url`. True: the address remembered for it no
// longer works; it is forgotten, and asking again may do.
inline bool stale(const QUrl &url, const QNetworkReply *r)
{
    const int status = r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    auto &known = leadsTo();
    if (status == 200 || status == 206) {
        if (r->url() != url) {
            if (known.size() > 40)
                known.clear();
            known.insert(url, r->url());
        }
        return false;
    }
    if (status >= 300 && status < 400)
        return false;
    return known.remove(url) > 0;
}

// Nothing has come for too long: it was cut without a word, and has to be
// asked again before the TV runs out of film. (Some take long to answer, and
// then go well.)
inline bool stalled(const QNetworkReply *r, qint64 quiet)
{
    return !r->isFinished() && !r->bytesAvailable()
           && quiet > (r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt() >= 200 ? 7000 : 20000);
}

// This same app, waiting for the pieces of a torrent: that is not a stall.
inline bool here(const QUrl &url) { return url.host() == QLatin1String("127.0.0.1") || url.host() == QLatin1String("localhost"); }

} // namespace FilmNet
