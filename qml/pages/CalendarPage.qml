import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// JIMMY, the calendar of series and films: a month with what comes out on
// each day (new episodes and films), the day's list on the right, and a
// search for any title. A title opens as a letter coming out of its
// envelope: when it comes out, the next episode, follow it.
//
// The dates come from Cinemeta (the official catalog add-on, always there):
// the series you follow, the popular ones and this year's and last year's
// still on the air, the popular films, and whatever you look up.
FocusScope {
    id: page

    readonly property string cinemeta: "https://v3-cinemeta.strem.io/manifest.json"
    readonly property var monthNames: String(I18n.s.monthNames || "").split(",")
    readonly property var dayNames: String(I18n.s.weekdayNames || "").split(",")

    // ------------------------------------------------------------ data

    property var entries: []          // {key, ms, kind, type, id, name, poster, label, title, followed}
    property var metas: ({})          // id -> meta (with its videos)
    property bool loading: false
    property var where: ({})          // id -> [{name, kind, url}] (WatchHub)
    function needWhere(id, type) {
        if (!id || where[id] !== undefined) return
        var w = where; w[id] = []; where = w
        Addons.whereToWatch(type, id, function(list) {
            var x = page.where; x[id] = list || []; page.where = x
        })
    }
    property string filter: "all"     // all, series, movie, mine
    property date selected: new Date()
    readonly property date today: new Date()

    function dayKey(d) { return Qt.formatDate(d, "yyyy-MM-dd") }
    function sameDay(a, b) { return dayKey(a) === dayKey(b) }

    function followedIds() {
        var out = {}
        var lists = [Library.favorites, Library.continueWatching, Library.later, Library.watched]
        for (var l = 0; l < lists.length; ++l)
            for (var i = 0; i < lists[l].length; ++i) {
                var m = lists[l][i]
                if (m.type === "series" || m.type === "movie") out[m.id] = m.type
            }
        return out
    }

    // What one title adds to the calendar.
    function entriesOf(meta, followed) {
        var out = []
        if (!meta || !meta.id) return out
        var from = Date.now() - 400 * 86400000, to = Date.now() + 400 * 86400000
        function add(iso, kind, label, title, videoId) {
            var d = new Date(iso)
            if (isNaN(d.getTime()) || d.getTime() < from || d.getTime() > to) return
            out.push({ key: dayKey(d), ms: d.getTime(), kind: kind, type: meta.type, id: meta.id,
                       name: meta.name || "", poster: meta.poster || "", label: label, title: title || "",
                       videoId: videoId || meta.id, followed: !!followed })
        }
        if (meta.type === "series") {
            var vids = meta.videos || []
            for (var i = 0; i < vids.length; ++i) {
                var v = vids[i]
                if ((v.season || 0) <= 0 || !v.released) continue
                var n = v.name || v.title || ""
                if (/^(episode|episódio|episodio|épisode)\s*\d+$/i.test(n)) n = ""
                add(v.released, "episode", "T" + v.season + "E" + (v.episode || v.number || 0), n, v.id)
            }
        } else {
            if (meta.released) add(meta.released, "movie", "🎬 " + I18n.s.calendarCinema, "", meta.id)
            if (meta.dvdRelease && dayKey(new Date(meta.dvdRelease)) !== dayKey(new Date(meta.released || 0)))
                add(meta.dvdRelease, "movie", "🏠 " + I18n.s.calendarAtHome, "", meta.id)
        }
        return out
    }

    function addMeta(meta, followed) {
        if (!meta || !meta.id) return
        var m = page.metas
        m[meta.id] = meta
        page.metas = m
        var list = page.entries.filter(function(e) { return e.id !== meta.id })
        page.entries = list.concat(entriesOf(meta, followed))
        Theme.nav.calendarCache = { at: Date.now(), entries: page.entries, metas: page.metas }
    }

    // A series still on the air (or new): "2025–", "2024", none given.
    // The ones that ended ("2008–2013") have no dates to show.
    function running(item) {
        var r = String(item.releaseInfo || item.year || "").trim()
        if (!r) return true
        if (/\d{4}\s*[–—-]\s*$/.test(r)) return true
        var years = r.match(/\d{4}/g) || []
        var last = years.length ? Number(years[years.length - 1]) : 0
        return last >= new Date().getFullYear() - 1
    }
    function load() {
        var c = Theme.nav.calendarCache
        if (c && Date.now() - c.at < 6 * 3600000) {
            entries = c.entries
            metas = c.metas
            return
        }
        loading = true
        var follow = followedIds()
        var wanted = {}
        var order = []                // followed first, then by how popular
        function want(id, type, followed) {
            if (!id || wanted[id]) return
            wanted[id] = { type: type, followed: followed }
            order.push(id)
        }
        for (var id in follow) want(id, follow[id], true)
        // Cinemeta (always there): the popular series (two pages) and those
        // of this year and the last, only the ones still on the air; the
        // popular films. Each title is one more request, so at most ~140,
        // a few at a time.
        var maxSeries = 110, maxMovies = 30
        var seriesCount = 0
        var year = new Date().getFullYear()
        var lists = { top: [], top2: [], y0: [], y1: [], movies: [] }
        var pending = 5
        function catalogDone() {
            if (--pending > 0) return
            // Popular first, then this year's and last year's, mixed.
            var series = lists.top.concat(lists.top2)
            var news = []
            for (var k = 0; k < Math.max(lists.y0.length, lists.y1.length); ++k) {
                if (k < lists.y0.length) news.push(lists.y0[k])
                if (k < lists.y1.length) news.push(lists.y1[k])
            }
            series = series.concat(news)
            for (var i = 0; i < series.length && seriesCount < maxSeries; ++i)
                if (page.running(series[i]) && !wanted[series[i].id]) { want(series[i].id, "series", false); seriesCount++ }
            for (var j = 0; j < lists.movies.length && j < maxMovies; ++j)
                want(lists.movies[j].id, "movie", false)
            var left = order.length
            if (!left) { page.loading = false; return }
            var next = 0
            function more() {
                if (next >= order.length) return
                var mid = order[next++], w = wanted[mid]
                Addons.loadMeta(w.type, mid, function(m) {
                    if (m) page.addMeta(m, w.followed)
                    if (--left === 0) page.loading = false
                    more()
                })
            }
            for (var n = 0; n < 6; ++n) more()
        }
        // A title a catalog's fresh copy brings later (after the disk copy
        // was used): loaded on its own.
        function late(list, type) {
            for (var i = 0; i < list.length; ++i) (function(m) {
                if (!m || !m.id || !/^tt/.test(m.id) || wanted[m.id]) return
                if (type === "series" && !page.running(m)) return
                wanted[m.id] = { type: type, followed: false }
                Addons.loadMeta(type, m.id, function(full) { if (full) page.addMeta(full, false) })
            })(list[i])
        }
        function fromCatalog(slot, type, id, genre, skip, then) {
            var done = false
            Addons.loadCatalogGenre(page.cinemeta, type, id, skip, genre, function(list) {
                // The disk copy comes first (it can be weeks old); the
                // network's copy then adds what is new in it.
                if (done) { late((list || []).slice(0, type === "movie" ? maxMovies : 50), type); return }
                done = true
                lists[slot] = (list || []).filter(function(m) { return m && m.id && /^tt/.test(m.id) })
                if (then) then(list || [])
                catalogDone()
            })
        }
        fromCatalog("top", "series", "top", "", 0, function(first) {
            // The second page starts where the first ended (Cinemeta's page
            // size is its own).
            if (first.length) fromCatalog("top2", "series", "top", "", first.length)
            else catalogDone()
        })
        fromCatalog("y0", "series", "year", String(year), 0)
        fromCatalog("y1", "series", "year", String(year - 1), 0)
        fromCatalog("movies", "movie", "top", "", 0)
    }
    Component.onCompleted: { load(); grid.forceActiveFocus() }

    readonly property var shown: entries.filter(function(e) {
        return filter === "all" || (filter === "mine" ? e.followed : e.type === filter)
    })
    readonly property var byDay: {
        var map = {}
        for (var i = 0; i < shown.length; ++i) {
            var e = shown[i]
            if (!map[e.key]) map[e.key] = []
            map[e.key].push(e)
        }
        for (var k in map)
            map[k].sort(function(a, b) { return (b.followed - a.followed) || (a.ms - b.ms) || a.name.localeCompare(b.name) || a.label.localeCompare(b.label) })
        return map
    }
    readonly property var dayList: byDay[dayKey(selected)] || []

    // ------------------------------------------------------------ month

    readonly property int year: selected.getFullYear()
    readonly property int month: selected.getMonth()
    readonly property int offset: (new Date(year, month, 1).getDay() + 6) % 7   // Monday first
    function cellDate(i) { return new Date(year, month, 1 - offset + i) }
    function moveDays(n) {
        selected = new Date(selected.getFullYear(), selected.getMonth(), selected.getDate() + n)
    }
    // OK: on the month bar, back to today; on a day, into its list.
    function gridOk() {
        if (grid.onMonthBar) { selected = new Date(today.getFullYear(), today.getMonth(), today.getDate()); grid.onMonthBar = false }
        else if (agenda.count) agenda.forceActiveFocus()
    }
    function moveMonths(n) {
        var d = new Date(selected.getFullYear(), selected.getMonth() + n, 1)
        var last = new Date(d.getFullYear(), d.getMonth() + 1, 0).getDate()
        selected = new Date(d.getFullYear(), d.getMonth(), Math.min(selected.getDate(), last))
    }
    function dayTitle(d) {
        var t = new Date(today.getFullYear(), today.getMonth(), today.getDate())
        var diff = Math.round((new Date(d.getFullYear(), d.getMonth(), d.getDate()) - t) / 86400000)
        var base = dayNames[(d.getDay() + 6) % 7] + ", " + d.getDate() + " " + (monthNames[d.getMonth()] || "").toLowerCase()
        if (diff === 0) return I18n.s.calendarToday + " · " + base
        if (diff === 1) return I18n.s.calendarTomorrow + " · " + base
        if (diff === -1) return I18n.s.calendarYesterday + " · " + base
        return base
    }
    function shortDate(ms) {
        var d = new Date(ms)
        return dayNames[(d.getDay() + 6) % 7] + ", " + d.getDate() + " " + (monthNames[d.getMonth()] || "").substring(0, 3).toLowerCase()
               + (d.getFullYear() !== today.getFullYear() ? " " + d.getFullYear() : "")
    }

    // ------------------------------------------------------------ header

    Column {
        id: head
        x: Theme.phone ? Theme.px(24) : Theme.px(60)
        y: Theme.phone ? Theme.px(24) : Theme.px(38)
        spacing: Theme.px(2)
        Text {
            textFormat: Text.PlainText
            text: I18n.s.calendar
            color: Theme.text
            font.pixelSize: Theme.fontTitle * 0.82
            font.bold: true
        }
        Text {
            textFormat: Text.PlainText
            text: "JIMMY · " + I18n.s.calendarTagline
            color: Theme.accent2
            font.pixelSize: Theme.fontSmall
            font.letterSpacing: Theme.px(1)
        }
    }

    // Search inside the calendar: any series or film.
    TextField {
        id: field
        anchors { right: parent.right; rightMargin: Theme.phone ? Theme.px(24) : Theme.px(60) }
        width: Theme.phone ? parent.width - Theme.px(48) : Theme.px(620)
        height: Theme.px(72)
        y: Theme.phone ? head.y + head.height + Theme.px(16) : head.y + Theme.px(8)
        placeholderText: I18n.s.calendarSearch
        placeholderTextColor: Theme.dim
        color: Theme.text
        font.pixelSize: Theme.fontNormal
        leftPadding: Theme.px(76)
        background: Rectangle {
            radius: height / 2
            color: Theme.panel
            border.color: field.activeFocus ? Theme.focus : Theme.panel2
            border.width: Theme.px(3)
            // Drawn, not a font glyph: phones may not have the symbol.
            LineIcon {
                anchors { left: parent.left; leftMargin: Theme.px(28); verticalCenter: parent.verticalCenter }
                width: Theme.px(32); height: width
                name: "search"; color: Theme.dim
            }
        }
        onTextChanged: searchTimer.restart()
        Keys.onDownPressed: results.visible ? results.forceActiveFocus() : filters.forceActiveFocus()
        Keys.onReturnPressed: { searchTimer.stop(); page.search() }
        Keys.onEnterPressed: { searchTimer.stop(); page.search() }
    }
    property var found: []
    Timer { id: searchTimer; interval: 600; onTriggered: page.search() }
    function search() {
        var q = field.text.trim()
        found = []
        all = []
        if (q.length < 2) return
        Addons.search(q, function(g) {
            if (field.text.trim() !== q || !g.items) return
            var add = g.items.filter(function(m) { return m.type === "series" || m.type === "movie" })
            var seen = {}
            page.found.forEach(function(m) { seen[m.id] = true })
            // Every add-on's films and series answer one after the other:
            // the best ones of all of them, not just the first to answer
            // (films used to fill the list and hide the series).
            var all = page.all.concat(add.filter(function(m) { return !seen[m.id] }))
            var ids = {}
            all = all.filter(function(m) { if (ids[m.id]) return false; ids[m.id] = true; return true })
            page.all = all
            var want = page.plainName(q)
            function score(m) {
                var n = page.plainName(m.name)
                var s = n === want ? 100 : n.indexOf(want) === 0 ? 60 : n.indexOf(want) >= 0 ? 30 : 0
                if (m.type === "series") s += 5           // the calendar is mostly for series
                var y = parseInt(String(m.releaseInfo || m.year || "").substring(0, 4)) || 0
                if (y >= new Date().getFullYear() - 3) s += 4   // new, so has dates
                return s + Math.min(3, (parseFloat(m.imdbRating) || 0) / 3)
            }
            var ranked = all.map(function(m, i) { return { m: m, s: score(m), i: i } })
            // Titles with the words typed in them, when there are any.
            if (ranked.some(function(o) { return o.s >= 30 })) ranked = ranked.filter(function(o) { return o.s >= 30 })
            page.found = ranked.sort(function(a, b) { return (b.s - a.s) || (a.i - b.i) })
                            .slice(0, 8).map(function(o) { return o.m })
        })
    }
    property var all: []
    function plainName(x) { return String(x || "").toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/[^a-z0-9]+/g, " ").trim() }

    // Filters: everything, series, films, the ones I follow.
    FocusScope {
        id: filters
        anchors { left: head.left; top: Theme.phone ? field.bottom : head.bottom; topMargin: Theme.px(22) }
        width: filterRow.width; height: filterRow.height
        property int current: 0
        readonly property var keys: ["all", "series", "movie", "mine"]
        Row {
        id: filterRow
        spacing: Theme.px(10)
        Repeater {
            id: filterRep
            model: [I18n.s.calendarAll, I18n.s.series, I18n.s.movies, I18n.s.calendarMine]
            TvButton {
                required property string modelData
                required property int index
                text: modelData
                selected: page.filter === filters.keys[index]
                focus: filters.current === index
                onClicked: page.filter = filters.keys[index]
                onActiveFocusChanged: if (activeFocus) filters.current = index
            }
        }
        // Loading the dates: a small word next to the filters.
        Text {
            textFormat: Text.PlainText
            visible: page.loading
            anchors.verticalCenter: parent.verticalCenter
            leftPadding: Theme.px(16)
            text: I18n.s.calendarLoading
            color: Theme.dim
            font.pixelSize: Theme.fontSmall
            font.italic: true
        }
        }
        Keys.onLeftPressed: (event) => {
            if (current > 0) { current--; filterRep.itemAt(current).forceActiveFocus() }
            else event.accepted = false
        }
        Keys.onRightPressed: if (current < 3) { current++; filterRep.itemAt(current).forceActiveFocus() }
        Keys.onUpPressed: field.forceActiveFocus()
        Keys.onDownPressed: { grid.forceActiveFocus(); grid.onMonthBar = true }
    }

    // ------------------------------------------------------------ grid

    FocusScope {
        id: grid
        anchors { left: head.left; top: filters.bottom; topMargin: Theme.px(22); bottom: parent.bottom
                  // On a phone the day's list is below: the days get what they
                  // need to be read and touched, the list the rest.
                  bottomMargin: Theme.phone ? Math.max(Theme.px(150), Math.min(parent.height * 0.36, parent.height - filters.y - filters.height - Theme.px(22) - Theme.px(96) - 6 * Theme.px(68)))
                                            : Theme.px(36) }
        width: Theme.phone ? parent.width - Theme.px(48) : parent.width * 0.6
        focus: true
        // On the month bar (‹ Dezembro 2026 ›) instead of on a day.
        property bool onMonthBar: false
        onActiveFocusChanged: if (!activeFocus) onMonthBar = false

        // Month and year, with the arrows to change it.
        Item {
            id: monthBar
            width: parent.width; height: Theme.px(56)
            readonly property bool lit: grid.activeFocus && grid.onMonthBar
            // Lit: a pill around the month, with the arrows bright.
            Rectangle {
                anchors { left: parent.left; leftMargin: -Theme.px(14); verticalCenter: parent.verticalCenter }
                width: monthLabel.x + monthLabel.width + Theme.px(70)
                height: parent.height
                radius: height / 2
                color: monthBar.lit ? "#2d2650" : "transparent"
                border.width: Theme.px(3)
                border.color: monthBar.lit ? Theme.focus : "transparent"
            }
            Text {
                textFormat: Text.PlainText
                id: prevMonth
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                text: "‹"
                color: prevMouse.containsMouse || monthBar.lit ? Theme.text : Theme.dim
                font.pixelSize: Theme.fontLarge * 1.3
                MouseArea { id: prevMouse; anchors.fill: parent; anchors.margins: -Theme.px(Theme.phone ? 26 : 12); hoverEnabled: true; onClicked: page.moveMonths(-1) }
            }
            Text {
                textFormat: Text.PlainText
                id: monthLabel
                anchors { left: prevMonth.right; leftMargin: Theme.px(22); verticalCenter: parent.verticalCenter }
                text: (page.monthNames[page.month] || "") + "  " + page.year
                color: Theme.text
                font.pixelSize: Theme.fontLarge
                font.bold: true
                font.letterSpacing: Theme.px(1)
                Text {
                    textFormat: Text.PlainText
                    anchors { left: parent.right; leftMargin: Theme.px(22); verticalCenter: parent.verticalCenter }
                    text: "›"
                    color: nextMouse.containsMouse || monthBar.lit ? Theme.text : Theme.dim
                    font.pixelSize: Theme.fontLarge * 1.3
                    MouseArea { id: nextMouse; anchors.fill: parent; anchors.margins: -Theme.px(Theme.phone ? 26 : 12); hoverEnabled: true; onClicked: page.moveMonths(1) }
                }
            }
            Text {
                textFormat: Text.PlainText
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                visible: !Theme.phone && monthLabel.x + monthLabel.width + Theme.px(90) + implicitWidth < parent.width
                text: monthBar.lit ? I18n.s.calendarMonthKeys : I18n.s.calendarKeys
                color: Theme.dim
                font.pixelSize: Theme.fs(16)
            }
        }
        // Mon..Sun
        Row {
            id: weekHead
            anchors { top: monthBar.bottom; topMargin: Theme.px(8) }
            Repeater {
                model: page.dayNames
                Text {
                    textFormat: Text.PlainText
                    required property string modelData
                    required property int index
                    width: grid.width / 7
                    horizontalAlignment: Text.AlignHCenter
                    text: modelData.toUpperCase()
                    color: index >= 5 ? Theme.accent2 : Theme.dim
                    font.pixelSize: Theme.fs(16)
                    font.bold: true
                    font.letterSpacing: Theme.px(2)
                }
            }
        }
        Grid {
            id: cells
            anchors { top: weekHead.bottom; topMargin: Theme.px(10); left: parent.left; right: parent.right; bottom: parent.bottom }
            columns: 7
            readonly property real cw: width / 7
            readonly property real ch: height / 6
            Repeater {
                model: 42
                Item {
                    id: cell
                    required property int index
                    readonly property date d: page.cellDate(index)
                    readonly property bool inMonth: d.getMonth() === page.month
                    readonly property bool isToday: page.sameDay(d, page.today)
                    readonly property bool isSel: page.sameDay(d, page.selected)
                    readonly property var list: page.byDay[page.dayKey(d)] || []
                    width: cells.cw; height: cells.ch
                    Rectangle {
                        anchors { fill: parent; margins: Theme.px(4) }
                        radius: Theme.px(14)
                        color: cell.isSel && grid.activeFocus && !grid.onMonthBar ? "#2d2650" : cell.list.length ? Theme.panel : "#10121a"
                        opacity: cell.inMonth ? 1 : 0.4
                        border.width: cell.isSel ? Theme.px(3) : cell.isToday ? Theme.px(2) : 0
                        border.color: cell.isSel ? (grid.activeFocus && !grid.onMonthBar ? Theme.focus : Theme.accent2) : Theme.accent
                        Text {
                            textFormat: Text.PlainText
                            x: Theme.px(12); y: Theme.px(8)
                            text: cell.d.getDate()
                            color: cell.isToday ? Theme.accent2 : Theme.text
                            font.pixelSize: Theme.fontSmall
                            font.bold: cell.isToday || cell.isSel
                        }
                        // Up to three small posters, then "+N".
                        Row {
                            anchors { left: parent.left; leftMargin: Theme.px(10); bottom: parent.bottom; bottomMargin: Theme.px(8) }
                            spacing: Theme.px(4)
                            visible: !Theme.phone
                            Repeater {
                                model: cell.list.slice(0, 3)
                                Rectangle {
                                    required property var modelData
                                    width: Math.min(Theme.px(42), (cells.cw - Theme.px(60)) / 3); height: width * 1.45
                                    radius: Theme.px(4)
                                    color: Theme.panel2
                                    clip: true
                                    border.width: modelData.followed ? Theme.px(2) : 0
                                    border.color: Theme.accent2
                                    Image {
                                        anchors.fill: parent; anchors.margins: parent.border.width
                                        source: modelData.poster
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                        sourceSize.width: 64
                                    }
                                }
                            }
                            Text {
                                textFormat: Text.PlainText
                                visible: cell.list.length > 3
                                anchors.bottom: parent.bottom
                                text: "+" + (cell.list.length - 3)
                                color: Theme.dim
                                font.pixelSize: Theme.fs(15)
                                font.bold: true
                            }
                        }
                        // Phone: a dot when something comes out.
                        Rectangle {
                            visible: Theme.phone && cell.list.length > 0
                            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: Theme.px(8) }
                            width: Theme.px(8); height: width; radius: width / 2
                            color: Theme.accent2
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: { page.selected = cell.d; grid.forceActiveFocus() }
                        onDoubleClicked: if (cell.list.length) agenda.forceActiveFocus()
                    }
                }
            }
        }
        Keys.onLeftPressed: (event) => {
            if (onMonthBar) { page.moveMonths(-1); return }
            // From Monday: to the menu.
            if ((page.selected.getDay() + 6) % 7 === 0) { event.accepted = false; return }
            page.moveDays(-1)
        }
        Keys.onRightPressed: {
            if (onMonthBar) { page.moveMonths(1); return }
            if ((page.selected.getDay() + 6) % 7 === 6 && agenda.count && !Theme.phone) { agenda.forceActiveFocus(); return }
            page.moveDays(1)
        }
        // ↑ from the first week: the month bar (◀ ▶ months); ↑ again: filters.
        Keys.onUpPressed: {
            if (onMonthBar) { onMonthBar = false; filters.forceActiveFocus(); return }
            var row = Math.floor((page.offset + page.selected.getDate() - 1) / 7)
            if (row === 0) onMonthBar = true
            else page.moveDays(-7)
        }
        Keys.onDownPressed: {
            if (onMonthBar) { onMonthBar = false; return }
            page.moveDays(7)
        }
        Keys.onReturnPressed: page.gridOk()
        Keys.onEnterPressed: page.gridOk()
        Keys.onPressed: (event) => {
            if (event.key === Qt.Key_PageUp || event.key === Qt.Key_ChannelUp) { page.moveMonths(-1); event.accepted = true }
            else if (event.key === Qt.Key_PageDown || event.key === Qt.Key_ChannelDown) { page.moveMonths(1); event.accepted = true }
        }
    }

    // ------------------------------------------------------------ the day

    Item {
        id: dayPane
        anchors { left: Theme.phone ? head.left : grid.right; leftMargin: Theme.phone ? 0 : Theme.px(40); right: parent.right; rightMargin: Theme.phone ? Theme.px(24) : Theme.px(60)
                  top: Theme.phone ? grid.bottom : grid.top; topMargin: Theme.phone ? Theme.px(16) : 0; bottom: parent.bottom; bottomMargin: Theme.px(36) }
        Text {
            textFormat: Text.PlainText
            id: dayHead
            text: page.dayTitle(page.selected)
            color: Theme.text
            font.pixelSize: Theme.fontLarge
            font.bold: true
            width: parent.width
            fontSizeMode: Text.HorizontalFit; minimumPixelSize: Theme.fontSmall
            elide: Text.ElideRight
            height: Theme.px(56)
            verticalAlignment: Text.AlignVCenter
        }
        Text {
            textFormat: Text.PlainText
            anchors { top: dayHead.bottom; topMargin: Theme.px(30); left: parent.left; right: parent.right }
            visible: agenda.count === 0
            text: page.loading ? I18n.s.calendarLoading : I18n.s.calendarNothing
            color: Theme.dim
            font.pixelSize: Theme.fontNormal
            wrapMode: Text.WordWrap
        }
        ListView {
            id: agenda
            anchors { top: dayHead.bottom; topMargin: Theme.px(18); left: parent.left; right: parent.right; bottom: parent.bottom }
            model: page.dayList
            clip: true
            spacing: Theme.px(12)
            keyNavigationEnabled: true
            highlightRangeMode: ListView.ApplyRange
            preferredHighlightBegin: 0
            preferredHighlightEnd: height - Theme.px(130)
            onModelChanged: currentIndex = 0
            delegate: Rectangle {
                id: row
                required property var modelData
                required property int index
                readonly property bool lit: (ListView.isCurrentItem && agenda.activeFocus) || rowMouse.containsMouse
                width: agenda.width
                height: Theme.px(118)
                radius: Theme.px(16)
                color: lit ? "#2d2650" : Theme.panel
                border.width: lit ? Theme.px(3) : 0
                border.color: Theme.focus
                Rectangle {
                    id: thumb
                    x: Theme.px(12); anchors.verticalCenter: parent.verticalCenter
                    width: Theme.px(64); height: Theme.px(96)
                    radius: Theme.px(8)
                    color: Theme.panel2
                    clip: true
                    Image {
                        anchors.fill: parent
                        source: row.modelData.poster
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        sourceSize.width: 128
                    }
                }
                Column {
                    anchors { left: thumb.right; leftMargin: Theme.px(18); right: plats.left; rightMargin: Theme.px(12); verticalCenter: parent.verticalCenter }
                    spacing: Theme.px(6)
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        text: row.modelData.name
                        color: Theme.text
                        font.pixelSize: Theme.fontNormal
                        font.bold: true
                        elide: Text.ElideRight
                    }
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        text: row.modelData.label + (row.modelData.title ? " · " + row.modelData.title : "")
                        color: row.modelData.kind === "movie" ? "#fbbf24" : Theme.accent2
                        font.pixelSize: Theme.fontSmall
                        elide: Text.ElideRight
                    }
                }
                Component.onCompleted: page.needWhere(row.modelData.id, row.modelData.type)
                Row {
                    id: plats
                    anchors { right: badge.left; rightMargin: Theme.px(10); verticalCenter: parent.verticalCenter }
                    spacing: Theme.px(6)
                    Repeater {
                        model: (page.where[row.modelData.id] || []).slice(0, 2)
                        PlatformBadge {
                            required property var modelData
                            name: modelData.name
                            size: Theme.px(26)
                        }
                    }
                }
                Rectangle {
                    id: badge
                    anchors { right: parent.right; rightMargin: Theme.px(16); verticalCenter: parent.verticalCenter }
                    width: badgeText.implicitWidth + Theme.px(18); height: badgeText.implicitHeight + Theme.px(8)
                    radius: height / 2
                    color: "transparent"
                    border.width: 1
                    border.color: row.modelData.followed ? Theme.accent2 : "#40ffffff"
                    Text {
                        textFormat: Text.PlainText
                        id: badgeText
                        anchors.centerIn: parent
                        text: row.modelData.followed ? "★ " + I18n.s.calendarFollowing
                                                     : (row.modelData.type === "movie" ? I18n.s.movie : I18n.s.show)
                        color: row.modelData.followed ? Theme.accent2 : Theme.dim
                        font.pixelSize: Theme.fs(15)
                    }
                }
                MouseArea {
                    id: rowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: { agenda.currentIndex = row.index; page.openLetter(row.modelData.id, row.modelData.type) }
                }
            }
            Keys.onLeftPressed: grid.forceActiveFocus()
            Keys.onUpPressed: (event) => { if (currentIndex > 0) decrementCurrentIndex(); else filters.forceActiveFocus() }
            Keys.onReturnPressed: if (currentIndex >= 0) page.openLetter(page.dayList[currentIndex].id, page.dayList[currentIndex].type)
            Keys.onEnterPressed: if (currentIndex >= 0) page.openLetter(page.dayList[currentIndex].id, page.dayList[currentIndex].type)
        }
    }

    // ------------------------------------------------------------ search results
    // Under the box, over the calendar.
    Rectangle {
        visible: results.visible
        anchors.fill: results
        anchors.margins: -Theme.px(10)
        radius: Theme.px(18)
        color: "#f2161824"
        border.color: Theme.panel2; border.width: Theme.px(2)
        z: 20
    }
    ListView {
        id: results
        z: 21
        visible: page.found.length > 0 && (field.activeFocus || activeFocus)
        anchors { left: field.left; right: field.right; top: field.bottom; topMargin: Theme.px(16) }
        height: Math.min(count, 6) * Theme.px(96)
        model: page.found
        clip: true
        keyNavigationEnabled: true
        delegate: Item {
            id: res
            required property var modelData
            required property int index
            readonly property bool lit: (ListView.isCurrentItem && results.activeFocus) || resMouse.containsMouse
            width: results.width; height: Theme.px(96)
            Rectangle {
                anchors { fill: parent; margins: Theme.px(4) }
                radius: Theme.px(12)
                color: res.lit ? Theme.focus : "transparent"
            }
            Image {
                id: resPoster
                x: Theme.px(14); anchors.verticalCenter: parent.verticalCenter
                width: Theme.px(52); height: Theme.px(76)
                source: res.modelData.poster || ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                sourceSize.width: 96
            }
            Column {
                anchors { left: resPoster.right; leftMargin: Theme.px(16); right: parent.right; rightMargin: Theme.px(14); verticalCenter: parent.verticalCenter }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: res.modelData.name || ""
                    color: res.lit ? "#111" : Theme.text
                    font.pixelSize: Theme.fontNormal; font.bold: true
                    elide: Text.ElideRight
                }
                Text {
                    textFormat: Text.PlainText
                    text: (res.modelData.type === "movie" ? I18n.s.movie : I18n.s.show) + (res.modelData.releaseInfo ? " · " + res.modelData.releaseInfo : "")
                    color: res.lit ? "#333" : Theme.dim
                    font.pixelSize: Theme.fontSmall
                }
            }
            MouseArea { id: resMouse; anchors.fill: parent; hoverEnabled: true; onClicked: page.openLetter(res.modelData.id, res.modelData.type, res.modelData) }
        }
        Keys.onUpPressed: (event) => { if (currentIndex > 0) decrementCurrentIndex(); else field.forceActiveFocus() }
        Keys.onReturnPressed: if (currentIndex >= 0) page.openLetter(page.found[currentIndex].id, page.found[currentIndex].type, page.found[currentIndex])
        Keys.onEnterPressed: if (currentIndex >= 0) page.openLetter(page.found[currentIndex].id, page.found[currentIndex].type, page.found[currentIndex])
    }

    // ------------------------------------------------------------ the letter
    // A title opens as a letter: the envelope comes in, its flap opens and
    // the card rises out of it with the dates.

    property var letterMeta: null
    property var letterInfo: ({})
    property Item letterFrom: null

    function openLetter(id, type, preview) {
        letterFrom = Window.activeFocusItem
        letterMeta = preview || page.metas[id] || { id: id, type: type }
        letterInfo = infoOf(page.metas[id] || null)
        needWhere(id, type)
        letter.open()
        if (!page.metas[id] || !(page.metas[id].videos || page.metas[id].released))
            Addons.loadMeta(type, id, function(m) {
                if (!m || !page.letterMeta || page.letterMeta.id !== id) return
                var followed = Library.isFavorite(id) || page.followedIds()[id] !== undefined
                page.addMeta(m, followed)
                page.letterMeta = m
                page.letterInfo = page.infoOf(m)
            })
    }
    // The dates that matter for one title.
    function infoOf(m) {
        var out = { loading: !m, next: null, last: null, upcoming: 0, release: 0 }
        if (!m) return out
        var now = Date.now()
        if (m.type === "series") {
            var vids = (m.videos || []).filter(function(v) { return (v.season || 0) > 0 && v.released })
            vids.sort(function(a, b) {
                return (new Date(a.released) - new Date(b.released)) || (a.season - b.season)
                       || ((a.episode || a.number || 0) - (b.episode || b.number || 0))
            })
            for (var i = 0; i < vids.length; ++i) {
                var t = new Date(vids[i].released).getTime()
                if (t > now) { if (!out.next) out.next = vids[i]; out.upcoming++ }
                else out.last = vids[i]
            }
        } else if (m.released) {
            out.release = new Date(m.released).getTime()
            if (m.dvdRelease && m.dvdRelease !== m.released) out.home = new Date(m.dvdRelease).getTime()
        }
        return out
    }
    function epText(v) {
        if (!v) return ""
        var n = v.name || v.title || ""
        if (/^(episode|episódio|episodio|épisode)\s*\d+$/i.test(n)) n = ""
        return "T" + v.season + "E" + (v.episode || v.number || 0) + (n ? " · " + n : "")
    }
    // The big date on the stamp: the next episode, or the film's premiere.
    readonly property double stampMs: letterInfo.next ? new Date(letterInfo.next.released).getTime()
                                      : (letterInfo.release > Date.now() || !letterInfo.home) && letterInfo.release ? letterInfo.release
                                      : letterInfo.home ? letterInfo.home
                                      : letterInfo.last ? new Date(letterInfo.last.released).getTime() : 0
    function daysTo(ms) {
        var t = new Date(today.getFullYear(), today.getMonth(), today.getDate()).getTime()
        var d = new Date(ms); d = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime()
        return Math.round((d - t) / 86400000)
    }
    function whenText(ms) {
        var n = daysTo(ms)
        if (n === 0) return I18n.s.calendarToday
        if (n === 1) return I18n.s.calendarTomorrow
        if (n > 1) return I18n.s.calendarInDays.replace("%1", n)
        return I18n.s.calendarDaysAgo.replace("%1", -n)
    }

    FocusScope {
        id: letter
        anchors.fill: parent
        z: 50
        visible: false
        property real flap: 0        // 0 closed, 1 open
        property real rise: 0        // 0 in the envelope, 1 out and full size

        function open() {
            visible = true
            flap = 0; rise = 0
            envelope.opacity = 0
            opening.restart()
            followBtn.forceActiveFocus()
        }
        function close() {
            opening.stop()
            visible = false
            if (page.letterFrom && page.letterFrom.visible) page.letterFrom.forceActiveFocus()
            else grid.forceActiveFocus()
        }
        SequentialAnimation {
            id: opening
            NumberAnimation { target: envelope; property: "opacity"; from: 0; to: 1; duration: 180 }
            NumberAnimation { target: letter; property: "flap"; from: 0; to: 1; duration: 320; easing.type: Easing.InOutQuad }
            NumberAnimation { target: letter; property: "rise"; from: 0; to: 1; duration: 520; easing.type: Easing.OutBack; easing.overshoot: 1.1 }
        }

        Rectangle { anchors.fill: parent; color: "#d0000000" }
        MouseArea { anchors.fill: parent; onClicked: letter.close() }

        Item {
            id: stage
            // A phone (upright): a tall letter, the words under the poster.
            width: Theme.phone ? parent.width - Theme.px(28) : Math.min(parent.width - Theme.px(60), Theme.px(980))
            height: Theme.phone ? Math.min(parent.height - Theme.px(80), Theme.px(1080)) : Theme.px(600)
            anchors.centerIn: parent

            // The envelope: back, then (over the card) its front and flap.
            Item {
                id: envelope
                width: parent.width * 0.86; height: Theme.px(330)
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
                opacity: 0
                Rectangle {
                    anchors.fill: parent
                    radius: Theme.px(10)
                    color: "#2a2244"
                    border.color: "#4c3f7a"; border.width: Theme.px(2)
                }
                // The flap once open: up and behind the card.
                Canvas {
                    id: openFlap
                    visible: letter.flap >= 0.5
                    width: parent.width; height: parent.height * 0.62
                    y: -height
                    onPaint: {
                        var c = getContext("2d"), w = width, h = height
                        c.reset()
                        c.fillStyle = "#4a3c78"
                        c.beginPath(); c.moveTo(0, h); c.lineTo(w, h); c.lineTo(w * 0.5, 0); c.closePath(); c.fill()
                    }
                }
            }

            // The card, coming up out of the envelope: what is still inside
            // it does not show (the pocket cuts it at the envelope's bottom).
            Item {
            id: pocket
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: parent.height + Theme.px(400)
            clip: true
            Rectangle {
                id: card
                width: parent.width
                height: stage.height
                radius: Theme.px(22)
                color: "#f7f3ea"          // paper
                antialiasing: true
                y: Theme.px(400) + (1 - letter.rise) * Theme.px(240)
                scale: 0.82 + 0.18 * letter.rise
                opacity: letter.flap > 0.6 ? 1 : 0
                clip: true
                border.color: "#e2d9c3"; border.width: Theme.px(2)

                // A strip of the title's picture across the top.
                Image {
                    id: cardBack
                    anchors { left: parent.left; right: parent.right; top: parent.top }
                    height: Theme.px(190)
                    source: page.letterMeta ? (page.letterMeta.background || "") : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize.width: 1000
                    opacity: 0.9
                }
                Rectangle {
                    anchors.fill: cardBack
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "#20f7f3ea" }
                        GradientStop { position: 1.0; color: "#f7f3ea" }
                    }
                }
                // Poster, a little tilted, like a photo clipped to the letter.
                Rectangle {
                    id: cardPoster
                    x: Theme.px(Theme.phone ? 30 : 46); y: Theme.px(Theme.phone ? 50 : 70)
                    width: Theme.px(Theme.phone ? 170 : 190); height: Theme.px(Theme.phone ? 250 : 280)
                    rotation: -3
                    color: "white"
                    border.color: "#d8cfb8"; border.width: Theme.px(1)
                    antialiasing: true
                    Image {
                        anchors { fill: parent; margins: Theme.px(8) }
                        source: page.letterMeta ? (page.letterMeta.poster || "") : ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        sourceSize.width: 300
                    }
                }
                // The stamp: the date that matters, with its postmark.
                Item {
                    id: stamp
                    anchors { right: parent.right; rightMargin: Theme.px(Theme.phone ? 30 : 44); top: parent.top; topMargin: Theme.px(40) }
                    width: Theme.px(Theme.phone ? 150 : 170); height: Theme.px(Theme.phone ? 170 : 190)
                    rotation: 4
                    visible: page.stampMs > 0
                    Rectangle {
                        anchors.fill: parent
                        color: "#fffdf7"
                        border.color: Theme.accent; border.width: Theme.px(3)
                        radius: Theme.px(6)
                        antialiasing: true
                    }
                    Rectangle {
                        anchors { fill: parent; margins: Theme.px(9) }
                        color: "transparent"
                        border.color: "#b9a6f2"; border.width: Theme.px(1)
                        radius: Theme.px(3)
                    }
                    Column {
                        anchors.centerIn: parent
                        spacing: 0
                        Text {
                            textFormat: Text.PlainText
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: page.stampMs ? (page.monthNames[new Date(page.stampMs).getMonth()] || "").substring(0, 3).toUpperCase() : ""
                            color: Theme.accent
                            font.pixelSize: Theme.fontNormal; font.bold: true
                            font.letterSpacing: Theme.px(3)
                        }
                        Text {
                            textFormat: Text.PlainText
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: page.stampMs ? new Date(page.stampMs).getDate() : ""
                            color: "#1d1733"
                            font.pixelSize: Theme.fs(76); font.bold: true
                        }
                        Text {
                            textFormat: Text.PlainText
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: page.stampMs ? new Date(page.stampMs).getFullYear() : ""
                            color: "#6b6385"
                            font.pixelSize: Theme.fs(18)
                        }
                    }
                }
                Column {
                    x: Theme.phone ? Theme.px(34) : cardPoster.x + cardPoster.width + Theme.px(44)
                    y: Theme.phone ? cardPoster.y + cardPoster.height + Theme.px(36) : Theme.px(150)
                    width: (Theme.phone ? card.width - Theme.px(34) : stamp.x - Theme.px(26)) - x
                    spacing: Theme.px(Theme.phone ? 12 : 14)
                    Text {
                        textFormat: Text.PlainText
                        text: page.letterMeta && page.letterMeta.type === "movie" ? I18n.s.movie.toUpperCase() : I18n.s.show.toUpperCase()
                        color: Theme.accent
                        font.pixelSize: Theme.fs(16); font.bold: true
                        font.letterSpacing: Theme.px(4)
                    }
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        text: page.letterMeta ? (page.letterMeta.name || "") : ""
                        color: "#1d1733"
                        font.pixelSize: Theme.fs(44); font.bold: true
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                    // The lines of the letter.
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        visible: !!page.letterInfo.loading
                        text: I18n.s.calendarLoading
                        color: "#6b6385"
                        font.pixelSize: Theme.fontNormal; font.italic: true
                    }
                    LetterLine {
                        visible: !!page.letterInfo.next
                        head: I18n.s.calendarNext
                        body: page.letterInfo.next ? page.epText(page.letterInfo.next) : ""
                        when: page.letterInfo.next ? page.shortDate(new Date(page.letterInfo.next.released).getTime()) + "  ·  " + page.whenText(new Date(page.letterInfo.next.released).getTime()) : ""
                    }
                    LetterLine {
                        visible: !!page.letterInfo.last
                        head: I18n.s.calendarLast
                        body: page.letterInfo.last ? page.epText(page.letterInfo.last) : ""
                        when: page.letterInfo.last ? page.shortDate(new Date(page.letterInfo.last.released).getTime()) : ""
                    }
                    LetterLine {
                        visible: (page.letterInfo.release || 0) > 0
                        head: (page.letterInfo.release > Date.now() ? I18n.s.calendarPremiere : I18n.s.calendarReleased) + " · " + I18n.s.calendarCinema.toUpperCase()
                        body: page.letterInfo.release ? page.shortDate(page.letterInfo.release) : ""
                        when: page.letterInfo.release ? page.whenText(page.letterInfo.release) : ""
                    }
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        visible: !page.letterInfo.loading && !page.letterInfo.next && !page.letterInfo.last && !page.letterInfo.release
                        text: I18n.s.calendarNoDates
                        color: "#6b6385"
                        font.pixelSize: Theme.fontNormal
                        wrapMode: Text.WordWrap
                    }
                    LetterLine {
                        visible: (page.letterInfo.home || 0) > 0
                        head: I18n.s.calendarAtHome.toUpperCase()
                        body: page.letterInfo.home ? page.shortDate(page.letterInfo.home) : ""
                        when: page.letterInfo.home ? page.whenText(page.letterInfo.home) : ""
                    }
                    // Where to watch it: the platforms' badges.
                    Column {
                        visible: !!page.letterMeta && (page.where[page.letterMeta.id] || []).length > 0
                        spacing: Theme.px(6)
                        Text {
                            textFormat: Text.PlainText
                            text: I18n.s.calendarWhere
                            color: "#8a7fb0"
                            font.pixelSize: Theme.fs(16); font.bold: true
                            font.letterSpacing: Theme.px(2)
                        }
                        Row {
                            spacing: Theme.px(8)
                            Repeater {
                                model: page.letterMeta ? (page.where[page.letterMeta.id] || []).slice(0, 4) : []
                                PlatformBadge {
                                    required property var modelData
                                    name: modelData.name
                                    size: Theme.px(34)
                                }
                            }
                        }
                    }
                    Text {
                        textFormat: Text.PlainText
                        visible: (page.letterInfo.upcoming || 0) > 1
                        text: I18n.s.calendarMore.replace("%1", page.letterInfo.upcoming)
                        color: "#6b6385"
                        font.pixelSize: Theme.fontSmall
                    }
                }
                // Signed by Jimmy.
                Row {
                    anchors { left: parent.left; leftMargin: Theme.px(Theme.phone ? 30 : 46); bottom: parent.bottom; bottomMargin: Theme.px(Theme.phone ? 110 : 34) }
                    spacing: Theme.px(10)
                    Image {
                        width: Theme.px(44); height: width
                        source: "qrc:/PrivaTV/assets/jimmy-logo-small.png"
                        sourceSize.width: 96; sourceSize.height: 96
                        mipmap: true
                    }
                    Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        text: "— " + I18n.s.calendarSigned
                        color: "#6b6385"
                        font.pixelSize: Theme.fontSmall; font.italic: true
                    }
                }
                // What to do with it.
                Row {
                    anchors { right: parent.right; rightMargin: Theme.px(Theme.phone ? 24 : 40); bottom: parent.bottom; bottomMargin: Theme.px(30) }
                    spacing: Theme.px(Theme.phone ? 10 : 14)
                    LetterButton {
                        id: followBtn
                        readonly property bool on: (Library.revision, !!page.letterMeta && Library.isFavorite(page.letterMeta.id))
                        text: on ? "★ " + I18n.s.calendarFollowing : "☆ " + I18n.s.calendarFollow
                        onClicked: page.toggleFollow()
                        KeyNavigation.right: goDayBtn.visible ? goDayBtn : openBtn
                    }
                    LetterButton {
                        id: goDayBtn
                        visible: page.stampMs > 0
                        text: I18n.s.calendarGoDay
                        onClicked: page.goToStamp()
                        KeyNavigation.left: followBtn
                        KeyNavigation.right: openBtn
                    }
                    LetterButton {
                        id: openBtn
                        text: I18n.s.calendarOpen
                        primary: true
                        onClicked: { var m = page.letterMeta; letter.close(); Theme.nav.openItem(m) }
                        KeyNavigation.left: goDayBtn.visible ? goDayBtn : followBtn
                    }
                }
            }
            }

            // The envelope's front and flap, over the card while it rises.
            Item {
                anchors.fill: envelope
                opacity: envelope.opacity * (1 - Math.max(0, (letter.rise - 0.55) / 0.45))
                visible: opacity > 0
                // Front pocket: two folds meeting in the middle.
                Canvas {
                    anchors.fill: parent
                    onPaint: {
                        var c = getContext("2d"), w = width, h = height
                        c.reset()
                        c.fillStyle = "#3a2f5e"
                        c.beginPath(); c.moveTo(0, h * 0.25); c.lineTo(w * 0.5, h * 0.72); c.lineTo(w, h * 0.25); c.lineTo(w, h); c.lineTo(0, h); c.closePath(); c.fill()
                        c.strokeStyle = "#5a4a90"; c.lineWidth = 2
                        c.beginPath(); c.moveTo(0, h); c.lineTo(w * 0.5, h * 0.62); c.lineTo(w, h); c.stroke()
                    }
                }
                // The flap: folds up and back.
                Canvas {
                    id: flapShape
                    visible: letter.flap < 0.5
                    width: parent.width; height: parent.height * 0.62
                    transform: Rotation {
                        origin.x: flapShape.width / 2; origin.y: 0
                        axis { x: 1; y: 0; z: 0 }
                        angle: letter.flap * 178
                    }
                    onPaint: {
                        var c = getContext("2d"), w = width, h = height
                        c.reset()
                        c.fillStyle = "#4a3c78"
                        c.beginPath(); c.moveTo(0, 0); c.lineTo(w, 0); c.lineTo(w * 0.5, h); c.closePath(); c.fill()
                    }
                    // The wax seal, with Jimmy.
                    Rectangle {
                        x: parent.width / 2 - width / 2; y: parent.height - height * 0.8
                        width: Theme.px(64); height: width; radius: width / 2
                        color: "#b4262e"
                        visible: letter.flap < 0.5
                        Image {
                            anchors.centerIn: parent
                            width: parent.width * 0.7; height: width
                            source: "qrc:/PrivaTV/assets/jimmy-logo-small.png"
                            sourceSize.width: 96; sourceSize.height: 96
                            mipmap: true
                        }
                    }
                }
            }
        }
        Keys.onEscapePressed: letter.close()
        Keys.onBackPressed: letter.close()
        Keys.onPressed: (event) => {
            if (event.key === Qt.Key_Backspace) { letter.close(); event.accepted = true }
        }
    }

    function toggleFollow() {
        var m = letterMeta
        if (!m || !m.id) return
        var on = Library.toggleFavorite({ id: m.id, type: m.type, name: m.name || "", poster: m.poster || "",
                                          background: m.background || "", releaseInfo: m.releaseInfo || "" })
        if (page.metas[m.id]) page.addMeta(page.metas[m.id], on)
        Theme.nav.toast(on ? I18n.s.calendarFollowed.replace("%1", m.name || "") : I18n.s.calendarUnfollowed.replace("%1", m.name || ""))
    }
    function goToStamp() {
        if (!stampMs) return
        selected = new Date(stampMs)
        filter = "all"
        letter.close()
        field.text = ""
        found = []
        grid.forceActiveFocus()
    }

    // A line of the letter: what, which, when.
    component LetterLine: Column {
        property string head: ""
        property string body: ""
        property string when: ""
        width: parent ? parent.width : 0
        spacing: Theme.px(2)
        Text {
            textFormat: Text.PlainText
            text: parent.head
            color: "#8a7fb0"
            font.pixelSize: Theme.fs(16); font.bold: true
            font.letterSpacing: Theme.px(2)
        }
        Text {
            textFormat: Text.PlainText
            width: parent.width
            text: parent.body
            color: "#1d1733"
            font.pixelSize: Theme.fontNormal; font.bold: true
            elide: Text.ElideRight
        }
        Text {
            textFormat: Text.PlainText
            text: parent.when
            color: Theme.accent
            font.pixelSize: Theme.fontSmall
        }
    }
    // Buttons on paper: ink outlines, filled when selected.
    component LetterButton: Rectangle {
        id: lb
        property string text: ""
        property bool primary: false
        signal clicked()
        readonly property bool lit: activeFocus || lbMouse.containsMouse
        width: lbText.implicitWidth + Theme.px(40); height: Theme.px(58)
        radius: height / 2
        color: lit ? "#1d1733" : primary ? Theme.accent : "transparent"
        border.width: Theme.px(2)
        border.color: lit ? "#1d1733" : primary ? Theme.accent : "#b9b0d4"
        scale: lit ? 1.06 : 1
        Behavior on scale { NumberAnimation { duration: 120 } }
        Text {
            textFormat: Text.PlainText
            id: lbText
            anchors.centerIn: parent
            text: lb.text
            color: lb.lit || lb.primary ? "white" : "#1d1733"
            font.pixelSize: Theme.fontSmall; font.bold: true
        }
        MouseArea { id: lbMouse; anchors.fill: parent; hoverEnabled: true; onClicked: lb.clicked() }
        Keys.onReturnPressed: clicked()
        Keys.onEnterPressed: clicked()
    }
}
