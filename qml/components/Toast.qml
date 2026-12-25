import QtQuick
import PrivaTV

// Short message at the bottom of the screen (over a film, at the top): plain text over a soft shade
// that fades into the picture, with a thin line under it (no box).
Item {
    id: toast
    function show(message) {
        label.text = message
        opacity = 1
        hideTimer.restart()
    }

    // (A phone's tabs stay in sight under it.)
    property real above: 0
    // Over a film: at the top, away from the subtitles.
    property bool high: false
    anchors { left: parent.left; right: parent.right }
    y: high ? 0 : parent.height - height - above
    height: Theme.px(high ? 260 : 190)
    opacity: 0
    visible: opacity > 0
    z: 1000
    Behavior on opacity { NumberAnimation { duration: Theme.normal } }

    // Darker at the screen's edge, gone at the other: the text reads on anything.
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0.0; color: toast.high ? "#c0000000" : "#00000000" }
            GradientStop { position: 0.6; color: toast.high ? "#90000000" : "#73000000" }
            GradientStop { position: 1.0; color: toast.high ? "#00000000" : "#c0000000" }
        }
    }
    Text {
        textFormat: Text.PlainText
        id: label
        anchors { horizontalCenter: parent.horizontalCenter; bottom: line.top; bottomMargin: Theme.px(12) }
        y: (1 - toast.opacity) * Theme.px(20)
        width: Math.min(implicitWidth, parent.width - Theme.px(Theme.phone ? 60 : 160))
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        color: Theme.text
        font.pixelSize: Theme.fontNormal
        font.bold: true
        style: Text.Raised
        styleColor: "#80000000"
    }
    Rectangle {
        id: line
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: Theme.px(toast.high ? 84 : toast.above ? 24 : 56) }
        width: Math.min(label.paintedWidth, Theme.px(120)); height: Theme.px(3); radius: height / 2
        color: Theme.accent2
    }
    Timer { id: hideTimer; interval: 2600; onTriggered: toast.opacity = 0 }
}
