#include "platform.h"

#include <QCoreApplication>
#include <QJniEnvironment>
#include <QJniObject>
#include <QSysInfo>
#include <QtCore/qcoreapplication_platform.h>

// From libavcodec (bundled with libmpv): lets ffmpeg use Android's
// hardware decoders (MediaCodec), which are reached through Java.
extern "C" int av_jni_set_java_vm(void *vm, void *log_ctx);

namespace Platform {

static const char *kHelper = "pt/jimmy/tv/JimmyAndroid";

// Kept as a QJniObject while it is used (it holds the reference).
static QJniObject context()
{
    return QNativeInterface::QAndroidApplication::context();
}

void init()
{
    av_jni_set_java_vm(QJniEnvironment::javaVM(), nullptr);
}

void keepScreenOn(bool on)
{
    const QJniObject ctx = context();
    QJniObject::callStaticMethod<void>(kHelper, "keepScreenOn", "(Landroid/content/Context;Z)V", ctx.object(),
                                       jboolean(on));
}

bool installApk(const QString &path)
{
    const QJniObject ctx = context();
    const QJniObject jpath = QJniObject::fromString(path);
    return QJniObject::callStaticMethod<jboolean>(kHelper, "installApk", "(Landroid/content/Context;Ljava/lang/String;)Z",
                                                  ctx.object(), jpath.object<jstring>());
}

QString abi()
{
    const QString cpu = QSysInfo::buildCpuArchitecture();
    if (cpu == QLatin1String("arm64")) return QStringLiteral("arm64-v8a");
    if (cpu == QLatin1String("arm")) return QStringLiteral("armeabi-v7a");
    if (cpu == QLatin1String("x86_64")) return QStringLiteral("x86_64");
    return cpu;
}

} // namespace Platform
