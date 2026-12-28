#pragma once
#include <QHash>
#include <QJSValue>
#include <QObject>
#include <QVariantMap>
#include <functional>
#include <memory>

class AddonManager;
class I18n;
class LocalJimmy;
class QNetworkAccessManager;
class Settings;
class QJSEngine;

// "What do you feel like watching?", or any other question. Sends what was
// typed or said to an AI (DeepSeek, Gemini, Groq or any service that speaks
// the OpenAI chat API), gets back an answer and a list of real titles, and
// finds each one in the installed add-ons, so the list has posters and plays.
//
// It always answers: a model that is gone or busy gives way to the next one
// of the same service, and with no service, no key or no answer it is Jimmy
// himself who does (LocalJimmy).
class AiAssistant : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool enabled READ enabled NOTIFY enabledChanged)
public:
    AiAssistant(Settings *settings, AddonManager *addons, I18n *i18n, QNetworkAccessManager *nam,
                QObject *parent = nullptr);
    void setEngine(QJSEngine *engine) { m_engine = engine; }

    bool enabled() const;

    // Calls back with {ok, title, answer, items: [meta previews + "why"],
    // note: what to know about the answer, guess: it was not understood}.
    Q_INVOKABLE void suggest(const QString &request, const QJSValue &callback);
    // byItself: only the Jimmy inside the app, never the person's AI service.
    void suggest(const QString &request, std::function<void(QVariantMap)> done, bool byItself = false);

    // English synopses into `lang` ("pt-PT"), all in one question. False
    // when there is no AI to ask; done with none when it could not.
    bool translate(const QStringList &texts, const QString &lang, std::function<void(QStringList)> done);

    // Providers for the settings: [{value, label, needsKey, model, keyUrl}].
    Q_INVOKABLE QVariantList providers() const;

signals:
    void enabledChanged();

private:
    struct Provider {
        QString id, label, url;
        QStringList models;         // the first that answers is used
        QString keyUrl;
        bool needsKey;
    };
    // One question on its way through the models.
    struct Job;
    static QList<Provider> all();
    Provider current() const;
    static bool safe(const Provider &p);
    void first(const std::shared_ptr<Job> &j);
    void next(const std::shared_ptr<Job> &j);
    void post(const std::shared_ptr<Job> &j, const QString &model, bool simple);
    void discover(const std::shared_ptr<Job> &j);
    void fallBack(const std::shared_ptr<Job> &j, const char *why);
    void understood(const std::shared_ptr<Job> &j, const QString &text);
    void resolve(const QString &title, const QVariantList &wanted, std::function<void(QVariantMap)> done);

    Settings *m_settings;
    AddonManager *m_addons;
    QNetworkAccessManager *m_nam;
    QJSEngine *m_engine = nullptr;
    I18n *m_i18n;
    LocalJimmy *m_local;
    QHash<QString, QString> m_works;            // service -> the model that answered
    struct Answer { QVariantMap result; qint64 at = 0; };
    QHash<QString, Answer> m_answers;           // asked again soon: the same
};
