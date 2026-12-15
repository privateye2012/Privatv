#include "aiassistant.h"
#include "addonmanager.h"
#include "settings.h"

#include <QJSEngine>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QRegularExpression>
#include <QTimer>
#include <memory>

// Every one of these speaks the OpenAI "chat completions" API.
QList<AiAssistant::Provider> AiAssistant::all()
{
    return {
        // Pollinations stopped answering without a key (Dec 2026): "free" is now
        // Jimmy's own understanding, in the app (genres, decades, films or
        // series), with no outside service. See SearchPage.understand().
        {"free", "Jimmy, sem chave (no aparelho)", "", "", "", false},
        {"gemini", "Google Gemini (grátis com chave)",
         "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
         "gemini-2.5-flash", "aistudio.google.com/apikey", true},
        {"groq", "Groq (grátis com chave)", "https://api.groq.com/openai/v1/chat/completions",
         "llama-3.3-70b-versatile", "console.groq.com/keys", true},
        {"deepseek", "DeepSeek", "https://api.deepseek.com/chat/completions",
         "deepseek-chat", "platform.deepseek.com/api_keys", true},
        {"custom", "Outro (compatível com OpenAI)", "", "", "", true},
    };
}

AiAssistant::AiAssistant(Settings *settings, AddonManager *addons, QNetworkAccessManager *nam, QObject *parent)
    : QObject(parent), m_settings(settings), m_addons(addons), m_nam(nam)
{
    connect(m_settings, &Settings::valueChanged, this, [this](const QString &key) {
        if (key.startsWith(QLatin1String("ai")))
            emit enabledChanged();
    });
}

QVariantList AiAssistant::providers() const
{
    QVariantList out{QVariantMap{{"value", "off"}, {"label", "Desligado"}, {"needsKey", false}}};
    for (const Provider &p : all())
        out << QVariantMap{{"value", p.id}, {"label", p.label}, {"needsKey", p.needsKey},
                           {"model", p.model}, {"keyUrl", p.keyUrl}};
    return out;
}

AiAssistant::Provider AiAssistant::current() const
{
    const QString id = m_settings->value("aiProvider").toString();
    for (Provider p : all()) {
        if (p.id != id)
            continue;
        const QString model = m_settings->value("aiModel").toString().trimmed();
        if (!model.isEmpty())
            p.model = model;
        if (p.id == QLatin1String("custom"))
            p.url = m_settings->value("aiUrl").toString().trimmed();
        return p;
    }
    return {};
}

bool AiAssistant::enabled() const
{
    const Provider p = current();
    if (p.id.isEmpty() || p.url.isEmpty() || p.model.isEmpty())
        return false;
    return !p.needsKey || p.id == QLatin1String("custom")
           || !m_settings->value("aiKey").toString().trimmed().isEmpty();
}

static QString languageName(const QString &code)
{
    if (code == QLatin1String("pt-PT")) return QStringLiteral("português de Portugal");
    if (code == QLatin1String("pt-BR")) return QStringLiteral("português do Brasil");
    if (code.startsWith(QLatin1String("es"))) return QStringLiteral("español");
    if (code.startsWith(QLatin1String("fr"))) return QStringLiteral("français");
    return QStringLiteral("English");
}

// Lower case, no accents, only letters and digits.
static QString plain(const QString &s)
{
    const QString d = s.normalized(QString::NormalizationForm_D).toLower();
    QString out;
    for (const QChar c : d) {
        if (c.category() == QChar::Mark_NonSpacing)
            continue;
        out += c.isLetterOrNumber() ? c : QChar(' ');
    }
    return out.simplified();
}

