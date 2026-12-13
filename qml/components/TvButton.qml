import QtQuick
import PrivaTV

// Button that works with the remote (OK), keyboard (Enter/Space) and mouse.
Rectangle {
    id: btn
    property string text: ""
    property string icon: ""
    property bool primary: false
    property bool selected: false
    signal clicked()

    activeFocusOnTab: true
    // No box at all: text (and for the page's main action, a round play
    // mark). Selection shows as brighter text with a line under it.
    implicitWidth: content.implicitWidth + Theme.px(24)
    implicitHeight: Theme.px(64)
    color: "transparent"
    readonly property bool lit: btn.activeFocus || mouse.containsMouse

    Row {
        id: content
        anchors.centerIn: parent
        spacing: Theme.px(14)
        scale: btn.activeFocus ? 1.06 : 1.0
        Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Easing.OutCubic } }

        Rectangle {
            id: mark
            visible: btn.primary && btn.icon !== ""
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.px(46); height: width; radius: width / 2
            color: btn.activeFocus ? Theme.accent : Qt.rgba(1, 1, 1, 0.14)
            border.width: btn.activeFocus ? Theme.px(3) : 0
            border.color: Qt.lighter(Theme.accent, 1.5)
            Behavior on color { ColorAnimation { duration: Theme.fast } }
            Text {
                anchors.centerIn: parent
                anchors.horizontalCenterOffset: btn.icon === "▶" ? Theme.px(2) : 0
                text: btn.icon
                color: "white"
                font.pixelSize: Theme.fontNormal
            }
        }
        Text {
            id: label
            anchors.verticalCenter: parent.verticalCenter
            text: (btn.icon && !mark.visible ? btn.icon + (btn.text ? "  " : "") : "") + btn.text
            color: btn.lit ? "white" : btn.primary ? Theme.text : btn.selected ? Theme.text : "#b4b4c4"
            font.pixelSize: btn.primary ? Theme.fontNormal * 1.08 : Theme.fontNormal
            font.bold: btn.primary || btn.activeFocus || btn.selected
            Behavior on color { ColorAnimation { duration: Theme.fast } }
        }
    }
    // The line under the selected one.
    Rectangle {
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: Theme.px(4) }
        height: Theme.px(3); radius: height / 2
        width: btn.activeFocus ? content.width : btn.selected && !(btn.icon && !btn.primary) ? Theme.px(18) : 0
        color: btn.activeFocus ? Theme.accent : Qt.rgba(1, 1, 1, 0.35)
        Behavior on width { NumberAnimation { duration: Theme.fast * 2; easing.type: Easing.OutCubic } }
    }

    Keys.onReturnPressed: btn.clicked()
    Keys.onEnterPressed: btn.clicked()
    Keys.onSpacePressed: btn.clicked()

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: { btn.forceActiveFocus(); btn.clicked() }
    }
}
