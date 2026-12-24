#pragma once
#include <QObject>
#include <QVariantList>
#include <QVariantMap>
#include "jscopy.h"

// Interface translations. Each language is a JSON file in i18n/.
// QML reads strings as I18n.s.key; when the language changes the map is
// replaced and every binding updates by itself.
class I18n : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QJSValue s READ js NOTIFY languageChanged)
    Q_PROPERTY(QString language READ language NOTIFY languageChanged)
    Q_PROPERTY(QVariantList languages READ languages CONSTANT)

public:
    explicit I18n(QObject *parent = nullptr);

    QVariantMap strings() const { return m_strings; }
    QJSValue js() const { return m_js.get([this] { return m_strings; }); }
    void setEngine(QJSEngine *e) { m_js.setEngine(e); }
    QString language() const { return m_language; }
    QVariantList languages() const;

    Q_INVOKABLE void setLanguage(const QString &code);
    Q_INVOKABLE QString t(const QString &key) const;

signals:
    void languageChanged();

private:
    QVariantMap load(const QString &code) const;
    QString m_language;
    QVariantMap m_strings;
    JsCopy m_js;
    QVariantMap m_fallback;
};
