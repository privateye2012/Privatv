.pragma library

// Jimmy's arcade: the rules of every game, apart from how they look.
//
// Each game is a pure function of a seed and the keys held at each tick
// (60 ticks a second): the same seed and the same keys always give the
// same game. So a game is saved as its seed plus the moments the keys
// changed, and anyone can watch it again (and check its score) exactly as
// it was played. Only whole numbers are used for that reason (positions in
// tenths of a pixel on a 1600 x 900 field).

var VERSION = 1
var TPS = 60                // ticks a second
var LEVELS = 10
var MAX_TICKS = 108000      // 30 minutes: the game ends there
var W = 16000, H = 9000     // the field, in tenths of a pixel

// Keys, as a mask of what is held.
var UP = 1, DOWN = 2, LEFT = 4, RIGHT = 8, OK = 16

var GAMES = ["voa", "corre", "chuva", "neve"]

// ------------------------------------------------------------ random

// mulberry32: small, fast and the same everywhere.
function next(s) {
    var t = (s.rng = (s.rng + 0x6D2B79F5) | 0)
    t = Math.imul(t ^ (t >>> 15), t | 1)
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61)
    return (t ^ (t >>> 14)) >>> 0
}
function rint(s, lo, hi) { return lo + next(s) % (hi - lo + 1) }
function chance(s, pct) { return next(s) % 100 < pct }

function newSeed() { return Math.floor(Math.random() * 2147483647) + 1 }

// The course of a game in a month: the same for everyone, all month. So
// the ranking depends only on how well each person plays, never on luck
// (a contest with a prize and a part of luck needs a licence in Portugal).
function monthSeed(month, game) {
    var h = 0x811c9dc5, text = "jimmy|" + month + "|" + game
    for (var i = 0; i < text.length; ++i)
        h = Math.imul(h ^ text.charCodeAt(i), 16777619)
    return ((h >>> 1) % 2147483646) + 1
}

// ------------------------------------------------------------ common

function base(game, seed) {
    return {
        game: game, seed: seed, ver: VERSION,
        rng: seed | 0, t: 0, prev: 0,
        score: 0, level: 1, lives: 3, over: false, won: false,
        inv: 0,            // ticks left without getting hurt after a hit
        hurtAt: -1000,     // tick of the last hit (to shake the screen)
        levelAt: 0,        // tick the level began (for the banner)
        dist: 0,           // how far the field has moved (for the scenery)
        pops: []           // "+50" and the like, where they happened
    }
}

function pop(s, x, y, text, color) {
    s.pops.push({ t: s.t, x: x, y: y, text: text, color: color || "" })
    while (s.pops.length && s.t - s.pops[0].t > 50) s.pops.shift()
}

function add(s, points, x, y, color) {
    s.score += points
    pop(s, x, y, "+" + points, color)
}

function hurt(s) {
    if (s.inv > 0 || s.over) return false
    s.lives--
    s.inv = 100
    s.hurtAt = s.t
    if (s.lives <= 0) { s.lives = 0; s.over = true }
    return true
}

function levelUp(s) {
    if (s.level >= LEVELS) {
        // All ten done: the lives left are worth points.
        s.won = true
        s.over = true
        s.score += s.lives * 500
        return
    }
    s.level++
    s.levelAt = s.t
}

function create(game, seed) {
    var s = base(game, seed)
    if (game === "voa") voaInit(s)
    else if (game === "corre") correInit(s)
    else if (game === "chuva") chuvaInit(s)
    else if (game === "neve") neveInit(s)
    return s
}

// One tick with these keys held.
function step(s, mask) {
    if (s.over) return
    var pressed = mask & ~s.prev
    s.prev = mask
    s.t++
    if (s.inv > 0) s.inv--
    if (s.game === "voa") voaStep(s, mask, pressed)
    else if (s.game === "corre") correStep(s, mask, pressed)
    else if (s.game === "chuva") chuvaStep(s, mask, pressed)
    else if (s.game === "neve") neveStep(s, mask, pressed)
    if (s.t >= MAX_TICKS) s.over = true
    while (s.pops.length && s.t - s.pops[0].t > 50) s.pops.shift()
}

// ------------------------------------------------------------ replays

var DIGITS = "0123456789abcdefghijklmnopqrstuv"

// [[tick, mask], ...] -> "a3,1g0": ticks since the last change in base 36,
// then the mask in one character.
function encode(events) {
    var out = [], last = 0
    for (var i = 0; i < events.length; ++i) {
        out.push((events[i][0] - last).toString(36) + DIGITS.charAt(events[i][1]))
        last = events[i][0]
    }
    return out.join(",")
}

