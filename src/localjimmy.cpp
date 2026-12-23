#include "localjimmy.h"
#include "addonmanager.h"
#include "i18n.h"
#include "tmdb.h"

#include <QDateTime>
#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QLocale>
#include <QRandomGenerator>
#include <QSet>
#include <QTime>
#include <QTimer>
#include <QUrl>
#include <QUrlQuery>
#include <algorithm>
#include <cmath>
#include <utility>

static const QString kCinemeta = QStringLiteral("https://v3-cinemeta.strem.io/manifest.json");

// ---------------------------------------------------------------- words
// Everything below is compared with folded text (see fold()).

namespace {

struct Rule {
    const char *value;
    QRegularExpression re;
};
QRegularExpression rx(const char *p) { return QRegularExpression(QString::fromUtf8(p)); }
bool has(const QRegularExpression &re, const QString &s) { return re.match(s).hasMatch(); }

const QList<Rule> &genreRules()
{
    static const QList<Rule> r{
        {"Animation", rx("\\banima(?!is|l)|desenhos|cartoon|dibujos|pixar|\\banime")},
        {"Comedy", rx("comedi|comedy|\\brir\\b|engracad|divertid|humor|gracios|drole|\\bfunny|laugh")},
        {"Family", rx("famil|infanti|crianca|miudos|\\bkids|ninos|enfant|\\bfilhos?\\b|\\bnetos?\\b|sobrinh")},
        {"Horror", rx("terror|horror|\\bmedo|assustador|\\bmiedo|\\bpeur|zombi|arrepiar|\\bscary")},
        {"Sci-Fi", rx("ficcao|sci ?fi|ciencia ficcion|science fiction|\\bespaco|extraterrest|\\baliens?\\b|futurist|\\brobos?\\b")},
        {"Romance", rx("romanc|romant|\\bamor|\\blove\\b|\\bamour|apaixon")},
        {"Thriller", rx("suspense|thriller|\\btensao")},
        {"Mystery", rx("misterio|mystery|detetive|detective|policia[li]")},
        {"Crime", rx("\\bcrim|\\bmafia|gangster|\\bassalto|\\bheist")},
        {"Action", rx("\\bac+ao\\b|\\baction|\\baccion|porrada|explos|tiros")},
        {"Adventure", rx("aventur|adventur")},
        {"Fantasy", rx("fantasia|fantasy|\\bmagia|dragoes|dragons|fantasti")},
        {"Documentary", rx("document")},
        {"War", rx("\\bguerra|\\bwar\\b|\\bguerre|militar")},
        {"History", rx("\\bhistoric|\\bde historia|\\bde epoca|\\bof history")},
        {"Western", rx("western|cowboy|faroeste|velho oeste")},
        {"Biography", rx("biogra|biopic|vida real|historia verdadeira|true story|factos reais|hechos reales")},
        {"Sport", rx("desport|futebol|\\bsports?\\b|deporte")},
        {"Drama", rx("\\bdrama")},
    };
    return r;
}

// How the person feels or who they are with, as categories.
const QList<Rule> &moodRules()
{
    static const QList<Rule> r{
        {"Family", rx("\\b(avos?|pais|mae|pai|sogr[ao]|abuel[oa]s?|parents|grand\\w+)\\b")},
        {"Drama", rx("\\btrist|chorar|\\bsad\\b|\\bcry|llorar|pleurer|emociona")},
        {"Romance", rx("namorad|\\bcasal|\\bdate\\b|encontro|a dois|pareja|\\bcouple")},
        {"Comedy", rx("animar|alegr|\\bfeliz|leve|relax|descontra|feel good|bem disposto|\\bhappy|amigos|friends|cansad|desanuviar")},
        {"Action", rx("adrenalin|empolgant|excit|pipoca|popcorn|energia")},
        {"Mystery", rx("\\bpensar|inteligent|reviravolta|\\btwist|surpreenda no fim|mind")},
        {"Documentary", rx("aprender|\\blearn|aprendre")},
    };
    return r;
}

struct Topic {
    QRegularExpression re;
    QStringList words;      // to look for in titles
    QStringList titles;     // well-known ones about it: they come first
};
// Subjects ("filme de cães"): a word in a title can mislead ("Wag the Dog"),
// so the best known ones are named. The first that fits wins.
const QList<Topic> &topics()
{
    static const QList<Topic> list{
        {rx("\\b(caes?|cao|caezinhos?|cachorr|perros?|chiens?|dogs?|puppy|puppies|lassie|beethoven)\\b"), {"dog", "dogs", "puppy", "cão"}, {"Hachi: A Dog's Tale", "Marley & Me", "A Dog's Purpose", "A Dog's Journey", "A Dog's Way Home", "Beethoven", "Lassie", "Bolt", "Togo", "Balto", "Eight Below", "Turner & Hooch", "101 Dalmatians", "Lady and the Tramp", "The Call of the Wild", "Hotel for Dogs", "Snow Dogs", "Air Bud", "Isle of Dogs", "Red Dog", "The Art of Racing in the Rain", "Cats & Dogs", "Scooby-Doo", "Clifford"}},
        {rx("\\b(gat[oa]s?|gatinh|chats?|cats?|kitten)\\b"), {"cat", "cats", "kitten"}, {"Garfield", "Puss in Boots", "The Aristocats", "A Street Cat Named Bob", "Kedi", "Cats & Dogs", "The Cat in the Hat", "Flow"}},
        {rx("\\b(cavalos?|caballos?|chevaux|horses?|ponei|pony)\\b"), {"horse", "pony", "stallion"}, {"Seabiscuit", "War Horse", "Spirit", "Black Beauty", "Secretariat", "Dreamer", "Hidalgo", "The Black Stallion", "The Horse Whisperer"}},
        {rx("\\b(tubar|sharks?|tiburon|requin)"), {"shark"}, {"Jaws", "The Meg", "The Shallows", "47 Meters Down", "Deep Blue Sea", "Sharknado", "Under Paris"}},
        {rx("\\b(dinossaur|dinosaur|jurassic)"), {"dinosaur", "dino"}, {"Jurassic Park", "Jurassic World", "The Land Before Time", "The Good Dinosaur", "Walking with Dinosaurs", "Prehistoric Planet"}},
        {rx("\\b(animais|animal|bichos|selva|zoo)\\b"), {"animal", "jungle", "zoo", "wild"}, {}},
        {rx("\\b(ursos?|bears?|osos?)\\b"), {"bear", "paddington"}, {}},
        {rx("\\b(leao|leoes|lions?|leones)\\b"), {"lion"}, {}},
        {rx("\\b(macacos?|gorilas?|apes?|monkeys?|kong)\\b"), {"ape", "apes", "kong", "monkey"}, {}},
        {rx("\\b(baleias?|golfinhos?|whales?|dolphins?|pinguins?|penguins?)\\b"), {"whale", "dolphin", "penguin"}, {}},
        {rx("\\b(lobos?|wolf|wolves|lobisom|werewol)"), {"wolf", "werewolf"}, {}},
        {rx("\\b(natal|natalic|christmas|navidad|noel)"), {"christmas", "santa", "natal"}, {"Home Alone", "Elf", "The Grinch", "Love Actually", "The Polar Express", "Klaus", "The Holiday", "Arthur Christmas", "The Santa Clause", "A Christmas Carol", "Jingle All the Way", "Last Christmas", "Red One"}},
        {rx("\\b(halloween|dia das bruxas)"), {"halloween"}, {}},
        {rx("\\b(vampir|dracula)"), {"vampire", "dracula", "twilight"}, {}},
        {rx("\\b(zombi|mortos vivos)"), {"zombie", "dead", "zombieland"}, {}},
        {rx("\\b(piratas?|pirates?)\\b"), {"pirate", "pirates"}, {}},
        {rx("\\b(super ?heroi|super ?hero|marvel|dc comics)"), {"avengers", "spider-man", "batman", "superman", "x-men", "iron man", "captain"}, {}},
        {rx("\\b(espia|espiao|espioes|agente secreto|spy|spies|007|james bond)\\b"), {"spy", "bond", "mission: impossible", "agent", "kingsman"}, {}},
        {rx("\\b(carros?|corridas?|cars?|racing|formula ?1|f1)\\b"), {"cars", "racing", "race", "fast", "drive", "rush"}, {}},
        {rx("\\b(robos?|robots?|androide|cyborg)\\b"), {"robot", "robots", "terminator", "android"}, {}},
        {rx("\\b(extraterrest|alien|ovni|ufo|marcian)"), {"alien", "aliens", "invasion", "e.t."}, {}},
        {rx("\\b(fantasmas?|assombrad|ghosts?|haunted|espiritos?)"), {"ghost", "haunted", "haunting", "conjuring"}, {}},
        {rx("\\b(bruxas?|feitic|witch)"), {"witch", "witches"}, {}},
        {rx("\\b(prisao|prisoes|cadeia|prisioneir|prison|carcel)"), {"prison", "escape", "jail"}, {}},
        {rx("\\b(escola|liceu|colegio|universidade|school|college)\\b"), {"school", "high school", "college", "academy"}, {}},
        {rx("\\b(futebol|football|soccer)\\b"), {"football", "soccer", "goal"}, {}},
        {rx("\\b(boxe|boxing|lutas?|artes marciais|karate|kung ?fu)\\b"), {"boxing", "fight", "rocky", "karate", "kung fu"}, {}},
        {rx("\\b(basquete|basket)"), {"basketball", "basket"}, {}},
        {rx("\\b(musica|musicais|musical|cantor|cantora|bandas?|rock|concerto)\\b"), {"music", "musical", "band", "rock", "singer"}, {}},
        {rx("\\b(danca|dancar|dance|ballet|bailarin)"), {"dance", "dancing", "ballet", "step up"}, {}},
        {rx("\\b(comida|cozinh|chef|restaurante|food)"), {"chef", "food", "kitchen", "cook"}, {}},
        {rx("\\b(viage(m|ns) no tempo|time travel)"), {"time", "back to the future", "looper"}, {}},
        {rx("\\b(ilhas?|island|naufrag)"), {"island", "cast away", "lost"}, {}},
        {rx("\\b(mar|oceano|submarin\\w*|ocean|sea)\\b"), {"ocean", "sea", "submarine", "titanic"}, {}},
        {rx("\\b(aviao|avioes|pilotos?|aviacao|plane|airplane|flight)\\b"), {"plane", "flight", "pilot", "top gun"}, {}},
        {rx("\\b(comboios?|trains?|tren)\\b"), {"train", "express"}, {}},
        {rx("\\b(policias?|detetives?|cops?|police)\\b"), {"cop", "police", "detective"}, {}},
        {rx("\\b(advogad|tribunal|julgamento|lawyer|courtroom)"), {"lawyer", "court", "trial", "justice"}, {}},
        {rx("\\b(medic[oa]s?|hospital|hospitais|doctors?|enfermeir\\w*)\\b"), {"doctor", "hospital", "nurse"}, {}},
        {rx("\\b(casamento|noiva|wedding)"), {"wedding", "bride"}, {}},
        {rx("\\b(bebes?|baby|babies|gravidez)\\b"), {"baby", "babies"}, {}},
        {rx("\\b(princesas?|princess|reis?|rainhas?|queen|king)\\b"), {"princess", "queen", "king", "crown"}, {}},
        {rx("\\b(dragoes|dragao|dragons?)\\b"), {"dragon", "dragons"}, {"How to Train Your Dragon", "House of the Dragon", "Dragonheart", "Eragon", "Reign of Fire", "The Hobbit", "Damsel", "Raya and the Last Dragon", "Spirited Away"}},
        {rx("\\b(cavaleiros?|medieva\\w*|knights?|castelos?)\\b"), {"knight", "kingdom", "castle", "king arthur"}, {}},
        {rx("\\b(samurai|ninja)"), {"samurai", "ninja"}, {}},
        {rx("\\b(cowboys?|velho oeste|faroeste)\\b"), {"west", "cowboy", "gun"}, {}},
        {rx("\\b(apocalip|fim do mundo|pos apocal|apocalypse)"), {"apocalypse", "end of the world", "last", "survivor"}, {}},
        {rx("\\b(catastrofe|desastre|terramoto|tornado|vulcao|vulcoes|disaster)"), {"disaster", "earthquake", "tornado", "volcano", "twister"}, {}},
        {rx("\\b(montanha|alpinis|everest|escalada)"), {"mountain", "everest", "climb"}, {}},
        {rx("\\b(roubos?|assaltos?|golpe|heist)\\b"), {"heist", "robbery", "ocean's", "money heist"}, {}},
    };
    return list;
}

// Where films come from: the country's item in Wikidata, and its name in
// Cinemeta's data.
struct Nation {
    QRegularExpression re;
    const char *item, *name;
};
const QList<Nation> &nations()
{
    static const QList<Nation> list{
        {rx("\\b(portugues|portugal|portugais|portuguese)"), "Q45", "Portugal"},
        {rx("\\b(espanh|espan[oa]|spain|spanish|espagn)"), "Q29", "Spain"},
        {rx("\\b(frances|franca|french|france|francais|francia)"), "Q142", "France"},
        {rx("\\b(italian|italia)"), "Q38", "Italy"},
        {rx("\\b(alem(ao|a|aes|as|anha)\\b|german|aleman|allemand)"), "Q183", "Germany"},
        {rx("\\b(brasil|brazil|bresil)"), "Q155", "Brazil"},
        {rx("\\b(corean|coreia|korea|coreen)"), "Q884", "South Korea"},
        {rx("\\b(japon|japan|japao)"), "Q17", "Japan"},
        {rx("\\b(britanic|ingles(es|a|as)?\\b|british|inglaterra|reino unido|anglais)"), "Q145", "United Kingdom"},
        {rx("\\b(indian[oa]?s?\\b|india\\b|bollywood)"), "Q668", "India"},
        {rx("\\b(turc[oa]s?\\b|turquia|turkish|turcs?\\b)"), "Q43", "Turkey"},
        {rx("\\b(mexican|mexico|mexicain)"), "Q96", "Mexico"},
        {rx("\\b(argentin)"), "Q414", "Argentina"},
        {rx("\\b(dinamarqu|danish|danes|danois)"), "Q35", "Denmark"},
        {rx("\\b(suec[oa]s?\\b|suecia|swedish|suedois)"), "Q34", "Sweden"},
        {rx("\\b(norueg|norwegian|noruego|norvegien)"), "Q20", "Norway"},
        {rx("\\b(chines|china\\b|chino)"), "Q148", "China"},
        {rx("\\b(polac|poland|polish|polonia|polonais)"), "Q36", "Poland"},
        {rx("\\b(russ[oa]s?\\b|russia\\b|russian|rusos?\\b)"), "Q159", "Russia"},
        {rx("\\b(australian)"), "Q408", "Australia"},
        {rx("\\b(irlandes|irish)"), "Q27", "Ireland"},
    };
    return list;
}

const QRegularExpression &filmWords()
{
    static const QRegularExpression r = rx("\\b(filmes?|movies?|peliculas?|films?|longa metragem|cine)\\b");
    return r;
}
const QRegularExpression &seriesWords()
{
    static const QRegularExpression r = rx("\\b(series?|shows?|temporadas?|episodios?|novelas?|minisseries?|seasons?|saisons?)\\b");
    return r;
}
// Asking for something to watch (not a name, nor a question about the world).
const QRegularExpression &asks()
{
    static const QRegularExpression r = rx(
        "\\b(filmes?|movies?|peliculas?|films|series|shows|novelas?|ver|assistir|watch|voir|apetece|quero|queria|recomend\\w*|suger\\w*|sugest\\w*"
        "|mostra\\w*|algo|alguma coisa|something|quelque chose|comedias|dramas|melhores|best|mejores|meilleurs|anos \\d0|parecid\\w*|semelhant\\w*)\\b");
    return r;
}

const QRegularExpression &surprise()
{
    static const QRegularExpression r = rx("\\bsurpre|\\bqualquer|\\bnao sei\\b|tanto faz|escolhe tu|surprise|anything|whatever|cualquier|n importe|o que (devo |posso |vou |hei de |ha para )?ver\\b|aborrecid|\\bbored"
        "|^((quero|queria|mostra|sugere|recomenda|da|diz|escolhe)( me)?( ver)? )?(um |uma |algum |alguma )?(filmes?|series?|algo|coisa)( para ver)?( hoje| agora| a noite)?$");
    return r;
}

QStringList genresOf(const QVariantMap &m)
{
    QStringList g = m.value("genres").toStringList();
    return g.isEmpty() ? m.value("genre").toStringList() : g;
}
int yearOf(const QVariantMap &m) { return m.value("releaseInfo", m.value("year")).toString().left(4).toInt(); }
double ratingOf(const QVariantMap &m) { return m.value("imdbRating").toString().toDouble(); }
QString tidy(const QString &s) { return LocalJimmy::fold(s).simplified(); }
// Without "o", "the"...
QString bare(const QString &s)
{
    static const QRegularExpression article = rx("^(o|a|os|as|the|el|la|los|las|le|les|l|um|uma|an) (?=.)");
    QString b = tidy(s);
    b.remove(article);
    return b;
}
QStringList list(const QVariant &v)
{
    QStringList l = v.toStringList();
    if (l.isEmpty() && !v.toString().isEmpty())
        l = v.toString().split(QStringLiteral(", "));
    l.removeAll(QString());
    return l;
}
QString shorter(QString s, int most)
{
    s = s.simplified();
    if (s.size() <= most)
        return s;
    // At the end of a sentence, or of a word.
    const qsizetype dot = s.lastIndexOf(QStringLiteral(". "), most);
    if (dot > most / 3)
        return s.left(dot + 1);
    return s.left(qMax<qsizetype>(s.lastIndexOf(QLatin1Char(' '), most), most / 2)) + QStringLiteral("…");
}

} // namespace

