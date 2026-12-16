import QtQuick
import PrivaTV

// Rounds a picture's corners by painting them in the colour behind it
// (Qt 6.4 has no cheap rounded clip for images). Four small canvases.
Item {
    id: rc
    property real radius: Theme.px(16)
    property color color: Theme.bg
    anchors.fill: parent
    onColorChanged: { for (var i = 0; i < 4; ++i) if (corners.itemAt(i)) corners.itemAt(i).requestPaint() }
    Repeater {
        id: corners
        model: 4
        Canvas {
            required property int index
            width: Math.ceil(rc.radius); height: width
            x: index === 1 || index === 3 ? rc.width - width : 0
            y: index >= 2 ? rc.height - height : 0
            rotation: index === 0 ? 0 : index === 1 ? 90 : index === 3 ? 180 : 270
            onWidthChanged: requestPaint()
            onPaint: {
                var c = getContext("2d"), r = width
                c.reset()
                c.fillStyle = rc.color
                c.beginPath()
                c.moveTo(-1, -1); c.lineTo(r, -1); c.lineTo(r, 0)
                c.arc(r, r, r, -Math.PI / 2, Math.PI, true)
                c.lineTo(-1, r); c.closePath()
                c.fill()
            }
        }
    }
}
