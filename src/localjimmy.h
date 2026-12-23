#pragma once
#include <QObject>
#include <QRegularExpression>
#include <QVariantMap>
#include <functional>
#include <memory>

class AddonManager;
class I18n;
class Tmdb;

// Jimmy without any AI service: he reads the request himself, on the device,
// and always has something to say. In this order: small talk, sums and the
// time; how to do something in the app; facts about a title ("quem realizou o
// Titanic"); titles like another one; what an actor or director made; subjects
// (dogs, pirates, Christmas...), categories, moods, years and countries;
// any other question, from Wikipedia; and when nothing fits, what people are
// watching most, saying so. Used by the TV, the phone page and the phone app,
// also when the chosen AI service does not answer.
class LocalJimmy : public QObject
{
    Q_OBJECT
public:
    LocalJimmy(AddonManager *addons, I18n *i18n, QObject *parent = nullptr);

    // Calls back once, always: {ok, title, answer, items: [meta previews],
    // note, guess: true when it was not understood}.
    void ask(const QString &question, std::function<void(QVariantMap)> done);

    // Lower case, no accents, anything but letters and digits as a space:
    // letter by letter, so positions match the original's.
    static QString fold(const QString &s);

private:
    struct Job;
    using Ptr = std::shared_ptr<Job>;
    struct Want;
    using Items = std::function<void(QVariantList)>;

    void run(const Ptr &j);
    bool chat(const Ptr &j);
    bool help(const Ptr &j);
    bool facts(const Ptr &j);
    bool like(const Ptr &j);
    bool person(const Ptr &j);
    bool subject(const Ptr &j);
    bool category(const Ptr &j);
    bool question(const Ptr &j);
    void named(const Ptr &j, std::function<void()> otherwise);
    void keywords(const Ptr &j);
    void popular(const Ptr &j);

    static Want understand(const QString &text);
    QString describe(const Want &w) const;
    void finish(const Ptr &j, const QString &title, const QString &answer, const QVariantList &items = {},
                bool guess = false);
    // The title someone means, with its details; {} when there is none.
    // `rather`: the type that fits the question better, when both exist.
    void findTitle(const QStringList &names, const QString &type, const QString &rather, std::function<void(QVariantMap)> done);
    void similar(const QVariantMap &meta, Items done);
    void aboutTitle(const Ptr &j, const QVariantMap &meta, const QString &field);
    QString fact(const QVariantMap &meta, const QString &field) const;
    // Pages of the catalogs that fit, filtered.
    void collect(const Want &w, int pages, std::function<bool(const QVariantMap &)> keep, Items done);
    // Titles from Wikidata (by person or country), the best known first.
    void fromWikidata(const QString &values, const QString &where, const Want &w, Items done);
    void wikipedia(const QString &words, std::function<void(QString name, QString text)> done);
    QString t(const char *key) const;
    QString day(const QString &iso) const;

    AddonManager *m_addons;
    I18n *m_i18n;
    Tmdb *m_tmdb;
};
