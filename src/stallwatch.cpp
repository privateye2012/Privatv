#include "stallwatch.h"

#include <QAbstractEventDispatcher>
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QFile>
#include <QQuickWindow>
#include <QStringList>
#include <QTimer>
#include <atomic>
#include <chrono>
#include <memory>
#include <thread>
#include <vector>
#ifdef Q_OS_UNIX
#include <csignal>
#include <cxxabi.h>
#include <dlfcn.h>
#include <pthread.h>
#include <time.h>
#include <ucontext.h>
#endif

namespace {
QElapsedTimer g_clock;
constexpr int kBeat = 500;
std::atomic<qint64> g_busy{0};              // the interface's thread's last sign of life (0: it waits for something to do)
std::atomic<bool> g_awake{true};

#ifdef Q_OS_UNIX
constexpr int kWords = 3000;
struct Shot {
    std::atomic<bool> taken{false};
    int n = 0;
    uintptr_t words[kWords];                // where it is, who called it, and what is on its stack
} g_shot;

struct Thread {
    std::atomic<bool> known{false};
    std::atomic<pthread_t> id{};
    std::atomic<uintptr_t> top{0};
};
Thread g_screen, g_drawing;
std::atomic<uintptr_t> g_topNow{0};

void remember(Thread &t)
{
    const pthread_t me = pthread_self();
    if (t.known && pthread_equal(t.id, me))
        return;
    pthread_attr_t a;
    void *base = nullptr;
    size_t size = 0;
    if (pthread_getattr_np(me, &a) != 0)
        return;
    pthread_attr_getstack(&a, &base, &size);
    pthread_attr_destroy(&a);
    t.top = reinterpret_cast<uintptr_t>(base) + size;
    t.id = me;
    t.known = true;
}

int number() { return SIGRTMIN + 5; }

// On the thread that is looked at, in the middle of whatever it does: only
// copies numbers.
void onLook(int, siginfo_t *, void *context)
{
    const int kept = errno;
    const auto &m = static_cast<ucontext_t *>(context)->uc_mcontext;
    uintptr_t sp = 0;
    int n = 0;
#if defined(__aarch64__)
    g_shot.words[n++] = uintptr_t(m.pc);
    g_shot.words[n++] = uintptr_t(m.regs[30]);
    sp = uintptr_t(m.sp);
#elif defined(__arm__)
    g_shot.words[n++] = uintptr_t(m.arm_pc);
    g_shot.words[n++] = uintptr_t(m.arm_lr);
    sp = uintptr_t(m.arm_sp);
#elif defined(__i386__)
    g_shot.words[n++] = uintptr_t(m.gregs[REG_EIP]);
    sp = uintptr_t(m.gregs[REG_ESP]);
#elif defined(__x86_64__)
    g_shot.words[n++] = uintptr_t(m.gregs[REG_RIP]);
    sp = uintptr_t(m.gregs[REG_RSP]);
#endif
    const uintptr_t top = g_topNow;
    for (uintptr_t p = sp & ~(sizeof(uintptr_t) - 1); sp && p + sizeof(uintptr_t) <= top && n < kWords; p += sizeof(uintptr_t))
        g_shot.words[n++] = *reinterpret_cast<const uintptr_t *>(p);
    g_shot.n = n;
    g_shot.taken = true;
    errno = kept;
}

struct Code { uintptr_t from, to; };
std::vector<Code> code()
{
    std::vector<Code> out;
    QFile f(QStringLiteral("/proc/self/maps"));
    if (!f.open(QIODevice::ReadOnly))
        return out;
    for (const QByteArray &l : f.readAll().split('\n')) {
        const QList<QByteArray> w = l.simplified().split(' ');
        if (w.size() < 6 || !w[1].contains('x') || !w[5].startsWith('/'))
            continue;
        const qsizetype dash = w[0].indexOf('-');
        out.push_back({uintptr_t(w[0].left(dash).toULongLong(nullptr, 16)), uintptr_t(w[0].mid(dash + 1).toULongLong(nullptr, 16))});
    }
    return out;
}

QString nameOf(uintptr_t at)
{
    Dl_info d;
    if (!dladdr(reinterpret_cast<void *>(at), &d) || !d.dli_fname)
        return QString();
    const QString lib = QString::fromUtf8(d.dli_fname).section(QLatin1Char('/'), -1).section(QStringLiteral(".so"), 0, 0);
    if (!d.dli_sname)
        return QStringLiteral("%1+%2").arg(lib).arg(at - reinterpret_cast<uintptr_t>(d.dli_fbase), 0, 16);
    int no = 0;
    std::unique_ptr<char, void (*)(void *)> plain(abi::__cxa_demangle(d.dli_sname, nullptr, nullptr, &no), std::free);
    QString s = QString::fromUtf8(plain ? plain.get() : d.dli_sname);
    s = s.section(QLatin1Char('('), 0, 0).section(QLatin1Char('<'), 0, 0);
    return s.isEmpty() ? lib : s;
}

// The names of what the thread was in, the innermost first. The stack is
// read word by word (what looks like a place in the code is one), which
// works on every processor, but may bring one that is only left over.
QStringList look(const Thread &t, int most)
{
    if (!t.known)
        return {};
    g_shot.taken = false;
    g_topNow = t.top.load();
    if (pthread_kill(t.id, number()) != 0)
        return {};
    for (int i = 0; i < 100 && !g_shot.taken; ++i)
        std::this_thread::sleep_for(std::chrono::milliseconds(2));
    if (!g_shot.taken)
        return {QStringLiteral("?")};
    static std::vector<Code> where;
    if (where.empty() || most > 0)
        where = code();
    QStringList out;
    for (int i = 0; i < g_shot.n && out.size() < most; ++i) {
        const uintptr_t w = g_shot.words[i];
        bool in = false;
        for (const Code &c : where)
            in = in || (w > c.from && w < c.to);
        if (!in)
            continue;
        const QString s = nameOf(i == 0 ? w : w - 1);
        if (!s.isEmpty() && !out.contains(s))
            out << s;
    }
    return out;
}
double usedBy(const Thread &t)
{
    clockid_t c;
    timespec ts;
    if (!t.known || pthread_getcpuclockid(t.id, &c) != 0 || clock_gettime(c, &ts) != 0)
        return 0;
    return double(ts.tv_sec) * 1000 + double(ts.tv_nsec) / 1e6;
}
#endif
} // namespace

