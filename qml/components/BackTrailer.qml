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
    // Android TV: YouTube's own player, over this item (it covers what is
    // there: a corner of the page with only the picture). Without it, no
    // trailer there.
    property Item webArea: null
    readonly property bool web: Qt.platform.os === "android"
    property string webKey: ""
    Connections {
        target: bt.web ? WebTrailer : null
        function onStarted(key) { if (key === bt.webKey) bt.playing = true }
        function onEnded(key) { if (key === bt.webKey) { bt.stop(); bt.finished() } }
        function onFailed(key) { if (key === bt.webKey) bt.next() }
    }
    function webStop() { if (webKey !== "") { webKey = ""; WebTrailer.stop() } }
    Component.onDestruction: webStop()

    // Back from the player or another page: the same title again.
    onAllowedChanged: if (!allowed) stop(); else if (current) start(current)

    function start(it) {
        if (it && it === current && busy) return
        stop()
        current = it
        if (!allowed || !it || !it.id || Theme.phone || (web && !(webArea && WebTrailer.available))) return
        busy = true
        dueTimer.interval = Math.max(0, delay)
        dueTimer.restart()
        Tmdb.englishTrailer(it.type, it.id, function(t) {
            if (it !== bt.current || !bt.busy) return
            var ks = []
            if (t && t.key) ks.push(t.key)
            var ts = it.trailerStreams || []
            for (var i = 0; i < ts.length; ++i)
                if (ts[i].ytId && ks.indexOf(ts[i].ytId) < 0) ks.push(ts[i].ytId)
            var tr = it.trailers || []
            for (var j = 0; j < tr.length; ++j)
                if (tr[j].source && ks.indexOf(tr[j].source) < 0) ks.push(tr[j].source)
            bt.keys = ks
            bt.next()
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
            // (Not before its time: it shows as soon as it plays.)
            webKey = k
            if (due) webPlay()
            return
        }
        loader.url = "ytdl://https://www.youtube.com/watch?v=" + k      // straight to yt-dlp (sooner)
        loader.active = true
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
    function webPlay() {
        var p = webArea.mapToItem(null, 0, 0), d = Screen.devicePixelRatio
        WebTrailer.play(webKey, Math.round(p.x * d), Math.round(p.y * d),
                        Math.round(webArea.width * d), Math.round(webArea.height * d), 70)
    }
    function show() {
        if (!ready || !due || playing || !loader.item) return
        playing = true
        loader.item.setProp("pause", false)
    }
    function stop() {
        webStop()
        dueTimer.stop()
        busy = false; due = false; ready = false; playing = false
        keys = []; tried = []; triedLocal = false
        loader.active = false
    }

    Timer {
        id: dueTimer
        onTriggered: { bt.due = true; if (bt.web) { if (bt.webKey !== "") bt.webPlay() } else bt.show() }
    }
    Loader {
        id: loader
        property string url: ""
        anchors.fill: parent
        active: false
        onActiveChanged: if (!active) bt.playing = false
        sourceComponent: MpvObject {
            anchors.fill: parent
            opacity: bt.playing ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.slow } }
            onVideoReadyChanged: if (videoReady) { bt.ready = true; bt.show() }
            onEndOfFile: { bt.stop(); bt.finished() }
            onPlaybackError: bt.next()
            Component.onCompleted: {
                // Light for the box: 720p at most.
                setProp("ytdl-format", "bestvideo[height<=720][vcodec!*=av01]+bestaudio/best[height<=720]")
                setProp("volume", 70)
                play(loader.url)
                setProp("pause", true)
            }
        }
    }
}
