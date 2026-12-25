#pragma once
#include <QString>
#include <functional>

class QQuickWindow;

// Finds what makes the screen stop: when the interface's thread takes too
// long in one go, notes for how long and where it was (the functions'
// names), and what the drawing thread was doing meanwhile. It costs nothing
// while all goes well: a look at a number four times a second.
class StallWatch
{
public:
    // On the interface's thread. say(line, over): over is false while it
    // still has not answered (after 4 s). Called from another thread.
    static void start(std::function<void(const QString &line, bool over)> say);
    static void watchDrawing(QQuickWindow *w);
    static void setAwake(bool awake);       // (off the screen Android stops the app)
};
