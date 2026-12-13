import QtQuick
import PrivaTV.Core

// A little maze game while a film opens: Jimmy eats the biscuits and runs
// from the cats; a bone makes the cats run from him for a few seconds.
// The player page shows it while loading and closes it when the film is
// ready. Driven with the arrows (turn(dx, dy)).
Item {
    id: game

    readonly property var maze: [
        "#####################",
        "#o........#........o#",
        "#.##.####.#.####.##.#",
        "#...................#",
        "#.##.#.#######.#.##.#",
        "#....#....#....#....#",
        "####.####.#.####.####",
        "#.......#...#.......#",
        "#.##.#..#.#.#..#.##.#",
        "#....#.........#....#",
        "#.##.###.###.###.##.#",
        "#o.................o#",
        "#####################"
    ]
    readonly property int cols: maze[0].length
    readonly property int rows: maze.length
    readonly property real tile: Math.floor(Math.min(width / cols, height / rows))
    readonly property var startPos: ({ c: 10, r: 9 })
    readonly property var den: [{ c: 9, r: 7 }, { c: 10, r: 7 }, { c: 11, r: 7 }]

    property bool running: false      // the cats wake up at the first arrow
    property bool played: false       // the person pressed an arrow
    property bool active: false       // the page shows the game
    property int score: 0
    property int lives: 3
    property int level: 1
    property int remaining: 0
    property int combo: 0
    property real scaredUntil: 0
    property bool scared: false
    property string message: ""
    property int best: Number(Settings.values.gameBest) || 0
    // The level you got to: every game starts there (kept with the profile).
    readonly property int savedLevel: Math.max(1, Number(Settings.values.gameLevel) || 1)

    // Jimmy
    property int dc: 0
    property int dr: 0
    property int wantC: 1
    property int wantR: 0
    property int jc: startPos.c
    property int jr: startPos.r
    property bool faceLeft: false

    implicitWidth: cols * tile
    implicitHeight: rows * tile

    function wall(c, r) { return r < 0 || r >= rows || c < 0 || c >= cols || maze[r].charAt(c) === "#" }

    function turn(x, y) {
        wantC = x; wantR = y
        played = true
        if (!running && active && lives > 0) { running = true; message = "" }
    }

    function reset() {
        score = 0; lives = 3; level = savedLevel
        running = false
        message = ""
        newLevel()
    }
    function newLevel() {
        pellets.clear()
        var n = 0
        for (var r = 0; r < rows; ++r)
            for (var c = 0; c < cols; ++c) {
                var ch = maze[r].charAt(c)
                if (ch === "#") continue
                if (r === startPos.r && c === startPos.c) continue
                if (r === 7 && c >= 9 && c <= 11) continue
                pellets.append({ c: c, r: r, big: ch === "o", eaten: false })
                ++n
            }
        remaining = n
        placeAll()
    }
    function placeAll() {
        jc = startPos.c; jr = startPos.r; dc = 0; dr = 0; wantC = 1; wantR = 0; faceLeft = false
        // A head start: the cats leave the house one by one.
        for (var i = 0; i < cats.count; ++i) cats.itemAt(i).home(2500 + i * 2000)
        scared = false
    }
    function pelletAt(c, r) {
        for (var i = 0; i < pellets.count; ++i) {
            var p = pellets.get(i)
            if (p.c === c && p.r === r) return p.eaten ? -1 : i
        }
        return -1
    }

    function stepJimmy() {
        if (!wall(jc + wantC, jr + wantR)) { dc = wantC; dr = wantR }
        if (wall(jc + dc, jr + dr)) return
        jc += dc; jr += dr
        if (dc !== 0) faceLeft = dc < 0
        var i = pelletAt(jc, jr)
        if (i >= 0) {
            var big = pellets.get(i).big
            pellets.setProperty(i, "eaten", true)
            score += big ? 50 : 10
            --remaining
            if (big) { scared = true; combo = 0; scaredTimer.restart() }
            if (remaining === 0) {
                level += 1
                if (level > savedLevel) Settings.set("gameLevel", level)
                message = I18n.s.gameLevel.replace("%1", level)
                running = false
                pauseTimer.restart()
                newLevel()
                return
            }
        }
        checkHits()
    }

    function checkHits() {
        for (var i = 0; i < cats.count; ++i) {
            var cat = cats.itemAt(i)
            if (!cat.out || cat.c !== jc || cat.r !== jr) continue
            if (cat.fleeing) {
                combo += 1
                score += 100 * combo
                cat.home(2500)
            } else {
                caught()
                return
            }
        }
    }

    function caught() {
        running = false
        lives -= 1
        saveBest()
        if (lives <= 0) {
            message = I18n.s.gameOver
            overTimer.restart()
        } else {
            message = I18n.s.gameCaught
            pauseTimer.restart()
            placeAll()
        }
    }

    function saveBest() { if (score > best) { best = score; Settings.set("gameBest", best) } }
    onActiveChanged: if (active) { played = false; reset() } else { running = false; saveBest() }

    ListModel { id: pellets }

    Timer {
        interval: Math.max(110, 165 - (game.level - 1) * 10)
        repeat: true
        running: game.active && game.running
        onTriggered: game.stepJimmy()
    }
    Timer {
        id: scaredTimer
        interval: Math.max(3500, 7000 - (game.level - 1) * 700)
        onTriggered: game.scared = false
    }
    Timer { id: pauseTimer; interval: 1400; onTriggered: { if (game.lives > 0 && game.active) { game.message = ""; game.running = true } } }
    Timer { id: overTimer; interval: 2200; onTriggered: if (game.active) game.reset() }

    // ------------------------------------------------------------- drawing

    Item {
        id: board
        width: game.cols * game.tile
        height: game.rows * game.tile
        anchors.centerIn: parent

        // Walls: rounded blocks, one per wall tile, softly joined.
        Repeater {
            model: game.rows * game.cols
            delegate: Rectangle {
                readonly property int c: index % game.cols
                readonly property int r: Math.floor(index / game.cols)
                visible: game.maze[r].charAt(c) === "#"
                // Joined to the neighbouring walls, so they read as shapes.
                readonly property bool wl: c > 0 && game.maze[r].charAt(c - 1) === "#"
                readonly property bool wr: c < game.cols - 1 && game.maze[r].charAt(c + 1) === "#"
                readonly property bool wu: r > 0 && game.maze[r - 1].charAt(c) === "#"
                readonly property bool wd: r < game.rows - 1 && game.maze[r + 1].charAt(c) === "#"
                readonly property real g: game.tile * 0.16
                x: c * game.tile + (wl ? 0 : g); y: r * game.tile + (wu ? 0 : g)
                width: game.tile - (wl ? 0 : g) - (wr ? 0 : g)
                height: game.tile - (wu ? 0 : g) - (wd ? 0 : g)
                radius: (wl || wr) && (wu || wd) ? 0 : game.tile * 0.2
                color: "#4c3aa8"
            }
        }

        // Biscuits and bones.
        Repeater {
            model: pellets
            delegate: Item {
                x: model.c * game.tile; y: model.r * game.tile
                width: game.tile; height: game.tile
                visible: !model.eaten
                Rectangle {
                    visible: !model.big
                    anchors.centerIn: parent
                    width: game.tile * 0.24; height: width; radius: width * 0.3
                    rotation: 45
                    color: "#e9b872"
                }
                Item {
                    visible: model.big
                    anchors.centerIn: parent
                    width: game.tile * 0.8; height: game.tile * 0.36
                    rotation: -30
                    Rectangle { anchors.centerIn: parent; width: parent.width * 0.7; height: parent.height * 0.42; color: "#f5ecd9" }
                    Repeater {
                        model: 4
                        Rectangle {
                            width: parent.height * 0.58; height: width; radius: width / 2
                            color: "#f5ecd9"
                            x: index % 2 ? parent.width - width : 0
                            y: index < 2 ? 0 : parent.height - height
                        }
                    }
                    SequentialAnimation on scale {
                        running: model.big && !model.eaten && game.active
                        loops: Animation.Infinite
                        NumberAnimation { to: 1.2; duration: 450 }
                        NumberAnimation { to: 0.9; duration: 450 }
                    }
                }
            }
        }

        // The cats.
        Repeater {
            id: cats
            model: 3
            delegate: Item {
                id: cat
                property int c: game.den[index].c
                property int r: game.den[index].r
                property int vc: 0
                property int vr: -1
                property bool out: false
                readonly property bool fleeing: game.scared && out
                readonly property real smart: [0.75, 0.5, 0.3][index]

                function home(delay) {
                    out = false
                    c = game.den[index].c; r = game.den[index].r
                    vc = 0; vr = -1
                    wake.interval = Math.max(1, delay); wake.restart()
                }
                // Counts only while the game runs (not before the first arrow).
                Timer { id: wake; running: game.active && game.running && !cat.out; onTriggered: cat.out = true }

                function step() {
                    var dirs = [[1, 0], [-1, 0], [0, 1], [0, -1]]
                    var opts = []
                    for (var i = 0; i < 4; ++i) {
                        var d = dirs[i]
                        if (d[0] === -vc && d[1] === -vr) continue   // no turning back
                        if (!game.wall(c + d[0], r + d[1])) opts.push(d)
                    }
                    if (!opts.length) opts = [[-vc, -vr]]
                    var pick = opts[Math.floor(Math.random() * opts.length)]
                    if (Math.random() < smart) {
                        // Towards Jimmy, or away from him when scared.
                        var bestD = 1e9
                        for (var k = 0; k < opts.length; ++k) {
                            var nc = c + opts[k][0], nr = r + opts[k][1]
                            var dist = Math.abs(nc - game.jc) + Math.abs(nr - game.jr)
                            if (fleeing) dist = -dist
                            if (dist < bestD) { bestD = dist; pick = opts[k] }
                        }
                    }
                    vc = pick[0]; vr = pick[1]
                    c += vc; r += vr
                    game.checkHits()
                }
                Timer {
                    interval: cat.fleeing ? 300 : Math.max(150, 215 - (game.level - 1) * 12 - index * 8)
                    repeat: true
                    running: game.active && game.running && cat.out
                    onTriggered: cat.step()
                }

                x: c * game.tile; y: r * game.tile
                width: game.tile; height: game.tile
                Behavior on x { enabled: cat.out; NumberAnimation { duration: 180 } }
                Behavior on y { enabled: cat.out; NumberAnimation { duration: 180 } }
                // A cat face: head, two ears, eyes looking where it goes.
                Item {
                    id: face
                    anchors.centerIn: parent
                    width: game.tile * 0.82; height: width
                    opacity: cat.out ? 1 : 0.6
                    readonly property color fur: cat.fleeing ? "#60a5fa" : ["#fb923c", "#a3a3a3", "#f472b6"][index]
                    Repeater {
                        model: 2
                        Rectangle {
                            width: face.width * 0.36; height: width
                            color: face.fur
                            rotation: 45
                            x: index ? face.width * 0.6 : face.width * 0.04
                            y: face.height * 0.06
                        }
                    }
                    Rectangle {
                        width: face.width; height: face.height * 0.82
                        y: face.height * 0.18
                        radius: height / 2
                        color: face.fur
                        Repeater {
                            model: 2
                            Rectangle {
                                width: face.width * 0.24; height: width; radius: width / 2
                                color: "white"
                                x: (index ? 0.56 : 0.2) * face.width
                                y: parent.height * 0.22
                                Rectangle {
                                    width: parent.width * 0.55; height: width; radius: width / 2
                                    color: cat.fleeing ? "#1e3a8a" : "#111"
                                    x: (parent.width - width) / 2 + cat.vc * parent.width * 0.2
                                    y: (parent.height - height) / 2 + cat.vr * parent.height * 0.2
                                }
                            }
                        }
                        Rectangle {   // nose
                            width: face.width * 0.12; height: width * 0.7; radius: height / 2
                            color: "#7f1d1d"
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: parent.height * 0.6
                        }
                    }
                }
                Text {
                    visible: !game.running && !cat.out && game.message === ""
                    x: parent.width * 0.6; y: -parent.height * 0.2
                    text: "z"
                    color: "#c4b5fd"; font.pixelSize: game.tile * 0.4; font.bold: true
                }
            }
        }

        // Jimmy.
        Item {
            id: jimmy
            x: game.jc * game.tile; y: game.jr * game.tile
            width: game.tile; height: game.tile
            Behavior on x { enabled: game.running; NumberAnimation { duration: 150 } }
            Behavior on y { enabled: game.running; NumberAnimation { duration: 150 } }
            AnimatedSprite {
                anchors.centerIn: parent
                width: game.tile * 1.05; height: width
                source: "qrc:/PrivaTV/assets/jimmy-run.png"
                frameWidth: 128; frameHeight: 128
                frameCount: 48
                frameRate: 24
                interpolate: false
                running: game.active && game.running
                transform: Scale { origin.x: game.tile * 0.625; xScale: game.faceLeft ? -1 : 1 }
            }
        }

        // Level / caught / game over, over the board.
        Rectangle {
            visible: game.message !== ""
            anchors.centerIn: parent
            width: msgText.implicitWidth + game.tile * 1.4
            height: msgText.implicitHeight + game.tile * 0.8
            radius: height / 2
            color: "#e6101119"
            border.color: Theme.accent
            border.width: 2
            Text {
                id: msgText
                anchors.centerIn: parent
                text: game.message
                color: "white"
                font.pixelSize: game.tile * 0.6; font.bold: true
            }
        }
    }
}
