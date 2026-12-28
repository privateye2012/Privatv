import QtQuick
import PrivaTV
import PrivaTV.Core
import "../components/Sources.js" as Sources
import "../games/Games.js" as Games

// Full-screen player (mpv). Works for movies, episodes, trailers and live
// channels. Remote/keyboard:
//   OK/Space play-pause · ←/→ seek · ↑/↓ change channel (TV) or show the
//   controls · Menu/M audio and subtitles · Back exit.
FocusScope {
    id: page
    readonly property bool isPlayer: true

    property string url: ""
    property var headers: []
    property string title: ""
    property string subtitle: ""
    property var meta: ({})
    property string videoId: ""
    property string videoTitle: ""
    property bool isTrailer: false
    property bool torrent: false        // torrent source: show peers while it starts
    property var torrentStats: ({})
    // (Kept here: each look at mpv.tracks makes the whole list again.)
    readonly property var tracks: mpv.tracks
    // The picture is up (or, for sound only, playback has clearly begun).
    readonly property bool ready: mpv.videoReady || (started && mpv.position > 2)
    property bool trailerSubs: false    // original trailer: add YouTube's subtitles
    property var channels: []          // live TV: channel list for zapping
    property int channelIndex: -1
    readonly property bool isLive: channels.length > 0
    readonly property var channel: isLive ? channels[channelIndex] : null
    // Live TV opens on the last channel watched.
    onChannelChanged: if (channel && channel.name && Settings.values.tvLast !== channel.name) Settings.set("tvLast", channel.name)

    property bool controlsVisible: true
    // Subtitles move up while the bar is on screen, so they never sit on it.
    // Paused with the episodes along the bottom: higher still. mpv counts
    // in a 720-high screen; the bar's top is where the controls start.
    readonly property int subRest: Settings.values.subPos === "high" ? 110 : Settings.values.subPos === "mid" ? 70 : 34
    readonly property int subMargin: !controlsVisible || height <= 0 ? subRest
        : Math.min(560, Math.max(130, Math.round((height - seekArea.y) / height * 720) + 16))
    // (On the picture's edge they stay as they always were.)
    readonly property int subLift: subMargin > 34 ? Math.round(subMargin * Math.max(1, mpv.shape)) : 34
    onSubLiftChanged: placeSubs()
    // A phone held upright: letters as when it lies down (their size goes by
    // the height, and they would cover the film).
    readonly property real subFit: height > width && width > 0 ? width / height : 1
    onSubFitChanged: placeSubs()
    function placeSubs() {
        mpv.setProp("sub-margin-y", subLift)
        // Cut to fill the screen, mpv would write them smaller.
        mpv.setProp("sub-scale", (Settings.values.subScale || 1) * subFit * (fit === "fill" ? Math.max(mpv.shape, 1 / mpv.shape) : 1))
    }
    property bool menuOpen: false
    // The player's own sizes, bigger than the menus elsewhere: for fingers
    // on a phone held sideways (where the TV layout would be tiny) and to
    // read them from the sofa on a TV.
    readonly property bool touch: System.touchScreen
    readonly property real cu: touch ? Math.max(Theme.u, Math.min(width, height) / 580 * (Settings.values.uiScale || 1))
                                     : Theme.u * 1.15
    function cp(v) { return Math.round(v * cu) }
    readonly property int fSmall: cp(20)
    readonly property int fNormal: cp(24)
    readonly property int fLarge: cp(32)
    // The side menu (subtitles, audio...) a little smaller still: it holds
    // more and must leave the film in sight.
    readonly property real mu: touch ? Math.max(Theme.u, cu * 0.78) : Theme.u
    function mp(v) { return Math.round(v * mu) }
    readonly property int mSmall: mp(20)
    readonly property int mNormal: mp(24)
    readonly property int mLarge: mp(32)
    property string errorText: ""
    property bool subtitlesLoaded: false
    property int volume: 100
    property bool started: false

    focus: true
    Component.onCompleted: start()
    Component.onDestruction: { saveProgress(); flushSubs(); if (!leaving) System.matchRate(0) }

    // Who is in it, for the screen while it opens.
    property var cast: []
    property bool castWaiting: false        // still being looked up
    function loadCast() {
        if (isLive || isTrailer || !meta || !meta.id || (meta.type !== "movie" && meta.type !== "series")) return
        castWaiting = true
        Tmdb.castFacts(meta.type, meta.id, meta.cast || [], function(people) {
            page.castWaiting = false
            page.cast = people
        })
    }

    // This player is being left for the next episode's (Android).
    property bool leaving: false
    // It took the place of the last episode's: a moment for that one to give
    // the decoder and the sound back.
    property bool following: false
    Timer { id: followTimer; interval: 600; onTriggered: page.begin() }
    function start() {
        if (!cast.length) loadCast()
        mpv.applySettings(Settings.values)
        placeSubs()
        // H.264 up to 720p from YouTube: the easiest format for the box.
        mpv.setProp("ytdl-format", "bv*[height<=720][vcodec^=avc1]+ba/b[height<=720]/b")
        if (isTrailer) {
            // A trailer in the original language gets YouTube's subtitles in
            // the chosen language (made by YouTube when there are none);
            // a dubbed or subtitled one is shown as it is.
            var langs = WebTrailer.captionLanguages(Settings.values.subLang || "") || Tmdb.language()
            var sl = langs.split(",")[0].split("-")[0]
            mpv.setProp("ytdl-raw-options", trailerSubs ? "write-subs=,write-auto-subs=,sub-langs=" + sl + ".*" : "")
            mpv.setProp("slang", langs + "," + sl + ",en")
            mpv.setProp("sid", trailerSubs ? "auto" : "no")
        }
        if (sleepMode > 0) sleepTick()
        if (volume !== 100) mpv.setProp("volume", volume)
        if (speed !== 1) mpv.setSpeed(speed)
        if (following) followTimer.start()
        else begin()
    }
    function begin() {
        if (auto && !url) { findSources(); return }
        sourceSince = Date.now()
        load(isLive ? channel.url : url, isLive ? channel.headers : headers)
    }

    // ------------------------------------------------ automatic source
    // Opened with auto: true (a film or episode, no source chosen): find the
    // sources, start the best one for the chosen quality and, if it does
    // not start, the next one, and so on. The person only picks a quality.
    property bool auto: false
    property var candidates: []
    property var current: null
    property var tried: ({})
    // A source chosen by hand in the title's page: {addonName, key}.
    property var chosen: null
    property string binge: ""               // the release the last episode came from
    property int triedCount: 0
    property bool sourcesDone: false
    property int srcGen: 0
    property real resumeAt: -1
    property real sourceSince: 0
    property string quality: Settings.values.quality || "auto"
    // (a choice made in the player overrides this for the current film only)

    // Of this search: since when, the ones that did not open, how many times
    // each add-on failed, and the ones left behind for being slow (tried
    // once more, with more patience, if nothing else opens).
    property real searchSince: 0
    property var dead: ({})
    property var misses: ({})
    property var late: ({})
    property bool secondRound: false
    // How many there are by torrent only, which nobody turned on here.
    property int held: 0
    readonly property bool heldBack: held > 0 && !Settings.values.torrentsOn
    function newSearch() {
        searchSince = Date.now()
        tried = ({}); dead = ({}); misses = ({}); late = ({})
        triedCount = 0
        held = 0
        secondRound = false
        fallback = null
        hunt = null
        spare = null; spareReady = false
    }

    function findSources() {
        var gen = ++srcGen
        candidates = []; current = null; sourcesDone = false; waitingMore = false
        newSearch()
        earlyTimer.stop(); pickTimer.stop()
        var last = Library.lastSource(meta.id || "")
        binge = last && last.videoId !== videoId && last.binge ? last.binge : ""
        // Already found while the previous episode was ending.
        if (preNext && preNext.videoId === videoId && preNext.done && preNext.list.length) {
            candidates = inOrder(preNext.list)
            held = preNext.held
            preNext = null
            sourcesDone = true
            startNext()
            return
        }
        if (!last || last.videoId !== videoId) last = null
        var pool = [], how = howSeen()
        Addons.loadStreams(meta.type, videoId, function(group) {
            if (gen !== page.srcGen) return
            page.held += group.held || 0
            var again = null
            for (var i = 0; i < group.streams.length; ++i) {
                var src = page.sourceFrom(group, group.streams[i], how)
                pool.push(src)
                // The source it was seen with: straight away. (Unless another
                // quality was chosen in the settings since, or it went badly.)
                if (last && (last.key ? src.key === last.key : src.url === last.url) && !src.q.failed && !src.q.slow
                    && (page.quality === "auto" || src.q.res === page.quality)) again = src
            }
            // They come a few at a time: put in order once each add-on's are
            // all here.
            if (group.more && !again) return
            page.candidates = page.inOrder(pool)
            pool = page.candidates.slice()
            if (page.current) return
            if (again) page.playSource(again)
            else if (page.waitingMore) page.startNext()
            // A very good one already: only a moment more for a better one.
            else if (!earlyTimer.running && Sources.excellent(page.candidates[0], page.quality, page.binge)) earlyTimer.start()
            // (The others had their time, and this is the first good one.)
            else if (page.pickRounds > 0 && Sources.good(page.candidates[0], page.quality)) page.startNext()
        }, function() {
            if (gen !== page.srcGen) return
            page.sourcesDone = true
            if (!page.current) page.startNext()
        })
        pickRounds = 0
        pickTimer.restart()
    }
    function inOrder(list) { return Sources.forQuality(list, quality, binge, misses) }
    // Sources keep arriving for some seconds: the best so far starts, if it
    // is a good one; if not, the slower add-ons have a little longer.
    property int pickRounds: 0
    Timer {
        id: pickTimer
        interval: 4500
        onTriggered: {
            if (!page.auto || page.current) return
            page.pickRounds += 1
            if (page.pickRounds < 2 && !Sources.good(page.candidates[0], page.quality)) { restart(); return }
            if (page.candidates.length) page.startNext()
        }
    }
    Timer {
        id: earlyTimer
        interval: 1500
        onTriggered: if (page.auto && !page.current && page.candidates.length) page.startNext()
    }
    property bool waitingMore: false
    function isTried(s) { return !!tried[Sources.keyOf(s)] }
    function nextOne() {
        for (var i = 0; i < candidates.length; ++i) if (!isTried(candidates[i])) return candidates[i]
        return null
    }
    function startNext() {
        var spent = (Date.now() - searchSince) / 1000
        // Nobody waits for ever: when so many did not open it is something
        // else (the network, an account), and it is better to say so.
        var enough = !fallback && ((triedCount >= 5 && spent > 90) || triedCount >= 20)
        var next = enough ? null : nextOne()
        if (next) { playSource(next); return }
        // (None of these is playing: the next add-on to answer starts.)
        if (!sourcesDone && !enough) { waitingMore = true; current = null; return }
        waitingMore = false
        // The slow ones once more: now there is time for them.
        if (!secondRound && !enough && Object.keys(late).length) {
            secondRound = true
            var t = tried
            for (var k in late) delete t[k]
            tried = t
            startNext()
            return
        }
        giveUp()
    }
    function giveUp() {
        mpv.stop()
        errorText = heldBack ? I18n.s.torrentsHeld : candidates.length ? I18n.s.autoNoneWorked : I18n.s.noStreams
        Addons.forgetStreams(meta.type || "", videoId)
        showControls()
        if (heldBack) askTorrents()
    }
    function askTorrents() {
        var gen = srcGen
        Theme.nav.askTorrents(true, function(yes) { if (yes && gen === page.srcGen) page.retryAll() })
    }
    // After "none opened": everything from the beginning. (One chosen by
    // hand that does not open: the app chooses.)
    readonly property bool canRetry: errorText !== "" && !isLive && !isTrailer && !!meta.id && !!videoId
    function retryAll() {
        if (!canRetry) return
        if (heldBack) { askTorrents(); return }
        errorText = ""
        keepPlace()
        auto = true
        chosen = null
        retried = false
        toVideo()
        findSources()
    }
    function playSource(src) {
        waitingMore = false
        var t = tried; t[Sources.keyOf(src)] = true; tried = t
        spare = null; spareReady = false
        triedCount += 1
        current = src
        url = src.url
        headers = src.headers
        torrent = src.kind === "torrent"
        torrentStats = ({})
        sourceSince = Date.now()
        stalls = []
        // (For Definições → Sobre → Diagnóstico.)
        console.info("fonte " + triedCount + " de " + candidates.length + ": " + (src.q.res || "?") + " " + src.q.rip + ", " + Math.round(src.q.score)
                     + " pontos, " + src.kind + ", " + src.addonName + (quality !== "auto" ? ", pedida em " + quality : ""))
        load(src.url, src.headers)
    }
    // Where the next one is to begin: where the film was, or where the one
    // that did not open had been asked to.
    property real askedAt: 0
    function keepPlace() {
        if (started && mpv.position > 5) resumeAt = mpv.position
        else if (!started && resumeAt <= 0 && askedAt > 0) resumeAt = askedAt
    }
    // The one now does not serve: it did not open, or no picture came of it.
    // why: "ready": it may yet open, but another one is ready; "slow": it
    // took too long.
    function tryNext(why) {
        if (!auto) return false
        keepPlace()
        if (current && (!started || !mpv.videoReady)) {
            var k = Sources.keyOf(current), m = misses
            console.info("fonte que não serviu (" + (why || (started ? "sem imagem" : "não abriu")) + ") ao fim de " + Math.round((Date.now() - sourceSince) / 1000) + " s")
            if (why === "ready") SourceStats.late(current.addonName, current.key)
            else SourceStats.failed(current.addonName, current.key)
            if (why) late[k] = true
            else { dead[k] = true; delete late[k] }
            m[current.addonName] = (m[current.addonName] || 0) + 1
            misses = m
            // Another quality was asked for, and it does not open: back to
            // the one that was playing.
            if (fallback) {
                var back = fallback
                fallback = null
                quality = back.quality
                candidates = inOrder(candidates)
                Theme.nav.toast(I18n.s.qualityNotNow.replace("%1", current.q.res || "?"))
                playSource(back.src)
                return true
            }
            candidates = inOrder(candidates)
        } else if (current) {
            // (It was playing, and broke: a new search.)
            var gone = dead
            gone[Sources.keyOf(current)] = true
            newSearch()
            dead = gone
            for (var g in gone) tried[g] = true
            Theme.nav.toast(I18n.s.autoTryingNext)
        }
        if (!nextOne() && sourcesDone && (secondRound || !Object.keys(late).length)) return false
        startNext()
        return true
    }
    // A source that does not start in time is given up for the next one.
    Timer {
        interval: 1000; repeat: true
        running: page.auto && page.current !== null && !page.started && page.errorText === ""
        onTriggered: {
            var secs = (Date.now() - page.sourceSince) / 1000
            var st = page.torrentStats || {}
            var wait = page.secondRound || !page.hasOther() ? 40 : SourceStats.patience(page.current.addonName)
            var stuck = page.torrent
                ? (secs > 25 && !st.hasMetadata) || (secs > 35 && !(st.peers > 0)) || secs > 75
                : secs > wait
            // Slow to start: the next one gets ready meanwhile, and takes
            // over as soon as it is while this one still has nothing.
            if (!stuck && secs > 4 && !page.secondRound) {
                if (!page.spare) page.readySpare()
                else {
                    var other = page.spare.kind === "torrent" ? Torrents.stats(page.spare.url) || {} : null
                    if (other ? other.hasMetadata && other.peers > 0 : page.spareReady)
                        stuck = page.torrent ? (secs > 12 && !st.hasMetadata) || secs > 30 : secs > Math.max(8, wait * 0.55)
                }
                if (stuck) { page.tryNext("ready"); return }
            }
            if (stuck && !page.tryNext(page.torrent || page.secondRound ? "" : "slow")) page.giveUp()
        }
    }
    // The next source to try gets ready while it waits: a torrent looks for
    // people to download from; a direct link is asked whether it is there.
    property var spare: null
    property bool spareReady: false
    function hasOther() { return candidates.some(function(c) { return !isTried(c) && !c.q.failed && !c.q.weak }) }
    function readySpare() {
        var next = nextOne()
        if (!next) return
        spare = next
        spareReady = false
        if (next.kind === "torrent") { Torrents.warmSpare(next.url); return }
        Addons.checkLink(next.url, next.headers, function(good) {
            if (page.spare !== next) return
            if (good) { page.spareReady = true; return }
            // Not there: the one after it.
            page.setAside(next)
            page.spare = null
        })
    }
    // Asked, and it has no film to give.
    function setAside(src) {
        SourceStats.failed(src.addonName, src.key)
        dead[Sources.keyOf(src)] = true
        var t = tried; t[Sources.keyOf(src)] = true; tried = t
    }
    // It opened: remembered for the next choices and for next time (and the
    // spare is let go).
    function sourceStarted() {
        var from = current || chosen
        if (from && from.addonName) SourceStats.started(from.addonName, from.key || "", (Date.now() - sourceSince) / 1000)
        if (current && meta.id)
            Library.rememberSource(meta.id, { videoId: videoId, url: current.url, name: current.name, title: current.title,
                                              addonName: current.addonName, binge: current.binge, key: current.key })
        spare = null; spareReady = false
        Torrents.dropSpare()
        speedTimer.measures = 0
    }
    // Opened, but it is a few seconds that say that something is wrong (an
    // account that ended, "downloading"...) in the film's place.
    function isClip(length) { return !isLive && !isTrailer && !!meta.id && Sources.tooShort(length, meta.runtime) }
    // What arrives here, from the film's first seconds: it comes as fast as
    // it can, to have some of it ahead. (Once it has, only as fast as it is
    // seen: that says nothing of what the connection could do.)
    Timer {
        id: speedTimer
        property int measures: -1
        property real best: 0
        property real busy: 0           // while it was still short of it
        property int busyFor: 0
        interval: 1000; repeat: true
        running: page.started && !page.torrent && !page.isLive && !page.isTrailer && measures >= 0 && measures < 12
        onTriggered: {
            if (!measures) { best = 0; busy = 0; busyFor = 0 }
            measures += 1
            var over = measures >= 12
            var hungry = mpv.cachedUntil - mpv.position < (Settings.values.cacheSecs || 30) * 0.6
            mpv.ask("cache-speed", function(v) {
                var mbps = v > 0 ? v * 8 / 1e6 : 0
                speedTimer.best = Math.max(speedTimer.best, mbps)
                if (hungry) { speedTimer.busy = Math.max(speedTimer.busy, mbps); speedTimer.busyFor += 1 }
                if (over) SourceStats.arrived(speedTimer.busyFor >= 3 ? speedTimer.busy : speedTimer.best, speedTimer.busyFor < 3)
            })
        }
    }
    // Stalling a lot (3 stops in 3 minutes, or one of more than 20 s): a
    // lighter one, from the same point. (To stop right after moving in the
    // film or opening it is natural, and does not count.)
    property var stalls: []
    property bool wasBuffering: false
    property real stallSince: 0
    Connections {
        target: mpv
        function onVideoReadyChanged() { if (mpv.videoReady) page.fallback = null }
        function onBufferingChanged() {
            var b = mpv.buffering
            if (b === page.wasBuffering) return
            page.wasBuffering = b
            var now = Date.now()
            page.stallSince = now
            if (!b || !page.auto || !page.ready || page.gameOn || mpv.sinceJump() < 10) return
            page.stalls = page.stalls.filter(function(t) { return now - t < 180000 }).concat([now])
            if (page.stalls.length >= 3) page.stepDown()
        }
    }
    Timer {
        interval: 1000; repeat: true
        running: page.auto && mpv.buffering && page.ready && !page.gameOn && !mpv.paused
        // (Waiting for OK in the game is no stall: the time counts from here.)
        onRunningChanged: if (running) page.stallSince = Date.now()
        onTriggered: if (Date.now() - page.stallSince > 20000 && mpv.sinceJump() > 20) page.stepDown()
    }
    function stepDown() {
        if (!current || hunt) return
        stalls = []
        stallSince = Date.now()
        SourceStats.stalled(current.addonName, current.key, current.q.need)
        look(Sources.lighter(candidates, current, quality), "stall", "")
    }

    // Another source while this one plays: the film only changes to one that
    // is there, and goes on as it is when none answers.
    // {list: still to ask, now, why: "stall" or "quality", quality, since}
    property var hunt: null
    property var fallback: null             // {src, quality}: to go back to
    function look(list, why, q) {
        list = list.filter(function(c) { return !page.dead[Sources.keyOf(c)] && (!page.current || Sources.keyOf(c) !== Sources.keyOf(page.current)) })
        hunt = { list: list.slice(0, 6), now: null, why: why, quality: q, since: 0, begun: Date.now() }
        lookNext()
    }
    function lookNext() {
        var h = hunt
        if (!h) return
        h.now = Date.now() - h.begun < 40000 ? h.list.shift() || null : null
        h.since = Date.now()
        hunt = h
        if (!h.now) {
            hunt = null
            if (h.why !== "quality") return
            if (h.quality === "auto") { quality = "auto"; candidates = inOrder(candidates) }      // (this one is the best)
            else Theme.nav.toast(I18n.s.qualityNotNow.replace("%1", h.quality === "SD" ? I18n.s.qualitySD : h.quality))
            return
        }
        if (h.now.kind === "torrent") { Torrents.warmSpare(h.now.url); return }
        var src = h.now
        Addons.checkLink(src.url, src.headers, function(good) {
            if (page.hunt !== h || h.now !== src || page.leaving) return
            if (good) { page.changeTo(src); return }
            page.dead[Sources.keyOf(src)] = true
            page.lookNext()
        })
    }
    Timer {
        interval: 1000; repeat: true
        running: page.hunt !== null
        onTriggered: {
            var h = page.hunt
            if (!h || !h.now || h.now.kind !== "torrent") return
            var st = Torrents.stats(h.now.url) || {}
            if (st.hasMetadata && st.peers > 0) page.changeTo(h.now)
            else if (Date.now() - h.since > 15000) { Torrents.dropSpare(); page.lookNext() }
        }
    }
    function changeTo(src) {
        var h = hunt, from = current
        hunt = null
        keepPlace()
        saveProgress()
        fallback = from ? { src: from, quality: h.why === "quality" ? h.before : quality } : null
        if (h.why === "quality") { quality = h.quality; candidates = inOrder(candidates) }
        else Theme.nav.toast(from && from.q.res !== src.q.res ? I18n.s.qualityDown.replace("%1", from.q.res || "?").replace("%2", src.q.res || "?")
                                                             : I18n.s.autoTryingNext)
        playSource(src)
    }

    // The person picked a quality in the player (only for this film; the
    // default is in Settings).
    function setQuality(q) {
        closeMenu()
        if (q === quality && !hunt && (q === "auto" || (current && current.q.res === q))) return
        var before = hunt && hunt.why === "quality" ? hunt.before : quality
        hunt = null
        // Nothing playing yet, or this is what is playing: only the order.
        if (!started || (q !== "auto" && current && current.q.res === q)) {
            quality = q
            candidates = inOrder(candidates)
            if (!started && current && q !== "auto" && current.q.res !== q && candidates.some(function(c) { return c.q.res === q && !page.isTried(c) })) { keepPlace(); startNext() }
            return
        }
        var list = Sources.forQuality(candidates, q, binge, misses).filter(function(c) { return q === "auto" || c.q.res === q })
        if (q === "auto") {
            // Only for a better one than this.
            var at = current ? list.map(Sources.keyOf).indexOf(Sources.keyOf(current)) : -1
            if (at >= 0) list = list.slice(0, at)
            if (!list.length) { quality = q; candidates = inOrder(candidates); return }
        } else Theme.nav.toast(I18n.s.qualityLooking.replace("%1", q === "SD" ? I18n.s.qualitySD : q))
        look(list, "quality", q)
        if (hunt) hunt.before = before
    }

    function load(u, hdrs) {
        errorText = ""
        subtitlesLoaded = false
        subGen++
        started = false
        wasReady = false
        subDelay = 0; subSpeed = 1
        subsTouched = false
        SubSync.cancel()
        mpv.setHeaders(hdrs || [])
        // yt-dlp is for pages (YouTube...). A dead link from an add-on would
        // only take five more seconds to be given up.
        mpv.setProp("ytdl", (auto || chosen) && !/youtu\.?be/i.test(u) ? "no" : "yes")
        mpv.setLive(isLive)
        liveBehind = 0
        var startAt = (!isLive && !isTrailer) ? (resumeAt > 0 ? resumeAt : Library.progress(videoId)) : 0
        resumeAt = -1
        askedAt = startAt
        mpv.play(u, startAt)
        showControls()
    }

    function saveProgress() {
        // (Left for the next episode: already saved as seen.)
        if (leaving || isLive || isTrailer || !meta.id || mpv.duration <= 0 || meta.type === "tv") return      // (a channel has no "where I was")
        if (isClip(mpv.duration)) return
        Library.saveProgress(meta, videoId, videoTitle, mpv.position, mpv.duration)
    }

    function exit() {
        saveProgress()
        flushSubs()
        mpv.stop()
        Theme.nav.goBack()
    }

    // Android, off the screen (the Home button, another app, the phone's
    // screen turned off): the film waits. Back on a phone it goes on by
    // itself; on a TV it stays paused, with its picture, until OK. Where it
    // was is saved now: Android may close the app.
    property bool away: false
    property bool heldAway: false
    function holdAway() {
        if (!away || !started || mpv.paused) return
        heldAway = touch
        mpv.setPaused(true)
    }
    Connections {
        target: Qt.application
        enabled: Qt.platform.os === "android"
        function onStateChanged() {
            if (Qt.application.state === Qt.ApplicationSuspended) {
                page.away = true
                page.saveProgress()
                page.holdAway()
            } else if (Qt.application.state === Qt.ApplicationActive && page.away) {
                page.away = false
                if (page.heldAway) mpv.setPaused(false)
                page.heldAway = false
            }
        }
    }

    // The phone's "now on TV" card: what is on and where it is (a small map
    // every 2 s, nothing else), and its play/pause, jumps and stop.
    Timer {
        id: reportTimer
        interval: 2000; repeat: true; running: true; triggeredOnStart: true
        onTriggered: Playback.report({
            title: page.title, subtitle: page.subtitle, live: page.isLive, trailer: page.isTrailer,
            poster: page.meta.poster || "", background: page.meta.background || "",
            id: page.meta.id || "", type: page.meta.type || "",
            position: mpv.position, duration: mpv.duration, paused: mpv.paused,
            loading: !page.ready, game: page.gameOn, hasNext: !!page.nextEpisode
        })
    }
    Connections {
        target: Playback
        function onControl(action, value) {
            page.autoCount = 0
            if (page.askStill) { if (action === "stop") page.exit(); else page.goNextEpisode(); return }
            if (action === "toggle") { mpv.togglePause(); page.showControls() }
            else if (action === "seek" && mpv.duration > 0) { mpv.seekAbsolute(Math.max(0, Math.min(mpv.duration - 1, value))); page.showControls() }
            else if (action === "next" && page.nextEpisode) page.goNextEpisode()
            else if (action === "stop") page.exit()
        }
    }

    // Keys back to the video itself (seek, pause, ↓ to the buttons). The
    // page is a focus scope: focusing it would bring back the last button
    // or menu list that had focus, even hidden; this sink holds it instead.
    Item { id: keySink; focus: true }
    function toVideo() { keySink.forceActiveFocus() }
    // The seek bar is "selected" when the arrows are on the video itself and
    // the controls show: only then ← / → move the film. From the buttons or
    // the episodes (even past their ends) the arrows never seek.
    readonly property bool barFocused: !isLive && controlsVisible && keySink.activeFocus && !menuOpen

    function hideControls() {
        hideTimer.stop()
        controlsVisible = false
        toVideo()
    }
    function showControls() {
        if (gameOn) return          // the game has the screen and the arrows
        controlsVisible = true
        hideTimer.restart()
    }

    // Live TV stays live: every stop to load, or a pause, would leave it
    // further behind the broadcast for good. When it has fallen a few
    // seconds behind, the channel is opened again at the live point.
    property real liveBehind: 0
    property real liveMark: 0
    function liveCatchUp() {
        if (!isLive || !channel) return
        load(channel.url, channel.headers)
    }
    Timer {
        interval: 1000; repeat: true
        running: page.isLive && page.started
        onTriggered: {
            if (mpv.buffering || mpv.paused) page.liveBehind += 1
            // Long stalls (over 8 s in all) or a pause: back to live once playing.
            // (at most once a minute, so a weak connection doesn't keep reopening it)
            if (page.liveBehind >= 8 && !mpv.paused && !mpv.buffering && Date.now() - page.liveMark > 60000) {
                page.liveMark = Date.now()
                page.liveCatchUp()
            }
        }
    }
    Connections {
        target: mpv
        // Unpausing live TV goes back to what is on now, like a TV.
        function onPausedChanged() { if (page.isLive && page.started && !mpv.paused && page.liveBehind >= 2) page.liveCatchUp() }
    }

    function switchChannel(delta) {
        if (!isLive) return
        channelIndex = (channelIndex + delta + channels.length) % channels.length
        load(channel.url, channel.headers)
        channelBanner.restart()
    }

    function fmt(t) {
        if (!(t > 0)) return "0:00"
        t = Math.floor(t)
        var h = Math.floor(t / 3600), m = Math.floor(t / 60) % 60, s = t % 60
        return (h > 0 ? h + ":" + (m < 10 ? "0" : "") : "") + m + ":" + (s < 10 ? "0" : "") + s
    }

    function changeVolume(d) {
        volume = Math.max(0, Math.min(130, volume + d))
        mpv.setProp("volume", volume)
        volumeOsd.show()
    }

    // ------------------------------------------------------------ the picture
    // For this film, and for the episodes that come after it.
    property string fit: "fit"
    property real speed: 1
    function setSpeed(v) { speed = v; mpv.setSpeed(v) }
    function speedLabel(v) { return String(v).replace(".", I18n.s.decimal) + "×" }
    // Android TV: the screen at the film's own rate, if it is to be so.
    function matchRate() {
        if (Settings.values.matchRate !== true || !System.filmLayer || isTrailer) return
        mpv.ask("container-fps", function(v) { if (!page.leaving) System.matchRate(v > 10 && v < 121 ? v : 0) })
    }
    // What is playing, for who wants to know: the picture, the sound, where
    // it comes from and who decodes it.
    property var told: ({})
    function askFacts() {
        var names = ["video-params/w", "video-params/h", "video-params/gamma", "container-fps", "video-bitrate"]
        var got = {}, left = names.length
        names.forEach(function(n) {
            mpv.ask(n, function(v) { got[n] = v; if (--left === 0) page.told = got })
        })
    }
    function codecName(c) {
        c = String(c || "")
        var known = { h264: "H.264", hevc: "HEVC", av1: "AV1", vp9: "VP9", vp8: "VP8", mpeg2video: "MPEG-2", mpeg4: "MPEG-4",
                      aac: "AAC", ac3: "Dolby Digital", eac3: "Dolby Digital+", truehd: "Dolby TrueHD", dts: "DTS", mp3: "MP3",
                      flac: "FLAC", opus: "Opus", vorbis: "Vorbis", mp2: "MP2" }
        return known[c] || c.toUpperCase()
    }
    readonly property var videoFacts: {
        function num(v, d) { return Number(v).toFixed(d).replace(/\.?0+$/, "").replace(".", I18n.s.decimal) }
        function on(type) { return tracks.filter(function(t) { return t.type === type && t.selected })[0] || {} }
        var v = on("video"), a = on("audio"), t = told, out = []
        var w = t["video-params/w"] || v["demux-w"], h = t["video-params/h"] || v["demux-h"], g = t["video-params/gamma"]
        var fps = t["container-fps"] || v["demux-fps"], rate = t["video-bitrate"]
        var picture = [w > 0 ? w + "×" + h : "", codecName(v.codec),
                       v["dolby-vision-profile"] ? "Dolby Vision" : g === "pq" ? "HDR" : g === "hlg" ? "HLG" : "",
                       fps > 0 ? num(fps, 2) + " fps" : "", rate > 0 ? num(rate / 1e6, 1) + " Mbps" : ""]
        var many = a["demux-channel-count"]
        var sound = [codecName(a.codec), many === 6 ? "5.1" : many === 8 ? "7.1" : many === 2 ? "Stereo" : many === 1 ? "Mono" : many ? many + "ch" : "",
                     a.lang ? String(a.lang).toUpperCase() : ""]
        function line(name, parts) {
            var s = parts.filter(function(x) { return x }).join("  ·  ")
            if (s) out.push({ name: name, text: s })
        }
        line(I18n.s.picture, picture)
        line(I18n.s.audio, sound)
        if (!isLive) line(I18n.s.source, [current ? current.addonName : chosen ? chosen.addonName : "", current && current.q.res ? current.q.res : ""])
        if (v.codec) line(I18n.s.decodedBy, [mpv.hwdecCurrent && mpv.hwdecCurrent !== "no" ? I18n.s.decodedChip : I18n.s.decodedCpu])
        return out
    }

    // ------------------------------------------------------------ subtitle sync

    property real subDelay: 0
    property real subSpeed: 1

    function delayLabel() {
        var d = Math.round(subDelay * 10) / 10
        var s = (d > 0 ? "+" : d < 0 ? "−" : "") + Math.abs(d).toFixed(1).replace(".", ",") + " s"
        if (Math.abs(subSpeed - 1) > 0.0001) s += " · " + (subSpeed > 1 ? "+" : "−") + (Math.abs(subSpeed - 1) * 100).toFixed(1).replace(".", ",") + "%"
        return s
    }
    function nudgeSub(step) {
        communityApplied = false; shareDone = false
        subDelay = Math.round((subDelay + step) * 100) / 100
        mpv.setProp("sub-delay", subDelay)
        subsChanged()
        voteLater(120)
    }
    function subSize(step) {
        var v = Math.round(((Settings.values.subScale || 1) + step) * 10) / 10
        v = Math.max(0.5, Math.min(2.5, v))
        Settings.set("subScale", v)
        placeSubs()
    }
    function resetSub() {
        subDelay = 0; subSpeed = 1
        mpv.setProp("sub-delay", 0)
        mpv.setProp("sub-speed", 1)
        communityApplied = false; shareDone = false
        subsChanged()
        // Back to 0: also a vote ("this subtitle was right as it was").
        voteLater(120)
    }

    // ------------------------------------------------ community subtitle fixes
    // A fix (delay/speed) someone found for this subtitle on this exact
    // video file is shared with everyone: applied by itself when you pick
    // that subtitle, and yours can be shared the same way.
    readonly property string videoKey: {
        var u = String(url || "")
        var m = u.match(/^https?:\/\/(?:127\.0\.0\.1|localhost):\d+\/([0-9a-fA-F]{32,40})\/(\d+)/)
        if (m) return "bt:" + m[1].toLowerCase() + ":" + m[2]
        var f = ""
        try { f = decodeURIComponent(u.split("?")[0].split("/").pop() || "") } catch (e) { f = "" }
        return /\.(mkv|mp4|avi|m4v|webm)$/i.test(f) && f.length > 12 ? "file:" + f.toLowerCase() : ""
    }
    property var community: ({ count: 0, agree: 0 })
    // Applied by itself only when most agree; below that it is offered.
    readonly property int communityMinAgree: 60
    function communityText(r) {
        return I18n.s.subCommunityStats.arg(r.count).arg(r.agree)
    }

    // ------------------------------------------------ votes, by themselves
    // Your timing for this subtitle on this file counts as your vote once
    // you have watched with it a while (2 min; 5 min when you only kept
    // someone else's): no button. 0 counts too: "it was right already".
    // Votes go with the account, or this device's anonymous identity.
    property real votePlayed: 0
    property real voteNeeded: 0
    property string votedFor: ""         // what was sent, not to send it twice
    function voteLater(secs) {
        if (!videoKey || Settings.values.subCommunity === false || !Accounts.loginAvailable) return
        votePlayed = 0
        voteNeeded = secs
    }
    Timer {
        interval: 1000; repeat: true
        running: page.voteNeeded > 0 && !mpv.paused && !mpv.buffering && page.visible
        onTriggered: {
            page.votePlayed += 1
            if (page.votePlayed < page.voteNeeded) return
            page.voteNeeded = 0
            page.sendVote()
        }
    }
    function sendVote() {
        var t = currentSub(), su = subUrlOf(t)
        if (!su) return
        var key = videoKey + "|" + su + "|" + subDelay.toFixed(2) + "|" + subSpeed.toFixed(4)
        if (key === votedFor) return
        // Already my vote: nothing to send.
        if (community.mine && Math.abs(community.myDelay - subDelay) < 0.05 && Math.abs(community.mySpeed - subSpeed) < 0.0001) return
        votedFor = key
        Accounts.shareSubtitleFix(videoKey, su, subDelay, subSpeed, videoId || meta.id || "", (t && t.lang) || "", function(r) {
            if (r.ok) page.shareDone = true
            else page.votedFor = ""
        })
    }
    property bool communityApplied: false
    property bool shareDone: false
    property bool communityApply: false
    readonly property var subNow: tracks.filter(function(t) { return t.type === "sub" && t.selected })[0]
    function currentSub() { return subNow }
    // Subtitles from add-ons play from a downloaded copy: its address.
    property var subUrls: ({})
    property int subGen: 0
    function subUrlOf(t) {
        var f = t && t.external ? String(t["external-filename"] || "") : ""
        return subUrls[f] || f
    }
    readonly property bool canShareFix: !!videoKey && subUrlOf(subNow) !== "" && Accounts.loginAvailable
                                        && (Math.abs(subDelay) >= 0.05 || Math.abs(subSpeed - 1) > 0.0001) && !communityApplied
    // A different subtitle: its timing starts from zero (or the community's).
    function subPicked() {
        subDelay = 0; subSpeed = 1
        mpv.setProp("sub-delay", 0)
        mpv.setProp("sub-speed", 1)
        communityApply = true
        communityTimer.restart()
        subsChanged()
    }
    Timer { id: communityTimer; interval: 400; onTriggered: page.checkCommunity(page.communityApply) }
    function checkCommunity(apply) {
        community = { count: 0, agree: 0 }; communityApplied = false; shareDone = false; communityApply = false
        var su = subUrlOf(currentSub())
        if (!videoKey || !su || Settings.values.subCommunity === false) {
            if (apply && su) page.autoSyncSoon()
            return
        }
        Accounts.subtitleFixes(videoKey, su, function(r) {
            if (page.subUrlOf(page.currentSub()) !== su) return
            page.community = r
            if (!apply) return
            // My own vote from before wins (another box of mine, say).
            if (r.mine) {
                if (Math.abs(r.myDelay) >= 0.05 || Math.abs(r.mySpeed - 1) > 0.0001) page.useTiming(r.myDelay, r.mySpeed)
                return
            }
            var differs = Math.abs(r.delay) >= 0.05 || Math.abs(r.speed - 1) > 0.0001
            if (r.count > 0 && r.agree >= page.communityMinAgree) {
                if (differs) page.useCommunity()
                return
            }
            // Nobody (sure) yet: Jimmy listens and fixes it himself.
            page.autoSyncSoon()
        })
    }
    function useTiming(d, sp) {
        subDelay = d; subSpeed = sp
        mpv.setProp("sub-speed", sp)
        mpv.setProp("sub-delay", d)
        subsChanged()
    }
    function useCommunity() {
        subDelay = community.delay; subSpeed = community.speed
        mpv.setProp("sub-speed", subSpeed)
        mpv.setProp("sub-delay", subDelay)
        communityApplied = true
        subsChanged()
        Theme.nav.toast(I18n.s.subCommunityApplied2.arg(delayLabel()).arg(communityText(community)))
        // Watched with it a while without changing it: it was right.
        voteLater(300)
    }
    function shareFix() {
        var t = currentSub()
        Accounts.shareSubtitleFix(videoKey, subUrlOf(t), subDelay, subSpeed, videoId || meta.id || "", (t && t.lang) || "", function(r) {
            if (r.ok) {
                page.shareDone = true
                page.community = { count: 0 }
                Theme.nav.toast(I18n.s.subShared)
            } else Theme.nav.toast(r.error === "signin" ? I18n.s.subShareSignIn : I18n.s.subShareFailed)
        })
    }
    property string menuMode: "subs"     // which panel: "audio", "subs", "quality", "picture" or "sleep"
    // The button the menu was opened from: the focus goes back there, so
    // ←/→/↓ keep working (and OK opens the menu again).
    property Item menuFrom: null
    function openMenu(mode) {
        menuFrom = mode === "audio" ? audioBtn : mode === "quality" ? qualityBtn : mode === "sleep" ? sleepBtn
                 : mode === "picture" ? pictureBtn : subsBtn
        menuMode = mode
        syncMsg = ""
        menuOpen = true
        menuMade = true
        showControls()
        menuBox.item.take()
    }
    function closeMenu() {
        menuOpen = false
        showControls()
        var b = menuFrom && menuFrom.visible ? menuFrom : playPauseBtn
        b.forceActiveFocus()
    }

    property string syncMsg: ""
    property real syncElapsed: 0
    property double syncStart: 0
    Timer {
        interval: 200; repeat: true
        running: SubSync.running
        onTriggered: page.syncElapsed = (Date.now() - page.syncStart) / 1000
    }
    // "Acertar": the menu closes and the film plays with a small −/+ panel
    // at the top. ←/→ move the subtitle 0,1 s, ↑/↓ 1 s; OK keeps it,
    // Back puts it back as it was.
    property bool manualSync: false
    property real manualFrom: 0
    function startManualSync() {
        if (!subNow) return
        manualFrom = subDelay
        menuOpen = false
        controlsVisible = false
        manualSync = true
        mpv.setProp("pause", false)
        toVideo()
    }
    function endManualSync(keep) {
        manualSync = false
        if (!keep) {
            if (subDelay !== manualFrom) nudgeSub(manualFrom - subDelay)
            return
        }
        flushSubs()
        voteLater(120)
        Theme.nav.toast(I18n.s.subSyncSaved.arg(delayLabel()))
    }
    // Automatic: a few seconds after a subtitle is picked, when nobody fixed
    // it yet. Quiet: only says something when it changes the timing.
    property bool syncQuiet: false
    Timer { id: autoSyncTimer; interval: 8000; onTriggered: page.autoSyncNow() }
    function autoSyncSoon() {
        if (Settings.values.subAutoSync === false || isLive || isTrailer) return
        autoSyncTries = 0
        autoSyncTimer.restart()
    }
    function autoSyncNow() {
        var t = subNow
        if (!page.visible || SubSync.running || !t || !t.external || !t["external-filename"]) return
        // Someone (you) already moved it: leave it.
        if (Math.abs(subDelay) >= 0.05 || Math.abs(subSpeed - 1) > 0.0001) return
        // It hears a minute and a half of the film, fetched besides what is
        // playing: only when the film has plenty in store, and not of the
        // heaviest ones (from the menu it is always done).
        if (gameOn || !ready || mpv.buffering || (current && current.q.need > 25)) { autoSyncLater(); return }
        if (mpv.cachedUntil < Math.min(mpv.duration - 5, mpv.position + (Settings.values.cacheSecs || 30) * 0.6)) { autoSyncLater(); return }
        syncQuiet = true
        listenTo(t)
    }
    property int autoSyncTries: 0
    function autoSyncLater() { if (++autoSyncTries < 12) autoSyncTimer.restart() }
    function listenTo(t) {
        syncStart = Date.now(); syncElapsed = 0
        mpv.ask("path", (path) => SubSync.start(String(path || page.url), t["external-filename"], mpv.position, page.headers || []))
    }
    function autoSync() {
        syncQuiet = false
        if (SubSync.running) { SubSync.cancel(); return }
        var t = subNow
        if (!t) return
        syncMsg = ""
        if (!t.external || !t["external-filename"]) { syncMsg = I18n.s.subSyncEmbedded; return }
        listenTo(t)
    }
    Connections {
        target: SubSync
        function onFinished(ok, delay, speed, message) {
            if (!page.visible) return
            if (page.syncQuiet) {
                page.syncQuiet = false
                // Quiet: only a sure answer that changes something.
                if (!ok || (Math.abs(delay) < 0.1 && Math.abs(speed - 1) < 0.0001)) return
                page.useTiming(delay, speed)
                Theme.nav.toast(I18n.s.subSyncAutoDone.arg(page.delayLabel()))
                page.voteLater(180)
                return
            }
            if (!ok) {
                // Not sure: say so and leave it to −1 s / +1 s.
                var why = { noSub: I18n.s.subSyncNoSub, noFfmpeg: I18n.s.subSyncNoFfmpeg }
                page.syncMsg = why[message] || I18n.s.subSyncFailed
                if (page.menuOpen && menuBox.item) menuBox.item.toManualSync()
                return
            }
            page.communityApplied = false; page.shareDone = false
            page.subDelay = delay; page.subSpeed = speed
            mpv.setProp("sub-speed", speed)
            mpv.setProp("sub-delay", delay)
            page.subsChanged()
            page.voteLater(120)
            // Got it: straight back to the film.
            page.closeMenu()
            page.controlsVisible = false
            Theme.nav.toast(I18n.s.subSyncDone.arg(page.delayLabel()))
        }
    }

    // Subtitles from add-ons (OpenSubtitles etc.) in the preferred languages.
    // ------------------------------------------------ the subtitle you chose
    // Saved per film/episode in the library (so it follows the account to
    // other devices): which subtitle and its delay/speed. Only saved once
    // you change something; restored when the video opens again.
    readonly property string subKey: videoId || (meta.id || "")
    property bool subsTouched: false
    function subsChanged() { if (!isLive && !isTrailer) { subsTouched = true; subSaveTimer.restart() } }
    Timer { id: subSaveTimer; interval: 1500; onTriggered: page.rememberSubs() }

    // Save now a change still waiting for the timer (closing the video).
    function flushSubs() { if (subSaveTimer.running) { subSaveTimer.stop(); rememberSubs() } }
    function rememberSubs() {
        if (isLive || isTrailer || !subKey || !started || !tracks.length) return
        var all = tracks.filter(function(t) { return t.type === "sub" })
        var t = all.filter(function(t) { return t.selected })[0]
        var sub
        if (!t) sub = { kind: "none" }
        else if (t.external && t["external-filename"]) sub = { kind: "ext", url: subUrlOf(t), lang: t.lang || "", title: t.title || "" }
        else sub = { kind: "emb", lang: t.lang || "", title: t.title || "",
                     index: all.filter(function(x) { return !x.external }).indexOf(t) }
        Library.saveSubtitle(subKey, { sub: sub, delay: subDelay, speed: subSpeed })
    }

    // What was saved for this video, or null.
    function savedSubs() {
        var s = (isLive || isTrailer || !subKey) ? null : Library.subtitleFor(subKey)
        return s && s.sub ? s : null
    }
    function applySavedTiming(s) {
        subDelay = Number(s.delay) || 0
        subSpeed = Number(s.speed) || 1
        mpv.setProp("sub-speed", subSpeed)
        mpv.setProp("sub-delay", subDelay)
    }
    // A subtitle inside the video (or none): pick it again.
    function restoreEmbedded(s) {
        if (s.sub.kind === "none") { mpv.setTrack("sid", "no"); applySavedTiming(s); return true }
        if (s.sub.kind !== "emb") return false
        var emb = tracks.filter(function(t) { return t.type === "sub" && !t.external })
        var t = emb.filter(function(t) { return (t.lang || "") === s.sub.lang && (t.title || "") === s.sub.title })[0]
                || emb[s.sub.index]
        if (!t) return false
        mpv.setTrack("sid", t.id)
        applySavedTiming(s)
        return true
    }

    function loadAddonSubtitles() {
        if (subtitlesLoaded || isLive || isTrailer) return
        subtitlesLoaded = true
        var saved = savedSubs()
        if (!meta.type) { if (saved) restoreEmbedded(saved); return }
        mpv.ask("filename", (name) => mpv.ask("file-size", (size) => findAddonSubtitles(saved, String(name || ""), Number(size) || 0)))
    }
    function findAddonSubtitles(saved, fileName, fileSize) {
        Addons.loadSubtitlesFor(meta.type, videoId, fileName, fileSize, function(subs) {
            function langs(v) { return String(v || "").split(",").map(function(s) { return s.trim() }).filter(function(s) { return s && s !== "none" }) }
            var main = langs(Settings.values.subLang)
            // The secondary language is only for when the main one has none.
            var second = langs(Settings.values.subLang2).filter(function(l) { return main.indexOf(l) < 0 })
            var prefs = main.concat(second)
            var picked = [], count = {}
            for (var p = 0; p < prefs.length; ++p) {
                var isSecond = p >= main.length
                for (var i = 0; i < subs.length; ++i) {
                    var l = subs[i].lang
                    if (l === prefs[p] && (count[l] || 0) < (isSecond ? 2 : 5)) {
                        picked.push(subs[i]); count[l] = (count[l] || 0) + 1
                    }
                }
            }

            // By themselves only when the film speaks another language?
            var auto = Settings.values.autoSubs
            if (auto && Settings.values.subForeign === true) {
                var speaks = tracks.filter(function(t) { return t.type === "audio" && t.selected })[0]
                var tongue = String(speaks && speaks.lang || "").toLowerCase()
                auto = !tongue || (main.indexOf(tongue) < 0 && main.indexOf(tongue.split("-")[0]) < 0)
            }

            // Keep a subtitle already in the video only if its language is
            // as good as the best add-on one (e.g. PT-PT beats PT-BR).
            function rank(l) { var r = prefs.indexOf(String(l || "")); return r < 0 ? 99 : r }
            var best = picked.length ? rank(picked[0].lang) : 99
            var keepEmbedded = tracks.some(function(t) { return t.type === "sub" && t.selected && rank(t.lang) <= best })
            var names = { por: "Português (PT)", pt: "Português (PT)", pob: "Português (BR)", pb: "Português (BR)",
                          eng: "English", spa: "Español", fre: "Français" }
            // The subtitle chosen last time wins over the automatic pick.
            var savedExt = null
            if (saved && saved.sub.kind === "ext") {
                savedExt = subs.filter(function(x) { return x.url === saved.sub.url })[0] || null
                if (savedExt && picked.indexOf(savedExt) < 0) picked.push(savedExt)
            }
            var restored = !savedExt && saved ? page.restoreEmbedded(saved) : false
            // Each file is downloaded by the app first and mpv gets it from
            // the disk (the address stays what is remembered and voted on).
            // The one to show goes in as soon as it is here; the others
            // follow, in order, once they all are.
            var gen = page.subGen, left = picked.length, done = []
            function add(k) {
                var it = picked[k]
                if (!it || done[k] === undefined) return
                var sel = savedExt ? it === savedExt : (k === 0 && !keepEmbedded && !restored && auto)
                var file = done[k] || it.url
                if (done[k]) page.subUrls[file] = it.url
                mpv.command(["sub-add", file, sel ? "select" : "auto",
                             (names[it.lang] || it.lang) + " · " + (k + 1), it.lang])
                if (sel) {
                    if (savedExt) page.applySavedTiming(saved)
                    // Your own fix wins; otherwise the community's is used.
                    page.communityApply = !savedExt
                    communityTimer.restart()
                }
                done[k] = undefined
                picked[k] = null
            }
            function isSel(k) {
                return savedExt ? picked[k] === savedExt : (k === 0 && !keepEmbedded && !restored && auto)
            }
            if (!picked.length) { page.communityApply = !savedExt; communityTimer.restart(); return }
            var selIdx = -1
            for (var q = 0; q < picked.length; ++q) if (isSel(q)) selIdx = q
            if (selIdx < 0) { page.communityApply = true; communityTimer.restart() }
            picked.forEach(function(it, k) {
                Addons.fetchSubtitle(it.url, function(file) {
                    if (gen !== page.subGen) return
                    done[k] = file || ""
                    if (k === selIdx) add(k)
                    if (--left === 0)
                        for (var j = 0; j < picked.length; ++j) add(j)
                })
            })
        })
    }

    // ------------------------------------------------------------ video

    // (On an Android TV the film is on a layer under the app: nothing here
    // may cover it, nor the window's own colour. See Main.qml.)
    readonly property bool seeThrough: mpv.layered
    Rectangle { anchors.fill: parent; color: "black"; visible: !mpv.layered }

    MpvObject {
        id: mpv
        anchors.fill: parent
        ownLayer: Settings.values.filmPlace !== "app"
        fit: page.fit
        onFitChanged: page.placeSubs()
        onShapeChanged: page.placeSubs()
        onStuck: page.renew()
        onFileLoaded: {
            var fresh = !page.started
            page.started = true
            if (fresh) ask("duration", (v) => {
                if (!page.started || page.leaving) return
                if (page.auto && page.isClip(v)) { page.started = false; page.playbackFailed("", true); return }
                page.sourceStarted()
            })
            page.holdAway()
            page.matchRate()
            page.retried = false
            ask("volume", (v) => page.volume = Number(v) || 100)
            page.loadAddonSubtitles()
            page.loadIntro()
        }
        onEndOfFile: (at, length) => {
            if (page.isLive || page.leaving) return
            if (page.cutShort(at, length)) return
            // (It was not the film: nothing was seen.)
            if (page.isClip(length)) { mpv.stop(); Theme.nav.goBack(); return }
            if (page.askStill) return
            if (page.nextEpisode && !page.upNextDismissed && page.autoNext) { page.autoNextEpisode(); return }
            if (page.sleepMode === -1) page.sleepMode = 0
            // Played to the end: counts as watched (✓ on the poster).
            if (!page.isTrailer && page.meta.id && mpv.duration > 0)
                Library.saveProgress(page.meta, page.videoId, page.videoTitle, mpv.duration, mpv.duration)
            page.flushSubs()
            mpv.stop()
            Theme.nav.goBack()
        }
        onPlaybackError: (message) => page.playbackFailed(message)
    }
    // clip: it opened, but is no film (see isClip): no use opening it again.
    function playbackFailed(message, clip) {
        if (leaving) return
        // In the middle of the film: the same one again, from there (the
        // network failed for a moment), before looking for another.
        if (auto && started && mpv.duration > 0 && cutShort(mpv.position, mpv.duration)) return
        if (tryNext()) return
        if (clip) { giveUp(); return }
        // A link that would not open at all (a network hiccup), and there
        // is no other: once more after a moment, from the same place,
        // before giving up.
        if (!started && !retried) {
            retried = true
            sourceSince = Date.now()
            keepPlace()
            retryTimer.restart()
            return
        }
        if (!started && chosen) SourceStats.failed(chosen.addonName, chosen.key || "")
        if (auto && !started) { giveUp(); return }
        errorText = I18n.s.playbackError + (message ? " (" + message + ")" : "")
        showControls()
    }

    // The layer holds only the picture: the subtitles are drawn here.
    FilmSubtitle {
        visible: page.ready && !page.gameHold
        text: mpv.subText
        screen: page.height * page.subFit
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom
                  margins: parent.width * 0.03; bottomMargin: page.subMargin / 720 * parent.height }
    }

    // Over long before its end: the server hung up (a film left paused a
    // long time, a link that expired). It was not seen to the end, and must
    // not begin again: the same link once more from there, then another.
    property real cutAt: -1
    function cutShort(at, length) {
        if (isTrailer || !(length > 0) || length - at < Math.max(60, length * 0.03)) return false
        var again = cutAt >= 0 && Math.abs(at - cutAt) < 20
        cutAt = at
        if (again && at > length * 0.85) return false       // (it does end there)
        if (meta.id && at > 5) Library.saveProgress(meta, videoId, videoTitle, at, length)
        resumeAt = at > 5 ? at : -1
        if (!again) {
            sourceSince = Date.now()
            load(url, headers)
        } else if (!tryNext()) {
            errorText = I18n.s.playbackError
            showControls()
        }
        return true
    }

    // The player itself stopped answering: another one in its place, from
    // where the film was. (Its next try is a different way to show it.)
    property int renewed: 0
    function renew() {
        if (leaving) return
        if (renewed >= 3) { errorText = I18n.s.playbackError; showControls(); return }
        leaving = true
        keepPlace()
        var at = resumeAt
        Theme.nav.replacePlayer({ auto: auto, meta: meta, videoId: videoId, videoTitle: videoTitle, title: title, subtitle: subtitle,
                                  cast: cast, quality: quality, volume: volume, sleepMode: sleepMode, sleepAt: sleepAt,
                                  fit: fit, speed: speed, autoCount: autoCount,
                                  url: auto ? "" : url, headers: headers, torrent: !auto && torrent, chosen: chosen, isTrailer: isTrailer,
                                  trailerSubs: trailerSubs, channels: channels, channelIndex: channelIndex,
                                  resumeAt: at, renewed: renewed + 1, following: true })
    }

    Timer {
        interval: 10000
        repeat: true
        running: !page.isLive && !page.isTrailer && page.started
        onTriggered: page.saveProgress()
    }
    property bool retried: false
    Timer {
        id: retryTimer
        interval: 2000
        onTriggered: page.load(page.isLive ? page.channel.url : page.url, page.isLive ? page.channel.headers : page.headers)
    }
    Timer {
        id: hideTimer
        interval: page.touch ? 2500 : 4000
        onTriggered: if (!mpv.paused && !page.menuOpen && page.errorText === "") {
            page.controlsVisible = false
            // Hidden buttons keep no focus: the arrows go back to seeking.
            if (page.onButtons) page.toVideo()
        }
    }
    // Going from button to button is using the bar: it does not hide yet.
    // (Those arrows never reach the page, the buttons take them.)
    readonly property Item onItem: Window.activeFocusItem
    readonly property bool onButtons: !!onItem && onItem.parent === buttonsRow
    onOnItemChanged: if (onButtons && hideTimer.running) hideTimer.restart()

    // ------------------------------------------------------------ mouse

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: page.controlsVisible ? Qt.ArrowCursor : Qt.BlankCursor
        // (A finger moving on a touch screen is no reason to show them.)
        onPositionChanged: if (!page.touch) page.showControls()
        // Touch: a tap shows the controls, the next hides them all at once
        // (nothing on the film); pausing is the ▶ button.
        // Two quick taps on the left or right side go back or forward 10 s
        // (and each tap after that, 10 s more), as in other players.
        property real tapX: 0
        property bool seeking: false
        function side(x) { return x < width * 0.35 ? -1 : x > width * 0.65 ? 1 : 0 }
        function singleTap() {
            if (!page.controlsVisible) { page.showControls(); return }
            page.hideControls()
        }
        onClicked: (m) => {
            page.autoCount = 0
            if (page.askStill) { page.goNextEpisode(); return }
            // A menu open (subtitles, audio, quality...): a tap anywhere
            // else just closes it.
            if (page.menuOpen) { page.closeMenu(); return }
            var touch = page.touch
            if (!touch) { page.toVideo(); mpv.togglePause(); page.showControls(); return }
            var sd = side(m.x)
            if (sd !== 0 && !page.isLive && (tapWait.running || seeking) && side(tapX) === sd) {
                tapWait.stop()
                seeking = true
                seekWindow.restart()
                mpv.seekRelative(sd * (Settings.values.seekStep || 10))
                tapSeek.show(sd)
                return
            }
            tapX = m.x
            if (sd === 0 || page.isLive) singleTap()
            else tapWait.restart()
        }
        Timer { id: tapWait; interval: 280; onTriggered: parent.singleTap() }
        Timer { id: seekWindow; interval: 700; onTriggered: parent.seeking = false }
        onDoubleClicked: if (Qt.platform.os !== "android") Theme.nav.visibility = Theme.nav.visibility === 5 ? 2 : 5
        onWheel: (wheel) => page.changeVolume(wheel.angleDelta.y > 0 ? 5 : -5)
    }

    // "10 s" on the side tapped twice (touch).
    Item {
        id: tapSeek
        anchors.fill: parent
        property int dir: 0
        property int total: 0
        function show(d) {
            total = d === dir && fade.running ? total + (Settings.values.seekStep || 10) : (Settings.values.seekStep || 10)
            dir = d
            opacity = 1
            fade.restart()
        }
        opacity: 0
        visible: opacity > 0
        Timer { id: fade; interval: 800; onTriggered: tapSeek.opacity = 0 }
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        Rectangle {
            width: parent.width * 0.35; height: parent.height
            x: tapSeek.dir < 0 ? 0 : parent.width - width
            color: "#30ffffff"
            radius: height / 2
            Text {
                textFormat: Text.PlainText
                anchors.centerIn: parent
                text: tapSeek.dir < 0 ? "«  " + tapSeek.total + " s" : tapSeek.total + " s  »"
                color: "white"; font.pixelSize: Theme.fontLarge; font.bold: true
                style: Text.Outline; styleColor: "#80000000"
            }
        }
    }

    // ------------------------------------------------------------ overlay

    Item {
        id: overlay
        anchors.fill: parent
        opacity: page.controlsVisible ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }

        Rectangle {
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: page.cp(200)
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#cc000000" }
                GradientStop { position: 1.0; color: "#00000000" }
            }
        }
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: page.cp(page.showEpisodes ? 620 : 300)
            Behavior on height { NumberAnimation { duration: Theme.normal } }
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#00000000" }
                GradientStop { position: 0.45; color: page.showEpisodes ? "#b0000000" : "#60000000" }
                GradientStop { position: 1.0; color: "#f0000000" }
            }
        }

        Row {
            anchors { left: parent.left; top: parent.top; margins: page.cp(50) }
            spacing: page.cp(24)
            Image {
                visible: page.isLive && status === Image.Ready
                source: page.isLive ? (page.channel.logo || "") : ""
                height: page.cp(80); width: page.cp(140)
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                sourceSize.height: page.cp(80)
            }
            Column {
                spacing: page.cp(6)
                Text {
                    textFormat: Text.PlainText
                    text: page.isLive ? page.channel.name : page.title
                    color: "white"
                    font.pixelSize: page.fLarge
                    font.bold: true
                }
                Text {
                    textFormat: Text.PlainText
                    visible: text !== ""
                    text: page.isLive ? I18n.s.live : page.subtitle
                    color: page.isLive ? Theme.danger : Theme.accent2
                    font.pixelSize: page.fNormal
                    font.bold: page.isLive
                }
            }
        }
        Text {
            textFormat: Text.PlainText
            id: clock
            anchors { right: parent.right; top: parent.top; margins: page.cp(50) }
            color: "white"
            font.pixelSize: page.fLarge
            Timer {
                interval: 15000; repeat: true; triggeredOnStart: true
                running: overlay.visible
                onTriggered: { clock.now = Date.now(); clock.text = Qt.formatTime(new Date(), "hh:mm") }
            }
            property double now: 0
        }
        // When it will be over, from where it is and at this speed.
        Text {
            textFormat: Text.PlainText
            visible: !page.isLive && !page.isTrailer && page.started && mpv.duration > 60
            anchors { right: clock.right; top: clock.bottom; topMargin: page.cp(2) }
            text: visible && clock.now > 0
                  ? I18n.s.endsAt.arg(Qt.formatTime(new Date(clock.now + Math.max(0, mpv.duration - seekArea.at) * 1000 / page.speed), "hh:mm")) : ""
            color: "#c8c8d6"
            font.pixelSize: page.fSmall
        }

        // Live: what is on now and next.
        Column {
            visible: page.isLive
            anchors { left: parent.left; right: parent.right; bottom: buttonsRow.top; margins: page.cp(50); bottomMargin: page.cp(30) }
            spacing: page.cp(10)
            property var nn: page.isLive && Iptv.epgLoaded ? Iptv.nowNext(page.channel.epgKey) : ({})
            Text {
                textFormat: Text.PlainText
                visible: !!parent.nn.now
                text: parent.nn.now ? I18n.s.now + ":  " + parent.nn.now.title : ""
                color: "white"; font.pixelSize: page.fNormal; font.bold: true
            }
            Rectangle {
                visible: !!parent.nn.now
                width: parent.width; height: page.cp(6); radius: height / 2; color: "#40ffffff"
                Rectangle { width: parent.width * (parent.parent.nn.now ? parent.parent.nn.now.progress : 0); height: parent.height; radius: height / 2; color: Theme.accent }
            }
            Text {
                textFormat: Text.PlainText
                visible: !!parent.nn.next
                text: parent.nn.next ? I18n.s.next + " (" + Qt.formatTime(parent.nn.next.start, "hh:mm") + "):  " + parent.nn.next.title : ""
                color: Theme.dim; font.pixelSize: page.fSmall
            }
        }

        // VOD: seek bar.
        Item {
            id: seekArea
            visible: !page.isLive
            anchors { left: parent.left; right: parent.right; bottom: buttonsRow.top; margins: page.cp(50); bottomMargin: page.cp(30) }
            height: page.cp(40)
            // Only while it can be seen: what moves in here, even hidden,
            // has the whole screen drawn again between the film's pictures.
            readonly property double at: overlay.visible ? mpv.position : 0
            readonly property double loadedTo: overlay.visible ? Math.max(mpv.position, mpv.cachedUntil) : 0
            Text {
                textFormat: Text.PlainText
                id: posText
                anchors { left: parent.left; verticalCenter: bar.verticalCenter }
                text: page.fmt(seekArea.at)
                color: "white"; font.pixelSize: page.fSmall
            }
            Text {
                textFormat: Text.PlainText
                id: durText
                anchors { right: parent.right; verticalCenter: bar.verticalCenter }
                text: page.fmt(mpv.duration)
                color: "white"; font.pixelSize: page.fSmall
            }
            Rectangle {
                id: bar
                anchors { left: posText.right; right: durText.left; margins: page.cp(24); verticalCenter: parent.verticalCenter }
                // Selected (← / → move the film): thicker, with a dot on the
                // position, so it is clear the arrows are on it.
                height: page.barFocused ? page.cp(18) : barMouse.containsMouse ? page.cp(12) : page.cp(6)
                Behavior on height { NumberAnimation { duration: Theme.fast } }
                radius: height / 2
                color: page.barFocused ? "#60ffffff" : "#40ffffff"
                // Already loaded: a lighter band ahead of the position.
                Rectangle {
                    width: mpv.duration > 0 ? parent.width * Math.min(1, seekArea.loadedTo / mpv.duration) : 0
                    height: parent.height; radius: height / 2
                    color: "#a0c4b5fd"
                }
                Rectangle {
                    id: playedPart
                    width: mpv.duration > 0 ? parent.width * Math.min(1, seekArea.at / mpv.duration) : 0
                    height: parent.height; radius: height / 2
                    color: Theme.accent
                }
                Rectangle {
                    visible: page.barFocused
                    x: playedPart.width - width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    width: page.cp(30); height: width; radius: width / 2
                    color: "white"
                }
                MouseArea {
                    id: barMouse
                    anchors.fill: parent
                    anchors.margins: -page.cp(14)
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: (m) => { if (mpv.duration > 0) mpv.seekAbsolute(mpv.duration * Math.max(0, Math.min(1, (m.x - page.cp(14)) / bar.width))) }
                }
            }
        }

        Row {
            id: buttonsRow
            anchors { left: parent.left; bottom: episodesStrip.visible ? episodesStrip.top : parent.bottom; margins: page.cp(50); bottomMargin: page.cp(episodesStrip.visible ? 30 : 50) }
            spacing: page.cp(16)
            // Play / pause drawn as shapes, so it sits right in the middle.
            Rectangle {
                id: playPauseBtn
                width: page.cp(64); height: width; radius: width / 2
                activeFocusOnTab: true
                // Same look as the other buttons: no fill, a line under it when selected.
                color: "transparent"
                scale: activeFocus ? 1.12 : 1
                Rectangle {
                    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: -page.cp(2) }
                    height: page.cp(3); radius: height / 2
                    width: playPauseBtn.activeFocus ? page.cp(36) : 0
                    color: Theme.accent
                    Behavior on width { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
                }
                Behavior on scale { NumberAnimation { duration: Theme.fast } }
                readonly property color ink: activeFocus || ppMouse.containsMouse ? "white" : "#c8c8d6"
                Row {
                    visible: !mpv.paused
                    anchors.centerIn: parent
                    spacing: page.cp(7)
                    Rectangle { width: page.cp(7); height: page.cp(24); radius: page.cp(2); color: playPauseBtn.ink }
                    Rectangle { width: page.cp(7); height: page.cp(24); radius: page.cp(2); color: playPauseBtn.ink }
                }
                Ink {
                    id: playIcon
                    visible: mpv.paused
                    // A triangle looks centred when nudged right a little.
                    anchors { centerIn: parent; horizontalCenterOffset: page.cp(3) }
                    width: page.cp(22); height: page.cp(26)
                    shape: "M 0 0 L 1 .5 L 0 1 Z"; filled: true
                    color: playPauseBtn.ink
                }
                MouseArea { id: ppMouse; anchors.fill: parent; hoverEnabled: true; onClicked: { if (page.menuOpen) { page.closeMenu(); return } mpv.togglePause(); page.showControls() } }
                Keys.onReturnPressed: (event) => { if (!event.isAutoRepeat) mpv.togglePause(); page.showControls() }
                Keys.onEnterPressed: (event) => { if (!event.isAutoRepeat) mpv.togglePause(); page.showControls() }
                KeyNavigation.right: audioBtn
            }
            IconBtn {
                id: audioBtn
                anchors.verticalCenter: playPauseBtn.verticalCenter
                icon: "audio"
                text: I18n.s.audio
                onClicked: page.openMenu("audio")
                KeyNavigation.left: playPauseBtn
                KeyNavigation.right: subsBtn
            }
            IconBtn {
                id: subsBtn
                anchors.verticalCenter: playPauseBtn.verticalCenter
                icon: "subs"
                text: I18n.s.subtitles
                onClicked: page.openMenu("subs")
                KeyNavigation.left: audioBtn
                KeyNavigation.right: qualityBtn.visible ? qualityBtn : pictureBtn
            }
            IconBtn {
                id: qualityBtn
                visible: page.auto && page.candidates.length > 0
                anchors.verticalCenter: playPauseBtn.verticalCenter
                badge: page.current && page.current.q.res ? page.current.q.res : "HD"
                text: I18n.s.quality
                onClicked: page.openMenu("quality")
                KeyNavigation.left: subsBtn
                KeyNavigation.right: pictureBtn
            }
            // How the picture fills the screen, how fast it goes, and what it is.
            IconBtn {
                id: pictureBtn
                anchors.verticalCenter: playPauseBtn.verticalCenter
                icon: "picture"
                text: I18n.s.picture
                extra: page.speed !== 1 ? page.speedLabel(page.speed) : ""
                onClicked: page.openMenu("picture")
                KeyNavigation.left: qualityBtn.visible ? qualityBtn : subsBtn
                KeyNavigation.right: sleepBtn
            }
            IconBtn {
                id: sleepBtn
                anchors.verticalCenter: playPauseBtn.verticalCenter
                icon: "moon"
                text: I18n.s.sleepShort
                extra: page.sleepMode > 0 ? page.sleepLeft + " min" : page.sleepMode === -1 ? I18n.s.sleepEndShort : ""
                onClicked: page.openMenu("sleep")
                KeyNavigation.left: pictureBtn
                KeyNavigation.right: introBtn.visible ? introBtn : null
            }
            // This film, on a TV that has no JIMMY, from here on.
            IconBtn {
                id: tvBtn
                visible: page.touch && page.canSendToTv
                anchors.verticalCenter: playPauseBtn.verticalCenter
                icon: "tv"
                text: I18n.s.tvSendShort
                onClicked: page.sendToTv()
            }
            TvButton { unit: page.cu;
                id: introBtn
                visible: page.canMarkIntro
                anchors.verticalCenter: playPauseBtn.verticalCenter
                text: page.introMarkStart < 0 ? I18n.s.introMark : I18n.s.introMarkEnd
                selected: page.introMarkStart >= 0
                onClicked: page.markIntro()
                KeyNavigation.left: sleepBtn
            }
            Keys.onUpPressed: page.toVideo()
            // To the episodes; without them (nothing is under the buttons)
            // down also reaches Áudio and Legendas. (Not with KeyNavigation:
            // up would then come back to those, and not to the film.)
            Keys.onDownPressed: {
                if (episodesStrip.visible) epsList.forceActiveFocus()
                else if (playPauseBtn.activeFocus) audioBtn.forceActiveFocus()
                else if (audioBtn.activeFocus) subsBtn.forceActiveFocus()
                else if (subsBtn.activeFocus) (qualityBtn.visible ? qualityBtn : pictureBtn).forceActiveFocus()
            }
        }

        // Paused, in a series: the episodes along the bottom.
        Item {
            id: episodesStrip
            visible: page.showEpisodes
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: page.cp(50) }
            // The title, the picture, its number and two lines for the name,
            // whole, above the screen's edge.
            readonly property int cardWidth: page.cp(page.touch ? 230 : 300)
            readonly property int nameSize: page.cp(page.touch ? 16 : 18)
            height: visible ? epsTitle.height + page.cp(10) + Math.round(cardWidth * 9 / 16) + page.cp(8)
                              + Math.ceil(epLines.height) + page.cp(page.touch ? 18 : 26) : 0
            FontMetrics { id: epMetrics; font.pixelSize: episodesStrip.nameSize }
            Item { id: epLines; visible: false; height: epMetrics.lineSpacing * 3 }
            Text {
                textFormat: Text.PlainText
                id: epsTitle
                text: I18n.s.episodesTitle
                color: "white"
                font.pixelSize: page.touch ? page.fSmall : page.fNormal; font.bold: true
            }
            ListView {
                id: epsList
                anchors { top: epsTitle.bottom; topMargin: page.cp(10); left: parent.left; right: parent.right; bottom: parent.bottom }
                orientation: ListView.Horizontal
                spacing: page.cp(22)
                focus: true
                clip: false
                model: page.comingEpisodes
                keyNavigationEnabled: true
                highlightRangeMode: ListView.ApplyRange
                preferredHighlightBegin: page.cp(320)
                preferredHighlightEnd: width - page.cp(page.touch ? 300 : 400)
                highlightMoveDuration: Theme.normal
                // Opens on the episode playing now: the earlier ones to the left.
                onVisibleChanged: if (visible) { currentIndex = page.currentEpisodeIndex; positionViewAtIndex(currentIndex, ListView.Center) }
                onCountChanged: if (visible) { currentIndex = page.currentEpisodeIndex; positionViewAtIndex(currentIndex, ListView.Center) }
                delegate: Item {
                    required property var modelData
                    required property int index
                    readonly property bool lit: ListView.isCurrentItem && epsList.activeFocus
                    readonly property bool playing: modelData.id === page.videoId
                    width: episodesStrip.cardWidth; height: epsList.height
                    Rectangle {
                        id: epThumb
                        width: parent.width; height: width * 9 / 16
                        radius: page.cp(10)
                        color: Theme.panel2
                        border.color: parent.lit ? "white" : parent.playing ? Theme.accent : "transparent"
                        border.width: page.cp(3)
                        scale: parent.lit ? 1.05 : 1
                        Behavior on scale { NumberAnimation { duration: Theme.fast } }
                        clip: true
                        Image {
                            anchors.fill: parent; anchors.margins: parent.border.width
                            source: modelData.thumbnail || page.meta.background || ""
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            sourceSize.width: Theme.spoiler(page.meta.id, modelData.id) && !!modelData.thumbnail && modelData.id !== page.videoId ? 12 : 400
                        }
                    }
                    Text {
                        textFormat: Text.PlainText
                        id: epNumber
                        anchors { top: epThumb.bottom; topMargin: page.cp(8); left: parent.left; right: parent.right }
                        text: (parent.playing ? "▶ " : "") + page.episodeNumber(modelData)
                        color: parent.playing ? Theme.accent2 : "#9a9ab0"
                        font.pixelSize: episodesStrip.nameSize; font.bold: true
                    }
                    Text {
                        textFormat: Text.PlainText
                        anchors { top: epNumber.bottom; left: parent.left; right: parent.right }
                        text: page.episodeName(modelData)
                        color: parent.lit ? "white" : parent.playing ? Theme.accent2 : "#d8d8e4"
                        font.pixelSize: episodesStrip.nameSize
                        wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
                    }
                    MouseArea { anchors.fill: parent; onClicked: page.playEpisode(modelData) }
                }
                Keys.onUpPressed: playPauseBtn.forceActiveFocus()
                Keys.onReturnPressed: if (currentIndex >= 0) page.playEpisode(page.comingEpisodes[currentIndex])
                Keys.onEnterPressed: if (currentIndex >= 0) page.playEpisode(page.comingEpisodes[currentIndex])
            }
        }
    }

    // A control under the film: a drawn symbol (or a small badge such as
    // "1080p"), its name under it while it is selected. No box.
    component IconBtn: Item {
        id: ib
        property string icon: ""
        property string badge: ""
        property string text: ""
        property string extra: ""
        signal clicked()
        activeFocusOnTab: true
        width: Math.max(page.cp(64), sym.width + (extraText.visible ? extraText.implicitWidth + page.cp(10) : 0))
        height: page.cp(64)
        readonly property bool lit: activeFocus || ibMouse.containsMouse
        Item {
            id: sym
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            width: ib.badge ? badgeBox.width : page.cp(40); height: page.cp(40)
            scale: ib.activeFocus ? 1.15 : 1
            Behavior on scale { NumberAnimation { duration: Theme.fast } }
            LineIcon {
                visible: !ib.badge
                anchors.fill: parent
                name: ib.icon
                color: ib.lit ? "white" : "#c8c8d6"
                line: page.cp(3)
            }
            Rectangle {
                id: badgeBox
                visible: !!ib.badge
                anchors.verticalCenter: parent.verticalCenter
                width: badgeText.implicitWidth + page.cp(16); height: page.cp(32)
                radius: page.cp(6)
                color: "transparent"
                border.color: ib.lit ? "white" : "#c8c8d6"; border.width: page.cp(2)
                Text {
                    textFormat: Text.PlainText
                    id: badgeText
                    anchors.centerIn: parent
                    text: ib.badge
                    color: ib.lit ? "white" : "#c8c8d6"
                    font.pixelSize: page.cp(18); font.bold: true
                }
            }
        }
        Text {
            textFormat: Text.PlainText
            id: extraText
            visible: ib.extra !== ""
            anchors { left: sym.right; leftMargin: page.cp(10); verticalCenter: parent.verticalCenter }
            text: ib.extra
            color: Theme.accent2
            font.pixelSize: page.fSmall; font.bold: true
        }
        Text {
            textFormat: Text.PlainText
            anchors { top: parent.bottom; topMargin: page.cp(2); horizontalCenter: sym.horizontalCenter }
            text: ib.text
            color: "white"
            font.pixelSize: page.cp(16)
            opacity: ib.activeFocus ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.fast } }
        }
        Rectangle {
            anchors { horizontalCenter: sym.horizontalCenter; bottom: parent.bottom; bottomMargin: -page.cp(2) }
            height: page.cp(3); radius: height / 2
            width: ib.activeFocus ? page.cp(36) : 0
            color: Theme.accent
            Behavior on width { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
        }
        MouseArea { id: ibMouse; anchors.fill: parent; hoverEnabled: true; onClicked: { ib.forceActiveFocus(); ib.clicked() } }
        Keys.onReturnPressed: ib.clicked()
        Keys.onEnterPressed: ib.clicked()
    }

    // "Saltar intro": OK skips to its end. Plain text with a line under
    // it (no box), on a soft shade so it reads over the picture.
    Item {
        id: introCard
        anchors { right: parent.right; bottom: parent.bottom
                  bottomMargin: page.controlsVisible ? page.cp(250) : page.cp(190) }
        Behavior on anchors.bottomMargin { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
        width: introRow.implicitWidth + page.cp(200)
        height: page.cp(110)
        opacity: page.introShown ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "#00000000" }
                GradientStop { position: 1.0; color: "#b0000000" }
            }
        }
        Row {
            id: introRow
            anchors { right: parent.right; rightMargin: page.cp(60); verticalCenter: parent.verticalCenter }
            spacing: page.cp(18)
            Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.s.introSkipKeys
                color: Theme.dim; font.pixelSize: page.cp(17)
            }
            Text {
                textFormat: Text.PlainText
                id: introLabel
                text: "⏭  " + I18n.s.introSkip
                color: Theme.text; font.pixelSize: page.fNormal; font.bold: true
                style: Text.Raised; styleColor: "#80000000"
                Rectangle {
                    anchors { left: parent.left; right: parent.right; top: parent.bottom; topMargin: page.cp(4) }
                    height: page.cp(3); radius: height / 2
                    color: Theme.text
                }
            }
        }
    }

    // "A seguir": the next episode, with the time left before it starts.
    Rectangle {
        id: upNextCard
        anchors { right: parent.right; rightMargin: page.cp(60); bottom: parent.bottom
                  bottomMargin: page.controlsVisible ? page.cp(190) : page.cp(70) }
        Behavior on anchors.bottomMargin { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
        width: Math.min(parent.width - page.cp(24), page.cp(640))
        height: page.cp(150)
        radius: page.cp(18)
        color: "#e6101119"
        border.color: Qt.rgba(1, 1, 1, 0.08)
        opacity: page.upNextShown ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        clip: true

        Image {
            id: upNextThumb
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
            width: visible ? page.cp(240) : 0
            visible: status === Image.Ready
            source: page.nextEpisode ? (page.nextEpisode.thumbnail || page.meta.background || "") : ""
            fillMode: Image.PreserveAspectCrop
            sourceSize.width: page.nextEpisode && page.nextEpisode.thumbnail && Theme.spoiler(page.meta.id, page.nextEpisode.id) ? 12 : 480
            asynchronous: true
        }
        Column {
            anchors { left: upNextThumb.right; leftMargin: page.cp(22); right: parent.right; rightMargin: page.cp(22); verticalCenter: parent.verticalCenter }
            spacing: page.cp(6)
            Text {
                textFormat: Text.PlainText
                text: page.autoNext ? I18n.s.upNext.arg(page.upNextLeft) : I18n.s.upNextPlain
                color: Theme.accent2; font.pixelSize: page.fSmall; font.bold: true
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: page.nextEpisode ? page.episodeLabel(page.nextEpisode) : ""
                color: Theme.text; font.pixelSize: page.fNormal; font.bold: true
                elide: Text.ElideRight
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: page.autoNext ? I18n.s.upNextKeys : I18n.s.upNextPlainKeys
                color: Theme.dim; font.pixelSize: page.cp(17)
                elide: Text.ElideRight
            }
        }
        // The time left, as a line that empties.
        Rectangle {
            anchors { left: parent.left; bottom: parent.bottom }
            visible: page.autoNext
            height: page.cp(4)
            color: Theme.accent
            width: parent.width * page.upNextLeft / 15
            Behavior on width { NumberAnimation { duration: 1000 } }
        }
        MouseArea { anchors.fill: parent; onClicked: page.goNextEpisode() }
    }

    // Channel name when zapping, even with the controls hidden.
    Rectangle {
        id: banner
        visible: opacity > 0
        opacity: 0
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: page.cp(40) }
        width: bannerText.implicitWidth + page.cp(60); height: page.cp(80); radius: page.cp(16)
        color: "#cc161824"
        Text {
            textFormat: Text.PlainText
            id: bannerText
            anchors.centerIn: parent
            text: page.isLive ? (page.channelIndex + 1) + "  ·  " + page.channel.name : ""
            color: "white"; font.pixelSize: page.fLarge; font.bold: true
        }
        Timer { id: bannerTimer; interval: 2500; onTriggered: banner.opacity = 0 }
    }
    QtObject {
        id: channelBanner
        function restart() { banner.opacity = 1; bannerTimer.restart() }
    }

    // Until the first frame: the title's image, not a black screen, with what
    // is happening (connecting, torrent peers and speed, preparing).
    Timer {
        interval: 1000; repeat: true; triggeredOnStart: true
        running: page.torrent && !page.ready
        onTriggered: page.torrentStats = Torrents.stats(page.url)
    }
    function loadingText() {
        if (errorText !== "") return errorText
        if (auto && !current) return I18n.s.autoFinding
        var prefix = auto && current ? (current.q.res ? current.q.res + "  ·  " : "")
                                       + (triedCount > 1 ? I18n.s.autoAttempt.replace("%1", triedCount) + "  ·  " : "") : ""
        return prefix + loadingBase()
    }
    function loadingBase() {
        if (torrent && !started) {
            var st = torrentStats || {}
            if (!st.hasMetadata) return I18n.s.loadTorrentMeta
            return I18n.s.loadTorrentPeers.replace("%1", st.peers || 0)
                     .replace("%2", ((st.downloadSpeed || 0) / 1048576).toFixed(1) + " MB")
        }
        if (mpv.buffering) return I18n.s.buffering + " " + mpv.bufferingPercent + "%"
        return started ? I18n.s.loadPreparing : I18n.s.loadConnecting
    }
    // A little game while it opens (not for live TV, where the arrows zap).
    // It appears if loading takes more than a moment and closes by itself
    // when the film is ready, with a short "ready" message.
    property bool gameShown: false
    property bool gameHold: false
    // Which game: a different one each time (the maze or one of the
    // arcade's), never the same twice in a row.
    property string loadGame: "maze"
    // Beside the game, the cast; the game keeps the whole width when there
    // is nobody to show (or on a phone held upright).
    readonly property bool upright: height > width
    readonly property real castSideWidth: upright || !(castWaiting || cast.length) ? 0
                                          : Math.min(width * 0.23, Theme.px(420))
    readonly property real gameWidth: width - Theme.px(120) - (castSideWidth > 0 ? castSideWidth + Theme.px(44) : 0)
    // The games are off (or this is not the first time it opens): the
    // film's picture, its name and the cast.
    readonly property bool castBig: !gameOn && errorText === "" && (Settings.values.gamesOn === false || wasReady || gameLeft)
    readonly property bool gamePlayed: loadingScreen.item !== null && loadingScreen.item.played
    function gameKey(bit, down) {
        if (!loadingScreen.item) return
        if (down) loadingScreen.item.press(bit); else loadingScreen.item.release(bit)
    }
    onGameShownChanged: {
        if (!gameShown) return
        var all = ["maze"].concat(Games.GAMES)
        var last = String(Settings.values.lastLoadGame || "")
        var pick = all.filter(function(g) { return g !== last })
        loadGame = pick[Math.floor(Math.random() * pick.length)]
        Settings.set("lastLoadGame", loadGame)
    }
    property bool wasReady: false       // only while the film first opens
    readonly property bool gameOn: gameShown && !isLive && errorText === "" && (!ready || gameHold)
    Timer {
        interval: 1500
        running: Settings.values.gamesOn !== false && !page.ready && !page.wasReady && !page.isLive && page.errorText === "" && !page.gameShown && !page.gameLeft
        onTriggered: page.gameShown = true
    }
    // The game takes over: no menu, no bar, and every key goes to it (not to
    // the button that was last used, e.g. Qualidade after changing it).
    onGameOnChanged: {
        reportTimer.restart(); reportTimer.triggered()
        if (!gameOn) return
        menuOpen = false
        controlsVisible = false
        hideTimer.stop()
        toVideo()
    }
    onReadyChanged: {
        if (ready) { wasReady = true; readyAt = Date.now() }
        if (ready && gameShown && errorText === "") {
            // The film waits (paused, still loading more) while the person
            // plays; OK starts it. Nobody playing: it starts by itself.
            gameHold = true
            mpv.setPaused(true)
            if (!page.gamePlayed) gameHoldTimer.restart()
        }
    }
    // OK is also what jumps in the games. The film's "ready" is on screen a
    // moment before OK means the film; and the jumps still coming after it
    // began (or OK held down) are not for the film: they paused it at 0:00,
    // as if all had stopped.
    property double readyAt: 0
    property double filmFrom: 0
    property double okQuiet: 0
    function filmWanted() { return (ready || gameHold) && Date.now() - readyAt > 900 }
    function strayOk() {
        var now = Date.now()
        if (now > okQuiet) return false
        okQuiet = Math.min(now + 800, filmFrom + 4000)
        return true
    }
    function startFilm() {
        filmFrom = Date.now(); okQuiet = filmFrom + 1200
        gameHoldTimer.stop()
        gameHold = false; gameShown = false
        gameLeft = true
        mpv.setPaused(false)
    }
    // The person chose the film over the game: another source of the same
    // film (or a lower quality) does not bring the game back.
    property bool gameLeft: false
    onVideoIdChanged: gameLeft = false

    // The film is there (loaded ahead) but no picture comes, or it stands
    // still: another decoder, then another sound output, then another source.
    property int stillFor: 0
    property bool stillOver: false
    property double stillAt: -1
    onUrlChanged: { stillFor = 0; stillOver = false; stillAt = -1 }
    Timer {
        interval: 1000; repeat: true
        running: page.started && page.errorText === "" && !page.stillOver
        onTriggered: page.checkStill()
    }
    function checkStill() {
        var ahead = mpv.cachedUntil > mpv.position + 3
        // Standing still with film to show, or sound and no picture. (The
        // time must be moving: a film resumed halfway says "48:00" while it
        // is still waiting for the network.) A decoder that failed leaves
        // the video track there, but not chosen.
        var moved = stillAt >= 0 && mpv.position > stillAt
        var blind = !mpv.videoReady && moved
                    && tracks.some(function(t) { return t.type === "video" && !t.albumart && !t.image })
        var still = ahead && mpv.position === stillAt && !isLive
        stillAt = mpv.position
        if (mpv.paused || mpv.buffering || !(blind || still)) { stillFor = 0; return }
        // (The Linux box is slower to get its first pictures out, and
        // decoding without its decoder is a last resort there.)
        if (++stillFor < (blind ? 3 : 5) + (mpv.androidVideo ? 0 : 3)) return
        stillFor = 0
        if (mpv.unstick()) return
        stillOver = true
        if (!mpv.videoReady) tryNext()
    }
    Timer {
        id: gameHoldTimer
        interval: 1800
        onTriggered: page.startFilm()
    }

    // ------------------------------------------------ skip intro
    // The intro of an episode, as marked by us or by everyone (the middle of
    // all marks): while it plays a card offers to skip it (OK). Anyone can
    // mark one with "Marcar intro" (press at its start and at its end).
    property var intro: null            // {start, end, count, mine}
    property bool introDismissed: false
    property double introMarkStart: -1
    readonly property bool canMarkIntro: meta.type === "series" && !isLive && !isTrailer && !!videoId
    function loadIntro() {
        intro = null; introDismissed = false; introMarkStart = -1
        if (!canMarkIntro) return
        var mine = Library.introFor(videoId)
        if (mine && mine.end > mine.start) intro = { start: mine.start, end: mine.end, count: 0, mine: true }
        var vid = videoId
        Accounts.introMarks(vid, function(r) {
            if (vid !== page.videoId || !r.count || (page.intro && page.intro.mine)) return
            page.intro = { start: r.start, end: r.end, count: r.count, mine: false }
        })
    }
    readonly property bool introShown: !!intro && started && !introDismissed && !menuOpen && !gameOn && !manualSync
                                       && mpv.position >= intro.start && mpv.position < intro.end - 1
    onIntroShownChanged: if (introShown && Settings.values.introAuto === true) skipIntro()
    function skipIntro() {
        if (!intro) return
        introDismissed = true
        mpv.seekAbsolute(intro.end)
    }
    function markIntro() {
        var pos = mpv.position
        if (introMarkStart < 0) {
            introMarkStart = pos
            Theme.nav.toast(I18n.s.introMarkStarted)
            return
        }
        var a = introMarkStart, b = pos
        introMarkStart = -1
        if (b - a < 5 || b - a > 300) { Theme.nav.toast(I18n.s.introMarkBad); return }
        Library.saveIntro(videoId, a, b)
        intro = { start: a, end: b, count: 0, mine: true }
        introDismissed = true
        Accounts.shareIntro(videoId, a, b, function(r) {
            Theme.nav.toast(r.ok ? I18n.s.introShared : I18n.s.introSaved)
        })
    }

    // ------------------------------------------------ next episode
    // Near the end of an episode a card says what comes next and counts
    // down; OK goes now, Back stays for the credits. At the very end the
    // next one starts by itself, here in the player (no going back).
    readonly property var nextEpisode: {
        if (meta.type !== "series" || !meta.videos || isTrailer || isLive) return null
        var all = meta.videos.filter(function(v) { return (v.season || 0) > 0 }).slice()
        all.sort(function(a, b) { return (a.season - b.season) || ((a.episode || a.number || 0) - (b.episode || b.number || 0)) })
        for (var i = 0; i < all.length - 1; ++i)
            if (all[i].id === videoId) return all[i + 1]
        return null
    }
    property bool upNextDismissed: false
    property int upNextLeft: 0
    readonly property bool autoNext: Settings.values.autoNext !== false
    readonly property bool upNextShown: !!nextEpisode && started && ready && !upNextDismissed && !askStill && !menuOpen && sleepMode !== -1
                                        && mpv.duration > 120 && mpv.duration - mpv.position <= Math.min(40, mpv.duration * 0.05)
    onUpNextShownChanged: {
        if (upNextShown) { upNextLeft = 15; if (autoNext) upNextTimer.restart(); prefetchNext() }
        else upNextTimer.stop()
    }
    // While the card is up, the next episode's sources are already looked
    // up (and the best torrent starts connecting), so it starts at once.
    property var preNext: null          // {videoId, list, done}
    readonly property bool canSendToTv: System.sendsToTv && !isLive && !isTrailer && !!meta.id && !!url
    function sendToTv() {
        var playing = !mpv.paused
        if (playing) mpv.setPaused(true)
        saveProgress()
        flushSubs()
        var t = currentSub(), su = t ? subUrlOf(t) : ""
        Theme.nav.sendToTv({
            meta: meta, videoId: videoId, videoTitle: videoTitle, position: mpv.position,
            cancelled: function() { if (playing) mpv.setPaused(false) },
            source: current || Sources.make({ addonName: chosen ? chosen.addonName : "" },
                { url: url, headers: headers, kind: torrent ? "torrent" : "url", key: chosen ? chosen.key : "" }, meta.type === "series", null),
            // (One inside the video itself does not go: the add-ons' then.)
            sub: su.indexOf("http") === 0 ? { url: su, lang: t.lang || "", delay: subDelay, speed: subSpeed } : null
        })
    }
    function howSeen() {
        return { episode: meta.type === "series", minutes: Sources.minutes(meta.runtime), power: System.video,
                 net: SourceStats.net() || System.speedMbps, langs: Settings.values.audioLang }
    }
    function sourceFrom(group, s, how) { return Sources.make(group, s, how, SourceStats.rate(group.addonName, s.key || "")) }
    function prefetchNext() {
        var n = nextEpisode
        if (!n || (preNext && preNext.videoId === n.id)) return
        var p = { videoId: n.id, list: [], held: 0, done: false }, how = howSeen()
        preNext = p
        Addons.loadStreams(meta.type, n.id, function(group) {
            p.held += group.held || 0
            for (var i = 0; i < group.streams.length; ++i)
                p.list.push(page.sourceFrom(group, group.streams[i], how))
        }, function() {
            p.done = true
            var best = Sources.forQuality(p.list, page.quality, page.current ? page.current.binge : "")[0]
            if (best && best.kind === "torrent") Torrents.warmNext(best.url)
        })
    }
    Timer {
        id: upNextTimer
        interval: 1000
        repeat: true
        onTriggered: if (--page.upNextLeft <= 0) page.autoNextEpisode()
    }
    function episodeName(v) {
        var n = v.name || v.title || ""
        return /^(episode|episódio|episodio|épisode)\s*\d+$/i.test(n) ? "" : n
    }
    function episodeNumber(v) { return "T" + (v.season || 0) + "E" + (v.episode || v.number || 0) }
    function episodeLabel(v) {
        var n = episodeName(v)
        return episodeNumber(v) + (n ? " · " + n : "")
    }
    // ------------------------------------------------ sleep timer
    // Off, in N minutes, or at the end of this episode/film: the film stops
    // (the place is kept) and the TV goes back to the menu.
    property int sleepMode: 0
    property double sleepAt: 0
    property int sleepLeft: 0
    function setSleep(m) {
        sleepMode = m
        sleepAt = m > 0 ? Date.now() + m * 60000 : 0
        sleepTick()
        Theme.nav.toast(m === 0 ? I18n.s.sleepOff : m > 0 ? I18n.s.sleepSet.arg(m)
                                : (meta.type === "series" ? I18n.s.sleepEndEpisode : I18n.s.sleepEndFilm))
    }
    function sleepTick() {
        if (sleepMode <= 0) return
        sleepLeft = Math.max(0, Math.ceil((sleepAt - Date.now()) / 60000))
        if (Date.now() >= sleepAt) sleepNow()
    }
    function sleepNow() {
        sleepMode = 0
        Theme.nav.toast(I18n.s.sleepDone)
        exit()
    }
    Timer { interval: 15000; repeat: true; running: page.sleepMode > 0; onTriggered: page.sleepTick() }

    // At the end of an episode (or when its countdown ends): the next one,
    // unless the sleep timer says "at the end of this episode".
    function autoNextEpisode() {
        if (sleepMode === -1) { sleepNow(); return }
        // Nobody touched the remote for a few episodes: is someone there?
        // (Without an answer the film does not go on by itself all night.)
        var most = Settings.values.stillAsk || 0
        if (most > 0 && autoCount + 1 >= most) {
            hideControls()
            if (!mpv.paused) mpv.setPaused(true)
            askStill = true
            return
        }
        autoCount += 1
        playEpisode(nextEpisode)
    }
    property int autoCount: 0           // episodes in a row that began by themselves
    property bool askStill: false
    Timer { interval: 300000; running: page.askStill; onTriggered: page.exit() }

    function goNextEpisode() { askStill = false; autoCount = 0; playEpisode(nextEpisode) }
    // Paused, in a series: every episode, the ones before this one too, with
    // the list opening on the one playing now (Down to them).
    readonly property var comingEpisodes: {
        if (meta.type !== "series" || !meta.videos || isTrailer || isLive) return []
        var all = meta.videos.filter(function(v) { return (v.season || 0) > 0 }).slice()
        all.sort(function(a, b) { return (a.season - b.season) || ((a.episode || a.number || 0) - (b.episode || b.number || 0)) })
        return all.length > 1 ? all : []
    }
    readonly property int currentEpisodeIndex: {
        for (var i = 0; i < comingEpisodes.length; ++i)
            if (comingEpisodes[i].id === videoId) return i
        return 0
    }
    readonly property bool showEpisodes: mpv.paused && started && !leaving && comingEpisodes.length > 0 && !menuOpen && !askStill
    function playEpisode(n) {
        if (!n || leaving) return
        // The one already playing: just carry on.
        if (n.id === videoId) { if (mpv.paused) mpv.togglePause(); toVideo(); return }
        upNextTimer.stop()
        if (mpv.duration > 0)
            Library.saveProgress(meta, videoId, videoTitle, mpv.duration, mpv.duration)
        flushSubs()
        mpv.stop()
        // Android: with a player of its own, as when it is opened from the
        // series' page. (The same one, stopped and started again, closed
        // the app on a phone.)
        if (mpv.androidVideo) {
            leaving = true
            var name = episodeLabel(n)
            Theme.nav.replacePlayer({ auto: true, meta: meta, videoId: n.id, videoTitle: name, title: title, subtitle: name,
                                      cast: cast, preNext: preNext, quality: quality, volume: volume, sleepMode: sleepMode, sleepAt: sleepAt,
                                      fit: fit, speed: speed, autoCount: autoCount,
                                      following: true })
            return
        }
        upNextDismissed = false
        errorText = ""
        videoId = n.id
        videoTitle = episodeLabel(n)
        subtitle = videoTitle
        auto = true
        findSources()
    }

    // What there is to see while the film opens: the game, or its picture and
    // the cast. Once the film is on the screen all of it is let go (pictures,
    // clocks and animations), and made again for another film or source:
    // while it plays there is only the film.
    property bool loadingLive: true
    function leaveLoading() { if (!loadingScreen.visible) loadingLive = false }
    Loader {
        id: loadingScreen
        anchors.fill: parent
        opacity: page.askStill || (page.ready && page.errorText === "" && !page.gameHold) ? 0 : 1
        visible: opacity > 0
        // (It goes at once: fading it over the film's first frames is the
        // heaviest moment for a TV's or a box's processor. And only after
        // everything knows the film is ready: it may be the game's turn.)
        onVisibleChanged: if (visible) page.loadingLive = true; else Qt.callLater(page.leaveLoading)
        active: page.loadingLive
        sourceComponent: loadingParts
    }
    Component {
        id: loadingParts
        Item {
            id: parts
            readonly property bool played: page.loadGame === "maze" ? loadingGame.played : arcadeBox.played
            // The remote's arrows (and OK) for the game that is on.
            function press(bit) {
                if (page.loadGame !== "maze") arcadeBox.press(bit)
                else if (bit === Games.LEFT) loadingGame.turn(-1, 0)
                else if (bit === Games.RIGHT) loadingGame.turn(1, 0)
                else if (bit === Games.UP) loadingGame.turn(0, -1)
                else if (bit === Games.DOWN) loadingGame.turn(0, 1)
            }
            function release(bit) { if (page.loadGame !== "maze") arcadeBox.release(bit) }

            // (One picture for the three of them: a game redraws the screen sixty
            // times a second, and blending all three each time is a lot for a box.)
            Item {
                anchors.fill: parent
                layer.enabled: loadingScreen.visible
                Rectangle { anchors.fill: parent; color: Theme.bg }
                Image {
                    anchors.fill: parent
                    source: page.isLive ? "" : page.upright && page.meta.poster ? page.meta.poster
                                        : (Theme.backdropOf(page.meta) || page.meta.poster || "")
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize.width: 1920
                    // Behind the game it only sets the mood; without one it is
                    // what there is to see.
                    opacity: status !== Image.Ready ? 0 : page.gameOn ? 0.4 : 0.9
                    Behavior on opacity { NumberAnimation { duration: Theme.slow } }
                }
                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: page.gameOn ? "#600c0d13" : "#200c0d13" }
                        GradientStop { position: 0.4; color: page.gameOn ? "#980c0d13" : "#500c0d13" }
                        GradientStop { position: 1.0; color: "#f40c0d13" }
                    }
                }
            }
            // Beside the game (made a little smaller for it).
            CastFacts {
                id: castSide
                side: true
                photoPart: page.touch ? 0.42 : 0.72      // (the OK button is below)
                u: page.touch ? page.cu * 0.72 : Theme.u
                people: page.cast
                running: visible && loadingScreen.visible
                visible: opacity > 0
                opacity: page.gameOn && any && page.castSideWidth > 0 ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Theme.normal } }
                width: page.castSideWidth
                x: gameBox.x + gameBox.width + Theme.px(44)
                y: page.touch ? Theme.px(36) : gameBox.y + Theme.px(66) + Math.max(0, (gameBox.height - Theme.px(66) - height) / 2)
                height: implicitHeight
            }
            Column {
                id: gameBox
                visible: opacity > 0
                opacity: page.gameOn ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Theme.normal } }
                anchors { horizontalCenter: parent.horizontalCenter; horizontalCenterOffset: page.castSideWidth > 0 ? -(page.castSideWidth + Theme.px(44)) / 2 : 0; top: parent.top; topMargin: Theme.px(36) }
                spacing: Theme.px(14)
                Item {
                    width: page.loadGame === "maze" ? loadingGame.width : arcadeBox.width; height: Theme.px(52)
                    Text {
                        textFormat: Text.PlainText
                        visible: !page.ready
                        anchors { left: parent.left; right: livesRow.left; rightMargin: Theme.px(16); verticalCenter: parent.verticalCenter }
                        text: !page.gamePlayed ? I18n.s.gameStart
                              : page.loadGame === "maze" ? I18n.s.gameTitle : I18n.s.gameTitleArcade.replace("%1", I18n.s["game_" + page.loadGame] || "")
                        color: "white"; font.pixelSize: Theme.fontNormal; font.bold: true
                        elide: Text.ElideRight
                    }
                    // The film is ready: above the board (never over it), blinking.
                    Rectangle {
                        visible: page.ready
                        anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                        width: readyText.implicitWidth + Theme.px(40)
                        height: Theme.px(48)
                        radius: height / 2
                        color: "#16a34a"
                        Text {
                            textFormat: Text.PlainText
                            id: readyText
                            anchors.centerIn: parent
                            text: "▶  " + I18n.s.gameReadyTitle + "  " + I18n.s.gameReadyOk
                            color: "white"; font.pixelSize: Theme.fontNormal; font.bold: true
                        }
                        SequentialAnimation on opacity {
                            running: page.ready && page.gameOn
                            loops: Animation.Infinite
                            NumberAnimation { to: 0.35; duration: 550 }
                            NumberAnimation { to: 1; duration: 550 }
                        }
                    }
                    Row {
                        id: livesRow
                        visible: page.loadGame === "maze"
                        anchors { right: scoreText.left; rightMargin: Theme.px(16); verticalCenter: parent.verticalCenter }
                        spacing: Theme.px(6)
                        Repeater {
                            model: livesRow.visible && page.gameOn ? Math.max(0, loadingGame.lives) : 0
                            Image { source: "qrc:/PrivaTV/assets/jimmy-logo-small.png"; width: Theme.px(34); height: width; smooth: true; sourceSize.width: 68; sourceSize.height: 68 }
                        }
                    }
                    Text {
                        textFormat: Text.PlainText
                        id: scoreText
                        visible: page.loadGame === "maze"
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        text: loadingGame.score
                              + "   ·   " + I18n.s.gameBest.replace("%1", Math.max(loadingGame.best, loadingGame.score))
                        color: Theme.accent2; font.pixelSize: Theme.fontNormal; font.bold: true
                    }
                }
                // One of the arcade's games (its own score, level and lives on it).
                Item {
                    id: arcadeBox
                    visible: page.loadGame !== "maze"
                    width: Math.min(page.gameWidth, (page.height - Theme.px(36 + 52 + 14 + 120)) * 16 / 9)
                    height: visible ? width * 9 / 16 : 0
                    clip: true
                    property bool played: false
                    readonly property bool on: page.gameOn && page.loadGame !== "maze"
                    onOnChanged: {
                        if (on) {
                            played = false
                            arcadeHost.game = page.loadGame
                            arcadeHost.best = Arcade.record(page.loadGame)
                            arcadeHost.start(0)          // a new course each time
                            arcadeHost.running = false   // until the first key
                        } else if (arcadeHost.s) {
                            arcadeHost.running = false
                            save()
                        }
                    }
                    function save() { if (arcadeHost.s && arcadeHost.s.score > 0) Arcade.keepRecord(arcadeHost.game, arcadeHost.s.score) }
                    function press(bit) {
                        if (!arcadeHost.s || arcadeHost.s.over) return
                        if (!arcadeHost.running) { arcadeHost.running = true; played = true }
                        arcadeHost.keyDown(bit)
                    }
                    function release(bit) { if (arcadeHost.s) arcadeHost.keyUp(bit) }
                    GameView {
                        id: arcadeHost
                        anchors.fill: parent
                        onEnded: { arcadeBox.save(); againTimer.restart() }
                    }
                    Timer {
                        id: againTimer
                        interval: 2200
                        onTriggered: if (arcadeBox.on) { arcadeHost.best = Arcade.record(arcadeHost.game); arcadeHost.start(0) }
                    }
                }
                LoadingGame {
                    id: loadingGame
                    visible: page.loadGame === "maze"
                    active: page.gameOn && page.loadGame === "maze"
                    // Header above, the film's line below: the board takes the rest.
                    width: Math.min(page.gameWidth, (page.height - Theme.px(36 + 52 + 14 + 120)) * cols / rows)
                    height: width * rows / cols

                }
            }
            // Phone: the remote's arrows and OK on the screen for the game.
            TouchPad {
                anchors.fill: parent
                z: 5
                visible: page.touch && page.gameOn
                bottomGap: Theme.px(110)      // above the film's line
                onDown: (bit) => { if (bit === Games.OK && page.filmWanted()) page.startFilm(); else parts.press(bit) }
                onUp: (bit) => parts.release(bit)
            }
            // While the game is on: the film's line in one slim bar at the bottom.
            Item {
                visible: opacity > 0
                opacity: page.gameOn ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Theme.normal } }
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: Theme.px(60); rightMargin: Theme.px(60); bottomMargin: Theme.px(26) }
                height: Theme.px(70)
                Row {
                    id: barLeft
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    spacing: Theme.px(16)
                    Rectangle {
                        id: barSpinner
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !page.ready && page.errorText === ""
                        width: Theme.px(30); height: width; radius: width / 2
                        color: "transparent"
                        border.width: Theme.px(4); border.color: "#40ffffff"
                        Rectangle { width: Theme.px(8); height: width; radius: width / 2; color: Theme.accent; x: parent.width / 2 - width / 2; y: -Theme.px(2) }
                        RotationAnimation on rotation { running: barSpinner.visible && page.gameOn; from: 0; to: 360; duration: 1000; loops: Animation.Infinite }
                    }
                    Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        text: page.title + (page.subtitle ? "  ·  " + page.subtitle : "")
                        color: Theme.text; font.pixelSize: Theme.fontNormal; font.bold: true
                        width: Math.min(implicitWidth, Theme.px(520)); elide: Text.ElideRight
                    }
                    Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        text: page.ready ? I18n.s.gameReadyMore : page.loadingText()
                        color: page.ready ? "#4ade80" : Theme.dim
                        font.pixelSize: Theme.fontSmall
                        width: Math.min(implicitWidth, Theme.px(460)); elide: Text.ElideRight
                    }
                }
                Text {
                    textFormat: Text.PlainText
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter; left: barLeft.right; leftMargin: Theme.px(30) }
                    horizontalAlignment: Text.AlignRight
                    text: page.loadGame === "maze" ? I18n.s.gameHintShort : (I18n.s["gameHow_" + page.loadGame] || "")
                    wrapMode: Text.WordWrap; maximumLineCount: 2
                    color: Theme.dim; font.pixelSize: Theme.fs(17)
                    elide: Text.ElideRight
                }
            }
            CastFacts {
                id: castCard
                readonly property bool shown: page.castBig && any
                u: page.touch ? page.cu * 0.9 : Theme.u
                people: page.cast
                running: visible && loadingScreen.visible
                visible: opacity > 0
                opacity: shown ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Theme.slow } }
                width: page.upright ? page.width - Theme.px(180) : page.width * 0.4
                height: implicitHeight
                x: page.upright ? Theme.px(90) : page.width - width - Theme.px(90)
                y: (page.upright ? titleBox.y - Theme.px(60) : page.height - Theme.px(110)) - height
            }
            Column {
                id: titleBox
                visible: !page.gameOn
                anchors { left: parent.left; leftMargin: Theme.px(90); bottom: parent.bottom; bottomMargin: Theme.px(110) }
                width: castCard.shown && !page.upright ? page.width * 0.6 - Theme.px(240) : page.width - Theme.px(180)
                spacing: Theme.px(14)
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: page.title
                    color: Theme.text
                    font.pixelSize: page.castBig ? Theme.fontTitle * 1.35 : Theme.fontTitle; font.bold: true
                    wrapMode: Text.WordWrap; maximumLineCount: 3; elide: Text.ElideRight
                }
                Text {
                    textFormat: Text.PlainText
                    visible: text !== ""
                    text: page.subtitle
                    color: Theme.accent2
                    font.pixelSize: Theme.fontNormal
                }
                Row {
                    spacing: Theme.px(18)
                    topPadding: Theme.px(16)
                    Rectangle {
                        id: spinner
                        visible: page.errorText === ""
                        width: Theme.px(44); height: width; radius: width / 2
                        color: "transparent"
                        border.width: Theme.px(5)
                        border.color: "#40ffffff"
                        Rectangle {
                            width: Theme.px(11); height: width; radius: width / 2
                            color: Theme.accent
                            x: parent.width / 2 - width / 2; y: -Theme.px(3)
                        }
                        RotationAnimation on rotation {
                            running: loadingScreen.visible && spinner.visible
                            from: 0; to: 360; duration: 1000; loops: Animation.Infinite
                        }
                    }
                    Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, titleBox.width - (spinner.visible ? spinner.width + parent.spacing : 0))
                        wrapMode: Text.WordWrap; maximumLineCount: 4; elide: Text.ElideRight
                        text: page.loadingText()
                        color: page.errorText !== "" ? Theme.danger : "white"
                        font.pixelSize: Theme.fontNormal
                    }
                }
                // None opened: OK (or a tap) tries again from the beginning.
                TvButton {
                    visible: page.canRetry
                    primary: true
                    text: (page.touch ? "" : "OK  ·  ") + (page.heldBack ? I18n.s.torrentsYes : I18n.s.retry)
                    onClicked: page.retryAll()
                }
            }
        }
    }

    // Buffering once the picture is up: a small spinner over the video.
    Column {
        anchors.centerIn: parent
        spacing: Theme.px(12)
        visible: page.ready && mpv.buffering && page.errorText === ""
        Rectangle {
            id: bufSpinner
            anchors.horizontalCenter: parent.horizontalCenter
            width: Theme.px(56); height: width; radius: width / 2
            color: "transparent"
            border.width: Theme.px(6)
            border.color: "#40ffffff"
            Rectangle {
                width: Theme.px(13); height: width; radius: width / 2
                color: Theme.accent
                x: parent.width / 2 - width / 2; y: -Theme.px(4)
            }
            RotationAnimation on rotation {
                running: bufSpinner.parent.visible
                from: 0; to: 360; duration: 1000; loops: Animation.Infinite
            }
        }
        Text {
            textFormat: Text.PlainText
            anchors.horizontalCenter: parent.horizontalCenter
            text: I18n.s.buffering + " " + mpv.bufferingPercent + "%"
            color: "white"
            font.pixelSize: Theme.fontNormal
            style: Text.Outline; styleColor: "#80000000"
        }
    }

    // Volume indicator.
    Rectangle {
        id: volumeOsd
        function show() { opacity = 1; volTimer.restart() }
        opacity: 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
        anchors { right: parent.right; verticalCenter: parent.verticalCenter; rightMargin: page.cp(50) }
        width: page.cp(70); height: page.cp(300); radius: page.cp(16)
        color: "#cc161824"
        Rectangle {
            anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter; bottomMargin: page.cp(46) }
            width: page.cp(10); radius: width / 2
            height: (parent.height - page.cp(80)) * page.volume / 130
            color: Theme.accent
        }
        Text {
            textFormat: Text.PlainText
            anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter; bottomMargin: page.cp(10) }
            text: page.volume
            color: "white"; font.pixelSize: page.cp(20)
        }
        Timer { id: volTimer; interval: 1500; onTriggered: volumeOsd.opacity = 0 }
    }

    // ------------------------------------------------------------ tracks menu

    // "Ainda estás a ver?", after a few episodes with nobody at the remote.
    Rectangle {
        anchors.fill: parent
        visible: page.askStill
        color: "#d8000000"
        onVisibleChanged: if (visible) stillYes.forceActiveFocus()
        MouseArea { anchors.fill: parent }
        Column {
            anchors.centerIn: parent
            width: parent.width - page.cp(120)
            spacing: page.cp(16)
            Text {
                textFormat: Text.PlainText
                width: parent.width; horizontalAlignment: Text.AlignHCenter
                text: I18n.s.stillThere
                color: "white"; font.pixelSize: page.cp(46); font.bold: true
                wrapMode: Text.WordWrap
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width; horizontalAlignment: Text.AlignHCenter
                text: page.nextEpisode ? page.title + "  ·  " + page.episodeLabel(page.nextEpisode) : ""
                color: Theme.accent2; font.pixelSize: page.fNormal
                elide: Text.ElideRight
            }
            Item { width: 1; height: page.cp(16) }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: page.cp(40)
                TvButton { unit: page.cu; id: stillYes; text: I18n.s.stillYes; onClicked: page.goNextEpisode(); KeyNavigation.right: stillNo }
                TvButton { unit: page.cu; id: stillNo; text: I18n.s.stillNo; onClicked: page.exit() }
            }
        }
    }

    // The −/+ panel of "Acertar", at the top centre over the playing film.
    Rectangle {
        id: syncPanel
        visible: page.manualSync
        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: page.cp(40) }
        width: syncPanelCol.width + page.cp(64)
        height: syncPanelCol.height + page.cp(36)
        radius: page.cp(22)
        color: "#e0101119"
        border.color: Qt.rgba(1, 1, 1, 0.08)
        Column {
            id: syncPanelCol
            anchors.centerIn: parent
            spacing: page.cp(6)
            Text {
                textFormat: Text.PlainText
                anchors.horizontalCenter: parent.horizontalCenter
                text: I18n.s.subSyncManual
                color: Theme.dim; font.pixelSize: page.fSmall; font.bold: true
            }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: page.cp(34)
                Text {
                    textFormat: Text.PlainText
                    text: "−"; color: minusArea.pressed ? Theme.accent2 : Theme.text
                    font.pixelSize: Theme.fontTitle; font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                    MouseArea { id: minusArea; anchors.fill: parent; anchors.margins: -page.cp(16); onClicked: page.nudgeSub(-0.1) }
                }
                Text {
                    textFormat: Text.PlainText
                    width: page.cp(230); horizontalAlignment: Text.AlignHCenter
                    text: page.delayLabel()
                    color: "white"; font.pixelSize: Theme.fontTitle; font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    textFormat: Text.PlainText
                    text: "+"; color: plusArea.pressed ? Theme.accent2 : Theme.text
                    font.pixelSize: Theme.fontTitle; font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                    MouseArea { id: plusArea; anchors.fill: parent; anchors.margins: -page.cp(16); onClicked: page.nudgeSub(0.1) }
                }
            }
            Text {
                textFormat: Text.PlainText
                anchors.horizontalCenter: parent.horizontalCenter
                text: I18n.s.subSyncKeys
                color: Theme.dim; font.pixelSize: page.fSmall
                MouseArea { anchors.fill: parent; onClicked: page.endManualSync(true) }
            }
        }
    }

    // The menu is made when it is first opened; or, with the film on, a bit at
    // a time and before it is asked for.
    property bool menuMade: false
    Timer { interval: 5000; running: page.ready && !page.gameOn && !page.menuMade; onTriggered: page.menuMade = true }
    Loader {
        id: menuBox
        visible: page.menuOpen
        anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
        width: Math.min(parent.width, page.mp(660))
        active: page.menuMade
        asynchronous: !page.menuOpen
        sourceComponent: menuParts
    }
    Component {
        id: menuParts
        Rectangle {
            id: menu
            color: "#f0101119"
            function first(mode) {
                if (mode === "picture") return fitRow.current
                var l = mode === "subs" ? subList : mode === "quality" ? qualityList : mode === "sleep" ? sleepList : audioList
                // On the one in use: an OK too many changes nothing.
                for (var i = 0; i < l.model.length; ++i) if (l.model[i].selected) { l.go(i); break }
                return l
            }
            function toManualSync() { syncManual.forceActiveFocus() }
            readonly property bool subs: page.menuMode === "subs"
            onVisibleChanged: if (visible) take()
            function take() { var f = first(page.menuMode); if (f) f.forceActiveFocus() }

            // Taps on the menu's empty space stay in the menu (they would reach
            // the video behind it and close it).
            MouseArea { anchors.fill: parent; onWheel: (w) => w.accepted = true }
            // A cross for fingers (on a TV, Back closes it).
            LineIcon {
                name: "close"
                visible: page.touch
                anchors { right: parent.right; top: parent.top; margins: page.mp(26) }
                width: page.mLarge; height: width
                color: closeMouse.pressed ? "white" : Theme.dim
                MouseArea { id: closeMouse; anchors.fill: parent; anchors.margins: -page.mp(20); onClicked: page.closeMenu() }
            }

            readonly property var audioTracks: tracks.filter(function(t) { return t.type === "audio" })
            // Only the languages chosen in Definições (subtitles inside the
            // video can come in a dozen); the rest behind "Outras línguas".
            property bool showAllSubs: false
            function langWanted(l) {
                if (!l) return true
                l = String(l).toLowerCase()
                var prefs = (String(Settings.values.subLang || "") + "," + String(Settings.values.subLang2 || "")).toLowerCase().split(",")
                return prefs.some(function(p) { p = p.trim(); return p && p !== "none" && (p === l || p === l.split("-")[0]) })
            }
            readonly property var allSubTracks: tracks.filter(function(t) { return t.type === "sub" })
            readonly property var subTracks: {
                var shown = allSubTracks.filter(function(t) { return showAllSubs || t.external || t.selected || langWanted(t.lang) })
                var hidden = allSubTracks.length - shown.length
                var list = [{ id: "no", title: I18n.s.none, selected: !allSubTracks.some(function(t) { return t.selected }) }].concat(shown)
                if (hidden > 0) list.push({ id: "more", title: I18n.s.subOtherLangs.arg(hidden) })
                return list
            }

            function trackLabel(t) {
                if (t.id === "no" || t.id === "more") return t.title
                var parts = []
                if (t.lang) parts.push(String(t.lang).toUpperCase())
                if (t.title) parts.push(t.title)
                if (t.codec) parts.push(t.codec)
                if (t["demux-channel-count"]) parts.push(t["demux-channel-count"] + "ch")
                return parts.join(" · ") || ("#" + t.id)
            }

            Text {
                textFormat: Text.PlainText
                x: page.mp(40); y: page.mp(40)
                text: menu.subs ? I18n.s.subtitles : page.menuMode === "quality" ? I18n.s.quality : page.menuMode === "sleep" ? I18n.s.sleepTimer
                      : page.menuMode === "picture" ? I18n.s.picture : I18n.s.audio
                color: Theme.text; font.pixelSize: page.mLarge; font.bold: true
            }
            TrackList {
                id: audioList
                visible: page.menuMode === "audio"
                kind: "aid"
                model: menu.audioTracks
                height: voiceBox.y - y - page.mp(20)
                downTarget: { voices.count; return voiceRow.children.length ? voices.itemAt(0) : null }
            }
            // Clearer voices, changed at once and kept (Definições › Vozes mais claras).
            Column {
                id: voiceBox
                visible: page.menuMode === "audio"
                x: page.mp(40)
                width: menu.width - page.mp(80)
                anchors { bottom: parent.bottom; bottomMargin: page.mp(36) }
                spacing: page.mp(14)
                Rectangle { width: parent.width; height: 1; color: Theme.panel2 }
                Text {
                    textFormat: Text.PlainText
                    text: I18n.s.voice
                    color: Theme.text; font.pixelSize: page.mNormal; font.bold: true
                }
                Row {
                    id: voiceRow
                    spacing: page.mp(18)
                    Repeater {
                        id: voices
                        model: [{ v: "off", t: I18n.s.off }, { v: "clear", t: I18n.s.voiceClear }, { v: "night", t: I18n.s.voiceNight }]
                        TvButton { unit: page.mu;
                            required property var modelData
                            required property int index
                            text: ((Settings.values.voice || "off") === modelData.v ? "● " : "") + modelData.t
                            onClicked: { Settings.set("voice", modelData.v); mpv.setVoice(modelData.v) }
                            KeyNavigation.up: audioList
                            Keys.onLeftPressed: if (index > 0) voices.itemAt(index - 1).forceActiveFocus()
                            Keys.onRightPressed: if (index < 2) voices.itemAt(index + 1).forceActiveFocus()
                        }
                    }
                }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: I18n.s.voiceHint
                    color: Theme.dim; font.pixelSize: page.mSmall
                    wrapMode: Text.WordWrap
                }
            }
            // Quality: Automatic or one of those found (4K, 1080p, 720p...).
            TrackList {
                id: qualityList
                visible: page.menuMode === "quality"
                kind: "quality"
                model: [{ id: "auto", title: I18n.s.qualityAuto + (page.current && page.current.q.res ? "  (" + page.current.q.res + ")" : ""),
                          selected: page.quality === "auto" }]
                       .concat(Sources.qualities(page.candidates).map(function(r) {
                           return { id: r, title: r === "SD" ? I18n.s.qualitySD : r, selected: page.quality === r }
                       }))
            }
            // Picture: the shape, the speed, and what is playing.
            Column {
                id: pictureBox
                visible: page.menuMode === "picture"
                x: page.mp(40); y: page.mp(110)
                width: menu.width - page.mp(80)
                spacing: page.mp(14)
                component Title: Text {
                    textFormat: Text.PlainText
                    color: Theme.text; font.pixelSize: page.mNormal; font.bold: true
                }
                Title { text: I18n.s.fitSet }
                ChoiceRow {
                    id: fitRow
                    options: [{ v: "fit", t: I18n.s.fitWhole }, { v: "fill", t: I18n.s.fitFill }, { v: "stretch", t: I18n.s.fitStretch }]
                    value: page.fit
                    below: speedRow.visible ? speedRow : null
                    onChosen: (v) => page.fit = v
                }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: page.fit === "fill" ? I18n.s.fitFillHint : page.fit === "stretch" ? I18n.s.fitStretchHint : I18n.s.fitWholeHint
                    color: Theme.dim; font.pixelSize: page.mSmall
                    wrapMode: Text.WordWrap
                }
                Item { width: 1; height: page.mp(10); visible: speedRow.visible }
                Title { text: I18n.s.speedSet; visible: speedRow.visible }
                ChoiceRow {
                    id: speedRow
                    visible: !page.isLive
                    options: [0.75, 1, 1.25, 1.5, 2].map(function(x) { return { v: x, t: page.speedLabel(x) } })
                    value: page.speed
                    above: fitRow
                    onChosen: (v) => page.setSpeed(v)
                }
                Item { width: 1; height: page.mp(10) }
                Rectangle { width: parent.width; height: 1; color: Theme.panel2 }
                Title { text: I18n.s.thisVideo }
                Repeater {
                    model: pictureBox.visible && page.menuOpen ? page.videoFacts : []
                    Item {
                        required property var modelData
                        width: pictureBox.width; height: Math.max(factName.implicitHeight, factText.implicitHeight)
                        Text {
                            textFormat: Text.PlainText
                            id: factName
                            width: page.mp(165)
                            text: parent.modelData.name
                            color: Theme.dim; font.pixelSize: page.mSmall
                        }
                        Text {
                            textFormat: Text.PlainText
                            id: factText
                            anchors { left: factName.right; right: parent.right }
                            text: parent.modelData.text
                            color: Theme.text; font.pixelSize: page.mSmall
                            wrapMode: Text.WordWrap
                        }
                    }
                }
                Timer { interval: 2000; repeat: true; triggeredOnStart: true; running: page.menuOpen && page.menuMode === "picture"; onTriggered: page.askFacts() }
            }
            TrackList {
                id: sleepList
                visible: page.menuMode === "sleep"
                kind: "sleep"
                model: [0, 15, 30, 45, 60, 90, 120].map(function(m) {
                           return { id: m, title: m === 0 ? I18n.s.off : I18n.s.sleepIn.arg(m), selected: page.sleepMode === m }
                       }).concat(page.isLive ? [] : [{ id: -1, title: page.meta.type === "series" ? I18n.s.sleepEndEpisode : I18n.s.sleepEndFilm,
                                                       selected: page.sleepMode === -1 }])
            }
            TrackList {
                id: subList
                visible: menu.subs
                kind: "sid"
                model: menu.subTracks
                y: syncBox.y + syncBox.height + page.mp(10)
                height: menu.height - y - page.mp(24)
                upTarget: syncBox.below === subList ? syncManual : syncBox.below
            }

            // At the top: size, "Acertar" (the Stremio-like −/+ over the playing
            // video) and the automatic fix; the list of subtitles below, so the
            // actions never need scrolling through every subtitle.
            Column {
                id: syncBox
                visible: menu.subs
                x: page.mp(40); y: page.mp(104)
                width: menu.width - page.mp(80)
                spacing: page.mp(10)
                readonly property var current: page.subNow
                readonly property bool usable: !!current
                readonly property Item below: communityRow.visible ? communityRow.first : subList

                Row {
                    spacing: page.mp(6)
                    TvButton { unit: page.mu; id: sizeMinus; text: "A−"; onClicked: page.subSize(-0.1)
                               enabled: (Settings.values.subScale || 1) > 0.51
                               KeyNavigation.right: sizePlus; KeyNavigation.down: syncBox.below }
                    Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        text: Math.round((Settings.values.subScale || 1) * 100) + "%"
                        color: Theme.dim; font.pixelSize: page.mSmall
                    }
                    TvButton { unit: page.mu; id: sizePlus; text: "A+"; onClicked: page.subSize(0.1)
                               enabled: (Settings.values.subScale || 1) < 2.49
                               KeyNavigation.left: sizeMinus; KeyNavigation.right: syncManual; KeyNavigation.down: syncBox.below }
                    Item { width: page.mp(14); height: 1 }
                    TvButton { unit: page.mu; id: syncManual; text: "⇄  " + I18n.s.subSyncManual; enabled: syncBox.usable
                               opacity: enabled ? 1 : 0.4
                               onClicked: page.startManualSync()
                               KeyNavigation.left: sizePlus; KeyNavigation.right: syncAuto; KeyNavigation.down: syncBox.below }
                    TvButton { unit: page.mu; id: syncAuto; text: SubSync.running ? I18n.s.cancel : I18n.s.subSyncAutoShort
                               enabled: syncBox.usable; opacity: enabled ? 1 : 0.4
                               onClicked: page.autoSync()
                               KeyNavigation.left: syncManual; KeyNavigation.down: syncBox.below }
                }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: !syncBox.usable ? I18n.s.subSyncPick
                          : SubSync.running ? (SubSync.status === "matching" ? I18n.s.subSyncMatching : SubSync.status === "waiting" ? I18n.s.subSyncWaiting : I18n.s.subSyncListening)
                                              + "  " + Math.ceil(Math.max(0, 15 - page.syncElapsed)) + " s"
                          : I18n.s.subSync + "  ·  " + page.delayLabel()
                    color: SubSync.running ? Theme.accent2 : Theme.dim
                    font.pixelSize: page.mSmall
                    wrapMode: Text.WordWrap
                }
                Rectangle {
                    visible: SubSync.running
                    width: parent.width; height: page.mp(6); radius: height / 2
                    color: Theme.panel2
                    Rectangle {
                        width: parent.width * Math.min(1, page.syncElapsed / 15)
                        height: parent.height; radius: parent.radius
                        color: Theme.accent
                        Behavior on width { NumberAnimation { duration: 200 } }
                    }
                }
                Text {
                    textFormat: Text.PlainText
                    visible: page.syncMsg !== "" && !SubSync.running
                    width: parent.width
                    text: "⚠ " + page.syncMsg
                    color: "#fbbf24"; font.pixelSize: page.mSmall
                    wrapMode: Text.WordWrap
                }
                // The community: a fix others found for this subtitle on this
                // file, and yours to share.
                Column {
                    id: communityRow
                    readonly property bool canUse: !page.communityApplied && page.community.count > 0
                    readonly property bool canShare: page.canShareFix || page.shareDone
                    readonly property Item first: canUse ? useBtn : shareBtn
                    visible: canUse || canShare || page.communityApplied
                    spacing: page.mp(2)
                    Text {
                        textFormat: Text.PlainText
                        visible: page.communityApplied || communityRow.canUse
                        text: page.communityApplied ? "✓ " + I18n.s.subCommunityOn2.arg(page.communityText(page.community))
                                                    : I18n.s.subCommunityHas2.arg(page.communityText(page.community))
                        color: Theme.accent2; font.pixelSize: page.mSmall
                    }
                    Row {
                        spacing: page.mp(12)
                        TvButton { unit: page.mu;
                            id: useBtn
                            visible: communityRow.canUse
                            height: page.mp(52)
                            text: I18n.s.subCommunityUse
                            onClicked: { page.useCommunity(); (shareBtn.visible ? shareBtn : syncManual).forceActiveFocus() }
                            KeyNavigation.up: syncManual; KeyNavigation.down: subList
                            KeyNavigation.right: communityRow.canShare ? shareBtn : null
                        }
                        TvButton { unit: page.mu;
                            id: shareBtn
                            visible: communityRow.canShare
                            height: page.mp(52)
                            text: page.shareDone ? "✓ " + I18n.s.subSharedShort : "⇪  " + I18n.s.subShare
                            onClicked: if (!page.shareDone) page.shareFix()
                            KeyNavigation.up: syncManual; KeyNavigation.down: subList
                            KeyNavigation.left: communityRow.canUse ? useBtn : null
                        }
                    }
                }
                Rectangle { width: parent.width; height: 1; color: Theme.panel2 }
            }
        }
    }

    // A few choices side by side, the one in use marked. ← out of the first
    // closes the menu, as in the lists.
    component ChoiceRow: Row {
        id: cr
        property var options: []
        property var value
        property Item above: null
        property Item below: null
        signal chosen(var v)
        spacing: page.mp(10)
        // Which button the arrows come to: the one in use.
        readonly property Item current: {
            for (var i = 0; made && i < options.length; ++i) if (options[i].v === value && crRep.itemAt(i)) return crRep.itemAt(i)
            return made ? crRep.itemAt(0) : null
        }
        // (They may come one by one, after the row.)
        property int made: 0
        Repeater {
            id: crRep
            model: cr.options
            onItemAdded: ++cr.made
            onItemRemoved: --cr.made
            TvButton { unit: page.mu;
                required property var modelData
                required property int index
                text: (cr.value === modelData.v ? "● " : "") + modelData.t
                onClicked: cr.chosen(modelData.v)
                Keys.onUpPressed: if (cr.above) cr.above.current.forceActiveFocus()
                Keys.onDownPressed: if (cr.below) cr.below.current.forceActiveFocus()
                Keys.onLeftPressed: (event) => { if (index > 0) crRep.itemAt(index - 1).forceActiveFocus(); else event.accepted = false }
                Keys.onRightPressed: if (index < crRep.count - 1) crRep.itemAt(index + 1).forceActiveFocus()
            }
        }
    }

    component TrackList: ListView {
        id: tl
        property string kind: ""
        property Item downTarget: null
        property Item upTarget: null
        // More of them may come with the list open: it stays on the same one.
        property var here
        function go(i) {
            currentIndex = i
            here = model[i] ? model[i].id : undefined
            positionViewAtIndex(i, ListView.Contain)
        }
        onModelChanged: {
            for (var i = 0; here !== undefined && i < model.length; ++i) if (model[i].id === here) { go(i); break }
        }
        Keys.onUpPressed: (event) => {
            if (currentIndex > 0) go(currentIndex - 1)
            else if (upTarget) (upTarget.enabled ? upTarget : sizeMinus).forceActiveFocus()
        }
        Keys.onDownPressed: (event) => {
            if (currentIndex < count - 1) go(currentIndex + 1)
            else if (downTarget && downTarget.enabled) downTarget.forceActiveFocus()
        }
        x: page.mp(30)
        y: page.mp(110)
        width: menu.width - page.mp(60)
        height: menu.height - page.mp(150)
        clip: true
        spacing: page.mp(6)
        keyNavigationEnabled: true
        delegate: Component {
            Rectangle {
                width: tl.width
                height: page.mp(70)
                radius: page.mp(12)
                readonly property bool sel: ListView.isCurrentItem && tl.activeFocus
                color: sel ? Theme.focus : (tm.containsMouse ? Theme.panel2 : "transparent")
                Text {
                    textFormat: Text.PlainText
                    anchors { left: parent.left; right: parent.right; leftMargin: page.mp(16); rightMargin: page.mp(16); verticalCenter: parent.verticalCenter }
                    text: (modelData.selected ? "✓  " : "     ") + menu.trackLabel(modelData)
                    color: parent.sel ? "#111" : (modelData.selected ? Theme.accent2 : Theme.text)
                    font.pixelSize: page.mSmall
                    elide: Text.ElideRight
                }
                MouseArea {
                    id: tm
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: { tl.go(index); tl.choose(modelData.id) }
                }
            }
        }
        function choose(id) {
            if (kind === "quality") { page.setQuality(id); return }
            if (kind === "sleep") { page.setSleep(id); page.closeMenu(); return }
            if (id === "more") { menu.showAllSubs = true; return }
            mpv.setTrack(kind, id)
            if (kind === "sid") page.subPicked()
        }
        Keys.onReturnPressed: if (currentIndex >= 0) choose(model[currentIndex].id)
        Keys.onEnterPressed: if (currentIndex >= 0) choose(model[currentIndex].id)
    }

    // ------------------------------------------------------------ keys

    function gameBit(k) {
        return k === Qt.Key_Up ? Games.UP : k === Qt.Key_Down ? Games.DOWN : k === Qt.Key_Left ? Games.LEFT
             : k === Qt.Key_Right ? Games.RIGHT
             : k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Select || k === Qt.Key_Space ? Games.OK : 0
    }
    Keys.onReleased: (event) => {
        if (!page.gameOn || page.loadGame === "maze") return
        var bit = gameBit(event.key)
        if (bit) { if (!event.isAutoRepeat) page.gameKey(bit, false); event.accepted = true }
    }
    Keys.onPressed: (event) => {
        const k = event.key
        page.autoCount = 0
        if (!page.gameOn && (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Select || k === Qt.Key_Space)
            && (event.isAutoRepeat || page.strayOk())) { event.accepted = true; return }
        if (page.askStill) {
            if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Select || k === Qt.Key_Space
                || k === Qt.Key_MediaTogglePlayPause || k === Qt.Key_MediaPlay || k === Qt.Key_MediaNext) page.goNextEpisode()
            else if (k === Qt.Key_Escape || k === Qt.Key_Back || k === Qt.Key_Backspace || k === Qt.Key_MediaStop) page.exit()
            event.accepted = true
            return
        }
        if (page.gameOn && page.menuOpen) page.menuOpen = false
        if (page.manualSync) {
            if (k === Qt.Key_Left || k === Qt.Key_Minus) page.nudgeSub(-0.1)
            else if (k === Qt.Key_Right || k === Qt.Key_Plus) page.nudgeSub(0.1)
            else if (k === Qt.Key_Down) page.nudgeSub(-1)
            else if (k === Qt.Key_Up) page.nudgeSub(1)
            else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Select) page.endManualSync(true)
            else if (k === Qt.Key_Escape || k === Qt.Key_Back || k === Qt.Key_Backspace) page.endManualSync(false)
            else if (k === Qt.Key_Space || k === Qt.Key_MediaTogglePlayPause) mpv.togglePause()
            event.accepted = true
            return
        }
        if (page.menuOpen) {
            // The menu sits on the right: ← out of it (nothing on its left
            // took the key) closes it too, as Back does.
            if (k === Qt.Key_Escape || k === Qt.Key_Back || k === Qt.Key_Backspace || k === Qt.Key_Menu || k === Qt.Key_M || k === Qt.Key_Left) {
                page.closeMenu()
            }
            event.accepted = true
            return
        }
        if (page.canRetry && (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Select)) {
            page.retryAll()
            event.accepted = true
            return
        }
        if (page.introShown && !page.controlsVisible) {
            if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Select) { page.skipIntro(); event.accepted = true; return }
            if (k === Qt.Key_Escape || k === Qt.Key_Back || k === Qt.Key_Backspace) { page.introDismissed = true; event.accepted = true; return }
        }
        if (page.upNextShown) {
            if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Select) { page.goNextEpisode(); event.accepted = true; return }
            if (k === Qt.Key_Escape || k === Qt.Key_Back || k === Qt.Key_Backspace) { page.upNextDismissed = true; event.accepted = true; return }
        }
        if (page.gameOn && page.loadGame !== "maze") {
            if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Select || k === Qt.Key_Space) {
                if (page.filmWanted()) { if (!event.isAutoRepeat) page.startFilm(); event.accepted = true; return }
            }
            var bit = page.gameBit(k)
            if (bit) { if (!event.isAutoRepeat) page.gameKey(bit, true); event.accepted = true; return }
        }
        if (page.gameOn) {
            if (k === Qt.Key_Left || k === Qt.Key_Right || k === Qt.Key_Up || k === Qt.Key_Down) {
                page.gameKey(page.gameBit(k), true); event.accepted = true; return
            }
            if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Select || k === Qt.Key_Space) {
                if (page.filmWanted() && !event.isAutoRepeat) page.startFilm()
                event.accepted = true; return
            }
        }
        switch (k) {
        case Qt.Key_Escape: case Qt.Key_Back: case Qt.Key_Backspace:
            if (page.onButtons && page.controlsVisible) page.hideControls()
            else page.exit()
            break
        case Qt.Key_Space: case Qt.Key_MediaTogglePlayPause: case Qt.Key_MediaPlay: case Qt.Key_MediaPause: case Qt.Key_P:
            mpv.togglePause(); page.showControls(); break
        case Qt.Key_Return: case Qt.Key_Enter:
            if (!page.controlsVisible) page.showControls()
            else { mpv.togglePause(); page.showControls() }
            break
        case Qt.Key_Left: case Qt.Key_Right:
            // Only on the seek bar. With the controls hidden the first press
            // shows them with the bar selected; the next ones move the film.
            // Arrows left over from the buttons or the episodes do nothing.
            if (keySink.activeFocus) {
                if (page.barFocused) mpv.seekRelative((k === Qt.Key_Left ? -1 : 1) * (Settings.values.seekStep || 10))
                page.showControls()
            }
            break
        case Qt.Key_MediaPrevious: case Qt.Key_AudioRewind:
            if (!page.isLive) mpv.seekRelative(-(Settings.values.seekStep || 10))
            page.showControls(); break
        case Qt.Key_MediaNext: case Qt.Key_AudioForward:
            if (!page.isLive) mpv.seekRelative(Settings.values.seekStep || 10)
            page.showControls(); break
        case Qt.Key_Up:
            if (page.isLive) page.switchChannel(-1)
            else page.showControls()
            break
        case Qt.Key_Down:
            if (page.isLive && !page.controlsVisible) page.switchChannel(1)
            else { page.showControls(); playPauseBtn.forceActiveFocus() }
            break
        case Qt.Key_PageUp: case Qt.Key_ChannelUp:
            page.switchChannel(1); break
        case Qt.Key_PageDown: case Qt.Key_ChannelDown:
            page.switchChannel(-1); break
        case Qt.Key_Menu: case Qt.Key_M: case Qt.Key_Info:
            page.openMenu("subs"); break
        case Qt.Key_VolumeUp: case Qt.Key_Plus:
            page.changeVolume(5); break
        case Qt.Key_VolumeDown: case Qt.Key_Minus:
            page.changeVolume(-5); break
        case Qt.Key_VolumeMute:
            mpv.command(["cycle", "mute"]); break
        default:
            break
        }
        event.accepted = true
    }
}
