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
    implicitWidth: Math.max(Theme.px(120), label.implicitWidth + Theme.px(48))
    implicitHeight: Theme.px(64)
    radius: height / 2
    color: btn.activeFocus ? Theme.focus
         : primary ? Theme.accent
         : selected ? Theme.panel2
         : mouse.containsMouse ? Qt.lighter(Theme.panel2, 1.3) : Theme.panel
    scale: btn.activeFocus ? 1.05 : 1.0
    Behavior on scale { NumberAnimation { duration: Theme.fast } }
    Behavior on color { ColorAnimation { duration: Theme.fast } }

    Text {
        id: label
        anchors.centerIn: parent
        text: (btn.icon ? btn.icon + (btn.text ? "  " : "") : "") + btn.text
        color: btn.activeFocus ? "#111" : Theme.text
        font.pixelSize: Theme.fontNormal
        font.bold: btn.primary || btn.activeFocus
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
