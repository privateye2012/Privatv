import QtQuick

// A bone: a bar with two round knobs at each end. Golden ones glow.
Item {
    id: bone
    property real size: 40
    property bool gold: false
    width: size; height: size * 0.42

    ArtPiece {
        anchors.centerIn: parent
        piece: bone.gold ? "bone/gold" : "bone"
        width: bone.size * (bone.gold ? 1.7 : 1.04)
        height: bone.gold ? width : bone.size * 0.46
    }
}
