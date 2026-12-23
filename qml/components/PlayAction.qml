import QtQuick
import PrivaTV

// The page's main action: a round play mark (drawn, so the triangle sits
// exactly in the middle) with a big word and a line of detail beside it.
// No box: when selected the mark fills with the accent colour, glows, and
// a line grows under the words.
FocusScope {
    id: act
    property string title: ""
    property string detail: ""
    property real progress: 0          // 0..1: how much was already watched
    signal clicked()

    activeFocusOnTab: true
    implicitWidth: row.implicitWidth + Theme.px(8)
    implicitHeight: Theme.px(92)
    readonly property bool lit: activeFocus || mouse.containsMouse

    Row {
        id: row
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.px(20)

        Item {
            width: Theme.px(72); height: width
            anchors.verticalCenter: parent.verticalCenter
            // Soft glow behind the mark when selected.
            Rectangle {
                anchors.centerIn: parent
                width: parent.width + Theme.px(22); height: width; radius: width / 2
                color: Theme.accent
                opacity: act.activeFocus ? 0.28 : 0
                scale: act.activeFocus ? 1 : 0.7
                Behavior on opacity { NumberAnimation { duration: Theme.normal } }
                Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutBack } }
            }
            Rectangle {
                id: mark
                anchors.fill: parent
                radius: width / 2
                color: act.activeFocus || Theme.phone ? Theme.accent : Qt.rgba(1, 1, 1, act.lit ? 0.22 : 0.14)
                scale: act.activeFocus ? 1.06 : 1
                Behavior on color { ColorAnimation { duration: Theme.fast } }
                Behavior on scale { NumberAnimation { duration: Theme.fast } }
                // Watched part, as a ring around the mark.
                Canvas {
                    anchors.fill: parent
                    visible: act.progress > 0.01
                    property real p: act.progress
                    onPChanged: requestPaint()
                    onPaint: {
                        var c = getContext("2d"); c.reset()
                        c.lineWidth = Theme.px(4); c.strokeStyle = act.activeFocus ? "white" : Theme.accent2
                        c.beginPath()
                        c.arc(width / 2, height / 2, width / 2 - c.lineWidth / 2, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * p)
                        c.stroke()
                    }
                }
                Canvas {
                    // A triangle looks centred when its middle (not its box)
                    // is in the middle: a third of its width to the right.
                    width: Theme.px(26); height: Theme.px(30)
                    x: (parent.width - width) / 2 + width / 6
                    y: (parent.height - height) / 2
                    onPaint: {
                        var c = getContext("2d"); c.reset()
                        c.fillStyle = "white"
                        c.beginPath(); c.moveTo(0, 0); c.lineTo(width, height / 2); c.lineTo(0, height); c.closePath(); c.fill()
                    }
                }
            }
        }
        Column {
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.px(2)
            Text {
                textFormat: Text.PlainText
                text: act.title
                color: "white"
                font.pixelSize: Theme.fontLarge
                font.bold: true
            }
            Text {
                textFormat: Text.PlainText
                visible: act.detail !== ""
                text: act.detail
                // Phone: never past the edge of the screen.
                width: Theme.phone && act.width > 0 ? Math.min(implicitWidth, act.width - Theme.px(110)) : implicitWidth
                elide: Text.ElideRight
                color: act.lit || Theme.phone ? Theme.text : Theme.dim
                font.pixelSize: Theme.fontSmall
                Behavior on color { ColorAnimation { duration: Theme.fast } }
            }
            Rectangle {
                height: Theme.px(3); radius: height / 2
                width: act.activeFocus ? Math.max(parent.width, Theme.px(40)) : 0
                color: Theme.accent
                Behavior on width { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
            }
        }
    }

    Keys.onReturnPressed: act.clicked()
    Keys.onEnterPressed: act.clicked()
    Keys.onSpacePressed: act.clicked()
    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: { act.forceActiveFocus(); act.clicked() }
    }
}
