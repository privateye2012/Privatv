#pragma once
#include <QObject>

// Android TV has no yt-dlp, so a title's background trailer plays in
// YouTube's own embedded player: a WebView over the page's picture
// (android/src/pt/jimmy/tv/JimmyTrailer.java). It never takes the focus:
// the remote stays with the app. Elsewhere "available" is false and
// BackTrailer.qml plays it with mpv.
class WebTrailer : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool available READ available CONSTANT)

public:
    explicit WebTrailer(QObject *parent = nullptr);
    bool available() const;
    // Loads it hidden; "started" says it is on screen. Pixels of the screen.
    Q_INVOKABLE void play(const QString &key, int x, int y, int width, int height, int volume);
    Q_INVOKABLE void stop();

signals:
    void started(const QString &key);
    void ended(const QString &key);
    void failed(const QString &key);

public slots:
    void event(const QString &key, const QString &what);   // from Java
};
