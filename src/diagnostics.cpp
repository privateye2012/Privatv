#include "diagnostics.h"

#include <QDateTime>
#include <QGuiApplication>
#include <QImage>
#include <QMutex>
#include <QNetworkReply>
#include <QPointer>
#include <QRegularExpression>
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
#include <cstdlib>
#include <cstring>
#include <iterator>
#include <memory>
#include <thread>
#include <exception>
#ifdef Q_OS_UNIX
#include <csignal>
#include <dlfcn.h>
#include <fcntl.h>
#include <unistd.h>
#include <unwind.h>
#endif
#ifdef Q_OS_ANDROID
#include <QJniObject>
#include <QtCore/qcoreapplication_platform.h>
#endif

namespace {
QMutex g_mutex;
QStringList g_lines;
QtMessageHandler g_previous = nullptr;
QPointer<Diagnostics> g_instance;
std::atomic<qint64> g_beat{0};          // the app's last sign of life (ms)
std::atomic<bool> g_awake{true};        // not in the background, where Android stops the app
std::atomic<qint64> g_drawing{0};       // drawing a video frame since (0: no)
QElapsedTimer g_clock;

// The log is shown on the screen and people send photos of it: of an
// address only the site stays (the rest may carry a key or a password).
QString withoutLinks(QString msg)
{
    static const QRegularExpression link(QStringLiteral("([a-z][a-z0-9+.-]*://)(?:[^/\\s@\"']*@)?([^/?#\\s\"')]+)[/?#][^\\s\"')]+"),
                                         QRegularExpression::CaseInsensitiveOption);
    if (msg.contains(QLatin1String("://")) && !msg.contains(QLatin1String("qrc:/")))
        msg.replace(link, QStringLiteral("\\1\\2/…"));
    return msg;
}

void handler(QtMsgType type, const QMessageLogContext &ctx, const QString &text)
{
    const QString msg = withoutLinks(text);
    static const char *kinds[] = {"D", "W", "C", "F", "I"};
    const QString line = QDateTime::currentDateTime().toString(QStringLiteral("HH:mm:ss ")) +
                         QLatin1String(kinds[qBound(0, int(type), 4)]) + QLatin1Char(' ') + msg.left(1200);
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

namespace {
QString notesFile()
{
    return QStandardPaths::writableLocation(QStandardPaths::CacheLocation) + QStringLiteral("/freeze.log");
}

#ifdef Q_OS_UNIX
// Inside a crash nothing may be allocated: plain buffers and write().
char g_notes[512];
constexpr int kSignals[] = {SIGSEGV, SIGABRT, SIGBUS, SIGILL, SIGFPE};
struct sigaction g_before[std::size(kSignals)];
std::atomic<bool> g_crashed{false};

struct Note {
    char text[1600];
    size_t n = 0;
    int frames = 0;
    void add(const char *s) { while (*s && n < sizeof(text) - 2) text[n++] = *s++; }
    void hex(uintptr_t v)
    {
        char b[2 * sizeof(v) + 1];
        int i = sizeof(b) - 1;
        b[i] = 0;
        do { b[--i] = "0123456789abcdef"[v & 15]; v >>= 4; } while (v && i > 0);
        add(b + i);
    }
    void save()
    {
        text[n++] = '\n';
        const int fd = ::open(g_notes, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
        if (fd < 0) return;
        const ssize_t done = ::write(fd, text, n);
        (void)done;
        ::close(fd);
    }
};

_Unwind_Reason_Code frame(_Unwind_Context *c, void *arg)
{
    auto *note = static_cast<Note *>(arg);
    const uintptr_t pc = _Unwind_GetIP(c);
    if (!pc || note->frames >= 16)
        return _URC_END_OF_STACK;
    ++note->frames;
    note->add(" < ");
    Dl_info d;
    if (dladdr(reinterpret_cast<void *>(pc), &d) && d.dli_fname) {
        const char *base = d.dli_fname;
        for (const char *p = base; *p; ++p)
            if (*p == '/') base = p + 1;
        note->add(base);
        note->add("+");
        note->hex(pc - reinterpret_cast<uintptr_t>(d.dli_fbase));
        if (d.dli_sname) { note->add(" "); note->add(d.dli_sname); }
    } else {
        note->hex(pc);
    }
    return _URC_NO_REASON;
}

void onCrash(int sig, siginfo_t *info, void *)
{
    // Back to what was there: once this returns, the crash goes on as usual.
    for (size_t i = 0; i < std::size(kSignals); ++i)
        if (kSignals[i] == sig) sigaction(sig, &g_before[i], nullptr);
    if (g_crashed.exchange(true))
        return;
    static Note note;
    note.add("a app fechou-se: ");
    note.add(sig == SIGSEGV ? "SIGSEGV" : sig == SIGABRT ? "SIGABRT" : sig == SIGBUS ? "SIGBUS" : sig == SIGILL ? "SIGILL" : "SIGFPE");
    if (sig != SIGABRT) { note.add(" em 0x"); note.hex(reinterpret_cast<uintptr_t>(info->si_addr)); }
    _Unwind_Backtrace(frame, &note);
    note.save();
}

std::terminate_handler g_terminate = nullptr;
void onTerminate()
{
    static Note note;
    note.add("erro sem resposta: ");
    try {
        if (const auto e = std::current_exception()) std::rethrow_exception(e);
    } catch (const std::exception &e) {
        note.add(e.what());
    } catch (...) {
    }
    note.save();
    if (g_terminate) g_terminate();
    std::abort();
}
#endif
} // namespace

void Diagnostics::watchForCrashes()
{
#ifdef Q_OS_UNIX
    const QByteArray file = QFile::encodeName(notesFile());
    if (file.size() >= int(sizeof(g_notes)))
        return;
    memcpy(g_notes, file.constData(), size_t(file.size()) + 1);
    g_terminate = std::set_terminate(onTerminate);
    struct sigaction sa = {};
    sa.sa_sigaction = onCrash;
    sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigemptyset(&sa.sa_mask);
    for (size_t i = 0; i < std::size(kSignals); ++i)
        sigaction(kSignals[i], &sa, &g_before[i]);
#endif
#ifdef Q_OS_ANDROID
    // What Android itself says of the last time (Android 11 and later): a
    // crash, no memory left, not answering.
    const QJniObject ctx = QNativeInterface::QAndroidApplication::context();
    const QString said = QJniObject::callStaticObjectMethod("pt/jimmy/tv/JimmyAndroid", "lastExit",
                                                            "(Landroid/content/Context;)Ljava/lang/String;", ctx.object()).toString();
    if (!said.isEmpty())
        qWarning("(da última vez) Android: %s", qPrintable(said));
#endif
}

void Diagnostics::drawingVideo(bool on)
{
    g_drawing = on && g_clock.isValid() ? g_clock.elapsed() : 0;
}

void Diagnostics::watchForFreezes()
{
    const QString file = notesFile();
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
    QObject::connect(qGuiApp, &QGuiApplication::applicationStateChanged, qApp, [](Qt::ApplicationState s) {
        g_beat = g_clock.elapsed();
        g_awake = s == Qt::ApplicationActive;
    });
    auto quit = std::make_shared<std::atomic<bool>>(false);
    QObject::connect(qApp, &QCoreApplication::aboutToQuit, qApp, [quit] { *quit = true; });
    std::thread([file, quit] {
        qint64 told = -1;
        while (!*quit) {
            std::this_thread::sleep_for(std::chrono::seconds(1));
            const qint64 now = g_clock.elapsed(), beat = g_beat, draw = g_drawing;
            if (now - beat < 4000 || beat == told || !g_awake)
                continue;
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
