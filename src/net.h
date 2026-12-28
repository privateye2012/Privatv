#pragma once
#include <QNetworkAccessManager>
#include <QNetworkRequest>
#include <QVersionNumber>

// The app's way out to the internet. Qt's HTTP/2 had holes that a server
// could use against it (CVE-2023-51714, CVE-2024-39936), and the Qt of the
// boxes' systems may still have them: with one of those, HTTP/1.1.
class Net : public QNetworkAccessManager
{
public:
    using QNetworkAccessManager::QNetworkAccessManager;

    static bool http2Safe()
    {
        static const bool safe = [] {
            const auto v = QVersionNumber::fromString(QLatin1String(qVersion()));
            return v >= QVersionNumber(6, 7, 3) || (v.majorVersion() == 6 && v.minorVersion() == 5 && v.microVersion() >= 7);
        }();
        return safe;
    }

protected:
    QNetworkReply *createRequest(Operation op, const QNetworkRequest &request, QIODevice *data) override
    {
        if (http2Safe())
            return QNetworkAccessManager::createRequest(op, request, data);
        QNetworkRequest r(request);
        r.setAttribute(QNetworkRequest::Http2AllowedAttribute, false);
        return QNetworkAccessManager::createRequest(op, r, data);
    }
};
