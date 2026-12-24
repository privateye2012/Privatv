import QtQuick

// The slipper ("o chinelo"): what every dog runs from.
Item {
    id: sl
    property real size: 50
    width: size * 0.5; height: size
    ArtPiece {
        anchors.centerIn: parent
        piece: "slipper"
        width: sl.size * 0.54; height: sl.size * 1.04
    }
}
