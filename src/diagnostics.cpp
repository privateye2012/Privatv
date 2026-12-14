#include "diagnostics.h"

#include <QDateTime>
#include <QGuiApplication>
#include <QImage>
#include <QMutex>
#include <QNetworkReply>
#include <QPointer>
#include <QSslSocket>
#include <QStandardPaths>
#include <QSysInfo>

namespace {
QMutex g_mutex;
QStringList g_lines;
QtMessageHandler g_previous = nullptr;
QPointer<Diagnostics> g_instance;

void handler(QtMsgType type, const QMessageLogContext &ctx, const QString &msg)
{
    static const char *kinds[] = {"D", "W", "C", "F", "I"};
    const QString line = QDateTime::currentDateTime().toString(QStringLiteral("HH:mm:ss ")) +
                         QLatin1String(kinds[qBound(0, int(type), 4)]) + QLatin1Char(' ') + msg.left(400);
    {
        QMutexLocker lock(&g_mutex);
        g_lines.append(line);
        while (g_lines.size() > 150) g_lines.removeFirst();
    }
    if (g_instance) QMetaObject::invokeMethod(g_instance.data(), "logChanged", Qt::QueuedConnection);
    if (g_previous) g_previous(type, ctx, msg);
}
} // namespace

void Diagnostics::install()
{
    g_previous = qInstallMessageHandler(handler);
}

Diagnostics::Diagnostics(QObject *parent) : QObject(parent), m_nam(new QNetworkAccessManager(this))
{
    g_instance = this;
    m_nam->setTransferTimeout(20000);
}

QString Diagnostics::log() const
{
    QMutexLocker lock(&g_mutex);
    return g_lines.join(QLatin1Char('\n'));
}

QString Diagnostics::environment() const
{
    QStringList l;
    l << QStringLiteral("Qt %1 · %2 %3 · %4").arg(QString::fromLatin1(qVersion()), QSysInfo::productType(),
                                                  QSysInfo::productVersion(), QSysInfo::buildCpuArchitecture());
    l << QStringLiteral("TLS: %1 · %2 · %3")
             .arg(QSslSocket::supportsSsl() ? QStringLiteral("sim") : QStringLiteral("NÃO"),
                  QSslSocket::activeBackend(), QSslSocket::sslLibraryVersionString());
    l << QStringLiteral("TLS disponíveis: ") + QSslSocket::availableBackends().join(QStringLiteral(", "));
    l << QStringLiteral("Cache: ") + QStandardPaths::writableLocation(QStandardPaths::CacheLocation);
    l << QStringLiteral("Ecrã: ") + QGuiApplication::platformName();
    return l.join(QLatin1Char('\n'));
}

void Diagnostics::test(const QString &url)
{
    QNetworkRequest req{QUrl(url)};
    req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);
    QNetworkReply *r = m_nam->get(req);
    connect(r, &QNetworkReply::finished, this, [this, r, url] {
        r->deleteLater();
        const int code = r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QByteArray data = r->readAll();
        QString text;
        if (r->error() != QNetworkReply::NoError) {
            text = QStringLiteral("ERRO %1: %2").arg(int(r->error())).arg(r->errorString());
        } else {
            QImage img;
            const bool pic = img.loadFromData(data);
            text = QStringLiteral("HTTP %1 · %2 bytes · %3 · %4")
                       .arg(code)
                       .arg(data.size())
                       .arg(r->header(QNetworkRequest::ContentTypeHeader).toString())
                       .arg(pic ? QStringLiteral("imagem %1x%2").arg(img.width()).arg(img.height())
                                : QStringLiteral("não é imagem legível"));
        }
        if (r->attribute(QNetworkRequest::Http2WasUsedAttribute).toBool()) text += QStringLiteral(" · HTTP/2");
        emit tested(url, text);
    });
}