void StallWatch::setAwake(bool awake)
{
    g_awake = awake;
    if (g_clock.isValid() && g_busy)
        g_busy = g_clock.elapsed();
}

void StallWatch::watchDrawing(QQuickWindow *w)
{
#ifdef Q_OS_UNIX
    QObject::connect(w, &QQuickWindow::beforeRendering, w, [] { remember(g_drawing); }, Qt::DirectConnection);
#else
    Q_UNUSED(w);
#endif
}

void StallWatch::start(std::function<void(const QString &, bool)> say)
{
#ifdef Q_OS_UNIX
    auto *loop = QAbstractEventDispatcher::instance();
    if (!loop)
        return;
    // (PRIVATV_STALLS=20: every stop of more than 20 ms, to look for them on a PC.)
    // (With QT_NO_GLIB=1: glib's loop does not say when it rests.)
    static const bool fine = qEnvironmentVariableIsSet("PRIVATV_STALLS");
    static const int kLong = fine ? qMax(4, qEnvironmentVariableIntValue("PRIVATV_STALLS")) : kBeat + 700;
    remember(g_screen);
    struct sigaction sa = {};
    sa.sa_sigaction = onLook;
    sa.sa_flags = SA_SIGINFO | SA_RESTART | SA_ONSTACK;
    sigemptyset(&sa.sa_mask);
    sigaction(number(), &sa, nullptr);
    g_clock.start();
    if (fine) {
        QObject::connect(loop, &QAbstractEventDispatcher::awake, qApp, [] { g_busy = qMax<qint64>(1, g_clock.elapsed()); });
        QObject::connect(loop, &QAbstractEventDispatcher::aboutToBlock, qApp, [] { g_busy = 0; });
    } else {
        auto *beat = new QTimer(qApp);
        QObject::connect(beat, &QTimer::timeout, qApp, [] { g_busy = g_clock.elapsed(); });
        beat->start(kBeat);
    }
    auto quit = std::make_shared<std::atomic<bool>>(false);
    QObject::connect(qApp, &QCoreApplication::aboutToQuit, qApp, [quit] { *quit = true; });
    std::thread([say = std::move(say), quit] {
        const auto pause = std::chrono::milliseconds(fine ? qMax(1, kLong / 4) : 250);
        while (!*quit) {
            std::this_thread::sleep_for(pause);
            const qint64 since = g_busy;
            if (!since || !g_awake || g_clock.elapsed() - since < kLong)
                continue;
            // Where it is now, and again while it lasts.
            const double before = usedBy(g_screen);
            const qint64 begun = g_clock.elapsed();
            const int most = fine ? 40 : 14;
            QStringList screen = look(g_screen, most), drawing = look(g_drawing, fine ? 12 : 8);
            QStringList later;
            bool told = false;
            qint64 next = begun + 1000;
            while (!*quit && g_busy == since && g_awake) {
                std::this_thread::sleep_for(fine ? std::chrono::milliseconds(1) : std::chrono::milliseconds(50));
                const qint64 now = g_clock.elapsed();
                if (now >= next && later.size() < 60) {
                    next = now + 1500;
                    for (const QString &s : look(g_screen, most))
                        if (!screen.contains(s) && !later.contains(s))
                            later << s;
                }
                if (!told && now - since > 4000) {
                    told = true;
                    say(QStringLiteral("a app parou de responder: %1 | a desenhar: %2").arg(screen.join(QStringLiteral(" < ")), drawing.join(QStringLiteral(" < "))), false);
                }
            }
            if (!g_awake)
                continue;
            const qint64 took = g_clock.elapsed() - since - (fine ? 0 : kBeat / 2);
            const double used = usedBy(g_screen) - before;
            say(QStringLiteral("o ecrã parou %1 ms (a trabalhar %2%): %3%4 | a desenhar: %5")
                    .arg(took).arg(took > begun - since ? int(100 * used / qMax<qint64>(1, g_clock.elapsed() - begun)) : 0)
                    .arg(screen.join(QStringLiteral(" < ")), later.isEmpty() ? QString() : QStringLiteral(" + ") + later.join(QStringLiteral(" < ")),
                         drawing.join(QStringLiteral(" < "))), true);
        }
    }).detach();
#else
    Q_UNUSED(say);
#endif
}
