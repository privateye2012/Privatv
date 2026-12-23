#pragma once
#include <QObject>
#include <QRect>
#include <functional>
#include <memory>

// Android TV: a layer of the film's own under the app's (JimmyVideo.java),
// for the TV's video decoder to draw to by itself. One for each player.
class VideoLayer : public QObject
{
    Q_OBJECT
public:
    // `leave` is called (on Android's own thread) when the layer is about to
    // go: the player must let go of it before that returns.
    explicit VideoLayer(std::function<void()> leave, QObject *parent = nullptr);
    ~VideoLayer() override;

    static bool supported();        // an Android TV (a phone's film is drawn inside the app)
    void place(const QRect &pixels);
    // What mpv calls "wid": Android's Surface (0: not there yet, or gone).
    // Good for as long as what holds() gives is kept.
    qint64 surface() const { return qint64(intptr_t(m_surface.get())); }
    std::shared_ptr<void> holds() const { return m_surface; }
    // The layer itself is taken away when this is gone and what this gives
    // is let go of: a player that is ending may still draw to it.
    std::shared_ptr<void> stays() const { return m_stays; }
    QSize size() const { return m_size; }

signals:
    void changed();                 // there, gone, or another size

private:
    friend struct LayerJni;
    void set(const std::shared_ptr<void> &surface, const QSize &size);
    const qint64 m_id;
    std::shared_ptr<void> m_surface, m_stays;
    QSize m_size;
    QRect m_place;
};
