.pragma library

// Shared by the sources row and the player's automatic start: what a
// source is (quality, size, seeders) and in which order to try them.

// Quality read from the stream's name and title, as add-ons write it, and
// a score that balances good picture, many seeders and a sensible size:
// 1080p/720p first; more seeders = starts faster and does not stall;
// very big files (and 4K/HEVC, too heavy for the box) go down the list.
function describe(s, episode) {
    var t = ((s.name || "") + " " + (s.title || "")).toLowerCase()
    var res = /2160|4k|uhd/.test(t) ? "4K" : /1080/.test(t) ? "1080p" : /720/.test(t) ? "720p"
            : /480|576|\bsd\b|cam|\bts\b|telesync/.test(t) ? "SD" : ""
    var heavy = res === "4K" || /hevc|x265|h\.?265|10.?bit|\bhdr|dolby.?vision|\bdv\b|av1/.test(t)
    // How it was recorded matters as much as the resolution: a camera in
    // the cinema ("CAM", "TS"...) is never a good choice, whatever it says.
    var rip = ripOf(t)
    var cam = rip === "CAM"
    var m = (s.title || "").match(/(\d+(?:[.,]\d+)?)\s*(gb|mb)/i)
    var gb = m ? parseFloat(m[1].replace(",", ".")) / (m[2].toLowerCase() === "mb" ? 1024 : 1) : 0
    var seedMatch = (s.title || "").match(/👤\s*(\d+)/) || (s.title || "").match(/(\d+)\s*seed/i)
    var seeds = seedMatch ? Number(seedMatch[1]) : 0
    var score = res === "1080p" ? 40 : res === "720p" ? 32 : res === "4K" ? 18 : res === "SD" ? 6 : 20
    if (heavy) score -= 15
    score += ripScore[rip] || 0
    if (s.kind === "torrent") score += 12 * Math.log(1 + seeds) / Math.LN10   // 10 → 12, 100 → 24, 1000 → 36
    else score += 26                                                        // direct link: no seeders needed
    if (s.kind === "torrent" && seeds === 0) score -= 15
    // Size: a 1080p movie looks good at 1.5–4 GB (an episode at 0.3–1.5 GB).
    var big = episode ? 2 : 5, tiny = episode ? 0.15 : 0.7
    if (gb > big) score -= Math.min(30, (gb - big) * (episode ? 8 : 3))
    if (gb > 0 && gb < tiny) score -= 8
    return {
        res: res, heavy: heavy, rip: rip, cam: cam, seeds: seeds ? String(seeds) : "", score: score,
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
// unknown and low quality last; cinema recordings (CAM/TS) after all of
// them, whatever resolution they claim. Inside each: the score.
var groupOrder = { "720p": 0, "1080p": 1, "4K": 2, "": 3, "SD": 4 }
function sort(list) {
    return list.sort(function(a, b) {
        return ((a.q.cam ? 1 : 0) - (b.q.cam ? 1 : 0)) || (groupOrder[a.q.res] - groupOrder[b.q.res]) || (b.q.score - a.q.score)
    })
}

// The order to try them in when the person asked for a quality: that
// quality first (best score first), then the usual order.
function forQuality(list, quality) {
    var sorted = sort(list.slice())
    if (!quality || quality === "auto") return sorted
    // The chosen quality first; if missing, the closest one below it, then above.
    var order = ["4K", "1080p", "720p", "SD"]
    var w = order.indexOf(quality)
    function dist(s) {
        var i = order.indexOf(s.q.res)
        if (i < 0) i = order.length
        return i >= w ? (i - w) * 2 : (w - i) * 2 + 1
    }
    return sorted.map(function(s, n) { return { s: s, n: n } })
                 .sort(function(a, b) { return ((a.s.q.cam ? 1 : 0) - (b.s.q.cam ? 1 : 0)) || dist(a.s) - dist(b.s) || a.n - b.n })
                 .map(function(x) { return x.s })
}

// Qualities present, in a fixed order, for the player's choice.
function qualities(list) {
    var order = ["4K", "1080p", "720p", "SD"]
    var have = {}
    for (var i = 0; i < list.length; ++i) if (!list[i].q.cam) have[list[i].q.res] = true
    return order.filter(function(r) { return have[r] })
}
