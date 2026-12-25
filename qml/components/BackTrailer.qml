import QtQuick
import PrivaTV
import PrivaTV.Core
import QtQuick.Window

// A title's trailer playing behind the page, in its picture's place.
//
// start(item) begins at once: it looks for the trailer and loads it paused
// and hidden (on the box YouTube takes a few seconds), and it shows when
// both the delay has passed and the first frame is there. A trailer that
// does not play (age-restricted, removed, blocked...) gives way to the
// next one found: TMDB's English one, the add-on's, then one in the app's
// language found by name.
Item {
    id: bt
    property int delay: 3000
    property bool allowed: true
    property var current: null
    property bool playing: false     // on screen
    property bool busy: false        // looking for one or loading it
    property bool due: false
    property bool ready: false
    property var keys: []
    property var tried: []
    property bool triedLocal: false
    signal finished()
    // (Not on Android, where sounds mix.)
    Binding { target: NavSound; property: "sharing"; value: true; when: bt.busy && !bt.web }
    // Android TV: YouTube's own player, over this item (its left edge fades
    // into the page). Without it, no trailer there.
    property Item webArea: null
    // How much of the bottom the page has something over: the subtitle goes
    // above it, to the right (the page's text is on the left).
    property real covered: 0
    onCoveredChanged: if (loader.item) placeSubs(loader.item)
    function placeSubs(mpv) { if (height > 0) mpv.setProp("sub-margin-y", Math.min(560, Math.round(covered / height * 720) + 14)) }
    readonly property bool web: Qt.platform.os === "android"
    property string webKey: ""
    Connections {
        target: bt.web ? WebTrailer : null
        function onStarted(key) { if (key === bt.webKey && bt.due) bt.playing = true }
        function onEnded(key) { if (key === bt.webKey) { bt.stop(); bt.finished() } }
        function onFailed(key) { if (key === bt.webKey) bt.next() }
    }
    function webStop() { if (webKey !== "") { webKey = ""; WebTrailer.stop() } }
    Component.onDestruction: if (web && webArea) { webStop(); WebTrailer.release() }

    // Back from the player or another page: the same title again.
    onAllowedChanged: if (!allowed) stop(); else if (current) start(current)
    // Android's player is made before it is asked for (it takes seconds) and
    // kept ready; a film needs the memory more.
    property bool keepWeb: true
    onKeepWebChanged: if (web && !keepWeb) { stop(); WebTrailer.release() }
    Timer {
        interval: 900
        running: bt.web && bt.keepWeb && bt.allowed && !Theme.phone && !!bt.webArea && bt.webArea.width > 0
        onTriggered: if (WebTrailer.available) bt.webPrepare()
    }
    readonly property string languages: Settings.values.autoSubs === false ? "" :
                             WebTrailer.captionLanguages([Settings.values.subLang, Settings.values.subLang2].join(","))

    function start(it) {
        if (it && it === current && busy) return
        // The same title, from another place of the page: it carries on.
        if (it && current && playing && allowed && it.id === current.id) { current = it; return }
        stop()
        current = it
        if (!allowed || !it || !it.id || Theme.phone || (web && !(webArea && WebTrailer.available))) return
        busy = true
        dueTimer.interval = Math.max(0, delay)
        dueTimer.restart()
        if (web) webPrepare()
        // The title's own trailers are at hand: TMDB's, when it is slow to
        // answer, is not waited for.
        asked = false
        var n = ++asking
        if (keysOf(it, null).length) lateTimer.restart()
        Tmdb.englishTrailer(it.type, it.id, function(t) {
            if (n !== bt.asking) return
            if (!bt.asked) bt.begin(t)
            // It came late: if the one that was begun does not play.
            else if (t && t.key && bt.busy && !bt.playing && bt.tried.indexOf(t.key) < 0)
                bt.keys = [t.key].concat(bt.keys.filter(function(k) { return k !== t.key }))
        })
    }
    property bool asked: false
    property int asking: 0
    Timer { id: lateTimer; interval: 150; onTriggered: bt.begin(null) }
    function keysOf(it, t) {
        var ks = []
        if (t && t.key) ks.push(t.key)
        var ts = it.trailerStreams || []
        for (var i = 0; i < ts.length; ++i)
            if (ts[i].ytId && ks.indexOf(ts[i].ytId) < 0) ks.push(ts[i].ytId)
        var tr = it.trailers || []
        for (var j = 0; j < tr.length; ++j)
            if (tr[j].source && ks.indexOf(tr[j].source) < 0) ks.push(tr[j].source)
        return ks
    }
    function begin(t) {
        var it = current
        if (asked || !it || !busy) return
        asked = true
        lateTimer.stop()
        bt.keys = keysOf(it, t)
        bt.next()
    }
    // The title that will probably come next: which trailer it has and, on
    // the box, where it is, so that it starts at once.
    function ahead(it) {
        if (!allowed || !it || !it.id || Theme.phone || (web && !WebTrailer.available)) return
        Tmdb.englishTrailer(it.type, it.id, function(t) {
            var ks = bt.keysOf(it, t)
            if (!bt.web && ks.length && bt.allowed) TrailerFinder.ahead(ks[0], bt.languages)
        })
    }
    function next() {
        loader.active = false
        webStop()
        ready = false
        playing = false
        if (!busy || !current) return
        while (keys.length && tried.indexOf(keys[0]) >= 0) keys = keys.slice(1)
        if (!keys.length) {
            if (!triedLocal) findLocal()
            else { busy = false; finished() }
            return
        }
        var k = keys[0]
        keys = keys.slice(1)
        tried = tried.concat([k])
        if (web) {
            webKey = k
            var v = Settings.values
            WebTrailer.load(k, 70, v.autoSubs === false ? "" : [v.subLang, v.subLang2].join(","))
            if (due) WebTrailer.reveal()
            return
        }
        var n = asking
        TrailerFinder.find(k, languages, function(found) {
            if (n !== bt.asking || !bt.busy) return
            if (!found) { bt.next(); return }
            loader.found = found
            loader.active = true
        })
    }
    function findLocal() {
        triedLocal = true
        var it = current
        var year = String(it.releaseInfo || it.year || it.released || "").substring(0, 4)
        Tmdb.trailer(it.type, it.id, it.name || "", year, function(t) {
            if (it !== bt.current || !bt.busy) return
            bt.keys = t && t.key ? [t.key] : []
            bt.next()
        })
    }
    function webPrepare() {
        var p = webArea.mapToItem(null, 0, 0), d = Screen.devicePixelRatio
        WebTrailer.prepare(Math.round(p.x * d), Math.round(p.y * d),
                           Math.round(webArea.width * d), Math.round(webArea.height * d))
    }
    function show() {
        if (!ready || !due || playing || !loader.item) return
        playing = true
        loader.item.setProp("pause", false)
    }
    function stop() {
        webStop()
        dueTimer.stop()
        lateTimer.stop()
        busy = false; due = false; ready = false; playing = false
        keys = []; tried = []; triedLocal = false
        ++asking
        if (!web) TrailerFinder.cancel()
        loader.active = false
    }

    Timer {
        id: dueTimer
        onTriggered: { bt.due = true; if (bt.web) { if (bt.webKey !== "") WebTrailer.reveal() } else bt.show() }
    }
    Loader {
        id: loader
        property var found: ({})
        anchors.fill: parent
        active: false
        onActiveChanged: if (!active) bt.playing = false
        sourceComponent: MpvObject {
            id: film
            anchors.fill: parent
            opacity: bt.playing ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.slow } }
            onVideoReadyChanged: if (videoReady) { bt.ready = true; bt.show() }
            onFileLoaded: if (loader.found.sub) command(["sub-add", loader.found.sub, "select", "", loader.found.lang])
            onEndOfFile: { bt.stop(); bt.finished() }
            onPlaybackError: bt.next()
            Component.onCompleted: {
                // The video decoder and the light ways of drawing, as for a film.
                applySettings(Settings.values)
                setProp("volume", 70)
                setProp("sub-align-x", "right")
                setProp("sub-margin-x", 150)
                bt.placeSubs(film)
                setProp("sid", loader.found.sub ? "auto" : "no")
                playTrailer(loader.found)
                setProp("pause", true)
            }
        }
    }
}
