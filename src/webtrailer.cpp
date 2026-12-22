#include "webtrailer.h"
#include "systemcontrol.h"

#ifdef Q_OS_ANDROID
#include <QJniEnvironment>
#include <QJniObject>
#include <QPointer>
#include <QtCore/qcoreapplication_platform.h>

static QPointer<WebTrailer> g_trailer;
static const char *kClass = "pt/jimmy/tv/JimmyTrailer";

static void jniEvent(JNIEnv *, jclass, jstring key, jstring what)
{
    const QString k = QJniObject(key).toString(), w = QJniObject(what).toString();
    if (g_trailer)
        QMetaObject::invokeMethod(g_trailer, "event", Qt::QueuedConnection, Q_ARG(QString, k), Q_ARG(QString, w));
}
#endif

WebTrailer::WebTrailer(QObject *parent) : QObject(parent)
{
#ifdef Q_OS_ANDROID
    g_trailer = this;
    static const JNINativeMethod methods[] = {
        {"event", "(Ljava/lang/String;Ljava/lang/String;)V", reinterpret_cast<void *>(jniEvent)}};
    QJniEnvironment env;
    env.registerNativeMethods(kClass, methods, 1);
#endif
}

bool WebTrailer::available() const
{
#ifdef Q_OS_ANDROID
    return !SystemControl::touchScreen();
#else
    return false;
#endif
}

void WebTrailer::play(const QString &key, int x, int y, int width, int height, int volume)
{
#ifdef Q_OS_ANDROID
    const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
    QJniObject::callStaticMethod<void>(kClass, "play", "(Landroid/content/Context;Ljava/lang/String;IIIII)V",
                                       ctx.object(), QJniObject::fromString(key).object<jstring>(),
                                       jint(x), jint(y), jint(width), jint(height), jint(volume));
#else
    Q_UNUSED(x) Q_UNUSED(y) Q_UNUSED(width) Q_UNUSED(height) Q_UNUSED(volume)
    emit failed(key);
#endif
}

void WebTrailer::stop()
{
#ifdef Q_OS_ANDROID
    const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
    QJniObject::callStaticMethod<void>(kClass, "stop", "(Landroid/content/Context;)V", ctx.object());
#endif
}

void WebTrailer::event(const QString &key, const QString &what)
{
    if (what == QLatin1String("started"))
        emit started(key);
    else if (what == QLatin1String("ended"))
        emit ended(key);
    else
        emit failed(key);
}
