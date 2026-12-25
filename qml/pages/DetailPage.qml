import QtQuick
import PrivaTV
import PrivaTV.Core

// Details of a movie or series: backdrop, synopsis, play / trailer /
// favourite buttons and, for series, seasons and episodes.
FocusScope {
    id: page
    property var preview: ({})
    property var meta: preview
    // Alerts about this title, read when the page opens: shown here for this
    // visit and taken off the list (you came to see it).
    property var notices: []
    function takeNotices() {
        var id = preview && preview.id
        if (!id) return
        var mine = Alerts.inbox.filter(function(a) { return a.id === id })
        if (!mine.length) return
        notices = mine
        Alerts.remove(id, "")
    }
    // A series on a TV with a much larger interface size: only what matters
    // (no cast, shorter texts), so the rest can be as large as asked.
    readonly property bool tight: isSeries && !Theme.phone && height < 900 * Theme.u
    property bool loaded: false
    property var trailer: null          // {key, language, kind, subs}
    property var where: []              // [{name, kind, url}]: Netflix, Prime Video...
    // A date as "21 jul 2023" (the month in the chosen language).
    function dateText(iso) {
        var d = new Date(iso)
        if (isNaN(d.getTime())) return ""
        var months = String(I18n.s.monthNames || "").split(",")
        return d.getDate() + " " + (months[d.getMonth()] || "").substring(0, 3).toLowerCase() + " " + d.getFullYear()
    }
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
        takeNotices()
        Addons.loadMeta(preview.type, preview.id, function(m) {
            if (m) page.meta = m
            page.loaded = true
            page.buildSeasons()
            page.findTrailer()
            page.findBackgroundTrailer()
            Addons.whereToWatch(page.meta.type, page.meta.id, function(list) { page.where = list || [] })
            Tmdb.describe(page.meta.type, page.meta.id, page.meta.description || "", function(t) { if (t) page.localDescription = t })
        })
        playBtn.forceActiveFocus()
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
        var target = resumeEntry ? resumeEntry.videoId : (nextUp() || {}).id
        if (target) {
            var parts = String(target).split(":")
            var idx = s.indexOf(Number(parts[parts.length - 2]))
            if (idx >= 0) start = idx
        }
        selectSeason(start)
        // ...and on the episode where you stopped.
        if (target) {
            for (var k = 0; k < episodes.length; ++k)
                if (episodes[k].id === target) {
                    episodeList.currentIndex = k
                    episodeList.positionViewAtIndex(k, ListView.Beginning)
                }
        }
    }

    // Each episode in the chosen language (TMDB): {number: {runtime, name, overview, still}}.
    property var epRuntimes: ({})
    function epInfo(v) { return epRuntimes[String(v.episode || v.number || "")] || ({}) }
    function epMinutes(v) {
        var m = epInfo(v).runtime || v.runtime || meta.runtime || ""
        if (typeof m === "number") return m + " min"
        return String(m)
    }
    // TMDB's title, unless it only says "Episódio 5" and the add-on has a real one.
    function epTitle(v, info) {
        var mine = v.title || v.name || ""
        var t = info && info.name ? info.name : ""
        if (!t || (/^(epis[óo]dio|episode|episodio|épisode)\s*\d+$/i.test(t) && mine && !/^(episode|epis[óo]dio)\s*\d+$/i.test(mine))) t = mine
        return (v.episode || v.number || "") + ". " + t
    }
    function start(videoId, videoTitle, onTv) {
        if (onTv) Theme.nav.sendToTv({ meta: meta, videoId: videoId, videoTitle: videoTitle })
        else Theme.nav.autoPlay(meta, videoId, videoTitle)
    }
    function playEpisode(v, onTv) {
        var name = epTitle(v, epInfo(v)).replace(/^\d+\. /, "")
        if (/^(episode|episódio|episodio|épisode)\s*\d+$/i.test(name)) name = ""
        start(v.id, "T" + (v.season || 0) + "E" + (v.episode || v.number || 0) + (name ? " · " + name : ""), onTv)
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
        Tmdb.episodeInfo(meta.id, n, meta.videos, function(m) { if (page.seasons[page.seasonIndex] === n) page.epRuntimes = m || ({}) })
        episodes = meta.videos.filter(function(v) { return (v.season || 0) === n })
                              .sort(function(a, b) { return (a.episode || a.number || 0) - (b.episode || b.number || 0) })
        episodeList.currentIndex = 0
        episodeList.positionViewAtBeginning()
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

    // Straight to the film / episode: the player picks the best source.
    // The first episode not yet marked as seen (normal seasons first).
    function nextUp() {
        var all = (meta.videos || []).filter(function(v) { return (v.season || 0) > 0 })
        all.sort(function(a, b) { return (a.season - b.season) || ((a.episode || a.number || 0) - (b.episode || b.number || 0)) })
        for (var i = 0; i < all.length; ++i)
            if (!Library.isWatched(page.preview.id, all[i].id)) return all[i]
        return all.length ? all[0] : null
    }
    function playMain(onTv) {
        if (resumeEntry && isSeries) {
            start(resumeEntry.videoId, resumeEntry.videoTitle, onTv)
        } else if (isSeries) {
            var n = nextUp()
            if (n) playEpisode(n, onTv)
        } else {
            start(meta.id, meta.name, onTv)
        }
    }
    // What the main button says: "Continuar · T2E5 · Title · faltam 23 min".
    // The main action: "Ver" / "Continuar" and, under it, what will play.
    function mainTitle() { return resumeEntry ? I18n.s.resume : I18n.s.watchNow }
    function mainDetail() {
        var r = resumeEntry
        var q = Settings.values.quality && Settings.values.quality !== "auto" ? Settings.values.quality : ""
        if (r) {
            var left = I18n.s.minutesLeft.replace("%1", Math.max(1, Math.round((r.duration - r.position) / 60)))
            return (isSeries ? String(r.videoTitle || "") + "  ·  " : "") + left
        }
        if (isSeries) {
            var n = (Library.revision, nextUp())
            if (!n) return ""
            var name = epTitle(n, epInfo(n)).replace(/^\d+\. /, "")
            if (/^(episode|episódio|episodio|épisode)\s*\d+$/i.test(name)) name = ""
            return "T" + (n.season || 1) + "E" + (n.episode || n.number || 1) + (name ? "  ·  " + name : "")
        }
        // Nothing about sources here: the player looks for one when "Ver"
        // is pressed (and only then says if there is none).
        return [meta.runtime || "", q].filter(function(x) { return x }).join("  ·  ")
    }
    function mainProgress() {
        var r = resumeEntry
        return r && r.duration > 0 ? r.position / r.duration : 0
    }

    function playTrailer() {
        if (!trailer) return
        // Android has no yt-dlp: YouTube's player, inside the app. (Others
        // of the title follow, in case one may not be shown here.)
        if (Qt.platform.os === "android") {
            var keys = [trailer.key]
            var more = (meta.trailerStreams || []).map(function(t) { return t.ytId })
                       .concat((meta.trailers || []).map(function(t) { return t.source }))
            for (var i = 0; i < more.length; ++i)
                if (more[i] && keys.indexOf(more[i]) < 0) keys.push(more[i])
            var v = Settings.values
            Theme.nav.playWebTrailer(keys, "Trailer · " + (meta.name || ""),
                                     trailer.subs && v.autoSubs !== false ? [v.subLang, v.subLang2].join(",") : "")
            return
        }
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
        visible: !Theme.phone

        anchors.leftMargin: -Theme.px(100)
        source: Theme.seen(page, meta.background || preview.background || "")
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        sourceSize.width: 1280
        opacity: status === Image.Ready && !bgTrailer.playing ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }
    }
    // After a moment on the page the original (English) trailer plays in the
    // picture's place, behind everything. The Trailer symbol still plays the
    // whole one, in the chosen language, in the player.
    BackTrailer {
        id: bgTrailer
        anchors.fill: backdrop
        delay: 1800
        covered: page.isSeries ? page.height - episodesPanel.y : height * 0.26      // (the episodes; the fade at the bottom)
        allowed: Settings.values.heroTrailer !== false && page.visible && !Theme.nav.playing
    }
    function findBackgroundTrailer() { bgTrailer.start(page.meta) }
    Rectangle {
        anchors.fill: backdrop
        visible: !Theme.phone
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: "#fa0c0d13" }
            GradientStop { position: 0.5; color: "#c00c0d13" }
            GradientStop { position: 1.0; color: page.isSeries ? "#e00c0d13" : "#300c0d13" }
        }
    }
    Rectangle {
        visible: !Theme.phone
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
        visible: !Theme.phone
        // Series: never down onto the seasons and episodes (the page moves
        // up when "Continuar" and its line make it taller).
        anchors { left: parent.left; leftMargin: Theme.px(70); top: parent.top
                  topMargin: page.isSeries ? Math.max(Theme.px(20), Math.min(Theme.px(90), episodesPanel.y - Theme.px(36) - info.height))
                                           : Theme.px(90) }
        width: page.isSeries ? parent.width * 0.46 : parent.width * 0.55
        spacing: Theme.px(page.tight ? 10 : 22)
        // Still too tall (a larger interface size): all of it a little smaller.
        transformOrigin: Item.TopLeft
        scale: Math.min(1, ((page.isSeries ? episodesPanel.y : page.height) - Theme.px(36) - anchors.topMargin) / Math.max(1, height))

        // Slides in from the left when the page opens.
        opacity: 0
        transform: Translate { id: slide; x: -Theme.px(40) }
        Component.onCompleted: { opacity = 1; slide.x = 0 }
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }

        Image {
            id: logo
            source: Theme.logoOf(meta)
            visible: status === Image.Ready
            asynchronous: true
            fillMode: Image.PreserveAspectFit
            width: Math.min(parent.width, Theme.px(560))
            height: Theme.px(150)
            sourceSize.height: Theme.px(150)
            horizontalAlignment: Image.AlignLeft
        }
        Text {
            textFormat: Text.PlainText
            visible: !logo.visible
            width: parent.width
            text: meta.name || ""
            color: Theme.text
            font.pixelSize: Theme.fontTitle
            font.bold: true
            wrapMode: Text.WordWrap
        }
        Text {
            textFormat: Text.PlainText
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
        // Where it is (Netflix, Prime Video...) and, for films, when it is
        // in cinemas and when at home.
        Flow {
            width: parent.width
            spacing: Theme.px(10)
            visible: page.where.length > 0 || (!page.isSeries && !!page.meta.released)
            readonly property bool soon: !!page.meta.released && new Date(page.meta.released).getTime() > Date.now()
            Repeater {
                model: page.where
                PlatformBadge {
                    required property var modelData
                    name: modelData.name
                    size: Theme.px(32)
                }
            }
            // Films: in cinemas, and when it reaches home (digital / DVD).
            PlatformBadge {
                // In cinemas: out (or coming) in the last 4 months and not yet at home.
                visible: !page.isSeries && !!page.meta.released
                         && Date.now() - new Date(page.meta.released).getTime() < 120 * 86400000
                         && (!page.meta.dvdRelease || new Date(page.meta.dvdRelease).getTime() > Date.now())
                name: "cinema"
                size: Theme.px(32)
            }
            Text {
                textFormat: Text.PlainText
                visible: !page.isSeries && !!page.meta.released
                height: Theme.px(32)
                verticalAlignment: Text.AlignVCenter
                text: {
                    var t = (parent.soon ? I18n.s.whereCinemaSoon : I18n.s.whereCinema) + " " + page.dateText(page.meta.released)
                    if (page.meta.dvdRelease && page.meta.dvdRelease !== page.meta.released)
                        t += "   ·   " + I18n.s.whereHome + " " + page.dateText(page.meta.dvdRelease)
                    return t
                }
                color: Theme.dim
                font.pixelSize: Theme.fontSmall
            }
        }
        // "Saiu um episódio novo: T2 E8" — what brought you here.
        Repeater {
            model: page.notices
            Row {
                required property var modelData
                spacing: Theme.px(14)
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.px(12); height: width; radius: width / 2
                    color: Theme.alertTint(modelData)
                }
                Text {
                    textFormat: Text.PlainText
                    id: noticeText
                    text: modelData.kind === "quality" ? I18n.s.notifHereQuality.replace("%1", modelData.quality)
                                                       : I18n.s.notifHereEpisode.replace("%1", Theme.alertDetail(modelData))
                    color: Theme.text
                    font.pixelSize: Theme.fontNormal; font.bold: true
                }
                Text {
                    textFormat: Text.PlainText
                    anchors.baseline: noticeText.baseline
                    text: "·  " + Theme.ago(modelData.at)
                    color: Theme.dim
                    font.pixelSize: Theme.fontSmall
                }
            }
        }
        Text {
            textFormat: Text.PlainText
            width: parent.width
            text: page.localDescription || meta.description || (page.loaded ? I18n.s.noDescription : I18n.s.loading)
            color: "#dcdce6"
            font.pixelSize: Theme.fontNormal
            wrapMode: Text.WordWrap
            maximumLineCount: page.tight ? 1 : page.isSeries ? (page.resumeEntry || page.notices.length ? 2 : 3) : 4
            elide: Text.ElideRight
            lineHeight: 1.2
        }
        // The cast and, for series, how many seasons (small, in yellow).
        Row {
            width: parent.width
            spacing: Theme.px(14)
            // (not the children's visible: it follows this one's)
            visible: !page.tight && ((page.isSeries && seasonCount.n > 0) || !!(meta.cast && meta.cast.length))
            Text {
                textFormat: Text.PlainText
                id: seasonCount
                readonly property int n: page.seasons.filter(function(x) { return x > 0 }).length
                visible: page.isSeries && n > 0
                text: n === 1 ? I18n.s.seasonsOne : I18n.s.seasonsMany.replace("%1", n)
                color: "#fbbf24"
                font.pixelSize: Theme.fontSmall; font.bold: true
            }
            Text {
                textFormat: Text.PlainText
                id: castText
                visible: !!(meta.cast && meta.cast.length)
                width: parent.width - (page.isSeries && seasonCount.n > 0 ? seasonCount.width + parent.spacing : 0)
                text: (meta.cast || []).slice(0, 5).join(", ")
                color: Theme.dim
                font.pixelSize: Theme.fontSmall
                elide: Text.ElideRight
            }
        }

        // Trailer, favourite, later...: symbols in a line, then the action.
        Item {
            id: tvSlot
            width: corner.width
            height: corner.height
        }
        // One clear action to start (or carry on): the player does the rest.
        Row {
            spacing: Theme.px(40)
            PlayAction {
                id: playBtn
                title: page.mainTitle()
                detail: page.mainDetail()
                progress: page.mainProgress()
                focus: true
                onClicked: page.playMain()
                Keys.onUpPressed: corner.enter()
                Keys.onDownPressed: {
                    if (!page.isSeries) return
                    if (page.seasons.length > 1) seasonTabs.forceActiveFocus()
                    else if (episodeList.count) episodeList.forceActiveFocus()
                }
            }
        }
    }

    // ------------------------------------------------------------ corner actions
    // Trailer, favourite, watched and "out of Continuar a ver": plain symbols
    // in the top-right corner, read at a glance; the focused one says what OK does.

    // TV: in a line just above "Ver", like the logo and the synopsis on the left.
    Item {
        id: corner
        visible: !Theme.phone
        parent: tvSlot
        anchors { left: parent.left; top: parent.top }
        width: actions.width
        height: actions.height + hint.height + Theme.px(6)
        opacity: page.loaded ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }

        readonly property var items: [trailerAct, favAct, laterAct, tvAct, shareAct, alertAct, seenAct, dropAct].filter(function(i) { return i.visible })
        function enter() { if (items.length) items[0].forceActiveFocus() }
        function move(from, step) {
            var i = items.indexOf(from) + step
            if (i >= 0 && i < items.length) items[i].forceActiveFocus()
        }
        function down() {
            playBtn.forceActiveFocus()
        }
        readonly property Item focused: items.filter(function(i) { return i.activeFocus })[0] || null

        Row {
            id: actions
            // Phone: the same symbols, under the title in the scrolling page.
            parent: phoneLoader.item ? phoneLoader.item.slot : corner
            anchors.left: parent.left
            spacing: Theme.px(34)
            // Phone: all of them in one line, however many there are.
            transformOrigin: Item.TopLeft
            scale: Theme.phone ? Math.min(1, (page.width - Theme.px(32)) / Math.max(1, width)) : 1

            CornerAction {
                id: trailerAct
                visible: page.trailer !== null
                symbol: "film"
                caption: "Trailer"
                hint: page.trailerLabel()
                onActivated: page.playTrailer()
            }
            CornerAction {
                id: favAct
                readonly property bool fav: (Library.revision, Library.isFavorite(page.preview.id))
                symbol: "heart"
                on: fav
                onColor: "#ff4d6d"
                caption: I18n.s.favoriteShort
                hint: fav ? I18n.s.favoriteRemove : I18n.s.favoriteAdd
                onActivated: Library.toggleFavorite(page.meta)
            }
            CornerAction {
                id: laterAct
                readonly property bool later: (Library.revision, Library.isLater(page.preview.id))
                // Not for what is already being watched.
                visible: later || !page.resumeEntry
                symbol: "clock"
                on: later
                onColor: "#fbbf24"
                caption: I18n.s.laterShort
                hint: later ? I18n.s.laterRemove : I18n.s.laterAdd
                onActivated: if (Library.toggleLater(page.meta)) Theme.nav.toast(I18n.s.laterDone)
            }
            // On a TV that has no JIMMY (its browser, or its own player).
            CornerAction {
                id: tvAct
                visible: System.sendsToTv && !Theme.phone
                symbol: "tv"
                caption: I18n.s.tvSendShort
                hint: I18n.s.tvSend
                onActivated: page.playMain(true)
            }
            // Send it to a friend's chat or list.
            CornerAction {
                id: shareAct
                symbol: "send"
                caption: I18n.s.shareShort
                hint: I18n.s.shareFriends
                onActivated: friendShare.open(page.meta.id ? page.meta : page.preview)
            }
            // "Avisar quando houver 1080p": each OK goes to the next choice.
            CornerAction {
                id: alertAct
                readonly property string want: (Alerts.watching, Alerts.qualityFor(page.preview.id))
                readonly property var order: ["", "1080p", "4K", "720p"]
                readonly property string nextQ: order[(order.indexOf(want) + 1) % order.length]
                visible: Settings.values.alertQuality !== false && (page.meta.type === "movie" || page.preview.type === "movie")
                symbol: "flag"
                on: want !== ""
                onColor: "#4ade80"
                caption: want ? want : I18n.s.alertShort
                hint: nextQ ? I18n.s.alertSet.replace("%1", nextQ) : I18n.s.alertOff
                onActivated: {
                    var q = nextQ
                    Alerts.setQualityAlert(page.meta, q)
                    Theme.nav.toast(q ? I18n.s.alertSetDone.replace("%1", q) : I18n.s.alertRemoved)
                }
            }
            CornerAction {
                id: seenAct
                readonly property bool seen: (Library.revision, Library.isWatched(page.preview.id))
                symbol: "check"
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
                symbol: "close"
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
            textFormat: Text.PlainText
            id: hint
            anchors { left: parent.left; top: actions.bottom; topMargin: Theme.px(6) }
            text: corner.focused ? corner.focused.hint : ""
            color: Theme.text
            font.pixelSize: Theme.fontSmall
            opacity: corner.focused ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.fast } }
        }
    }

    Connections {
        target: Alerts
        // It was there already: no need to wait.
        function onQualityNow(id, q) { if (id === page.preview.id) Theme.nav.toast(I18n.s.alertAlready.replace("%1", q)) }
    }

    FriendShareDialog { id: friendShare }

    component CornerAction: Item {
        id: act
        property string symbol: ""
        property string caption: ""
        property string hint: ""
        property bool on: false
        property color onColor: Theme.accent2
        signal activated()
        width: Math.max(sym.width, cap.implicitWidth)
        height: sym.height + cap.implicitHeight + Theme.px(6)
        readonly property bool lit: activeFocus || am.containsMouse

        // Prime-style: a thin ring with a line drawing inside, filled
        // white when focused.
        Rectangle {
            id: sym
            anchors.horizontalCenter: parent.horizontalCenter
            width: Theme.px(Theme.phone ? 64 : 58); height: width
            radius: width / 2
            color: act.activeFocus ? Theme.text : (act.lit ? "#33ffffff" : "#26000000")
            border.width: Math.max(1, Theme.px(2))
            border.color: act.on ? act.onColor : (act.lit ? Theme.text : "#b4b4c0")
            scale: act.activeFocus ? 1.12 : 1
            Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutBack } }
            Behavior on color { ColorAnimation { duration: Theme.fast } }
            LineIcon {
                anchors.centerIn: parent
                width: parent.width * 0.5; height: width
                name: act.symbol
                filled: act.on && act.symbol === "heart"
                color: act.activeFocus ? "#111" : (act.on ? act.onColor : Theme.text)
            }
        }
        Text {
            textFormat: Text.PlainText
            id: cap
            anchors { top: sym.bottom; topMargin: Theme.px(6); horizontalCenter: parent.horizontalCenter }
            text: act.caption
            color: act.lit ? Theme.text : Theme.dim
            font.pixelSize: Theme.fs(Theme.phone ? 21 : 17)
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
        Keys.onLeftPressed: (event) => { if (corner.items.indexOf(act) > 0) corner.move(act, -1); else event.accepted = false }
        Keys.onRightPressed: corner.move(act, 1)
        Keys.onDownPressed: corner.down()
    }

    function clock(sec) {
        sec = Math.floor(sec || 0)
        var h = Math.floor(sec / 3600), m = Math.floor(sec % 3600 / 60), s2 = sec % 60
        return (h ? h + ":" + (m < 10 ? "0" : "") : "") + m + ":" + (s2 < 10 ? "0" : "") + s2
    }

    // ------------------------------------------------------------ episodes
    // Across the bottom: "3 temporadas" and the seasons as tabs, then the
    // episodes of the chosen one in a row (picture, title, length, ✓).

    Item {
        id: episodesPanel
        visible: page.isSeries && !Theme.phone
        anchors { left: parent.left; leftMargin: Theme.px(70); right: parent.right; bottom: parent.bottom; bottomMargin: Theme.px(30) }
        height: seasonTabs.height + Theme.px(22) + episodeList.height
        opacity: page.loaded ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }

        ListView {
            id: seasonTabs
            anchors { left: parent.left; leftMargin: -Theme.px(18); right: parent.right; top: parent.top }
            height: Theme.px(56)
            orientation: ListView.Horizontal
            spacing: Theme.px(8)
            clip: true
            model: page.seasons
            currentIndex: page.seasonIndex
            highlightMoveDuration: Theme.normal
            delegate: Item {
                width: tabText.implicitWidth + Theme.px(36); height: seasonTabs.height
                readonly property bool chosen: index === page.seasonIndex
                readonly property bool lit: chosen && seasonTabs.activeFocus
                Text {
                    textFormat: Text.PlainText
                    id: tabText
                    anchors.centerIn: parent
                    text: modelData === 0 ? I18n.s.specials : I18n.s.season + " " + modelData
                    color: parent.lit ? "white" : parent.chosen ? Theme.text : Theme.dim
                    font.pixelSize: Theme.fontNormal; font.bold: parent.chosen
                    scale: parent.lit ? 1.08 : 1.0
                    Behavior on scale { NumberAnimation { duration: Theme.fast } }
                }
                // The chosen season, underlined; the line grows when the tabs have focus.
                Rectangle {
                    visible: parent.chosen
                    anchors { bottom: parent.bottom; bottomMargin: Theme.px(4); horizontalCenter: parent.horizontalCenter }
                    width: parent.lit ? tabText.implicitWidth * 1.08 : Theme.px(22)
                    height: Theme.px(3); radius: height / 2
                    color: parent.lit ? Theme.accent : Theme.accent2
                    Behavior on width { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
                }
                MouseArea { anchors.fill: parent; onClicked: { page.selectSeason(index); seasonTabs.forceActiveFocus() } }
            }
            Keys.onLeftPressed: if (page.seasonIndex > 0) page.selectSeason(page.seasonIndex - 1)
            Keys.onRightPressed: if (page.seasonIndex < page.seasons.length - 1) page.selectSeason(page.seasonIndex + 1)
            Keys.onDownPressed: if (episodeList.count) episodeList.forceActiveFocus()
            Keys.onUpPressed: playBtn.forceActiveFocus()
            Keys.onReturnPressed: if (episodeList.count) episodeList.forceActiveFocus()
        }

        ListView {
            id: episodeList
            anchors { left: parent.left; right: parent.right; top: seasonTabs.bottom; topMargin: Theme.px(22) }
            height: Theme.px(204) + Theme.px(page.tight ? 50 : 110)
            orientation: ListView.Horizontal
            model: page.episodes
            spacing: Theme.px(26)
            clip: false
            keyNavigationEnabled: true
            highlightMoveDuration: Theme.normal
            highlightRangeMode: ListView.ApplyRange
            preferredHighlightBegin: Theme.px(10)
            preferredHighlightEnd: width - Theme.px(420)
            cacheBuffer: Theme.px(800)
            // ↓ on an episode goes to its ✓ (watched); ↑ back.
            property bool onTick: false
            onActiveFocusChanged: if (!activeFocus) onTick = false

            Keys.onUpPressed: {
                if (onTick) onTick = false
                else if (page.seasons.length > 1) seasonTabs.forceActiveFocus()
                else playBtn.forceActiveFocus()
            }
            Keys.onDownPressed: onTick = true

            delegate: Item {
                id: ep
                width: Theme.px(362); height: episodeList.height
                readonly property bool lit: ListView.isCurrentItem && episodeList.activeFocus
                readonly property var info: page.epInfo(modelData)
                readonly property bool seen: (Library.revision, Library.isWatched(page.preview.id, modelData.id))
                readonly property bool hidden: !seen && Theme.spoiler(page.preview.id, modelData.id)
                scale: lit && !episodeList.onTick ? 1.05 : 1
                Behavior on scale { NumberAnimation { duration: Theme.fast } }

                Rectangle {
                    id: thumb
                    width: parent.width; height: Theme.px(204)
                    radius: Theme.px(12)
                    color: Theme.panel2
                    border.color: ep.lit && !episodeList.onTick ? Theme.focus : "transparent"
                    border.width: Theme.px(4)
                    clip: true
                    Image {
                        anchors.fill: parent; anchors.margins: parent.border.width
                        source: Theme.seen(page, modelData.thumbnail || ep.info.still || "")
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        sourceSize.width: ep.hidden ? 12 : 400
                        opacity: status === Image.Ready ? (ep.seen ? 0.45 : 1) : 0
                        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
                    }
                    Text { textFormat: Text.PlainText;   // big episode number on the picture
                        anchors { left: parent.left; bottom: parent.bottom; margins: Theme.px(14) }
                        text: modelData.episode || modelData.number || ""
                        color: "white"; opacity: 0.9
                        font.pixelSize: Theme.fs(46); font.bold: true
                        style: Text.Outline; styleColor: "#a0000000"
                    }
                    Rectangle {   // how far you got
                        readonly property real p: page.resumeEntry && page.resumeEntry.videoId === modelData.id
                                                  ? page.resumeEntry.position / page.resumeEntry.duration : 0
                        visible: p > 0
                        anchors { left: parent.left; bottom: parent.bottom; margins: parent.border.width }
                        width: (parent.width - 2 * parent.border.width) * p; height: Theme.px(6)
                        color: Theme.accent
                    }
                }
                // ✓ watched: this episode only.
                Rectangle {
                    id: tick
                    readonly property bool focused: ep.lit && episodeList.onTick
                    anchors { right: thumb.right; top: thumb.top; margins: Theme.px(12) }
                    width: Theme.px(50); height: width; radius: width / 2
                    color: focused ? Theme.focus : ep.seen ? "#4ade80" : "#80000000"
                    border.color: focused ? "white" : ep.seen ? "#4ade80" : "#90ffffff"
                    border.width: Theme.px(2)
                    scale: focused ? 1.2 : 1
                    Behavior on scale { NumberAnimation { duration: Theme.fast } }
                    Text {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        text: "✓"
                        color: tick.focused ? "#111" : ep.seen ? "#0c0d13" : "#d0ffffff"
                        font.pixelSize: Theme.fs(26); font.bold: true
                    }
                    MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(6); onClicked: page.toggleEpisodeSeen(modelData) }
                }
                Text {
                    textFormat: Text.PlainText
                    id: epTitle
                    anchors { left: parent.left; right: epMin.left; rightMargin: Theme.px(10); top: thumb.bottom; topMargin: Theme.px(12) }
                    text: page.epTitle(modelData, ep.info)
                    color: ep.lit ? Theme.text : "#dcdce6"
                    font.pixelSize: Theme.fs(24); font.bold: true
                    elide: Text.ElideRight
                }
                Text {
                    textFormat: Text.PlainText
                    id: epMin
                    anchors { right: parent.right; baseline: epTitle.baseline }
                    text: page.epMinutes(modelData)
                    color: Theme.accent2
                    font.pixelSize: Theme.fs(18); font.bold: true
                }
                Text {
                    textFormat: Text.PlainText
                    anchors { left: parent.left; right: parent.right; top: epTitle.bottom; topMargin: Theme.px(6) }
                    visible: !page.tight
                    text: ep.hidden ? I18n.s.spoilerHidden : ep.info.overview || modelData.overview || modelData.description || ""
                    color: Theme.dim
                    font.pixelSize: Theme.fs(18)
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    lineHeight: 1.1
                }
                MouseArea {
                    anchors.fill: thumb
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { episodeList.currentIndex = index; episodeList.forceActiveFocus(); page.playEpisode(modelData) }
                }
            }
            function activate() {
                if (currentIndex < 0) return
                var v = page.episodes[currentIndex]
                if (onTick) page.toggleEpisodeSeen(v)
                else page.playEpisode(v)
            }
            Keys.onReturnPressed: activate()
            Keys.onEnterPressed: activate()
        }
    }

    // ------------------------------------------------------------ phone
    // A phone held upright: one page that scrolls. The picture with the
    // logo, the symbols (trailer, favourite...), "Ver", the synopsis and
    // who made it, then the sources (films) or seasons and episodes.
    Loader {
        id: phoneLoader
        anchors.fill: parent
        active: Theme.phone
        sourceComponent: phoneLayout
    }
    Component {
        id: phoneLayout
        Flickable {
            id: pf
            readonly property alias slot: actionsSlot
            contentHeight: pcol.height + Theme.px(60)
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            Column {
                id: pcol
                width: pf.width
                spacing: Theme.px(26)

                Item {
                    id: top
                    width: parent.width
                    height: width * 0.62
                    Image {
                        anchors.fill: parent
                        source: Theme.seen(page, page.meta.background || page.preview.background || page.meta.poster || "")
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        sourceSize.width: 1000
                        opacity: status === Image.Ready ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: Theme.slow } }
                    }
                    Rectangle {
                        anchors.fill: parent
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: "#900c0d13" }
                            GradientStop { position: 0.3; color: "#100c0d13" }
                            GradientStop { position: 0.7; color: "#600c0d13" }
                            GradientStop { position: 1.0; color: Theme.bg }
                        }
                    }
                    LineIcon {
                        x: Theme.px(28); y: Theme.px(30)
                        width: Theme.px(46); height: width
                        name: "back"; color: "white"
                        MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(24); onClicked: Theme.nav.goBack() }
                    }
                    Image {
                        id: plogo
                        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: Theme.px(16) }
                        width: parent.width * 0.7; height: Theme.px(130)
                        source: Theme.logoOf(page.meta)
                        visible: status === Image.Ready
                        asynchronous: true
                        fillMode: Image.PreserveAspectFit
                        sourceSize.height: 260
                    }
                    Text {
                        textFormat: Text.PlainText
                        visible: !plogo.visible
                        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: Theme.px(30) }
                        horizontalAlignment: Text.AlignHCenter
                        text: page.meta.name || page.preview.name || ""
                        color: Theme.text
                        font.pixelSize: Theme.fontTitle * 0.9; font.bold: true
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        style: Text.Raised; styleColor: "#80000000"
                    }
                }

                // 2024 · 167 min · ★ 8.4 · Ação, Drama
                Text {
                    textFormat: Text.PlainText
                    x: Theme.px(30); width: parent.width - Theme.px(60)
                    horizontalAlignment: Text.AlignHCenter
                    text: {
                        var m = page.meta, parts = []
                        if (m.releaseInfo || m.year) parts.push(m.releaseInfo || m.year)
                        if (m.runtime) parts.push(page.isSeries ? I18n.s.perEpisode.replace("%1", m.runtime) : m.runtime)
                        if (m.imdbRating) parts.push("★ " + m.imdbRating)
                        if (m.genres && m.genres.length) parts.push(m.genres.slice(0, 3).join(", "))
                        return parts.join("  ·  ")
                    }
                    color: Theme.accent2
                    font.pixelSize: Theme.fontSmall * 1.1
                    wrapMode: Text.WordWrap
                }

                // Trailer, favourite, later, alert, watched: the page's symbols.
                Item {
                    id: actionsSlot
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: actions.width * actions.scale
                    height: actions.height * actions.scale + Theme.px(8)
                }

                PlayAction {
                    x: Theme.px(30)
                    width: parent.width - Theme.px(60)
                    title: page.mainTitle()
                    detail: page.mainDetail()
                    progress: page.mainProgress()
                    onClicked: page.playMain()
                }
                // The same, on a TV that has no JIMMY.
                Item {
                    visible: System.sendsToTv
                    x: Theme.px(30)
                    width: parent.width - Theme.px(60); height: Theme.px(76)
                    opacity: onTvTap.pressed ? 0.6 : 1
                    Row {
                        id: onTv
                        x: Theme.px(16)         // (its symbol under the ▶)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.px(36)
                        LineIcon { width: Theme.px(40); height: width; name: "tv"; color: Theme.accent2; anchors.verticalCenter: parent.verticalCenter }
                        Text {
                            textFormat: Text.PlainText
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.s.tvSend
                            color: Theme.text; font.pixelSize: Theme.fontNormal
                        }
                    }
                    MouseArea { id: onTvTap; anchors.fill: parent; onClicked: page.playMain(true) }
                }

                Text {
                    textFormat: Text.PlainText
                    id: synopsis
                    property bool open: false
                    x: Theme.px(30); width: parent.width - Theme.px(60)
                    text: page.localDescription || page.meta.description || (page.loaded ? I18n.s.noDescription : I18n.s.loading)
                    color: "#dcdce6"
                    font.pixelSize: Theme.fontNormal
                    wrapMode: Text.WordWrap
                    maximumLineCount: open ? 40 : 5
                    elide: Text.ElideRight
                    lineHeight: 1.25
                    MouseArea { anchors.fill: parent; onClicked: synopsis.open = !synopsis.open }
                }

                // Who made it: plain lines, no boxes.
                Repeater {
                    model: [
                        { label: I18n.s.director, names: page.meta.director || [] },
                        { label: I18n.s.cast, names: page.meta.cast || [] },
                        { label: I18n.s.writer, names: page.meta.writer || [] }
                    ].filter(function(x) { return x.names && x.names.length })
                    Column {
                        required property var modelData
                        x: Theme.px(30); width: pcol.width - Theme.px(60)
                        spacing: Theme.px(6)
                        Text {
                            textFormat: Text.PlainText
                            text: modelData.label.toUpperCase()
                            color: Theme.dim
                            font.pixelSize: Theme.fontSmall; font.bold: true; font.letterSpacing: Theme.px(1)
                        }
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            text: [].concat(modelData.names).slice(0, 8).join("  ·  ")
                            color: Theme.text
                            font.pixelSize: Theme.fontNormal
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                Rectangle { x: Theme.px(30); width: parent.width - Theme.px(60); height: 1; color: "#22ffffff" }

                // Series: the seasons as words, then the episodes in a list.
                Flickable {
                    id: pseasons
                    visible: page.isSeries && page.seasons.length > 0
                    x: Theme.px(30); width: parent.width - Theme.px(60)
                    height: Theme.px(76)
                    contentWidth: seasonRow.width
                    flickableDirection: Flickable.HorizontalFlick
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true
                    Row {
                        id: seasonRow
                        spacing: Theme.px(38)
                        Repeater {
                            model: page.seasons
                            Item {
                                required property var modelData
                                required property int index
                                readonly property bool on: index === page.seasonIndex
                                width: st.implicitWidth; height: pseasons.height
                                Text {
                                    textFormat: Text.PlainText
                                    id: st
                                    text: modelData === 0 ? I18n.s.specials : I18n.s.season + " " + modelData
                                    color: parent.on ? Theme.text : Theme.dim
                                    font.pixelSize: Theme.fs(30); font.bold: parent.on
                                }
                                Rectangle {
                                    anchors { top: st.bottom; topMargin: Theme.px(8); horizontalCenter: st.horizontalCenter }
                                    width: parent.on ? st.implicitWidth : 0; height: Theme.px(4); radius: height / 2
                                    color: Theme.accent
                                    Behavior on width { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
                                }
                                MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(10); onClicked: page.selectSeason(index) }
                            }
                        }
                    }
                }
                Repeater {
                    model: page.isSeries ? page.episodes : []
                    Item {
                        id: pep
                        required property var modelData
                        readonly property var info: page.epInfo(modelData)
                        readonly property bool seen: (Library.revision, Library.isWatched(page.preview.id, modelData.id))
                        readonly property bool hidden: !seen && Theme.spoiler(page.preview.id, modelData.id)
                        x: Theme.px(30); width: pcol.width - Theme.px(60)
                        height: Math.max(pthumb.height, ptext.implicitHeight)
                        Rectangle {
                            id: pthumb
                            width: Theme.px(230); height: width * 9 / 16
                            radius: Theme.px(10)
                            color: Theme.panel2
                            clip: true
                            Image {
                                anchors.fill: parent
                                source: Theme.seen(page, pep.modelData.thumbnail || pep.info.still || "")
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                sourceSize.width: pep.hidden ? 12 : 400
                                opacity: status === Image.Ready ? (pep.seen ? 0.45 : 1) : 0
                            }
                            Text {
                                textFormat: Text.PlainText
                                anchors { left: parent.left; bottom: parent.bottom; margins: Theme.px(10) }
                                text: pep.modelData.episode || pep.modelData.number || ""
                                color: "white"
                                font.pixelSize: Theme.fs(34); font.bold: true
                                style: Text.Outline; styleColor: "#a0000000"
                            }
                            Rectangle {   // how far you got
                                readonly property real p: page.resumeEntry && page.resumeEntry.videoId === pep.modelData.id
                                                          ? page.resumeEntry.position / page.resumeEntry.duration : 0
                                visible: p > 0
                                anchors { left: parent.left; bottom: parent.bottom }
                                width: parent.width * p; height: Theme.px(6)
                                color: Theme.accent
                            }
                        }
                        Column {
                            id: ptext
                            anchors { left: pthumb.right; leftMargin: Theme.px(20); right: ptick.left; rightMargin: Theme.px(10) }
                            spacing: Theme.px(4)
                            Text {
                                textFormat: Text.PlainText
                                width: parent.width
                                text: page.epTitle(pep.modelData, pep.info).replace(/^\d+\. /, "")
                                color: Theme.text
                                font.pixelSize: Theme.fontNormal; font.bold: true
                                elide: Text.ElideRight
                            }
                            Text {
                                textFormat: Text.PlainText
                                width: parent.width
                                text: [page.epMinutes(pep.modelData),
                                       pep.modelData.released ? new Date(pep.modelData.released).toLocaleDateString(Qt.locale(), Locale.ShortFormat) : ""]
                                      .filter(function(x) { return x }).join("  ·  ")
                                color: Theme.accent2
                                font.pixelSize: Theme.fontSmall
                            }
                            Text {
                                textFormat: Text.PlainText
                                width: parent.width
                                text: pep.hidden ? I18n.s.spoilerHidden : pep.info.overview || pep.modelData.overview || pep.modelData.description || ""
                                color: Theme.dim
                                font.pixelSize: Theme.fontSmall
                                wrapMode: Text.WordWrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                            }
                        }
                        MouseArea { anchors.fill: parent; onClicked: page.playEpisode(pep.modelData) }
                        // ✓ watched: this episode only.
                        Text {
                            textFormat: Text.PlainText
                            id: ptick
                            anchors { right: parent.right; verticalCenter: pthumb.verticalCenter }
                            text: "✓"
                            color: pep.seen ? "#4ade80" : "#60ffffff"
                            font.pixelSize: Theme.fs(40); font.bold: true
                            MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(20); onClicked: page.toggleEpisodeSeen(pep.modelData) }
                        }
                    }
                }
            }
        }
    }
}
