import QtQuick
import PrivaTV

// Jimmy seen from the side, drawn with shapes (no background): black and
// tan, white chest and paws, tongue out. While "running" the legs trot,
// the tail wags, the ears flap and the body bobs. Faces right; faceLeft
// mirrors it, and "tilt" points the nose up or down (-1 / 1).
Item {
    id: dog
    property real size: 64
    property bool running: true
    property bool faceLeft: false
    property int tilt: 0

    readonly property real u: size / 100
    readonly property color fur: "#1d1713"
    readonly property color furFar: "#120e0b"
    readonly property color tan: "#c98a4b"
    readonly property color white: "#f5f1ea"
    // A warm rim so the black dog stands out on a dark screen.
    readonly property color rim: "#8a6a4f"
    readonly property real rimW: Math.max(1, 2 * u)

    // One running cycle: 0..1 (the legs, ears and tail all follow it).
    property real phase: 0
    NumberAnimation on phase {
        running: dog.running
        from: 0; to: 1; duration: 300
        loops: Animation.Infinite
    }
    readonly property real swing: dog.running ? Math.sin(phase * 2 * Math.PI) : 0
    readonly property real bob: dog.running ? Math.abs(Math.sin(phase * 2 * Math.PI)) : 0

    width: size * 1.15
    height: size
    rotation: tilt * 18 * (faceLeft ? -1 : 1)
    Behavior on rotation { NumberAnimation { duration: 120 } }

    component Leg: Item {
        property real angle: 0
        property bool far: false
        width: 9 * dog.u; height: 28 * dog.u
        transformOrigin: Item.Top
        rotation: angle
        Rectangle { width: parent.width; height: parent.height * 0.62; radius: width / 2; color: far ? dog.furFar : dog.fur
                    border.color: far ? Qt.darker(dog.rim, 1.6) : dog.rim; border.width: dog.rimW }
        Rectangle {
            y: parent.height * 0.45
            width: parent.width; height: parent.height * 0.45; radius: width / 2
            color: far ? Qt.darker(dog.tan, 1.35) : dog.tan
        }
        Rectangle {
            y: parent.height - height * 0.8
            x: -1.5 * dog.u
            width: parent.width + 4 * dog.u; height: 7 * dog.u; radius: height / 2
            color: far ? Qt.darker(dog.white, 1.3) : dog.white
        }
    }

    Item {
        id: art
        width: 115 * dog.u; height: 100 * dog.u
        y: -dog.bob * 4 * dog.u
        transform: Scale { origin.x: art.width / 2; xScale: dog.faceLeft ? -1 : 1 }

        // Far legs (behind the body).
        Leg { x: 30 * dog.u; y: 58 * dog.u; far: true; angle: -dog.swing * 32 }
        Leg { x: 68 * dog.u; y: 58 * dog.u; far: true; angle: dog.swing * 32 }

        // Tail: fluffy, wagging.
        Item {
            x: 15 * dog.u; y: 20 * dog.u
            width: 12 * dog.u; height: 30 * dog.u
            transformOrigin: Item.Bottom
            rotation: -25 + dog.swing * 22
            Rectangle { anchors.bottom: parent.bottom; anchors.horizontalCenter: parent.horizontalCenter
                        width: 8 * dog.u; height: parent.height; radius: width / 2; color: dog.fur; border.color: dog.rim; border.width: dog.rimW }
            Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: -4 * dog.u
                        width: 15 * dog.u; height: 18 * dog.u; radius: width / 2; color: dog.fur; border.color: dog.rim; border.width: dog.rimW }
            Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: -2 * dog.u
                        width: 7 * dog.u; height: 9 * dog.u; radius: width / 2; color: dog.tan; opacity: 0.8 }
        }

        // Body, tan belly, white chest.
        Rectangle { x: 20 * dog.u; y: 36 * dog.u; width: 62 * dog.u; height: 32 * dog.u; radius: 16 * dog.u; color: dog.fur; border.color: dog.rim; border.width: dog.rimW }
        Rectangle { x: 28 * dog.u; y: 57 * dog.u; width: 42 * dog.u; height: 11 * dog.u; radius: 5.5 * dog.u; color: dog.tan }
        Rectangle { x: 64 * dog.u; y: 44 * dog.u; width: 19 * dog.u; height: 24 * dog.u; radius: 9.5 * dog.u; color: dog.white }

        // Near legs (in front of the body), opposite to the far ones.
        Leg { x: 24 * dog.u; y: 58 * dog.u; angle: dog.swing * 32 }
        Leg { x: 62 * dog.u; y: 58 * dog.u; angle: -dog.swing * 32 }

        // Head.
        Rectangle { x: 62 * dog.u; y: 10 * dog.u; width: 36 * dog.u; height: 36 * dog.u; radius: width / 2; color: dog.fur; border.color: dog.rim; border.width: dog.rimW }
        Rectangle { x: 70 * dog.u; y: 3 * dog.u; width: 12 * dog.u; height: 12 * dog.u; radius: width / 2; color: dog.fur; border.color: dog.rim; border.width: dog.rimW }   // fluffy top
        Rectangle { x: 80 * dog.u; y: 5 * dog.u; width: 10 * dog.u; height: 10 * dog.u; radius: width / 2; color: dog.fur; border.color: dog.rim; border.width: dog.rimW }
        // Snout, nose, tongue.
        Rectangle { x: 86 * dog.u; y: 27 * dog.u; width: 24 * dog.u; height: 14 * dog.u; radius: 7 * dog.u; color: dog.tan }
        Rectangle { x: 104 * dog.u; y: 25 * dog.u; width: 9 * dog.u; height: 8 * dog.u; radius: 4 * dog.u; color: "#0b0908" }
        Rectangle {
            x: 93 * dog.u; y: 37 * dog.u
            width: 8 * dog.u; height: (11 + dog.bob * 3) * dog.u; radius: 4 * dog.u
            color: "#f472b6"
            Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: 2 * dog.u; width: 1.2 * dog.u; height: parent.height * 0.5; color: "#db2777" }
        }
        // Eye with a shine, tan eyebrow.
        Rectangle {
            x: 82 * dog.u; y: 19 * dog.u; width: 10 * dog.u; height: 10 * dog.u; radius: width / 2; color: "#3b2413"
            Rectangle { x: 5.5 * dog.u; y: 1.5 * dog.u; width: 3 * dog.u; height: 3 * dog.u; radius: width / 2; color: "white" }
        }
        Rectangle { x: 81 * dog.u; y: 13 * dog.u; width: 7 * dog.u; height: 5 * dog.u; radius: 2.5 * dog.u; color: dog.tan }
        // Floppy ear, flapping with the run.
        Item {
            x: 68 * dog.u; y: 10 * dog.u
            width: 17 * dog.u; height: 28 * dog.u
            transformOrigin: Item.Top
            rotation: 28 + dog.swing * 14
            Rectangle { anchors.fill: parent; radius: width / 2; color: dog.fur; border.color: dog.rim; border.width: dog.rimW }
            Rectangle { anchors.centerIn: parent; width: parent.width * 0.5; height: parent.height * 0.6; radius: width / 2; color: dog.tan; opacity: 0.9 }
        }
    }
}
