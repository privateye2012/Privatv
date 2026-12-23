import QtQuick
import PrivaTV
import "Games.js" as Games

// Voa, Jimmy! — sunset sky, hills going by, tree trunks with a gap.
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
            GradientStop { position: 0.0; color: "#1e1b4b" }
            GradientStop { position: 0.55; color: "#7c3aed" }
            GradientStop { position: 0.85; color: "#f97316" }
            GradientStop { position: 1.0; color: "#fbbf24" }
        }
    }
    // The sun, low.
    Rectangle {
        x: parent.width * 0.68; y: parent.height * 0.52
        width: parent.height * 0.3; height: width; radius: width / 2
        color: "#fde68a"; opacity: 0.85
    }
    // Hills far and near, each going by at its own pace.
    Repeater {
        model: 2
        Item {
            required property int index
            readonly property real pace: index === 0 ? 0.15 : 0.4
            anchors.fill: parent
            Repeater {
                model: 6
                Rectangle {
                    required property int index
                    readonly property real span: scene.width / 2.5
                    readonly property real off: (scene.f, scene.s ? scene.px(scene.s.dist) * parent.pace : 0)
                    x: (((index * span - off) % (span * 6)) + span * 6) % (span * 6) - span * 1.4
                    y: scene.height * (parent.index === 0 ? 0.62 : 0.74)
                    width: span * 1.4; height: width * 0.6; radius: width / 2
                    color: parent.index === 0 ? "#4c1d95" : "#3b0764"
                    opacity: parent.index === 0 ? 0.7 : 0.95
                }
            }
        }
    }

    // The trunks: one up, one down, the gap between them.
    Repeater {
        model: 8
        Item {
            id: pipe
            required property int index
            readonly property var p: (scene.f, scene.s && scene.s.pipes && index < scene.s.pipes.length ? scene.s.pipes[index] : null)
            readonly property real gap: p ? Games.voaGapAt(scene.s, p) : 0
            visible: p !== null
            x: p ? scene.px(p.x - Games.VOA_PIPE / 2) : 0
            width: scene.px(Games.VOA_PIPE)
            height: scene.height

            component Trunk: Rectangle {
                color: "#7c4a21"
                border.color: "#3f2410"; border.width: Math.max(2, scene.k * 3)
                // Bark lines.
                Repeater {
                    model: 3
                    Rectangle {
                        required property int index
                        x: parent.width * (0.22 + index * 0.25); y: 0
                        width: Math.max(2, scene.k * 4); height: parent.height
                        color: "#5c3416"; opacity: 0.6
                    }
                }
            }
            Trunk { width: parent.width; y: 0; height: pipe.p ? scene.px(pipe.gap - pipe.p.h / 2) : 0 }
            Trunk {
                width: parent.width
                y: pipe.p ? scene.px(pipe.gap + pipe.p.h / 2) : 0
                height: scene.height - y
            }
            // Leaves round the edges of the gap.
            Repeater {
                model: 2
                Rectangle {
                    required property int index
                    x: -width * 0.08
                    width: pipe.width * 1.16; height: scene.k * 30; radius: height / 2
                    y: pipe.p ? (index === 0 ? scene.px(pipe.gap - pipe.p.h / 2) - height * 0.6
                                             : scene.px(pipe.gap + pipe.p.h / 2) - height * 0.4) : 0
                    color: "#16a34a"; border.color: "#14532d"; border.width: Math.max(2, scene.k * 3)
                }
            }
            Bone {
                visible: pipe.p && pipe.p.bone
                size: scene.k * 54
                anchors.horizontalCenter: parent.horizontalCenter
                y: pipe.p ? scene.px(pipe.gap) - height / 2 : 0
                rotation: (scene.f * 2) % 360
            }
        }
    }

    // The ground at the bottom, going by.
    Rectangle {
        y: scene.px(Games.VOA_GROUND)
        width: parent.width; height: parent.height - y
        color: "#15803d"
        Repeater {
            model: 18
            Rectangle {
                required property int index
                readonly property real step: scene.width / 16
                x: index * step - (scene.f, scene.s ? scene.px(scene.s.dist) % step : 0)
                y: 0; width: step / 2; height: scene.k * 10
                color: "#22c55e"
            }
        }
    }

    // Jimmy, with wings that beat when OK is pressed.
    Item {
        id: dogBox
        readonly property real flapAge: (scene.f, scene.s ? scene.s.t - scene.s.flap : 99)
        x: scene.px(Games.VOA_X) - width / 2
        y: (scene.f, scene.s ? scene.px(scene.s.y) : 0) - height / 2
        width: scene.k * 80; height: scene.k * 70
        opacity: scene.host ? scene.host.dogOpacity : 1
        rotation: (scene.f, scene.s ? Math.max(-25, Math.min(50, scene.s.vy * 0.35)) : 0)
        Repeater {
            model: 2
            Rectangle {
                required property int index
                x: dogBox.width * 0.32; y: dogBox.height * 0.25
                width: dogBox.width * 0.38; height: dogBox.height * 0.6; radius: width / 2
                color: index ? "#e0f2fe" : "#bae6fd"
                border.color: "#64748b"; border.width: 1
                transformOrigin: Item.Bottom
                rotation: (index ? -1 : 1) * 20 - (dogBox.flapAge < 12 ? 70 - dogBox.flapAge * 5 : 10)
            }
        }
        JimmyDog {
            size: dogBox.height
            anchors.centerIn: parent
            running: true
        }
    }
}
