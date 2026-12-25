#pragma once
#include <QHash>
#include <QJSValue>
#include <QObject>
#include <QPointer>
#include <QVariantMap>
#include <functional>

class QProcess;

// Linux: where YouTube keeps a trailer's video, sound and subtitles, asked
// to yt-dlp. On a weak box that takes seconds (it is a whole Python program,
// and often a JavaScript one too), so it is asked as soon as it is known
// which trailer it will be, also for the title that comes next, and the
// answers are kept while they are good (some hours).
class TrailerFinder : public QObject
{
    Q_OBJECT

public:
    explicit TrailerFinder(QObject *parent = nullptr);
    ~TrailerFinder() override;
    // languages: the subtitles', best first, as YouTube names them
    // ("pt-PT,pt"); "" for none. Calls back with {video, audio, agent, sub,
    // lang} or null.
    Q_INVOKABLE void find(const QString &key, const QString &languages, const QJSValue &callback);
    // The one that comes next: quietly, and only when nothing else is being asked.
    Q_INVOKABLE void ahead(const QString &key, const QString &languages);
    // Nobody waits for it any more.
    Q_INVOKABLE void cancel();

    // yt-dlp's answer (-J), read. (For the tests too.)
    static QVariantMap read(const QByteArray &json, const QString &languages, qint64 *until);

private:
    struct Known { QVariantMap found; qint64 until = 0; };
    void ask(const QString &key, const QString &languages, bool quietly);
    void end();
    void answer(const QVariantMap &found);

    QHash<QString, Known> m_known;
    QPointer<QProcess> m_process;
    QString m_asking;           // what the process looks for (key|languages)
    QString m_wanted;           // and what the callback waits for
    QJSValue m_callback;
    QStringList m_later;        // [key, languages]: when this one is found
    int m_turn = 0;
};