// The models sometimes wrap the JSON in ``` or add a sentence around it.
static QJsonObject jsonIn(const QString &text)
{
    const int a = text.indexOf(QLatin1Char('{'));
    const int b = text.lastIndexOf(QLatin1Char('}'));
    const int la = text.indexOf(QLatin1Char('['));
    if (la >= 0 && (a < 0 || la < a)) {
        const int lb = text.lastIndexOf(QLatin1Char(']'));
        const QJsonDocument d = QJsonDocument::fromJson(text.mid(la, lb - la + 1).toUtf8());
        if (d.isArray())
            return QJsonObject{{"items", d.array()}};
    }
    if (a < 0 || b < a)
        return {};
    return QJsonDocument::fromJson(text.mid(a, b - a + 1).toUtf8()).object();
}

void AiAssistant::suggest(const QString &request, const QJSValue &callback)
{
    QJSValue cb = callback;
    suggest(request, std::function<void(QVariantMap)>([this, cb](const QVariantMap &r) mutable {
        if (cb.isCallable() && m_engine)
            cb.call({m_engine->toScriptValue(r)});
    }));
}

void AiAssistant::suggest(const QString &request, std::function<void(QVariantMap)> done)
{
    const Provider p = current();
    if (!enabled()) {
        done({{"ok", false}, {"error", p.id.isEmpty() ? "off" : "key"}});
        return;
    }
    const QString lang = m_settings->value("contentLanguage").toString().isEmpty()
                             ? QStringLiteral("pt-PT") : m_settings->value("contentLanguage").toString();
    const QString system = QStringLiteral(
        "És um especialista em cinema e séries que ajuda a escolher o que ver numa TV. "
        "O utilizador diz o que lhe apetece ver. Responde APENAS com JSON, sem mais texto, assim: "
        "{\"title\": \"título curto para esta lista, em %1\", \"items\": [{\"title\": \"título original\", "
        "\"localTitle\": \"título em %1 se existir\", \"year\": 2010, \"type\": \"movie\" ou \"series\", "
        "\"why\": \"uma frase curta em %1 a dizer porque encaixa\"}]}. "
        "Dá entre 30 e 40 títulos que existem mesmo e encaixam no pedido (nunca inventes nem acrescentes "
        "títulos que não encaixam só para chegar ao número: se o pedido for muito específico, dá só os que "
        "encaixam), sem repetir, dos mais conhecidos e bem avaliados primeiro. A frase do why tem no máximo "
        "12 palavras. Se pedir só filmes, só filmes; se pedir séries, só séries; se não disser, "
        "podes misturar. O ano é o da estreia.").arg(languageName(lang));

    QJsonObject body{{"model", p.model},
                     {"temperature", 0.6},
                     {"messages", QJsonArray{QJsonObject{{"role", "system"}, {"content", system}},
                                             QJsonObject{{"role", "user"}, {"content", request.left(500)}}}}};
    // Asks for clean JSON where the service supports it.
    if (p.id != QLatin1String("free"))
        body["response_format"] = QJsonObject{{"type", "json_object"}};

    QNetworkRequest req{QUrl(p.url)};
    req.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
    const QString key = m_settings->value("aiKey").toString().trimmed();
    if (!key.isEmpty() && p.needsKey)
        req.setRawHeader("Authorization", "Bearer " + key.toUtf8());
    req.setTransferTimeout(60000);   // free services can be slow

    QNetworkReply *reply = m_nam->post(req, QJsonDocument(body).toJson(QJsonDocument::Compact));
    connect(reply, &QNetworkReply::finished, this, [this, reply, done] {
        reply->deleteLater();
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QByteArray data = reply->readAll();
        if (status == 401 || status == 403) {
            done({{"ok", false}, {"error", "key"}});
            return;
        }
        if (reply->error() != QNetworkReply::NoError) {
            qWarning("AI: %s %s", qPrintable(reply->errorString()), data.left(300).constData());
            done({{"ok", false}, {"error", "network"}});
            return;
        }
        const QJsonObject o = QJsonDocument::fromJson(data).object();
        QString text = o["choices"].toArray().first().toObject()["message"].toObject()["content"].toString();
        if (text.isEmpty())
            text = QString::fromUtf8(data);   // some free services answer with the text only
        const QJsonObject answer = jsonIn(text);
        const QVariantList wanted = answer["items"].toArray().toVariantList();
        if (wanted.isEmpty()) {
            qWarning("AI: unexpected answer: %s", qPrintable(text.left(300)));
            done({{"ok", false}, {"error", "answer"}});
            return;
        }
        resolve(answer["title"].toString(), wanted, done);
    });
}

