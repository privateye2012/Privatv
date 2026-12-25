import QtQuick
import PrivaTV
import PrivaTV.Core
import QtQuick.Window

// Home, Movies, Series and TV: a large backdrop of the selected title on
// top and catalog rows below, like Stremio's board. TV: the user's channels
// by category, then the TV add-ons, each under its name.
FocusScope {
    id: page
    property string filterType: ""     // "" = everything, "movie", "series", "tv"
    readonly property bool tv: filterType === "tv"
    property var rows: []
    property var hero: null
    property string heroDescription: ""   // synopsis in the chosen language
    property string genre: ""          // Filmes/Séries: only this genre ("" = all)
    property var genreList: []

    Component.onCompleted: {
        build()
        loadFeatured()
        // Start on the first posters; the genres are one step up.
        if (rows.length > 1 && (rows[0].kind === "genres" || rows[0].kind === "tvbar")) rowsView.currentIndex = firstRow()
    }
    // The first row with something in it (not a bar or an add-on's name).
    function firstRow() {
        for (var i = 0; i < rows.length; ++i)
            if (rows[i].kind !== "genres" && rows[i].kind !== "tvbar" && rows[i].kind !== "addon") return i
        return 0
    }

    // ------------------------------------------------ TV
    readonly property string favKey: tv ? (Settings.values.tvFavorites || []).join("|") : ""
    onFavKeyChanged: if (tv && rows.length) rebuildTv()
    Connections {
        target: page.tv ? Iptv : null
        function onChannelsChanged() { page.rebuildTv() }
    }
    function rebuildTv() {
        var i = rowsView.currentIndex, had = rows.length > 1
        build()
        rowsView.currentIndex = had ? Math.min(i, rows.length - 1) : firstRow()
    }
    function buildTv() {
        var r = [{ kind: "tvbar" }]
        if (Iptv.channelCount > 0) {
            if (Theme.nav.channelsOf("\u2605").length)
                r.push({ kind: "tv", group: "\u2605", name: "★  " + I18n.s.tvFavorites })
            var groups = Iptv.groups
            for (var g = 0; g < groups.length; ++g)
                r.push({ kind: "tv", group: groups[g].name, name: groups[g].name })
        }
        var cats = Addons.tvCatalogs(), last = ""
        for (var i = 0; i < cats.length; ++i) {
            var c = cats[i]
            if (c.addon !== last) r.push({ kind: "addon", name: c.addonName, logo: c.addonLogo })
            last = c.addon
            r.push({ kind: "catalog", addon: c.addon, type: c.type, id: c.id, name: c.name, genre: c.genre })
        }
        rows = r
        if (Theme.phone) featureTv(cats)
    }
    // Phone: the channels on top, one per swipe: the last one watched, the
    // favourites and the first of the list; with no list, an add-on's.
    function featureTv(cats) {
        var out = [], seen = {}
        function add(c, group) {
            if (!c || seen[c.name] || out.length >= 8) return
            seen[c.name] = true
            out.push({ live: true, type: "tv", id: "iptv:" + c.name, name: c.name, poster: c.logo || "", url: c.url,
                       epgKey: c.epgKey || "", group: group, genres: [c.group || ""] })
        }
        var all = Iptv.channelCount > 0 ? Iptv.channels("") : []
        var last = Settings.values.tvLast || ""
        if (last) add(all.filter(function(c) { return c.name === last })[0], "")
        if (all.length) Theme.nav.channelsOf("\u2605").forEach(function(c) { add(c, "\u2605") })
        if (Iptv.groups.length) Iptv.channels(Iptv.groups[0].name).slice(0, 8).forEach(function(c) { add(c, Iptv.groups[0].name) })
        if (out.length || !cats.length) { featured = out; return }
        var c0 = cats[0]
        Addons.loadCatalogGenre(c0.addon, c0.type, c0.id, 0, c0.genre || "", function(list) {
            if (Iptv.channelCount > 0) return
            page.featured = list.slice(0, 8)
        })
    }
    property int minute: 0        // what is on now: looked at again
    Timer { interval: 60000; repeat: true; running: page.tv && Theme.phone && page.visible; onTriggered: page.minute++ }
    // What is on now on a channel, for the top of the page.
    function devRow(i) { rowsView.moved = true; rowsView.currentIndex = i === undefined ? rows.length - 1 : Number(i) }     // screenshots
    function devOpen() { Theme.nav.openItem(hero) }
    function devChannels(guide) { Theme.nav.openChannels("", guide === "1") }
    function onNow(h) {
        if (!h || !h.live || !Iptv.epgLoaded) return ""
        var nn = Iptv.nowNext(h.epgKey)
        var line = function(p) { return Qt.formatTime(p.start, "hh:mm") + "  " + p.title }
        return [nn.now, nn.next].filter(function(p) { return !!p }).map(line).join("\n")
    }

    // Add-ons name their catalogs in English ("Popular", "Top Rated
    // Movies", "Trending"): shown in the chosen language when known.
    function catName(n) {
        if (!n) return ""
        if (I18n.s["cat_" + n]) return I18n.s["cat_" + n]
        var k = String(n).toLowerCase().replace(/[-_]/g, " ")
                         .replace(/\b(movies|movie|films|film|series|shows|tv shows|tv)\b/g, "")
                         .replace(/\s+/g, " ").trim()
        return I18n.s["cat_" + k] || n
    }
    function genreName(g) { return I18n.s["genre_" + g] || g }

    function rowTitle(d) {
        if (d.kind === "continue") return I18n.s.continueWatching
        if (d.kind === "favorites") return I18n.s.favorites
        if (d.kind === "later") return I18n.s.later
        if (d.kind === "friends") return I18n.s.recommendedByFriends
        if (d.kind === "newEpisodes") return I18n.s.newEpisodes
        if (d.kind === "because") return I18n.s.becauseWatched.replace("%1", d.name)
        if (d.pickFrom) return I18n.s.picksFrom.arg(d.pickFrom)
        var name = page.catName(d.name)
        if (d.kind === "tv") return d.name
        if (page.tv) return d.genre ? page.genreName(d.genre) : (name || I18n.s.tv)
        if (d.genre) return page.genreName(d.genre) + " · " + name
        if (page.filterType !== "") return name
        var type = d.type === "movie" ? I18n.s.movies : d.type === "series" ? I18n.s.series : d.type
        return name + " · " + type
    }

    function build() {
        if (tv) { buildTv(); return }
        var r = []
        if (filterType === "" && Library.continueWatching.length > 0)
            r.push({ kind: "continue" })
        if (filterType === "") {
            // Series followed (favourites, being watched, seen episodes of):
            // the ones with an episode just out.
            var follow = [], seen = {}
            var addSeries = function(list) {
                for (var s = 0; s < list.length && follow.length < 15; ++s)
                    if (list[s].type === "series" && !seen[list[s].id]) { seen[list[s].id] = true; follow.push({ id: list[s].id }) }
            }
            addSeries(Library.continueWatching)
            addSeries(Library.favorites)
            addSeries(Library.watched)
            if (follow.length > 0)
                r.push({ kind: "newEpisodes", series: follow })
        }
        if (filterType === "" && Library.later.length > 0)
            r.push({ kind: "later" })
        // What friends sent to my list (Amigos).
        if (filterType === "" && Social.recs.length > 0)
            r.push({ kind: "friends" })
        // What friends suggested when they shared their JIMMY.
        if (filterType === "")
            for (var p = 0; p < Library.picks.length; ++p)
                r.push({ kind: "preset", items: Library.picks[p].items, pickFrom: Library.picks[p].from })
        genreList = filterType === "" ? [] : Addons.genres(filterType)
        if (genreList.indexOf(genre) < 0) genre = ""
        // Filmes/Séries: the genre choice is the first row.
        if (filterType !== "" && genreList.length > 0)
            r.push({ kind: "genres" })
        var cats = Addons.boardCatalogs(filterType, genre)
        for (var i = 0; i < cats.length; ++i) {
            var c = cats[i]
            if (c.type === "tv" || c.type === "channel") continue      // on the TV page
            r.push({ kind: "catalog", addon: c.addon, type: c.type, id: c.id, name: c.name, genre: c.genre })
            // "Porque viste X" after the first catalog row: the last title
            // seen (or being watched) of the kind this page shows.
            if (i === 0 && genre === "") {
                var src = Library.watched.concat(Library.continueWatching).filter(function(m) {
                    return (m.type === "movie" || m.type === "series") && (filterType === "" || m.type === filterType)
                })[0]
                if (src) {
                    var exclude = Library.watched.map(function(m) { return m.id })
                                  .concat(Library.continueWatching.map(function(m) { return m.id }))
                    r.push({ kind: "because", type: src.type, id: src.id, name: src.name, exclude: exclude })
                }
            }
        }
        if (filterType === "" && Library.favorites.length > 0)
            r.push({ kind: "favorites" })
        rows = r
    }

    Connections {
        target: Addons
        function onAddonsChanged() { page.build(); if (!page.featured.length) page.loadFeatured() }
    }
    Connections {
        target: Social
        function onRecsChanged() {
            var has = page.rows.some(function(r) { return r.kind === "friends" })
            if (page.filterType === "" && has !== (Social.recs.length > 0)) page.build()
        }
    }
    Connections {
        target: Library
        // Rebuild only when a whole row appears or disappears.
        function onChanged() {
            var hasContinue = page.rows.length > 0 && page.rows[0].kind === "continue"
            var picks = page.rows.filter(function(r) { return !!r.pickFrom }).length
            var hasLater = page.rows.some(function(r) { return r.kind === "later" })
            if (page.filterType === "" && (hasContinue !== (Library.continueWatching.length > 0) || picks !== Library.picks.length
                                           || hasLater !== (Library.later.length > 0)))
                page.build()
        }
    }

    // ------------------------------------------------------------ hero
    // The top of the screen: the sections as words, and a large picture of
    // a title with its logo. At the top it is a slide show of the first
    // catalog's titles (← → to change, ↓ to the rows); in the rows it is the
    // title under focus. Staying on one for a moment plays its trailer.

    property string pendingBackdrop: ""
    property string srcA: ""
    property string srcB: ""
    property int front: 0
    property var focused: null
    property var featured: []          // the slide show
    property int slide: 0
    readonly property bool atTop: heroNav.activeFocus
    readonly property bool fullTrailer: trailer.playing && !trailer.web
    readonly property bool cinema: fullTrailer && atTop
    property var nextUp: null          // the title after it
    function setHero(item, after) {
        focused = item
        nextUp = after || null
        if (!hero) hero = item
        heroTimer.restart()
    }
    function showSlide(i) {
        if (!featured.length) return
        slide = (i + featured.length) % featured.length
        focused = featured[slide]
        nextUp = featured.length > 1 ? featured[(slide + 1) % featured.length] : null
        heroTimer.restart()
    }
    onAtTopChanged: if (atTop && featured.length) showSlide(slide)
    // The slide show: the first catalog of this page.
    function loadFeatured() {
        if (tv) return
        var cats = Addons.boardCatalogs(filterType, "").filter(function(c) { return c.type !== "tv" && c.type !== "channel" })
        if (!cats.length) return
        var c = cats[0]
        Addons.loadCatalogGenre(c.addon, c.type, c.id, 0, "", function(list) {
            var withPictures = list.filter(function(m) { return Theme.backdropOf(m) !== "" }).slice(0, 8)
            if (!withPictures.length) return
            var first = !page.featured.length
            page.featured = withPictures
            if (first && !Theme.phone && (page.atTop || !page.hero)) page.showSlide(0)
        })
    }
    Timer {
        id: slideTimer
        interval: 9000
        repeat: true
        running: page.atTop && page.featured.length > 1 && !trailer.busy && page.visible && !Theme.nav.playing
        onTriggered: page.showSlide(page.slide + 1)
    }

    Timer {
        id: heroTimer
        interval: 400   // change only after the user stops moving
        onTriggered: {
            page.hero = page.focused
            page.heroDescription = ""
            var h = page.hero
            if (page.tv) page.heroDescription = page.onNow(h)
            else if (h && h.id) Tmdb.describe(h.type, h.id, h.description || "", function(t) { if (t && page.hero === h) page.heroDescription = t }, true)
            trailer.later(h)
            // Its page opens at once if chosen (a series' details are big).
            if (h && h.id && h.type === "series") Addons.prefetchMeta(h.type, h.id)
            var src = Theme.backdropOf(page.hero)
            // No picture for this one: none, rather than the last title's.
            if (!src) { page.pendingBackdrop = ""; page.front = -1; return }
            if (src === page.pendingBackdrop && page.front >= 0) return
            page.pendingBackdrop = src
            var back = page.front === 0 ? backB : backA
            if (back === backA) page.srcA = src; else page.srcB = src
            // Already loaded there (back to a title seen before): no change
            // of status will come, so show it now.
            if (back.status === Image.Ready && String(back.source) === src) page.front = back === backA ? 0 : 1
        }
    }

    // Staying on a title: the one after it is looked at too.
    Timer {
        interval: 3000
        running: page.visible && !Theme.nav.playing && !heroTimer.running && page.nextUp !== null && page.hero === page.focused
        onTriggered: trailer.ahead(page.nextUp)
    }

    // The trailer, in the picture's place, a second after landing on a title
    // or as soon as it is loaded. The whole screen, behind the title's text
    // and the rows; on Android TV beside the text, over the picture.
    BackTrailer {
        id: trailer
        anchors.fill: parent
        delay: 600      // + the 400 ms before it
        covered: page.height - heroArea.height - (page.cinema ? page.height * 0.3 : -Theme.px(70))
        keepWeb: !Theme.nav.playing && Qt.application.state === Qt.ApplicationActive
        allowed: Settings.values.heroTrailer !== false && !page.tv && page.visible && !Theme.nav.playing
                 // Android's player is on top of everything: only while the
                 // page has the remote (no menu or question open).
                 && (!web || (page.activeFocus && Qt.application.state === Qt.ApplicationActive))
        webArea: webPlace
        function later(it) { start(it) }
    }
    Item {
        id: webPlace
        anchors { right: parent.right; top: parent.top }
        // A bit wider than 16:9: what is over is cut at the top and bottom.
        width: Math.round(parent.width * 0.6); height: Math.round(Math.min(heroArea.height, width * 9 / 16))
    }
    // Over the trailer: darker towards the bottom, so the rows read well
    // (and only down there while they are down there).
    Rectangle {
        anchors.fill: parent
        visible: page.fullTrailer
        gradient: Gradient {
            GradientStop { position: 0.0; color: "#000c0d13" }
            GradientStop { position: page.cinema ? 0.6 : 0.45; color: "#200c0d13"; Behavior on position { NumberAnimation { duration: Theme.slow } } }
            GradientStop { position: page.cinema ? 0.9 : 0.7; color: "#b00c0d13"; Behavior on position { NumberAnimation { duration: Theme.slow } } }
            GradientStop { position: 1.0; color: "#f00c0d13" }
        }
        // (The hero's own fade, below, carried on down to the bottom.)
        Rectangle {
            anchors { fill: parent; topMargin: heroArea.height }
            gradient: SideFade {}
        }
    }
    component SideFade: Gradient {
        orientation: Gradient.Horizontal
        GradientStop { position: 0.0; color: "#f80c0d13" }
        GradientStop { position: 0.38; color: "#c00c0d13" }
        GradientStop { position: 0.7; color: "#200c0d13" }
        GradientStop { position: 1.0; color: "#000c0d13" }
    }

    Item {
        id: heroArea
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: parent.height * (page.tv ? 0.46 : 0.56)
        clip: true
        visible: !Theme.phone

        Image {
            id: backA
            source: Theme.seen(page, page.srcA)
            // The band is wide and short: rather than the middle of the
            // picture, show a little higher up (where faces usually are).
            width: parent.width
            height: implicitWidth > 0 ? Math.max(parent.height, width * implicitHeight / implicitWidth) : parent.height
            y: -(height - parent.height) * 0.3
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: 1280
            opacity: page.front === 0 && status === Image.Ready && !page.fullTrailer ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.slow } }
            onStatusChanged: {
                if (String(source) !== page.pendingBackdrop) return
                if (status === Image.Ready) page.front = 0
                else if (status === Image.Error) page.front = -1     // not the last title's
            }
        }
        Image {
            id: backB
            source: Theme.seen(page, page.srcB)
            width: parent.width
            height: implicitWidth > 0 ? Math.max(parent.height, width * implicitHeight / implicitWidth) : parent.height
            y: -(height - parent.height) * 0.3
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: 1280
            opacity: page.front === 1 && status === Image.Ready && !page.fullTrailer ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.slow } }
            onStatusChanged: {
                if (String(source) !== page.pendingBackdrop) return
                if (status === Image.Ready) page.front = 1
                else if (status === Image.Error) page.front = -1     // not the last title's
            }
        }
        // A channel has a logo rather than a picture.
        Image {
            anchors { right: parent.right; rightMargin: Theme.px(120); verticalCenter: parent.verticalCenter; verticalCenterOffset: -Theme.px(20) }
            width: parent.width * 0.3; height: parent.height * 0.5
            source: page.tv && page.hero && !page.hero.background ? (page.hero.poster || page.hero.logo || "") : ""
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            sourceSize.height: Math.round(height)
            opacity: status === Image.Ready ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        }
        // Fades so the text is readable and the picture melts into the page.
        Rectangle {
            anchors.fill: parent
            gradient: SideFade {}
        }
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: parent.height * 0.5
            // Off while the trailer plays: it carries on under the rows.
            opacity: page.fullTrailer ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: Theme.slow } }
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#000c0d13" }
                GradientStop { position: 1.0; color: Theme.bg }
            }
        }
        Rectangle {
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: Theme.px(150)
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#c00c0d13" }
                GradientStop { position: 1.0; color: "#000c0d13" }
            }
        }

        Column {
            id: heroText
            // With a larger interface size: higher up, and then a little
            // smaller, never down onto the dots and the rows.
            readonly property real room: heroArea.height - Theme.px(page.featured.length > 1 ? 124 : 80)
            anchors { left: parent.left; leftMargin: Theme.px(70); top: parent.top
                      topMargin: Math.max(Theme.px(36), Math.min(Theme.px(page.tv ? 80 : 150), room - height)) }
            width: parent.width * 0.42
            transformOrigin: Item.TopLeft
            scale: Math.min(1, (room - Theme.px(36)) / Math.max(1, height))
            spacing: Theme.px(16)
            opacity: page.hero ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.normal } }

            // The title's logo (its name while there is none).
            Item {
                width: parent.width
                height: Theme.px(150)
                Image {
                    id: heroLogo
                    anchors { left: parent.left; bottom: parent.bottom }
                    width: Math.min(parent.width * 0.85, Theme.px(560)); height: parent.height
                    source: page.tv ? "" : Theme.logoOf(page.hero)
                    fillMode: Image.PreserveAspectFit
                    horizontalAlignment: Image.AlignLeft
                    verticalAlignment: Image.AlignBottom
                    asynchronous: true
                    sourceSize.height: 300
                    opacity: status === Image.Ready ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Theme.normal } }
                }
                Text {
                    textFormat: Text.PlainText
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                    visible: heroLogo.status !== Image.Ready
                    text: page.hero ? (page.hero.name || "") : ""
                    color: Theme.text
                    font.pixelSize: Theme.fontTitle
                    font.bold: true
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
            }
            Row {
                spacing: Theme.px(22)
                Repeater {
                    model: {
                        var h = page.hero
                        if (!h) return []
                        var parts = []
                        if (h.genres && h.genres.length) parts.push(page.genreName(h.genres[0]))
                        if (h.releaseInfo) parts.push(String(h.releaseInfo))
                        if (h.type) parts.push(h.type === "movie" ? I18n.s.movie : h.type === "series" ? I18n.s.show : I18n.s.tv)
                        if (h.videoTitle) parts.push(h.videoTitle)
                        return parts
                    }
                    Text {
                        textFormat: Text.PlainText
                        required property string modelData
                        text: modelData
                        color: "#e6e6ee"
                        font.pixelSize: Theme.fontNormal
                    }
                }
                // IMDb rating, as a small badge.
                Rectangle {
                    visible: !!(page.hero && page.hero.imdbRating)
                    anchors.verticalCenter: parent.verticalCenter
                    width: rating.implicitWidth + Theme.px(18); height: rating.implicitHeight + Theme.px(6)
                    radius: Theme.px(6)
                    color: "#26ffffff"
                    border.color: "#40ffffff"; border.width: 1
                    Text {
                        textFormat: Text.PlainText
                        id: rating
                        anchors.centerIn: parent
                        text: page.hero ? "★ " + (page.hero.imdbRating || "") : ""
                        color: "#fbbf24"
                        font.pixelSize: Theme.fontSmall; font.bold: true
                    }
                }
            }
            Text {
                textFormat: Text.PlainText
                // Android TV: beside the trailer, not under it.
                width: trailer.web ? webPlace.x + webPlace.width * 0.06 - heroText.x : parent.width
                text: page.heroDescription || (page.hero ? (page.hero.description || "") : "")
                color: "#d8d8e2"
                font.pixelSize: Theme.fontNormal
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                elide: Text.ElideRight
                lineHeight: 1.15
            }
        }

        // The slide show's place: one dot each, the current one long.
        Row {
            visible: page.featured.length > 1 && page.atTop
            anchors { left: heroText.left; bottom: parent.bottom; bottomMargin: Theme.px(96) }
            spacing: Theme.px(10)
            Repeater {
                model: page.featured.length
                Rectangle {
                    required property int index
                    width: index === page.slide ? Theme.px(34) : Theme.px(10); height: Theme.px(10); radius: height / 2
                    color: index === page.slide ? "white" : "#70ffffff"
                    Behavior on width { NumberAnimation { duration: Theme.normal } }
                }
            }
        }
        // Playing: a small word in the corner.
        Text {
            textFormat: Text.PlainText
            visible: page.fullTrailer
            anchors { right: parent.right; rightMargin: Theme.px(60); bottom: parent.bottom; bottomMargin: Theme.px(96) }
            text: "▶ Trailer"
            color: "#d0ffffff"
            font.pixelSize: Theme.fontSmall; font.bold: true
            style: Text.Raised; styleColor: "#80000000"
        }
    }

    // The slide show under focus: ← → change title, OK opens it.
    FocusScope {
        id: heroNav
        visible: !Theme.phone
        focus: !Theme.phone && !page.tv
        anchors { left: parent.left; top: heroArea.top; right: parent.right; bottom: heroArea.bottom; bottomMargin: Theme.px(70) }
        // Focused: a line under the title's text.
        Rectangle {
            x: heroText.x; y: heroText.y + heroText.height * heroText.scale + Theme.px(16)
            width: heroNav.activeFocus ? Theme.px(120) : 0
            height: Theme.px(4); radius: height / 2
            color: Theme.accent
            Behavior on width { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
        }
        Keys.onLeftPressed: (event) => {
            if (page.slide > 0) page.showSlide(page.slide - 1)
            else event.accepted = false          // to the menu
        }
        Keys.onRightPressed: page.showSlide(page.slide + 1)
        Keys.onUpPressed: if (bell.visible) bell.forceActiveFocus()
        Keys.onDownPressed: rowsView.forceActiveFocus()
        Keys.onReturnPressed: if (page.hero) Theme.nav.openItem(page.hero)
        Keys.onEnterPressed: if (page.hero) Theme.nav.openItem(page.hero)
        MouseArea { anchors.fill: parent; onClicked: if (page.hero) Theme.nav.openItem(page.hero) }
    }

    // ------------------------------------------------------------ rows

    // ------------------------------------------------------------ phone header
    // Upright phone: the name and the chats on top, then the kinds of
    // title as words (the one open underlined), then the slide show and rows.
    Item {
        id: phoneHead
        visible: Theme.phone
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: visible ? brand.height + kinds.height + Theme.px(70) : 0

        Row {
            id: brand
            x: Theme.px(28); y: Theme.px(30)
            spacing: 0
            Image {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.px(64); height: width
                source: "qrc:/PrivaTV/assets/jimmy-logo-small.png"
                sourceSize.width: 128; sourceSize.height: 128
                mipmap: true
            }
            Item { width: Theme.px(16); height: 1 }
            Text { textFormat: Text.PlainText; text: "Jimmy"; color: Theme.text; font.pixelSize: Theme.fontTitle * 0.78; font.bold: true }
            Text { textFormat: Text.PlainText; text: "TV"; color: Theme.accent2; font.pixelSize: Theme.fontTitle * 0.78; font.bold: true }
        }
        // Amigos: chats and what friends recommended, with a count of what is new.
        LineIcon {
            id: chatIcon
            anchors { right: parent.right; rightMargin: Theme.px(30); verticalCenter: brand.verticalCenter }
            width: Theme.px(46); height: width
            name: "chat"; color: Theme.text
            MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(18); onClicked: Theme.nav.openFriends() }
            Rectangle {
                visible: Social.unread > 0
                anchors { right: parent.right; rightMargin: -Theme.px(10); top: parent.top; topMargin: -Theme.px(8) }
                width: Math.max(height, homeUnread.implicitWidth + Theme.px(10)); height: Theme.px(28)
                radius: height / 2
                color: Theme.danger
                Text {
                    textFormat: Text.PlainText
                    id: homeUnread
                    anchors.centerIn: parent
                    text: Social.unread > 9 ? "9+" : Social.unread
                    color: "white"
                    font.pixelSize: Theme.fs(17)
                    font.bold: true
                }
            }
        }
        Row {
            id: kinds
            anchors { left: parent.left; leftMargin: Theme.px(28); top: brand.bottom; topMargin: Theme.px(26) }
            spacing: Theme.px(36)
            Repeater {
                model: [{ key: "home", label: I18n.s.allGenres }, { key: "movies", label: I18n.s.movies },
                        { key: "series", label: I18n.s.series }, { key: "tv", label: I18n.s.tv }, { key: "arcade", label: I18n.s.arcade }]
                       .filter(function(k) { return k.key !== "arcade" || Settings.values.gamesOn !== false })
                Item {
                    required property var modelData
                    readonly property bool on: Theme.nav && Theme.nav.section === modelData.key
                    width: kindText.implicitWidth; height: kindText.implicitHeight + Theme.px(12)
                    Text {
                        textFormat: Text.PlainText
                        id: kindText
                        text: modelData.label
                        color: parent.on ? Theme.text : Theme.dim
                        font.pixelSize: Theme.fontNormal; font.bold: parent.on
                    }
                    Rectangle {
                        anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
                        width: parent.on ? parent.width : 0; height: Theme.px(4); radius: height / 2
                        color: Theme.accent
                    }
                    MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(14); onClicked: if (!parent.on) Theme.nav.selectSection(modelData.key, true) }
                }
            }
        }
    }

    ListView {
        id: rowsView
        Behavior on anchors.topMargin { NumberAnimation { duration: Theme.slow; easing.type: Easing.InOutCubic } }
        // While the trailer plays at the top the rows step down, leaving
        // it most of the screen (just the first row's top peeks in).
        anchors { top: Theme.phone ? phoneHead.bottom : heroArea.bottom; topMargin: Theme.phone ? 0 : (page.cinema ? page.height * 0.3 : -Theme.px(70))
                  left: parent.left; leftMargin: Theme.phone ? Theme.px(24) : Theme.px(60); right: parent.right; bottom: parent.bottom }
        model: page.rows
        focus: Theme.phone || page.tv    // elsewhere: starts on the slide show
        clip: true
        spacing: Theme.px(8)
        cacheBuffer: Theme.px(700)
        boundsBehavior: Flickable.StopAtBounds
        keyNavigationEnabled: true
        // Phone: moved by the finger only (the slide show on top stays in view).
        highlightRangeMode: Theme.phone ? ListView.NoHighlightRange : ListView.ApplyRange
        preferredHighlightBegin: Theme.px(10)
        preferredHighlightEnd: Theme.px(400)
        highlightMoveDuration: Theme.normal
        highlightMoveVelocity: -1
        topMargin: Theme.px(Theme.phone ? 14 : 20)
        // Phone: the slide show is the top of the list and scrolls with it.
        // Until the finger moves the list it stays at its top, whatever
        // arrives (the slide show comes after the rows, and hid above them).
        header: Theme.phone ? phoneHero : null
        property bool moved: false
        onMovementStarted: moved = true
        onContentHeightChanged: toTop()
        function toTop() { if (Theme.phone && !moved) Qt.callLater(rowsView.goTop) }
        function goTop() { if (!moved) positionViewAtBeginning() }

        delegate: Loader {
            id: rowLoader
            required property var modelData
            required property int index
            width: rowsView.width
            focus: ListView.isCurrentItem
            readonly property bool empty: item ? !!item.empty : true
            sourceComponent: modelData.kind === "genres" ? genreBar : modelData.kind === "tvbar" ? tvBar
                             : modelData.kind === "addon" ? addonName : catalogRow
            // An add-on's name over its catalogs ("empty": ↑↓ pass by it).
            Component {
                id: addonName
                Item {
                    readonly property bool empty: true
                    width: rowsView.width; height: Theme.px(96)
                    Row {
                        anchors { left: parent.left; leftMargin: Theme.px(8); bottom: parent.bottom; bottomMargin: Theme.px(14) }
                        spacing: Theme.px(16)
                        Image {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: status === Image.Ready
                            width: Theme.px(48); height: width
                            source: rowLoader.modelData.logo || ""
                            sourceSize.width: 96; sourceSize.height: 96
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                        }
                        Text {
                            textFormat: Text.PlainText
                            anchors.verticalCenter: parent.verticalCenter
                            text: rowLoader.modelData.name || ""
                            color: Theme.accent2
                            font.pixelSize: Theme.fontLarge * 1.15; font.bold: true
                        }
                    }
                }
            }
            Component {
                id: catalogRow
                CatalogRow {
                    width: rowsView.width
                    descriptor: rowLoader.modelData
                    title: page.rowTitle(rowLoader.modelData)
                    focus: true
                    onItemFocused: (item) => page.setHero(item, nextItem)
                }
            }
        }

        // Skip rows that turned out empty.
        Keys.onDownPressed: (event) => {
            var i = currentIndex + 1
            while (i < count && itemAtIndex(i) && itemAtIndex(i).empty) i++
            if (i < count) currentIndex = i
        }
        Keys.onUpPressed: (event) => {
            var i = currentIndex - 1
            while (i >= 0 && itemAtIndex(i) && itemAtIndex(i).empty) i--
            if (i >= 0) currentIndex = i
            else if (Theme.phone) event.accepted = false
            else if (page.featured.length) heroNav.forceActiveFocus()
            else if (bell.visible) bell.forceActiveFocus()
        }
    }

    // ------------------------------------------------------------ phone slide show
    // A wide picture per title (swipe, or it moves on by itself), its logo,
    // kind and year, and "Ver detalhes". Dots under it.
    Component {
        id: phoneHero
        Item {
            id: ph
            width: rowsView.width
            height: page.featured.length ? heroList.height + dots.height + Theme.px(52) : 0
            visible: page.featured.length > 0
            // It arrives after the rows: show it, unless the user scrolled on.
            onHeightChanged: rowsView.toTop()
            Component.onCompleted: rowsView.toTop()
            ListView {
                id: heroList
                width: parent.width - Theme.px(24)
                height: Math.round(width * (page.tv ? 0.56 : 0.7))
                orientation: ListView.Horizontal
                snapMode: ListView.SnapOneItem
                highlightRangeMode: ListView.StrictlyEnforceRange
                highlightMoveDuration: Theme.slow
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                model: page.featured
                delegate: Item {
                    id: slideItem
                    required property var modelData
                    width: heroList.width; height: heroList.height
                    Rectangle {
                        anchors.fill: parent
                        color: Theme.panel
                        gradient: page.tv ? channelTint : null
                        Gradient {
                            id: channelTint
                            GradientStop { position: 0.0; color: "#3a3460" }
                            GradientStop { position: 1.0; color: "#1a1c2b" }
                        }
                    }
                    // A channel: its logo at the side, as on the TV.
                    Image {
                        visible: page.tv && status === Image.Ready && !slideItem.modelData.background
                        anchors { right: parent.right; rightMargin: Theme.px(30); top: parent.top; topMargin: Theme.px(30) }
                        width: parent.width * 0.4; height: parent.height * 0.42
                        source: page.tv ? (slideItem.modelData.logo || slideItem.modelData.poster || "") : ""
                        fillMode: Image.PreserveAspectFit
                        horizontalAlignment: Image.AlignRight; verticalAlignment: Image.AlignTop
                        asynchronous: true
                        sourceSize.width: 480
                    }
                    Image {
                        anchors.fill: parent
                        source: Theme.seen(page, Theme.backdropOf(slideItem.modelData))
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        sourceSize.width: Math.round(width * Math.min(2, Screen.devicePixelRatio))
                        opacity: status === Image.Ready ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
                    }
                    Rectangle {
                        anchors.fill: parent
                        gradient: Gradient {
                            GradientStop { position: 0.3; color: "#000c0d13" }
                            GradientStop { position: 1.0; color: "#e60c0d13" }
                        }
                    }
                    Column {
                        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: Theme.px(30) }
                        spacing: Theme.px(10)
                        Item {
                            width: parent.width; height: page.tv ? channelName.implicitHeight : Theme.px(84)
                            Image {
                                id: heroLogo
                                height: parent.height; width: Math.min(parent.width * 0.62, implicitWidth * height / Math.max(1, implicitHeight))
                                anchors.bottom: parent.bottom
                                source: page.tv ? "" : Theme.logoOf(slideItem.modelData)
                                fillMode: Image.PreserveAspectFit
                                horizontalAlignment: Image.AlignLeft
                                asynchronous: true
                                visible: status === Image.Ready
                            }
                            Text {
                                textFormat: Text.PlainText
                                id: channelName
                                visible: heroLogo.status !== Image.Ready
                                anchors.bottom: parent.bottom
                                width: parent.width
                                text: slideItem.modelData.name || ""
                                color: "white"
                                font.pixelSize: Theme.fontTitle * 0.72; font.bold: true
                                wrapMode: Text.WordWrap; maximumLineCount: 2; elide: Text.ElideRight
                                style: Text.Raised; styleColor: "#80000000"
                            }
                        }
                        // What is on now and next, or the kind of channel.
                        Text {
                            textFormat: Text.PlainText
                            visible: page.tv && text !== ""
                            width: parent.width
                            text: !page.tv ? "" : (page.minute, Iptv.epgLoaded, page.onNow(slideItem.modelData))
                                  || (slideItem.modelData.genres || []).filter(function(g) { return !!g }).slice(0, 2).map(page.genreName).join("  ·  ")
                            color: "#d8d8e4"
                            font.pixelSize: Theme.fontSmall
                            maximumLineCount: 2; elide: Text.ElideRight
                        }
                        Text {
                            textFormat: Text.PlainText
                            visible: !page.tv
                            text: (slideItem.modelData.type === "series" ? I18n.s.show : I18n.s.movie)
                                  + (slideItem.modelData.releaseInfo || slideItem.modelData.year ? "  ·  " + String(slideItem.modelData.releaseInfo || slideItem.modelData.year).slice(0, 4) : "")
                            color: "#d8d8e4"
                            font.pixelSize: Theme.fontSmall
                        }
                        Rectangle {
                            width: goRow.width + Theme.px(48); height: Theme.px(68)
                            radius: Theme.px(16)
                            color: goArea.pressed ? Qt.darker(Theme.accent, 1.2) : Theme.accent
                            Row {
                                id: goRow
                                anchors.centerIn: parent
                                spacing: Theme.px(8)
                                Text { textFormat: Text.PlainText; text: slideItem.modelData.live ? "▶  " + I18n.s.watchNow : I18n.s.seeDetails; color: "white"; font.pixelSize: Theme.fontSmall * 1.05; font.bold: true; anchors.verticalCenter: parent.verticalCenter }
                                LineIcon { visible: !slideItem.modelData.live; width: Theme.px(24); height: width; name: "chevron"; color: "white"; anchors.verticalCenter: parent.verticalCenter }
                            }
                            MouseArea { id: goArea; anchors.fill: parent; anchors.margins: -Theme.px(8); onClicked: Theme.nav.openItem(slideItem.modelData) }
                        }
                    }
                    // A tap on the picture opens it too.
                    MouseArea { anchors.fill: parent; z: -1; onClicked: Theme.nav.openItem(slideItem.modelData) }
                }
                RoundCorners { radius: Theme.px(26) }
            }
            Row {
                id: dots
                anchors { top: heroList.bottom; topMargin: Theme.px(18); horizontalCenter: heroList.horizontalCenter }
                spacing: Theme.px(10)
                Repeater {
                    model: page.featured.length
                    Rectangle {
                        required property int index
                        readonly property bool on: heroList.currentIndex === index
                        width: on ? Theme.px(30) : Theme.px(12); height: Theme.px(12); radius: height / 2
                        color: on ? Theme.accent : "#4dffffff"
                        Behavior on width { NumberAnimation { duration: Theme.normal } }
                    }
                }
            }
            Timer {
                interval: 7000
                repeat: true
                running: page.visible && !Theme.nav.playing && page.featured.length > 1 && !heroList.moving
                onTriggered: heroList.currentIndex = (heroList.currentIndex + 1) % page.featured.length
            }
        }
    }

    // ------------------------------------------------------------ alerts
    // Small, in the top-right corner of Início: how many alerts there are
    // and the newest one. Up from the first row reaches it; OK opens them
    // in "O meu perfil".
    FocusScope {
        id: bell
        readonly property var inbox: Alerts.inbox
        readonly property var last: inbox.length ? inbox[0] : null
        visible: !Theme.phone && page.filterType === "" && inbox.length > 0 && Settings.values.alertBell !== false
        anchors { right: parent.right; rightMargin: Theme.px(56); top: parent.top; topMargin: Theme.px(36) }
        width: bellRow.width
        height: bellRow.height + Theme.px(14)
        z: 5
        opacity: activeFocus ? 1 : 0.85
        onVisibleChanged: if (!visible && activeFocus) rowsView.forceActiveFocus()

        Row {
            id: bellRow
            spacing: Theme.px(16)
            layoutDirection: Qt.RightToLeft
            // The bell, with a dot while something is new.
            Item {
                width: Theme.px(40); height: width
                anchors.verticalCenter: parent.verticalCenter
                Ink {
                    id: bellIcon
                    anchors.fill: parent
                    color: bell.activeFocus ? "white" : Theme.text
                    filled: true
                    shape: "M .14 .76 Q .26 .63 .26 .46 C .26 .16 .74 .16 .74 .46 Q .74 .63 .86 .76 Z "
                           + "M .59 .84 A .5 .84 .09 0 2 M .56 .17 A .5 .17 .06 0 2"
                }
                Rectangle {
                    visible: Alerts.unread > 0
                    anchors { right: parent.right; top: parent.top; rightMargin: -Theme.px(2) }
                    width: Theme.px(14); height: width; radius: width / 2
                    color: Theme.danger
                    border.width: Theme.px(2); border.color: Theme.bg
                }
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.px(2)
                Text {
                    anchors.right: parent.right
                    text: bell.last ? "<font color='" + Theme.alertTint(bell.last) + "'>"
                                      + (bell.last.kind === "quality" ? I18n.s.alertQualityTitle.replace("%1", bell.last.quality) : I18n.s.alertEpisodeTitle)
                                      + "</font>  " + (bell.last.name || "") : ""
                    textFormat: Text.StyledText
                    color: Theme.text
                    font.pixelSize: Theme.fontSmall; font.bold: true
                    style: Text.Raised; styleColor: "#80000000"
                    width: Math.min(implicitWidth, Theme.px(520))
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignRight
                }
                Text {
                    textFormat: Text.PlainText
                    anchors.right: parent.right
                    text: !bell.last ? "" : (bell.last.kind === "episode" ? Theme.alertDetail(bell.last) + "  ·  " : "")
                                           + Theme.ago(bell.last.at)
                                           + (bell.inbox.length > 1 ? "   " + I18n.s.notifMore.replace("%1", bell.inbox.length - 1) : "")
                    color: Theme.dim
                    font.pixelSize: Theme.fontSmall * 0.9
                    style: Text.Raised; styleColor: "#80000000"
                    width: Math.min(implicitWidth, Theme.px(520))
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignRight
                }
            }
        }
        // Focused: the line under it, like the text buttons.
        Rectangle {
            anchors { right: parent.right; bottom: parent.bottom }
            height: Theme.px(3); radius: height / 2
            width: bell.activeFocus ? bellRow.width : 0
            color: Theme.accent
            Behavior on width { NumberAnimation { duration: Theme.fast * 2; easing.type: Easing.OutCubic } }
        }
        Keys.onDownPressed: page.featured.length ? heroNav.forceActiveFocus() : rowsView.forceActiveFocus()
        Keys.onLeftPressed: (event) => { event.accepted = false }   // to the menu
        Keys.onReturnPressed: Theme.nav.selectSection("profile", true, { tab: "alerts" })
        Keys.onEnterPressed: Theme.nav.selectSection("profile", true, { tab: "alerts" })
    }

    // A row of genres (Todos, Ação, Comédia...): picking one rebuilds the
    // rows below with only that genre, and the choice stays here.
    Component {
        id: genreBar
        FocusScope {
            readonly property bool empty: false
            focus: true
            width: rowsView.width
            height: Theme.px(84)
            ListView {
                id: genreView
                anchors.fill: parent
                orientation: ListView.Horizontal
                focus: true
                spacing: Theme.px(6)
                clip: false
                keyNavigationEnabled: true
                highlightRangeMode: ListView.ApplyRange
                preferredHighlightBegin: Theme.px(60)
                preferredHighlightEnd: width - Theme.px(200)
                highlightMoveDuration: Theme.normal
                model: [""].concat(page.genreList)
                currentIndex: Math.max(0, model.indexOf(page.genre))
                delegate: TvButton {
                    required property var modelData
                    required property int index
                    text: modelData === "" ? I18n.s.allGenres : page.genreName(modelData)
                    selected: page.genre === modelData
                    focus: ListView.isCurrentItem
                    onClicked: page.pickGenre(modelData)
                }
            }
        }
    }
    // TV: the last channel, the whole list and the guide (or, with no
    // channels yet, where to add them).
    Component {
        id: tvBar
        FocusScope {
            id: bar
            readonly property bool empty: false
            readonly property bool any: Iptv.channelCount > 0
            focus: true
            width: rowsView.width
            height: buttons.height + (hint.visible ? hint.height + Theme.px(20) : 0) + Theme.px(24)
            Row {
                id: buttons
                spacing: Theme.px(6)
                TvButton {
                    id: lastBtn
                    readonly property string last: Settings.values.tvLast || ""
                    visible: bar.any && last !== ""
                    text: "▶  " + last
                    onClicked: Theme.nav.playChannel({ name: last, group: "" })
                    KeyNavigation.right: listBtn
                }
                TvButton {
                    id: listBtn
                    focus: true
                    text: bar.any ? "≡  " + I18n.s.allChannels : I18n.s.settings
                    onClicked: bar.any ? Theme.nav.openChannels("") : Theme.nav.selectSection("settings", true)
                    KeyNavigation.right: guideBtn
                    Keys.onLeftPressed: (event) => { if (lastBtn.visible) lastBtn.forceActiveFocus(); else event.accepted = false }
                }
                TvButton {
                    id: guideBtn
                    text: bar.any ? "▦  " + I18n.s.tvGuide : I18n.s.addons
                    onClicked: bar.any ? Theme.nav.openChannels("", true) : Theme.nav.selectSection("addons", true)
                    KeyNavigation.left: listBtn
                }
            }
            Text {
                textFormat: Text.PlainText
                id: hint
                visible: !bar.any
                anchors { top: buttons.bottom; topMargin: Theme.px(16); left: parent.left; leftMargin: Theme.px(8) }
                width: parent.width - Theme.px(60)
                text: Iptv.loading ? I18n.s.loading : I18n.s.noChannels + " " + I18n.s.noChannelsHint
                color: Theme.dim; font.pixelSize: Theme.fontNormal
                wrapMode: Text.WordWrap
            }
        }
    }
    function pickGenre(g) {
        if (g === genre) return
        genre = g
        build()
        rowsView.moved = false
        rowsView.currentIndex = 0
        rowsView.toTop()
        Qt.callLater(function() { rowsView.forceActiveFocus() })
    }

    Text {
        textFormat: Text.PlainText
        anchors.centerIn: parent
        visible: page.rows.length === 0
        text: I18n.s.noResults
        color: Theme.dim
        font.pixelSize: Theme.fontLarge
    }
}
