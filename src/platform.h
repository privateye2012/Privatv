#pragma once
#include <QString>

// What differs on Android (phones and Android TV). On Linux these do nothing.
namespace Platform {

#ifdef Q_OS_ANDROID
void init();                              // before the player starts: Java for ffmpeg's MediaCodec
void keepScreenOn(bool on);               // while a film plays
bool installApk(const QString &path);     // opens Android's installer for a downloaded update
QString abi();                            // "arm64-v8a", "armeabi-v7a"...
#else
inline void init() {}
inline void keepScreenOn(bool) {}
inline bool installApk(const QString &) { return false; }
inline QString abi() { return QString(); }
#endif

} // namespace Platform
