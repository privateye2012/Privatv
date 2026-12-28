#include <QCommandLineParser>
#include <QGuiApplication>
#include <QIcon>
#include <QLocale>
#include <QNetworkAccessManager>
#include <QNetworkDiskCache>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickWindow>
#include <QScreen>
#include <QCursor>
#include <QMouseEvent>
#include <QThreadPool>
#include <QTimer>
#include <QDir>
#include <QStorageInfo>
#include <atomic>
#include <clocale>
#include <thread>
#ifndef Q_OS_ANDROID
#include <unistd.h>
#endif
#ifdef Q_OS_UNIX
#include <sys/stat.h>
#endif
#include <functional>
#include <memory>

#include "swipeback.h"
#include "accounts.h"
#include "addonmanager.h"
#include "i18n.h"
#include "iptv.h"
#include "library.h"
#include "alerts.h"
#include "arcade.h"
#include "social.h"
#include "mpvobject.h"
#include "netfactory.h"
#include "paths.h"
#include "remoteserver.h"
#include "settings.h"
#include "sourcestats.h"
#include "tmdb.h"
#include "translator.h"
#include "torrentengine.h"
#include "subsync.h"
#include "navsound.h"
#include "playback.h"
#include "memory.h"
#include "background.h"
#include "platform.h"
#include "addonshare.h"
#include "gameart.h"
#include "webtrailer.h"
#include "ink.h"
#include "trailerfinder.h"
#include "tvhome.h"
#include "dlna.h"
#include "systemcontrol.h"
#include "updater.h"
#include "aiassistant.h"
#include "diagnostics.h"
#include "stallwatch.h"
#include "layoutaudit.h"
#include "net.h"

namespace {
// A TV app: the box's remote, a keyboard or the phone. No mouse pointer, and
// a mouse that is plugged in (or an air-mouse remote) does nothing, so no
// pointer appears and nothing gets highlighted by accident.
// PRIVATV_MOUSE=1 turns it back on (for working on a computer).
class NoMouse : public QObject
{
public:
    using QObject::QObject;
    bool eventFilter(QObject *, QEvent *e) override
    {
        switch (e->type()) {
        case QEvent::MouseButtonPress: case QEvent::MouseButtonRelease: case QEvent::MouseButtonDblClick:
        case QEvent::MouseMove: case QEvent::Wheel: case QEvent::HoverEnter: case QEvent::HoverMove:
        case QEvent::HoverLeave: case QEvent::Enter: case QEvent::Leave:
            return true;
        default:
            return false;
        }
    }
};
} // namespace

static void runShots(QQmlApplicationEngine &engine, const QString &plan, const QString &dir)
{
    QQuickWindow *w = nullptr;
    for (QObject *o : engine.rootObjects())
        if ((w = qobject_cast<QQuickWindow *>(o)))
            break;
    if (!w)
        return;
    QStringList steps = plan.split(QLatin1Char(';'), Qt::SkipEmptyParts);
    const QStringList size = steps.isEmpty() ? QStringList() : steps.first().split(QLatin1Char('x'));
    if (size.size() == 2) {
        w->setVisibility(QWindow::Windowed);
        w->resize(size[0].toInt(), size[1].toInt());
        steps.removeFirst();
    }
    QDir().mkpath(dir);
    auto next = std::make_shared<std::function<void(int)>>();
    *next = [w, steps, dir, next](int i) {
        if (i >= steps.size()) {
            QCoreApplication::quit();
            return;
        }
        QMetaObject::invokeMethod(w, "devStep", Q_ARG(QVariant, steps[i]));
        // Pictures and catalogs need a moment to arrive.
        const int wait = qEnvironmentVariableIntValue("PRIVATV_SHOTWAIT");
        QTimer::singleShot(wait > 0 ? wait : 9000, w, [w, i, dir, next, steps] {
            const QString name = QStringLiteral("/%1").arg(i + 1, 2, 10, QLatin1Char('0'));
            w->grabWindow().save(dir + name + QStringLiteral(".png"));
            QFile f(dir + name + QStringLiteral(".txt"));
            if (f.open(QIODevice::WriteOnly))
                f.write((steps[i] + QLatin1Char('\n') + LayoutAudit::check(w, w->height() > w->width()).join(QLatin1Char('\n'))).toUtf8());
            (*next)(i + 1);
        });
    };
    QTimer::singleShot(6000, w, [next] { (*next)(0); });
}

