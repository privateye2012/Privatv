#pragma once
#include <QByteArray>
#include <QString>
#include <QStringList>
#include <functional>

class QObject;
class QTcpSocket;

// Any film as an MP4 that a TV's browser plays, made on the spot inside the
// app (Android has no ffmpeg command to do it). The picture is only put in
// another box, never touched: full quality and next to no work. Sound that
// browsers do not know (Dolby, DTS...) becomes AAC.
namespace TvStream {

// Is it built in? (The Linux box uses the ffmpeg command instead.)
bool available();

// What is in it, as "ffprobe -print_format json" says it. "" when it does
// not open.
void probe(QObject *context, const QString &src, const QStringList &headers, std::function<void(QByteArray)> done);

// Where a film asked for at `at` seconds really starts (a picture that
// depends on no other), so that the subtitles agree with it.
void seek(QObject *context, const QString &src, const QStringList &headers, double at, std::function<void(double)> done);

// The film from `at` seconds on, with its `audio`-th sound, until the socket
// closes.
void serve(QTcpSocket *socket, const QString &src, const QStringList &headers, double at, int audio);

} // namespace TvStream
