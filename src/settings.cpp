#include "settings.h"
#include "paths.h"

#include <QFile>
#include <QJSValue>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QSet>

bool Settings::isDeviceKey(const QString &key)
{
    static const QSet<QString> device{"uiScale", "hwdec", "lowPower", "cacheSecs", "audioDevice",
                                      "streamingServer", "remoteEnabled", "remotePort", "remotePin",
                                      "animations", "navSounds", "guestChosen", "passthrough",
                                      "heroTrailer", "friendSound", "filmPlace", "matchRate",
                                      "torrentsOn", "engineKey", "updateSeen"};
    return device.contains(key);
}

QVariant Settings::read(QSettings &store, const QString &key, const QVariant &def) const
{
    // INI files store everything as text: convert back to the default's
    // type, otherwise "false" would be a truthy string in QML.
    QVariant v = store.value(key, def);
    if (v.metaType() != def.metaType()) {
        if (def.metaType().id() == QMetaType::QStringList)
            v = v.toStringList();
        else if (!v.convert(def.metaType()))
            v = def;
    }
    return v;
}

Settings::Settings(QObject *parent)
    : QObject(parent)
    , m_device(Paths::dataDir() + QStringLiteral("/device.ini"), QSettings::IniFormat)
{
    // Before accounts, everything was in the guest profile: take this
    // box's own settings from there once.
    if (!m_device.value("migrated").toBool()) {
        QSettings old(Paths::profileDir(QStringLiteral("local")) + QStringLiteral("/settings.ini"), QSettings::IniFormat);
        const QVariantMap d = defaults();
        for (auto it = d.begin(); it != d.end(); ++it)
            if (isDeviceKey(it.key()) && old.contains(it.key()))
                m_device.setValue(it.key(), old.value(it.key()));
        m_device.setValue("migrated", true);
        m_device.sync();
    }
    const QVariantMap d = defaults();
    for (auto it = d.begin(); it != d.end(); ++it)
        if (isDeviceKey(it.key()))
            m_values.insert(it.key(), read(m_device, it.key(), it.value()));
    loadProfile();

    // A PIN so that only people who can see the TV can use the phone remote.
    if (m_values.value("remotePin").toString().isEmpty())
        set("remotePin", QString::number(QRandomGenerator::system()->bounded(100000, 1000000)));
    // What the torrent engine knows the app's own requests by.
    if (m_values.value("engineKey").toString().size() < 32) {
        QByteArray key(24, Qt::Uninitialized);
        QRandomGenerator::system()->generate(reinterpret_cast<quint32 *>(key.data()), reinterpret_cast<quint32 *>(key.data() + key.size()));
        set("engineKey", QString::fromLatin1(key.toHex()));
    }
}

void Settings::loadProfile()
{
    m_store = std::make_unique<QSettings>(Paths::profileDir() + QStringLiteral("/settings.ini"), QSettings::IniFormat);
    const QVariantMap d = defaults();
    for (auto it = d.begin(); it != d.end(); ++it)
        if (!isDeviceKey(it.key()))
            m_values.insert(it.key(), read(*m_store, it.key(), it.value()));
    // Older versions came with a list of channels and its guide. The app
    // brings none any more: that one goes, once (what the person put there
    // stays, and so does this one if they put it back).
    if (!m_store->value("ownListsOnly").toBool()) {
        QStringList lists = m_values.value("m3uUrls").toStringList();
        if (lists.removeAll(QLatin1String(kOldChannels)))
            set("m3uUrls", lists);
        if (m_values.value("epgUrl").toString().trimmed() == QLatin1String(kOldGuide))
            set("epgUrl", QString());
        m_store->setValue("ownListsOnly", true);
        m_store->sync();
    }
    if (m_values.value("subLang").toString() == QLatin1String("por,pt,pob,pb"))
        set("subLang", QStringLiteral("por,pt,pt-PT,pob,pb"));
}

void Settings::reloadProfile()
{
    const QVariantMap before = m_values;
    loadProfile();
    m_js.clear();
    for (auto it = m_values.begin(); it != m_values.end(); ++it)
        if (before.value(it.key()) != it.value())
            emit valueChanged(it.key(), it.value());
    emit changed();
}

QVariantMap Settings::profileValues() const
{
    QVariantMap out;
    for (auto it = m_values.begin(); it != m_values.end(); ++it)
        if (!isDeviceKey(it.key()))
            out.insert(it.key(), it.value());
    return out;
}

void Settings::applyProfileValues(const QVariantMap &values)
{
    const QVariantMap d = defaults();
    for (auto it = values.begin(); it != values.end(); ++it) {
        if (isDeviceKey(it.key()) || !d.contains(it.key()))
            continue;
        QVariant v = it.value();
        if (d.value(it.key()).metaType().id() == QMetaType::QStringList)
            v = v.toStringList();
        else
            v.convert(d.value(it.key()).metaType());
        set(it.key(), v);
    }
}

QVariantList Settings::audioDevices() const
{
    QVariantList out{QVariantMap{{"value", "auto"}, {"label", ""}}};
    // Lines look like: " 0 [sun50ih6hdmi   ]: sun50i-h6-hdmi - sun50i-h6-hdmi"
    QFile f(QStringLiteral("/proc/asound/cards"));
    if (!f.open(QIODevice::ReadOnly))
        return out;
    static const QRegularExpression re(QStringLiteral(R"(^\s*\d+\s+\[(\S+)\s*\]:\s*(.*)$)"));
    for (const QByteArray &line : f.readAll().split('\n')) {
        auto m = re.match(QString::fromUtf8(line));
        if (!m.hasMatch())
            continue;
        const QString id = m.captured(1);
        QString label = m.captured(2).section(QStringLiteral(" - "), -1).trimmed();
        out.append(QVariantMap{{"value", QStringLiteral("alsa/plughw:CARD=%1,DEV=0").arg(id)},
                               {"label", label.isEmpty() ? id : label}});
    }
    return out;
}

