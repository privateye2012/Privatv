#pragma once
#include <QJSEngine>
#include <QJSValue>
#include <QPointer>

// What QML reads all the time (the texts, the settings, the library's lists).
// Given as a QVariantMap, every single read ("I18n.s.home") made a new
// JavaScript object with all the 900 texts in it: most of the work of a menu
// on a slow box. Made once here, and again only after a change.
class JsCopy
{
public:
    void setEngine(QJSEngine *e) { m_engine = e; }
    void clear() { m_value = QJSValue(); }
    template<typename Make> QJSValue get(Make make) const
    {
        if (m_value.isUndefined() && m_engine)
            m_value = m_engine->toScriptValue(make());
        return m_value;
    }

private:
    QPointer<QJSEngine> m_engine;
    mutable QJSValue m_value;
};
