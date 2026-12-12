#pragma once
#include <QObject>
#include <QSettings>
#include <QVariantMap>

// All user preferences in one map. QML binds to Settings.values.<key>
// and changes them with Settings.set(key, value).
class Settings : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantMap values READ values NOTIFY changed)

public:
    explicit Settings(QObject *parent = nullptr);

    QVariantMap values() const { return m_values; }
    QVariant value(const QString &key) const { return m_values.value(key); }

    Q_INVOKABLE void set(const QString &key, const QVariant &value);
    Q_INVOKABLE void resetToDefaults();
    static QVariantMap defaults();

    // ALSA outputs found on this machine, as [{value, label}].
    Q_INVOKABLE QVariantList audioDevices() const;

signals:
    void changed();
    void valueChanged(const QString &key, const QVariant &value);

private:
    QSettings m_store;
    QVariantMap m_values;
};
