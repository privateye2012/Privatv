#pragma once
#include <QObject>
#include <QPointF>

class QPointerEvent;

// Phone: a finger slid sideways across a page means "back". Watches the
// window's touches without taking them, so lists and buttons work as usual;
// only once a slide is clearly sideways (and QML says this page may go
// back from there) does it keep the touch, cancelling what the page had.
class SwipeBack : public QObject
{
    Q_OBJECT
public:
    explicit SwipeBack(QObject *parent = nullptr) : QObject(parent) {}

    // Called by QML while handling wants(): yes, this slide goes back.
    Q_INVOKABLE void accept() { m_accepted = true; }

signals:
    // A sideways slide began at (x, y) in the window, to the right (dir 1)
    // or the left (-1). QML calls accept() to take it.
    void wants(qreal x, qreal y, int dir);
    void moved(qreal dx);
    void finished(qreal dx);

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    bool press(const QPointF &p);
    bool move(QPointerEvent *e, const QPointF &p);
    bool release(const QPointF &p);

    enum State { Idle, Tracking, Ignoring, Swiping };
    State m_state = Idle;
    QPointF m_start;
    bool m_accepted = false;
    bool m_touch = false;   // a touch screen: the mouse events are copies
};
