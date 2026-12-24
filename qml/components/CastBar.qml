import QtQuick
import PrivaTV
import PrivaTV.Core

// "Na TV: …" along the bottom while a film sent to a TV goes on: a touch
// opens its remote.
Rectangle {
    id: bar
    property var tv: null
    signal opened()
    height: Theme.px(96)
    color: "#f21a1430"
    Rectangle { width: parent.width; height: 1; color: "#33ffffff" }
    MouseArea { anchors.fill: parent; onClicked: bar.opened() }
    LineIcon {
        id: ic
        anchors { left: parent.left; leftMargin: Theme.px(28); verticalCenter: parent.verticalCenter }
        width: Theme.px(40); height: width
        name: "tv"; color: Theme.accent2
    }
    Column {
        anchors { left: ic.right; leftMargin: Theme.px(20); right: pp.left; rightMargin: Theme.px(10); verticalCenter: parent.verticalCenter }
        Text {
            textFormat: Text.PlainText
            width: parent.width
            text: bar.tv && bar.tv.meta.name ? bar.tv.meta.name + (bar.tv.episode ? " · " + bar.tv.episode : "") : ""
            color: Theme.text; font.pixelSize: Theme.fontNormal; font.bold: true
            elide: Text.ElideRight
        }
        Text {
            textFormat: Text.PlainText
            width: parent.width
            text: !bar.tv ? "" : bar.tv.phase === "error" ? bar.tv.error : bar.tv.targetName
            color: bar.tv && bar.tv.phase === "error" ? Theme.danger : Theme.dim; font.pixelSize: Theme.fontSmall
            elide: Text.ElideRight
        }
    }
    Item {
        id: pp
        anchors { right: parent.right; rightMargin: Theme.px(10); verticalCenter: parent.verticalCenter }
        width: Theme.px(90); height: parent.height
        visible: !!bar.tv && bar.tv.started
        Row {
            visible: !!bar.tv && bar.tv.phase !== "paused"
            anchors.centerIn: parent
            spacing: Theme.px(8)
            Rectangle { width: Theme.px(8); height: Theme.px(30); radius: Theme.px(2); color: "white" }
            Rectangle { width: Theme.px(8); height: Theme.px(30); radius: Theme.px(2); color: "white" }
        }
        LineIcon { visible: !!bar.tv && bar.tv.phase === "paused"; anchors.centerIn: parent; width: Theme.px(44); height: width; name: "play"; color: "white" }
        MouseArea { anchors.fill: parent; onClicked: bar.tv.toggle() }
    }
}
