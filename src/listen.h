#pragma once
#include <QByteArray>
#include <QMutex>
#include <QString>
#include <QStringList>
#include <atomic>
#include <memory>
#include <utility>

// A piece of a film's sound for SubSync, read inside the app: Android has no
// ffmpeg command to ask (the Linux box does, and uses it).
namespace Listen {

bool available();

struct Job {
    std::atomic<bool> stop{false};      // enough heard, or no longer wanted
    std::atomic<bool> over{false};      // nothing more to come
    QByteArray take()                   // what was heard since the last time
    {
        QMutexLocker l(&m);
        return std::exchange(pcm, {});
    }
    QMutex m;
    QByteArray pcm;                     // 16 bit, one channel, only the voices' tones
};

// Starts hearing `length` seconds from `from` on, on a thread of its own
// that gives way to everything else.
std::shared_ptr<Job> start(const QString &src, const QStringList &headers, double from, double length, int rate);

} // namespace Listen
