#include "videolayer.h"
#include "systemcontrol.h"

#ifdef Q_OS_ANDROID
#include <QHash>
#include <QJniEnvironment>
#include <QJniObject>
#include <QMutex>
#include <QPointer>
#include <QtCore/qcoreapplication_platform.h>

static const char *kClass = "pt/jimmy/tv/JimmyVideo";
static QJniObject context() { return QNativeInterface::QAndroidApplication::context(); }

struct LayerJni {
    struct Known {
        VideoLayer *layer;
        std::function<void()> leave;
        std::shared_ptr<void> surface;
    };
    static inline QMutex mutex;
    static inline QHash<qint64, Known> known;

    // On Android's own thread.
    static void surface(JNIEnv *env, jclass, jlong id, jobject s, jint w, jint h)
    {
        std::function<void()> leave;
        {
            QMutexLocker lock(&mutex);
            auto it = known.find(id);
            if (it == known.end())
                return;
            if (s && it->surface && env->IsSameObject(s, static_cast<jobject>(it->surface.get())))
                return tell(*it, QSize(w, h));      // only another size
            if (it->surface)
                leave = it->leave;
            it->surface.reset();
        }
        if (leave)
            leave();
        QMutexLocker lock(&mutex);
        auto it = known.find(id);
        if (it == known.end())
            return;
        if (s)
            it->surface = std::shared_ptr<void>(env->NewGlobalRef(s), [](void *ref) {
                QJniEnvironment e;
                e->DeleteGlobalRef(static_cast<jobject>(ref));
            });
        tell(*it, QSize(w, h));
    }
    static void tell(const Known &k, const QSize &size)
    {
        // (The mutex is held: the layer is still there, and Qt drops the
        // call if it goes before its turn.)
        QMetaObject::invokeMethod(k.layer, [l = k.layer, s = k.surface, size] { l->set(s, size); }, Qt::QueuedConnection);
    }
};

static qint64 nextId()
{
    static qint64 n = 0;
    return ++n;
}

VideoLayer::VideoLayer(std::function<void()> leave, QObject *parent) : QObject(parent), m_id(nextId())
{
    static const bool registered = [] {
        static const JNINativeMethod methods[] = {
            {"surface", "(JLandroid/view/Surface;II)V", reinterpret_cast<void *>(LayerJni::surface)}};
        QJniEnvironment env;
        return env.registerNativeMethods(kClass, methods, 1);
    }();
    if (!registered)
        return;
    {
        QMutexLocker lock(&LayerJni::mutex);
        LayerJni::known.insert(m_id, {this, std::move(leave)});
    }
    QJniObject::callStaticMethod<void>(kClass, "open", "(Landroid/content/Context;J)V", context().object(), jlong(m_id));
    m_stays = std::shared_ptr<void>(new qint64(m_id), [](void *p) {
        auto *id = static_cast<qint64 *>(p);
        QJniObject::callStaticMethod<void>(kClass, "close", "(Landroid/content/Context;J)V", context().object(), jlong(*id));
        delete id;
    });
}

VideoLayer::~VideoLayer()
{
    QMutexLocker lock(&LayerJni::mutex);
    LayerJni::known.remove(m_id);
}

bool VideoLayer::supported() { return !SystemControl::touchScreen(); }

void VideoLayer::place(const QRect &r)
{
    if (r == m_place || r.isEmpty())
        return;
    m_place = r;
    QJniObject::callStaticMethod<void>(kClass, "place", "(Landroid/content/Context;JIIII)V", context().object(), jlong(m_id),
                                       jint(r.x()), jint(r.y()), jint(r.width()), jint(r.height()));
}

#else   // On Linux only to try the pages with it (PRIVATV_LAYER=1): no picture.

VideoLayer::VideoLayer(std::function<void()>, QObject *parent) : QObject(parent), m_id(0)
{
    QMetaObject::invokeMethod(this, [this] { set(std::make_shared<int>(1), QSize(1920, 1080)); }, Qt::QueuedConnection);
}
VideoLayer::~VideoLayer() = default;
bool VideoLayer::supported() { return qEnvironmentVariableIsSet("PRIVATV_LAYER"); }
void VideoLayer::place(const QRect &r) { m_place = r; }

#endif

void VideoLayer::set(const std::shared_ptr<void> &surface, const QSize &size)
{
    if (surface == m_surface && size == m_size)
        return;
    m_surface = surface;
    m_size = size;
    emit changed();
}
