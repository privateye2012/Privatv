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
    // The player, ready and hidden. Pixels of the screen.
    // full: a trailer of its own on the whole screen (TrailerPage.qml), with
    // YouTube's controls when touch is true, rather than one behind a page.
    Q_INVOKABLE void prepare(int x, int y, int width, int height, bool full = false, bool touch = false);
    // "toggle" (play/pause), "back" or "forward" (10 s).
    Q_INVOKABLE void command(const QString &what);
    // Loads one ahead, hidden; reveal() shows it ("started" when it is on
    // screen). subtitles: the settings' languages ("por,pt,pt-PT,pob,pb"),
    // or "" for none.
    Q_INVOKABLE void load(const QString &key, int volume, const QString &subtitles);
    Q_INVOKABLE void reveal();
    Q_INVOKABLE void stop();
    Q_INVOKABLE void release();          // and frees the player's memory
    // Those languages as YouTube names them ("pt-PT,pt,pt-BR").
    Q_INVOKABLE static QString captionLanguages(const QString &subtitles);

signals:
    void started(const QString &key);
    void ended(const QString &key);
    void failed(const QString &key);

public slots:
    void event(const QString &key, const QString &what);   // from Java
};
