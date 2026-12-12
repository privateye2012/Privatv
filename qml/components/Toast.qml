import QtQuick
import PrivaTV

// Short message at the bottom of the screen.
Rectangle {
    id: toast
    function show(message) {
        label.text = message
        opacity = 1
        hideTimer.restart()
    }

    anchors.horizontalCenter: parent.horizontalCenter
    y: parent.height - height - Theme.px(60) + (1 - opacity) * Theme.px(30)
    width: label.implicitWidth + Theme.px(60)
    height: Theme.px(70)
    radius: height / 2
    color: Theme.panel2
    border.color: Theme.accent
    border.width: Theme.px(2)
    opacity: 0
    visible: opacity > 0
    z: 1000
    Behavior on opacity { NumberAnimation { duration: Theme.normal } }

    Text {
        id: label
        anchors.centerIn: parent
        color: Theme.text
        font.pixelSize: Theme.fontNormal
    }
    Timer { id: hideTimer; interval: 2600; onTriggered: toast.opacity = 0 }
}
