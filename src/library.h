#pragma once
#include <QObject>
#include <QVariantList>

// The profile's own data: "continue watching" and favourites. Stored as
// JSON in the profile folder; when accounts arrive this is what gets
// synchronised.
class Library : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList continueWatching READ continueWatching NOTIFY changed)
    Q_PROPERTY(QVariantList favorites READ favorites NOTIFY changed)

public:
    explicit Library(QObject *parent = nullptr);

    QVariantList continueWatching() const { return m_continue; }
    QVariantList favorites() const { return m_favorites; }

    Q_INVOKABLE void saveProgress(const QVariantMap &item, const QString &videoId, const QString &videoTitle,
                                  double position, double duration);
    Q_INVOKABLE double progress(const QString &videoId) const;
    Q_INVOKABLE void removeProgress(const QString &id);
    Q_INVOKABLE bool isFavorite(const QString &id) const;
    Q_INVOKABLE bool toggleFavorite(const QVariantMap &item);

    // For syncing between devices and switching profile.
    QVariantMap data() const;
    void setData(const QVariantMap &data);
    void reload();

signals:
    void changed();

private:
    void save() const;
    QVariantList m_continue;
    QVariantList m_favorites;
};
