#include "ink.h"

#include <QHash>
#include <QPainter>
#include <QPen>
#include <QQuickWindow>
#include <QSGGeometryNode>
#include <QSGVertexColorMaterial>
#include <QTransform>
#include <cmath>

// (See Ink::shape.)
static const QHash<QString, QString> &icons()
{
    static const QHash<QString, QString> all{
        {"home", "M .12 .48 L .5 .14 L .88 .48 M .22 .4 L .22 .86 L .78 .86 L .78 .4 M .42 .86 L .42 .62 L .58 .62 L .58 .86"},
        {"search", "A .43 .43 .27 0 2 M .63 .63 L .86 .86"},
        {"heart", "M .5 .84 C .1 .58 .06 .3 .28 .2 C .4 .15 .48 .24 .5 .3 C .52 .24 .6 .15 .72 .2 C .94 .3 .9 .58 .5 .84"},
        {"plus", "M .5 .16 L .5 .84 M .16 .5 L .84 .5"},
        {"gear", "M .8 .5 L .92 .5 M .7121 .7121 L .797 .797 M .5 .8 L .5 .92 M .2879 .7121 L .203 .797 M .2 .5 L .08 .5 "
                 "M .2879 .2879 L .203 .203 M .5 .2 L .5 .08 M .7121 .2879 L .797 .203 M .8 .5 A .5 .5 .3 0 2 M .62 .5 A .5 .5 .12 0 2"},
        {"back", "M .62 .18 L .3 .5 L .62 .82"},
        {"chevron", "M .38 .18 L .7 .5 L .38 .82"},
        // A screen with two lines of text.
        {"subs", "M .12 .22 L .88 .22 L .88 .78 L .12 .78 Z M .26 .5 L .46 .5 M .56 .5 L .74 .5 M .26 .64 L .62 .64"},
        // A sound wave: bars of different heights.
        {"audio", "M .17 .3714 L .17 .6286 M .302 .2571 L .302 .7429 M .434 .1286 L .434 .8714 M .566 .2857 L .566 .7143 "
                  "M .698 .1857 L .698 .8143 M .83 .3429 L .83 .6571"},
        {"moon", "A .5 .5 .32 .35 1.65 C .42 .3 .42 .7 .6 .8"},
        // A strip of film with a play mark: the trailer.
        {"film", "M .14 .2 L .86 .2 L .86 .8 L .14 .8 Z M .3 .2 L .3 .8 M .7 .2 L .7 .8 "
                 "M .19 .32 L .25 .32 M .75 .32 L .81 .32 M .19 .5 L .25 .5 M .75 .5 L .81 .5 M .19 .68 L .25 .68 M .75 .68 L .81 .68 "
                 "M .44 .38 L .58 .5 L .44 .62 Z"},
        {"calendar", "R .14 .22 .72 .64 M .14 .42 L .86 .42 M .34 .12 L .34 .3 M .66 .12 L .66 .3 "
                     "M .32 .6 L .42 .6 M .58 .6 L .68 .6 M .32 .74 L .42 .74"},
        {"clock", "A .5 .5 .36 0 2 M .5 .28 L .5 .5 L .66 .6"},
        {"flag", "M .24 .88 L .24 .14 L .8 .14 L .68 .32 L .8 .5 L .24 .5"},
        {"check", "M .16 .52 L .4 .76 L .86 .26"},
        {"close", "M .24 .24 L .76 .76 M .76 .24 L .24 .76"},
        {"grid", "R .16 .16 .28 .28 R .56 .16 .28 .28 R .16 .56 .28 .28 R .56 .56 .28 .28"},
        // Series: cards one behind the other.
        {"stack", "M .14 .36 L .86 .36 L .86 .84 L .14 .84 Z M .22 .25 L .78 .25 M .3 .14 L .7 .14"},
        {"tv", "M .1 .22 L .9 .22 L .9 .72 L .1 .72 Z M .34 .86 L .66 .86"},
        // The four corners of a screen, and the picture in it.
        {"picture", "M .1 .36 L .1 .2 L .3 .2 M .9 .36 L .9 .2 L .7 .2 M .1 .64 L .1 .8 L .3 .8 M .9 .64 L .9 .8 L .7 .8 R .3 .38 .4 .24"},
        {"phone", "M .3 .1 L .7 .1 L .7 .9 L .3 .9 Z M .45 .77 L .55 .77"},
        {"game", "M .3 .3 L .7 .3 C .95 .3 .98 .78 .82 .78 C .72 .78 .68 .62 .6 .62 L .4 .62 C .32 .62 .28 .78 .18 .78 "
                 "C .02 .78 .05 .3 .3 .3 M .3 .4 L .3 .54 M .23 .47 L .37 .47"},
        {"bookmark", "M .26 .12 L .74 .12 L .74 .88 L .5 .68 L .26 .88 Z"},
        {"user", "A .5 .34 .17 0 2 M .16 .88 C .18 .6 .82 .6 .84 .88"},
        // A speech bubble.
        {"chat", "M .2 .18 L .8 .18 Q .9 .18 .9 .28 L .9 .6 Q .9 .7 .8 .7 L .44 .7 L .24 .86 L .26 .7 L .2 .7 Q .1 .7 .1 .6 "
                 "L .1 .28 Q .1 .18 .2 .18"},
        // Two people.
        {"users", "A .38 .36 .14 0 2 M .1 .84 C .12 .6 .64 .6 .66 .84 M .77 .3 A .66 .3 .11 0 2 M .7 .54 C .82 .56 .9 .64 .9 .78"},
        // Three corner squares and a few dots.
        {"qr", "R .14 .14 .26 .26 R .6 .14 .26 .26 R .14 .6 .26 .26 M .62 .62 L .62 .64 M .84 .62 L .84 .64 M .73 .73 L .73 .75 "
               "M .62 .84 L .62 .86 M .84 .84 L .84 .86"},
        // A paper plane.
        {"send", "M .12 .46 L .88 .14 L .6 .88 L .46 .56 Z M .46 .56 L .88 .14"},
        {"play", "M .3 .18 L .82 .5 L .3 .82 Z"},
    };
    return all;
}

