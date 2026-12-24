#pragma once
#include <QQuickImageProvider>

// image://art/<piece>: what the games are made of (Jimmy, the cats, the
// bones, the maze), each piece drawn once and then shown as a picture.
// Made of Rectangles, every rounded and turned shape was a separate job for
// the graphics chip: the maze alone asked for almost 700 a frame, which a TV
// box cannot do in time (and the film was opening behind it). Pictures this
// small share one texture, and go to the chip together.
class GameArt : public QQuickImageProvider
{
public:
    GameArt() : QQuickImageProvider(QQuickImageProvider::Image) {}
    QImage requestImage(const QString &id, QSize *size, const QSize &requested) override;
};