QString LocalJimmy::fold(const QString &s)
{
    const QString c = s.normalized(QString::NormalizationForm_C);
    QString out;
    out.reserve(c.size());
    for (const QChar ch : c) {
        const QChar base = QString(ch).normalized(QString::NormalizationForm_D).at(0);
        out += base.isLetterOrNumber() ? base.toLower() : QLatin1Char(' ');
    }
    return out;
}

// What a request asks for, read from its words.
struct LocalJimmy::Want {
    QString type;               // "movie", "series"; "" = both
    QStringList genres, without;
    bool mood = false;          // the categories come from a mood
    QString sort;               // "top", "imdbRating", "year"
    int from = 0, to = 0;
    int minutes = 0;            // no longer than
    int count = 0;
    int nation = -1;
    QString nationWord;         // as the person said it: "coreanas"
    QStringList withoutWords;   // "sem zombies": not with these in the name
    QString text;               // the request without the "sem ..." parts
    bool any() const { return !genres.isEmpty() || from || to || !sort.isEmpty() || minutes || nation >= 0 || !without.isEmpty() || !withoutWords.isEmpty(); }
    QStringList types() const { return type.isEmpty() ? QStringList{"movie", "series"} : QStringList{type}; }
    bool fits(const QVariantMap &m) const
    {
        if (!type.isEmpty() && m.value("type").toString() != type)
            return false;
        const int y = yearOf(m);
        if ((from && y < from) || (to && (!y || y > to)))
            return false;
        const QString n = QLatin1Char(' ') + tidy(m.value("name").toString()) + QLatin1Char(' ');
        for (const QString &x : withoutWords)
            if (n.contains(x))
                return false;
        const QStringList g = genresOf(m);
        for (const QString &x : without)
            if (g.contains(x))
                return false;
        if (minutes && m.value("type").toString() == QLatin1String("movie")) {
            static const QRegularExpression n = rx("\\d+");
            const int mins = n.match(m.value("runtime").toString()).captured().toInt();
            if (!mins || mins > minutes)
                return false;
        }
        return true;
    }
};

