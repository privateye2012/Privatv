import QtQuick
import PrivaTV
import PrivaTV.Core

// Details of a movie or series: backdrop, synopsis, play / trailer /
// favourite buttons and, for series, seasons and episodes.
FocusScope {
    id: page
    property var preview: ({})
    property var meta: preview
    property bool loaded: false
    property var trailer: null          // {key, language, kind, subs}
    property string localDescription: ""  // synopsis in the chosen language
    property var seasons: []
    property int seasonIndex: 0
    property var episodes: []
    readonly property bool isSeries: (meta.type || preview.type) === "series"
    readonly property var resumeEntry: {
        var list = Library.continueWatching
        for (var i = 0; i < list.length; ++i)
            if (list[i].id === preview.id) return list[i]
        return null
    }

    Component.onCompleted: {
        Addons.loadMeta(preview.type, preview.id, function(m) {
            if (m) page.meta = m
            page.loaded = true
            page.buildSeasons()
            page.findTrailer()
            Tmdb.describe(page.meta.type, page.meta.id, page.meta.description || "", function(t) { if (t) page.localDescription = t })
        })
        if (isSeries) playBtn.forceActiveFocus()
        else sourceRow.forceActiveFocus()
    }

    function buildSeasons() {
        if (!isSeries || !meta.videos) return
        var set = {}
        for (var i = 0; i < meta.videos.length; ++i)
            set[meta.videos[i].season || 0] = true
        var s = Object.keys(set).map(Number).sort(function(a, b) {
            if (a === 0) return 1
            if (b === 0) return -1
            return a - b
        })
        seasons = s
        // Open the season the user was watching, otherwise the first.
        var start = 0
        if (resumeEntry) {
            var parts = String(resumeEntry.videoId).split(":")
            var idx = s.indexOf(Number(parts[parts.length - 2]))
            if (idx >= 0) start = idx
        }
        selectSeason(start)
    }

    // Minutes of each episode (TMDB), {episodeNumber: minutes}.
    property var epRuntimes: ({})
    function epMinutes(v) {
        var m = epRuntimes[String(v.episode || v.number || "")] || v.runtime || meta.runtime || ""
        if (typeof m === "number") return m + " min"
        return String(m)
    }
    function toggleEpisodeSeen(v) {
        var seen = Library.isWatched(page.preview.id, v.id)
        Library.setWatched(page.meta, v.id, !seen)
        Theme.nav.toast((seen ? I18n.s.episodeUnseen : I18n.s.episodeSeen).replace("%1", episodeLabel(v)))
    }

    function selectSeason(i) {
        if (!seasons.length) return
        seasonIndex = (i + seasons.length) % seasons.length
        var n = seasons[seasonIndex]
        epRuntimes = ({})
        Tmdb.episodeRuntimes(meta.id, n, function(m) { if (page.seasons[page.seasonIndex] === n) page.epRuntimes = m || ({}) })
        episodes = meta.videos.filter(function(v) { return (v.season || 0) === n })
                              .sort(function(a, b) { return (a.episode || a.number || 0) - (b.episode || b.number || 0) })
    }

    function findTrailer() {
        var year = String(meta.releaseInfo || meta.year || meta.released || "").substring(0, 4)
        Tmdb.trailer(meta.type, meta.id, meta.name || "", year, function(t) {
            if (t) { page.trailer = t; return }
            // Nothing dubbed or subtitled: the add-on's trailer (English),
            // with YouTube's automatic subtitles in the chosen language.
            var en = Tmdb.language().indexOf("en") === 0
            var ts = meta.trailerStreams || []
            var key = ts.length && ts[0].ytId ? ts[0].ytId : (meta.trailers && meta.trailers.length ? meta.trailers[0].source : "")
            if (key) page.trailer = { key: key, language: "en", kind: "", subs: !en }
        })
    }
    function trailerLabel() {
        var t = page.trailer
        if (!t) return "Trailer"
        var parts = String(t.language || "").split("-")
        var code = (parts.length > 1 ? parts[1] : parts[0]).toUpperCase()
        if (t.subs) return "Trailer (" + code + " · " + I18n.s.trailerAutoSubs + ")"
        if (t.kind === "dub") return "Trailer (" + code + " · " + I18n.s.trailerDub + ")"
        if (t.kind === "sub") return "Trailer (" + code + " · " + I18n.s.trailerSub + ")"
        return "Trailer (" + code + ")"
    }

    function episodeLabel(v) {
        return "T" + (v.season || 0) + "E" + (v.episode || v.number || 0) + " · " + (v.title || v.name || "")
    }

    function playMain() {
        if (resumeEntry && isSeries) {
            Theme.nav.openStreams(meta, resumeEntry.videoId, resumeEntry.videoTitle)
        } else if (isSeries) {
            if (episodes.length) Theme.nav.openStreams(meta, episodes[0].id, episodeLabel(episodes[0]))
        } else {
            Theme.nav.openStreams(meta, meta.id, meta.name)
        }
    }

    function playTrailer() {
        if (!trailer) return
        Theme.nav.play({
            url: "https://www.youtube.com/watch?v=" + trailer.key,
            title: "Trailer · " + (meta.name || ""),
            isTrailer: true,
            trailerSubs: !!trailer.subs
        })
    }

    // ------------------------------------------------------------ backdrop

    Image {
        id: backdrop
        anchors.fill: parent
        anchors.leftMargin: -Theme.px(100)
        source: meta.background || preview.background || ""
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        sourceSize.width: 1280
        opacity: status === Image.Ready ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }
    }
    Rectangle {
        anchors.fill: backdrop
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: "#fa0c0d13" }
            GradientStop { position: 0.5; color: "#c00c0d13" }
            GradientStop { position: 1.0; color: page.isSeries ? "#e00c0d13" : "#300c0d13" }
        }
    }
    Rectangle {
        anchors { left: backdrop.left; right: backdrop.right; bottom: parent.bottom }
        height: parent.height * 0.35
        gradient: Gradient {
            GradientStop { position: 0.0; color: "#000c0d13" }
            GradientStop { position: 1.0; color: Theme.bg }
        }
    }

    // ------------------------------------------------------------ info

    Column {
        id: info
        anchors { left: parent.left; leftMargin: Theme.px(70); top: parent.top; topMargin: Theme.px(90) }
        width: page.isSeries ? parent.width * 0.46 : parent.width * 0.55
        spacing: Theme.px(22)

        // Slides in from the left when the page opens.
        opacity: 0
        transform: Translate { id: slide; x: -Theme.px(40) }
        Component.onCompleted: { opacity = 1; slide.x = 0 }
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }

        Image {
            id: logo
            source: meta.logo || ""
            visible: status === Image.Ready
            asynchronous: true
            fillMode: Image.PreserveAspectFit
            width: Math.min(parent.width, Theme.px(560))
            height: Theme.px(150)
            sourceSize.height: Theme.px(150)
            horizontalAlignment: Image.AlignLeft
        }
        Text {
            visible: !logo.visible
            width: parent.width
            text: meta.name || ""
            color: Theme.text
            font.pixelSize: Theme.fontTitle
            font.bold: true
            wrapMode: Text.WordWrap
        }
        Text {
            text: {
                var parts = []
                if (meta.releaseInfo || meta.year) parts.push(meta.releaseInfo || meta.year)
                if (meta.runtime) parts.push(page.isSeries ? I18n.s.perEpisode.replace("%1", meta.runtime) : meta.runtime)
                if (meta.imdbRating) parts.push("★ " + meta.imdbRating)
                if (meta.genres && meta.genres.length) parts.push(meta.genres.slice(0, 3).join(", "))
                return parts.join("   ·   ")
            }
            color: Theme.accent2
            font.pixelSize: Theme.fontNormal
        }
        Text {
            width: parent.width
            text: page.localDescription || meta.description || (page.loaded ? I18n.s.noDescription : I18n.s.loading)
            color: "#dcdce6"
            font.pixelSize: Theme.fontNormal
            wrapMode: Text.WordWrap
            maximumLineCount: page.isSeries ? 6 : 4
            elide: Text.ElideRight
            lineHeight: 1.2
        }
        Text {
            visible: !!(meta.cast && meta.cast.length)
            width: parent.width
            text: (meta.cast || []).slice(0, 5).join(", ")
            color: Theme.dim
            font.pixelSize: Theme.fontSmall
            elide: Text.ElideRight
        }

        // Series: one clear button to start (or carry on). Movies show
        // their sources right below instead.
        TvButton {
            id: playBtn
            visible: page.isSeries
            primary: true
            icon: "▶"
            text: page.resumeEntry ? I18n.s.resume + " " + String(page.resumeEntry.videoTitle).split(" · ")[0] : I18n.s.play
            focus: page.isSeries
            onClicked: page.playMain()
            Keys.onUpPressed: corner.enter()
            Keys.onRightPressed: if (episodeList.count) episodeList.forceActiveFocus()
            Keys.onDownPressed: if (episodeList.count) episodeList.forceActiveFocus()
        }
    }

    // ------------------------------------------------------------ corner actions
    // Trailer, favourite, watched and "out of Continuar a ver": plain symbols
    // in the top-right corner, read at a glance; the focused one says what OK does.

    Item {
        id: corner
        anchors { right: parent.right; rightMargin: Theme.px(60); top: parent.top; topMargin: Theme.px(44) }
        width: actions.width
        height: actions.height + hint.height + Theme.px(6)
        opacity: page.loaded ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }

        readonly property var items: [trailerAct, favAct, seenAct, dropAct].filter(function(i) { return i.visible })
        function enter() { if (items.length) items[0].forceActiveFocus() }
        function move(from, step) {
            var i = items.indexOf(from) + step
            if (i >= 0 && i < items.length) items[i].forceActiveFocus()
            else if (i < 0 && page.isSeries) playBtn.forceActiveFocus()
        }
        function down() {
            if (!page.isSeries) sourceRow.forceActiveFocus()
            else if (episodeList.count) episodeList.forceActiveFocus()
            else playBtn.forceActiveFocus()
        }
        readonly property Item focused: items.filter(function(i) { return i.activeFocus })[0] || null

        Row {
            id: actions
            anchors.right: parent.right
            spacing: Theme.px(34)

            CornerAction {
                id: trailerAct
                visible: page.trailer !== null
                symbol: "▷"
                caption: "Trailer"
                hint: page.trailerLabel()
                onActivated: page.playTrailer()
            }
            CornerAction {
                id: favAct
                readonly property bool fav: (Library.revision, Library.isFavorite(page.preview.id))
                symbol: fav ? "♥" : "♡"
                on: fav
                onColor: "#ff4d6d"
                caption: I18n.s.favoriteShort
                hint: fav ? I18n.s.favoriteRemove : I18n.s.favoriteAdd
                onActivated: Library.toggleFavorite(page.meta)
            }
            CornerAction {
                id: seenAct
                readonly property bool seen: (Library.revision, Library.isWatched(page.preview.id))
                symbol: "✓"
                on: seen
                onColor: "#4ade80"
                caption: I18n.s.watchedShort
                hint: seen ? I18n.s.watchedUnmark : I18n.s.markWatched
                onActivated: {
                    var mark = !seen
                    Library.setWatched(page.meta, "", mark)
                    if (mark) Theme.nav.toast(I18n.s.watchedDone)
                }
            }
            CornerAction {
                id: dropAct
                visible: !!page.resumeEntry
                symbol: "✕"
                caption: I18n.s.continueShort
                hint: I18n.s.continueRemove
                onActivated: {
                    var was = activeFocus
                    Library.removeProgress(page.preview.id)
                    Theme.nav.toast(I18n.s.continueRemoved)
                    if (was) Qt.callLater(function() { (seenAct.visible ? seenAct : corner.items[0]).forceActiveFocus() })
                }
            }
        }
        Text {
            id: hint
            anchors { right: parent.right; top: actions.bottom; topMargin: Theme.px(6) }
            text: corner.focused ? corner.focused.hint : ""
            color: Theme.text
            font.pixelSize: Theme.fontSmall
            opacity: corner.focused ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.fast } }
        }
    }

    component CornerAction: Item {
        id: act
        property string symbol: ""
        property string caption: ""
        property string hint: ""
        property bool on: false
        property color onColor: Theme.accent2
        signal activated()
        width: Math.max(sym.implicitWidth, cap.implicitWidth)
        height: sym.implicitHeight + cap.implicitHeight + Theme.px(2)
        readonly property bool lit: activeFocus || am.containsMouse

        Text {
            id: sym
            anchors.horizontalCenter: parent.horizontalCenter
            text: act.symbol
            color: act.on ? act.onColor : (act.lit ? Theme.text : "#c8c8d4")
            font.pixelSize: Theme.px(40)
            font.bold: true
            style: Text.Outline; styleColor: "#80000000"
            scale: act.activeFocus ? 1.25 : 1
            Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutBack } }
            Behavior on color { ColorAnimation { duration: Theme.normal } }
        }
        Text {
            id: cap
            anchors { top: sym.bottom; topMargin: Theme.px(2); horizontalCenter: parent.horizontalCenter }
            text: act.caption
            color: act.lit ? Theme.text : Theme.dim
            font.pixelSize: Theme.px(17)
            font.bold: act.activeFocus
        }
        // Thin line under the focused one, instead of a button shape.
        Rectangle {
            anchors { top: cap.bottom; topMargin: Theme.px(4); horizontalCenter: parent.horizontalCenter }
            width: act.activeFocus ? cap.implicitWidth : 0
            height: Theme.px(3); radius: height / 2
            color: Theme.focus
            Behavior on width { NumberAnimation { duration: Theme.normal } }
        }
        MouseArea {
            id: am
            anchors.fill: parent
            anchors.margins: -Theme.px(8)
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: { act.forceActiveFocus(); act.activated() }
        }
        Keys.onReturnPressed: act.activated()
        Keys.onEnterPressed: act.activated()
        Keys.onLeftPressed: corner.move(act, -1)
        Keys.onRightPressed: corner.move(act, 1)
        Keys.onDownPressed: corner.down()
    }

    // ------------------------------------------------------------ sources (movies)

    Text {
        visible: !page.isSeries && !!page.resumeEntry
        anchors { left: sourceRow.left; bottom: sourceRow.top; bottomMargin: Theme.px(10) }
        text: page.resumeEntry ? "▶ " + I18n.s.resumeAt + " " + page.clock(page.resumeEntry.position) : ""
        color: Theme.accent2
        font.pixelSize: Theme.fontSmall
    }
    SourceRow {
        id: sourceRow
        visible: !page.isSeries
        enabled: visible
        anchors { left: parent.left; leftMargin: Theme.px(70); right: parent.right }
        // Right under the synopsis (with room for the "continue at" line),
        // never past the bottom of the screen.
        y: Math.min(info.y + info.height + Theme.px(70), page.height - height - Theme.px(40))
        meta: page.meta
        videoId: page.isSeries ? "" : page.preview.id
        videoTitle: page.meta.name || page.preview.name || ""
        Keys.onUpPressed: corner.enter()
    }
    function clock(sec) {
        sec = Math.floor(sec || 0)
        var h = Math.floor(sec / 3600), m = Math.floor(sec % 3600 / 60), s2 = sec % 60
        return (h ? h + ":" + (m < 10 ? "0" : "") : "") + m + ":" + (s2 < 10 ? "0" : "") + s2
    }

    // ------------------------------------------------------------ episodes

    Rectangle {
        id: episodesPanel
        visible: page.isSeries
        anchors { right: parent.right; top: corner.bottom; bottom: parent.bottom; margins: Theme.px(40); topMargin: Theme.px(24) }
        width: parent.width * 0.42
        radius: Theme.px(20)
        color: "#b3161824"
        opacity: page.loaded ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }

        Row {
            id: seasonBar
            anchors { top: parent.top; topMargin: Theme.px(24); horizontalCenter: parent.horizontalCenter }
            spacing: Theme.px(20)
            Text {
                text: "‹"; color: Theme.dim; font.pixelSize: Theme.px(44)
                anchors.verticalCenter: parent.verticalCenter
                MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(12); onClicked: page.selectSeason(page.seasonIndex - 1) }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: page.seasons.length ? (page.seasons[page.seasonIndex] === 0 ? I18n.s.specials
                                             : I18n.s.season + " " + page.seasons[page.seasonIndex]) : ""
                color: Theme.text
                font.pixelSize: Theme.fontLarge
                font.bold: true
            }
            Text {
                text: "›"; color: Theme.dim; font.pixelSize: Theme.px(44)
                anchors.verticalCenter: parent.verticalCenter
                MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(12); onClicked: page.selectSeason(page.seasonIndex + 1) }
            }
        }
        Text {
            anchors { top: seasonBar.bottom; horizontalCenter: parent.horizontalCenter }
            text: page.seasons.length > 1 ? I18n.s.episodeKeys : I18n.s.episodeKeysOne
            color: Theme.dim
            font.pixelSize: Theme.px(16)
        }

        ListView {
            id: episodeList
            anchors { top: seasonBar.bottom; topMargin: Theme.px(40); left: parent.left; right: parent.right; bottom: parent.bottom; margins: Theme.px(16) }
            model: page.episodes
            clip: true
            spacing: Theme.px(10)
            keyNavigationEnabled: true
            highlightMoveDuration: Theme.normal
            highlightRangeMode: ListView.ApplyRange
            preferredHighlightBegin: Theme.px(40)
            preferredHighlightEnd: height - Theme.px(160)
            cacheBuffer: Theme.px(400)
            onModelChanged: currentIndex = 0
            // → on an episode goes to its ✓ (watched); → again: next season.
            property bool onTick: false
            onActiveFocusChanged: if (!activeFocus) onTick = false

            Keys.onLeftPressed: {
                if (onTick) onTick = false
                else if (page.seasons.length > 1) page.selectSeason(page.seasonIndex - 1)
                else playBtn.forceActiveFocus()
            }
            Keys.onUpPressed: {
                if (currentIndex > 0) decrementCurrentIndex()
                else corner.enter()
            }
            Keys.onRightPressed: {
                if (!onTick && count) onTick = true
                else if (page.seasons.length > 1) { onTick = false; page.selectSeason(page.seasonIndex + 1) }
            }

            delegate: Rectangle {
                id: ep
                width: episodeList.width
                height: Theme.px(124)
                radius: Theme.px(12)
                readonly property bool lit: (ListView.isCurrentItem && episodeList.activeFocus) || epMouse.containsMouse
                color: ep.lit ? Theme.panel2 : "transparent"
                border.color: ListView.isCurrentItem && episodeList.activeFocus ? Theme.focus : "transparent"
                border.width: Theme.px(3)
                Behavior on color { ColorAnimation { duration: Theme.fast } }

                Rectangle {
                    id: thumbBox
                    x: Theme.px(10); width: Theme.px(176); height: Theme.px(99)
                    anchors.verticalCenter: parent.verticalCenter
                    color: Theme.panel2
                    radius: Theme.px(8)
                    Image {
                        anchors.fill: parent
                        source: modelData.thumbnail || ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        sourceSize.width: width
                        opacity: status === Image.Ready ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
                    }
                    // Watched episode: darker thumbnail and a green tick.
                    readonly property bool seen: (Library.revision, Library.isWatched(page.preview.id, modelData.id))
                    Rectangle {
                        anchors.fill: parent; radius: parent.radius
                        color: "#99000000"
                        visible: parent.seen
                    }
                    Text {
                        visible: parent.seen
                        anchors { right: parent.right; bottom: parent.bottom; rightMargin: Theme.px(8); bottomMargin: Theme.px(4) }
                        text: "✓"; color: "#4ade80"; font.bold: true; font.pixelSize: Theme.px(26)
                        style: Text.Outline; styleColor: "#b0000000"
                    }
                    Rectangle {
                        readonly property real p: {
                            return page.resumeEntry && page.resumeEntry.videoId === modelData.id
                                   ? page.resumeEntry.position / page.resumeEntry.duration : 0
                        }
                        visible: p > 0
                        anchors.bottom: parent.bottom
                        width: parent.width * p; height: Theme.px(5)
                        color: Theme.accent
                    }
                }
                // ✓ watched, for this episode only.
                Rectangle {
                    id: tick
                    readonly property bool focused: ep.ListView.isCurrentItem && episodeList.activeFocus && episodeList.onTick
                    anchors { right: parent.right; rightMargin: Theme.px(16); verticalCenter: parent.verticalCenter }
                    width: Theme.px(52); height: width; radius: width / 2
                    color: focused ? Theme.focus : thumbBox.seen ? "#264ade80" : "transparent"
                    border.color: focused ? Theme.focus : thumbBox.seen ? "#4ade80" : "#50ffffff"
                    border.width: Theme.px(3)
                    scale: focused ? 1.12 : 1
                    Behavior on scale { NumberAnimation { duration: Theme.fast } }
                    Text {
                        anchors.centerIn: parent
                        text: "✓"
                        color: tick.focused ? "#111" : thumbBox.seen ? "#4ade80" : "#60ffffff"
                        font.pixelSize: Theme.px(28); font.bold: true
                    }
                    MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(6); z: 2; onClicked: page.toggleEpisodeSeen(modelData) }
                }
                Column {
                    anchors { left: thumbBox.right; leftMargin: Theme.px(18); right: tick.left; rightMargin: Theme.px(14); verticalCenter: parent.verticalCenter }
                    spacing: Theme.px(6)
                    Item {
                        width: parent.width
                        height: epTitle.implicitHeight
                        Text {
                            id: epTitle
                            width: parent.width - epMin.implicitWidth - Theme.px(12)
                            text: (modelData.episode || modelData.number || "") + ". " + (modelData.title || modelData.name || "")
                            color: Theme.text
                            font.pixelSize: Theme.fontNormal
                            font.bold: ep.lit
                            elide: Text.ElideRight
                        }
                        Text {
                            id: epMin
                            anchors { right: parent.right; baseline: epTitle.baseline }
                            text: page.epMinutes(modelData)
                            color: Theme.accent2
                            font.pixelSize: Theme.px(18); font.bold: true
                        }
                    }
                    Text {
                        width: parent.width
                        text: modelData.overview || modelData.description || (modelData.released ? String(modelData.released).substring(0, 10) : "")
                        color: Theme.dim
                        font.pixelSize: Theme.px(18)
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                }
                MouseArea {
                    id: epMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        episodeList.currentIndex = index
                        episodeList.forceActiveFocus()
                        Theme.nav.openStreams(page.meta, modelData.id, page.episodeLabel(modelData))
                    }
                }
            }
            function activate() {
                if (currentIndex < 0) return
                var v = page.episodes[currentIndex]
                if (onTick) page.toggleEpisodeSeen(v)
                else Theme.nav.openStreams(page.meta, v.id, page.episodeLabel(v))
            }
            Keys.onReturnPressed: activate()
            Keys.onEnterPressed: activate()
        }
    }
}
