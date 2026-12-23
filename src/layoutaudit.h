#pragma once
#include <QMouseEvent>
#include <QQuickItem>
#include <QQuickWindow>
#include <QTextStream>

// Only for checking layouts (PRIVATV_SHOTS): reads the page on the screen and
// lists what looks wrong at this size: text cut short, out of the screen, on
// top of other text or too small, and things too small for a finger.
namespace LayoutAudit {

struct Words {
    QString text;
    QRectF box;
    QQuickItem *item;
};

inline bool scrolls(QQuickItem *i, bool sideways)
{
    for (QQuickItem *p = i->parentItem(); p; p = p->parentItem())
        if (p->inherits("QQuickFlickable"))
            if (p->property(sideways ? "contentWidth" : "contentHeight").toReal() > (sideways ? p->width() : p->height()) + 1)
                return true;
    return false;
}

inline void collect(QQuickItem *i, const QRectF &seen, QList<Words> &texts, QStringList &out, bool touch)
{
    if (!i->isVisible() || i->opacity() < 0.1)
        return;
    QRectF view = seen;
    if (i->clip())
        view &= i->mapRectToScene(QRectF(0, 0, i->width(), i->height()));
    if (i->inherits("QQuickText")) {
        const QString t = i->property("text").toString().simplified().left(50);
        const qreal w = i->property("contentWidth").toReal(), h = i->property("contentHeight").toReal();
        const int ha = i->property("horizontalAlignment").toInt(), va = i->property("verticalAlignment").toInt();
        const qreal x = ha == Qt::AlignRight ? i->width() - w : ha == Qt::AlignHCenter ? (i->width() - w) / 2 : 0;
        const qreal y = va == Qt::AlignBottom ? i->height() - h : va == Qt::AlignVCenter ? (i->height() - h) / 2 : 0;
        const QRectF box = i->mapRectToScene(QRectF(x, y, w, h));
        if (!t.isEmpty() && w > 0) {
            const QRectF shown = box & view;
            const QRectF win(0, 0, i->window()->width(), i->window()->height());
            const int px = i->property("font").value<QFont>().pixelSize();
            if (i->property("truncated").toBool() && !shown.isEmpty())
                out << QStringLiteral("curto   \"%1\" (%2 px de largura)").arg(t).arg(int(i->width()));
            if (!shown.isEmpty()) {
                if ((box.left() < -1 || box.right() > win.right() + 1) && !scrolls(i, true))
                    out << QStringLiteral("fora    \"%1\" x %2..%3").arg(t).arg(int(box.left())).arg(int(box.right()));
                if ((box.top() < -1 || box.bottom() > win.bottom() + 1) && !scrolls(i, false))
                    out << QStringLiteral("fora    \"%1\" y %2..%3").arg(t).arg(int(box.top())).arg(int(box.bottom()));
                if (i->property("elide").toInt() == Qt::ElideNone && i->property("wrapMode").toInt() == 0 && w > i->width() + 2 && i->width() > 0)
                    out << QStringLiteral("largo   \"%1\" %2 > %3").arg(t).arg(int(w)).arg(int(i->width()));
                if (px > 0 && px < (touch ? 10 : win.height() / 80))
                    out << QStringLiteral("miudo   \"%1\" %2 px").arg(t).arg(px);
                texts << Words{t, shown, i};
            }
        }
    }
    if (touch && i->inherits("QQuickMouseArea") && i->isEnabled()) {
        const QRectF b = i->mapRectToScene(QRectF(0, 0, i->width(), i->height())) & view;
        if (!b.isEmpty() && b.width() > 0 && (i->height() < 28 || i->width() < 28) && i->width() * i->height() < 6000)
            out << QStringLiteral("dedo    %1x%2 em %3,%4").arg(int(i->width())).arg(int(i->height())).arg(int(b.x())).arg(int(b.y()));
    }
    for (QQuickItem *c : i->childItems())
        collect(c, view, texts, out, touch);
}

inline QStringList check(QQuickWindow *w, bool touch)
{
    QStringList out;
    QList<Words> texts;
    collect(w->contentItem(), QRectF(0, 0, w->width(), w->height()), texts, out, touch);
    for (int a = 0; a < texts.size(); ++a)
        for (int b = a + 1; b < texts.size(); ++b) {
            const QRectF both = texts[a].box & texts[b].box;
            const qreal least = qMin(texts[a].box.width() * texts[a].box.height(), texts[b].box.width() * texts[b].box.height());
            if (least > 0 && both.width() * both.height() > least * 0.25)
                out << QStringLiteral("sobre   \"%1\" / \"%2\"").arg(texts[a].text, texts[b].text);
        }
    out.removeDuplicates();
    return out;
}

} // namespace LayoutAudit
