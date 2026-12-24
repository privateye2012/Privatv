#include "i18n.h"
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>

static const struct { const char *code; const char *name; } kLanguages[] = {
    {"pt-PT", "Português"},
    {"en", "English"},
    {"es", "Español"},
    {"fr", "Français"},
};

I18n::I18n(QObject *parent) : QObject(parent)
{
    m_fallback = load(QStringLiteral("en"));
    setLanguage(QStringLiteral("pt-PT"));
}

QVariantList I18n::languages() const
{
    QVariantList out;
    for (const auto &l : kLanguages)
        out.append(QVariantMap{{"code", l.code}, {"name", l.name}});
    return out;
}

QVariantMap I18n::load(const QString &code) const
{
    QFile f(QStringLiteral(":/PrivaTV/i18n/%1.json").arg(code));
    if (!f.open(QIODevice::ReadOnly))
        return {};
    return QJsonDocument::fromJson(f.readAll()).object().toVariantMap();
}

void I18n::setLanguage(const QString &code)
{
    QVariantMap map = load(code);
    if (map.isEmpty())
        return;
    // Missing keys fall back to English so nothing shows up blank.
    for (auto it = m_fallback.begin(); it != m_fallback.end(); ++it)
        if (!map.contains(it.key()))
            map.insert(it.key(), it.value());
    m_language = code;
    m_strings = map;
    m_js.clear();
    emit languageChanged();
}

QString I18n::t(const QString &key) const
{
    return m_strings.value(key, key).toString();
}
