import QtQuick
import PrivaTV
import PrivaTV.Core

// Home, Movies and Series: a large backdrop of the selected title on top
// and catalog rows below, like Stremio's board.
FocusScope {
    id: page
    property string filterType: ""     // "" = everything, "movie", "series"
    property var rows: []
    property var hero: null
    property string heroDescription: ""   // synopsis in the chosen language
    property string genre: ""          // Filmes/Séries: only this genre ("" = all)
    property var genreList: []

    Component.onCompleted: {
        build()
        loadFeatured()
        // Start on the first posters; the genres are one step up.
        if (rows.length > 1 && rows[0].kind === "genres") rowsView.currentIndex = 1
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
        if (d.kind === "newEpisodes") return I18n.s.newEpisodes
        if (d.kind === "because") return I18n.s.becauseWatched.replace("%1", d.name)
        if (d.pickFrom) return I18n.s.picksFrom.arg(d.pickFrom)
        var name = page.catName(d.name)
        if (d.genre) return page.genreName(d.genre) + " · " + name
        if (page.filterType !== "") return name
        var type = d.type === "movie" ? I18n.s.movies : d.type === "series" ? I18n.s.series : d.type
        return name + " · " + type
    }

    function build() {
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
    property int front: 0
    property var focused: null
    property var featured: []          // the slide show
    property int slide: 0
    readonly property bool atTop: heroNav.activeFocus || topTabs.activeFocus
    function setHero(item) {
        focused = item
        if (!hero) hero = item
        heroTimer.restart()
    }
    function showSlide(i) {
        if (!featured.length) return
        slide = (i + featured.length) % featured.length
        focused = featured[slide]
        heroTimer.restart()
    }
    onAtTopChanged: if (atTop && featured.length) showSlide(slide)
    // The slide show: the first catalog of this page.
    function loadFeatured() {
        if (Theme.phone) return
        var cats = Addons.boardCatalogs(filterType, "")
        if (!cats.length) return
        var c = cats[0]
        Addons.loadCatalogGenre(c.addon, c.type, c.id, 0, "", function(list) {
            var withPictures = list.filter(function(m) { return Theme.backdropOf(m) !== "" }).slice(0, 8)
            if (!withPictures.length) return
            var first = !page.featured.length
            page.featured = withPictures
            if (first && (page.atTop || !page.hero)) page.showSlide(0)
        })
    }
    Timer {
        id: slideTimer
        interval: 9000
        repeat: true
        running: page.atTop && page.featured.length > 1 && !trailer.playing && page.visible && !Theme.nav.playing
        onTriggered: page.showSlide(page.slide + 1)
    }

    Timer {
        id: heroTimer
        interval: 650   // change only after the user stops moving
        onTriggered: {
            trailer.stop()
            page.hero = page.focused
            page.heroDescription = ""
            var h = page.hero
            if (h && h.id) Tmdb.describe(h.type, h.id, h.description || "", function(t) { if (t && page.hero === h) page.heroDescription = t })
            trailer.later(h)
            var src = Theme.backdropOf(page.hero)
            if (!src || src === page.pendingBackdrop) return
            page.pendingBackdrop = src
            if (page.front === 0) backB.source = src
            else backA.source = src
        }
    }

    // The trailer, in the picture's place, after a few seconds on a title.
    Item {
        id: trailer
        property var item: null
        property bool playing: false
        readonly property bool allowed: !Theme.phone && Settings.values.heroTrailer !== false && page.visible
                                        && !Theme.nav.playing && Qt.platform.os !== "android"
        onAllowedChanged: if (!allowed) stop()
        function later(it) { item = it; if (allowed && it && it.id) waitTimer.restart() }
        function stop() {
            waitTimer.stop()
            playing = false
            videoLoader.active = false
        }
        Timer {
            id: waitTimer
            interval: 4500
            onTriggered: {
                var it = trailer.item
                if (!it || it !== page.hero || !trailer.allowed) return
                var year = String(it.releaseInfo || it.year || "").substring(0, 4)
                Tmdb.trailer(it.type, it.id, it.name || "", year, function(t) {
                    var key = t ? t.key : ""
                    if (!key && it.trailerStreams && it.trailerStreams.length) key = it.trailerStreams[0].ytId || ""
                    if (!key || it !== page.hero || !trailer.allowed) return
                    videoLoader.url = "https://www.youtube.com/watch?v=" + key
                    videoLoader.active = true
                })
            }
        }
    }

    Item {
        id: heroArea
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: parent.height * 0.56
        clip: true
        visible: !Theme.phone

        Image {
            id: backA
            // The band is wide and short: rather than the middle of the
            // picture, show a little higher up (where faces usually are).
            width: parent.width
            height: implicitWidth > 0 ? Math.max(parent.height, width * implicitHeight / implicitWidth) : parent.height
            y: -(height - parent.height) * 0.3
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: 1280
            opacity: page.front === 0 && status === Image.Ready && !trailer.playing ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.slow } }
            onStatusChanged: if (status === Image.Ready && String(source) === page.pendingBackdrop) page.front = 0
        }
        Image {
            id: backB
            width: parent.width
            height: implicitWidth > 0 ? Math.max(parent.height, width * implicitHeight / implicitWidth) : parent.height
            y: -(height - parent.height) * 0.3
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: 1280
            opacity: page.front === 1 && status === Image.Ready && !trailer.playing ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.slow } }
            onStatusChanged: if (status === Image.Ready && String(source) === page.pendingBackdrop) page.front = 1
        }
        Loader {
            id: videoLoader
            property string url: ""
            active: false
            anchors.fill: parent
            onActiveChanged: if (!active) trailer.playing = false
            sourceComponent: MpvObject {
                anchors.fill: parent
                opacity: videoReady ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Theme.slow } }
                onVideoReadyChanged: if (videoReady) trailer.playing = true
                onEndOfFile: trailer.stop()
                onPlaybackError: trailer.stop()
                Component.onCompleted: {
                    // Light for the box: 720p at most.
                    setProp("ytdl-format", "bestvideo[height<=720][vcodec!*=av01]+bestaudio/best[height<=720]")
                    setProp("volume", 70)
                    play(videoLoader.url)
                }
            }
        }
        // Fades so the text is readable and the picture melts into the page.
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "#f80c0d13" }
                GradientStop { position: 0.38; color: "#c00c0d13" }
                GradientStop { position: 0.7; color: "#200c0d13" }
                GradientStop { position: 1.0; color: "#000c0d13" }
            }
        }
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: parent.height * 0.5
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
            anchors { left: parent.left; leftMargin: Theme.px(70); top: parent.top; topMargin: Theme.px(150) }
            width: parent.width * 0.42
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
                    source: Theme.logoOf(page.hero)
                    fillMode: Image.PreserveAspectFit
                    horizontalAlignment: Image.AlignLeft
                    verticalAlignment: Image.AlignBottom
                    asynchronous: true
                    sourceSize.height: 300
                    opacity: status === Image.Ready ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Theme.normal } }
                }
                Text {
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
                        if (h.type) parts.push(h.type === "movie" ? I18n.s.movie : I18n.s.show)
                        if (h.videoTitle) parts.push(h.videoTitle)
                        return parts
                    }
                    Text {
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
                        id: rating
                        anchors.centerIn: parent
                        text: page.hero ? "★ " + (page.hero.imdbRating || "") : ""
                        color: "#fbbf24"
                        font.pixelSize: Theme.fontSmall; font.bold: true
                    }
                }
            }
            Text {
                width: parent.width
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
            visible: trailer.playing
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
        focus: !Theme.phone
        anchors { left: parent.left; top: heroArea.top; right: parent.right; bottom: heroArea.bottom; bottomMargin: Theme.px(70) }
        // Focused: a line under the title's text.
        Rectangle {
            x: heroText.x; y: heroText.y + heroText.height + Theme.px(16)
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
        Keys.onUpPressed: topTabs.forceActiveFocus()
        Keys.onDownPressed: rowsView.forceActiveFocus()
        Keys.onReturnPressed: if (page.hero) Theme.nav.openItem(page.hero)
        Keys.onEnterPressed: if (page.hero) Theme.nav.openItem(page.hero)
        MouseArea { anchors.fill: parent; onClicked: if (page.hero) Theme.nav.openItem(page.hero) }
    }

    // Início, Filmes, Séries, TV, Jogos: words along the top.
    FocusScope {
        id: topTabs
        visible: !Theme.phone
        x: Theme.px(70); y: Theme.px(44)
        width: tabRow.width; height: tabRow.height
        property int current: Math.max(0, keys.indexOf(Theme.nav ? Theme.nav.section : "home"))
        readonly property var keys: ["home", "movies", "series", "tv", "arcade"]
        onActiveFocusChanged: if (activeFocus) current = Math.max(0, keys.indexOf(Theme.nav.section))
        Row {
            id: tabRow
            spacing: Theme.px(44)
            Repeater {
                model: [I18n.s.home, I18n.s.movies, I18n.s.series, I18n.s.tv, I18n.s.arcade]
                Item {
                    required property string modelData
                    required property int index
                    readonly property bool open: topTabs.keys[index] === (Theme.nav ? Theme.nav.section : "home")
                    readonly property bool lit: topTabs.activeFocus && topTabs.current === index
                    width: tabText.implicitWidth; height: tabText.implicitHeight + Theme.px(14)
                    Text {
                        id: tabText
                        text: modelData
                        color: parent.lit || parent.open ? "white" : "#b0b0c0"
                        font.pixelSize: Theme.fontNormal * 1.08
                        font.bold: parent.open || parent.lit
                        scale: parent.lit ? 1.08 : 1
                        Behavior on scale { NumberAnimation { duration: Theme.fast } }
                    }
                    Rectangle {
                        anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
                        width: parent.lit ? tabText.implicitWidth : parent.open ? Theme.px(22) : 0
                        height: Theme.px(4); radius: height / 2
                        color: parent.lit ? Theme.accent : "white"
                        Behavior on width { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
                    }
                    MouseArea { anchors.fill: parent; onClicked: Theme.nav.selectSection(topTabs.keys[index], true) }
                }
            }
        }
        Keys.onLeftPressed: (event) => {
            if (current > 0) current--
            else event.accepted = false
        }
        Keys.onRightPressed: {
            if (current < keys.length - 1) current++
            else if (bell.visible) bell.forceActiveFocus()
        }
        Keys.onDownPressed: page.featured.length ? heroNav.forceActiveFocus() : rowsView.forceActiveFocus()
        Keys.onReturnPressed: if (keys[current] !== Theme.nav.section) Theme.nav.selectSection(keys[current], true)
                              else heroNav.forceActiveFocus()
        Keys.onEnterPressed: if (keys[current] !== Theme.nav.section) Theme.nav.selectSection(keys[current], true)
                             else heroNav.forceActiveFocus()
    }

    // ------------------------------------------------------------ rows

    // ------------------------------------------------------------ phone header
    // Upright phone: the logo and a search line on top, then the kinds of
    // title as words (the one open underlined), then the rows.
    Item {
        id: phoneHead
        visible: Theme.phone
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: visible ? searchLine.height + kinds.height + Theme.px(56) : 0

        Image {
            id: phoneLogo
            x: Theme.px(24); y: Theme.px(24)
            width: Theme.px(64); height: width
            anchors.verticalCenter: searchLine.verticalCenter
            source: "qrc:/PrivaTV/assets/jimmy-logo.png"
            sourceSize.width: 128; sourceSize.height: 128
            mipmap: true
        }
        Rectangle {
            id: searchLine
            anchors { left: phoneLogo.right; leftMargin: Theme.px(18); right: parent.right; rightMargin: Theme.px(24); top: parent.top; topMargin: Theme.px(24) }
            height: Theme.px(76)
            radius: height / 2
            color: Theme.panel
            border.color: "#26ffffff"; border.width: 1
            Text {
                anchors { left: parent.left; leftMargin: Theme.px(30); verticalCenter: parent.verticalCenter; right: glass.left; rightMargin: Theme.px(12) }
                text: I18n.s.searchAnything
                color: Theme.dim
                font.pixelSize: Theme.fontNormal
                elide: Text.ElideRight
            }
            LineIcon {
                id: glass
                anchors { right: parent.right; rightMargin: Theme.px(26); verticalCenter: parent.verticalCenter }
                width: Theme.px(36); height: width
                name: "search"; color: Theme.text
            }
            MouseArea { anchors.fill: parent; onClicked: Theme.nav.selectSection("search", true) }
        }
        Row {
            id: kinds
            anchors { left: parent.left; leftMargin: Theme.px(24); top: searchLine.bottom; topMargin: Theme.px(26) }
            spacing: Theme.px(34)
            Repeater {
                model: [{ key: "home", label: I18n.s.allGenres }, { key: "movies", label: I18n.s.movies },
                        { key: "series", label: I18n.s.series }, { key: "tv", label: I18n.s.tv }, { key: "arcade", label: I18n.s.arcade }]
                Item {
                    required property var modelData
                    readonly property bool on: Theme.nav && Theme.nav.section === modelData.key
                    width: kindText.implicitWidth; height: kindText.implicitHeight + Theme.px(12)
                    Text {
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
        anchors { top: Theme.phone ? phoneHead.bottom : heroArea.bottom; topMargin: Theme.phone ? 0 : -Theme.px(70)
                  left: parent.left; leftMargin: Theme.phone ? Theme.px(24) : Theme.px(60); right: parent.right; bottom: parent.bottom }
        model: page.rows
        focus: Theme.phone           // the TV starts on the slide show
        clip: true
        spacing: Theme.px(8)
        cacheBuffer: Theme.px(700)
        boundsBehavior: Flickable.StopAtBounds
        keyNavigationEnabled: true
        highlightRangeMode: ListView.ApplyRange
        preferredHighlightBegin: Theme.px(10)
        preferredHighlightEnd: Theme.px(400)
        highlightMoveDuration: Theme.normal
        highlightMoveVelocity: -1
        topMargin: Theme.px(20)

        delegate: Loader {
            id: rowLoader
            required property var modelData
            required property int index
            width: rowsView.width
            focus: ListView.isCurrentItem
            readonly property bool empty: item ? !!item.empty : true
            sourceComponent: modelData.kind === "genres" ? genreBar : catalogRow
            Component {
                id: catalogRow
                CatalogRow {
                    width: rowsView.width
                    descriptor: rowLoader.modelData
                    title: page.rowTitle(rowLoader.modelData)
                    focus: true
                    onItemFocused: (item) => page.setHero(item)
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
            else topTabs.forceActiveFocus()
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
                Canvas {
                    id: bellIcon
                    anchors.fill: parent
                    property color c: bell.activeFocus ? "white" : Theme.text
                    onCChanged: requestPaint()
                    onPaint: {
                        var ctx = getContext("2d"), w = width, h = height
                        ctx.reset()
                        ctx.fillStyle = c
                        ctx.beginPath()
                        ctx.moveTo(w * 0.14, h * 0.76)
                        ctx.quadraticCurveTo(w * 0.26, h * 0.63, w * 0.26, h * 0.46)
                        ctx.bezierCurveTo(w * 0.26, h * 0.16, w * 0.74, h * 0.16, w * 0.74, h * 0.46)
                        ctx.quadraticCurveTo(w * 0.74, h * 0.63, w * 0.86, h * 0.76)
                        ctx.closePath()
                        ctx.fill()
                        ctx.beginPath(); ctx.arc(w * 0.5, h * 0.84, w * 0.09, 0, Math.PI * 2); ctx.fill()
                        ctx.beginPath(); ctx.arc(w * 0.5, h * 0.17, w * 0.06, 0, Math.PI * 2); ctx.fill()
                    }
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
        Keys.onDownPressed: rowsView.forceActiveFocus()
        Keys.onLeftPressed: topTabs.forceActiveFocus()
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
    function pickGenre(g) {
        if (g === genre) return
        genre = g
        build()
        rowsView.currentIndex = 0
        Qt.callLater(function() { rowsView.forceActiveFocus() })
    }

    Text {
        anchors.centerIn: parent
        visible: page.rows.length === 0
        text: I18n.s.noResults
        color: Theme.dim
        font.pixelSize: Theme.fontLarge
    }
}
