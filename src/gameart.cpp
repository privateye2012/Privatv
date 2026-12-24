#include "gameart.h"
#include <QPainter>
#include <QPainterPath>
#include <QStringList>
#include <functional>

namespace {

// Drawn as a QML Rectangle: the border goes inside the edges.
void box(QPainter &p, double x, double y, double w, double h, double r, const QColor &fill,
         const QColor &edge = QColor(), double line = 0)
{
    r = qMin(r, qMin(w, h) / 2);
    p.setPen(Qt::NoPen);
    if (edge.isValid() && line > 0) {
        p.setBrush(edge);
        p.drawRoundedRect(QRectF(x, y, w, h), r, r);
        x += line; y += line; w -= 2 * line; h -= 2 * line;
        r = qMax(0.0, r - line);
        if (w <= 0 || h <= 0)
            return;
    }
    p.setBrush(fill);
    p.drawRoundedRect(QRectF(x, y, w, h), r, r);
}
void dot(QPainter &p, double x, double y, double d, const QColor &fill, const QColor &edge = QColor(), double line = 0)
{
    box(p, x, y, d, d, d / 2, fill, edge, line);
}
QColor faded(QColor c, double a) { c.setAlphaF(a); return c; }

// A piece: the part of the drawing it shows (in the drawing's own units,
// with a little air round it so that it can be turned), and the drawing;
// `px` is the size of a screen pixel in those units.
struct Piece {
    QRectF view;
    std::function<void(QPainter &, double px)> draw;
};

const QColor kFur("#1d1713"), kFurFar("#120e0b"), kTan("#c98a4b"), kWhite("#f5f1ea"), kRim("#8a6a4f");

// Jimmy, in hundredths of his height (see JimmyDog.qml).
Piece dogPiece(const QString &part)
{
    const auto rim = [](double px) { return qMax(px, 2.0); };
    if (part == QLatin1String("leg") || part == QLatin1String("legfar")) {
        const bool far = part == QLatin1String("legfar");
        return {{-2.5, -1, 15, 32}, [=](QPainter &p, double px) {
            box(p, 0, 0, 9, 28 * 0.62, 4.5, far ? kFurFar : kFur, far ? kRim.darker(160) : kRim, rim(px));
            box(p, 0, 28 * 0.45, 9, 28 * 0.45, 4.5, far ? kTan.darker(135) : kTan);
            box(p, -1.5, 28 - 5.6, 13, 7, 3.5, far ? kWhite.darker(130) : kWhite);
        }};
    }
    if (part == QLatin1String("tail"))
        return {{-2.5, -5, 17, 36}, [=](QPainter &p, double px) {
            box(p, 2, 0, 8, 30, 4, kFur, kRim, rim(px));
            box(p, -1.5, -4, 15, 18, 7.5, kFur, kRim, rim(px));
            box(p, 2.5, -2, 7, 9, 3.5, faded(kTan, 0.8));
        }};
    if (part == QLatin1String("body"))
        return {{19, 35, 65, 34}, [=](QPainter &p, double px) {
            box(p, 20, 36, 62, 32, 16, kFur, kRim, rim(px));
            box(p, 28, 57, 42, 11, 5.5, kTan);
            box(p, 64, 44, 19, 24, 9.5, kWhite);
        }};
    if (part == QLatin1String("head"))
        return {{61, 2, 53, 45}, [=](QPainter &p, double px) {
            dot(p, 62, 10, 36, kFur, kRim, rim(px));
            dot(p, 70, 3, 12, kFur, kRim, rim(px));       // fluffy top
            dot(p, 80, 5, 10, kFur, kRim, rim(px));
            box(p, 86, 27, 24, 14, 7, kTan);              // snout, nose
            box(p, 104, 25, 9, 8, 4, QColor("#0b0908"));
            dot(p, 82, 19, 10, QColor("#3b2413"));        // eye with a shine, eyebrow
            dot(p, 87.5, 20.5, 3, Qt::white);
            box(p, 81, 13, 7, 5, 2.5, kTan);
        }};
    if (part == QLatin1String("tongue"))
        return {{-0.5, -0.5, 9, 13.5}, [](QPainter &p, double) {
            box(p, 0, 0, 8, 12.5, 4, QColor("#f472b6"));
            box(p, 3.4, 2, 1.2, 6.2, 0, QColor("#db2777"));
        }};
    if (part == QLatin1String("ear"))
        return {{-1, -1, 19, 30}, [=](QPainter &p, double px) {
            box(p, 0, 0, 17, 28, 8.5, kFur, kRim, rim(px));
            box(p, 17 * 0.25, 28 * 0.2, 8.5, 28 * 0.6, 4.25, faded(kTan, 0.9));
        }};
    return {};
}

// A bone 100 long: a bar with two round knobs at each end. `glow`: a golden
// one, with its light.
Piece bone(bool gold)
{
    return {gold ? QRectF(-85, -85, 170, 170) : QRectF(-52, -23, 104, 46), [=](QPainter &p, double px) {
        const QColor c(gold ? "#fbbf24" : "#f5ecd7"), edge(gold ? "#b45309" : "#b8a888");
        const double h = 42, line = qMax(px, 100 / 28.0), knob = h * 0.56;
        if (gold)
            dot(p, -80, -80, 160, QColor("#55fbbf24"));
        box(p, -36, -h * 0.23, 72, h * 0.46, h * 0.23, c, edge, line);
        for (int i = 0; i < 4; ++i)
            dot(p, i / 2 ? 50 - knob : -50, i % 2 ? h / 2 - knob : -h / 2, knob, c, edge, line);
    }};
}

// The maze's bones (plainer: they are small).
Piece treat(bool big)
{
    return {big ? QRectF(-65, -49, 130, 98) : QRectF(-52, -23, 104, 46), [=](QPainter &p, double) {
        const QColor c(big ? "#fcd34d" : "#f5ecd9");
        const double h = 42, knob = h * 0.58;
        if (big)
            box(p, -62.5, -h * 1.1, 125, h * 2.2, h * 1.1, QColor("#40fcd34d"));
        box(p, -35, -h * 0.21, 70, h * 0.42, 0, c);
        for (int i = 0; i < 4; ++i)
            dot(p, i % 2 ? 50 - knob : -50, i < 2 ? -h / 2 : h / 2 - knob, knob, c);
    }};
}

// The slipper, 50 x 100.
Piece slipper()
{
    return {{-27, -52, 54, 104}, [](QPainter &p, double px) {
        box(p, -25, -50, 50, 100, 25, QColor("#2563eb"), QColor("#1e3a8a"), qMax(px, 4.0));
        box(p, -19, -40, 38, 80, 19, QColor("#60a5fa"));
        for (int side : {28, -28}) {        // the strap: a V from the toes
            p.save();
            p.translate(0, -30);
            p.rotate(side);
            box(p, -2.5, 0, 5, 35, 2.5, QColor("#f43f5e"));
            p.restore();
        }
    }};
}

// A cat's face, 1 x 1: pointed ears (pink inside), a wide head with cheeks,
// almond eyes with slit pupils looking where it goes, a pink nose and
// whiskers. Scared: round eyes and a wobbly mouth.
Piece cat(const QColor &fur, const QColor &dark, bool scared, int lookC, int lookR)
{
    return {{0, 0, 1, 1}, [=](QPainter &p, double) {
        const auto tri = [&p](QPointF a, QPointF b, QPointF c, const QColor &col) {
            p.setPen(Qt::NoPen); p.setBrush(col);
            const QPointF pts[] = {a, b, c};
            p.drawPolygon(pts, 3);
        };
        const auto oval = [&p](double x, double y, double w, double h, const QColor &col) {
            p.setPen(Qt::NoPen); p.setBrush(col);
            p.drawEllipse(QRectF(x, y, w, h));
        };
        const QColor pink("#fbcfe8");
        tri({0.12, 0.42}, {0.2, 0.04}, {0.46, 0.3}, fur);
        tri({0.88, 0.42}, {0.8, 0.04}, {0.54, 0.3}, fur);
        tri({0.19, 0.36}, {0.23, 0.14}, {0.39, 0.3}, pink);
        tri({0.81, 0.36}, {0.77, 0.14}, {0.61, 0.3}, pink);
        oval(0.08, 0.22, 0.84, 0.66, fur);
        oval(0.04, 0.44, 0.92, 0.42, fur);
        p.setPen(QPen(dark, 0.035, Qt::SolidLine, Qt::RoundCap));     // stripes on the forehead
        for (int i = -1; i <= 1; ++i)
            p.drawLine(QPointF(0.5 + i * 0.08, 0.25), QPointF(0.5 + i * 0.06, 0.35));
        oval(0.33, 0.6, 0.34, 0.24, QColor("#fff7ed"));
        for (double ex : {0.31, 0.69}) {
            const double ey = 0.48, x = ex + lookC * 0.04, y = ey + lookR * 0.03;
            const QColor pupil("#111111");
            if (scared) {
                oval(ex - 0.1, ey - 0.1, 0.2, 0.2, Qt::white);
                oval(x - 0.04, y - 0.04, 0.08, 0.08, pupil);
            } else {
                oval(ex - 0.11, ey - 0.075, 0.22, 0.15, QColor("#d9f99d"));
                oval(x - 0.022, y - 0.065, 0.044, 0.13, pupil);
            }
        }
        tri({0.45, 0.64}, {0.55, 0.64}, {0.5, 0.7}, QColor("#f472b6"));
        QPainterPath mouth;
        if (scared) {
            mouth.moveTo(0.38, 0.78);
            for (const QPointF &q : {QPointF(0.44, 0.75), QPointF(0.5, 0.78), QPointF(0.56, 0.75), QPointF(0.62, 0.78)})
                mouth.lineTo(q);
        } else {
            mouth.moveTo(0.5, 0.7); mouth.quadTo(0.47, 0.77, 0.42, 0.74);
            mouth.moveTo(0.5, 0.7); mouth.quadTo(0.53, 0.77, 0.58, 0.74);
        }
        p.setBrush(Qt::NoBrush);
        p.setPen(QPen(QColor("#3f3f46"), 0.025, Qt::SolidLine, Qt::RoundCap));
        p.drawPath(mouth);
        p.setPen(QPen(QColor("#f8fafc"), 0.018, Qt::SolidLine, Qt::RoundCap));
        for (int j = 0; j < 2; ++j) {
            const double y = j ? 0.72 : 0.66, end = y - 0.04 + j * 0.08;
            p.drawLine(QPointF(0.34, y), QPointF(0, end));
            p.drawLine(QPointF(0.66, y), QPointF(1, end));
        }
    }};
}

// Its tail, 0.5 x 0.6.
Piece catTail(const QColor &fur)
{
    return {{0, 0, 0.5, 0.6}, [=](QPainter &p, double) {
        QPainterPath t;
        t.moveTo(0.05, 0.54);
        t.cubicTo(0.45, 0.57, 0.475, 0.21, 0.3, 0.072);
        p.setBrush(Qt::NoBrush);
        p.setPen(QPen(fur, 0.11, Qt::SolidLine, Qt::RoundCap));
        p.drawPath(t);
    }};
}

// The maze's walls: a row of 0s and 1s for each line. Rounded blocks, one
// per tile, joined to the walls beside them so that they read as shapes.
// (Tiles of whole pixels: no seams, and plain filled squares, which are quick.)
QImage walls(const QStringList &rows, int width)
{
    const int h = rows.size(), w = rows.value(0).size();
    if (w < 1 || w > 100 || h > 100)
        return {};
    const int tile = qBound(4, qRound(double(width) / w), 200);
    const auto wall = [&](int c, int r) {
        return r >= 0 && r < h && c >= 0 && c < rows[r].size() && rows[r][c] == QLatin1Char('1');
    };
    QImage img(w * tile, h * tile, QImage::Format_ARGB32_Premultiplied);
    img.fill(Qt::transparent);
    QPainter p(&img);
    p.setRenderHint(QPainter::Antialiasing);
    const QColor purple("#4c3aa8");
    const int g = qRound(tile * 0.16);
    for (int r = 0; r < h; ++r)
        for (int c = 0; c < w; ++c) {
            if (!wall(c, r))
                continue;
            const bool wl = wall(c - 1, r), wr = wall(c + 1, r), wu = wall(c, r - 1), wd = wall(c, r + 1);
            const QRect b(QPoint(c * tile + (wl ? 0 : g), r * tile + (wu ? 0 : g)),
                          QPoint((c + 1) * tile - (wr ? 0 : g) - 1, (r + 1) * tile - (wd ? 0 : g) - 1));
            if ((wl || wr) && (wu || wd))
                p.fillRect(b, purple);
            else
                box(p, b.x(), b.y(), b.width(), b.height(), tile * 0.2, purple);
        }
    return img;
}

Piece pieceOf(const QStringList &a)
{
    const QString &kind = a[0];
    if (kind == QLatin1String("dog"))
        return dogPiece(a.value(1));
    if (kind == QLatin1String("bone"))
        return bone(a.value(1) == QLatin1String("gold"));
    if (kind == QLatin1String("treat"))
        return treat(a.value(1) == QLatin1String("big"));
    if (kind == QLatin1String("slipper"))
        return slipper();
    // A colour of cat (0-2), or 3: scared, blue.
    static const char *const furs[] = {"#f28c38", "#9ca3af", "#f9a8d4", "#60a5fa"};
    static const char *const darks[] = {"#b45309", "#4b5563", "#db2777", "#1e40af"};
    const int n = qBound(0, a.value(1).toInt(), 3);
    if (kind == QLatin1String("cat"))
        return cat(QColor(furs[n]), QColor(darks[n]), n == 3, a.value(2).toInt(), a.value(3).toInt());
    if (kind == QLatin1String("cattail"))
        return catTail(QColor(furs[n]));
    return {};
}

} // namespace

QImage GameArt::requestImage(const QString &id, QSize *size, const QSize &requested)
{
    const QStringList name = id.split(QLatin1Char('/'));
    const int w = qBound(1, requested.width() > 0 ? requested.width() : 128, 4096);
    if (name[0] == QLatin1String("walls")) {
        const QImage img = walls(name.mid(1), w);
        if (size)
            *size = img.size();
        return img;
    }
    const Piece piece = pieceOf(name);
    if (!piece.draw || piece.view.isEmpty())
        return {};
    const double scale = w / piece.view.width();
    const int h = qBound(1, qRound(piece.view.height() * scale), 4096);
    QImage img(w, h, QImage::Format_ARGB32_Premultiplied);
    img.fill(Qt::transparent);
    QPainter p(&img);
    p.setRenderHint(QPainter::Antialiasing);
    p.scale(scale, scale);
    p.translate(-piece.view.topLeft());
    piece.draw(p, 1 / scale);
    p.end();
    if (size)
        *size = img.size();
    return img;
}