int main(int argc, char *argv[])
{
    // Screenshots for checking layouts (no screen needed), e.g. a phone:
    //   QT_QPA_PLATFORM=offscreen PRIVATV_SHOTS='540x1170;section:search;open:movie:tt0099785'
    //   PRIVATV_SHOTDIR=/tmp/shots privatv
    // Each step is handed to Main.qml's devStep(), then the window is saved
    // as NN.png, with what looks wrong in it as NN.txt; the app quits after the last one. Drawn in software.
    const QString shots = qEnvironmentVariable("PRIVATV_SHOTS");
    Memory::setup();
#ifdef Q_OS_UNIX
    ::umask(077);       // what the app writes (sessions, keys) is only its own to read
#endif
    // mpv draws through OpenGL inside the Qt Quick scene.
    QQuickWindow::setGraphicsApi(shots.isEmpty() ? QSGRendererInterface::OpenGL : QSGRendererInterface::Software);
    Diagnostics::install();

    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("PrivaTV")); // keeps the data folders of existing installs
    app.setApplicationDisplayName(QStringLiteral("JIMMY"));
    app.setApplicationVersion(QStringLiteral(PRIVATV_VERSION));
    Diagnostics::watchForFreezes();
    Diagnostics::watchForCrashes();

    // libmpv needs C number formatting (decimal point, not comma).
    std::setlocale(LC_NUMERIC, "C");
    Platform::init();
    Paths::closeToOthers();

#ifdef Q_OS_ANDROID
    // Phones and tablets are used by touch: taps stay.
    const bool hideMouse = false;
#else
    const bool hideMouse = qEnvironmentVariableIntValue("PRIVATV_MOUSE") != 1;
#endif
    if (hideMouse) {
        QGuiApplication::setOverrideCursor(QCursor(Qt::BlankCursor));
        app.installEventFilter(new NoMouse(&app));
    }

    QCommandLineParser cli;
    cli.addHelpOption();
    cli.addVersionOption();
    QCommandLineOption windowed(QStringLiteral("windowed"), QStringLiteral("Run in a 1280x720 window (for testing on a PC)."));
    cli.addOption(windowed);
    cli.process(app);

    // Automatic cleanup: when the disk holding the cache is nearly full,
    // throw away the image and HTTP caches (they refill on their own).
    {
        const QStorageInfo disk(Paths::cacheDir());
        if (disk.isValid() && disk.bytesAvailable() < 800LL * 1024 * 1024) {
            for (const char *sub : {"/images", "/http"})
                QDir(Paths::cacheDir() + QLatin1String(sub)).removeRecursively();
            qInfo("Low disk space: image and HTTP caches cleared");
        }
    }

    // One network manager for add-ons, TMDB and playlists, with a disk
    // cache so catalogs open instantly the second time.
    auto *nam = new Net(&app);
    auto *apiCache = new QNetworkDiskCache(nam);
    apiCache->setCacheDirectory(Paths::cacheDir() + QStringLiteral("/http"));
    apiCache->setMaximumCacheSize(50 * 1024 * 1024);
    nam->setCache(apiCache);

    app.setWindowIcon(QIcon(QStringLiteral(":/PrivaTV/assets/jimmy-logo.png")));
    // The signed-in account's folder (or the guest's) before anything reads it.
    Accounts::selectProfileAtStartup();
    auto *settings = new Settings(&app);
    auto *i18n = new I18n(&app);
    i18n->setLanguage(settings->value("language").toString());
    // Dates and day names (TV guide) in the interface language.
    QLocale::setDefault(QLocale(settings->value("language").toString()));
    QObject::connect(settings, &Settings::valueChanged, i18n, [i18n](const QString &key, const QVariant &v) {
        if (key == QLatin1String("language")) {
            i18n->setLanguage(v.toString());
            QLocale::setDefault(QLocale(v.toString()));
        }
    });

    auto *tmdb = new Tmdb(settings, nam, &app);
    auto *addons = new AddonManager(settings, tmdb, nam, &app);
    auto *iptv = new Iptv(settings, nam, &app);
    auto *library = new Library(&app);
    auto *accounts = new Accounts(settings, library, addons, nam, &app);
    auto *torrents = new TorrentEngine(settings, &app);
    auto *dlna = new Dlna(&app);
    auto *remote = new RemoteServer(settings, addons, iptv, torrents, dlna, &app);
    auto *ai = new AiAssistant(settings, addons, i18n, nam, &app);
    remote->setAi(ai);
    tmdb->translator()->setAi([ai](const QStringList &texts, const QString &lang, std::function<void(QStringList)> done) {
        return ai->translate(texts, lang, std::move(done));
    });
    auto *share = new AddonShare(settings, addons, library, nam, &app);
    remote->setShare(share);
    remote->setLibrary(library);
    auto *sources = new SourceStats(&app);
    remote->setSources(sources);

    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Settings", settings);
    auto *swipeBack = new SwipeBack(&app);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "SwipeBack", swipeBack);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "I18n", i18n);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Addons", addons);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Iptv", iptv);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Library", library);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Alerts", new Alerts(addons, library, settings, &app));
    auto *arcade = new Arcade(settings, accounts, nam, &app);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Arcade", arcade);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Accounts", accounts);
    auto *social = new Social(settings, accounts, nam, &app);
    social->setShare(share);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Social", social);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Remote", remote);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Tmdb", tmdb);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Torrents", torrents);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Dlna", dlna);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "SourceStats", sources);
    auto *system = new SystemControl(&app);
    // Asking the device what it decodes takes a moment: before "Ver", and not
    // where the screen would wait for it.
    QTimer::singleShot(3000, &app, [] { QThreadPool::globalInstance()->start([] { SystemControl::video(); }); });
    QObject::connect(system, &SystemControl::temperatureChanged, torrents, [system, torrents] { torrents->setHot(system->hot()); });
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "System", system);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Updater", new Updater(settings, &app));
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Ai", ai);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "SubSync", new SubSync(&app));
    auto *navSound = new NavSound(settings, &app);
    app.installEventFilter(navSound);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "NavSound", navSound);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Playback", Playback::instance());
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Share", share);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "WebTrailer", new WebTrailer(&app));
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "TrailerFinder", new TrailerFinder(&app));
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "TvHome", new TvHome(&app));
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Diag", new Diagnostics(&app));
    qmlRegisterType<MpvObject>("PrivaTV.Core", 1, 0, "MpvObject");
    qmlRegisterType<Ink>("PrivaTV.Core", 1, 0, "Ink");
    qmlRegisterType<Corners>("PrivaTV.Core", 1, 0, "Corners");

    QQmlApplicationEngine engine;
    auto *memory = new Memory(&engine, &app);
    QObject::connect(memory, &Memory::shrink, addons, &AddonManager::shrink);
    qmlRegisterSingletonInstance("PrivaTV.Core", 1, 0, "Memory", memory);
    Background::setup();
    engine.setNetworkAccessManagerFactory(new CachedNamFactory);
    i18n->setEngine(&engine);
    settings->setEngine(&engine);
    library->setEngine(&engine);
    addons->setEngine(&engine);
    tmdb->setEngine(&engine);
    ai->setEngine(&engine);
    accounts->setEngine(&engine);
    arcade->setEngine(&engine);
    social->setEngine(&engine);
    share->setEngine(&engine);
    remote->setAccounts(accounts);
    engine.rootContext()->setContextProperty(QStringLiteral("startWindowed"), cli.isSet(windowed));
    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app,
                     [] { QCoreApplication::exit(1); }, Qt::QueuedConnection);
    engine.addImportPath(QStringLiteral("qrc:/"));
    engine.addImageProvider(QStringLiteral("qr"), new QrImageProvider);
    engine.addImageProvider(QStringLiteral("art"), new GameArt);
    engine.rootContext()->setContextProperty(QStringLiteral("devShots"), !shots.isEmpty());
    engine.load(QUrl(QStringLiteral("qrc:/PrivaTV/qml/Main.qml")));
    for (QObject *o : engine.rootObjects())
        if (auto *w = qobject_cast<QQuickWindow *>(o))
            w->installEventFilter(swipeBack), StallWatch::watchDrawing(w);
