#pragma once
#include <QObject>
#include <QTimer>

class QQmlEngine;

// What is not being used is given back: to the system, not only to the app.
//
// The pictures of pages nobody sees go while a film is on (they come back
// from the disk when the page does), the scripts' leftovers are collected
// at moments when nothing moves, and the freed memory returns to the system.
class Memory : public QObject
{
    Q_OBJECT
    // 0: all as usual. 1: a film is on, only pages on the screen keep their
    // pictures. 2: the app itself is not on the screen (Android), nobody does.
    Q_PROPERTY(int level READ level NOTIFY levelChanged)

public:
    // The very first thing in main(), before any thread or picture.
    static void setup();

    Memory(QQmlEngine *engine, QObject *parent = nullptr);
    int level() const { return m_level; }

    // Collects the scripts' leftovers and gives the free memory back.
    void tidy(const char *why);
    // Only the second half, away from the screen's thread.
    static void giveBack();
    // The app's own private memory, in MB (Linux and Android).
    static int used();

    // Android's word that memory is short, or that the app went out of sight
    // (its onTrimMemory levels).
    static void systemAsks(int level);

signals:
    void levelChanged();
    // Whoever keeps things to have them at hand: keep only what is in use.
    void shrink();

private:
    void set(int level);
    void appState(Qt::ApplicationState s);
    QQmlEngine *m_engine;
    QTimer m_opening, m_back, m_round;
    int m_level = 0;
    int m_last = 0;
    bool m_hidden = false;
};
