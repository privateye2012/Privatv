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
    property real sentAt: 0                             // when the TV was given it (0: not yet)
    property int go: 0                                  // which sending the TV's answers are about
    property int srcGen: 0

    property var subs: []                               // [{url, lang}], best first
    property int subIndex: -1
    property real subDelay: 0
    property real subSpeed: 1

    // {meta, videoId, videoTitle} and, from the player, {source, position, sub}
    function begin(id, name, what) {
        if (active) finish(true)
        target = id; targetName = name; targetStuck = false
        meta = what.meta; videoId = what.videoId || what.meta.id; videoTitle = what.videoTitle || ""
        given = what.sub || null
        open(what.source || null, what.position)
    }
    // There by torrent only, which nobody turned on here.
    property int held: 0
    readonly property bool heldBack: phase === "error" && held > 0 && !Settings.values.torrentsOn
    function askTorrents() {
        var gen = srcGen
        Theme.nav.askTorrents(true, function(yes) { if (yes && gen === tv.srcGen && tv.phase === "error") tv.open(null, tv.startAt) })
    }
    property var given: null
    property bool subsAsked: false
    function open(source, at) {
        srcGen++
        candidates = []; current = null; tried = ({}); sourcesDone = false; started = false; error = ""; held = 0
        wanted = null; back = null; unsure = []; checkId = -1; looks = ({}); sentAt = 0; want = -1; notice = ""
        proved = false; picked = false; fails = 0; ways = ({}); postponed = []; refusals = ({})
        heldAt = -1; asleep = false
        subs = []; subIndex = -1; subDelay = 0; subSpeed = 1
        duration = 0
        startAt = at > 0 ? at : Library.progress(videoId)
        if (at <= 0 && startAt <= 30) startAt = 0       // (hardly begun)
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
        current = null; candidates = []; subs = []; wanted = null; back = null; unsure = []; postponed = []; checkId = -1; notice = ""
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
                   : Sources.forTv(list, Settings.values.quality || "auto", binge)
    }
    property var last: null
    function findSources() {
        var gen = srcGen
        // (From here to the TV it goes over the same Wi-Fi once more.)
        var how = { episode: meta.type === "series", minutes: Sources.minutes(meta.runtime), net: SourceStats.net() || System.speedMbps,
                    power: web ? Sources.browserPower : Sources.tvPower, langs: Settings.values.audioLang }
        last = Library.lastSource(meta.id || "")
        var pool = []
        Addons.loadStreams(meta.type, videoId, function(group) {
            if (gen !== tv.srcGen) return
            tv.held += group.held || 0
            group.streams.forEach(function(s) { pool.push(Sources.make(group, s, how, SourceStats.rate(group.addonName, s.key || ""))) })
            if (group.more) return
            tv.candidates = tv.order(pool)
            pool = tv.candidates.slice()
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
        checkId = -1; notice = ""; picked = false
        // (With its subtitles inside, this TV did not take it: as it is, then.)
        if (sentAt && inside && !proved && current && fails < 5) {
            started = false; way = "beside"
            var w = ways
            w[Sources.keyOf(current)] = way; ways = w
            send(true)
            notice = I18n.s.tvAnotherWay
            return
        }
        // The one just picked does not play there: the one before, again.
        if (back) {
            var b = back
            back = null
            play(b)
            notice = I18n.s.tvOtherBad
            return
        }
        // (Each one may ask for permission there: not for ever.)
        if (fails < 5) {
            var c = untried()[0]
            if (c && postponed.length < 4) { play(c); return }
            if (postponed.length && (sourcesDone || c)) {
                var p = postponed[0]
                postponed = postponed.slice(1)
                current = p.src; looks = p.looks; way = wayFor(p.src); started = proved = false
                send()
                notice = I18n.s.tvDoubt
                return
            }
            if (sourcesDone && unsure.length) {
                var u = unsure[0]
                unsure = []; current = u; looks = ({}); way = "beside"; started = proved = false
                send()
                return
            }
        }
        current = null
        if (!sourcesDone && fails < 5) { phase = "sources"; pickTimer.restart(); return }
        phase = "error"
        error = heldBack ? I18n.s.torrentsHeld : !candidates.length ? I18n.s.noStreams : web ? I18n.s.tvNoneWorked : I18n.s.tvRefused
        Remote.tvControl(web ? "giveup" : "stop")
        Addons.forgetStreams(meta.type || "", videoId)
        if (heldBack) askTorrents()
    }
    function mark(src) { var t = tried; t[Sources.keyOf(src)] = true; tried = t }
    function play(src) {
        mark(src)
        current = src
        if (started) startAt = at()
        started = proved = false; looks = ({}); way = wayFor(src); sentAt = 0
        // (With the file's name, add-ons find the subtitle made for it.)
        if (!subsAsked) findSubs()
        if (web) { send(); return }                     // (the page there looks at it itself)
        phase = "loading"; error = ""; needsOk = false
        since = knownAt = Date.now(); position = startAt
        checkId = Remote.checkFilm(target, src.url, src.headers || [])
        if (src.kind === "torrent") Torrents.warm(src.url)
    }

    // A TV's own player may ask for permission each time it is given a film,
    // and starts it all over: each source is opened here first, and only what
    // works goes there. When the person picks another, the film goes on until
    // that one is ready.
    property int checkId: -1
    property var wanted: null                           // picked, being opened here
    property var back: null                             // what was playing until it was
    property var unsure: []                             // did not open here: maybe there
    property var looks: ({})                            // what is in it, found here (see filmLooks)
    property string way: "inside"                       // how it is given to the TV (see playOnDlna)
    property var ways: ({})                             // the sources that it only takes in another
    property bool inside: false                         // the TV has the subtitles inside
    property bool proved: false                         // it is really showing it
    property real startedAt: 0
    property bool picked: false                         // by the person: sent, whatever it is
    property var postponed: []                          // [{src, looks}]: this TV may not know them
    property int fails: 0                               // refused by the TV, one after the other
    property var refusals: ({})                         // the sources it refused
    readonly property string detail: web || !current || !looks.label ? "" : looks.label
        + (!sentAt || !subs.length ? "" : "  ·  " + (!inside ? I18n.s.tvSubsBeside : way === "both" ? I18n.s.tvSubsBoth : I18n.s.tvSubsInside))
    function wayFor(src) { return ways[Sources.keyOf(src)] || (web ? "" : SourceStats.tv(target).way) }
    // "Not supported", said the TV, or closed it at once.
    function refused() {
        var wasInside = inside
        fails++
        if (!wasInside) {
            SourceStats.tvRefused(target, Sources.blame(looks))
            var r = refusals
            r[Sources.keyOf(current)] = true; refusals = r
        }
        started = proved = false
        next()
    }
    function prove() {
        proved = true; fails = 0; back = null
        SourceStats.started(current.addonName, current.key || "", (startedAt - since) / 1000)
        if (meta.id) Library.rememberSource(meta.id, { videoId: videoId, url: current.url, name: current.name, title: current.title, addonName: current.addonName, binge: current.binge, key: current.key })
        if (web) return
        var other = !!ways[Sources.keyOf(current)]
        SourceStats.tvTook(target, inside, Sources.blame(looks), other)
        if (other && subIndex >= 0) notice = I18n.s.tvSubsMaybe
    }
    // The subtitles do not show there: the same film, given another way.
    function otherWay() {
        var all = ["inside", "both", "beside"]
        way = all[(all.indexOf(inside ? way : "beside") + 1) % 3]
        ways = ({})
        SourceStats.setTvWay(target, way)
        resend()
    }
    property string notice: ""
    onNoticeChanged: if (notice) noticeTimer.restart()
    Timer { id: noticeTimer; interval: 9000; onTriggered: tv.notice = "" }
    function change(src) {
        if (!active || !src || (current && Sources.keyOf(src) === Sources.keyOf(current))) { wanted = null; return }
        notice = ""
        fails = 0; picked = true
        if (!started) { back = null; play(src); return }
        wanted = src
        wantedTimer.restart()
        checkId = Remote.checkFilm(target, src.url, src.headers || [])
        if (src.kind === "torrent") Torrents.warm(src.url)
    }
    Timer { id: wantedTimer; interval: 60000; onTriggered: tv.noGood() }
    function noGood() {
        if (!wanted) return
        mark(wanted)
        SourceStats.failed(wanted.addonName, wanted.key || "")
        wanted = null; checkId = -1
        notice = I18n.s.tvOtherBad
    }
    function checked(film) {
        checkId = -1
        if (wanted) {
            if (!film.ok) { noGood(); return }
            back = current; current = wanted; wanted = null
            mark(current)
            startAt = at(); started = proved = false; looks = film; way = wayFor(current)
            send()
            if (doubtful(film)) notice = I18n.s.tvDoubt
        } else if (phase === "loading" && !sentAt && current) {
            if (film.ok) {
                var doubt = doubtful(film)
                if (doubt && !picked && (untried().length || postponed.length || !sourcesDone)) {
                    postponed = postponed.concat([{ src: current, looks: film }])
                    next()
                    return
                }
                looks = film
                if (film.duration > 0) duration = film.duration
                send()
                if (doubt) notice = I18n.s.tvDoubt
                return
            }
            SourceStats.failed(current.addonName, current.key || "")
            if (!back) unsure = unsure.concat([current])
            next()
        }
    }
    function doubtful(film) { return !web && Sources.doubt(film, SourceStats.tv(target)) }
    // (Whether there will be any is asked before a TV's own player is given
    // the film: a moment for them to arrive.)
    property bool subsHere: false
    Timer { id: subsTimer; interval: 5000; onTriggered: { tv.subsHere = true; if (tv.phase === "loading") tv.send() } }
    property bool restarted: false
    function send(restart) {
        phase = "loading"; error = ""; needsOk = false; sentAt = 0; want = -1; stops = 0; heldAt = -1; asleep = false; proved = false
        if (!web && !subsHere) { since = Date.now(); if (!subsTimer.running) subsTimer.start(); return }
        since = sentAt = Date.now()
        restarted = restart === true
        inside = !web && way !== "beside" && subs.length > 0    // (until it is known)
        go += 1
        position = startAt; knownAt = since
        Remote.sendToTv(target, {
            url: current.url, headers: current.headers || [], sourceTitle: current.name + " " + current.title,
            title: meta.name || "", meta: meta, videoId: videoId, videoTitle: episode,
            position: startAt, go: go, subs: [], subDelay: subDelay, subSpeed: subSpeed, subScale: Settings.values.subScale || 1,
            audioLang: Settings.values.audioLang || "",
            film: looks, way: subs.length ? way : "beside", restart: restarted,
            subtitle: subs[subIndex] ? { url: subs[subIndex].url, lang: subs[subIndex].lang, delay: subDelay, speed: subSpeed } : {}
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
            // (Once it has it, a TV may be waiting for someone to allow it.)
            var given = !tv.web && tv.sentAt > 0
            var torrent = !given && tv.current && tv.current.kind === "torrent"
            var st = torrent ? Torrents.stats(tv.current.url) || {} : {}
            if (torrent ? (secs > 30 && !st.hasMetadata) || (secs > 40 && !(st.peers > 0)) || secs > 100 : secs > (given ? 90 : 60)) {
                if (tv.current) SourceStats.failed(tv.current.addonName, tv.current.key)
                if (given) tv.fails++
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
        if (web) { Remote.tvControl("sub", i); Remote.tvControl("subtiming", { delay: 0, speed: 1 }) }
        else subsInside()
    }
    // Written into the film while the TV reads it; only a TV that did not
    // take it that way needs the film sent again.
    function subsInside() {
        var s = subs[subIndex]
        subsAgain = phase === "paused"
        // (Unless it is the ones beside the film that it read.)
        if (sentAt && inside && !Remote.tvState.readSubs) Remote.tvControl("sub", { url: s ? s.url : "", delay: subDelay, speed: subSpeed })
        else resend()
    }
    function nudgeSub(by) {
        subDelay = Math.round((subDelay + by) * 10) / 10
        rememberSub()
        if (web) Remote.tvControl("subtiming", { delay: subDelay, speed: subSpeed })
        else againTimer.restart()
    }
    // (Changed while it was paused: the TV reads them when it goes on.)
    property bool subsAgain: false
    Timer { id: againTimer; interval: 1200; onTriggered: tv.subsInside() }
    function resend() { if (current && active && sentAt) { if (started) startAt = at(); started = false; send() } }
    function rememberSub() {
        var s = subs[subIndex]
        Library.saveSubtitle(videoId, { sub: s ? { kind: "ext", url: s.url, lang: s.lang, title: "" } : { kind: "none" }, delay: subDelay, speed: subSpeed })
    }

    // ------------------------------------------------------------ the remote
    function toggle() {
        if (phase === "playing") { heldAt = position = at(); knownAt = Date.now(); phase = "paused"; Remote.tvControl("pause") }
        else if (phase === "paused" && asleep) resend()
        else if (phase === "paused") { knownAt = Date.now(); phase = "playing"; Remote.tvControl(web ? "resume" : "play") }
    }
    // Paused, a TV's own player may forget where it was, or close by itself
    // after a while: the film goes on from here all the same.
    property real heldAt: -1                            // where it was paused
    property bool asleep: false                         // paused, and the TV closed it
    // (A torrent left paused is not to be thrown away meanwhile.)
    Timer {
        interval: 60000; repeat: true
        running: tv.phase === "paused" && !!tv.current && tv.current.kind === "torrent"
        onTriggered: Torrents.warmNext(tv.current.url)
    }
    property bool needsOk: false                        // its browser wants a key pressed there first
    property bool waiting: false                        // stopped a moment to load
    property real movedAt: 0
    function seek(t) {
        if (!started) return
        position = Math.max(0, duration > 0 ? Math.min(duration - 5, t) : t); knownAt = movedAt = Date.now()
        if (heldAt >= 0) heldAt = position
        if (asleep) return                              // (it goes there when it goes on)
        seekTimer.restart()
    }
    // (Several jumps in a row are one.)
    Timer {
        id: seekTimer
        interval: 450
        onTriggered: {
            tv.movedAt = tv.knownAt = Date.now()
            if (!tv.web) {
                tv.wantFrom = tv.told + (tv.phase === "playing" && tv.toldAt ? (Date.now() - tv.toldAt) / 1000 : 0)
                tv.want = tv.position; tv.wantAt = tv.wantSent = Date.now(); tv.wantTries = 1
            }
            Remote.tvControl("seek", tv.position)
        }
    }
    // A TV's own player may not hear a jump (it had only just opened the
    // film...): it is told again until it goes there.
    property real want: -1
    property real wantFrom: 0                           // where it was
    property real wantAt: 0
    property real wantSent: 0
    property int wantTries: 0
    property real told: 0                               // what the TV last said, and when
    property real toldAt: 0
    property int stops: 0
    property bool targetStuck: false                    // this TV does not jump at all
    function stillThere(pos) {
        var gone = (Date.now() - wantAt) / 1000
        if (pos <= 0) return gone < 10                  // (says nothing, or not yet)
        return Math.abs(want - wantFrom) > 4 && pos > wantFrom - 1.5 && pos < wantFrom + gone + 1.5
    }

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
        function onTvAnswered(ok, message) {
            if (ok || tv.phase !== "loading") return
            // (With a number, it is the TV that says no; without, no one said anything.)
            if (!tv.web && tv.sentAt && /^\d\d\d /.test(message)) tv.refused()
            else tv.lost(message)
        }
        function onFilmChecked(id, film) { if (id === tv.checkId) tv.checked(film) }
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
        if (phase === "sources" || phase === "error" || (!web && !sentAt)) return
        if (!web) inside = !!s.inside
        var moving = Date.now() - movedAt < 1500
        waiting = s.state === "LOADING"
        var state = s.state
        if (!web && !proved && current) {
            // (An error may be left there from before.)
            if (state === "ERROR" && Date.now() - sentAt > 4000) { refused(); return }
            // It looked at the film and then nothing: neither plays it nor
            // says why. (Not when what is missing is the film itself.)
            if (!started && s.read > 0 && s.quiet > 25 && s.readFor > 30 && current.kind !== "torrent"
                && (state === "TRANSITIONING" || state === "STOPPED" || state === "NO_MEDIA_PRESENT")) { refused(); return }
        }
        if (state === "ERROR" && !web) state = "STOPPED"
        if (state !== "STOPPED" && state !== "NO_MEDIA_PRESENT") stops = 0
        switch (state) {
        case "OLD":                                     // (it did not change film by itself)
            if (!started && !restarted && Date.now() - sentAt > 9000) send(true)
            return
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
            // (Some say so for a moment, in the middle of a jump.)
            if ((want >= 0 && Date.now() - wantSent < 8000) || ++stops < 2) return
            if (phase === "paused") { asleep = true; return }
            if (duration > 0 && at() > duration * 0.97) ended()
            else finish(false)
            return
        case "PLAYING":
        case "PAUSED_PLAYBACK":
            if (s.duration > 0) duration = s.duration
            if (!started) {
                if (s.state !== "PLAYING") { needsOk = s.reason === "ok"; since = Date.now(); return }
                needsOk = false
                started = true; startedAt = Date.now()
                told = s.position; toldAt = Date.now(); want = -1
                if (!web && startAt > 3) { position = startAt; seekTimer.restart(); movedAt = Date.now(); moving = true }
            }
            // (Some say that they are playing what they cannot open; others
            // never say where they are.)
            if (!proved && (web || s.position >= 1 || Date.now() - startedAt > 20000)) prove()
            if (moving) return
            asleep = false
            // (Many say 0 for a moment, or while they are paused.)
            if (!web && s.position <= 0 && want < 0 && at() > 3) {
                position = at(); knownAt = Date.now()
                phase = s.state === "PLAYING" ? "playing" : "paused"
                return
            }
            // Went on from the beginning instead of from where it was paused.
            if (!web && s.state === "PLAYING" && heldAt > 12 && want < 0) {
                var back0 = s.position < 9
                var to = heldAt
                heldAt = -1
                if (back0) { told = s.position; toldAt = Date.now(); phase = "playing"; seek(to); return }
            }
            if (want >= 0 && stillThere(s.position)) {
                phase = s.state === "PLAYING" ? "playing" : "paused"
                if (Date.now() - wantSent < 5000) return
                if (wantTries < 4 && !targetStuck) {
                    wantTries++; wantSent = Date.now()
                    Remote.tvControl("seek", want)
                    return
                }
                targetStuck = true
                notice = I18n.s.tvNoJump
            }
            want = -1
            told = position = s.position; toldAt = knownAt = Date.now()
            if (subsAgain && s.state === "PLAYING" && inside) subsInside()
            phase = s.state === "PLAYING" ? "playing" : "paused"
            heldAt = phase === "paused" ? position : -1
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
