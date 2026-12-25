.pragma library

// Shared by the sources row and the player's automatic start: what a
// source is (quality, size, seeders) and in which order to try them.

// Which one is the best is an average of what counts, whatever its quality
// (4K, 1080p or 720p): how good the picture is on this screen, how it was
// recorded, whether it starts at once (a direct link, or many seeders),
// whether the connection carries it, and how its add-on has done here
// (SourceStats.rate). What this device cannot decode, or is hardly to be
// had, loses more than any picture gives.
//
// `how` is where it is to be seen: {episode, minutes: how long it is, power:
// what the device decodes and shows (System.video), net: Mbps that arrive
// here (0: not known), langs: the voices wanted (Definições → Áudio)}.
var anyDevice = { hevc: true, hevc10: true, uhd: true, av1: false, hdr: true, screen: 1080, weak: false }
// A TV that gets it from the phone: once more over the same Wi-Fi.
var tvPower = { hevc: true, hevc10: true, uhd: true, av1: false, hdr: true, screen: 1080, weak: false, relay: true }
// A TV's browser: H.264 and little else.
var browserPower = { hevc: false, hevc10: false, uhd: false, av1: false, hdr: false, screen: 1080, weak: false, relay: true }

function describe(s, how, rate) {
    how = how && typeof how === "object" ? how : { episode: !!how }
    var power = how.power || anyDevice
    var text = (s.name || "") + "\n" + (s.title || "")
    var torrent = s.kind === "torrent"
    var m = text.match(/(\d+(?:[.,]\d+)?)\s*(t|g|m)i?b\b(?!\s*\/?\s*s\b)/i)
    var unit = m ? m[2].toLowerCase() : ""
    var gb = s.size > 0 ? s.size / 1073741824
           : m ? parseFloat(m[1].replace(",", ".")) * (unit === "t" ? 1024 : unit === "g" ? 1 : 1 / 1024) : 0
    var seedMatch = text.match(/(?:👤|👥|🌱)\s*(\d+)/) || text.match(/\bseed(?:er)?s?\s*[:=]?\s*(\d+)/i)
                    || text.match(/(\d+)\s*seed/i)
    var seeds = seedMatch ? Number(seedMatch[1]) : 0
    // Paid services say whether the file is ready or still has to be fetched.
    var waiting = !torrent && /⏳|⬇|uncached|not cached|\bdownload\]/i.test(text)

    // What the add-on calls it counts before the file's name.
    var says = clean(s.name || ""), file = clean((s.title || "") + "\n" + (s.file || "")), t = says + " \n " + file
    var res = resOf(says) || resOf(file)
    var rip = ripOf(t), cam = rip === "CAM"
    var av1 = /\bav1\b/.test(t)
    var hevc = !av1 && /hevc|x\.?265|h\.?265/.test(t)
    var ten = /10.?bits?\b|\bhi10p?\b/.test(t)
    var hdr = /\bhdr(10)?(\+|plus|p)?\b|\bhlg\b/.test(t)
    var dv = /dolby.?vision|\bdv\b|\bdovi\b/.test(t)
    if (res === "4K" && !av1) hevc = true                                   // (there is hardly any other)

    var score = res === "4K" ? (!power.uhd ? 2 : power.screen >= 2000 ? 46 : 38)
              : res === "1080p" ? (power.weak ? 36 : 40) : res === "720p" ? (power.weak ? 37 : 30) : res === "SD" ? 6 : 18
    // The device's own decoder does not take it: the processor would have to,
    // and it stops at every moment (or, in Dolby Vision alone, the colours
    // are wrong).
    var toll = 0
    if (av1) toll = power.av1 ? 0 : 30
    else if (hevc) toll = res === "4K" && !power.uhd ? 0 : !power.hevc ? 22 : (ten || hdr || dv) && !power.hevc10 ? 22 : 0
    else if (ten) toll = 18
    if (dv && !hdr) toll = Math.max(toll, 25)
    var heavy = toll > 0 || (res === "4K" && !power.uhd)
    score -= toll
    if (hdr && !power.hdr) score -= 6
    score += ripScore[rip] || 0

    if (!torrent) score += waiting ? 0 : 30                                 // no seeders needed: it starts at once
    else if (!seedMatch) score += 8
    else score += seeds ? Math.min(27, 12 * Math.log(1 + seeds) / Math.LN10) : -15     // 10 → 12, 50 → 20, 170 → 27

    // What it takes (Mbps, in the film's average) and what arrives here.
    var minutes = how.minutes > 0 ? how.minutes : how.episode ? 45 : 110
    var usual = (usualMbps[res] || 4) * (res !== "4K" && (hevc || av1) ? 0.65 : 1)
    var need = gb ? gb * 8590 / (minutes * 60) : 0
    if (how.episode && need > 90) need = 0                                   // (the whole season's size)
    var net = (how.net > 0 ? how.net : 25) / (power.relay ? 1.5 : 1)
    if (torrent) net = Math.min(net, seedMatch ? 1.5 + seeds * 0.5 : 10)
    var over = (need || usual) * 1.3 / net
    if (over > 1) score -= Math.min(30, 25 * Math.log(over) / Math.LN2)
    if (need) {
        // Squeezed for its size, or generous.
        var rich = Math.log(need / usual) / Math.LN2
        score += rich < -3.3 ? -25 : rich < 0 ? Math.max(-12, rich * 6) : Math.min(3, rich * 1.5)
        if (power.weak && need > 7) score -= Math.min(20, (need - 7) * 1.5)
    }
    if (foreign(t, how.langs)) score -= 14
    if (rate) score += rate.bonus - (rate.slow ? 18 : 0)
    // Likely to stop or not to start at all: hardly anyone has it, it is not
    // ready, or this add-on hardly ever works here.
    var weak = (torrent && !!seedMatch && seeds < 3) || waiting || !!(rate && rate.poor)
    if (weak) score -= 12
    return {
        res: res, heavy: heavy, rip: rip, cam: cam, seeds: seeds ? String(seeds) : "", score: score,
        weak: weak, failed: !!(rate && rate.failed), slow: !!(rate && rate.slow), need: need || usual,
        size: gb ? (gb >= 1 ? gb.toFixed(1) + " GB" : Math.round(gb * 1024) + " MB") : ""
    }
}
// Mbps of a good one of each.
var usualMbps = { "4K": 16, "1080p": 5, "720p": 2.5, "SD": 1.2 }