struct LocalJimmy::Job {
    QString q;          // as it was asked, tidied
    QString f;          // folded, same positions
    QString s;          // folded and tidied
    Want want;
    QVariantList extra;
    bool asked = false;     // a question about the world, not something to watch
    bool over = false;
    std::function<void(QVariantMap)> done;
};

LocalJimmy::LocalJimmy(AddonManager *addons, I18n *i18n, QObject *parent)
    : QObject(parent), m_addons(addons), m_i18n(i18n), m_tmdb(addons->tmdb())
{
}

QString LocalJimmy::t(const char *key) const { return m_i18n->t(QString::fromLatin1(key)); }

QString LocalJimmy::day(const QString &iso) const
{
    const QDate d = QDate::fromString(iso.left(10), Qt::ISODate);
    return d.isValid() ? QLocale(m_i18n->language()).toString(d, QLocale::LongFormat).remove(rx("^[^,\\d]+, ")) : iso.left(4);
}

LocalJimmy::Want LocalJimmy::understand(const QString &text)
{
    QString t = text;
    Want w;
    const int now = QDate::currentDate().year();
    // "sem terror", "que não seja triste": not those.
    static const QRegularExpression no = rx(
        "\\b(sem ser|sem|que nao sejam?|nao sejam?|nao quero|nada de|menos|exceto|excepto|tirando|without|not|no|sin|que no sean?|sans|pas de) "
        "((?:de |a |o |e |ou |muito |um |uma |filmes? |series? )*)(\\w+)((?: (?:e|nem|ou|or|and|y|ni|et) \\w+)*)");
    for (auto it = no.globalMatch(text); it.hasNext();) {
        const QRegularExpressionMatch m = it.next();
        const QString said = m.captured(3) + m.captured(4);
        bool any = false, named = false;
        for (const Topic &tp : topics())
            if (has(tp.re, said)) {
                for (const QString &x : tp.words)
                    w.withoutWords << QLatin1Char(' ') + tidy(x);
                any = true;
            }
        for (const Rule &r : genreRules())
            if (!any && has(r.re, said)) {
                w.without << QString::fromLatin1(r.value);
                named = true;
            }
        any = any || named;
        if (any)
            t.replace(m.captured(0), QStringLiteral(" "));
    }
    t = t.simplified();
    w.text = t;
    const bool film = has(filmWords(), t), series = has(seriesWords(), t);
    if (film != series)
        w.type = film ? QStringLiteral("movie") : QStringLiteral("series");
    for (const Rule &r : genreRules())
        if (has(r.re, t) && w.genres.size() < 2)
            w.genres << QString::fromLatin1(r.value);
    if (w.genres.isEmpty())
        for (const Rule &r : moodRules())
            if (has(r.re, t)) {
                w.genres << QString::fromLatin1(r.value);
                w.mood = true;
                break;
            }
    // Years.
    static const QList<QPair<QRegularExpression, int>> spoken{
        {rx("\\banos (cinquenta|cincuenta)|\\bfifties"), 1950}, {rx("\\banos sessenta|\\bsixties"), 1960},
        {rx("\\banos setenta|\\bseventies"), 1970}, {rx("\\banos (oitenta|ochenta)|\\beighties"), 1980},
        {rx("\\banos noventa|\\bnineties"), 1990}, {rx("\\banos (dois mil|dos mil)"), 2000}};
    for (const auto &d : spoken)
        if (has(d.first, t)) {
            w.from = d.second;
            w.to = d.second + 9;
        }
    static const QRegularExpression decade = rx(
        "\\b(?:anos|decada de|decade|annees|los) ?(?:19|20)?(\\d0)\\b|\\b(?:19|20)?(\\d0)s\\b|\\banos (?:19|20)(\\d0)\\b");
    static const QRegularExpression between = rx("\\b(?:entre|between|de|desde|from) (19\\d\\d|20\\d\\d) (?:e|a|ate|and|to|y|et) (19\\d\\d|20\\d\\d)\\b");
    static const QRegularExpression after = rx("\\b(?:depois de|a partir de|desde|apos|after|since|despues de|apres|depuis) (19\\d\\d|20\\d\\d)\\b");
    static const QRegularExpression before = rx("\\b(?:antes de|ate|before|until|avant) (19\\d\\d|20\\d\\d)\\b");
    static const QRegularExpression year = rx("\\b(19[2-9]\\d|20[0-3]\\d)\\b");
    QRegularExpressionMatch m;
    if ((m = between.match(t)).hasMatch()) {
        w.from = qMin(m.captured(1).toInt(), m.captured(2).toInt());
        w.to = qMax(m.captured(1).toInt(), m.captured(2).toInt());
    } else if ((m = after.match(t)).hasMatch()) {
        w.from = m.captured(1).toInt();
        w.to = now;
    } else if ((m = before.match(t)).hasMatch()) {
        w.from = 1920;
        w.to = m.captured(1).toInt();
    } else if ((m = decade.match(t)).hasMatch()) {
        const int d = (m.captured(1) + m.captured(2) + m.captured(3)).toInt();
        w.from = (d >= 30 ? 1900 : 2000) + d;
        w.to = w.from + 9;
    } else if ((m = year.match(t)).hasMatch()) {
        w.from = w.to = m.captured(1).toInt();
    }
    if (has(rx("recente|\\bnov[oa]s?\\b|novidade|este ano|\\bultim|\\bnew\\b|latest|estreia|nuev[oa]s?|nouveau"), t)) {
        w.from = w.from ? w.from : now - 1;
        w.to = w.to ? w.to : now;
        w.sort = QStringLiteral("year");
    }
    if (has(rx("\\bantig[oa]s?\\b|\\bold\\b|antiguos?") , t) && !w.from) {
        w.from = 1920;
        w.to = 1985;
    }
    if (has(rx("melhor|bem avaliad|classic|obra prima|\\bbest\\b|top rated|imperdi|mejor|meilleur|\\bbons?\\b|\\bboas?\\b|excelent|top \\d"), t))
        w.sort = QStringLiteral("imdbRating");
    if (has(rx("mais vist|popular|famos|toda a gente|trending|em alta|mas vist|plus vus"), t))
        w.sort = QStringLiteral("top");
    static const QRegularExpression mins = rx("\\b(?:menos de|ate|under|less than|max\\w*|moins de) (\\d{1,3}) ?(min\\w*|h|horas?|hours?|heures?)\\b");
    if ((m = mins.match(t)).hasMatch())
        w.minutes = m.captured(1).toInt() * (m.captured(2).startsWith(QLatin1Char('h')) ? 60 : 1);
    else if (has(rx("\\bcurt(o|os|inho|inhos)\\b|pouco tempo|\\bshort\\b|\\bcortas?\\b"), t))
        w.minutes = 95;
    static const QRegularExpression few = rx("\\b(\\d{1,2}) (?:melhores )?(?:filmes|series|movies|films|peliculas|sugest)|\\btop (\\d{1,2})\\b");
    if ((m = few.match(t)).hasMatch())
        w.count = (m.captured(1) + m.captured(2)).toInt();
    for (int i = 0; i < nations().size() && w.nation < 0; ++i)
        if (has(nations()[i].re, t) && (film || series || !w.genres.isEmpty() || has(rx("cinema"), t)))
            w.nation = i;
    return w;
}

QString LocalJimmy::describe(const Want &w) const
{
    QStringList p;
    for (const QString &g : w.genres)
        p << t(("genre_" + g).toLatin1().constData());
    if (w.nation >= 0)
        p << (w.nationWord.isEmpty() ? QString::fromLatin1(nations()[w.nation].name) : w.nationWord);
    if (!w.type.isEmpty())
        p << t(w.type == QLatin1String("movie") ? "movies" : "series");
    if (w.from && w.sort != QLatin1String("year"))
        p << (w.from == w.to ? QString::number(w.from) : w.from == 1920 ? QStringLiteral("→ %1").arg(w.to) : QStringLiteral("%1–%2").arg(w.from).arg(w.to));
    if (w.sort == QLatin1String("imdbRating"))
        p << t("searchBest");
    else if (w.sort == QLatin1String("top"))
        p << t("cat_top");
    else if (w.sort == QLatin1String("year"))
        p << t("searchNew");
    if (w.minutes)
        p << QStringLiteral("≤ %1 min").arg(w.minutes);
    for (const QString &g : w.without)
        p << t("jimmyWithout").arg(t(("genre_" + g).toLatin1().constData()));
    return p.join(QStringLiteral(" · "));
}

// ---------------------------------------------------------------- the order

void LocalJimmy::ask(const QString &question, std::function<void(QVariantMap)> done)
{
    auto j = std::make_shared<Job>();
    j->q = question.left(300).simplified().normalized(QString::NormalizationForm_C);
    j->f = fold(j->q);
    j->s = j->f.simplified();
    j->done = std::move(done);
    j->want = understand(j->s);
    // Whatever happens with the services, an answer.
    QTimer::singleShot(20000, this, [this, j] {
        if (!j->over)
            finish(j, {}, t("jimmyNothing"), {}, true);
    });
    QTimer::singleShot(0, this, [this, j] { run(j); });
}

void LocalJimmy::run(const Ptr &j)
{
    if (chat(j) || help(j) || facts(j) || like(j) || person(j))
        return;
    static const QRegularExpression asking = rx(
        "^(e |mas |and |y |et )?(quem|qual|quais|quando|onde|aonde|porque|por que|porqu|como|quant[oa]s?|o que|que|em que|de que|para que|sabes|explica|diz me|"
        "who|what|which|when|where|why|how|quien|cual|cuando|donde|cuant[oa]s?|qui|quel|quelle|quand|ou|pourquoi|comment|combien|qu est ce|capital|"
        "define|significado|historia d[aeo])\\b");
    const int words = int(j->s.count(QLatin1Char(' '))) + 1;
    const bool wants = has(asks(), j->s) || has(filmWords(), j->s) || has(seriesWords(), j->s);
    if (!wants && has(asking, j->s)) {
        j->asked = true;
        if (question(j))
            return;
    }
    if (has(surprise(), j->s) && !j->want.any())
        return popular(j);
    auto rest = [this, j] {
        if (subject(j) || category(j) || question(j))
            return;
        keywords(j);
    };
    // Just a name ("A guerra dos tronos")? With one or two words that are a
    // category or a subject ("terror"), those win.
    static const QRegularExpression joined = rx("\\b(d[aeo]s?|del|o|a|the|of|e|y|et|du|des|no|na|en|em)\\b");
    const bool known = j->want.any() || std::any_of(topics().begin(), topics().end(), [&](const Topic &x) { return has(x.re, j->want.text); });
    if (!wants && words <= 7 && (!known || (words >= 3 && has(joined, j->s))))
        return named(j, rest);
    rest();
}