#ifndef Q_OS_ANDROID
    // On the box, as a user of its own (deploy/run.sh, which looks for the
    // name JIMMY-OWN-USER in here): if that keeps it from drawing, it ends,
    // and is opened as root. Not from Qt's own clock, which may be what waits.
    if (qEnvironmentVariableIsSet("PRIVATV_OWN_USER")) {
        qInfo("JIMMY-OWN-USER: uid %d", int(::getuid()));
        static std::atomic<bool> drew{false};
        for (QObject *o : engine.rootObjects())
            if (auto *w = qobject_cast<QQuickWindow *>(o))
                QObject::connect(w, &QQuickWindow::frameSwapped, w, [] { drew = true; }, Qt::DirectConnection);
        std::thread([] {
            std::this_thread::sleep_for(std::chrono::seconds(90));
            if (!drew) {
                std::fputs("a app não desenhou nada\n", stderr);
                ::_exit(70);
            }
        }).detach();
    }
#endif
    if (!shots.isEmpty())
        runShots(engine, shots, qEnvironmentVariable("PRIVATV_SHOTDIR", QStringLiteral("/tmp/shots")));

    addons->refreshManifests();
    iptv->reload();

    const auto turn = [] { Platform::playing(Playback::isActive() || Playback::isSideways()); };
    QObject::connect(Playback::instance(), &Playback::sidewaysChanged, &app, turn);
    turn();     // a phone's menus are upright from the start
    if (QScreen *s = app.primaryScreen())
        QObject::connect(s, &QScreen::geometryChanged, &app, turn);     // a folding phone opened or closed
    QObject::connect(Playback::instance(), &Playback::activeChanged, &app, [] {
        Platform::playing(Playback::isActive() || Playback::isSideways());
    });

    return app.exec();
}
