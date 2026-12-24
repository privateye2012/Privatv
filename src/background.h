#pragma once
#include <QString>

// Android: what the app does while it is not on the screen. Normally
// nothing at all: it finishes what it was doing (saving where the film was)
// and rests, using no battery. While it is sending a film to a TV it goes
// on working, even with the phone's screen off. On Linux these do nothing.
namespace Background {

void setup();                               // once, after the QGuiApplication
void keep(bool on, const QString &title);   // sending `title` to a TV

} // namespace Background
