#pragma once
#include <QObject>
#include <QVariantMap>

// The TV's own home screen (Android TV / Google TV): "Continue watching" and
// JIMMY's rows there (android/src/pt/jimmy/tv/JimmyHome.java). What goes in
// is chosen by TvHomeFeed.qml.
class TvHome : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool available READ available CONSTANT)

public:
    using QObject::QObject;
    bool available() const;
    Q_INVOKABLE void update(const QVariantMap &feed);
};
