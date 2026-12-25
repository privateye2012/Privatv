#pragma once
#include <QColor>
#include <QPainterPath>
#include <QQuickPaintedItem>

// Small drawings: the app's outline icons (LineIcon.qml) and a few plain
// shapes. Drawn here, not by a Canvas: each Canvas is a program of its own
// in JavaScript, and a page has dozens of icons.
class Ink : public QQuickPaintedItem
{
    Q_OBJECT
    // One of the icons ("home", "search"...), or
    Q_PROPERTY(QString icon READ icon WRITE setIcon NOTIFY changed)
    // a drawing, in parts of the width and height (0 to 1):
    //   M x y   L x y   Q x y x y   C x y x y x y   Z   R x y width height
    //   A x y radius from to   (an arc clockwise, in half turns from the right)
    Q_PROPERTY(QString shape READ shape WRITE setShape NOTIFY changed)
    Q_PROPERTY(QColor color READ color WRITE setColor NOTIFY changed)
    // Thickness of the line.
    Q_PROPERTY(qreal line READ line WRITE setLine NOTIFY changed)
    // Filled, instead of its outline.
    Q_PROPERTY(bool filled READ filled WRITE setFilled NOTIFY changed)

public:
    explicit Ink(QQuickItem *parent = nullptr);
    QString icon() const { return m_icon; }
    QString shape() const { return m_shape; }
    QColor color() const { return m_color; }
    qreal line() const { return m_line; }
    bool filled() const { return m_filled; }
    void setIcon(const QString &v);
    void setShape(const QString &v);
    void setColor(const QColor &v);
    void setLine(qreal v);
    void setFilled(bool v);
    void paint(QPainter *p) override;

    static QPainterPath read(const QString &shape);

signals:
    void changed();

private:
    void redo();
    QString m_icon, m_shape;
    QColor m_color = Qt::white;
    qreal m_line = 2;
    bool m_filled = false;
    QPainterPath m_path;
};

// Rounds a picture's corners by painting over them, in the colour behind it
// (RoundCorners.qml): a few triangles, that the cards of a page share.
class Corners : public QQuickItem
{
    Q_OBJECT
    Q_PROPERTY(qreal radius READ radius WRITE setRadius NOTIFY changed)
    Q_PROPERTY(QColor color READ color WRITE setColor NOTIFY changed)

public:
    explicit Corners(QQuickItem *parent = nullptr);
    qreal radius() const { return m_radius; }
    QColor color() const { return m_color; }
    void setRadius(qreal v);
    void setColor(const QColor &v);

signals:
    void changed();

protected:
    QSGNode *updatePaintNode(QSGNode *old, UpdatePaintNodeData *) override;
    void geometryChange(const QRectF &now, const QRectF &before) override;

private:
    qreal m_radius = 16;
    QColor m_color = Qt::black;
};
