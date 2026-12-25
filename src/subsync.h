#pragma once

#include <QObject>
#include <QPointer>
#include <QProcess>
#include <QElapsedTimer>
#include <QStringList>
#include <QTimer>
#include <QVector>
#include <memory>

class QNetworkAccessManager;
namespace Listen { struct Job; }

// Automatic subtitle sync by voice.
//
// Listens to a minute or two of the video's audio, finds where people
// are talking (voice activity), and slides the subtitle's lines over that
// until they line up best. Also tries the usual frame-rate mix-ups
// (23.976 / 24 / 25 fps), which make subtitles drift over time.
// The result is mpv's sub-delay (seconds) and sub-speed.
class SubSync : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool running READ running NOTIFY runningChanged)
    Q_PROPERTY(QString status READ status NOTIFY statusChanged)

public:
    explicit SubSync(QObject *parent = nullptr);

    bool running() const { return m_running; }
    QString status() const { return m_status; }

    // media: what mpv is playing (file or URL). subtitle: the subtitle file
    // or URL. position: where the video is now (seconds). headers: the ones
    // the film's address needs.
    Q_INVOKABLE void start(const QString &media, const QString &subtitle, double position, const QStringList &headers = {});
    Q_INVOKABLE void cancel();

    struct Result { bool ok; double delay; double speed; double confidence; };
    // The matching itself, kept separate so it can be tested on its own.
    // speech: one value per 10 ms frame from windowStart; cues in seconds.
    static Result match(const QVector<float> &speech, double windowStart,
                        const QVector<QPair<double, double>> &cues);
    static QVector<float> voiceActivity(const QByteArray &pcm16, int rate);
    static QVector<QPair<double, double>> parseSrt(const QString &text);

signals:
    void runningChanged();
    void statusChanged();
    // ok=false: message says why. delay/speed go straight to mpv.
    void finished(bool ok, double delay, double speed, const QString &message);

private:
    void setStatus(const QString &s);
    void fail(const QString &message);
    void tryFinish();
    void hearMore();
    void letGo();
    void audioCheck(int run);
    QProcess *ffmpeg(const QStringList &args);

    bool m_running = false;
    QString m_status;
    std::shared_ptr<Listen::Job> m_job;     // the sound, heard inside the app (Android)
    QTimer m_poll;
    QNetworkAccessManager *m_nam = nullptr;
    QPointer<QProcess> m_audio;             // or by the ffmpeg command (Linux)
    QPointer<QProcess> m_sub;
    QByteArray m_pcm;
    QString m_srt, m_subFile;
    bool m_audioDone = false;
    bool m_subDone = false;
    double m_windowStart = 0;
    int m_run = 0;
    QElapsedTimer m_started;
};