QPainterPath Ink::read(const QString &shape)
{
    QPainterPath path;
    path.setFillRule(Qt::WindingFill);
    const QStringList t = shape.split(QLatin1Char(' '), Qt::SkipEmptyParts);
    int i = 0;
    auto n = [&] { return t.value(++i).toDouble(); };
    for (; i < t.size(); ++i) {
        switch (t[i].at(0).unicode()) {
        case 'M': { const double x = n(), y = n(); path.moveTo(x, y); break; }
        case 'L': { const double x = n(), y = n(); path.lineTo(x, y); break; }
        case 'Q': { const double a = n(), b = n(), x = n(), y = n(); path.quadTo(a, b, x, y); break; }
        case 'C': { const double a = n(), b = n(), c = n(), d = n(), x = n(), y = n(); path.cubicTo(a, b, c, d, x, y); break; }
        case 'R': { const double x = n(), y = n(), w = n(), h = n(); path.addRect(x, y, w, h); break; }
        case 'A': {
            const double x = n(), y = n(), r = n(), from = n(), to = n();
            const QRectF box(x - r, y - r, 2 * r, 2 * r);
            if (i == 5)     // the first thing of all
                path.arcMoveTo(box, -from * 180);
            path.arcTo(box, -from * 180, -(to - from) * 180);
            break;
        }
        case 'Z': path.closeSubpath(); break;
        default: break;
        }
    }
    return path;
}

Ink::Ink(QQuickItem *parent) : QQuickPaintedItem(parent)
{
    setAntialiasing(true);
    connect(this, &QQuickItem::widthChanged, this, [this] { update(); });
}

void Ink::redo()
{
    m_path = read(m_icon.isEmpty() ? m_shape : icons().value(m_icon));
    update();
    emit changed();
}

