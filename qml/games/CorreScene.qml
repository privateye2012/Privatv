import QtQuick
import PrivaTV
import "Games.js" as Games

// Corre, Jimmy! — a sunny park: bushes, hydrants, cats, birds and boxes.
Item {
    id: scene
    property var host: null
    readonly property var s: host ? host.s : null
    readonly property int f: host ? host.frame : 0
    readonly property real k: host ? host.k : 1
    function px(v) { return v * k / 10 }
    readonly property real groundY: px(7400)

    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0.0; color: "#0ea5e9" }
            GradientStop { position: 0.7; color: "#bae6fd" }
        }
    }
    Rectangle { x: parent.width * 0.8; y: parent.height * 0.08; width: scene.k * 110; height: width; radius: width / 2; color: "#fde047" }
    // Clouds and the town far away.
    Repeater {
        model: 4
        Rectangle {
            required property int index
            readonly property real span: scene.width / 3
            readonly property real off: (scene.f, scene.s ? scene.px(scene.s.dist) * 0.08 : 0)
            x: (((index * span - off) % (span * 4)) + span * 4) % (span * 4) - span * 0.6
            y: scene.height * (0.12 + (index % 2) * 0.1)
            width: span * 0.55; height: width * 0.32; radius: height / 2
            color: "white"; opacity: 0.85
        }
    }
    Repeater {
        model: 14
        Rectangle {
            required property int index
            readonly property real span: scene.width / 10
            readonly property real off: (scene.f, scene.s ? scene.px(scene.s.dist) * 0.22 : 0)
            x: (((index * span - off) % (span * 14)) + span * 14) % (span * 14) - span * 2
            height: scene.height * (0.12 + ((index * 37) % 9) / 40)
            y: scene.groundY - height
            width: span * 0.85
            color: index % 3 === 0 ? "#64748b" : index % 3 === 1 ? "#94a3b8" : "#7c8ba1"
            opacity: 0.55
        }
    }
    // Grass and path.
    Rectangle {
        y: scene.groundY; width: parent.width; height: parent.height - y
        color: "#a16207"
        Rectangle { width: parent.width; height: scene.k * 22; color: "#22c55e" }
        Repeater {
            model: 18
            Rectangle {
                required property int index
                readonly property real step: scene.width / 16
                x: index * step - (scene.f, scene.s ? scene.px(scene.s.dist) % step : 0)
                y: scene.k * 50; width: step * 0.3; height: scene.k * 8; radius: height / 2
                color: "#ca8a04"
            }
        }
    }

    // What is in the way.
    Repeater {
        model: 8
        Item {
            id: ob
            required property int index
            readonly property var o: (scene.f, scene.s && scene.s.obs && index < scene.s.obs.length ? scene.s.obs[index] : null)
            visible: o !== null
            x: o ? scene.px(o.x - o.w / 2) : 0
            width: o ? scene.px(o.w) : 0
            height: o ? scene.px(o.h) : 0
            y: o ? scene.groundY - scene.px(o.y) - height : 0
            readonly property string kind: o ? o.kind : ""

            // Bush: round leaves.
            Repeater {
                model: ob.kind === "bush" ? 3 : 0
                Rectangle {
                    required property int index
                    x: ob.width * (index * 0.3); y: ob.height * (index === 1 ? 0 : 0.25)
                    width: ob.width * 0.55; height: ob.height * (index === 1 ? 1 : 0.75); radius: width / 2
                    color: index === 1 ? "#16a34a" : "#15803d"; border.color: "#14532d"; border.width: Math.max(2, scene.k * 3)
                }
            }
            // Hydrant: red, with a cap and two arms.
            Item {
                visible: ob.kind === "hydrant"
                anchors.fill: parent
                Rectangle { x: parent.width * 0.18; y: parent.height * 0.2; width: parent.width * 0.64; height: parent.height * 0.8; radius: scene.k * 6; color: "#dc2626"; border.color: "#7f1d1d"; border.width: Math.max(2, scene.k * 3) }
                Rectangle { x: parent.width * 0.1; y: parent.height * 0.08; width: parent.width * 0.8; height: parent.height * 0.18; radius: height / 2; color: "#ef4444"; border.color: "#7f1d1d"; border.width: Math.max(2, scene.k * 3) }
                Rectangle { x: 0; y: parent.height * 0.45; width: parent.width; height: parent.height * 0.12; radius: height / 2; color: "#b91c1c" }
            }
            // Cat: orange, ears and a tail up.
            Item {
                visible: ob.kind === "cat"
                anchors.fill: parent
                Rectangle { x: parent.width * 0.2; y: parent.height * 0.35; width: parent.width * 0.62; height: parent.height * 0.5; radius: height / 2; color: "#f97316"; border.color: "#7c2d12"; border.width: Math.max(2, scene.k * 3) }
                Rectangle { x: 0; y: parent.height * 0.12; width: parent.width * 0.38; height: width; radius: width / 2; color: "#fb923c"; border.color: "#7c2d12"; border.width: Math.max(2, scene.k * 3) }
                Repeater {
                    model: 2
                    Rectangle {
                        required property int index
                        x: parent.width * (0.04 + index * 0.18); y: parent.height * 0.02
                        width: parent.width * 0.12; height: width; rotation: 45
                        color: "#fb923c"; border.color: "#7c2d12"; border.width: Math.max(1, scene.k * 2)
                    }
                }
                Rectangle { x: parent.width * 0.07; y: parent.height * 0.26; width: parent.width * 0.06; height: width; radius: width / 2; color: "#14532d" }
                Rectangle { x: parent.width * 0.78; y: 0; width: parent.width * 0.08; height: parent.height * 0.55; radius: width / 2; color: "#f97316"; rotation: 20 + Math.sin(scene.f / 5) * 15; transformOrigin: Item.Bottom }
                Repeater {
                    model: 2
                    Rectangle {
                        required property int index
                        x: parent.width * (0.28 + index * 0.36); y: parent.height * 0.78
                        width: parent.width * 0.1; height: parent.height * 0.22; radius: width / 2; color: "#ea580c"
                    }
                }
            }
            // Bird: blue, wings beating.
            Item {
                visible: ob.kind === "bird"
                anchors.fill: parent
                Rectangle { x: parent.width * 0.15; y: parent.height * 0.3; width: parent.width * 0.7; height: parent.height * 0.5; radius: height / 2; color: "#2563eb"; border.color: "#1e3a8a"; border.width: Math.max(2, scene.k * 3) }
                Rectangle { x: 0; y: parent.height * 0.48; width: parent.width * 0.2; height: parent.height * 0.14; color: "#f59e0b"; rotation: 10 }
                Rectangle { x: parent.width * 0.25; y: parent.height * 0.38; width: parent.width * 0.08; height: width; radius: width / 2; color: "white" }
                Rectangle {
                    x: parent.width * 0.4; y: parent.height * 0.45
                    width: parent.width * 0.38; height: parent.height * 0.18; radius: height / 2
                    color: "#3b82f6"; transformOrigin: Item.Left
                    rotation: (scene.f % 16) < 8 ? -55 : 35
                }
            }
            // Boxes: two, one on the other.
            Repeater {
                model: ob.kind === "boxes" ? 2 : 0
                Rectangle {
                    required property int index
                    x: index ? ob.width * 0.12 : 0
                    y: index ? 0 : ob.height * 0.48
                    width: ob.width * (index ? 0.76 : 1); height: ob.height * (index ? 0.5 : 0.52)
                    color: "#b45309"; border.color: "#78350f"; border.width: Math.max(2, scene.k * 3)
                    Rectangle { anchors.centerIn: parent; width: parent.width; height: Math.max(2, scene.k * 4); color: "#78350f"; opacity: 0.6 }
                    Rectangle { anchors.centerIn: parent; height: parent.height; width: Math.max(2, scene.k * 4); color: "#78350f"; opacity: 0.6 }
                }
            }
        }
    }

    // Bones in the air.
    Repeater {
        model: 8
        Bone {
            required property int index
            readonly property var b: (scene.f, scene.s && scene.s.bones && index < scene.s.bones.length ? scene.s.bones[index] : null)
            visible: b !== null && !b.got
            gold: b !== null && b.y > 2000
            size: scene.k * 54
            x: b ? scene.px(b.x) - width / 2 : 0
            y: b ? scene.groundY - scene.px(b.y) - height / 2 : 0
            rotation: (scene.f * 3) % 360
        }
    }

    // Jimmy: bigger while ducking low.
    Item {
        id: dogBox
        readonly property bool duck: (scene.f, scene.s ? scene.s.duck : false)
        width: scene.k * 100; height: scene.k * 88
        x: scene.px(Games.CORRE_X) - width / 2
        y: (scene.f, scene.s ? scene.groundY - scene.px(scene.s.h) - height : 0)
        opacity: scene.host ? scene.host.dogOpacity : 1
        transform: Scale { origin.y: dogBox.height; yScale: dogBox.duck ? 0.55 : 1; xScale: dogBox.duck ? 1.15 : 1 }
        JimmyDog {
            size: dogBox.height
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            running: (scene.f, scene.s ? scene.s.h === 0 : true)
            tilt: (scene.f, scene.s && scene.s.h > 0 ? (scene.s.vy > 0 ? -1 : 1) : 0)
        }
    }
}
