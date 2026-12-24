import QtQuick
import QtQuick.Window
import PrivaTV.Core
import PrivaTV

// A little maze game while a film opens: Jimmy chases the bones and runs
// from the cats; a bone makes the cats run from him for a few seconds.
// The player page shows it while loading and closes it when the film is
// ready. Driven with the arrows (turn(dx, dy)).
Item {
    id: game

    // A new maze every level (and every game): symmetric, with no dead
    // ends, the cats' house in the middle and Jimmy just below it.
    property var maze: makeMaze()
    function makeMaze() {
        var W = 21, H = 13, g = [], r, c
        for (r = 0; r < H; ++r) { g.push([]); for (c = 0; c < W; ++c) g[r].push("#") }
        var cellC = [1, 3, 5, 7, 9], cellR = [1, 3, 5, 7, 9, 11]
        for (r = 0; r < cellR.length; ++r) for (c = 0; c < cellC.length; ++c) g[cellR[r]][cellC[c]] = "."
        function inHalf(cc, rr) { return cc >= 1 && cc <= 9 && rr >= 1 && rr <= 11 }
        var dirs = [[2, 0], [-2, 0], [0, 2], [0, -2]]
        function shuffled(a) {
            a = a.slice()
            for (var i = a.length - 1; i > 0; --i) { var k = Math.floor(Math.random() * (i + 1)); var t = a[i]; a[i] = a[k]; a[k] = t }
            return a
        }
        // A random tree through the left half...
        var seen = {}, stack = [[9, 7]]
        seen["9,7"] = true
        while (stack.length) {
            var cur = stack[stack.length - 1], moved = false, ds = shuffled(dirs)
            for (var d = 0; d < 4; ++d) {
                var nc = cur[0] + ds[d][0], nr = cur[1] + ds[d][1]
                if (!inHalf(nc, nr) || seen[nc + "," + nr]) continue
                g[cur[1] + ds[d][1] / 2][cur[0] + ds[d][0] / 2] = "."
                seen[nc + "," + nr] = true
                stack.push([nc, nr]); moved = true
                break
            }
            if (!moved) stack.pop()
        }
        // ...the middle column: the house (row 7), Jimmy's start (row 9)
        // and one more way across...
        g[7][10] = "."; g[9][10] = "."
        g[[1, 3, 5, 11][Math.floor(Math.random() * 4)]][10] = "."
        // ...a few shortcuts, and every dead end opened up.
        function walls(cc, rr) {
            var out = []
            for (var k = 0; k < 4; ++k) {
                var wc = cc + dirs[k][0] / 2, wr = rr + dirs[k][1] / 2
                var tc = cc + dirs[k][0], tr = rr + dirs[k][1]
                if (inHalf(tc, tr) || (wc === 10 && tr >= 1 && tr <= 11)) out.push([wc, wr])
            }
            return out
        }
        for (r = 0; r < cellR.length; ++r) for (c = 0; c < cellC.length; ++c) {
            var ws = walls(cellC[c], cellR[r])
            var open = ws.filter(function(w) { return g[w[1]][w[0]] === "." }).length
            var closed = shuffled(ws.filter(function(w) { return g[w[1]][w[0]] === "#" }))
            if (open < 2 && closed.length) { g[closed[0][1]][closed[0][0]] = "."; closed.shift() }
            if (closed.length && Math.random() < 0.18) g[closed[0][1]][closed[0][0]] = "."
        }
        // The right half mirrors the left; a bone in each corner.
        for (r = 0; r < H; ++r) for (c = 0; c < 10; ++c) g[r][W - 1 - c] = g[r][c]
        g[1][1] = g[1][19] = g[11][1] = g[11][19] = "o"
        return g.map(function(row) { return row.join("") })
    }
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
    property int total: 0             // bones in this level
    property int combo: 0
    property real scaredUntil: 0
    property bool scared: false
    property string message: ""
    property int best: Number(Settings.values.gameBest) || 0
    // The level you got to: every game starts there (kept with the profile).
    readonly property int savedLevel: Math.max(1, Number(Settings.values.gameLevel) || 1)

    // Jimmy
    property bool moving: false       // Jimmy is walking (not against a wall)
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

    // Where Jimmy was one step ago, and when he left it: a turn pressed a
    // moment too late still happens at the gap he just passed.
    property int pc: startPos.c
    property int pr: startPos.r
    property real lastStep: 0

    function turn(x, y) {
        wantC = x; wantR = y
        played = true
        if (!running && active && lives > 0 && message === "") {
            running = true
            if (score === 0 && !counted) { counted = true; Settings.set("gamePlays", (Number(Settings.values.gamePlays) || 0) + 1) }
            return
        }
        if (!running) return
        if (x === dc && y === dr) return
        // Turning back: at once.
        if (x === -dc && y === -dr) { dc = x; dr = y; stepNow(); return }
        // Possible right here: the next step goes that way (stepJimmy).
        if (!wall(jc + x, jr + y)) return
        // Just went past the gap: back to it and turn there.
        var since = Date.now() - lastStep
        if (since < moveTimer.interval * 0.5 && (pc !== jc || pr !== jr) && !wall(pc + x, pr + y)) {
            jc = pc; jr = pr
            stepNow()
        }
    }
    function stepNow() { moveTimer.restart(); stepJimmy() }

    property bool counted: false      // this game is in "jogos jogados"
    property int bonesCaught: 0       // not yet added to the total
    function reset() {
        counted = false
        score = 0; lives = 3; level = savedLevel
        running = false
        message = ""
        newLevel()
    }
    function newLevel() {
        maze = makeMaze()
        pellets.clear()
        pelletIn = ({})
        var n = 0
        for (var r = 0; r < rows; ++r)
            for (var c = 0; c < cols; ++c) {
                var ch = maze[r].charAt(c)
                if (ch === "#") continue
                if (r === startPos.r && c === startPos.c) continue
                if (r === 7 && c >= 9 && c <= 11) continue
                pellets.append({ c: c, r: r, big: ch === "o", eaten: false })
                pelletIn[r * cols + c] = n++
            }
        remaining = n
        total = n
        placeAll()
    }
    function placeAll() {
        jc = startPos.c; jr = startPos.r; dc = 0; dr = 0; wantC = 1; wantR = 0; faceLeft = false
        // A head start: the cats leave the house one by one.
        for (var i = 0; cats && i < cats.count; ++i) cats.itemAt(i).home(2500 + i * 2000)
        scared = false
    }
    property var pelletIn: ({})       // place in the maze -> which bone
    function pelletAt(c, r) {
        var i = pelletIn[r * cols + c]
        return i === undefined || pellets.get(i).eaten ? -1 : i
    }

    function stepJimmy() {
        if (!wall(jc + wantC, jr + wantR)) { dc = wantC; dr = wantR }
        if (wall(jc + dc, jr + dr)) { moving = false; return }
        moving = dc !== 0 || dr !== 0
        pc = jc; pr = jr
        lastStep = Date.now()
        jc += dc; jr += dr
        if (dc !== 0) faceLeft = dc < 0
        var i = pelletAt(jc, jr)
        if (i >= 0) {
            var big = pellets.get(i).big
            pellets.setProperty(i, "eaten", true)
            ++bonesCaught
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
        for (var i = 0; cats && i < cats.count; ++i) {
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
        const record = score > best && best > 0
        saveBest()
        if (lives <= 0) {
            message = record ? I18n.s.gameNewBest.replace("%1", score) : I18n.s.gameOver
            overTimer.restart()
        } else {
            message = I18n.s.gameCaught
            pauseTimer.restart()
            placeAll()
        }
    }

    function saveBest() {
        if (score > best) { best = score; Settings.set("gameBest", best) }
        if (bonesCaught > 0) {
            Settings.set("gameBones", (Number(Settings.values.gameBones) || 0) + bonesCaught)
            bonesCaught = 0
        }
    }
    onActiveChanged: if (active) { played = false; reset(); if (!drawn) { drawn = true; placeAll() } } else { running = false; saveBest() }

    ListModel { id: pellets }

    Timer {
        id: moveTimer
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

    // Made when the game is first played: the player and the profile have one
    // each, and most times it is not seen.
    property bool drawn: false
    readonly property var cats: boardLoader.item ? boardLoader.item.cats : null
    Loader { id: boardLoader; anchors.centerIn: parent; active: game.drawn; sourceComponent: boardParts }

    Component {
        id: boardParts
        Item {
            readonly property alias cats: catList
            width: game.cols * game.tile
            height: game.rows * game.tile

            // Walls: rounded blocks, one per wall tile, softly joined.
            Image {
                anchors.fill: parent
                source: "image://art/walls/" + game.maze.map(function(row) { return row.replace(/#/g, "1").replace(/[^1]/g, "0") }).join("/")
                sourceSize.width: Math.round(width * Math.min(3, Screen.devicePixelRatio))
            }

            // Bones: a little one for Jimmy to chase; the big golden ones (in the
            // corners) make the cats run.
            Repeater {
                model: pellets
                delegate: ArtPiece {
                    visible: !model.eaten
                    piece: model.big ? "treat/big" : "treat"
                    width: game.tile * (model.big ? 0.85 * 1.3 : 0.5 * 1.04)
                    height: game.tile * (model.big ? 0.85 * 0.98 : 0.5 * 0.46)
                    x: (model.c + 0.5) * game.tile - width / 2
                    y: (model.r + 0.5) * game.tile - height / 2
                    rotation: model.big ? -30 : ((model.c + model.r) % 2 ? 25 : -25)
                    SequentialAnimation on scale {
                        running: model.big && !model.eaten && game.active
                        loops: Animation.Infinite
                        NumberAnimation { to: 1.2; duration: 450 }
                        NumberAnimation { to: 0.9; duration: 450 }
                    }
                }
            }

            // The cats.
            Repeater {
                id: catList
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
                        id: catTimer
                        interval: cat.fleeing ? 300 : Math.max(150, 215 - (game.level - 1) * 12 - index * 8)
                        repeat: true
                        running: game.active && game.running && cat.out
                        onTriggered: cat.step()
                    }

                    x: c * game.tile; y: r * game.tile
                    width: game.tile; height: game.tile
                    Behavior on x { enabled: cat.out; NumberAnimation { duration: catTimer.interval } }
                    Behavior on y { enabled: cat.out; NumberAnimation { duration: catTimer.interval } }
                    // A cat: pointed ears (pink inside), a wide head with cheeks,
                    // almond eyes with slit pupils looking where it goes, a pink
                    // nose, whiskers, and a tail that swishes behind. Scared (a
                    // bone): blue, round eyes and a wobbly mouth.
                    Item {
                        id: face
                        anchors.centerIn: parent
                        width: game.tile * 1.05; height: width
                        opacity: cat.out ? 1 : 0.65
                        readonly property int look: cat.fleeing ? 3 : index       // its colours (3: scared, blue)
                        // Tail, behind the head.
                        ArtPiece {
                            piece: "cattail/" + face.look
                            width: face.width * 0.5; height: face.height * 0.6
                            x: face.width * 0.68; y: face.height * 0.42
                            transformOrigin: Item.BottomLeft
                            SequentialAnimation on rotation {
                                running: game.active && cat.out
                                loops: Animation.Infinite
                                NumberAnimation { to: 18; duration: 380; easing.type: Easing.InOutSine }
                                NumberAnimation { to: -12; duration: 380; easing.type: Easing.InOutSine }
                            }
                        }
                        ArtPiece {
                            anchors.fill: parent
                            piece: "cat/" + face.look + "/" + cat.vc + "/" + cat.vr
                        }
                        // A little hop as it walks.
                        SequentialAnimation on anchors.verticalCenterOffset {
                            running: game.active && game.running && cat.out
                            loops: Animation.Infinite
                            NumberAnimation { to: -game.tile * 0.06; duration: 160 }
                            NumberAnimation { to: 0; duration: 160 }
                        }
                    }
                    Text {
                        textFormat: Text.PlainText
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
                // Moves exactly one tile per step, without stopping in between.
                Behavior on x { enabled: game.running; NumberAnimation { duration: moveTimer.interval } }
                Behavior on y { enabled: game.running; NumberAnimation { duration: moveTimer.interval } }
                z: 2
                JimmyDog {
                    anchors.centerIn: parent
                    // A bone makes him big (while the cats are scared).
                    size: game.tile * (game.scared ? 1.75 : 1.2)
                    Behavior on size { NumberAnimation { duration: 350; easing.type: Easing.OutBack; easing.overshoot: 2.2 } }
                    running: game.active && game.running && game.moving
                    faceLeft: game.faceLeft
                    tilt: game.dr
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
                    textFormat: Text.PlainText
                    id: msgText
                    anchors.centerIn: parent
                    text: game.message
                    color: "white"
                    font.pixelSize: game.tile * 0.6; font.bold: true
                }
            }
        }
    }
}
