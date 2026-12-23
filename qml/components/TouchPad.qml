import QtQuick
import PrivaTV
import "../games/Games.js" as Games

// The remote on the screen, for playing on a phone: the arrows as a
// cross on the left (under the left thumb) and a big OK on the right.
// Each button says when it goes down and when it comes up, so holding
// works as on the remote; both thumbs can press at once.
Item {
    id: pad
    signal down(int bit)
    signal up(int bit)
    property bool showOk: true
    property real bottomGap: Theme.px(40)
    // One arrow button: never smaller than a thumb (a phone held sideways
    // has a small Theme.px).
    readonly property real b: Math.max(Theme.px(96), 62)

    component Key: Rectangle {
        id: key
        property int bit: 0
        property string label: ""
        property real turn: 0          // ▲ turned: phones lack ◀ ▶
        property real size: pad.b
        width: size; height: size
        radius: size / 2
        color: ma.pressed ? "#90ffffff" : "#40ffffff"
        border.color: "#80ffffff"; border.width: 2
        Text {
            textFormat: Text.PlainText
            anchors.centerIn: parent
            text: key.label
            rotation: key.turn
            color: "white"
            font.pixelSize: key.size * 0.42; font.bold: true
        }
        MouseArea {
            id: ma
            anchors.fill: parent
            anchors.margins: -Theme.px(8)
            onPressed: pad.down(key.bit)
            onReleased: pad.up(key.bit)
            onCanceled: pad.up(key.bit)
        }
    }

    // The cross.
    Item {
        id: cross
        anchors { left: parent.left; bottom: parent.bottom; leftMargin: Math.max(Theme.px(40), 24); bottomMargin: pad.bottomGap }
        width: pad.b * 3; height: pad.b * 3
        Key { bit: Games.UP; label: "▲"; x: pad.b; y: 0 }
        Key { bit: Games.LEFT; label: "▲"; turn: -90; x: 0; y: pad.b }
        Key { bit: Games.RIGHT; label: "▲"; turn: 90; x: pad.b * 2; y: pad.b }
        Key { bit: Games.DOWN; label: "▼"; x: pad.b; y: pad.b * 2 }
    }
    Key {
        visible: pad.showOk
        anchors { right: parent.right; bottom: parent.bottom; rightMargin: Math.max(Theme.px(60), 32); bottomMargin: pad.bottomGap + pad.b * 0.6 }
        size: pad.b * 1.6
        bit: Games.OK
        label: "OK"
    }
}
