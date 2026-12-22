#include "webtrailer.h"
#include "systemcontrol.h"

#include <QHash>
#include <QStringList>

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

QString WebTrailer::captionLanguages(const QString &subtitles)
{
    static const QHash<QString, QString> codes{
        {"por", "pt-PT"}, {"pob", "pt-BR"}, {"eng", "en"}, {"spa", "es"}, {"fre", "fr"}, {"fra", "fr"}};
    QStringList out;
    for (const QString &l : subtitles.split(QLatin1Char(','), Qt::SkipEmptyParts)) {
        if (l == QLatin1String("none") || l == QLatin1String("pb"))
            continue;
        const QString c = codes.value(l, l);
        if (!out.contains(c))
            out << c;
    }
    return out.join(QLatin1Char(','));
}

#ifdef Q_OS_ANDROID
static void callJava(const char *method)
{
    const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
    QJniObject::callStaticMethod<void>(kClass, method, "(Landroid/content/Context;)V", ctx.object());
}
#endif

void WebTrailer::prepare(int x, int y, int width, int height, bool full, bool touch)
{
#ifdef Q_OS_ANDROID
    const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
    QJniObject::callStaticMethod<void>(kClass, "prepare", "(Landroid/content/Context;IIIIZZ)V", ctx.object(),
                                       jint(x), jint(y), jint(width), jint(height),
                                       jboolean(full), jboolean(touch));
#else
    Q_UNUSED(x) Q_UNUSED(y) Q_UNUSED(width) Q_UNUSED(height) Q_UNUSED(full) Q_UNUSED(touch)
#endif
}

void WebTrailer::load(const QString &key, int volume, const QString &subtitles)
{
#ifdef Q_OS_ANDROID
    const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
    QJniObject::callStaticMethod<void>(kClass, "load", "(Landroid/content/Context;Ljava/lang/String;ILjava/lang/String;)V",
                                       ctx.object(), QJniObject::fromString(key).object<jstring>(), jint(volume),
                                       QJniObject::fromString(captionLanguages(subtitles)).object<jstring>());
#else
    Q_UNUSED(volume) Q_UNUSED(subtitles)
    emit failed(key);
#endif
}

void WebTrailer::command(const QString &what)
{
#ifdef Q_OS_ANDROID
    const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
    QJniObject::callStaticMethod<void>(kClass, "command", "(Landroid/content/Context;Ljava/lang/String;)V",
                                       ctx.object(), QJniObject::fromString(what).object<jstring>());
#else
    Q_UNUSED(what)
#endif
}

void WebTrailer::reveal()
{
#ifdef Q_OS_ANDROID
    callJava("reveal");
#endif
}

void WebTrailer::stop()
{
#ifdef Q_OS_ANDROID
    callJava("stop");
#endif
}

void WebTrailer::release()
{
#ifdef Q_OS_ANDROID
    callJava("release");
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
