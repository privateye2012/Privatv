#include "swipeback.h"

#include <QMouseEvent>
#include <QTouchEvent>
#include <QtMath>

bool SwipeBack::eventFilter(QObject *watched, QEvent *event)
{
    switch (event->type()) {
    case QEvent::TouchBegin:
    case QEvent::TouchUpdate:
    case QEvent::TouchEnd:
    case QEvent::TouchCancel: {
        m_touch = true;
        auto *te = static_cast<QTouchEvent *>(event);
        if (event->type() == QEvent::TouchCancel || te->pointCount() != 1) {
            // Two fingers, or the system took it: not a slide.
            if (m_state == Swiping)
                emit finished(0);
            m_state = event->type() == QEvent::TouchBegin ? Ignoring : Idle;
            return false;
        }
        const QPointF p = te->point(0).scenePosition();
        if (event->type() == QEvent::TouchBegin)
            return press(p);
        if (event->type() == QEvent::TouchUpdate)
            return move(te, p);
        return release(p);
    }
    case QEvent::MouseButtonPress:
    case QEvent::MouseMove:
    case QEvent::MouseButtonRelease: {
        auto *me = static_cast<QMouseEvent *>(event);
        if (m_touch || me->source() != Qt::MouseEventNotSynthesized)
            return m_state == Swiping;      // copies of a touch: kept while it is ours
        if (event->type() == QEvent::MouseButtonPress)
            return me->button() == Qt::LeftButton ? press(me->scenePosition()) : false;
        if (event->type() == QEvent::MouseMove)
            return (me->buttons() & Qt::LeftButton) ? move(me, me->scenePosition()) : false;
        return release(me->scenePosition());
    }
    default:
        break;
    }
    return QObject::eventFilter(watched, event);
}

bool SwipeBack::press(const QPointF &p)
{
    m_state = Tracking;
    m_start = p;
    m_accepted = false;
    return false;
}

bool SwipeBack::move(QPointerEvent *e, const QPointF &p)
{
    const qreal dx = p.x() - m_start.x(), dy = p.y() - m_start.y();
    if (m_state == Tracking) {
        if (qAbs(dy) > 24 && qAbs(dy) > qAbs(dx))
            m_state = Ignoring;                 // scrolling up or down
        else if (qAbs(dx) > 30 && qAbs(dx) > 2 * qAbs(dy)) {
            m_accepted = false;
            emit wants(m_start.x(), m_start.y(), dx > 0 ? 1 : -1);
            if (!m_accepted) {
                m_state = Ignoring;
            } else {
                m_state = Swiping;
                // What the page had (a button pressed, a list) lets go.
                for (const QEventPoint &pt : e->points()) {
                    e->setExclusiveGrabber(pt, nullptr);
                    e->clearPassiveGrabbers(pt);
                }
            }
        }
    }
    if (m_state != Swiping)
        return false;
    emit moved(dx);
    return true;
}

bool SwipeBack::release(const QPointF &p)
{
    const bool mine = m_state == Swiping;
    if (mine)
        emit finished(p.x() - m_start.x());
    m_state = Idle;
    return mine;
}
