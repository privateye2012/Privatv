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
        function onAddonsChanged() { page.build() }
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

    property string pendingBackdrop: ""
    property int front: 0
    property var focused: null
    function setHero(item) {
        focused = item
        if (!hero) hero = item
        heroTimer.restart()
    }
    Timer {
        id: heroTimer
        interval: 650   // change only after the user stops moving
        onTriggered: {
            page.hero = page.focused
            page.heroDescription = ""
            var h = page.hero
            if (h && h.id) Tmdb.describe(h.type, h.id, h.description || "", function(t) { if (t && page.hero === h) page.heroDescription = t })
            var src = page.hero ? (page.hero.background || "") : ""
            if (!src || src === page.pendingBackdrop) return
            page.pendingBackdrop = src
            if (page.front === 0) backB.source = src
            else backA.source = src
        }
    }

    Item {
        id: heroArea
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: parent.height * 0.48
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
            sourceSize.width: 960
            opacity: page.front === 0 && status === Image.Ready ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.normal } }
            onStatusChanged: if (status === Image.Ready && String(source) === page.pendingBackdrop) page.front = 0
        }
        Image {
            id: backB
            // The band is wide and short: rather than the middle of the
            // picture, show a little higher up (where faces usually are).
            width: parent.width
            height: implicitWidth > 0 ? Math.max(parent.height, width * implicitHeight / implicitWidth) : parent.height
            y: -(height - parent.height) * 0.3
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: 960
            opacity: page.front === 1 && status === Image.Ready ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.normal } }
            onStatusChanged: if (status === Image.Ready && String(source) === page.pendingBackdrop) page.front = 1
        }
        // Fades so the text is readable and the image melts into the page.
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "#f20c0d13" }
                GradientStop { position: 0.55; color: "#800c0d13" }
                GradientStop { position: 1.0; color: "#000c0d13" }
            }
        }
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: parent.height * 0.6
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#000c0d13" }
                GradientStop { position: 1.0; color: Theme.bg }
            }
        }

        Column {
            id: heroText
            anchors { left: parent.left; leftMargin: Theme.px(70); top: parent.top; topMargin: Theme.px(70) }
            width: parent.width * 0.5
            spacing: Theme.px(14)
            opacity: page.hero ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.normal } }

            Text {
                width: parent.width
                text: page.hero ? (page.hero.name || "") : ""
                color: Theme.text
                font.pixelSize: Theme.fontTitle
                font.bold: true
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            Text {
                text: {
                    if (!page.hero) return ""
                    var parts = []
                    if (page.hero.releaseInfo) parts.push(page.hero.releaseInfo)
                    if (page.hero.imdbRating) parts.push("★ " + page.hero.imdbRating)
                    if (page.hero.type) parts.push(page.hero.type === "movie" ? I18n.s.movie : I18n.s.show)
                    if (page.hero.videoTitle) parts.push(page.hero.videoTitle)
                    return parts.join("   ·   ")
                }
                color: Theme.accent2
                font.pixelSize: Theme.fontNormal
            }
            Text {
                width: parent.width
                text: page.heroDescription || (page.hero ? (page.hero.description || "") : "")
                color: "#d0d0dc"
                font.pixelSize: Theme.fontNormal
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                elide: Text.ElideRight
                lineHeight: 1.15
            }
        }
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
        focus: true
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
            else if (bell.visible) bell.forceActiveFocus()
            else event.accepted = false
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
