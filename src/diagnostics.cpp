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
#include <QCoreApplication>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QTimer>
#include <atomic>
#include <chrono>
#include <memory>
#include <thread>

namespace {
QMutex g_mutex;
QStringList g_lines;
QtMessageHandler g_previous = nullptr;
QPointer<Diagnostics> g_instance;
std::atomic<qint64> g_beat{0};          // the app's last sign of life (ms)
std::atomic<qint64> g_drawing{0};       // drawing a video frame since (0: no)
QElapsedTimer g_clock;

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

void Diagnostics::drawingVideo(bool on)
{
    g_drawing = on && g_clock.isValid() ? g_clock.elapsed() : 0;
}

void Diagnostics::watchForFreezes()
{
    const QString file = QStandardPaths::writableLocation(QStandardPaths::CacheLocation) + QStringLiteral("/freeze.log");
    QDir().mkpath(QFileInfo(file).path());
    QFile old(file);
    if (old.open(QIODevice::ReadOnly)) {
        const QStringList lines = QString::fromUtf8(old.readAll()).split(QLatin1Char('\n'), Qt::SkipEmptyParts);
        for (const QString &l : lines.mid(qMax(0, int(lines.size()) - 10)))
            qWarning("(da última vez) %s", qPrintable(l));
        old.close();
        old.remove();
    }
    g_clock.start();
    auto *beat = new QTimer(qApp);
    QObject::connect(beat, &QTimer::timeout, qApp, [] { g_beat = g_clock.elapsed(); });
    beat->start(500);
    auto quit = std::make_shared<std::atomic<bool>>(false);
    QObject::connect(qApp, &QCoreApplication::aboutToQuit, qApp, [quit] { *quit = true; });
    std::thread([file, quit] {
        qint64 told = -1;
        while (!*quit) {
            std::this_thread::sleep_for(std::chrono::seconds(1));
            const qint64 now = g_clock.elapsed(), beat = g_beat, draw = g_drawing;
            if (now - beat < 4000 || beat == told)
                continue;
            // (In the background Android stops the app's timers, not the
            // clock: such a note is harmless, "sem desenhar".)
            told = beat;
            const QString line = QDateTime::currentDateTime().toString(QStringLiteral("dd/MM HH:mm:ss "))
                + QStringLiteral("a app parou de responder")
                + (draw > 0 ? QStringLiteral(" a desenhar o vídeo há %1 ms").arg(now - draw) : QStringLiteral(" (sem desenhar vídeo)"));
            QFile f(file);
            if (f.open(QIODevice::WriteOnly | QIODevice::Append))
                f.write(line.toUtf8() + '\n');
            qWarning("%s", qPrintable(line));
        }
    }).detach();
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