QVariantMap Settings::defaults()
{
    return {
        // General
        {"language", "pt-PT"},          // interface language
        {"contentLanguage", "pt-PT"},   // posters, titles and synopses (TMDB)
        {"uiScale", 1.0},
        // Player
        {"hwdec", "auto-safe"},         // mpv --hwdec
        {"filmPlace", "auto"},         // Android TV: "app" draws the film inside the app
        {"lowPower", true},             // lighter decoding/rendering for weak boxes
        {"subScale", 1.0},
        {"subColor", "#FFFFFF"},
        {"subUpright", true},
        {"subFont", "sans-serif"},
        {"subBold", false},
        {"subStyle", "outline"},        // outline or strong (thicker, with shadow)
        {"passthrough", false},         // Dolby/DTS straight to a soundbar
        {"subCommunity", true},
        {"subAutoSync", true},
        {"introAuto", false},
        {"autoNext", true},             // the next episode begins by itself
        {"stillAsk", 0},                // "still watching?" after this many episodes in a row (0 = never)
        {"matchRate", false},           // Android TV: the screen at the film's own rate (24, 25...)
        {"subPos", "low"},              // how high the subtitles are: low, mid, high
        {"subClean", false},            // without "[porta a bater]" and "JOÃO:"
        {"subForeign", false},          // by themselves only when the film speaks another language
        {"hideSpoilers", false},        // episodes not seen yet: blurred picture, no synopsis
        // Alerts: which kinds, and where they show.
        {"alertEpisodes", true},        // a new episode of a series you follow
        {"alertPopup", true},           // the card in the corner when one arrives
        {"alertBell", true},            // the bell on Início
        {"alertPhone", true},           // on the phone remote
        {"friendSound", true},          // a chime when a friend writes (never during a film)
        {"arcadeName", QString()},      // the name in the arcade ranking ("" = one made up)
        {"arcadeBests", QString()},     // JSON: best of each game this month
        {"tvFavorites", QStringList{}},   // live TV: favourite channels (names)
        {"tvLast", QString()},            // live TV: last channel watched
        {"voice", "off"},               // clearer voices: off, clear, night        // use subtitle fixes shared by others
        {"audioLang", "por,pt,eng,en"},
        {"subLang", "por,pt,pt-PT,pob,pb"},  // Portugal first, Brazil only as fallback
        {"subLang2", "eng,en"},         // when there is none in the main language
        {"autoSubs", true},
        {"cacheSecs", 30},
        {"audioDevice", "auto"},
        {"seekStep", 10},
        {"quality", "auto"},            // auto, 4K, 1080p, 720p, SD
        // TV
        {"m3uUrls", QStringList()},     // (the person's own: the app brings none)
        {"epgUrl", ""},
        // Metadata / streaming
        {"tmdbKey", ""},
        // AI assistant ("what do you feel like watching?")
        {"aiProvider", "free"},
        {"aiKey", ""},
        {"aiModel", ""},
        {"aiUrl", ""},
        {"streamingServer", "http://127.0.0.1:11470"},
        {"torrentsOn", false},          // only after being asked, and told what it means
        {"engineKey", ""},
        // Interface
        {"animations", true},
        {"navSounds", true},            // sounds when moving in the menus
        {"tvHome", true},               // JIMMY on Google TV's home screen
        {"gamesOn", true},              // the arcade, and the game while a film opens
        {"heroTrailer", true},          // Início: the trailer plays after a moment on a title
        {"wideCards", true},            // Início: wide pictures with the title's logo
        // Jimmy's game (while films load, and in the profile)
        {"gameBest", 0},
        {"gameLevel", 1},
        {"gamePlays", 0},     // games started
        {"gameBones", 0},     // bones caught, all games
        // Phone remote
        {"remoteEnabled", true},
        {"remotePort", 8080},
        {"remotePin", ""},
    };
}

void Settings::set(const QString &key, const QVariant &v)
{
    // A list from QML arrives as a JS value: store it as a plain list.
    QVariant value = v.metaType() == QMetaType::fromType<QJSValue>() ? v.value<QJSValue>().toVariant() : v;
    if (defaults().value(key).metaType().id() == QMetaType::QStringList)
        value = value.toStringList();
    if (m_values.value(key) == value)
        return;
    m_values.insert(key, value);
    m_js.clear();
    QSettings &store = storeFor(key);
    store.setValue(key, value);
    store.sync();
    emit valueChanged(key, value);
    emit changed();
}

void Settings::resetToDefaults()
{
    const QVariantMap d = defaults();
    for (auto it = d.begin(); it != d.end(); ++it) {
        // Keep what the user typed in (keys, lists, server) and the PIN.
        if (it.key() == "tmdbKey" || it.key() == "aiKey" || it.key() == "aiUrl" || it.key() == "m3uUrls" || it.key() == "epgUrl" || it.key() == "remotePin"
            || it.key() == "engineKey")
            continue;
        set(it.key(), it.value());
    }
}