void LocalJimmy::finish(const Ptr &j, const QString &title, const QString &answer, const QVariantList &items, bool guess)
{
    if (j->over)
        return;
    j->over = true;
    QVariantList out;
    QSet<QString> seen;
    const int most = j->want.count > 0 ? j->want.count : 60;
    for (const QVariant &v : items) {
        const QString id = v.toMap().value("id").toString();
        if (id.isEmpty() || seen.contains(id) || out.size() >= most)
            continue;
        seen.insert(id);
        out << v;
    }
    auto send = [j, title, answer, guess](const QVariantList &list) {
        j->done({{"ok", true}, {"error", ""}, {"title", title}, {"answer", answer}, {"items", list}, {"guess", guess}});
    };
    if (out.isEmpty())
        send(out);
    else
        m_addons->enrich(out, send);
}

// ---------------------------------------------------------------- small talk

bool LocalJimmy::chat(const Ptr &j)
{
    static const QRegularExpression hello = rx(
        "^(ola|oi|ei|bom dia|boa tarde|boa noite|viva|hello|hi|hey|hola|buenas|buenos dias|bonjour|salut|bonsoir)( jimmy| jim| tudo bem| como estas| como vai| how are you)*$"
        "|^(tudo bem|como estas|como vais|how are you|que tal|ca va)( jimmy)?$");
    static const QRegularExpression thanks = rx("^(muito )?(obrigad[oa]|brigad[oa]|thanks|thank you|gracias|merci)( \\w+){0,3}$");
    static const QRegularExpression who = rx(
        "^(quem es( tu)?|como te chamas|qual e o teu nome|o que (sabes|consegues|podes) fazer|o que fazes|para que serves|ajuda|help|who are you|what can you do|"
        "quien eres|que puedes hacer|qui es tu|que peux tu faire)( jimmy)?$");
    static const QRegularExpression clock = rx("^(que horas sao|a que horas estamos|horas|what time is it|que hora es|quelle heure est il)( agora| now)?$");
    static const QRegularExpression date = rx("^(que dia (e|e hoje|e que e hoje)( hoje)?|em que dia estamos|qual e a data( de hoje)?|what day is it( today)?|que dia es( hoy)?|quel jour (sommes nous|est on))$");
    if (has(hello, j->s))
        return finish(j, {}, t("jimmyHello")), true;
    if (has(thanks, j->s))
        return finish(j, {}, t("jimmyThanks")), true;
    if (has(who, j->s))
        return finish(j, {}, t("jimmyWho")), true;
    const QLocale loc(m_i18n->language());
    if (has(clock, j->s))
        return finish(j, {}, t("jimmyTime").arg(loc.toString(QTime::currentTime(), QStringLiteral("HH:mm")))), true;
    if (has(date, j->s))
        return finish(j, {}, t("jimmyDate").arg(loc.toString(QDate::currentDate(), QLocale::LongFormat))), true;
    // "quanto é 12 x 8"
    static const QRegularExpression sum(QStringLiteral(
        "^(?:quanto (?:é|e|são|sao|dá|da)|how much is|what is|cuánto es|cuanto es|combien font)?\\s*(-?\\d+(?:[.,]\\d+)?)\\s*(\\+|-|−|\\*|x|×|/|÷|:|mais|menos|vezes|a dividir por|dividido por|plus|minus|times)\\s*(-?\\d+(?:[.,]\\d+)?)\\s*[=?]*$"),
        QRegularExpression::CaseInsensitiveOption);
    const auto m = sum.match(j->q);
    if (m.hasMatch()) {
        const double a = m.captured(1).replace(',', '.').toDouble(), b = m.captured(3).replace(',', '.').toDouble();
        const QString op = m.captured(2).toLower();
        double r = 0;
        if (op == "+" || op == "mais" || op == "plus") r = a + b;
        else if (op == "-" || op == "−" || op == "menos" || op == "minus") r = a - b;
        else if (op == "*" || op == "x" || op == "×" || op == "vezes" || op == "times") r = a * b;
        else if (b == 0) return finish(j, {}, t("jimmyZero")), true;
        else r = a / b;
        QLocale out(loc);
        out.setNumberOptions(QLocale::OmitGroupSeparator);
        return finish(j, {}, t("jimmySum").arg(out.toString(r, 'g', 12))), true;
    }
    return false;
}

// How to do something in the app.
bool LocalJimmy::help(const Ptr &j)
{
    static const QRegularExpression how = rx("\\b(como|onde|how|where|donde|comment|cambiar|mudar|mudo|ligar|ligo|desligar|desligo|ativar|ativo|desativar|desativo|instalar|instalo|adicionar|adiciono|por|ponho|meter|meto|tirar|tiro|activer|desactiver)\\b");
    if (!has(how, j->s) || has(filmWords(), j->s))
        return false;
    static const QList<Rule> rules{
        {"jimmyHelpAddons", rx("\\b(addons?|add ons?|extensao|extensoes|extensiones|extensions?|fontes)\\b")},
        {"jimmyHelpSubs", rx("\\b(legendas?|subtitulos?|subtitles?|sous titres?)\\b")},
        {"jimmyHelpPhone", rx("\\b(telemovel|telefone|phone|comando no|movil|telephone|pin)\\b")},
        {"jimmyHelpGames", rx("\\b(jogos?|games?|juegos?|jeux)\\b")},
        {"jimmyHelpSleep", rx("\\b(temporizador|adormecer|sleep timer|minuterie)\\b")},
        {"jimmyHelpAi", rx("\\b(ia|ai|inteligencia artificial|chave|api key|gemini|groq)\\b")},
        {"jimmyHelpLanguage", rx("\\b(idioma|lingua|language|langue)\\b")},
        {"jimmyHelpUpdate", rx("\\b(atualiz\\w*|actualiz\\w*|update|mettre a jour)\\b")},
    };
    for (const Rule &r : rules)
        if (has(r.re, j->s))
            return finish(j, {}, t(r.value)), true;
    return false;
}

// ---------------------------------------------------------------- titles

void LocalJimmy::findTitle(const QStringList &names, const QString &type, const QString &rather, std::function<void(QVariantMap)> done)
{
    struct State {
        QHash<QString, QVariantList> found;     // name|type -> results, in their order
        int left = 0;
        bool over = false;
    };
    auto st = std::make_shared<State>();
    const QStringList types = type.isEmpty() ? QStringList{"movie", "series"} : QStringList{type};
    auto decide = [this, st, names, types, rather, done] {
        if (st->over)
            return;
        st->over = true;
        // One with exactly this name...
        QVariantList maybe;
        for (const QString &n : names)
            for (const QString &ty : types) {
                int rank = 0;
                for (const QVariant &v : st->found.value(n + QLatin1Char('|') + ty)) {
                    if (bare(v.toMap().value("name").toString()) == bare(n)) {
                        maybe << v;
                        break;
                    }
                    if (++rank >= 6)
                        break;
                }
            }
        // ...or, for a translated name ("O Padrinho"), what the search says
        // is closest: the first ones, the best known of them.
        if (maybe.isEmpty())
            for (const QString &n : names) {
                for (const QString &ty : types)
                    maybe << st->found.value(n + QLatin1Char('|') + ty).mid(0, 2);
                if (!maybe.isEmpty())
                    break;
            }
        if (maybe.isEmpty())
            return done({});
        auto metas = std::make_shared<QList<QVariantMap>>();
        metas->resize(maybe.size());
        auto left = std::make_shared<int>(int(maybe.size()));
        for (int i = 0; i < maybe.size(); ++i) {
            const QVariantMap m = maybe[i].toMap();
            m_addons->loadMeta(m.value("type").toString(), m.value("id").toString(), std::function<void(QVariant)>(
                [metas, left, i, m, rather, done](QVariant v) {
                    QVariantMap full = v.toMap();
                    if (full.value("id").toString().isEmpty())
                        full = m;
                    (*metas)[i] = full;
                    if (--*left)
                        return;
                    double best = -1;
                    QVariantMap chosen;
                    for (int k = 0; k < metas->size(); ++k) {
                        const QVariantMap &x = metas->at(k);
                        const QVariantMap p = x.value("popularities").toMap();
                        const double score = ratingOf(x) + 1.5 * std::log10(1 + p.value("trakt").toDouble())
                                             + 1.5 * std::log10(1 + p.value("moviedb").toDouble()) - 0.4 * (k % 2)
                                             + (x.value("type").toString() == rather ? 2.5 : 0) + 0.01;
                        if (score > best) {
                            best = score;
                            chosen = x;
                        }
                    }
                    // "Money Heist" rather than "Money Heist: From Tokyo to Berlin".
                    for (const QVariantMap &x : std::as_const(*metas))
                        if (tidy(chosen.value("name").toString()).startsWith(tidy(x.value("name").toString()) + QLatin1Char(' ')))
                            chosen = x;
                    done(chosen);
                }));
        }
    };
    st->left = int(names.size() * types.size());
    for (const QString &n : names)
        for (const QString &ty : types) {
            const QString key = n + QLatin1Char('|') + ty;
            m_addons->searchQuick(n, ty, [st, key](QVariantList items) { st->found[key] += items; },
                                  [st, decide] { if (--st->left == 0) decide(); });
        }
    QTimer::singleShot(7000, this, decide);
}