function decode(text) {
    var out = [], last = 0
    if (!text) return out
    var parts = String(text).split(",")
    for (var i = 0; i < parts.length; ++i) {
        var p = parts[i]
        if (p.length < 2) continue
        last += parseInt(p.substring(0, p.length - 1), 36)
        out.push([last, DIGITS.indexOf(p.charAt(p.length - 1))])
    }
    return out
}

// Plays a saved game to the end, without drawing it: the score it really
// reaches.
function simulate(game, seed, inputs, ticks) {
    var s = create(game, seed), ev = decode(inputs), k = 0, mask = 0
    var limit = Math.min(ticks || MAX_TICKS, MAX_TICKS)
    while (!s.over && s.t < limit) {
        // The key change recorded at tick t applies to the step making t.
        while (k < ev.length && ev[k][0] <= s.t + 1) { mask = ev[k][1]; k++ }
        step(s, mask)
    }
    return s
}

// ------------------------------------------------------------ Voa, Jimmy!
// Jimmy flies between the trunks: OK (or up) flaps. Eight trunks a level;
// from level 4 the gaps move up and down.

var VOA_X = 4000          // Jimmy's place across
var VOA_HW = 300, VOA_HH = 230
var VOA_PIPE = 1300       // trunk width
var VOA_GROUND = 8300

function voaSpeed(s) { return 46 + s.level * 4 }
function voaGap(s) { return 2750 - s.level * 70 }

function voaInit(s) {
    s.y = 4000; s.vy = 0
    s.pipes = []
    s.passed = 0           // in this level
    s.flap = -100          // tick of the last flap (wings)
}

function voaGapAt(s, p) {
    if (!p.amp) return p.gap
    var c = (s.t + p.phase) % 240
    var v = c < 120 ? c : 240 - c
    return p.gap + Math.trunc((v - 60) * p.amp / 60)
}

function voaStep(s, mask, pressed) {
    if (pressed & (UP | OK)) { s.vy = -80; s.flap = s.t }
    s.vy = Math.min(s.vy + 4, 125)
    s.y += s.vy
    if (s.y < VOA_HH) { s.y = VOA_HH; s.vy = 0 }
    if (s.y > VOA_GROUND - VOA_HH) {
        if (hurt(s)) { s.y = 4000; s.vy = -50 }
        else { s.y = VOA_GROUND - VOA_HH; s.vy = -60 }
    }

    var speed = voaSpeed(s)
    s.dist += speed
    var space = 5600 - s.level * 160
    var last = s.pipes.length ? s.pipes[s.pipes.length - 1] : null
    if (!last || last.x < W + 1000 - space) {
        var prevGap = last ? last.gap : 4200
        var g = rint(s, Math.max(1900, prevGap - 2400), Math.min(6400, prevGap + 2400))
        s.pipes.push({ x: W + 1000, gap: g, h: voaGap(s), bone: chance(s, 55), passed: false,
                       amp: s.level >= 4 ? Math.min(700, (s.level - 3) * 110) : 0, phase: rint(s, 0, 239) })
    }
    for (var i = 0; i < s.pipes.length; ++i) {
        var p = s.pipes[i]
        p.x -= speed
        var gap = voaGapAt(s, p)
        var dx = Math.abs(p.x - VOA_X)
        if (dx < VOA_PIPE / 2 + VOA_HW - 60) {
            if (s.y - VOA_HH + 60 < gap - p.h / 2 || s.y + VOA_HH - 60 > gap + p.h / 2) hurt(s)
        }
        if (p.bone && dx < 450 && Math.abs(s.y - gap) < 520) {
            p.bone = false
            add(s, 5 * s.level, VOA_X, s.y - 600, "#fde68a")
        }
        if (!p.passed && p.x + VOA_PIPE / 2 < VOA_X - VOA_HW) {
            p.passed = true
            if (s.inv === 0 || s.t - s.hurtAt > 100) add(s, 10 * s.level, VOA_X, s.y - 500)
            s.passed++
            if (s.passed >= 8) { s.passed = 0; levelUp(s) }
        }
    }
    while (s.pipes.length && s.pipes[0].x < -2000) s.pipes.shift()
}

// ------------------------------------------------------------ Corre, Jimmy!
// Jimmy runs: OK (or up) jumps, again in the air for a double jump; down
// ducks (and falls faster in the air). 200 metres a level.

