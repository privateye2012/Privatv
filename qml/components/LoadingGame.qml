import QtQuick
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
        total = n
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
    onActiveChanged: if (active) { played = false; reset() } else { running = false; saveBest() }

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

        // Bones.
        Repeater {
            model: pellets
            delegate: Item {
                x: model.c * game.tile; y: model.r * game.tile
                width: game.tile; height: game.tile
                visible: !model.eaten
                // A little bone for Jimmy to chase; the big golden ones
                // (in the corners) make the cats run.
                Item {
                    anchors.centerIn: parent
                    width: game.tile * (model.big ? 0.85 : 0.5); height: width * 0.42
                    rotation: model.big ? -30 : ((model.c + model.r) % 2 ? 25 : -25)
                    readonly property color boneColor: model.big ? "#fcd34d" : "#f5ecd9"
                    Rectangle {
                        visible: model.big
                        anchors.centerIn: parent
                        width: parent.width * 1.25; height: parent.height * 2.2; radius: height / 2
                        color: "#40fcd34d"
                    }
                    Rectangle { anchors.centerIn: parent; width: parent.width * 0.7; height: parent.height * 0.42; color: parent.boneColor }
                    Repeater {
                        model: 4
                        Rectangle {
                            width: parent.height * 0.58; height: width; radius: width / 2
                            color: parent.boneColor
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
                    readonly property color fur: cat.fleeing ? "#60a5fa" : ["#f28c38", "#9ca3af", "#f9a8d4"][index]
                    readonly property color dark: cat.fleeing ? "#1e40af" : ["#b45309", "#4b5563", "#db2777"][index]
                    // Tail, behind the head.
                    Canvas {
                        id: tail
                        width: face.width * 0.5; height: face.height * 0.6
                        x: face.width * 0.68; y: face.height * 0.42
                        z: -1
                        transformOrigin: Item.BottomLeft
                        property color fur: face.fur
                        onFurChanged: requestPaint()
                        onPaint: {
                            var c = getContext("2d"); c.reset()
                            c.strokeStyle = fur; c.lineCap = "round"; c.lineWidth = width * 0.22
                            c.beginPath(); c.moveTo(width * 0.1, height * 0.9)
                            c.bezierCurveTo(width * 0.9, height * 0.95, width * 0.95, height * 0.35, width * 0.6, height * 0.12)
                            c.stroke()
                        }
                        SequentialAnimation on rotation {
                            running: game.active && cat.out
                            loops: Animation.Infinite
                            NumberAnimation { to: 18; duration: 380; easing.type: Easing.InOutSine }
                            NumberAnimation { to: -12; duration: 380; easing.type: Easing.InOutSine }
                        }
                    }
                    Canvas {
                        id: head
                        anchors.fill: parent
                        property color fur: face.fur
                        property color dark: face.dark
                        property bool scared: cat.fleeing
                        property int lookC: cat.vc
                        property int lookR: cat.vr
                        onFurChanged: requestPaint()
                        onScaredChanged: requestPaint()
                        onLookCChanged: requestPaint()
                        onLookRChanged: requestPaint()
                        onWidthChanged: requestPaint()
                        onPaint: {
                            var c = getContext("2d"); c.reset()
                            var w = width, h = height
                            function tri(x1, y1, x2, y2, x3, y3, col) { c.fillStyle = col; c.beginPath(); c.moveTo(x1, y1); c.lineTo(x2, y2); c.lineTo(x3, y3); c.closePath(); c.fill() }
                            // ears
                            tri(w * 0.12, h * 0.42, w * 0.2, h * 0.04, w * 0.46, h * 0.3, fur)
                            tri(w * 0.88, h * 0.42, w * 0.8, h * 0.04, w * 0.54, h * 0.3, fur)
                            tri(w * 0.19, h * 0.36, w * 0.23, h * 0.14, w * 0.39, h * 0.3, "#fbcfe8")
                            tri(w * 0.81, h * 0.36, w * 0.77, h * 0.14, w * 0.61, h * 0.3, "#fbcfe8")
                            // head: wide, with cheeks
                            c.fillStyle = fur
                            c.beginPath(); c.ellipse(w * 0.08, h * 0.22, w * 0.84, h * 0.66); c.fill()
                            c.beginPath(); c.ellipse(w * 0.04, h * 0.44, w * 0.92, h * 0.42); c.fill()
                            // stripes on the forehead
                            c.strokeStyle = dark; c.lineWidth = w * 0.035; c.lineCap = "round"
                            for (var i = -1; i <= 1; ++i) { c.beginPath(); c.moveTo(w * (0.5 + i * 0.08), h * 0.25); c.lineTo(w * (0.5 + i * 0.06), h * 0.35); c.stroke() }
                            // muzzle
                            c.fillStyle = "#fff7ed"
                            c.beginPath(); c.ellipse(w * 0.33, h * 0.6, w * 0.34, h * 0.24); c.fill()
                            // eyes
                            var ex = [w * 0.31, w * 0.69], ey = h * 0.48
                            for (var k = 0; k < 2; ++k) {
                                c.fillStyle = scared ? "white" : "#d9f99d"
                                c.beginPath()
                                if (scared) c.ellipse(ex[k] - w * 0.1, ey - h * 0.1, w * 0.2, h * 0.2)
                                else c.ellipse(ex[k] - w * 0.11, ey - h * 0.075, w * 0.22, h * 0.15)
                                c.fill()
                                c.fillStyle = "#111"
                                var px = ex[k] + lookC * w * 0.04, py = ey + lookR * h * 0.03
                                c.beginPath()
                                if (scared) c.ellipse(px - w * 0.04, py - h * 0.04, w * 0.08, h * 0.08)
                                else c.ellipse(px - w * 0.022, py - h * 0.065, w * 0.044, h * 0.13)
                                c.fill()
                            }
                            // nose and mouth
                            tri(w * 0.45, h * 0.64, w * 0.55, h * 0.64, w * 0.5, h * 0.7, "#f472b6")
                            c.strokeStyle = "#3f3f46"; c.lineWidth = w * 0.025
                            c.beginPath()
                            if (scared) {
                                c.moveTo(w * 0.38, h * 0.78); c.lineTo(w * 0.44, h * 0.75); c.lineTo(w * 0.5, h * 0.78); c.lineTo(w * 0.56, h * 0.75); c.lineTo(w * 0.62, h * 0.78)
                            } else {
                                c.moveTo(w * 0.5, h * 0.7); c.quadraticCurveTo(w * 0.47, h * 0.77, w * 0.42, h * 0.74)
                                c.moveTo(w * 0.5, h * 0.7); c.quadraticCurveTo(w * 0.53, h * 0.77, w * 0.58, h * 0.74)
                            }
                            c.stroke()
                            // whiskers
                            c.strokeStyle = "#f8fafc"; c.lineWidth = w * 0.018
                            var wy = [0.66, 0.72]
                            for (var j = 0; j < 2; ++j) {
                                c.beginPath(); c.moveTo(w * 0.34, h * wy[j]); c.lineTo(w * 0.0, h * (wy[j] - 0.04 + j * 0.08)); c.stroke()
                                c.beginPath(); c.moveTo(w * 0.66, h * wy[j]); c.lineTo(w * 1.0, h * (wy[j] - 0.04 + j * 0.08)); c.stroke()
                            }
                        }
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
