import QtQuick

// The slipper ("o chinelo"): what every dog runs from.
Item {
    id: sl
    property real size: 50
    width: size * 0.5; height: size
    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: "#2563eb"; border.color: "#1e3a8a"; border.width: Math.max(1, sl.size / 25)
    }
    Rectangle {
        x: parent.width * 0.12; y: parent.height * 0.1
        width: parent.width * 0.76; height: parent.height * 0.8; radius: width / 2
        color: "#60a5fa"
    }
    // The strap: a V from the toes.
    Rectangle {
        x: parent.width * 0.5 - width / 2; y: parent.height * 0.2
        width: parent.width * 0.1; height: parent.height * 0.35
        color: "#f43f5e"; rotation: 28; transformOrigin: Item.Top; radius: width / 2
    }
    Rectangle {
        x: parent.width * 0.5 - width / 2; y: parent.height * 0.2
        width: parent.width * 0.1; height: parent.height * 0.35
        color: "#f43f5e"; rotation: -28; transformOrigin: Item.Top; radius: width / 2
    }
}
