#pragma once
#include <QJSValue>
#include <QObject>
#include <QVariantMap>
#include <functional>

class AddonManager;
class QNetworkAccessManager;
class Settings;
class QJSEngine;

// "What do you feel like watching?" Sends what the user typed or said to an
// AI (DeepSeek, Gemini, Groq, a free keyless service or any service that
// speaks the OpenAI chat API), gets back a list of real titles and finds
// each one in the installed add-ons, so the list has posters and plays.
class AiAssistant : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool enabled READ enabled NOTIFY enabledChanged)
public:
    AiAssistant(Settings *settings, AddonManager *addons, QNetworkAccessManager *nam,
                QObject *parent = nullptr);
    void setEngine(QJSEngine *engine) { m_engine = engine; }

    bool enabled() const;

    // Calls back with {ok, error, title, items: [meta previews + "why"]}.
    // error: "off", "key", "network", "answer", "none".
    Q_INVOKABLE void suggest(const QString &request, const QJSValue &callback);
    void suggest(const QString &request, std::function<void(QVariantMap)> done);

    // Providers for the settings: [{value, label, needsKey, model, keyUrl}].
    Q_INVOKABLE QVariantList providers() const;

signals:
    void enabledChanged();

private:
    struct Provider {
        QString id, label, url, model, keyUrl;
        bool needsKey;
    };
    static QList<Provider> all();
    Provider current() const;
    void resolve(const QString &title, const QVariantList &wanted, std::function<void(QVariantMap)> done);

    Settings *m_settings;
    AddonManager *m_addons;
    QNetworkAccessManager *m_nam;
    QJSEngine *m_engine = nullptr;
};
