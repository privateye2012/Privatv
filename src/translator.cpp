#include "translator.h"
#include "paths.h"

#include <QCryptographicHash>
#include <QDateTime>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QRegularExpression>
#include <QMutex>
#include <QThreadPool>
#include <QSet>
#include <QUrlQuery>

#ifdef Q_OS_ANDROID
#include <QJniEnvironment>
#include <QJniObject>
#include <QtCore/qcoreapplication_platform.h>

static const char *kClass = "pt/jimmy/tv/JimmyTranslate";
static Translator *g_translator = nullptr;

struct TranslatorJni {
    // On a thread of Android's.
    static void done(JNIEnv *, jclass, jlong id, jstring text)
    {
        const QString t = text ? QJniObject(text).toString() : QString();
        if (!g_translator)
            return;
        QMetaObject::invokeMethod(g_translator, [id, t] {
            Translator *self = g_translator;
            const Translator::Item item = self->m_onDevice.take(quint64(id));
            // (Kept even if whoever asked has stopped waiting.)
            if (!item.key.isEmpty())
                self->finish(item, Translator::good(t, item) ? t : QString());
        }, Qt::QueuedConnection);
    }
};
#endif

static constexpr int kLettersADay = 4800;   // MyMemory gives 5000
static constexpr int kPart = 440;           // bytes in one question (it takes 500)
static constexpr int kKept = 3000;          // translations on the disk

static qint64 now() { return QDateTime::currentSecsSinceEpoch(); }

Translator::Translator(QNetworkAccessManager *nam, QObject *parent) : QObject(parent), m_nam(nam)
{
    // What is asked for together (a season) goes to the AI together.
    m_soon.setSingleShot(true);
    m_soon.setInterval(40);
    connect(&m_soon, &QTimer::timeout, this, &Translator::askAi);
    m_saveTimer.setSingleShot(true);
    m_saveTimer.setInterval(3000);
    connect(&m_saveTimer, &QTimer::timeout, this, &Translator::save);
    load();
#ifdef Q_OS_ANDROID
    g_translator = this;
    static const JNINativeMethod methods[] = {
        {"done", "(JLjava/lang/String;)V", reinterpret_cast<void *>(TranslatorJni::done)}};
    QJniEnvironment env;
    env.registerNativeMethods(kClass, methods, 1);
#endif
}

bool Translator::english(const QString &text)
{
    static const QSet<QString> en{
        "the", "and", "of", "with", "his", "her", "their", "is", "to", "who", "when", "after", "from", "for", "an",
        "they", "he", "she", "in", "on", "at", "by", "it", "its", "are", "has", "have", "was", "were", "be", "but",
        "into", "him", "them", "that", "this", "out", "about", "gets", "takes", "must", "up", "been", "will", "while", "through"};
    static const QSet<QString> other{
        "de", "que", "o", "do", "da", "dos", "das", "um", "uma", "para", "com", "por", "nao", "não", "se", "os", "ao", "em",
        "na", "e", "é", "la", "el", "los", "las", "y", "en", "un", "una", "su", "con", "del", "le", "les", "des",
        "du", "et", "est", "dans", "pour", "une", "sur", "il", "elle", "qui", "di", "che", "per", "della", "der",
        "die", "das", "und", "ein", "eine", "mit", "den", "não", "seu", "sua", "como", "mais", "à", "às", "no"};
    static const QRegularExpression notWord(QStringLiteral("[^\\p{L}]+"));
    int yes = 0, no = 0, words = 0;
    for (const QString &w : text.toLower().split(notWord, Qt::SkipEmptyParts)) {
        ++words;
        yes += en.contains(w);
        no += other.contains(w);
    }
    return yes > no && yes * 12 >= words;
}

QString Translator::keyOf(const QString &text, const QString &lang)
{
    return lang + QLatin1Char('|')
           + QString::fromLatin1(QCryptographicHash::hash(text.simplified().toUtf8(), QCryptographicHash::Sha1).toHex().left(20));
}