void LocalJimmy::similar(const QVariantMap &meta, Items done)
{
    const QString type = meta.value("type").toString(), id = meta.value("id").toString();
    // The most telling categories first: broad ones only when nothing else.
    static const QStringList broad{"Drama", "Comedy", "Action", "Adventure"};
    const QStringList genres = genresOf(meta);
    Want w;
    w.type = type;
    for (const QString &g : genres)
        if (!broad.contains(g))
            w.genres << g;
    for (const QString &g : genres)
        if (broad.contains(g))
            w.genres << g;
    w.genres = w.genres.mid(0, 2);
    if (w.genres.isEmpty())
        return done({});
    collect(w, 2, [id](const QVariantMap &m) { return m.value("id").toString() != id; }, [genres, done](QVariantList items) {
        // Those that share more categories first.
        std::stable_sort(items.begin(), items.end(), [&genres](const QVariant &a, const QVariant &b) {
            auto common = [&genres](const QVariant &v) {
                int n = 0;
                for (const QString &g : genresOf(v.toMap()))
                    n += genres.contains(g);
                return n;
            };
            return common(a) > common(b);
        });
        done(items.mid(0, 40));
    });
}

// "quem realizou o Titanic", "elenco de Dune", "quantas temporadas tem Dark"
bool LocalJimmy::facts(const Ptr &j)
{
    struct Ask {
        const char *field;
        QRegularExpression re;
    };
    // (?<p>) the word before the name, which tells whether an article goes with it.
#define P "(?:(?<p>d[oae]s?|n[oae]s?|em|of|in|del|de|du|des|dans|sur|a|al|ao|the) +)?"
    static const QList<Ask> all{
        {"next", rx("(?:quando (?:sai|saem|estreia|e|da|chega|comeca)|when (?:is|does)|cuando (?:sale|es)|quand sort) +(?:o |a |os |the |el |la |le )?(?:proxim[oa]|nov[oa]s?|next|new|nueva|nuevo|prochain) +(?:episodios?|temporadas?|episode|season|saison) +" P "(?<x>.+)$")},
        {"next", rx("^(?:o |qual e o |the |el |le )?(?:proximo|novo|next|prochain) (?:episodio|episode) +" P "(?<x>.+)$")},
        {"director", rx("(?:quem (?:realizou|dirigiu|fez|filmou)|(?:quem )?(?:e|foi) o (?:realizador|diretor|director)|^(?:realizador|diretor|director)|who (?:directed|made)|quien (?:dirigio|hizo)|qui a (?:realise|fait)|(?:realizador|diretor|director|realisateur)) +" P "(?<x>.+)$")},
        {"writer", rx("(?:quem (?:escreveu|criou)|who (?:wrote|created)|quien (?:escribio|creo)|qui a (?:ecrit|cree)|argumentista) +" P "(?<x>.+)$")},
        {"cast", rx("(?:quem (?:entra|participa|atua|actua|sao os atores|sao os actores|e o ator(?: principal)?|e a atriz(?: principal)?)|(?:quais|que) (?:sao os )?(?:atores|actores)(?: entram| participam)?|elenco|atores|actores|cast|who (?:is|stars|plays) in|quien (?:sale|actua)|reparto|qui joue|acteurs) +" P "(?<x>.+)$")},
        {"seasons", rx("(?:quant[oa]s (?:temporadas?|episodios?)(?: ha| existem)?(?: tem| sao)?|how many (?:seasons|episodes)(?: does| are| has)?|cuant[oa]s (?:temporadas|episodios|capitulos)(?: tiene)?|combien de saisons?(?: a)?) +" P "(?<x>.+?)(?: tem| have| has| tiene| a)?$")},
        {"runtime", rx("(?:quanto tempo (?:dura|tem|demora)|quant[oa]s (?:minutos|horas) (?:dura|tem|sao)|quanto dura|(?:qual e a )?duracao|how long is|cuanto dura|combien de temps dure) +" P "(?<x>.+)$")},
        {"rating", rx("(?:(?:qual e a )?(?:nota|pontuacao|avaliacao|classificacao|rating|note|imdb)(?: no imdb| do imdb)?|vale a pena(?: ver)?|e bo[ma]|gostaram|is it worth watching|vale la pena) +" P "(?<x>.+?)(?: e bo[ma]| vale a pena)?$")},
        {"rating", rx("^(?:(?:e )?(?:o|a|the|el|la|le) +)?(?<p>de)?(?<x>.+?) +(?:e bo[ma]|vale a pena|presta|is good|is it good|es buen[oa]|vale la pena)(?: ver)? *$")},
        {"awards", rx("(?:(?:quant[oa]s |que )?(?:premios?|oscares|oscars?|awards|premios)(?: (?:ganhou|tem|recebeu|won|gano))?|(?:how many )?oscars (?:did )?) +" P "(?<x>.+?)(?: ganhou| win| won| recebeu)?$")},
        {"year", rx("(?:quando (?:saiu|estreou|foi feito|foi lancado|e que saiu)|(?:em|de) que ano (?:e|saiu|foi|estreou|e que saiu)(?: feito| lancado)?|when (?:did|was)|cuando (?:salio|se estreno)|quand est sorti|ano) +" P "(?<x>.+?)(?: come out| released| made| foi feito)?$")},
        {"plot", rx("(?:(?:de|sobre) (?:o )?que (?:trata|fala|e)|do que (?:trata|fala)|qual e a historia|(?:conta me )?a historia|sinopse|resumo|enredo|what is|de que va|de quoi parle|plot|synopsis) +" P "(?<x>.+?)(?: about)?$")},
        {"where", rx("(?:onde (?:posso ver|vejo|da|esta)|where can i watch|donde (?:puedo )?ver|ou (?:regarder|voir)) +" P "(?<x>.+)$")},
    };
#undef P
    for (const Ask &a : all) {
        const auto m = a.re.match(j->f);
        if (!m.hasMatch())
            continue;
        const QString field = QString::fromLatin1(a.field);
        QString x = j->q.mid(m.capturedStart(QStringLiteral("x")), m.capturedLength(QStringLiteral("x"))).trimmed();
        // "o filme Titanic", "a série Dark"
        QString type = field == QLatin1String("seasons") || field == QLatin1String("next") ? QStringLiteral("series") : QString();
        static const QRegularExpression kind = rx("^(?:o |a |the |el |la |le )?(filmes?|series?|movie|film|pelicula|show|tv show|anime|novela|desenhos animados)(?: +(?:do|da|de|dos|das|of))? +");
        const auto k = kind.match(fold(x));
        if (k.hasMatch()) {
            if (type.isEmpty())
                type = has(filmWords(), k.captured(1)) ? QStringLiteral("movie") : QStringLiteral("series");
            x = x.mid(k.capturedLength());
        }
        static const QRegularExpression ends(QStringLiteral("^[\\s«»\"'“”?!.,]+|[\\s«»\"'“”?!.,]+$"));
        x.remove(ends);
        if (tidy(x).isEmpty())
            continue;
        // "what is", "a história"... are also questions about anything else:
        // then only a title with exactly that name.
        const bool loose = field != QLatin1String("plot") && field != QLatin1String("year") && field != QLatin1String("where");
        QStringList names{x};
        const QString p = m.captured(QStringLiteral("p"));
        static const QRegularExpression article = rx("^(o|a|os|as|the|el|la|los|las|le|les) +");
        if (p == QLatin1String("do") || p == QLatin1String("no"))
            names << QStringLiteral("o ") + x;
        else if (p == QLatin1String("da") || p == QLatin1String("na"))
            names << QStringLiteral("a ") + x;
        else if (const auto am = article.match(fold(x)); am.hasMatch())
            names << x.mid(am.capturedLength());
        findTitle(names, type, field == QLatin1String("director") ? QStringLiteral("movie") : QString(), [this, j, field, loose, x](QVariantMap meta) {
            if (j->over)
                return;
            const bool same = bare(meta.value("name").toString()) == bare(x);
            if (!meta.isEmpty() && (loose || same || tidy(x).count(QLatin1Char(' ')) < 5))
                return aboutTitle(j, meta, field);
            if (!question(j))
                keywords(j);
        });
        return true;
    }
    return false;
}

