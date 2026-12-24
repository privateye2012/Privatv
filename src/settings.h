#pragma once
#include <QObject>
#include <QSettings>
#include <QVariantMap>
#include <memory>
#include "jscopy.h"

// All user preferences in one map. QML binds to Settings.values.<key>
// and changes them with Settings.set(key, value).
class Settings : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QJSValue values READ js NOTIFY changed)

public:
    explicit Settings(QObject *parent = nullptr);

    QVariantMap values() const { return m_values; }
    QJSValue js() const { return m_js.get([this] { return m_values; }); }
    void setEngine(QJSEngine *e) { m_js.setEngine(e); }
    QVariant value(const QString &key) const { return m_values.value(key); }

    Q_INVOKABLE void set(const QString &key, const QVariant &value);
    Q_INVOKABLE void resetToDefaults();
    static QVariantMap defaults();
    // Preset TV list: Portuguese channels from iptv-org (public links only).
    static constexpr const char *kPtChannels = "https://iptv-org.github.io/iptv/countries/pt.m3u";
    static constexpr const char *kPtGuide = "https://epgshare01.online/epgshare01/epg_ripper_PT1.xml.gz";

    // Keys that belong to this box (screen, decoding, remote...): kept in
    // the device file and never synced. Everything else follows the person.
    static bool isDeviceKey(const QString &key);
    // The person's preferences, as synced between devices.
    QVariantMap profileValues() const;
    void applyProfileValues(const QVariantMap &values);
    // Another profile became active (sign in / out): read its preferences.
    void reloadProfile();

    // ALSA outputs found on this machine, as [{value, label}].
    Q_INVOKABLE QVariantList audioDevices() const;

signals:
    void changed();
    void valueChanged(const QString &key, const QVariant &value);

private:
    QVariant read(QSettings &store, const QString &key, const QVariant &def) const;
    void loadProfile();
    QSettings &storeFor(const QString &key) { return isDeviceKey(key) ? m_device : *m_store; }

    QSettings m_device;
    std::unique_ptr<QSettings> m_store;
    QVariantMap m_values;
    JsCopy m_js;
};
