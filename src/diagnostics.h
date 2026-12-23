#pragma once
#include <QNetworkAccessManager>
#include <QObject>
#include <QStringList>

// What a person can read on the screen when something does not work on a
// device we cannot reach (a phone, a TV box): the app's last messages and a
// test of the network and of the pictures. Settings → About → Diagnostics.
class Diagnostics : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString log READ log NOTIFY logChanged)
public:
    explicit Diagnostics(QObject *parent = nullptr);
    static void install();                  // catch the app's messages from the start
    // Notes in the log (and in a file, for when the app had to be killed)
    // that the app stopped answering, and whether it was drawing the video.
    static void watchForFreezes();
    static void drawingVideo(bool on);      // from the render thread
    // Notes where the app was when it closed by itself (a crash), in the
    // same file: the next start shows it in the log.
    static void watchForCrashes();
    QString log() const;

    // TLS support, Qt version, platform: one line each.
    Q_INVOKABLE QString environment() const;
    // Fetches the address with a plain network manager and reports the
    // answer through tested(url, text): HTTP code, size, picture size.
    Q_INVOKABLE void test(const QString &url);

signals:
    void logChanged();
    void tested(const QString &url, const QString &text);

private:
    QNetworkAccessManager *m_nam = nullptr;
};