var CORRE_X = 3000, CORRE_HW = 330
var CORRE_STAND = 820, CORRE_DUCK = 430
var CORRE_KINDS = {
    bush:    { w: 700, h: 560, y: 0 },
    hydrant: { w: 420, h: 880, y: 0 },
    cat:     { w: 820, h: 620, y: 0 },
    bird:    { w: 720, h: 380, y: 720 },
    boxes:   { w: 900, h: 1250, y: 0 }
}

function correSpeed(s) { return 80 + s.level * 9 }

function correInit(s) {
    s.h = 0; s.vy = 0; s.jumps = 0; s.duck = false
    s.obs = []; s.bones = []
    s.m = 0; s.lm = 0
    s.nextAt = 9000        // distance of the next obstacle
}

function correKind(s) {
    var r = rint(s, 0, 99), lv = s.level
    if (lv >= 4 && r < 8 + lv * 2) return "boxes"
    if (lv >= 2 && r < 36) return "bird"
    if (lv >= 3 && r < 55) return "cat"
    return r % 2 ? "bush" : "hydrant"
}

function correStep(s, mask, pressed) {
    var ground = s.h <= 0
    if (pressed & (UP | OK)) {
        if (ground) { s.vy = 168; s.jumps = 1 }
        else if (s.jumps < 2) { s.vy = 138; s.jumps = 2 }
    }
    s.duck = !!(mask & DOWN) && s.h <= 0 && s.vy <= 0
    s.vy -= (mask & DOWN) && s.h > 0 ? 22 : 8
    s.h += s.vy
    if (s.h <= 0) { s.h = 0; s.vy = 0; s.jumps = 0 }

    var speed = correSpeed(s)
    s.dist += speed
    while (Math.floor(s.dist / 1000) > s.m) {
        s.m++
        s.score += s.level
        if (++s.lm >= 200) { s.lm = 0; levelUp(s) }
    }

    // What comes next, far enough apart to land in between.
    if (s.dist >= s.nextAt) {
        var kind = correKind(s), k = CORRE_KINDS[kind]
        s.obs.push({ x: W + 1000, kind: kind, w: k.w, h: k.h, y: k.y })
        var air = 42 * speed
        s.nextAt = s.dist + rint(s, Math.trunc(air * (14 - Math.min(s.level, 8) / 2) / 10), air * 3)
        // Bones: the high ones (a double jump) are worth more.
        if (chance(s, 55)) {
            var heights = [350, 1300, 2300]
            s.bones.push({ x: W + 1000 + rint(s, 1500, 3500), y: heights[rint(s, 0, 2)] })
        }
    }
    var dogH = s.duck ? CORRE_DUCK : CORRE_STAND
    for (var i = 0; i < s.obs.length; ++i) {
        var o = s.obs[i]
        o.x -= speed + (o.kind === "cat" ? 18 : 0)
        if (Math.abs(o.x - CORRE_X) < o.w / 2 + CORRE_HW - 120
                && s.h + 60 < o.y + o.h && s.h + dogH - 60 > o.y)
            hurt(s)
    }
    for (var j = 0; j < s.bones.length; ++j) {
        var b = s.bones[j]
        b.x -= speed
        if (!b.got && Math.abs(b.x - CORRE_X) < 500 && b.y > s.h - 300 && b.y < s.h + dogH + 300) {
            b.got = true
            add(s, (b.y > 2000 ? 30 : 10) * s.level, CORRE_X, H - 2000 - s.h, b.y > 2000 ? "#fbbf24" : "#fde68a")
        }
    }
    while (s.obs.length && s.obs[0].x < -2000) s.obs.shift()
    while (s.bones.length && (s.bones[0].x < -2000 || s.bones[0].got)) s.bones.shift()
}

// ------------------------------------------------------------ Chuva de Ossos
// Bones fall from the sky: left and right to catch them; never the
// slippers. Ten bones in a row: bonus. 25 bones a level.

var CHUVA_Y = 7700         // Jimmy's mouth height
var CHUVA_REACH = 900

function chuvaInit(s) {
    s.x = 8000; s.dir = 1
    s.items = []
    s.caught = 0           // in this level
    s.combo = 0
    s.best = 0
    s.nextAt = 40
}

