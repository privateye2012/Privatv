#include "tvhome.h"
#include "systemcontrol.h"

#include <QJsonDocument>
#include <QJsonObject>

#ifdef Q_OS_ANDROID
#include <QJniObject>
#include <QtCore/qcoreapplication_platform.h>
#endif

bool TvHome::available() const
{
#ifdef Q_OS_ANDROID
    return !SystemControl::touchScreen() && QNativeInterface::QAndroidApplication::sdkVersion() >= 26;
#else
    return qEnvironmentVariableIsSet("PRIVATV_TVHOME");     // to see what would be sent
#endif
}

void TvHome::update(const QVariantMap &feed)
{
    const QByteArray json = QJsonDocument(QJsonObject::fromVariantMap(feed)).toJson(QJsonDocument::Compact);
#ifdef Q_OS_ANDROID
    const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
    QJniObject::callStaticMethod<void>("pt/jimmy/tv/JimmyHome", "update", "(Landroid/content/Context;Ljava/lang/String;)V",
                                       ctx.object(), QJniObject::fromString(QString::fromUtf8(json)).object<jstring>());
#else
    qInfo("TvHome %s", json.constData());
#endif
}
