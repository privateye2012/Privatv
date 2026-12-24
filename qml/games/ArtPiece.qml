import QtQuick
import QtQuick.Window

// One piece of the games' drawings (see gameart.h), shown at any size: drawn
// again only when it grows or shrinks a good deal, not at every step.
Image {
    property string piece: ""
    source: piece ? "image://art/" + piece : ""
    sourceSize.width: Math.max(16, Math.ceil(width * Math.min(3, Screen.devicePixelRatio) / 16) * 16)
}