QString LocalJimmy::fact(const QVariantMap &meta, const QString &field) const
{
    const QString name = meta.value("name").toString();
    const bool series = meta.value("type").toString() == QLatin1String("series");
    const QVariantList videos = meta.value("videos").toList();
    auto people = [this](QStringList l) {
        l = l.mid(0, 6);
        if (l.size() < 2)
            return l.join(QString());
        const QString last = l.takeLast();
        return l.join(QStringLiteral(", ")) + QLatin1Char(' ') + t("jimmyAnd") + QLatin1Char(' ') + last;
    };
    if (field == QLatin1String("director")) {
        const QStringList d = list(meta.value("director"));
        if (!d.isEmpty())
            return t("jimmyDirector").arg(name, people(d));
        const QStringList w = list(meta.value("writer"));
        return series && !w.isEmpty() ? t("jimmyCreator").arg(name, people(w)) : QString();
    }
    if (field == QLatin1String("writer")) {
        const QStringList w = list(meta.value("writer"));
        return w.isEmpty() ? QString() : t(series ? "jimmyCreator" : "jimmyWriter").arg(name, people(w));
    }
    if (field == QLatin1String("cast")) {
        const QStringList c = list(meta.value("cast"));
        return c.isEmpty() ? QString() : t("jimmyCast").arg(name, people(c));
    }
    if (field == QLatin1String("year")) {
        const QString d = meta.value("released").toString();
        if (!d.isEmpty() && d.size() >= 10)
            return t("jimmyYear").arg(name, day(d));
        const int y = yearOf(meta);
        return y ? t("jimmyYearOnly").arg(name).arg(y) : QString();
    }
    if (field == QLatin1String("runtime")) {
        static const QRegularExpression n = rx("\\d+");
        const int mins = n.match(meta.value("runtime").toString()).captured().toInt();
        if (!mins)
            return {};
        const QString len = mins >= 60 ? QStringLiteral("%1 h %2 min").arg(mins / 60).arg(mins % 60) : QStringLiteral("%1 min").arg(mins);
        return t(series ? "jimmyRuntimeEpisode" : "jimmyRuntime").arg(name, len);
    }
    if (field == QLatin1String("rating")) {
        const double r = ratingOf(meta);
        if (r <= 0)
            return {};
        const QString text = t("jimmyRating").arg(name, QLocale(m_i18n->language()).toString(r, 'f', 1));
        return text + QLatin1Char(' ') + t(r >= 8 ? "jimmyRating8" : r >= 7 ? "jimmyRating7" : r >= 6 ? "jimmyRating6" : "jimmyRating5");
    }
    if (field == QLatin1String("awards")) {
        const QString a = meta.value("awards").toString();
        static const QRegularExpression oscars(QStringLiteral("Won (\\d+) Oscar")), wins(QStringLiteral("(\\d+) win")), noms(QStringLiteral("(\\d+) nomination"));
        const int o = oscars.match(a).captured(1).toInt(), w = wins.match(a).captured(1).toInt(), n = noms.match(a).captured(1).toInt();
        if (!o && !w && !n)
            return {};
        return (o ? t("jimmyOscars").arg(name).arg(o) + QLatin1Char(' ') : QString()) + t("jimmyAwards").arg(name).arg(w).arg(n);
    }
    if (field == QLatin1String("seasons") || field == QLatin1String("next")) {
        QSet<int> seasons;
        int episodes = 0;
        QVariantMap next;
        const QString now = QDateTime::currentDateTimeUtc().toString(Qt::ISODate);
        for (const QVariant &v : videos) {
            const QVariantMap e = v.toMap();
            const int s = e.value("season").toInt();
            const QString out = e.value("released").toString();
            if (s <= 0)
                continue;
            if (out.isEmpty() || out <= now) {
                seasons.insert(s);
                ++episodes;
            } else if (next.isEmpty() || out < next.value("released").toString()) {
                next = e;
            }
        }
        if (field == QLatin1String("seasons"))
            return seasons.isEmpty() ? QString() : t("jimmySeasons").arg(name).arg(seasons.size()).arg(episodes);
        if (!next.isEmpty())
            return t("jimmyNext").arg(name, QStringLiteral("T%1E%2").arg(next.value("season").toInt()).arg(next.value("episode", next.value("number")).toInt()),
                                      day(next.value("released").toString()));
        return t(meta.value("status").toString() == QLatin1String("Ended") ? "jimmyEnded" : "jimmyNoNext").arg(name);
    }
    return {};
}

void LocalJimmy::aboutTitle(const Ptr &j, const QVariantMap &meta, const QString &field)
{
    // The title itself first, then others like it.
    similar(meta, [this, j, meta, field](QVariantList more) {
        const QVariantList items = QVariantList{meta} + more;
        const QString name = meta.value("name").toString();
        const QString title = t("jimmyLike").arg(name);
        const QString said = field == QLatin1String("where") ? t("jimmyWhere").arg(name) : fact(meta, field);
        if (!said.isEmpty())
            return finish(j, title, said, items);
        // The plot (in the chosen language), also when the fact is not known.
        const QString current = meta.value("description").toString();
        auto told = std::make_shared<bool>(false);
        auto tell = [this, j, name, title, items, current, field, meta, told](const QString &text) {
            if (std::exchange(*told, true))
                return;
            const QString plot = shorter(text.isEmpty() ? current : text, 420);
            QStringList parts;
            if (field != QLatin1String("plot") && !field.isEmpty())
                parts << t("jimmyUnknownFact").arg(name);
            if (!plot.isEmpty())
                parts << QStringLiteral("«%1» (%2): %3").arg(name).arg(yearOf(meta)).arg(plot);
            if (const QString cast = fact(meta, QStringLiteral("cast")); !cast.isEmpty())
                parts << cast;
            finish(j, title, parts.join(QLatin1Char(' ')), items);
        };
        m_tmdb->describe(meta.value("type").toString(), meta.value("id").toString(), current, std::function<void(QString)>(tell));
        QTimer::singleShot(5000, this, [tell] { tell(QString()); });
    });
}

// "parecido com Inception", "tipo Shrek"
bool LocalJimmy::like(const Ptr &j)
{
    static const QRegularExpression re = rx(
        "(?:parecid[oa]s?|semelhantes?|similar(?:es)?|ao estilo|no estilo|estilo|\\btipo|\\bcomo|\\blike|similar to|al estilo|\\bcomme) +(?:(?:ao|a|com|de|do|da|o|os|as|the|to|el|la|le) +)?(?<x>.{2,})$");
    static const QRegularExpression notHow = rx("^(como|how|comment)\\b");
    const auto m = re.match(j->f);
    if (!m.hasMatch() || (has(notHow, j->s) && !has(asks(), j->s)))
        return false;
    QString x = j->q.mid(m.capturedStart(QStringLiteral("x")), m.capturedLength(QStringLiteral("x")));
    static const QRegularExpression ends(QStringLiteral("^[\\s«»\"'“”?!.,]+|[\\s«»\"'“”?!.,]+$"));
    x.remove(ends);
    // "tipo terror": a category, not a title.
    if (x.size() < 2 || (x.count(QLatin1Char(' ')) < 2 && !understand(tidy(x)).genres.isEmpty()))
        return false;
    findTitle({x, QStringLiteral("o ") + x}, {}, {}, [this, j](QVariantMap meta) {
        if (j->over)
            return;
        if (meta.isEmpty()) {
            if (!subject(j) && !category(j))
                keywords(j);
            return;
        }
        similar(meta, [this, j, meta](QVariantList more) {
            const QString title = t("jimmyLike").arg(meta.value("name").toString());
            finish(j, title, {}, QVariantList{meta} + more);
        });
    });
    return true;
}

// The request is only a name: what there is with it.
void LocalJimmy::named(const Ptr &j, std::function<void()> otherwise)
{
    findTitle({j->q}, {}, {}, [this, j, otherwise](QVariantMap meta) {
        if (j->over)
            return;
        // Looks like a person's name when no title has it exactly.
        const bool same = bare(meta.value("name").toString()) == bare(j->q);
        const int words = int(j->s.count(QLatin1Char(' '))) + 1;
        if (!same && words >= 2 && words <= 4) {
            auto then = [this, j, meta, otherwise] {
                if (meta.isEmpty())
                    otherwise();
                else
                    aboutTitle(j, meta, QStringLiteral("plot"));
            };
            m_tmdb->whoIs(j->q, [this, j, then](const QStringList &people) {
                if (j->over)
                    return;
                if (people.isEmpty())
                    return then();
                fromWikidata(people.join(QLatin1Char(' ')), QStringLiteral("?f (wdt:P161|wdt:P57) ?p"), j->want, [this, j, then](QVariantList items) {
                    if (items.size() < 3)
                        return then();
                    finish(j, j->q, {}, items);
                });
            });
            return;
        }
        if (meta.isEmpty())
            return otherwise();
        aboutTitle(j, meta, QStringLiteral("plot"));
    });
}

// ---------------------------------------------------------------- people

bool LocalJimmy::person(const Ptr &j)
{
    static const QRegularExpression with = rx(
        "\\b(?<how>com|with|con|avec|onde (?:entra|aparece)|em que entra|realizad[oa]s? (?:por|pel[oa])|dirigid[oa]s? (?:por|pel[oa])|directed by|by|d[aeo]|del|of|starring) +(?:(?:o|a|os|as|the|el|la) +)?(?<x>[^\\d]{3,})$");
    if (!has(filmWords(), j->s) && !has(seriesWords(), j->s) && !has(rx("\\b(algo|alguma coisa|something|ver)\\b"), j->s))
        return false;
    QRegularExpressionMatch m;
    // The last "com ..." or "de ..." that is not a category, subject, mood...
    static const QRegularExpression both = rx(" +(?:e|and|y|et|mais) +(?:(?:com|o|a|with|the|el|la|avec) +)*");
    for (qsizetype at = 0; (m = with.match(j->f, at)).hasMatch(); at = m.capturedStart() + 1) {
        // "Brad Pitt e a Angelina Jolie"
        const auto pair = both.match(m.captured(QStringLiteral("x")));
        const bool two = pair.hasMatch() && pair.capturedStart() > 3;
        const QString x = tidy(m.captured(QStringLiteral("x")).left(two ? pair.capturedStart() : -1));
        const Want w = understand(x + QStringLiteral(" filme"));
        const bool subjectToo = std::any_of(topics().begin(), topics().end(), [&](const Topic &tp) { return has(tp.re, x); });
        const int words = int(x.count(QLatin1Char(' '))) + 1;
        if (w.any() || subjectToo || words > 4 || has(asks(), x) || has(filmWords(), x))
            continue;
        const QString how = m.captured(QStringLiteral("how"));
        const QString said = j->q.mid(m.capturedStart(QStringLiteral("x")), m.capturedLength(QStringLiteral("x")));
        // Names as they are written: "tom hanks" -> "Tom Hanks".
        auto written = [](QString n) {
            static const QRegularExpression ends(QStringLiteral("^[\\s«»\"'“”?!.,]+|[\\s«»\"'“”?!.,]+$"));
            n.remove(ends);
            QStringList parts = n.split(QLatin1Char(' '), Qt::SkipEmptyParts);
            for (QString &p : parts)
                if (p.size() > 2)
                    p[0] = p[0].toUpper();
            return parts.join(QLatin1Char(' '));
        };
        const QString name = written(two ? said.left(pair.capturedStart()) : said);
        const QString other = two ? written(said.mid(pair.capturedEnd())) : QString();
        const QString title = two ? name + QStringLiteral(" + ") + other : name;
        const bool madeBy = how.startsWith(QLatin1String("real")) || how.startsWith(QLatin1String("dir"));
        const bool playedBy = how == QLatin1String("com") || how == QLatin1String("with") || how == QLatin1String("con") || how == QLatin1String("avec") || how.contains(QLatin1String("entra"));
        const QString where = madeBy ? QStringLiteral("?f wdt:P57 ?p") : playedBy ? QStringLiteral("?f wdt:P161 ?p") : QStringLiteral("?f (wdt:P161|wdt:P57) ?p");
        // In the catalogs' own lists of who is in each title (three names
        // and the director), for when Wikidata does not answer.
        auto catalogs = [this, j, name, other, title] {
            const QStringList want = other.isEmpty() ? QStringList{tidy(name)} : QStringList{tidy(name), tidy(other)};
            collect(j->want, 4, [want](const QVariantMap &m) {
                const QString who = QLatin1Char(' ') + tidy((list(m.value("cast")) + list(m.value("director"))).join(QLatin1Char(' '))) + QLatin1Char(' ');
                return std::all_of(want.begin(), want.end(), [&who](const QString &w) { return who.contains(QLatin1Char(' ') + w + QLatin1Char(' ')); });
            }, [this, j, title](QVariantList items) {
                if (j->over)
                    return;
                if (!items.isEmpty())
                    return finish(j, title, {}, items);
                if (!category(j))
                    keywords(j);
            });
        };
        auto search = [this, j, title, catalogs](const QStringList &people, const QString &how) {
            if (people.isEmpty())
                return catalogs();
            fromWikidata(people.join(QLatin1Char(' ')), how, j->want, [this, j, title, catalogs](QVariantList items) {
                if (items.isEmpty())
                    return catalogs();
                finish(j, title, {}, items);
            });
        };
        m_tmdb->whoIs(name, [this, other, where, search, catalogs](const QStringList &people) {
            if (other.isEmpty())
                return search(people, where);
            m_tmdb->whoIs(other, [people, where, search, catalogs](const QStringList &more) {
                if (more.isEmpty())
                    return catalogs();
                search(people, QStringLiteral("VALUES ?q { %1 } ").arg(more.join(QLatin1Char(' '))) + where + QStringLiteral("; (wdt:P161|wdt:P57) ?q"));
            });
        });
        return true;
    }
    return false;
}

