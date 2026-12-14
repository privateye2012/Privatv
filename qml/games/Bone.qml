import QtQuick

// A bone: a bar with two round knobs at each end. Golden ones glow.
Item {
    id: bone
    property real size: 40
    property bool gold: false
    readonly property color c: gold ? "#fbbf24" : "#f5ecd7"
    readonly property color edge: gold ? "#b45309" : "#b8a888"
    width: size; height: size * 0.42

    Rectangle {
        visible: bone.gold
        anchors.centerIn: parent
        width: bone.size * 1.6; height: width; radius: width / 2
        color: "#55fbbf24"
    }
    Rectangle {
        anchors.centerIn: parent
        width: bone.size * 0.72; height: bone.height * 0.46; radius: height / 2
        color: bone.c; border.color: bone.edge; border.width: Math.max(1, bone.size / 28)
    }
    Repeater {
        model: [[0, 0], [0, 1], [1, 0], [1, 1]]
        Rectangle {
            required property var modelData
            x: modelData[0] ? bone.width - width : 0
            y: modelData[1] ? bone.height - height : 0
            width: bone.height * 0.56; height: width; radius: width / 2
            color: bone.c; border.color: bone.edge; border.width: Math.max(1, bone.size / 28)
        }
    }
}
