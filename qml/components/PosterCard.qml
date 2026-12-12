import QtQuick
import PrivaTV

// A poster in a catalog row. Grows and gets a white frame when selected.
Item {
    id: card
    property var item: ({})
    property real progress: -1          // 0..1 for "continue watching"
    property bool landscape: false
    signal activated()
    signal hovered()

    readonly property bool lit: activeFocus || mouse.containsMouse

    width: Theme.px(landscape ? 340 : 190)
    height: frame.height + Theme.px(52)
    z: activeFocus ? 2 : 1

    Item {
        id: frame
        width: parent.width
        height: card.landscape ? width * 9 / 16 : width * 1.5
        scale: card.activeFocus ? 1.08 : (mouse.containsMouse ? 1.03 : 1.0)
        transformOrigin: Item.Bottom
        Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }

        Rectangle {
            anchors.fill: parent
            color: Theme.panel2
            radius: Theme.px(8)
            Text {
                anchors.fill: parent
                anchors.margins: Theme.px(12)
                visible: poster.status !== Image.Ready
                text: card.item.name || ""
                color: Theme.dim
                font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
            }
        }

        Image {
            id: poster
            anchors.fill: parent
            source: card.landscape ? (card.item.background || card.item.poster || "") : (card.item.poster || "")
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            // Decode at display size only: saves a lot of memory and time.
            sourceSize.width: width
            sourceSize.height: height
            opacity: status === Image.Ready ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        }

        Rectangle {
            visible: card.progress >= 0
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: Theme.px(6)
            color: "#80000000"
            Rectangle {
                width: parent.width * Math.max(0, Math.min(1, card.progress))
                height: parent.height
                color: Theme.accent
            }
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: -Theme.px(5)
            color: "transparent"
            radius: Theme.px(12)
            border.width: Theme.px(4)
            border.color: Theme.focus
            opacity: card.activeFocus ? 1 : (mouse.containsMouse ? 0.5 : 0)
            Behavior on opacity { NumberAnimation { duration: Theme.fast } }
        }
    }

    Text {
        anchors { top: frame.bottom; topMargin: Theme.px(12); left: parent.left; right: parent.right }
        text: card.item.name || ""
        color: card.lit ? Theme.text : Theme.dim
        font.pixelSize: Theme.fontSmall
        font.bold: card.activeFocus
        elide: Text.ElideRight
    }

    Keys.onReturnPressed: card.activated()
    Keys.onEnterPressed: card.activated()

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: card.hovered()
        onClicked: card.activated()
    }
}
