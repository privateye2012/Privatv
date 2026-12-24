#include "memory.h"
#include "playback.h"

#include <QElapsedTimer>
#include <QFile>
#include <QGuiApplication>
#include <QLoggingCategory>
#include <QPointer>
#include <QQmlApplicationEngine>
#include <QQmlEngine>
#include <QQuickWindow>
#include <QThreadPool>

#include <malloc.h>
#include <unistd.h>
#ifdef Q_OS_ANDROID
#include "systemcontrol.h"
#include <QJniEnvironment>
#include <dlfcn.h>
#endif

Q_LOGGING_CATEGORY(lcMemory, "jimmy.memory", QtWarningMsg)

namespace {
QPointer<Memory> g_memory;
}

void Memory::setup()
{
#ifdef __GLIBC__
    // Big pieces (pictures, video) come straight from the system and go
    // straight back when freed, instead of leaving holes; and the threads
    // share two heaps rather than keeping up to 32, each with its leftovers.
    // Measured after three films: 139 MB in place of 279.
    mallopt(M_MMAP_THRESHOLD, 256 * 1024);
    mallopt(M_TRIM_THRESHOLD, 2 * 1024 * 1024);
    mallopt(M_ARENA_MAX, 2);
    // A picture that is in the graphics memory is not kept a second time.
    // (Not on Android: when the system takes the graphics memory away, that
    // second copy is what puts the pictures back.)
    if (!qEnvironmentVariableIsSet("PRIVATV_SHOTS"))
        qputenv("QSG_TRANSIENT_IMAGES", "1");
#endif
}

Memory::Memory(QQmlEngine *engine, QObject *parent) : QObject(parent), m_engine(engine)
{
    g_memory = this;
    // A film opens: once its page has taken the screen, and before the game
    // or the first picture, so nothing that moves is held up.
    m_opening.setSingleShot(true);
    m_opening.setInterval(700);
    connect(&m_opening, &QTimer::timeout, this, [this] {
        set(1);
        tidy("filme a abrir");
    });
    // Back at the menus: the page on the screen has its pictures at once,
    // the ones behind it a moment later; then what the film left goes.
    m_back.setSingleShot(true);
    m_back.setInterval(2500);
    connect(&m_back, &QTimer::timeout, this, [this] {
        set(0);
        tidy("de volta aos menus");
    });
    connect(Playback::instance(), &Playback::activeChanged, this, [this] {
        if (Playback::isActive()) {
            m_back.stop();
            m_opening.start();
        } else {
            m_opening.stop();
            m_back.start();
        }
    });
    // Now and then in the menus, if it has grown.
    m_round.setInterval(60 * 1000);
    connect(&m_round, &QTimer::timeout, this, [this] {
        if (!Playback::isActive() && used() > m_last + 24)
            tidy("cresceu");
    });
    m_round.start();
    connect(qGuiApp, &QGuiApplication::applicationStateChanged, this, &Memory::appState);
#ifdef Q_OS_ANDROID
    const JNINativeMethod methods[] = {{"trimmed", "(I)V", reinterpret_cast<void *>(
        +[](JNIEnv *, jclass, jint l) { Memory::systemAsks(int(l)); })}};
    QJniEnvironment env;
    env.registerNativeMethods("pt/jimmy/tv/JimmyAndroid", methods, 1);
#endif
}

void Memory::set(int level)
{
    if (level == m_level)
        return;
    m_level = level;
    emit levelChanged();
}

void Memory::tidy(const char *why)
{
    QElapsedTimer t;
    t.start();
    const int before = used();
    emit shrink();
    m_engine->collectGarbage();
#ifndef Q_OS_ANDROID
    // The window's list of pictures nobody shows any more. (Android's drawing
    // thread would have to stop for it; there they go by themselves.)
    if (auto *app = qobject_cast<QQmlApplicationEngine *>(m_engine))
        for (QObject *o : app->rootObjects())
            if (auto *w = qobject_cast<QQuickWindow *>(o))
                w->releaseResources();
#endif
    const qint64 took = t.elapsed();
    QThreadPool::globalInstance()->start([before, took, why] {
        giveBack();
        const int now = used();
        qCDebug(lcMemory, "%s: %d -> %d MB (%lld ms)", why, before, now, took);
        QMetaObject::invokeMethod(qApp, [now] { if (g_memory) g_memory->m_last = now; });
    });
}

void Memory::giveBack()
{
#ifdef __GLIBC__
    malloc_trim(0);
#elif defined(Q_OS_ANDROID)
    // (Android 8+ has mallopt, 9+ the purge.)
    static const auto opt = reinterpret_cast<int (*)(int, int)>(dlsym(RTLD_DEFAULT, "mallopt"));
    if (opt)
        opt(-101 /* M_PURGE */, 0);
#endif
}

int Memory::used()
{
    QFile f(QStringLiteral("/proc/self/statm"));
    if (!f.open(QIODevice::ReadOnly))
        return 0;
    const QList<QByteArray> v = f.readAll().split(' ');
    static const qint64 page = sysconf(_SC_PAGESIZE);
    return v.size() > 2 ? int((v[1].toLongLong() - v[2].toLongLong()) * page / (1024 * 1024)) : 0;
}

void Memory::appState(Qt::ApplicationState s)
{
#ifdef Q_OS_ANDROID
    if (s == Qt::ApplicationSuspended && !m_hidden) {
        m_hidden = true;
        // On a phone people come and go all the time: the pictures stay
        // unless the system says it needs the memory (systemAsks). A TV
        // that left the app is watching something else.
        if (!Playback::isActive()) {
            if (!SystemControl::touchScreen())
                set(2);
            tidy("fora do ecrã");
        }
    } else if (s == Qt::ApplicationActive && m_hidden) {
        m_hidden = false;
        if (m_level == 2) {
            set(1);         // what is on the screen first
            if (!Playback::isActive())
                m_back.start();
        }
    }
#else
    Q_UNUSED(s)
#endif
}

void Memory::systemAsks(int level)
{
    // 15: critical while running; 40 and more: hidden, and next to be closed.
    if (!g_memory || (level != 15 && level < 40))
        return;
    QMetaObject::invokeMethod(g_memory, [level] {
        if (!g_memory)
            return;
        if (g_memory->m_hidden)
            g_memory->set(2);
        if (!Playback::isActive())
            g_memory->tidy("o sistema pediu");
        else
            giveBack();
    });
}
