import QtQuick
import PrivaTV
import "Games.js" as Games

// Jimmy na Neve — down the snow on a red sled, seen from above.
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
            GradientStop { position: 0.0; color: "#e0f2fe" }
            GradientStop { position: 1.0; color: "#f8fafc" }
        }
    }
    // Marks in the snow going up as the sled goes down.
    Repeater {
        model: 26
        Rectangle {
            required property int index
            readonly property real span: scene.height / 6
            x: ((index * 613) % 1600) * scene.k
            y: ((((index % 7) * span - (scene.f, scene.s ? scene.px(scene.s.dist) : 0)) % (span * 7)) + span * 7) % (span * 7) - span
            width: scene.k * (40 + (index % 4) * 30); height: scene.k * 6; radius: height / 2
            color: "#bae6fd"; opacity: 0.7
        }
    }

    Repeater {
        model: 20
        Item {
            id: ob
            required property int index
            readonly property var o: (scene.f, scene.s && scene.s.objs && index < scene.s.objs.length ? scene.s.objs[index] : null)
            readonly property string kind: o ? o.kind : ""
            visible: o !== null && !(o.done && kind === "bone")
            x: o ? scene.px(o.x) : 0
            y: o ? scene.px(o.y) : 0

            // Tree from above: dark green rings, a star of light.
            Repeater {
                model: ob.kind === "tree" ? 3 : 0
                Rectangle {
                    required property int index
                    width: scene.k * (110 - index * 32); height: width; radius: width / 2
                    x: -width / 2; y: -width / 2
                    color: index === 0 ? "#14532d" : index === 1 ? "#166534" : "#22c55e"
                    border.color: index === 0 ? "#052e16" : "transparent"; border.width: Math.max(2, scene.k * 3)
                }
            }
            // Rock.
            Rectangle {
                visible: ob.kind === "rock"
                width: scene.k * 96; height: scene.k * 76; radius: height * 0.45
                x: -width / 2; y: -height / 2
                color: "#78716c"; border.color: "#44403c"; border.width: Math.max(2, scene.k * 3)
                Rectangle { x: parent.width * 0.2; y: parent.height * 0.15; width: parent.width * 0.35; height: parent.height * 0.3; radius: height / 2; color: "#a8a29e" }
            }
            // Snowman: two balls, a carrot nose, a scarf.
            Item {
                visible: ob.kind === "snowman"
                Rectangle { width: scene.k * 96; height: width; radius: width / 2; x: -width / 2; y: -width / 2 + scene.k * 14; color: "white"; border.color: "#94a3b8"; border.width: Math.max(2, scene.k * 3) }
                Rectangle { width: scene.k * 62; height: width; radius: width / 2; x: -width / 2; y: -width / 2 - scene.k * 30; color: "white"; border.color: "#94a3b8"; border.width: Math.max(2, scene.k * 3) }
                Rectangle { width: scene.k * 66; height: scene.k * 12; radius: height / 2; x: -width / 2; y: -scene.k * 6; color: "#dc2626" }
                Rectangle { width: scene.k * 22; height: scene.k * 10; radius: height / 2; x: scene.k * 4; y: -scene.k * 34; color: "#f97316" }
            }
            // Gate: two flags and a dotted line between them.
            Item {
                visible: ob.kind === "gate"
                readonly property real half: ob.o && ob.o.w ? scene.px(ob.o.w) / 2 : 0
                Repeater {
                    model: 9
                    Rectangle {
                        required property int index
                        x: -parent.half + parent.half * 2 * (index + 0.5) / 9 - width / 2
                        y: -height / 2
                        width: scene.k * 16; height: scene.k * 4; radius: height / 2
                        color: ob.o && ob.o.hit ? "#4ade80" : "#94a3b8"; opacity: 0.8
                    }
                }
                Repeater {
                    model: 2
                    Item {
                        required property int index
                        x: index ? parent.half : -parent.half
                        Rectangle { x: -width / 2; y: -scene.k * 50; width: scene.k * 6; height: scene.k * 56; color: "#334155" }
                        Rectangle { x: index ? -scene.k * 44 : scene.k * 3; y: -scene.k * 50; width: scene.k * 42; height: scene.k * 28; color: index ? "#2563eb" : "#dc2626" }
                    }
                }
            }
            Bone {
                visible: ob.kind === "bone"
                size: scene.k * 60
                x: -width / 2; y: -height / 2
                rotation: (scene.f * 3) % 360
            }
        }
    }

    // Jimmy on his sled, leaning into the turn.
    Item {
        id: sled
        width: scene.k * 150; height: scene.k * 120
        x: (scene.f, scene.s ? scene.px(scene.s.x) : 0) - width / 2
        y: scene.px(Games.NEVE_Y) - height * 0.55
        opacity: scene.host ? scene.host.dogOpacity : 1
        rotation: (scene.f, scene.s ? scene.s.vx * 0.12 : 0)
        // Two lines left in the snow behind.
        Repeater {
            model: 2
            Rectangle {
                required property int index
                x: sled.width * (0.3 + index * 0.4) - width / 2; y: -scene.k * 120
                width: scene.k * 4; height: scene.k * 130
                color: "#93c5fd"; opacity: 0.6
            }
        }
        Rectangle {
            x: sled.width * 0.08; y: sled.height * 0.62
            width: sled.width * 0.84; height: sled.height * 0.22; radius: height / 2
            color: "#dc2626"; border.color: "#7f1d1d"; border.width: Math.max(2, scene.k * 3)
        }
        Rectangle {
            x: sled.width * 0.02; y: sled.height * 0.86
            width: sled.width * 0.96; height: scene.k * 5; radius: height / 2; color: "#475569"
        }
        JimmyDog {
            size: sled.height * 0.72
            x: sled.width * 0.12; y: sled.height * 0.05
            running: false
            faceLeft: (scene.f, scene.s ? scene.s.vx < -20 : false)
        }
        // A red scarf flying.
        Rectangle {
            x: sled.width * 0.62; y: sled.height * 0.28
            width: sled.width * 0.3; height: scene.k * 10; radius: height / 2
            color: "#ef4444"; transformOrigin: Item.Left
            rotation: -150 + Math.sin(scene.f / 4) * 12
        }
    }
}