void LocalJimmy::fromWikidata(const QString &values, const QString &where, const Want &w, Items done)
{
    const QString query = QStringLiteral(
        "SELECT ?p ?id ?name (MIN(YEAR(?d)) AS ?y) (SAMPLE(?e) AS ?eps) (MAX(?n) AS ?s) WHERE { "
        "VALUES ?p { %1 } %2; wdt:P345 ?id; wikibase:sitelinks ?n; rdfs:label ?name. "
        "FILTER(LANG(?name) = \"en\" && ?n > 2 && STRSTARTS(?id, \"tt\")) "
        "OPTIONAL { ?f (wdt:P577|wdt:P580) ?d } OPTIONAL { ?f (wdt:P2437|wdt:P1113) ?e } "
        "} GROUP BY ?p ?id ?name ORDER BY DESC(?s) LIMIT 120").arg(values, where);
    m_tmdb->sparql(query, [w, done](const QJsonArray &rows) {
        // Several people may have the name: the one with the best known work.
        QString who;
        QVariantList items;
        for (const QJsonValue &r : rows) {
            auto of = [&r](const char *k) { return r[QLatin1String(k)]["value"].toString(); };
            if (who.isEmpty())
                who = of("p");
            if (of("p") != who || !of("id").startsWith(QLatin1String("tt")))
                continue;
            const QString id = of("id");
            QVariantMap m{{"id", id}, {"type", of("eps").isEmpty() ? "movie" : "series"}, {"name", of("name")},
                          {"releaseInfo", of("y")}, {"poster", QStringLiteral("https://images.metahub.space/poster/small/%1/img").arg(id)}};
            Want only = w;
            only.genres.clear();
            only.without.clear();
            only.minutes = 0;
            if (only.fits(m))
                items << m;
        }
        done(items);
    });
}

// ---------------------------------------------------------------- lists

void LocalJimmy::collect(const Want &w, int pages, std::function<bool(const QVariantMap &)> keep, Items done)
{
    struct State {
        QList<QVariantList> pages;
        int left = 0;
        bool over = false;
    };
    struct Page {
        QString addon, type, id, genre;
        int skip;
    };
    QList<Page> jobs;
    const QVariantList installed = m_addons->addons();
    const bool cinemeta = std::any_of(installed.begin(), installed.end(), [](const QVariant &a) { return a.toMap().value("transportUrl").toString() == kCinemeta; });
    const int now = QDate::currentDate().year();
    for (const QString &type : w.types()) {
        if (!cinemeta) {
            // Another add-on's catalogs, then.
            for (const QVariant &c : m_addons->boardCatalogs(type, w.genres.value(0)).mid(0, 2))
                jobs << Page{c.toMap().value("addon").toString(), type, c.toMap().value("id").toString(), w.genres.value(0), 0};
        } else if (w.from && w.genres.isEmpty() && w.to - w.from < 12) {
            // Years only: the year catalog, newest first.
            for (int y = qMin(w.to, now); y >= w.from; --y)
                jobs << Page{kCinemeta, type, QStringLiteral("year"), QString::number(y), 0};
        } else {
            // The best: of what many have seen, by rating. (The catalog by
            // rating is full of films just out, with a handful of votes.)
            const QString id = QStringLiteral("top");
            if (w.sort == QLatin1String("imdbRating"))
                pages = qMax(pages, 7);
            const QStringList genres = w.genres.isEmpty() ? QStringList{QString()} : w.genres;
            for (const QString &g : genres)
                for (int p = 0; p < pages; ++p)
                    jobs << Page{kCinemeta, type, id, g, p * 50};
        }
    }
    auto st = std::make_shared<State>();
    st->pages.resize(jobs.size());
    st->left = int(jobs.size());
    auto end = [st, w, keep, done] {
        if (std::exchange(st->over, true))
            return;
        QVariantList both, some;
        QSet<QString> seen;
        for (const QVariantList &page : std::as_const(st->pages))
            for (const QVariant &v : page) {
                const QVariantMap m = v.toMap();
                const QString id = m.value("id").toString();
                if (seen.contains(id) || !w.fits(m) || !keep(m))
                    continue;
                if (w.sort == QLatin1String("imdbRating") && (ratingOf(m) < 7 || (!w.from && yearOf(m) >= QDate::currentDate().year())))
                    continue;
                seen.insert(id);
                // "comédia romântica": those that are both come first.
                const QStringList g = genresOf(m);
                const bool all = std::all_of(w.genres.begin(), w.genres.end(), [&g](const QString &x) { return g.contains(x); });
                (all ? both : some) << v;
            }
        if (w.sort == QLatin1String("imdbRating"))
            for (QVariantList *l : {&both, &some})
                std::stable_sort(l->begin(), l->end(), [](const QVariant &a, const QVariant &b) { return ratingOf(a.toMap()) > ratingOf(b.toMap()); });
        done(both.size() >= 12 ? both : both + some);
    };
    if (jobs.isEmpty()) {
        QTimer::singleShot(0, this, end);
        return;
    }
    for (int i = 0; i < jobs.size(); ++i) {
        const Page &p = jobs[i];
        m_addons->loadCatalog(p.addon, p.type, p.id, p.skip, [st, i, end](QVariantList items) {
            st->pages[i] = items;
            if (--st->left == 0)
                end();
        }, p.genre);
    }
    QTimer::singleShot(9000, this, end);
}

// A subject: the well-known titles about it, then those with it in the name.
bool LocalJimmy::subject(const Ptr &j)
{
    const auto topic = std::find_if(topics().begin(), topics().end(), [&](const Topic &x) { return has(x.re, j->want.text); });
    if (topic == topics().end())
        return false;
    // The person's own word for it, for the list's name.
    QString word;
    for (const QString &w : j->q.split(QLatin1Char(' ')))
        if (word.isEmpty() && w.size() > 2 && has(topic->re, tidy(w)))
            word = w;
    word.remove(rx("[?!.,«»\"]+"));
    if (!word.isEmpty())
        word[0] = word[0].toUpper();
    Want rest = j->want;
    rest.genres.clear();
    rest.minutes = 0;
    QStringList name{word, describe(rest)};
    name.removeAll(QString());

    struct State {
        QList<QVariantList> buckets;
        QSet<QString> seen;
        int left = 0;
        bool over = false;
    };
    auto st = std::make_shared<State>();
    const QStringList queries = topic->titles + topic->words;
    const qsizetype known = topic->titles.size();
    st->buckets.resize(queries.size());
    st->left = int(queries.size());
    const QString title = name.join(QStringLiteral(" · "));
    auto end = [this, j, st, known, title] {
        if (std::exchange(st->over, true) || j->over)
            return;
        QVariantList items, more;
        for (qsizetype k = 0; k < st->buckets.size(); ++k)
            (k < known ? items : more) += st->buckets[k];
        items += more;
        if (!items.isEmpty())
            return finish(j, title, {}, items);
        if (!category(j))
            keywords(j);
    };
    for (qsizetype k = 0; k < queries.size(); ++k) {
        const QString want = tidy(queries[k]);
        // "Hachi: A Dog's Tale": searched as "Hachi", matched whole.
        m_addons->searchQuick(k < known ? queries[k].section(QLatin1Char(':'), 0, 0) : queries[k], j->want.type,
            [st, k, known, want, rest](QVariantList items) {
                for (const QVariant &v : items) {
                    const QVariantMap m = v.toMap();
                    const QString id = m.value("id").toString();
                    if (st->seen.contains(id) || !rest.fits(m) || (m.value("type") != "movie" && m.value("type") != "series"))
                        continue;
                    const QString n = tidy(m.value("name").toString()) + QLatin1Char(' ');
                    if (k < known ? !n.startsWith(want + QLatin1Char(' ')) || st->buckets[k].size() >= 2
                                  : !(QLatin1Char(' ') + n).contains(QLatin1Char(' ') + want))
                        continue;
                    st->seen.insert(id);
                    st->buckets[k] << v;
                }
            },
            [st, end] { if (--st->left == 0) end(); });
    }
    QTimer::singleShot(9000, this, end);
    return true;
}

