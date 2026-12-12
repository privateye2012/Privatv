#include "iptv.h"
#include "settings.h"

#include <QFile>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QPointer>
#include <QRegularExpression>
#include <QSet>
#include <QThread>
#include <QTimeZone>
#include <QUrl>
#include <QXmlStreamReader>
#include <zlib.h>

Iptv::Iptv(Settings *settings, QNetworkAccessManager *nam, QObject *parent)
    : QObject(parent), m_settings(settings), m_nam(nam)
{
}

// ---------------------------------------------------------------- parsing

QByteArray Iptv::maybeGunzip(const QByteArray &data)
{
    if (data.size() < 2 || uchar(data[0]) != 0x1f || uchar(data[1]) != 0x8b)
        return data;
    z_stream zs{};
    if (inflateInit2(&zs, 16 + MAX_WBITS) != Z_OK)
        return {};
    zs.next_in = reinterpret_cast<Bytef *>(const_cast<char *>(data.constData()));
    zs.avail_in = uInt(data.size());
    QByteArray out;
    char buf[64 * 1024];
    int ret;
    do {
        zs.next_out = reinterpret_cast<Bytef *>(buf);
        zs.avail_out = sizeof(buf);
        ret = inflate(&zs, Z_NO_FLUSH);
        if (ret != Z_OK && ret != Z_STREAM_END)
            break;
        out.append(buf, int(sizeof(buf) - zs.avail_out));
    } while (ret != Z_STREAM_END);
    inflateEnd(&zs);
    return out;
}

