#include "background.h"

#ifdef Q_OS_ANDROID
#include <QCoreApplication>
#include <QEventLoop>
#include <QGuiApplication>
#include <QJniObject>
#include <QTimer>

namespace {

bool g_keep = false;
QEventLoop *g_rest = nullptr;

bool hidden() { return qGuiApp->applicationState() == Qt::ApplicationSuspended; }

// (The manifest says "background_running", or Qt would stop the app the
// moment it is hidden, films being sent to a TV included. This is the same
// rest, by hand: no timers and no network until it is on the screen again.)
void rest()
{
    if (!hidden() || g_keep || g_rest)
        return;
    QEventLoop loop;
    g_rest = &loop;
    loop.exec(QEventLoop::ExcludeSocketNotifiers | QEventLoop::X11ExcludeTimers);
    g_rest = nullptr;
}

// A moment first, for what is being saved (here and in the account).
void restSoon()
{
    static QTimer *t = nullptr;
    if (!t) {
        t = new QTimer(qGuiApp);
        t->setSingleShot(true);
        t->setInterval(4000);
        QObject::connect(t, &QTimer::timeout, qGuiApp, rest);
    }
    t->start();
}

} // namespace

void Background::setup()
{
    QObject::connect(qGuiApp, &QGuiApplication::applicationStateChanged, qGuiApp, [](Qt::ApplicationState s) {
        if (s == Qt::ApplicationSuspended)
            restSoon();
        else if (g_rest)
            g_rest->quit();
    });
}

void Background::keep(bool on, const QString &title)
{
    if (on == g_keep && !on)
        return;
    g_keep = on;
    const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
    QJniObject::callStaticMethod<void>("pt/jimmy/tv/JimmyCast", "keep", "(Landroid/content/Context;ZLjava/lang/String;)V",
                                       ctx.object(), jboolean(on), QJniObject::fromString(title).object<jstring>());
    if (!on && hidden())
        restSoon();
}
#else
void Background::setup() {}
void Background::keep(bool, const QString &) {}
#endif