bool LocalJimmy::category(const Ptr &j)
{
    if (!j->want.any())
        return false;
    if (j->want.nation >= 0)
        for (QString w : j->q.split(QLatin1Char(' ')))
            if (j->want.nationWord.isEmpty() && has(nations()[j->want.nation].re, tidy(w))) {
                w.remove(rx("[?!.,«»\"]+"));
                w[0] = w[0].toUpper();
                j->want.nationWord = w;
            }
    const Want w = j->want;
    const QString title = describe(w);
    auto fromCatalogs = [this, j, w, title] {
        const char *country = w.nation >= 0 ? nations()[w.nation].name : nullptr;
        collect(w, w.from || w.minutes || country || !w.without.isEmpty() ? 5 : 2, [country](const QVariantMap &m) {
            return !country || m.value("country").toString().contains(QLatin1String(country));
        }, [this, j, title, w](QVariantList items) {
            if (j->over)
                return;
            if (items.isEmpty())
                return keywords(j);
            finish(j, title, w.mood ? t("jimmyMood") : QString(), items);
        });
    };
    if (w.nation < 0)
        return fromCatalogs(), true;
    // Films of a country: few are in the catalogs, Wikidata knows them all.
    QString where = QStringLiteral("?f wdt:P495 ?p");
    static const QHash<QString, QString> items{{"Comedy", "Q157443"}, {"Horror", "Q200092"}, {"Drama", "Q130232"}, {"Action", "Q188473"},
                                               {"Romance", "Q1054574"}, {"Animation", "Q202866"}, {"Documentary", "Q93204"}, {"Sci-Fi", "Q471839"},
                                               {"Crime", "Q959790"}, {"Thriller", "Q2484376"}, {"War", "Q369747"}, {"Fantasy", "Q157394"}};
    if (!w.genres.isEmpty() && items.contains(w.genres.first()))
        where += QStringLiteral("; wdt:P136 wd:") + items.value(w.genres.first());
    fromWikidata(QStringLiteral("wd:") + QLatin1String(nations()[w.nation].item), where, w, [this, j, title, fromCatalogs](QVariantList found) {
        if (j->over)
            return;
        if (found.size() < 3)
            return fromCatalogs();
        finish(j, title, {}, found);
    });
    return true;
}

// ---------------------------------------------------------------- the rest

void LocalJimmy::wikipedia(const QString &words, std::function<void(QString, QString)> done)
{
    const QString lang = m_i18n->language().section(QLatin1Char('-'), 0, 0);
    QUrl u(Tmdb::wikipediaApi(lang));
    u.setQuery(QUrlQuery{{"action", "query"}, {"format", "json"}, {"formatversion", "2"}, {"generator", "search"},
                         {"gsrsearch", QString::fromLatin1(QUrl::toPercentEncoding(words))}, {"gsrlimit", "4"},
                         {"prop", "extracts|pageprops"}, {"ppprop", "disambiguation"}, {"exintro", "1"},
                         {"explaintext", "1"}, {"exlimit", "max"}});
    m_tmdb->getJson(u, [done](bool, const QJsonObject &o) {
        QString name, text;
        int best = 1000;
        for (const QJsonValue &p : o["query"]["pages"].toArray()) {
            const QString extract = p["extract"].toString().simplified();
            if (p["index"].toInt() < best && extract.size() > 40 && !p["pageprops"].toObject().contains("disambiguation")) {
                best = p["index"].toInt();
                name = p["title"].toString();
                text = extract;
            }
        }
        static const QRegularExpression brackets(QStringLiteral("\\s*(\\([^()]*\\)|\\[[^\\[\\]]*\\])"));
        for (qsizetype before = -1; before != text.size();) {
            before = text.size();
            text.remove(brackets);
        }
        done(name, shorter(text, 520));
    });
}

// A question about anything: what Wikipedia says.
bool LocalJimmy::question(const Ptr &j)
{
    // Only the words that matter.
    static const QSet<QString> skip{
        "quem", "qual", "quais", "quando", "onde", "aonde", "porque", "porquê", "como", "quanto", "quanta", "quantos", "quantas", "que", "o", "a", "os", "as", "e", "é",
        "foi", "eram", "era", "são", "sao", "sabes", "diz", "me", "dizme", "explica", "por", "um", "uma", "se", "tem", "ha", "há", "jimmy", "no", "na", "em", "ao", "sobre", "fala",
        "who", "what", "which", "when", "where", "why", "how", "is", "are", "was", "were", "the", "an", "does", "do", "did", "tell", "about", "many", "much",
        "quien", "cual", "cuando", "donde", "cuantos", "es", "el", "la", "los", "las", "un", "una", "por", "qué", "cuál", "quién", "dónde", "cuándo",
        "qui", "quel", "quelle", "quand", "ou", "où", "pourquoi", "comment", "combien", "est", "le", "les", "ce", "une", "des", "estão", "estao", "fica", "nasceu", "anos"};
    QStringList words;
    QString clean = j->q;
    clean.remove(rx("[?!«»\"“”;:]+"));
    for (const QString &w : clean.split(QLatin1Char(' '), Qt::SkipEmptyParts))
        if (!skip.contains(w.toLower()))
            words << w;
    // (Left with "de"/"da" at an end.)
    static const QSet<QString> joins{"de", "da", "do", "das", "dos", "of", "in", "del", "du"};
    while (!words.isEmpty() && joins.contains(words.first().toLower()))
        words.removeFirst();
    while (!words.isEmpty() && joins.contains(words.last().toLower()))
        words.removeLast();
    if (words.isEmpty())
        return false;
    wikipedia(words.join(QLatin1Char(' ')), [this, j](const QString &name, const QString &text) {
        if (j->over)
            return;
        if (text.isEmpty())
            return keywords(j);
        // What there is to watch about it, too.
        m_addons->searchQuick(name.section(QStringLiteral(" ("), 0, 0), {}, [j](QVariantList items) {
            j->extra += items.mid(0, 10);
        }, [this, j, name, text] {
            QVariantList close;
            const QString want = bare(name.section(QStringLiteral(" ("), 0, 0));
            for (const QVariant &v : std::as_const(j->extra))
                if (tidy(v.toMap().value("name").toString()).contains(want))
                    close << v;
            finish(j, name, t("jimmyWiki").arg(text, name), close);
        });
        QTimer::singleShot(4000, this, [this, j, name, text] { finish(j, name, t("jimmyWiki").arg(text, name)); });
    });
    return true;
}

// Titles with the words that matter in them.
void LocalJimmy::keywords(const Ptr &j)
{
    static const QSet<QString> skip{
        "filme", "filmes", "serie", "series", "movie", "movies", "film", "films", "pelicula", "peliculas", "quero", "queria", "ver", "apetece", "algo", "alguma", "coisa", "para", "com", "sem",
        "que", "uma", "uns", "umas", "dos", "das", "por", "favor", "jimmy", "sobre", "mostra", "mostrar", "recomenda", "sugere", "gosto", "hoje", "noite", "agora", "tenha", "seja", "muito", "mais",
        "the", "and", "about", "with", "for", "watch", "want", "something", "quem", "qual", "quando", "onde", "como", "porque", "quais", "bom", "boa", "fala", "diz", "pode", "podes", "tem", "nao", "sim", "este", "esta", "isto", "num", "numa", "pelo", "pela"};
    QStringList words;
    for (const QString &w : j->s.split(QLatin1Char(' ')))
        if (w.size() > 2 && !skip.contains(w))
            words << w;
    if (words.isEmpty() || words.size() > 8)
        return popular(j);
    struct State {
        QVariantList hits;
        int left = 0;
        bool over = false;
    };
    auto st = std::make_shared<State>();
    QStringList queries{words.join(QLatin1Char(' '))};
    if (words.size() > 1)
        queries << words;
    st->left = int(queries.size());
    auto end = [this, j, st, words] {
        if (std::exchange(st->over, true) || j->over)
            return;
        if (st->hits.isEmpty())
            return popular(j);
        const QString sorry = j->asked ? t("jimmyDontKnow") : QString();
        std::stable_sort(st->hits.begin(), st->hits.end(), [&words](const QVariant &a, const QVariant &b) {
            auto score = [&words](const QVariant &v) {
                const QString n = tidy(v.toMap().value("name").toString());
                int s = 0;
                for (const QString &w : words)
                    s += n.contains(w);
                return s;
            };
            return score(a) > score(b);
        });
        finish(j, t("jimmyWords").arg(words.join(QLatin1Char(' '))), sorry, st->hits.mid(0, 40));
    };
    const Want w = j->want;
    for (const QString &q : queries)
        m_addons->searchQuick(q, w.type, [st, words, w](QVariantList items) {
            for (const QVariant &v : items) {
                const QString n = QLatin1Char(' ') + tidy(v.toMap().value("name").toString());
                const bool named = std::any_of(words.begin(), words.end(), [&n](const QString &x) { return n.contains(QLatin1Char(' ') + x); });
                if (named && w.fits(v.toMap()))
                    st->hits << v;
            }
        }, [st, end] { if (--st->left == 0) end(); });
    QTimer::singleShot(7000, this, end);
}

// Nothing fits: what people watch most (or a surprise, if that was asked).
void LocalJimmy::popular(const Ptr &j)
{
    const bool asked = has(surprise(), j->s);
    Want w = j->want;
    w.sort = asked ? QStringLiteral("imdbRating") : QStringLiteral("top");
    w.genres.clear();
    collect(w, asked ? 5 : 1, [asked](const QVariantMap &m) { return !asked || ratingOf(m) >= 7.4; }, [this, j, asked](QVariantList items) {
        if (j->over)
            return;
        if (items.isEmpty())
            return finish(j, {}, t("jimmyNothing"), {}, true);
        if (asked) {
            for (qsizetype i = items.size() - 1; i > 0; --i)
                items.swapItemsAt(i, QRandomGenerator::global()->bounded(i + 1));
            return finish(j, t("jimmySurpriseTitle"), t("jimmySurprise"), items.mid(0, 30));
        }
        finish(j, t("cat_top"), t(j->asked ? "jimmyDontKnow" : "jimmyPopular"), items, true);
    });
}
