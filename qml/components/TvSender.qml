import QtQuick
import PrivaTV.Core
import "Sources.js" as Sources

// A film sent from this phone to a TV that has no JIMMY (Hisense, Samsung,
// LG...): it finds the source, sends it with the subtitles, keeps where it
// is, tries the next source when one does not play there and goes on to the
// next episode. The TV is the page open in its browser, or its own player
// (DLNA). What there is to see and touch is in CastPage; this goes on with
// that page closed, and with the phone's screen off.
Item {
    id: tv
    visible: false

    property string target: ""                          // "web:<id>" or "dlna:<id>"
    property string targetName: ""
    readonly property bool web: target.indexOf("web:") === 0
    // "" nothing · sources · loading · playing · paused · error
    property string phase: ""
    readonly property bool active: phase !== ""
    readonly property bool busy: phase === "sources" || phase === "loading"
    property string error: ""

    property var meta: ({})
    property string videoId: ""
    property string videoTitle: ""
    readonly property string episode: videoTitle && videoTitle !== meta.name ? videoTitle : ""
    property var candidates: []
    property var current: null
    property var tried: ({})
    property bool sourcesDone: false
    property bool started: false
    property real position: 0
    property real duration: 0
    property real knownAt: 0                            // when the TV said so
    property real startAt: 0
    property real since: 0
    property int go: 0                                  // which sending the TV's answers are about
    property int srcGen: 0

    property var subs: []                               // [{url, lang}], best first
    property int subIndex: -1
    property real subDelay: 0
    property real subSpeed: 1

    // {meta, videoId, videoTitle} and, from the player, {source, position, sub}
    function begin(id, name, what) {
        if (active) finish(true)
        target = id; targetName = name
        meta = what.meta; videoId = what.videoId || what.meta.id; videoTitle = what.videoTitle || ""
        given = what.sub || null
        open(what.source || null, what.position)
    }
    property var given: null
    property bool subsAsked: false
    function open(source, at) {
        srcGen++
        candidates = []; current = null; tried = ({}); sourcesDone = false; started = false; error = ""
        subs = []; subIndex = -1; subDelay = 0; subSpeed = 1
        duration = 0
        startAt = at > 0 ? at : Library.progress(videoId)
        position = startAt; knownAt = Date.now()
        phase = "sources"
        subsAsked = false; subsHere = false; subsTimer.stop()
        if (given) findSubs()
        findSources()
        if (source) play(source)
    }
    function finish(stop) {
        if (!active) return
        save()
        srcGen++
        phase = ""
        Remote.leaveTv(stop)
        current = null; candidates = []; subs = []
        Torrents.dropSpare()
    }
    function save() {
        if (started && duration > 0 && meta.id) Library.saveProgress(meta, videoId, videoTitle, Math.min(at(), duration), duration)
    }
    // Where the film is now: the TV says it every few seconds.
    function at() { return phase === "playing" && !waiting ? position + (Date.now() - knownAt) / 1000 : position }

    // ------------------------------------------------------------ sources
    // As the player does; but a browser always takes H.264 and often chokes
    // on HEVC, HDR and AV1, so for one those come last.
    function order(list) {
        var binge = last && last.binge ? last.binge : ""
        return web ? Sources.forBrowser(list, Settings.values.quality || "auto", binge)
                   : Sources.forQuality(list, Settings.values.quality || "auto", binge)
    }
    property var last: null
    function findSources() {
        var gen = srcGen, series = meta.type === "series"
        last = Library.lastSource(meta.id || "")
        Addons.loadStreams(meta.type, videoId, function(group) {
            if (gen !== tv.srcGen) return
            tv.candidates = tv.order(tv.candidates.concat(group.streams.map(function(s) {
                return Sources.make(group, s, series, SourceStats.rate(group.addonName, s.key || ""))
            })))
            if (!tv.current && !earlyTimer.running && Sources.excellent(tv.candidates[0], Settings.values.quality, "")) earlyTimer.start()
        }, function() {
            if (gen !== tv.srcGen) return
            tv.sourcesDone = true
            if (!tv.current) tv.next()
        })
        pickTimer.restart()
    }
    Timer { id: pickTimer; interval: 4500; onTriggered: if (tv.phase === "sources" && !tv.current && tv.candidates.length) tv.next() }
    Timer { id: earlyTimer; interval: 1100; onTriggered: if (tv.phase === "sources" && !tv.current && tv.candidates.length) tv.next() }
    function untried() { return candidates.filter(function(c) { return !tv.tried[Sources.keyOf(c)] }) }
    function next() {
        var c = untried()[0]
        if (c) { play(c); return }
        current = null
        if (!sourcesDone) { phase = "sources"; pickTimer.restart(); return }
        phase = "error"
        error = candidates.length ? I18n.s.tvNoneWorked : I18n.s.noStreams
        Remote.tvControl(web ? "giveup" : "stop")
        Addons.forgetStreams(meta.type || "", videoId)
    }
    function play(src) {
        var t = tried; t[Sources.keyOf(src)] = true; tried = t
        current = src
        if (started) startAt = at()
        started = false
        // (With the file's name, add-ons find the subtitle made for it.)
        if (!subsAsked) findSubs()
        send()
    }
    // (A TV's own player takes the subtitles only together with the film: a
    // moment for them to arrive.)
    property bool subsHere: false
    Timer { id: subsTimer; interval: 5000; onTriggered: { tv.subsHere = true; if (tv.phase === "loading") tv.send() } }
    function send() {
        phase = "loading"; error = ""; needsOk = false
        if (!web && !subsHere) { since = Date.now(); if (!subsTimer.running) subsTimer.start(); return }
        since = Date.now()
        go += 1
        position = startAt; knownAt = since
        Remote.sendToTv(target, {
            url: current.url, headers: current.headers || [], sourceTitle: current.name + " " + current.title,
            title: meta.name || "", meta: meta, videoId: videoId, videoTitle: episode,
            position: startAt, go: go, subs: [], subDelay: subDelay, subSpeed: subSpeed, subScale: Settings.values.subScale || 1,
            audioLang: Settings.values.audioLang || "",
            subtitle: subs[subIndex] ? { url: subs[subIndex].url, lang: subs[subIndex].lang, delay: subDelay } : {}
        })
        sendSubs()
        if (current.kind === "torrent") Torrents.warm(current.url)
    }
    // A source that does not start there in time is given up for the next.
    Timer {
        interval: 1000; repeat: true
        running: tv.phase === "loading"
        onTriggered: {
            var secs = (Date.now() - tv.since) / 1000
            var torrent = tv.current && tv.current.kind === "torrent"
            var st = torrent ? Torrents.stats(tv.current.url) || {} : {}
            if (torrent ? (secs > 30 && !st.hasMetadata) || (secs > 40 && !(st.peers > 0)) || secs > 100 : secs > 60) {
                if (tv.current) SourceStats.failed(tv.current.addonName, tv.current.key)
                tv.next()
            }
        }
    }

    // ------------------------------------------------------------ subtitles
    function findSubs() {
        var gen = srcGen
        subsAsked = true
        var saved = Library.subtitleFor(videoId)
        if (saved && !saved.sub) saved = null
        if (given) saved = { sub: given.url ? { kind: "ext", url: given.url, lang: given.lang || "" } : { kind: "none" }, delay: given.delay, speed: given.speed }
        given = null
        Addons.loadSubtitlesFor(meta.type || "movie", videoId, current ? current.file : "", current ? current.size : 0, function(list) {
            if (gen !== tv.srcGen) return
            function langs(v) { return String(v || "").split(",").map(function(s) { return s.trim() }).filter(function(s) { return s && s !== "none" }) }
            var prefs = langs(Settings.values.subLang).concat(langs(Settings.values.subLang2))
            var out = []
            prefs.forEach(function(l, i) {
                if (prefs.indexOf(l) === i) out = out.concat(list.filter(function(s) { return s.lang === l }).slice(0, 6))
            })
            var chosen = -1
            if (saved && saved.sub.kind === "ext") {
                out = [{ url: saved.sub.url, lang: saved.sub.lang || "" }].concat(out.filter(function(s) { return s.url !== saved.sub.url }))
                tv.subDelay = Number(saved.delay) || 0; tv.subSpeed = Number(saved.speed) || 1
                chosen = 0
            } else if (!(saved && saved.sub.kind === "none") && out.length && Settings.values.autoSubs) chosen = 0
            tv.subs = out.map(function(s) { return { url: s.url, lang: s.lang } })
            tv.subIndex = chosen
            var held = subsTimer.running
            tv.subsHere = true
            subsTimer.stop()
            if (held) tv.send()
            else if (tv.phase !== "sources") tv.sendSubs()
        })
    }
    function sendSubs() {
        if (!web || !subs.length) return
        Remote.tvControl("subs", { list: subs, index: subIndex })
        Remote.tvControl("subtiming", { delay: subDelay, speed: subSpeed })
    }
    function pickSub(i) {
        subIndex = i; subDelay = 0; subSpeed = 1
        rememberSub()
        // (A TV's own player only takes them together with the film.)
        if (web) { Remote.tvControl("sub", i); Remote.tvControl("subtiming", { delay: 0, speed: 1 }) }
        else resend()
    }
    function nudgeSub(by) {
        subDelay = Math.round((subDelay + by) * 10) / 10
        rememberSub()
        if (web) Remote.tvControl("subtiming", { delay: subDelay, speed: subSpeed })
        else againTimer.restart()
    }
    Timer { id: againTimer; interval: 1500; onTriggered: tv.resend() }
    function resend() { if (current && active) { if (started) startAt = at(); started = false; send() } }
    function rememberSub() {
        var s = subs[subIndex]
        Library.saveSubtitle(videoId, { sub: s ? { kind: "ext", url: s.url, lang: s.lang, title: "" } : { kind: "none" }, delay: subDelay, speed: subSpeed })
    }

    // ------------------------------------------------------------ the remote
    function toggle() {
        if (phase === "playing") { position = at(); knownAt = Date.now(); phase = "paused"; Remote.tvControl("pause") }
        else if (phase === "paused") { knownAt = Date.now(); phase = "playing"; Remote.tvControl(web ? "resume" : "play") }
    }
    property bool needsOk: false                        // its browser wants a key pressed there first
    property bool waiting: false                        // stopped a moment to load
    property real movedAt: 0
    function seek(t) {
        if (!started || duration <= 0) return
        position = Math.max(0, Math.min(duration - 5, t)); knownAt = movedAt = Date.now()
        seekTimer.restart()
    }
    // (Several jumps in a row are one.)
    Timer { id: seekTimer; interval: 450; onTriggered: { tv.movedAt = tv.knownAt = Date.now(); Remote.tvControl("seek", tv.position) } }
    function otherSource() { if (untried().length) { if (started) startAt = at(); next() } }

    readonly property var nextEpisode: {
        if (meta.type !== "series" || !meta.videos) return null
        var all = meta.videos.filter(function(v) { return (v.season || 0) > 0 }).slice()
        all.sort(function(a, b) { return (a.season - b.season) || ((a.episode || a.number || 0) - (b.episode || b.number || 0)) })
        for (var i = 0; i < all.length - 1; ++i) if (all[i].id === videoId) return all[i + 1]
        return null
    }
    function goNext() {
        var n = nextEpisode
        if (!n) return
        if (duration > 0) Library.saveProgress(meta, videoId, videoTitle, duration, duration)
        var name = n.name || n.title || ""
        if (/^(episode|episódio|episodio|épisode)\s*\d+$/i.test(name)) name = ""
        videoId = n.id
        videoTitle = "T" + (n.season || 0) + "E" + (n.episode || n.number || 0) + (name ? " · " + name : "")
        started = false
        open(null, 0)
    }

    // ------------------------------------------------------------ what the TV says
    Connections {
        target: Remote
        enabled: tv.active
        function onTvAnswered(ok, message) { if (!ok && tv.phase === "loading") tv.lost(message) }
        function onTvStateChanged() { tv.heard(Remote.tvState) }
    }
    function lost(why) {
        if (started) startAt = at()
        save()
        started = false
        phase = "error"
        error = I18n.s.tvGone.replace("%1", targetName) + (why ? " (" + why + ")" : "")
    }
    function heard(s) {
        if (web && s.go !== undefined && s.go !== go) {
            // (About the one before; "stopped" is the page opened again.)
            if (s.state !== "STOPPED" || s.go !== 0 || !started) return
        }
        if (phase === "sources" || phase === "error") return
        var moving = Date.now() - movedAt < 1500
        waiting = s.state === "LOADING"
        switch (s.state) {
        case "LOADING":
            if (started && !moving) { position = s.position; knownAt = Date.now() }
            return
        case "GONE": lost(""); return
        case "ERROR":
            if (current && s.reason === "open") SourceStats.failed(current.addonName, current.key)
            if (s.reason === "network") { lost(""); return }
            next()
            return
        case "ENDED": ended(); return
        case "STOPPED":
        case "NO_MEDIA_PRESENT":
            if (!started) return                          // (still opening)
            if (web) { finish(false); return }
            if (duration > 0 && at() > duration * 0.97) ended()
            else if (Date.now() - knownAt > 5000 || phase !== "paused") finish(false)
            return
        case "PLAYING":
        case "PAUSED_PLAYBACK":
            if (s.duration > 0) duration = s.duration
            if (!started) {
                if (s.state !== "PLAYING") { needsOk = s.reason === "ok"; since = Date.now(); return }
                needsOk = false
                started = true
                if (!web && startAt > 30) { position = startAt; seekTimer.restart(); movedAt = Date.now(); moving = true }
                SourceStats.started(current.addonName, current.key || "", (Date.now() - since) / 1000)
                if (meta.id) Library.rememberSource(meta.id, { videoId: videoId, url: current.url, name: current.name, title: current.title, addonName: current.addonName, binge: current.binge })
            }
            if (moving) return
            position = s.position; knownAt = Date.now()
            phase = s.state === "PLAYING" ? "playing" : "paused"
            return
        }
    }
    function ended() {
        if (meta.id && duration > 0) Library.saveProgress(meta, videoId, videoTitle, duration, duration)
        started = false
        if (nextEpisode) goNext()
        else finish(false)
    }
    Timer { interval: 10000; repeat: true; running: tv.phase === "playing"; onTriggered: tv.save() }
    // Forgotten: the phone is not kept awake for nothing.
    Timer {
        interval: tv.phase === "paused" ? 7200000 : 300000
        running: tv.phase === "paused" || tv.phase === "error" || (tv.phase === "loading" && tv.needsOk)
        onTriggered: tv.finish(true)
    }
}