// The words that say what it is: without sizes and seeders ("720 MB" is not
// 720p) nor the file's ending (".ts" is not a recording in the cinema).
function clean(text) {
    return text.toLowerCase()
        .replace(/(👤|👥|🌱|💾|📦)\s*[\d.,]+/g, " ")
        .replace(/\d+(?:[.,]\d+)?\s*(?:t|g|m|k)i?b(?:ps|\/s)?\b/g, " ")
        .replace(/\.(?:mkv|mp4|m4v|avi|ts|m2ts|mov|wmv|webm|srt)(?=[\s)\]"]|$)/g, " ")
}
function resOf(t) {
    // ("4K remastered 1080p" is 1080p.)
    if (/2160[pi]?(?!\d)|3840\s*x/.test(t)) return "4K"
    if (/1080[pi]?(?!\d)|1920\s*x|\bfhd\b|full.?hd/.test(t)) return "1080p"
    if (/720[pi]?(?!\d)|1280\s*x/.test(t)) return "720p"
    if (/\b4k|\buhd\b|ultra.?hd/.test(t)) return "4K"
    if (/(?:480|576|360|240)[pi]\b|\bsd\b|dvd-?rip|\bxvid\b/.test(t)) return "SD"
    return ""
}

// A voice in another language only ("ITA", "GERMAN", "🇷🇺"...), which is not
// one of those wanted. (With "MULTI", "DUAL" or "ENG" there is a choice.)
var tongues = [
    [/\bita(?:lian)?\b|🇮🇹/, ["it", "ita"]], [/truefrench|\bvf[fqi]?\b|\bfrench\b|🇫🇷/, ["fr", "fre", "fra"]],
    [/\bgerman\b|\bdeutsch\b|🇩🇪/, ["de", "ger", "deu"]], [/castellano|\blatino\b|\bspanish\b|🇪🇸|🇲🇽/, ["es", "spa"]],
    [/\bhindi\b|\btamil\b|\btelugu\b|🇮🇳/, ["hi", "hin"]], [/\brus(?:sian)?\b|🇷🇺/, ["ru", "rus"]],
    [/\bpolish\b|\bpldub\b|🇵🇱/, ["pl", "pol"]], [/\bdublado\b|🇧🇷/, ["pt", "por", "pob"]], [/🇺🇦|\bukr\b/, ["uk", "ukr"]],
    [/\bturkish\b|🇹🇷/, ["tr", "tur"]], [/\bhungarian\b|🇭🇺/, ["hu", "hun"]], [/\bczech\b|🇨🇿/, ["cs", "cze"]]]
function foreign(t, langs) {
    if (/multi|\bdual\b|\beng(?:lish)?\b|vostfr|🇬🇧|🇺🇸|🇵🇹/.test(t)) return false
    var wanted = String(langs || "").toLowerCase().split(",")
    var found = false
    for (var i = 0; i < tongues.length; ++i)
        if (tongues[i][0].test(t)) {
            if (tongues[i][1].some(function(l) { return wanted.indexOf(l) >= 0 })) return false
            found = true
        }
    return found
}

// The kind of recording, from the release name.
function ripOf(t) {
    if (/\bhd-?cam(rip)?\b|\bcam-?rip\b|\bhd-?ts\b|\b(hd)?ts-?rip\b|\bts\b|telesync|\b(hd)?tc\b|telecine|\bscr\b|screener|\bdvdscr\b|\br5\b|workprint|\bp(re)?-?dvd(rip)?\b/.test(t)) return "CAM"
    if (/remux/.test(t)) return "REMUX"
    if (/blu-?ray|\bbd-?rip|\bbr-?rip|\bbd\b/.test(t)) return "BluRay"
    if (/web-?dl|\bweb\b|web-?rip|amzn|\bnf\b|dsnp|hmax|atvp/.test(t)) return "WEB"
    if (/\bcam\b/.test(t)) return "CAM"                    // (there is a film called "Cam")
    if (/hdtv|pdtv|hdrip/.test(t)) return "HDTV"
    if (/dvd-?rip|dvd\b/.test(t)) return "DVD"
    return ""
}
var ripScore = { "CAM": -70, "REMUX": 11, "BluRay": 10, "WEB": 8, "HDTV": 0, "DVD": -4, "": 0 }

// How long a title is, from what its page says ("110 min", "1h 50min").
function minutes(runtime) {
    var t = String(runtime || "").toLowerCase()
    var h = t.match(/(\d+)\s*h/), m = t.match(/(\d+)\s*m/) || t.match(/h\s*(\d+)/) || (h ? null : t.match(/(\d+)/))
    return (h ? Number(h[1]) * 60 : 0) + (m ? Number(m[1]) : 0)
}
// A few seconds or minutes instead of the film: what paid services send to
// say that something is wrong ("downloading", "account expired"...).
function tooShort(seconds, runtime) {
    var whole = minutes(runtime) * 60
    return seconds > 0 && seconds < (whole ? Math.min(180, whole * 0.12) : 30)
}

// The best first. What did not start a moment ago goes after all the others;
// and cinema recordings (CAM/TS) at the very end, whatever they claim.
// `misses` ({add-on: how many times it failed just now}): one that is down
// must not use up everyone's turn.
function last(q) { return q.cam ? 2 : q.failed ? 1 : 0 }
function sort(list) { return forQuality(list, "auto", "") }

function keyOf(s) { return s.key || s.url }

// The same torrent from two add-ons is one source: tried once, with the
// trackers both know (more people to download from).
function merged(list) {
    var at = {}, out = []
    list.forEach(function(s) {
        var k = keyOf(s)
        if (at[k] === undefined) { at[k] = out.length; out.push(s); return }
        var o = out[at[k]]
        var best = s.q.score > o.q.score ? s : o, other = best === s ? o : s
        if (s.kind !== "torrent") { out[at[k]] = best; return }
        var have = best.url.split("?")[1] ? best.url.split("?")[1].split("&") : []
        var more = (other.url.split("?")[1] || "").split("&").filter(function(x) { return x.indexOf("tr=") === 0 && have.indexOf(x) < 0 })
        if (!more.length) { out[at[k]] = best; return }
        var c = {}
        for (var p in best) c[p] = best[p]
        c.url = best.url.split("?")[0] + "?" + have.concat(more).slice(0, 40).join("&")
        out[at[k]] = c
    })
    return out
}

// The order to try them in. When the person asked for a quality, those come
// first (but for the ones that will hardly start), then the others; in each,
// the best first. `binge` is the release the last episode came from: the
// same one again keeps the picture, the voices and the subtitles as they
// were.
function forQuality(list, quality, binge, misses) {
    var any = !quality || quality === "auto"
    var key = function(s) {
        var chosen = any || s.q.res === quality
        var same = !!binge && s.binge === binge && chosen && !last(s.q) && !s.q.weak && !s.q.slow
        return { group: last(s.q) * 4 + (same ? 0 : any || (chosen && !s.q.weak) ? 1 : 2),
                 score: s.q.score - (misses ? 14 * Math.min(4, misses[s.addonName] || 0) : 0) }
    }
    return merged(list).map(function(s, n) { return { s: s, n: n, k: key(s) } })
        .sort(function(a, b) { return (a.k.group - b.k.group) || (b.k.score - a.k.score) || (a.n - b.n) })
        .map(function(x) { return x.s })
}

// Lighter ones than `now`, for a connection that does not carry it; and then
// others as heavy (it may be that place that is slow).
function lighter(list, now, quality) {
    var need = now.q.need
    var ok = list.filter(function(s) { return keyOf(s) !== keyOf(now) && !last(s.q) && !s.q.weak && s.q.need <= need * 1.1 })
    var some = ok.filter(function(s) { return s.q.need <= need * 0.65 }), rest = ok.filter(function(s) { return s.q.need > need * 0.65 })
    return forQuality(some, quality, "").concat(forQuality(rest, quality, ""))
}

// One found by an add-on (a group of its streams), ready to be compared.
function make(group, s, how, rate) {
    var src = { addonName: group.addonName, name: s.name || "", title: s.title || "",
                url: s.url, kind: s.kind, headers: s.headers || [],
                key: s.key || "", size: s.size || 0, file: s.file || "", binge: s.binge || "" }
    src.q = describe(src, how, rate)
    return src
}

// For a TV's browser: they all play H.264; HEVC and AV1 (and 4K, which is
// always one of those) only if there is nothing else. (`browserPower`.)
function forBrowser(list, quality, binge) {
    var all = forQuality(list, quality, binge)
    var rank = function(s) { return last(s.q) * 2 + (s.q.heavy ? 1 : 0) }
    return all.map(function(s, n) { return { s: s, n: n } })
              .sort(function(a, b) { return rank(a.s) - rank(b.s) || a.n - b.n })
              .map(function(x) { return x.s })
}

// For a TV's own player: it knows H.264 and HEVC, but many lost DTS and
// TrueHD, and hardly any opens AV1, H.264 of 10 bits or Dolby Vision alone;
// and the biggest files are more than the Wi-Fi carries, twice, without
// stopping. Those only if there is nothing else. (By their names: each one
// is looked at before it is sent.)
function hardForTv(s) {
    var t = ((s.name || "") + " " + (s.title || "") + " " + (s.file || "")).toLowerCase()
    return /\bdts|true-?hd|\bav1\b|hi10|\bflac\b|\bopus\b/.test(t) || (/10.?bit/.test(t) && !/hevc|x265|h\.?265/.test(t))
        || (/dolby.?vision|\bdv\b|\bdovi\b/.test(t) && !/hdr/.test(t)) || s.q.rip === "REMUX" || /^(1[5-9]|[2-9]\d|\d{3,})(\.\d+)? GB$/.test(s.q.size)
}
function forTv(list, quality, binge) {
    var all = forQuality(list, quality, binge)
    var rank = function(s) { return last(s.q) * 2 + (hardForTv(s) ? 1 : 0) }
    return all.map(function(s, n) { return { s: s, n: n } })
              .sort(function(a, b) { return rank(a.s) - rank(b.s) || a.n - b.n })
              .map(function(x) { return x.s })
}
// What a TV's own player has to know to show this one (as RemoteServer's
// filmLooks says it): the picture, and the voice it will be given.
var anyTv = ["h264", "hevc", "mpeg4", "mpeg2video", "vp9", "aac", "ac3", "eac3", "mp3", "mp2"]
function kindsOf(film) {
    if (!film || !film.video) return []
    var sound = film.sound || []
    var known = sound.filter(function(c) { return anyTv.indexOf(c) >= 0 })
    return [film.video].concat(known.length ? [known[0]] : sound.length ? [sound[0]] : [])
}
// What to blame when a TV does not open it: what others do not know either
// or, being all common things, only the lot of them together.
function blame(film) {
    var kinds = kindsOf(film), odd = kinds.filter(function(k) { return anyTv.indexOf(k) < 0 })
    return odd.length ? odd : kinds.length ? [(film.ending || "") + ":" + kinds.join("+")] : []
}
// Whether this TV probably does not know it. `tv`: what is known of it
// already (SourceStats.tv).
function doubt(film, tv) {
    return blame(film).some(function(k) { return tv.good.indexOf(k) < 0 && (tv.bad.indexOf(k) >= 0 || k.indexOf(":") < 0) })
}

// Good enough to start with before the slower add-ons have answered: about
// the best that there is.
function excellent(s, quality, binge) {
    if (!s || last(s.q) || s.q.weak || s.q.slow || s.q.heavy) return false
    if (binge && s.binge === binge) return true
    return !quality || quality === "auto" ? s.q.score >= 70 : s.q.res === quality && s.q.score >= 58
}
// And good enough after some seconds.
function good(s, quality) {
    return !!s && !last(s.q) && !s.q.weak && !s.q.heavy && s.q.score >= 48 && (!quality || quality === "auto" || s.q.res === quality)
}

// Qualities present, in a fixed order, for the player's choice.
function qualities(list) {
    var order = ["4K", "1080p", "720p", "SD"]
    var have = {}
    for (var i = 0; i < list.length; ++i) if (!list[i].q.cam) have[list[i].q.res] = true
    return order.filter(function(r) { return have[r] })
}
