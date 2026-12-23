#pragma once
#include <QHash>
#include <QObject>
#include <QStringList>
#include <QTimer>
#include <functional>

class QNetworkAccessManager;

// Synopses that nobody has in the chosen language: the add-ons' English
// ones, translated. In this order, whoever can:
//  - the AI set up in the settings, if any (a whole season in one question);
//  - MyMemory, a free translation service (so many letters a day);
//  - on Android, the phone's or the TV's own translator, without internet
//    after it has fetched the language once.
// Only the synopsis itself is sent. Each one is translated once and kept.
class Translator : public QObject
{
    Q_OBJECT
public:
    explicit Translator(QNetworkAccessManager *nam, QObject *parent = nullptr);

    // (texts, language, done): false when there is no AI to ask; done with
    // as many texts, or none if it could not.
    using Ai = std::function<bool(const QStringList &, const QString &, std::function<void(QStringList)>)>;
    void setAi(Ai ai) { m_ai = std::move(ai); }

    // In English, as far as its little words tell.
    static bool english(const QString &text);
    // The translation, if it has been made already.
    QString known(const QString &text, const QString &lang) const;
    // `done` gets the translation of an English text, or "" when nobody
    // could. `extra`: only nice to have (a title one is just passing by);
    // half of the day's letters are kept for the others.
    void translate(const QString &text, const QString &lang, std::function<void(QString)> done, bool extra = false);

private:
    struct Item {
        QString key, text, lang;
        bool extra = false;
        QStringList parts;      // still to ask MyMemory for
        QString made;
    };
    static QString keyOf(const QString &text, const QString &lang);
    void askAi();
    void queue(const Item &item);
    void pump();
    void askWeb(Item item);
    void askDevice(const Item &item);
    void finish(const Item &item, const QString &translation);
    static bool good(const QString &translation, const Item &item);
    void load();
    void save();

    QNetworkAccessManager *m_nam;
    Ai m_ai;
    QHash<QString, QString> m_known;
    QHash<QString, QList<std::function<void(QString)>>> m_waiting;
    QHash<QString, qint64> m_failed;        // when; not asked again at once
    QList<Item> m_new, m_queue;
    int m_busy = 0;
    qint64 m_day = 0, m_noWebUntil = 0;
    int m_letters = 0;                      // sent to MyMemory today
    QTimer m_soon, m_saveTimer;
    quint64 m_nextId = 1;
    QHash<quint64, Item> m_onDevice;
    friend struct TranslatorJni;
};