QString Translator::known(const QString &text, const QString &lang) const
{
    return m_known.value(keyOf(text, lang));
}

void Translator::translate(const QString &text, const QString &lang, std::function<void(QString)> done, bool extra)
{
    const QString t = text.simplified();
    const QString key = keyOf(t, lang);
    const auto it = m_known.constFind(key);
    if (t.isEmpty() || it != m_known.constEnd() || now() - m_failed.value(key) < 600)
        return done(t.isEmpty() || it == m_known.constEnd() ? QString() : *it);
    auto &waiting = m_waiting[key];
    waiting.append(std::move(done));
    if (waiting.size() > 1)
        return;
    m_new.append(Item{key, t, lang, extra, {}, {}});
    m_soon.start();
}

void Translator::askAi()
{
    while (!m_new.isEmpty()) {
        QList<Item> some;
        QStringList texts;
        const QString lang = m_new.first().lang;
        for (int i = 0; i < m_new.size() && some.size() < 12;) {
            if (m_new[i].lang == lang) {
                texts << m_new[i].text;
                some << m_new.takeAt(i);
            } else {
                ++i;
            }
        }
        const auto got = [this, some](const QStringList &made) {
            for (int i = 0; i < some.size(); ++i) {
                const QString t = made.value(i).simplified();
                if (made.size() == some.size() && good(t, some[i]))
                    finish(some[i], t);
                else
                    queue(some[i]);
            }
            pump();
        };
        if (!m_ai || !m_ai(texts, lang, got))
            got({});
    }
}

void Translator::queue(const Item &item)
{
    Item it = item;
    // Whole sentences, as many as fit in each question.
    static const QRegularExpression sentence(QStringLiteral("(?<=[.!?…])\\s+"));
    for (QString s : it.text.split(sentence, Qt::SkipEmptyParts)) {
        while (s.toUtf8().size() > kPart) {         // one endless sentence
            int cut = s.lastIndexOf(QLatin1Char(' '), kPart / 2);
            if (cut < 1)
                cut = kPart / 2;
            it.parts << s.left(cut);
            s = s.mid(cut).trimmed();
        }
        if (!it.parts.isEmpty() && (it.parts.last() + QLatin1Char(' ') + s).toUtf8().size() <= kPart)
            it.parts.last() += QLatin1Char(' ') + s;
        else
            it.parts << s;
    }
    m_queue.append(it);
}

void Translator::pump()
{
    while (m_busy < 3 && !m_queue.isEmpty())
        askWeb(m_queue.takeFirst());
}