void Ink::setIcon(const QString &v) { if (m_icon != v) { m_icon = v; redo(); } }
void Ink::setShape(const QString &v) { if (m_shape != v) { m_shape = v; redo(); } }
void Ink::setColor(const QColor &v) { if (m_color != v) { m_color = v; update(); emit changed(); } }
void Ink::setLine(qreal v) { if (m_line != v) { m_line = v; update(); emit changed(); } }
void Ink::setFilled(bool v) { if (m_filled != v) { m_filled = v; update(); emit changed(); } }

void Ink::paint(QPainter *p)
{
    const QPainterPath path = QTransform::fromScale(width(), height()).map(m_path);
    p->setRenderHint(QPainter::Antialiasing);
    if (m_filled || m_icon == QLatin1String("play"))
        p->fillPath(path, m_color);
    else
        p->strokePath(path, QPen(m_color, m_line, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
}

Corners::Corners(QQuickItem *parent) : QQuickItem(parent) { setFlag(ItemHasContents); }

void Corners::setRadius(qreal v) { if (m_radius != v) { m_radius = v; update(); emit changed(); } }
void Corners::setColor(const QColor &v) { if (m_color != v) { m_color = v; update(); emit changed(); } }

void Corners::geometryChange(const QRectF &now, const QRectF &before)
{
    QQuickItem::geometryChange(now, before);
    if (now.size() != before.size())
        update();
}

QSGNode *Corners::updatePaintNode(QSGNode *old, UpdatePaintNodeData *)
{
    const qreal r = qMin(m_radius, qMin(width(), height()) / 2);
    if (r <= 0 || m_color.alpha() == 0) {
        delete old;
        return nullptr;
    }
    // Each corner: from its point to the arc, and a soft edge half a pixel
    // to each side of it.
    constexpr int steps = 10, points = 1 + 2 * (steps + 1), triangles = 3 * steps;
    auto *node = static_cast<QSGGeometryNode *>(old);
    if (!node) {
        node = new QSGGeometryNode;
        auto *g = new QSGGeometry(QSGGeometry::defaultAttributes_ColoredPoint2D(), 4 * points, 4 * triangles * 3);
        g->setDrawingMode(QSGGeometry::DrawTriangles);
        quint16 *i = g->indexDataAsUShort();
        for (int c = 0; c < 4; ++c) {
            const quint16 point = quint16(c * points), out = point + 1, in = quint16(out + steps + 1);
            for (quint16 k = 0; k < steps; ++k)
                for (int v : {point + 0, out + k, out + k + 1, out + k, in + k, out + k + 1, out + k + 1, in + k, in + k + 1})
                    *i++ = quint16(v);
        }
        node->setGeometry(g);
        node->setFlag(QSGNode::OwnsGeometry);
        node->setMaterial(new QSGVertexColorMaterial);
        node->setFlag(QSGNode::OwnsMaterial);
    }
    const float half = 0.5f / float(window() ? window()->effectiveDevicePixelRatio() : 1);
    const float a = m_color.alphaF();
    const uchar cr = uchar(m_color.redF() * a * 255), cg = uchar(m_color.greenF() * a * 255), cb = uchar(m_color.blueF() * a * 255), ca = uchar(a * 255);
    auto *v = node->geometry()->vertexDataAsColoredPoint2D();
    for (int c = 0; c < 4; ++c) {
        // Which way the card is from this corner.
        const float x0 = c & 1 ? float(width()) : 0, y0 = c & 2 ? float(height()) : 0, sx = c & 1 ? -1 : 1, sy = c & 2 ? -1 : 1;
        const float R = float(r);
        (v++)->set(x0, y0, cr, cg, cb, ca);
        for (int edge = 0; edge < 2; ++edge)
            for (int k = 0; k <= steps; ++k) {
                const float angle = float(M_PI_2) * float(k) / steps, d = R + (edge ? -half : half);
                const float x = R - d * std::cos(angle), y = R - d * std::sin(angle);
                (v++)->set(x0 + sx * x, y0 + sy * y, edge ? 0 : cr, edge ? 0 : cg, edge ? 0 : cb, edge ? 0 : ca);
            }
    }
    node->markDirty(QSGNode::DirtyGeometry);
    return node;
}
