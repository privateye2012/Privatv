#include "settings.h"
#include "paths.h"

#include <QFile>
#include <QRandomGenerator>
#include <QRegularExpression>

Settings::Settings(QObject *parent)
    : QObject(parent)
    , m_store(Paths::profileDir() + QStringLiteral("/settings.ini"), QSettings::IniFormat)
{
    const QVariantMap d = defaults();
    for (auto it = d.begin(); it != d.end(); ++it) {
        // INI files store everything as text: convert back to the default's
        // type, otherwise "false" would be a truthy string in QML.
        QVariant v = m_store.value(it.key(), it.value());
        if (v.metaType() != it.value().metaType()) {
            if (it.value().metaType().id() == QMetaType::QStringList)
                v = v.toStringList();
            else if (!v.convert(it.value().metaType()))
                v = it.value();
        }
        m_values.insert(it.key(), v);
    }
    // Installs made before the preset existed: add the Portuguese channels
    // once, unless the user already has lists of their own.
    if (!m_store.value("tvPreset").toBool()) {
        if (m_values.value("m3uUrls").toStringList().join(QString()).trimmed().isEmpty())
            set("m3uUrls", QStringList{QString::fromLatin1(kPtChannels)});
        if (m_values.value("epgUrl").toString().trimmed().isEmpty())
            set("epgUrl", QString::fromLatin1(kPtGuide));
        m_store.setValue("tvPreset", true);
        m_store.sync();
    }
    if (m_values.value("subLang").toString() == QLatin1String("por,pt,pob,pb"))
        set("subLang", QStringLiteral("por,pt,pt-PT,pob,pb"));
    // A PIN so that only people who can see the TV can use the phone remote.
    if (m_values.value("remotePin").toString().isEmpty())
        set("remotePin", QString::number(QRandomGenerator::global()->bounded(1000, 10000)));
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
        {"lowPower", true},             // lighter decoding/rendering for weak boxes
        {"subScale", 1.0},
        {"subColor", "#FFFFFF"},
        {"audioLang", "por,pt,eng,en"},
        {"subLang", "por,pt,pt-PT,pob,pb"},  // Portugal first, Brazil only as fallback
        {"autoSubs", true},
        {"cacheSecs", 30},
        {"audioDevice", "auto"},
        {"seekStep", 10},
        // TV
        {"m3uUrls", QStringList{QString::fromLatin1(kPtChannels)}},
        {"epgUrl", QString::fromLatin1(kPtGuide)},
        // Metadata / streaming
        {"tmdbKey", ""},
        // AI assistant ("what do you feel like watching?")
        {"aiProvider", "free"},
        {"aiKey", ""},
        {"aiModel", ""},
        {"aiUrl", ""},
        {"streamingServer", "http://127.0.0.1:11470"},
        // Interface
        {"animations", true},
        // Phone remote
        {"remoteEnabled", true},
        {"remotePort", 8080},
        {"remotePin", ""},
    };
}

void Settings::set(const QString &key, const QVariant &value)
{
    if (m_values.value(key) == value)
        return;
    m_values.insert(key, value);
    m_store.setValue(key, value);
    m_store.sync();
    emit valueChanged(key, value);
    emit changed();
}

void Settings::resetToDefaults()
{
    const QVariantMap d = defaults();
    for (auto it = d.begin(); it != d.end(); ++it) {
        // Keep what the user typed in (keys, lists, server) and the PIN.
        if (it.key() == "tmdbKey" || it.key() == "aiKey" || it.key() == "aiUrl" || it.key() == "m3uUrls" || it.key() == "epgUrl" || it.key() == "remotePin")
            continue;
        set(it.key(), it.value());
    }
}
