#pragma once
#include <QDateTime>
#include <QHash>
#include <QObject>
#include <QVariantList>
#include <QVector>
#include <QSet>
#include <functional>

class QNetworkAccessManager;
class Settings;

// Live TV from M3U playlists, with the programme guide from an XMLTV
// (EPG) file. Both can be web addresses or files on the box.
class Iptv : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList groups READ groups NOTIFY channelsChanged)
    Q_PROPERTY(int channelCount READ channelCount NOTIFY channelsChanged)
    Q_PROPERTY(bool loading READ loading NOTIFY loadingChanged)
    Q_PROPERTY(bool epgLoaded READ epgLoaded NOTIFY epgChanged)
    Q_PROPERTY(QString error READ error NOTIFY loadingChanged)

public:
    struct Channel {
        QString name, url, logo, group, tvgId;
        QStringList headers;
    };
    struct Programme {
        qint64 start, stop; // ms since epoch
        QString title, desc;
    };

    Iptv(Settings *settings, QNetworkAccessManager *nam, QObject *parent = nullptr);

    QVariantList groups() const;
    int channelCount() const { return int(m_channels.size()); }
    bool loading() const { return m_pending > 0; }
    bool epgLoaded() const { return !m_epg.isEmpty(); }
    QString error() const { return m_error; }

    Q_INVOKABLE void reload();
    Q_INVOKABLE QVariantList channels(const QString &group) const;
    Q_INVOKABLE QVariantMap nowNext(const QString &tvgId) const;
    Q_INVOKABLE QVariantList schedule(const QString &tvgId) const;

    // Exposed for tests.
    static QVector<Channel> parseM3u(const QByteArray &data, QString *epgUrl = nullptr);
    static QHash<QString, QVector<Programme>> parseXmltv(const QByteArray &xml, const QSet<QString> &wanted,
                                                         qint64 fromMs, qint64 toMs);
    static QByteArray maybeGunzip(const QByteArray &data);

signals:
    void channelsChanged();
    void loadingChanged();
    void epgChanged();

private:
    void fetch(const QString &location, std::function<void(QByteArray, QString)> done);
    void loadEpg(const QString &url);
    QVariantMap toVariant(const Channel &c) const;

    Settings *m_settings;
    QNetworkAccessManager *m_nam;
    QVector<Channel> m_channels;
    QHash<QString, QVector<Programme>> m_epg;
    int m_pending = 0;
    QString m_error;
    int m_generation = 0;
};
