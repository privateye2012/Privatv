import QtQuick
import PrivaTV
import PrivaTV.Core

// The subtitle, when the page draws it and not mpv (the film on a layer of
// its own, Android TV): with the size, colour and outline of the settings,
// as mpv would.
Item {
    id: sub
    property string text: ""
    property real screen: 1080          // how high the picture is
    readonly property bool strong: Settings.values.subStyle === "strong"
    readonly property real edge: (strong ? 4.5 : 3) / 720 * screen * (Settings.values.subScale || 1)
    height: letters.implicitHeight

    component Letters: Text {
        width: sub.width
        textFormat: Text.PlainText
        text: sub.text
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        font.pixelSize: Math.max(8, 34 / 720 * sub.screen * (Settings.values.subScale || 1))
        font.bold: Settings.values.subBold === true
    }
    Repeater {
        model: sub.text === "" ? 0 : 12
        Letters {
            required property int index
            readonly property real angle: index * Math.PI / 6
            x: sub.edge * 0.75 * Math.cos(angle)
            y: sub.edge * 0.75 * Math.sin(angle)
            color: "black"
        }
    }
    Letters { id: letters; color: Settings.values.subColor || "white" }
}
