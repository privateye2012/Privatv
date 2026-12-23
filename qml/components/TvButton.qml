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
    // Size unit: the menus' one, or bigger where a page wants (the player).
    property real unit: Theme.u
    function px(v) { return Math.round(v * unit) }

    activeFocusOnTab: true
    // No box at all: text (and for the page's main action, a round play
    // mark). Selection shows as brighter text with a line under it.
    implicitWidth: content.implicitWidth + btn.px(24)
    implicitHeight: btn.px(64)
    color: "transparent"
    readonly property bool lit: btn.activeFocus || mouse.containsMouse

    Row {
        id: content
        anchors.centerIn: parent
        spacing: btn.px(14)
        scale: btn.activeFocus ? 1.06 : 1.0
        Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Easing.OutCubic } }

        Rectangle {
            id: mark
            visible: btn.primary && btn.icon !== ""
            anchors.verticalCenter: parent.verticalCenter
            width: btn.px(46); height: width; radius: width / 2
            color: btn.activeFocus ? Theme.accent : Qt.rgba(1, 1, 1, 0.14)
            border.width: btn.activeFocus ? btn.px(3) : 0
            border.color: Qt.lighter(Theme.accent, 1.5)
            Behavior on color { ColorAnimation { duration: Theme.fast } }
            Text {
                textFormat: Text.PlainText
                anchors.centerIn: parent
                anchors.horizontalCenterOffset: btn.icon === "▶" ? btn.px(2) : 0
                text: btn.icon
                color: "white"
                font.pixelSize: btn.px(24)
            }
        }
        Text {
            textFormat: Text.PlainText
            id: label
            anchors.verticalCenter: parent.verticalCenter
            text: (btn.icon && !mark.visible ? btn.icon + (btn.text ? "  " : "") : "") + btn.text
            color: btn.lit ? "white" : btn.primary ? Theme.text : btn.selected ? Theme.text : "#b4b4c4"
            font.pixelSize: btn.primary ? btn.px(24) * 1.08 : btn.px(24)
            font.bold: btn.primary || btn.activeFocus || btn.selected
            Behavior on color { ColorAnimation { duration: Theme.fast } }
        }
    }
    // The line under the selected one.
    Rectangle {
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: btn.px(4) }
        height: btn.px(3); radius: height / 2
        width: btn.activeFocus ? content.width : btn.selected && !(btn.icon && !btn.primary) ? btn.px(18) : 0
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
