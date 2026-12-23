import QtQuick
import PrivaTV
import PrivaTV.Core
import "Games.js" as Games

// Chuva de Ossos — bones (and slippers) fall from purple clouds.
Item {
    id: scene
    property var host: null
    readonly property var s: host ? host.s : null
    readonly property int f: host ? host.frame : 0
    readonly property real k: host ? host.k : 1
    function px(v) { return v * k / 10 }

    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0.0; color: "#2e1065" }
            GradientStop { position: 0.6; color: "#4c1d95" }
            GradientStop { position: 1.0; color: "#831843" }
        }
    }
    // Little stars twinkling, in three groups (one opacity each: thirty of
    // them changing every frame was too much for a TV box).
    Repeater {
        model: 3
        Item {
            id: sky
            required property int index
            opacity: 0.3 + 0.1 * Math.round(5 * Math.abs(Math.sin((scene.f + index * 40) / 40)))
            Repeater {
                model: 10
                Rectangle {
                    required property int modelData
                    readonly property int index: modelData * 3 + sky.index
                    x: ((index * 389) % 1600) * scene.k
                    y: ((index * 211) % 420) * scene.k + scene.k * 120
                    width: scene.k * (index % 3 + 2); height: width; radius: width / 2
                    color: "white"
                }
            }
        }
    }
    // The clouds the bones fall from.
    Repeater {
        model: 7
        Rectangle {
            required property int index
            x: (index * 260 - 80 + Math.sin((scene.f + index * 50) / 90) * 30) * scene.k
            y: -scene.k * (60 + (index % 3) * 20)
            width: scene.k * 340; height: scene.k * 170; radius: height / 2
            color: index % 2 ? "#6d28d9" : "#5b21b6"
        }
    }
    // The floor.
    Rectangle {
        y: scene.px(8500); width: parent.width; height: parent.height - y
        color: "#3f1d5c"
        Rectangle { width: parent.width; height: scene.k * 6; color: "#a855f7"; opacity: 0.6 }
    }

    // What falls.
    Repeater {
        model: 24
        Item {
            id: it
            required property int index
            readonly property var o: (scene.f, scene.s && scene.s.items && index < scene.s.items.length ? scene.s.items[index] : null)
            visible: o !== null && !(o.done && o.y < Games.CHUVA_Y + 400 && o.y > Games.CHUVA_Y - 500)
            x: o ? scene.px(o.x) : 0
            y: o ? scene.px(o.y) : 0
            Bone {
                visible: it.o && it.o.kind !== 2
                gold: it.o && it.o.kind === 1
                size: scene.k * 64
                x: -width / 2; y: -height / 2
                rotation: visible ? ((scene.f + it.index * 40) * 3) % 360 : 0
            }
            Slipper {
                visible: it.o && it.o.kind === 2
                size: scene.k * 80
                x: -width / 2; y: -height / 2
                rotation: visible ? ((scene.f + it.index * 40) * 6) % 360 : 0
            }
        }
    }

    // Jimmy, mouth open to catch them.
    Item {
        id: dogBox
        width: scene.k * 160; height: scene.k * 140
        x: (scene.f, scene.s ? scene.px(scene.s.x) : 0) - width / 2
        y: scene.px(Games.CHUVA_Y) - height * 0.25
        opacity: scene.host ? scene.host.dogOpacity : 1
        JimmyDog {
            size: dogBox.height
            anchors.centerIn: parent
            faceLeft: (scene.f, scene.s ? scene.s.dir < 0 : false)
            running: (scene.f, scene.s ? (scene.s.prev & (Games.LEFT | Games.RIGHT)) !== 0 : false)
            tilt: -1
        }
    }

    // "12 seguidos" while the bones keep coming.
    Text {
        textFormat: Text.PlainText
        anchors.horizontalCenter: parent.horizontalCenter
        y: scene.height * 0.16
        visible: (scene.f, scene.s ? scene.s.combo >= 3 : false)
        text: scene.s ? I18n.s.gameCombo.replace("%1", scene.s.combo) : ""
        color: "#fde68a"; font.pixelSize: Theme.px(40); font.bold: true
        style: Text.Outline; styleColor: "#a0000000"
    }
}
