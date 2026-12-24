.pragma library

// Shared by the sources row and the player's automatic start: what a
// source is (quality, size, seeders) and in which order to try them.

// Quality read from the stream's name and title, as add-ons write it, and
// a score that balances good picture, many seeders and a sensible size:
// 1080p/720p first; more seeders = starts faster and does not stall;
// very big files (and 4K/HEVC, too heavy for the box) go down the list.
// `rate` is how the add-on (and this very source) did here before
// (SourceStats.rate): the add-ons that work best on this device win.
function describe(s, episode, rate) {
    var text = (s.name || "") + " " + (s.title || "")
    var t = (text + " " + (s.file || "")).toLowerCase()
    var res = /2160|4k|uhd/.test(t) ? "4K" : /1080/.test(t) ? "1080p" : /720/.test(t) ? "720p"
            : /480|576|\bsd\b|cam|\bts\b|telesync/.test(t) ? "SD" : ""
    var heavy = res === "4K" || /hevc|x265|h\.?265|10.?bit|\bhdr|dolby.?vision|\bdv\b|av1/.test(t)
    // How it was recorded matters as much as the resolution: a camera in
    // the cinema ("CAM", "TS"...) is never a good choice, whatever it says.
    var rip = ripOf(t)
    var cam = rip === "CAM"
    var torrent = s.kind === "torrent"
    var m = text.match(/(\d+(?:[.,]\d+)?)\s*(g|m)i?b\b/i)
    var gb = s.size > 0 ? s.size / 1073741824
           : m ? parseFloat(m[1].replace(",", ".")) / (m[2].toLowerCase() === "m" ? 1024 : 1) : 0
    var seedMatch = text.match(/(?:👤|👥|🌱)\s*(\d+)/) || text.match(/\bseed(?:er)?s?\s*[:=]?\s*(\d+)/i)
                    || text.match(/(\d+)\s*seed/i)
    var seeds = seedMatch ? Number(seedMatch[1]) : 0
    // Paid services say whether the file is ready or still has to be fetched.
    var waiting = !torrent && /⏳|uncached|not cached|\bdownload\]/i.test(text)
    var score = res === "1080p" ? 40 : res === "720p" ? 32 : res === "4K" ? 18 : res === "SD" ? 6 : 20
    if (heavy) score -= 15
    score += ripScore[rip] || 0
    if (torrent) score += 12 * Math.log(1 + seeds) / Math.LN10              // 10 → 12, 100 → 24, 1000 → 36
    else score += waiting ? 0 : 26                                          // direct link: no seeders needed
    if (torrent && seeds === 0) score -= 15
    // Size: a 1080p movie looks good at 1.5–4 GB (an episode at 0.3–1.5 GB).
    var big = episode ? 2 : 5, tiny = episode ? 0.15 : 0.7
    if (gb > big) score -= Math.min(30, (gb - big) * (episode ? 8 : 3))
    if (gb > 0 && gb < tiny) score -= 8
    if (rate) score += rate.bonus
    // Likely to stop or not to start at all: hardly anyone has it, it is not
    // ready, or this add-on hardly ever works here.
    var weak = (torrent && !!seedMatch && seeds < 3) || waiting || !!(rate && rate.poor)
    return {
        res: res, heavy: heavy, rip: rip, cam: cam, seeds: seeds ? String(seeds) : "", score: score,
        weak: weak, failed: !!(rate && rate.failed),
        size: gb ? (gb >= 1 ? gb.toFixed(1) + " GB" : Math.round(gb * 1024) + " MB") : ""
    }
}

