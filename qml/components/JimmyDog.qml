import QtQuick
import QtQuick.Window
import PrivaTV

// Jimmy seen from the side, drawn in parts (no background): black and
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
    // One running cycle: 0..1 (the legs, ears and tail all follow it).
    property real phase: 0
    // (Not while nobody sees him: hidden behind a film he had the whole
    // screen drawn again and again.)
    NumberAnimation on phase {
        running: dog.running && dog.visible
        from: 0; to: 1; duration: 300
        loops: Animation.Infinite
    }
    readonly property real swing: dog.running ? Math.sin(phase * 2 * Math.PI) : 0
    readonly property real bob: dog.running ? Math.abs(Math.sin(phase * 2 * Math.PI)) : 0

    width: size * 1.15
    height: size
    rotation: tilt * 18 * (faceLeft ? -1 : 1)
    Behavior on rotation { NumberAnimation { duration: 120 } }

    // Each part is a picture (see gameart.h), so that all of them go to the
    // screen together. Sizes in hundredths of his height.
    component Part: Image {
        property string part
        property rect box       // what the picture shows, in those units
        x: box.x * dog.u; y: box.y * dog.u
        width: box.width * dog.u; height: box.height * dog.u
        source: "image://art/dog/" + part
        sourceSize.width: Math.ceil(box.width * dog.artUnit)
    }
    // (Drawn again only when he grows a good deal, not at every step.)
    readonly property real artUnit: Math.max(1, Math.ceil(size * Math.min(3, Screen.devicePixelRatio) / 32)) * 0.32

    component Leg: Item {
        id: leg
        property bool far: false
        width: 9 * dog.u; height: 28 * dog.u
        transformOrigin: Item.Top
        Part { part: leg.far ? "legfar" : "leg"; box: Qt.rect(-2.5, -1, 15, 32) }
    }

    Item {
        id: art
        width: 115 * dog.u; height: 100 * dog.u
        y: -dog.bob * 4 * dog.u
        transform: Scale { origin.x: art.width / 2; xScale: dog.faceLeft ? -1 : 1 }

        // Far legs (behind the body).
        Leg { x: 30 * dog.u; y: 58 * dog.u; far: true; rotation: -dog.swing * 32 }
        Leg { x: 68 * dog.u; y: 58 * dog.u; far: true; rotation: dog.swing * 32 }
        // Tail: fluffy, wagging.
        Item {
            x: 15 * dog.u; y: 20 * dog.u
            width: 12 * dog.u; height: 30 * dog.u
            transformOrigin: Item.Bottom
            rotation: -25 + dog.swing * 22
            Part { part: "tail"; box: Qt.rect(-2.5, -5, 17, 36) }
        }
        // Body, tan belly, white chest.
        Part { part: "body"; box: Qt.rect(19, 35, 65, 34) }
        // Near legs (in front of the body), opposite to the far ones.
        Leg { x: 24 * dog.u; y: 58 * dog.u; rotation: dog.swing * 32 }
        Leg { x: 62 * dog.u; y: 58 * dog.u; rotation: -dog.swing * 32 }
        // Head, snout, nose, eye; tongue.
        Part { part: "head"; box: Qt.rect(61, 2, 53, 45) }
        Part { part: "tongue"; box: Qt.rect(92.5, 36.5, 9, 12 + dog.bob * 3) }
        // Floppy ear, flapping with the run.
        Item {
            x: 68 * dog.u; y: 10 * dog.u
            width: 17 * dog.u; height: 28 * dog.u
            transformOrigin: Item.Top
            rotation: 28 + dog.swing * 14
            Part { part: "ear"; box: Qt.rect(-1, -1, 19, 30) }
        }
    }
}
