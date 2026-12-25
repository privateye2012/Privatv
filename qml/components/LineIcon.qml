import QtQuick
import PrivaTV.Core

// A small outline icon, drawn (phones may not have the symbol fonts the
// box has): home, search, heart, plus, gear, back, play... (src/ink.cpp)
Ink {
    property string name: "home"
    icon: name
    line: Math.max(1.5, width / 13)
    width: 24; height: 24
}
