#pragma once
#include <QObject>
#include <QStringList>
#include <QTimer>
#include <functional>

class Settings;
class QNetworkAccessManager;

// Looks on GitHub (the git remote the box was installed from) for a newer
// version and installs it from inside the app: deploy/update.sh runs as its
// own systemd unit, so it survives the app being restarted at the end. The
// app itself comes ready made (.github/workflows/box.yml, deploy/app.sh).
// On Android: the newest release of the repo (tag android-<build>, built by
// .github/workflows/android.yml) has an APK for each processor; it is
// downloaded and handed to Android's installer.
//
// state: ""          not checked yet
//        checking    asking GitHub
//        latest      up to date
//        preparing   there is a new version, not ready to download yet
//        available   a new version can be installed
//        updating    downloading / building (step, progress)
//        failed      the update did not work (detail: the end of the log)
//        error       could not ask GitHub (no internet, not a git folder)
class Updater : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString state READ state NOTIFY changed)
    Q_PROPERTY(QString step READ step NOTIFY changed)
    Q_PROPERTY(int progress READ progress NOTIFY changed)     // 0-100, -1 unknown
    Q_PROPERTY(QString detail READ detail NOTIFY changed)
    Q_PROPERTY(bool canUpdate READ canUpdate CONSTANT)          // installed as a service
    Q_PROPERTY(QString version READ version NOTIFY changed)    // short id of what runs now
public:
    explicit Updater(Settings *settings, QObject *parent = nullptr);

    QString state() const { return m_state; }
    QString step() const { return m_step; }
    int progress() const { return m_progress; }
    QString detail() const { return m_detail; }
    bool canUpdate() const;
    QString version() const { return m_local.left(7); }

    // manual = asked in the settings: no popup, the answer shows there.
    Q_INVOKABLE void check(bool manual = false);
    Q_INVOKABLE void update();
    // "Mais tarde": do not offer this version again on its own.
    Q_INVOKABLE void later();

signals:
    void changed();
    void offer();          // show the "new version" popup
    void finished();       // the app was just updated (shown after the restart)

private:
    void run(const QStringList &args, std::function<void(int, QString)> done);
    void setState(const QString &s);
    void poll();
    void whenReady();
    void failWithLog(const QString &why);
    void checkFromNote();
    QString stateNow() const;
    void seen();
    static QString findSource();
    static QString installedCommit();

    Settings *m_settings;
    QString m_src;
    QString m_state, m_step, m_detail, m_local, m_remote;
    int m_progress = -1;
    bool m_manual = false;
    bool m_pending = false;   // the folder is ahead of what runs (an update stopped half way)
    int m_polls = 0;
    QTimer m_checkTimer, m_pollTimer;
    QNetworkAccessManager *m_nam = nullptr;
    QString m_apkUrl, m_apkSha;
    void checkAndroid();
    void updateAndroid();
};