QVector<Iptv::Channel> Iptv::parseM3u(const QByteArray &data, QString *epgUrl)
{
    static const QRegularExpression attrRe(QStringLiteral(R"(([\w-]+)="([^"]*)\")"));
    QVector<Channel> out;
    Channel cur;
    bool haveInfo = false;
    QString extGroup;

    const QList<QByteArray> lines = data.split('\n');
    for (QByteArray raw : lines) {
        const QString line = QString::fromUtf8(raw.trimmed());
        if (line.isEmpty())
            continue;
        if (line.startsWith(QLatin1String("#EXTM3U"))) {
            auto it = attrRe.globalMatch(line);
            while (it.hasNext()) {
                auto m = it.next();
                if (epgUrl && epgUrl->isEmpty() && (m.captured(1) == "url-tvg" || m.captured(1) == "x-tvg-url"))
                    *epgUrl = m.captured(2).split(QLatin1Char(',')).first().trimmed();
            }
        } else if (line.startsWith(QLatin1String("#EXTINF"))) {
            cur = Channel();
            haveInfo = true;
            // The name is whatever follows the first comma outside quotes.
            bool inQuote = false;
            int comma = -1;
            for (int i = 0; i < line.size(); ++i) {
                if (line[i] == QLatin1Char('"'))
                    inQuote = !inQuote;
                else if (line[i] == QLatin1Char(',') && !inQuote) {
                    comma = i;
                    break;
                }
            }
            cur.name = comma >= 0 ? line.mid(comma + 1).trimmed() : QString();
            auto it = attrRe.globalMatch(comma >= 0 ? line.left(comma) : line);
            while (it.hasNext()) {
                auto m = it.next();
                const QString k = m.captured(1), v = m.captured(2).trimmed();
                if (k == QLatin1String("tvg-id"))
                    cur.tvgId = v;
                else if (k == QLatin1String("tvg-logo"))
                    cur.logo = v;
                else if (k == QLatin1String("group-title"))
                    cur.group = v;
                else if (k == QLatin1String("tvg-name") && cur.name.isEmpty())
                    cur.name = v;
            }
        } else if (line.startsWith(QLatin1String("#EXTGRP:"))) {
            extGroup = line.mid(8).trimmed();
        } else if (line.startsWith(QLatin1String("#EXTVLCOPT:"))) {
            const QString opt = line.mid(11);
            if (opt.startsWith(QLatin1String("http-user-agent=")))
                cur.headers << QStringLiteral("User-Agent: ") + opt.mid(16);
            else if (opt.startsWith(QLatin1String("http-referrer=")))
                cur.headers << QStringLiteral("Referer: ") + opt.mid(14);
        } else if (!line.startsWith(QLatin1Char('#'))) {
            if (!haveInfo)
                cur = Channel();
            cur.url = line;
            if (cur.group.isEmpty())
                cur.group = extGroup;
            if (cur.name.isEmpty())
                cur.name = QUrl(line).fileName();
            out.append(cur);
            cur = Channel();
            haveInfo = false;
            extGroup.clear();
        }
    }
    return out;
}

static qint64 parseXmltvTime(const QString &s)
{
    // Format: YYYYMMDDhhmmss +hhmm
    if (s.size() < 14)
        return 0;
    QDateTime dt(QDate(s.mid(0, 4).toInt(), s.mid(4, 2).toInt(), s.mid(6, 2).toInt()),
                 QTime(s.mid(8, 2).toInt(), s.mid(10, 2).toInt(), s.mid(12, 2).toInt()), Qt::UTC);
    qint64 ms = dt.toMSecsSinceEpoch();
    const QString tz = s.mid(14).trimmed();
    if (tz.size() == 5 && (tz[0] == QLatin1Char('+') || tz[0] == QLatin1Char('-'))) {
        const int mins = tz.mid(1, 2).toInt() * 60 + tz.mid(3, 2).toInt();
        ms -= (tz[0] == QLatin1Char('+') ? 1 : -1) * qint64(mins) * 60000;
    }
    return ms;
}

QHash<QString, QVector<Iptv::Programme>> Iptv::parseXmltv(const QByteArray &xml, const QSet<QString> &wanted,
                                                          qint64 fromMs, qint64 toMs)
{
    // Keys in `wanted` are tvg-ids or lower-case channel names. Only the
    // programmes of those channels inside [fromMs, toMs] are kept, which
    // keeps memory low even with very large guide files.
    QHash<QString, QStringList> keysForId; // xmltv channel id -> our keys
    QHash<QString, QVector<Programme>> out;
    QXmlStreamReader r(xml);
    QString channelId;
    while (!r.atEnd()) {
        r.readNext();
        if (!r.isStartElement())
            continue;
        if (r.name() == QLatin1String("channel")) {
            channelId = r.attributes().value("id").toString();
            QStringList keys;
            if (wanted.contains(channelId))
                keys << channelId;
            while (r.readNextStartElement()) {
                if (r.name() == QLatin1String("display-name")) {
                    const QString n = r.readElementText().trimmed().toLower();
                    if (wanted.contains(n) && !keys.contains(n))
                        keys << n;
                } else {
                    r.skipCurrentElement();
                }
            }
            if (!keys.isEmpty())
                keysForId.insert(channelId, keys);
        } else if (r.name() == QLatin1String("programme")) {
            const auto a = r.attributes();
            const QString ch = a.value("channel").toString();
            QStringList keys = keysForId.value(ch);
            if (keys.isEmpty() && wanted.contains(ch))
                keys << ch;
            if (keys.isEmpty()) {
                r.skipCurrentElement();
                continue;
            }
            Programme p{parseXmltvTime(a.value("start").toString()), parseXmltvTime(a.value("stop").toString()),
                        QString(), QString()};
            if (p.stop < fromMs || p.start > toMs) {
                r.skipCurrentElement();
                continue;
            }
            while (r.readNextStartElement()) {
                if (r.name() == QLatin1String("title") && p.title.isEmpty())
                    p.title = r.readElementText().trimmed();
                else if (r.name() == QLatin1String("desc") && p.desc.isEmpty())
                    p.desc = r.readElementText().trimmed();
                else
                    r.skipCurrentElement();
            }
            for (const QString &k : keys)
                out[k].append(p);
        }
    }
    for (auto it = out.begin(); it != out.end(); ++it)
        std::sort(it->begin(), it->end(), [](const Programme &x, const Programme &y) { return x.start < y.start; });
    return out;
}

// ---------------------------------------------------------------- loading

void Iptv::fetch(const QString &location, std::function<void(QByteArray, QString)> done)
{
    const QUrl url = QUrl::fromUserInput(location);
    if (url.isLocalFile()) {
        QFile f(url.toLocalFile());
        if (!f.open(QIODevice::ReadOnly))
            done({}, f.errorString());
        else
            done(f.readAll(), QString());
        return;
    }
    QNetworkRequest req(url);
    req.setTransferTimeout(60000);
    req.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);
    QNetworkReply *reply = m_nam->get(req);
    connect(reply, &QNetworkReply::finished, this, [reply, done] {
        reply->deleteLater();
        if (reply->error() != QNetworkReply::NoError)
            done({}, reply->errorString());
        else
            done(reply->readAll(), QString());
    });
}

void Iptv::reload()
{
    const int gen = ++m_generation;
    m_channels.clear();
    m_epg.clear();
    m_error.clear();
    emit channelsChanged();
    emit epgChanged();

    QStringList urls;
    for (const QString &u : m_settings->value("m3uUrls").toStringList())
        if (!u.trimmed().isEmpty())
            urls << u.trimmed();
    if (urls.isEmpty()) {
        emit loadingChanged();
        return;
    }

    auto results = std::make_shared<QVector<QVector<Channel>>>(urls.size());
    auto epgFromList = std::make_shared<QString>();
    m_pending = int(urls.size());
    emit loadingChanged();

    for (int i = 0; i < urls.size(); ++i) {
        fetch(urls[i], [this, gen, i, results, epgFromList](QByteArray data, QString err) {
            if (gen != m_generation)
                return;
            if (!err.isEmpty())
                m_error = err;
            else
                (*results)[i] = parseM3u(maybeGunzip(data), epgFromList.get());
            if (--m_pending > 0)
                return;
            // Keep the playlists in the order they were added.
            for (const auto &list : *results)
                m_channels += list;
            emit channelsChanged();
            emit loadingChanged();
            QString epg = m_settings->value("epgUrl").toString().trimmed();
            if (epg.isEmpty())
                epg = *epgFromList;
            if (!epg.isEmpty())
                loadEpg(epg);
        });
    }
}

void Iptv::loadEpg(const QString &url)
{
    const int gen = m_generation;
    QSet<QString> wanted;
    for (const Channel &c : m_channels) {
        if (!c.tvgId.isEmpty())
            wanted.insert(c.tvgId);
        wanted.insert(c.name.toLower());
    }
    fetch(url, [this, gen, wanted](QByteArray data, QString err) {
        if (gen != m_generation || !err.isEmpty())
            return;
        // Parsing a big guide takes a few seconds on the box: do it off the
        // UI thread so the interface stays responsive.
        QPointer<Iptv> self(this);
        QThread *t = QThread::create([self, gen, wanted, data] {
            const qint64 now = QDateTime::currentMSecsSinceEpoch();
            auto epg = parseXmltv(maybeGunzip(data), wanted, now - 3 * 3600 * 1000LL, now + 36 * 3600 * 1000LL);
            QMetaObject::invokeMethod(self, [self, gen, epg] {
                if (!self || gen != self->m_generation)
                    return;
                self->m_epg = epg;
                emit self->epgChanged();
            }, Qt::QueuedConnection);
        });
        connect(t, &QThread::finished, t, &QObject::deleteLater);
        t->start(QThread::LowPriority);
    });
}

// ---------------------------------------------------------------- queries

QVariantList Iptv::groups() const
{
    QVariantList out;
    QHash<QString, int> counts;
    QStringList order;
    for (const Channel &c : m_channels) {
        if (!counts.contains(c.group))
            order << c.group;
        counts[c.group]++;
    }
    for (const QString &g : order)
        out.append(QVariantMap{{"name", g}, {"count", counts.value(g)}});
    return out;
}

QVariantMap Iptv::toVariant(const Channel &c) const
{
    return {
        {"name", c.name}, {"url", c.url}, {"logo", c.logo}, {"group", c.group},
        {"epgKey", c.tvgId.isEmpty() ? c.name.toLower() : c.tvgId},
        {"headers", c.headers},
    };
}

QVariantList Iptv::channels(const QString &group) const
{
    // An empty group means "all channels".
    QVariantList out;
    for (const Channel &c : m_channels)
        if (group.isEmpty() || c.group == group)
            out.append(toVariant(c));
    return out;
}

static QVector<Iptv::Programme> findProgrammes(const QHash<QString, QVector<Iptv::Programme>> &epg,
                                               const QString &key)
{
    auto it = epg.constFind(key);
    if (it != epg.constEnd())
        return *it;
    return epg.value(key.toLower());
}

QVariantMap Iptv::nowNext(const QString &key) const
{
    const QVector<Programme> list = findProgrammes(m_epg, key);
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    QVariantMap out;
    for (int i = 0; i < list.size(); ++i) {
        const Programme &p = list[i];
        if (p.start <= now && now < p.stop) {
            out["now"] = QVariantMap{{"title", p.title}, {"desc", p.desc},
                                     {"start", QDateTime::fromMSecsSinceEpoch(p.start)},
                                     {"stop", QDateTime::fromMSecsSinceEpoch(p.stop)},
                                     {"progress", double(now - p.start) / double(qMax<qint64>(1, p.stop - p.start))}};
            if (i + 1 < list.size())
                out["next"] = QVariantMap{{"title", list[i + 1].title},
                                          {"start", QDateTime::fromMSecsSinceEpoch(list[i + 1].start)}};
            break;
        }
    }
    return out;
}

QVariantList Iptv::schedule(const QString &key) const
{
    QVariantList out;
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    for (const Programme &p : findProgrammes(m_epg, key)) {
        if (p.stop < now)
            continue;
        out.append(QVariantMap{{"title", p.title}, {"desc", p.desc},
                               {"start", QDateTime::fromMSecsSinceEpoch(p.start)},
                               {"stop", QDateTime::fromMSecsSinceEpoch(p.stop)}});
        if (out.size() >= 12)
            break;
    }
    return out;
}
