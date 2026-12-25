import QtQuick
import PrivaTV
import PrivaTV.Core

// Rounds a picture's corners by painting them in the colour behind it
// (Qt 6.4 has no cheap rounded clip for images). (src/ink.cpp)
Corners {
    radius: Theme.px(16)
    color: Theme.bg
    anchors.fill: parent
}
