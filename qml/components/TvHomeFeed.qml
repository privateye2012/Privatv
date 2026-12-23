import QtQuick
import PrivaTV
import PrivaTV.Core

// What JIMMY shows on the TV's home screen (Google TV): the films and
// episodes left halfway in "Continue watching", and rows with what is
// recommended (from what was seen, then what is popular) and what was seen.
// Sent a while after the app opens and whenever the library changes, never
// during a film.
Item {
    id: feed
    property bool held: false                 // a film is playing
    readonly property bool on: Settings.values.tvHome !== false
    property string sent: ""
    property int run: 0

    Timer { id: soon; interval: 6000; running: true; onTriggered: if (!feed.held) feed.collect() }
    onHeldChanged: if (!held) soon.restart()
    onOnChanged: soon.restart()
    Connections { target: Library; function onChanged() { soon.restart() } }
    Connections { target: Addons; function onAddonsChanged() { soon.restart() } }

    function entry(m) {
        var o = { type: m.type, id: m.id, name: m.name || "", description: Tmdb.described(m.id, String(m.description || "")).slice(0, 300),
                  background: Theme.backdropOf(m), logo: Theme.logoOf(m), poster: m.poster || "",
                  year: String(m.releaseInfo || m.year || "").slice(0, 4) }
        if (m.duration > 0) {
            o.position = m.position; o.duration = m.duration; o.updated = m.updated || 0
            o.episode = m.videoTitle || ""
            var p = String(m.videoId || "").split(":")       // tt123:season:episode
            if (m.type === "series" && p.length > 2) { o.season = Number(p[p.length - 2]) || 0; o.number = Number(p[p.length - 1]) || 0 }
        }
        return o
    }
    function titles(list) { return list.filter(function(m) { return m && m.id && (m.type === "movie" || m.type === "series") }) }

    function collect() {
        var mine = ++run
        if (!on) { send({ next: [], channels: [] }); return }
        var going = titles(Library.continueWatching), seen = titles(Library.watched)
        var skip = {}, picks = []
        going.concat(seen).forEach(function(m) { skip[m.id] = true })
        function add(list, most) {
            titles(list).forEach(function(m) {
                if (most-- > 0 && !skip[m.id]) { skip[m.id] = true; picks.push(entry(m)) }
            })
        }
        function finish() {
            if (mine !== feed.run) return
            var rows = []
            if (picks.length) rows.push({ key: "recommended", name: I18n.s.tvHomeRecommended, items: picks.slice(0, 24) })
            if (seen.length) rows.push({ key: "seen", name: I18n.s.tvHomeSeen, items: seen.slice(0, 20).map(entry) })
            send({ next: going.slice(0, 10).map(entry), channels: rows })
        }
        // The first catalog of films and of series, one after the other.
        var types = ["movie", "series"]
        function popular() {
            var type = types.shift()
            if (!type) { finish(); return }
            var c = Addons.boardCatalogs(type)[0]
            if (!c) { popular(); return }
            var once = false                // (saved copy first, then the network's)
            Addons.loadCatalogGenre(c.addon, c.type, c.id, 0, "", function(list) {
                if (once || mine !== feed.run) return
                once = true
                add(list, 10); popular()
            })
        }
        var last = seen.concat(going)[0]
        if (!last) { popular(); return }
        Addons.recommendFor(last.type, last.id, Object.keys(skip), function(r) {
            if (mine !== feed.run) return
            add(r.items || [], 12); popular()
        })
    }
    function send(what) {
        var j = JSON.stringify(what)
        if (j === sent) return
        sent = j
        TvHome.update(what)
    }
}