// Finds each suggested title in the add-ons (with posters and an id that
// plays), keeping the AI's order. Titles that are not found are left out.
void AiAssistant::resolve(const QString &title, const QVariantList &wanted, std::function<void(QVariantMap)> done)
{
    struct Slot {
        QVariantMap want;
        QVariantMap best;
        int score = 0;
    };
    struct State {
        QList<Slot> entries;
        int pending = 0;
        bool finished = false;
    };
    auto st = std::make_shared<State>();
    for (const QVariant &w : wanted.mid(0, 40))
        if (!w.toMap().value("title").toString().isEmpty())
            st->entries.append(Slot{w.toMap(), {}, 0});

    // The titles found, in the AI's order, with posters and names in the
    // chosen language (TMDB only for these few, not for every result).
    auto finish = [this, st, title, done] {
        if (st->finished)
            return;
        st->finished = true;
        QVariantList items, whys;
        QSet<QString> seen;
        for (const Slot &s : st->entries) {
            if (s.best.isEmpty() || seen.contains(s.best["id"].toString()))
                continue;
            seen.insert(s.best["id"].toString());
            items << s.best;
            whys << s.want["why"];
        }
        if (items.isEmpty()) {
            done({{"ok", false}, {"error", "none"}, {"title", title}, {"items", items}});
            return;
        }
        m_addons->enrich(items, [title, whys, done](QVariantList out) {
            for (int i = 0; i < out.size() && i < whys.size(); ++i) {
                QVariantMap m = out[i].toMap();
                m["why"] = whys[i].toString();
                out[i] = m;
            }
            done({{"ok", true}, {"error", ""}, {"title", title}, {"items", out}});
        });
    };

    if (st->entries.isEmpty()) {
        QTimer::singleShot(0, this, finish);
        return;
    }
    st->pending = int(st->entries.size());
    for (int i = 0; i < st->entries.size(); ++i) {
        const QVariantMap w = st->entries[i].want;
        const QString original = w["title"].toString();
        const QString wantType = w["type"].toString() == QLatin1String("series") ? "series" : "movie";
        const int year = w["year"].toInt();
        const QStringList names{plain(original), plain(w["localTitle"].toString())};
        m_addons->searchQuick(original, wantType,
            [st, i, wantType, year, names](QVariantList found) {
                Slot &slot = st->entries[i];
                for (const QVariant &v : found) {
                    const QVariantMap m = v.toMap();
                    const QString name = plain(m["name"].toString());
                    int score = 0;
                    for (const QString &n : names) {
                        if (n.isEmpty())
                            continue;
                        if (name == n)
                            score = qMax(score, 12);
                        else if (name.contains(n) || n.contains(name))
                            score = qMax(score, 5);
                    }
                    if (score == 0)
                        continue;
                    const int y = m.value("releaseInfo", m["year"]).toString().left(4).toInt();
                    if (year && y && qAbs(y - year) <= 1)
                        score += 8;
                    else if (year && y)
                        score -= 6;          // same name, another film (remake)
                    if (m["type"].toString() == wantType)
                        score += 2;
                    if (score >= 10 && score > slot.score) {
                        slot.score = score;
                        slot.best = m;
                    }
                }
            },
            [st, finish] {
                if (--st->pending == 0)
                    finish();
            });
    }
    // A slow catalog never holds the list back for long.
    QTimer::singleShot(20000, this, finish);
}
