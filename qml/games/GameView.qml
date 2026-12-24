import QtQuick
import PrivaTV
import PrivaTV.Core
import "Games.js" as Games

// Runs one game: 60 ticks a second whatever the screen does, the keys held
// at each tick recorded (so it can be saved and watched again), and the
// score, level and lives on top. With `replay` set it plays a saved game
// instead of reading the keys.
Item {
    id: host
    property string game: "voa"
    property var s: null
    property int frame: 0              // bumps every drawn frame: the scenes redraw
    property int slow: 0               // every sixth: the numbers on top
    property bool running: false
    property var replay: null          // {seed, inputs, ticks}
    property int speed: 1              // replays: 1, 2 or 4 times faster
    property int best: 0               // to show "Recorde" on screen
    property string leader: ""         // "1.º Ana · 3 480"
    signal ended()

    // Keys: held now, tapped since the last tick (a press and release
    // between two ticks still counts), and short taps of the arrows held a
    // little (8 ticks) so a remote that only taps still moves Jimmy.
    property int held: 0
    property int tapped: 0
    property var pressAt: ({})
    property var releaseAt: ({})
    property var events: []
    property int lastMask: 0
    property var replayEvents: []
    property int replayIndex: 0
    property int replayMask: 0
    property real acc: 0

    readonly property real k: width / 1600       // field pixels -> screen
    function px(v) { return v * k / 10 }

    function start(seed) {
        s = Games.create(game, seed || Games.newSeed())
        held = 0; tapped = 0; pressAt = ({}); releaseAt = ({})
        events = []; lastMask = 0
        replayEvents = replay ? Games.decode(replay.inputs) : []
        replayIndex = 0; replayMask = 0
        acc = 0
        frame++; slow++
        running = true
    }
    function result() {
        return { score: s.score, level: s.level, ticks: s.t, seed: s.seed, ver: s.ver, won: s.won,
                 inputs: Games.encode(events) }
    }

    function keyDown(bit) {
        if (!s || replay) return
        held |= bit
        tapped |= bit
        pressAt[bit] = s.t
        releaseAt[bit] = -1
    }
    function keyUp(bit) {
        if (!s || replay) return
        var hold = bit === Games.LEFT || bit === Games.RIGHT || bit === Games.DOWN ? 8 : 0
        if (hold && s.t - (pressAt[bit] || 0) < hold) releaseAt[bit] = pressAt[bit] + hold
        else held &= ~bit
    }
    function releaseAll() { held = 0; tapped = 0 }

    function tick() {
        var mask
        if (replay) {
            while (replayIndex < replayEvents.length && replayEvents[replayIndex][0] <= s.t + 1)
                replayMask = replayEvents[replayIndex++][1]
            mask = replayMask
        } else {
            for (var b in releaseAt)
                if (releaseAt[b] >= 0 && releaseAt[b] <= s.t) { held &= ~Number(b); releaseAt[b] = -1 }
            mask = held | tapped
            tapped = 0
            if (mask !== lastMask) { events.push([s.t + 1, mask]); lastMask = mask }
        }
        Games.step(s, mask)
    }

    function advance(dt) {
        if (!s || s.over) return
        acc += Math.min(dt, 0.1) * Games.TPS * (replay ? speed : 1)
        var n = Math.floor(acc)
        acc -= n
        for (var i = 0; i < n && !s.over; ++i) {
            tick()
            if (replay && replay.ticks && s.t >= replay.ticks) s.over = true
        }
        frame++
        if (frame % 6 === 0 || s.over) slow++
        if (s.over) { running = false; ended() }
    }

    FrameAnimation {
        running: host.running
        onTriggered: host.advance(frameTime)
    }

    // A hit shakes the picture for a moment.
    readonly property real shake: s && s.t - s.hurtAt < 18 ? ((s.t % 4) - 1.5) * k * 5 : 0
    readonly property real dogOpacity: (frame, s && s.inv > 0 && s.inv % 12 < 6) ? 0.35 : 1

    Item {
        id: field
        width: parent.width; height: parent.height
        x: host.shake
        clip: true
        Loader {
            anchors.fill: parent
            active: host.s !== null
            source: host.game === "voa" ? "VoaScene.qml" : host.game === "corre" ? "CorreScene.qml"
                  : host.game === "chuva" ? "ChuvaScene.qml" : "NeveScene.qml"
            onLoaded: item.host = host
        }

        Loader { anchors.fill: parent; active: host.s !== null; sourceComponent: popsPart }
    }

    readonly property real progress: !s ? 0 : game === "voa" ? s.passed / 8 : game === "corre" ? s.lm / 200
                                     : game === "chuva" ? s.caught / 25 : s.lm / 250

    // (Made with the first game: the player has one of these, not always used.)
    Loader { anchors.fill: parent; active: host.s !== null; sourceComponent: numbersPart }

    Component {
        id: popsPart
        Item {
            // "+50" where it happened, rising and fading.
            Repeater {
                model: 12
                Text {
                    textFormat: Text.PlainText
                    required property int index
                    readonly property var p: (host.frame, host.s && index < host.s.pops.length ? host.s.pops[index] : null)
                    readonly property int age: p ? host.s.t - p.t : 0
                    visible: p !== null
                    x: p ? host.px(p.x) - width / 2 : 0
                    y: p ? host.px(p.y) - age * host.k * 1.2 : 0
                    opacity: 1 - age / 50
                    text: p ? p.text : ""
                    color: p && p.color ? p.color : "white"
                    font.pixelSize: Theme.px(34); font.bold: true
                    style: Text.Outline; styleColor: "#a0000000"
                }
            }
        }
    }

    Component {
        id: numbersPart
        Item {
            // ------------------------------------------------------------ on top
            // A soft shade under the numbers (the snow is white).
            Rectangle {
                width: parent.width; height: Theme.px(190)
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#70000000" }
                    GradientStop { position: 1.0; color: "#00000000" }
                }
            }
            Column {
                x: Theme.px(40); y: Theme.px(28)
                spacing: Theme.px(4)
                Text {
                    textFormat: Text.PlainText
                    text: (host.slow, host.s ? host.s.score.toLocaleString(Qt.locale(), "f", 0) : "0")
                    color: "white"; font.pixelSize: Theme.px(64); font.bold: true
                    style: Text.Outline; styleColor: "#90000000"
                }
                Row {
                    spacing: Theme.px(14)
                    Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        text: (host.slow, host.s ? I18n.s.gameLevelOf.replace("%1", host.s.level).replace("%2", Games.LEVELS) : "")
                        color: "white"; font.pixelSize: Theme.px(26); font.bold: true
                        style: Text.Outline; styleColor: "#90000000"
                    }
                    // How much of the level is done.
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.px(180); height: Theme.px(8); radius: height / 2
                        color: "#60000000"
                        Rectangle {
                            height: parent.height; radius: height / 2
                            width: parent.width * Math.min(1, (host.slow, host.progress))
                            color: Theme.accent2
                        }
                    }
                }
                // Lives as bones.
                Row {
                    spacing: Theme.px(8)
                    topPadding: Theme.px(6)
                    Repeater {
                        model: 3
                        Bone {
                            required property int index
                            size: Theme.px(40)
                            opacity: (host.slow, host.s && index < host.s.lives) ? 1 : 0.18
                        }
                    }
                }
            }
            Column {
                anchors { right: parent.right; rightMargin: Theme.px(40) }
                y: Theme.px(34)
                spacing: Theme.px(6)
                Text {
                    textFormat: Text.PlainText
                    anchors.right: parent.right
                    visible: host.best > 0
                    text: I18n.s.gameRecord + "  " + Math.max(host.best, (host.slow, host.s ? host.s.score : 0)).toLocaleString(Qt.locale(), "f", 0)
                    color: "white"; font.pixelSize: Theme.px(26); font.bold: true
                    style: Text.Outline; styleColor: "#90000000"
                }
                Text {
                    textFormat: Text.PlainText
                    anchors.right: parent.right
                    visible: host.leader !== ""
                    text: host.leader
                    color: "#fbbf24"; font.pixelSize: Theme.px(24); font.bold: true
                    style: Text.Outline; styleColor: "#90000000"
                }
            }

            // "Nível 4" for two seconds when a level starts.
            Column {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: -parent.height * 0.18
                readonly property int age: (host.frame, host.s ? host.s.t - host.s.levelAt : 999)
                visible: age < 120 && host.running && host.s && !host.s.over
                opacity: age < 90 ? 1 : (120 - age) / 30
                scale: age < 10 ? 0.6 + age * 0.04 : 1
                spacing: Theme.px(4)
                Text {
                    textFormat: Text.PlainText
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: host.s ? I18n.s.gameLevel.replace("%1", host.s.level) : ""
                    color: "white"; font.pixelSize: Theme.px(96); font.bold: true
                    style: Text.Outline; styleColor: "#a0000000"
                }
                Text {
                    textFormat: Text.PlainText
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: host.s && host.s.level > 1
                    text: host.s && host.s.level === Games.LEVELS ? I18n.s.gameLastLevel : I18n.s.gameFaster
                    color: "#fbbf24"; font.pixelSize: Theme.px(34); font.bold: true
                    style: Text.Outline; styleColor: "#a0000000"
                }
            }
        }
    }
}