void Translator::askWeb(Item item)
{
    const qint64 day = now() / 86400;
    if (day != m_day) {
        m_day = day;
        m_letters = 0;
        m_saveTimer.start();
    }
    int need = 0;
    for (const QString &p : std::as_const(item.parts))
        need += int(p.size());
    if (item.parts.isEmpty() || now() < m_noWebUntil || m_letters + need > (item.extra ? kLettersADay / 2 : kLettersADay))
        return askDevice(item);
    const QString part = item.parts.takeFirst();
    m_letters += int(part.size());
    const QString test = qEnvironmentVariable("PRIVATV_WIKI_TEST");
    QUrl url(test.isEmpty() ? QStringLiteral("https://api.mymemory.translated.net/get") : test + QStringLiteral("/mymemory/get"));
    // (Encoded here: QUrlQuery leaves a "+" as it is, which would arrive as a space.)
    url.setQuery("q=" + QString::fromLatin1(QUrl::toPercentEncoding(part)) + "&langpair=en%7C" + item.lang, QUrl::StrictMode);
    QNetworkRequest req(url);
    req.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("JIMMY/1.0 (media centre)"));
    req.setTransferTimeout(8000);
    ++m_busy;
    QNetworkReply *r = m_nam->get(req);
    connect(r, &QNetworkReply::finished, this, [this, r, item]() mutable {
        r->deleteLater();
        --m_busy;
        const int http = r->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QJsonObject o = QJsonDocument::fromJson(r->readAll()).object();
        QString t = o["responseData"].toObject()["translatedText"].toString();
        const bool spent = http == 429 || o["quotaFinished"].toBool() || o["responseStatus"].toVariant().toInt() == 429
                           || t.startsWith(QLatin1String("MYMEMORY WARNING"));
        if (spent)
            m_noWebUntil = now() + 3 * 3600;
        if (spent || t.isEmpty() || o["responseStatus"].toVariant().toInt() != 200) {
            askDevice(item);
        } else {
            // (Now and then it answers as if for a web page.)
            t.replace(QLatin1String("&quot;"), QLatin1String("\"")).replace(QLatin1String("&#39;"), QLatin1String("'"))
             .replace(QLatin1String("&#10;"), QLatin1String(" ")).replace(QLatin1String("&amp;"), QLatin1String("&"));
            item.made += (item.made.isEmpty() ? QString() : QStringLiteral(" ")) + t.simplified();
            if (!item.parts.isEmpty())
                m_queue.prepend(item);
            else if (good(item.made, item))
                finish(item, item.made);
            else
                askDevice(item);
        }
        pump();
    });
}

void Translator::askDevice(const Item &item)
{
#ifdef Q_OS_ANDROID
    const quint64 id = m_nextId++;
    m_onDevice.insert(id, item);
    QJniObject::callStaticMethod<void>(kClass, "translate", "(JLjava/lang/String;Ljava/lang/String;)V", jlong(id),
                                       QJniObject::fromString(item.text).object<jstring>(),
                                       QJniObject::fromString(item.lang.section(QLatin1Char('-'), 0, 0)).object<jstring>());
    // Fetching the language the first time may take long, or never end.
    QTimer::singleShot(120000, this, [this, id] {
        if (const auto it = m_onDevice.constFind(id); it != m_onDevice.constEnd())
            finish(*it, QString());
    });
#else
    finish(item, QString());
#endif
}

// Not the same text again, nor a stray phrase from someone's memory.
bool Translator::good(const QString &t, const Item &item)
{
    const auto was = item.text.size(), is = t.size();
    return !t.isEmpty() && is * 5 > was * 2 && is < was * 5 / 2 + 40 && !english(t);
}

void Translator::finish(const Item &item, const QString &translation)
{
    if (translation.isEmpty()) {
        m_failed.insert(item.key, now());
    } else {
        m_known.insert(item.key, translation);
        m_saveTimer.start();
    }
    for (const auto &done : m_waiting.take(item.key))
        done(translation);
}

void Translator::load()
{
    QFile f(Paths::cacheDir() + QStringLiteral("/translations.json"));
    if (!f.open(QIODevice::ReadOnly))
        return;
    const QJsonObject root = QJsonDocument::fromJson(f.readAll()).object();
    m_day = qint64(root["day"].toDouble());
    m_letters = root["letters"].toInt();
    const QJsonObject texts = root["texts"].toObject();
    if (texts.size() > kKept)           // started afresh now and then
        return;
    for (auto it = texts.begin(); it != texts.end(); ++it)
        m_known.insert(it.key(), it.value().toString());
}

void Translator::save()
{
    QThreadPool::globalInstance()->start([known = m_known, day = m_day, letters = m_letters] {
        static QMutex one;
        QMutexLocker l(&one);
        QJsonObject texts;
        for (auto it = known.cbegin(); it != known.cend(); ++it)
            texts.insert(it.key(), it.value());
        Paths::write(Paths::cacheDir() + QStringLiteral("/translations.json"),
                     QJsonDocument(QJsonObject{{"day", double(day)}, {"letters", letters}, {"texts", texts}}).toJson(QJsonDocument::Compact));
    });
}