function chuvaStep(s, mask, pressed) {
    var v = 115 + s.level * 6
    if (mask & LEFT) { s.x -= v; s.dir = -1 }
    if (mask & RIGHT) { s.x += v; s.dir = 1 }
    s.x = Math.max(800, Math.min(W - 800, s.x))

    if (s.t >= s.nextAt) {
        var r = rint(s, 0, 99), kind = r < 10 + s.level * 3 ? 2 : r > 93 ? 1 : 0
        s.items.push({ x: rint(s, 700, W - 700), y: -400, vy: 42 + s.level * 5 + rint(s, 0, 16), kind: kind })
        s.nextAt = s.t + Math.max(18, 50 - s.level * 3 - rint(s, 0, 8))
    }
    for (var i = 0; i < s.items.length; ++i) {
        var it = s.items[i]
        it.y += it.vy
        if (it.done) continue
        if (it.y > CHUVA_Y - 500 && it.y < CHUVA_Y + 400 && Math.abs(it.x - s.x) < CHUVA_REACH) {
            it.done = true
            if (it.kind === 2) {
                if (hurt(s)) { s.combo = 0; pop(s, s.x, CHUVA_Y - 1200, "Ai!", "#f87171") }
                continue
            }
            s.combo++
            s.best = Math.max(s.best, s.combo)
            add(s, (it.kind === 1 ? 50 : 10) * s.level, it.x, CHUVA_Y - 1000, it.kind === 1 ? "#fbbf24" : "")
            if (s.combo % 10 === 0) add(s, 50 * s.level, s.x, CHUVA_Y - 1800, "#a78bfa")
            if (++s.caught >= 25) { s.caught = 0; levelUp(s) }
        } else if (it.y > H + 200) {
            it.done = true
            if (it.kind !== 2) s.combo = 0
        }
    }
    while (s.items.length && (s.items[0].done && s.items[0].y > CHUVA_Y + 400 || s.items[0].y > H + 400))
        s.items.shift()
}

// ------------------------------------------------------------ Jimmy na Neve
// Down the snow on a sled: left and right steer. Trees, rocks and
// snowmen hurt; between the flags, bonus. 250 metres a level.

var NEVE_Y = 2600

function neveSpeed(s) { return 72 + s.level * 7 }

function neveInit(s) {
    s.x = 8000; s.vx = 0
    s.objs = []
    s.m = 0; s.lm = 0
    s.row = 0
    s.nextAt = 4000
}

function neveStep(s, mask, pressed) {
    if (mask & LEFT) s.vx -= 18
    if (mask & RIGHT) s.vx += 18
    s.vx = Math.max(-150, Math.min(150, Math.trunc(s.vx * 7 / 8)))
    s.x += s.vx
    if (s.x < 600) { s.x = 600; s.vx = 0 }
    if (s.x > W - 600) { s.x = W - 600; s.vx = 0 }

    var speed = neveSpeed(s)
    s.dist += speed
    while (Math.floor(s.dist / 1000) > s.m) {
        s.m++
        s.score += s.level
        if (++s.lm >= 250) { s.lm = 0; levelUp(s) }
    }

    if (s.dist >= s.nextAt) {
        s.row++
        if (s.row % 4 === 0) {
            // A gate: two flags, narrower every level.
            var gw = 3800 - s.level * 160
            s.objs.push({ kind: "gate", x: rint(s, 1500 + gw / 2, W - 1500 - gw / 2), y: H + 800, w: gw })
        } else {
            var n = 1 + rint(s, 0, Math.min(3, 1 + Math.floor(s.level / 3)))
            var kinds = ["tree", "tree", "rock", "snowman"]
            for (var i = 0; i < n; ++i)
                s.objs.push({ kind: kinds[rint(s, 0, 3)], x: rint(s, 700, W - 700), y: H + 800 + rint(s, 0, 1200) })
            if (chance(s, 50)) s.objs.push({ kind: "bone", x: rint(s, 900, W - 900), y: H + 800 + rint(s, 0, 1200) })
        }
        s.nextAt = s.dist + rint(s, 2600, 3800) - s.level * 120
    }
    for (var j = 0; j < s.objs.length; ++j) {
        var o = s.objs[j]
        o.y -= speed
        if (o.done) continue
        var dx = o.x - s.x, dy = o.y - NEVE_Y
        if (o.kind === "gate") {
            if (dy < 0) {
                o.done = true
                if (Math.abs(dx) < o.w / 2 - 250) { o.hit = true; add(s, 20 * s.level, s.x, NEVE_Y + 1300, "#7dd3fc") }
            }
        } else if (o.kind === "bone") {
            if (dx * dx + dy * dy < 650 * 650) { o.done = true; add(s, 10 * s.level, s.x, NEVE_Y + 1300, "#fde68a") }
        } else if (dx * dx + dy * dy < 600 * 600) {
            o.done = true
            hurt(s)
        }
    }
    while (s.objs.length && s.objs[0].y < -1500) s.objs.shift()
}