// The kind of recording, from the release name.
function ripOf(t) {
    if (/\b(hd)?cam(rip)?\b|\bhd-?ts\b|\b(hd)?ts(rip)?\b|telesync|\btc\b|telecine|\bscr\b|screener|\bdvdscr\b|\br5\b|workprint|\bpdvd\b/.test(t)) return "CAM"
    if (/remux/.test(t)) return "REMUX"
    if (/blu-?ray|\bbd-?rip|\bbr-?rip|\bbdremux|\bbd\b/.test(t)) return "BluRay"
    if (/web-?dl|\bweb\b|webrip|web-?rip|amzn|\bnf\b|dsnp|hmax|atvp/.test(t)) return "WEB"
    if (/hdtv|pdtv|hdrip/.test(t)) return "HDTV"
    if (/dvd-?rip|dvd\b/.test(t)) return "DVD"
    return ""
}
var ripScore = { "CAM": -70, "REMUX": 4, "BluRay": 10, "WEB": 8, "HDTV": 0, "DVD": -4, "": 0 }

// 720p first (lightest good picture for the box), then 1080p, then 4K;
// unknown and low quality last. A weak one goes after the good ones of the
// next quality; what did not start a moment ago after all of those; and
// cinema recordings (CAM/TS) at the very end, whatever they claim. Inside
// each: the score.
var groupOrder = { "720p": 0, "1080p": 1, "4K": 3, "": 4, "SD": 5 }
function last(q) { return q.cam ? 2 : q.failed ? 1 : 0 }
function place(q) { return groupOrder[q.res] + (q.weak ? 1.5 : 0) }
function sort(list) {
    return list.sort(function(a, b) {
        return (last(a.q) - last(b.q)) || (place(a.q) - place(b.q)) || (b.q.score - a.q.score)
    })
}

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

// The order to try them in when the person asked for a quality: that
// quality first (best score first), then the usual order. `binge` is the
// release the last episode came from: the same one again keeps the picture,
// the voices and the subtitles as they were.
function forQuality(list, quality, binge) {
    var sorted = sort(merged(list))
    var any = !quality || quality === "auto"
    if (!any) {
        // The chosen quality first; if missing, the closest one below it, then above.
        var order = ["4K", "1080p", "720p", "SD"]
        var w = order.indexOf(quality)
        var dist = function(s) {
            var i = order.indexOf(s.q.res)
            if (i < 0) i = order.length
            return (i >= w ? (i - w) * 2 : (w - i) * 2 + 1) + (s.q.weak ? 1.5 : 0)
        }
        sorted = sorted.map(function(s, n) { return { s: s, n: n } })
                     .sort(function(a, b) { return (last(a.s.q) - last(b.s.q)) || dist(a.s) - dist(b.s) || a.n - b.n })
                     .map(function(x) { return x.s })
    }
    if (binge) {
        var same = function(s) { return s.binge === binge && !last(s.q) && !s.q.weak && (any || s.q.res === quality) }
        sorted = sorted.filter(same).concat(sorted.filter(function(s) { return !same(s) }))
    }
    return sorted
}

// One found by an add-on (a group of its streams), ready to be compared.
function make(group, s, series, rate) {
    var src = { addonName: group.addonName, name: s.name || "", title: s.title || "",
                url: s.url, kind: s.kind, headers: s.headers || [],
                key: s.key || "", size: s.size || 0, file: s.file || "", binge: s.binge || "" }
    src.q = describe(src, series, rate)
    return src
}

// For a TV's browser: they all play H.264; HEVC, HDR and AV1 (and 4K, which
// is always one of those) only if there is nothing else.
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

// Good enough to start with before the slower add-ons have answered.
function excellent(s, quality, binge) {
    if (!s || last(s.q) || s.q.weak || s.q.heavy) return false
    if (binge && s.binge === binge) return true
    return (quality && quality !== "auto" ? s.q.res === quality : s.q.res === "720p" || s.q.res === "1080p") && s.q.score >= 58
}

// Qualities present, in a fixed order, for the player's choice.
function qualities(list) {
    var order = ["4K", "1080p", "720p", "SD"]
    var have = {}
    for (var i = 0; i < list.length; ++i) if (!list[i].q.cam) have[list[i].q.res] = true
    return order.filter(function(r) { return have[r] })
}
