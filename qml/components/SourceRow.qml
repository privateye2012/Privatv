import QtQuick
import PrivaTV
import PrivaTV.Core
import "Sources.js" as Sources

// The sources of a movie (or episode) as a row of cards: ← → to choose,
// OK to play. In the order in which the app itself would try them: the best
// first, whatever its quality; what this device cannot decode is marked.
FocusScope {
    id: row
    property var meta: ({})
    property string videoId: ""
    property string videoTitle: ""
    property bool done: false
    property int held: 0               // by torrent, which nobody turned on here
    property var sources: []
    readonly property int count: sources.length
    // Phone: the sources one under the other, and a filter by add-on on top.
    readonly property bool vertical: Theme.phone
    property string addonFilter: ""
    readonly property var addonNames: {
        var seen = {}, out = []
        for (var i = 0; i < sources.length; ++i)
            if (!seen[sources[i].addonName]) { seen[sources[i].addonName] = true; out.push(sources[i].addonName) }
        return out
    }
    readonly property var shown: addonFilter === "" ? sources : sources.filter(function(s) { return s.addonName === row.addonFilter })
    height: vertical ? heading.height + (filters.visible ? filters.height : 0) + lv.contentHeight + lv.topMargin + Theme.px(10)
                     : Theme.px(262)

    // The source used last time for this title/episode (Continuar a ver):
    // the row lands on it, so it is clear which one was playing.
    property var last: ({})
    property bool lastApplied: false
    function isLast(s) {
        if (!last.url) return false
        // Same link and same card (some add-ons share one link between
        // several entries), or the same card with a refreshed link.
        return last.key && s.key ? s.key === last.key
             : s.name === last.name && s.addonName === last.addonName && (s.url === last.url || s.title === last.title)
    }

    property int generation: 0
    function load() {
        var gen = ++generation
        var how = { episode: meta && meta.type === "series", minutes: Sources.minutes(meta ? meta.runtime : ""), power: System.video,
                    net: SourceStats.net() || System.speedMbps, langs: Settings.values.audioLang }
        sources = []
        done = false
        held = 0
        settle.stop()
        var l = meta && meta.id ? Library.lastSource(meta.id) : ({})
        last = l && l.videoId === videoId ? l : ({})
        lastApplied = false
        if (!meta || !meta.type || !videoId) return
        pool = []
        Addons.loadStreams(meta.type, videoId, function(group) {
            if (gen !== row.generation) return
            row.held += group.held || 0
            for (var i = 0; i < group.streams.length; ++i)
                row.pool.push(Sources.make(group, group.streams[i], how, SourceStats.rate(group.addonName, group.streams[i].key || "")))
            // (Shown a few times a second at most: each time the cards are
            // made again.)
            if (!group.more && !settle.running) settle.start()
        }, function() {
            if (gen !== row.generation) return
            settle.stop()
            row.settled()
            row.done = true
            warmTimer.restart()
        })
    }
    property var pool: []
    Timer { id: settle; interval: row.sources.length ? 350 : 60; onTriggered: row.settled() }
    function settled() {
        var list = Sources.sort(pool)
        pool = list.slice()
        // Keep the one under focus where it is while more arrive.
        var cur = list.length && lv.currentIndex >= 0 && row.shown[lv.currentIndex] ? row.shown[lv.currentIndex].url : ""
        row.sources = list
        var landed = false
        if (!row.lastApplied && row.last.url)
            for (var k = 0; k < list.length; ++k) if (row.isLast(list[k])) {
                lv.currentIndex = k; lv.positionViewAtIndex(k, ListView.Center)
                row.lastApplied = landed = true; break
            }
        if (!landed && cur) for (var j = 0; j < list.length; ++j) if (list[j].url === cur) { lv.currentIndex = j; break }
    }
    onVideoIdChanged: Qt.callLater(load)
    Component.onCompleted: Qt.callLater(load)
    // An add-on installed (or taken out) meanwhile: its sources too.
    Connections {
        target: Addons
        function onAddonsChanged() { refresh.restart() }
    }
    // Nothing else there: OK asks about torrents.
    readonly property bool heldBack: done && held > 0 && count === 0 && !Settings.values.torrentsOn
    function askTorrents() { Theme.nav.askTorrents(true, function(yes) { if (yes) row.load() }) }
    Keys.onReturnPressed: (event) => { if (heldBack) askTorrents(); else event.accepted = false }
    Keys.onEnterPressed: (event) => { if (heldBack) askTorrents(); else event.accepted = false }
    Timer { id: refresh; interval: 500; onTriggered: row.load() }

    // Warm up the source under focus (the best one at first): when OK is
    // pressed the torrent already has its metadata and first megabytes.
    Timer {
        id: warmTimer
        interval: 1200
        onTriggered: {
            var s = row.shown[Math.max(0, lv.currentIndex)]
            if (s && s.kind === "torrent" && row.visible) Torrents.warm(s.url)
        }
    }

    function play(i) {
        var s = shown[i]
        if (!s) return
        if (meta && meta.id)
            Library.rememberSource(meta.id, { videoId: videoId, url: s.url, name: s.name, title: s.title, addonName: s.addonName, binge: s.binge, key: s.key })
        last = { videoId: videoId, url: s.url, name: s.name, title: s.title, addonName: s.addonName, key: s.key }
        Theme.nav.play({
            url: s.url,
            headers: s.headers,
            title: meta.name || "",
            subtitle: videoTitle !== meta.name ? videoTitle : "",
            meta: meta,
            videoId: videoId,
            videoTitle: videoTitle,
            torrent: s.kind === "torrent",
            chosen: { addonName: s.addonName, key: s.key }
        })
    }

    Text {
        textFormat: Text.PlainText
        id: heading
        text: I18n.s.streams + (row.count ? "  ·  " + row.count : "")
        color: Theme.text
        font.pixelSize: Theme.fontNormal
        font.bold: true
    }
    Text {
        textFormat: Text.PlainText
        anchors { left: heading.right; leftMargin: Theme.px(18); baseline: heading.baseline }
        text: row.heldBack ? I18n.s.torrentsHeld : row.count === 0 ? (row.done ? I18n.s.noStreams : I18n.s.searchingStreams)
              : I18n.s.sourcesOrder + (row.done ? "" : "  ·  " + I18n.s.searchingStreams)
        color: Theme.dim
        font.pixelSize: Theme.fontSmall
    }

    // Phone: "Todas" and each add-on, as words (the chosen one underlined).
    Flickable {
        id: filters
        visible: row.vertical && row.addonNames.length > 1
        anchors { top: heading.bottom; topMargin: Theme.px(18); left: parent.left; right: parent.right }
        height: visible ? Theme.px(56) : 0
        contentWidth: filterRow.width
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        Row {
            id: filterRow
            spacing: Theme.px(34)
            Repeater {
                model: [""].concat(row.addonNames)
                Item {
                    required property string modelData
                    readonly property bool on: row.addonFilter === modelData
                    width: ft.implicitWidth; height: filters.height
                    Text {
                        textFormat: Text.PlainText
                        id: ft
                        text: modelData === "" ? I18n.s.allGenres : modelData
                        color: parent.on ? Theme.text : Theme.dim
                        font.pixelSize: Theme.fontNormal; font.bold: parent.on
                    }
                    Rectangle {
                        anchors { top: ft.bottom; topMargin: Theme.px(6); horizontalCenter: ft.horizontalCenter }
                        width: parent.on ? ft.implicitWidth : 0; height: Theme.px(4); radius: height / 2
                        color: Theme.accent
                    }
                    MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(10); onClicked: { row.addonFilter = modelData; lv.currentIndex = 0 } }
                }
            }
        }
    }

    ListView {
        id: lv
        anchors { top: filters.visible ? filters.bottom : heading.bottom; left: parent.left; right: parent.right; bottom: parent.bottom }
        // Cards that scroll off to the left must not slide under the menu;
        // the margins leave room for the chosen card to grow.
        topMargin: Theme.px(16)
        leftMargin: Theme.px(12)
        anchors.leftMargin: -Theme.px(12)
        orientation: row.vertical ? ListView.Vertical : ListView.Horizontal
        interactive: !row.vertical      // phone: the page scrolls, not the list
        model: row.shown
        focus: true
        spacing: Theme.px(18)
        clip: true
        keyNavigationEnabled: true
        highlightMoveDuration: Theme.normal
        onCurrentIndexChanged: if (row.done) warmTimer.restart()
        highlightRangeMode: ListView.ApplyRange
        preferredHighlightBegin: Theme.px(40)
        preferredHighlightEnd: width - Theme.px(420)
        cacheBuffer: Theme.px(1200)

        delegate: Item {
            id: card
            width: row.vertical ? lv.width - lv.leftMargin : Theme.px(380)
            height: row.vertical ? Theme.px(236) : lv.height - lv.topMargin - Theme.px(4)
            readonly property bool sel: ListView.isCurrentItem && lv.activeFocus
            readonly property var q: modelData.q
            scale: sel ? 1.05 : 1
            z: sel ? 2 : 1
            transformOrigin: Item.Bottom
            Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }

            Rectangle {
                anchors.fill: parent
                radius: Theme.px(16)
                color: card.sel ? Theme.focus : (mouse.containsMouse ? Theme.panel2 : "#e6161824")
                border.color: card.sel ? "transparent" : row.isLast(modelData) ? "#4ade80" : index === 0 ? Theme.accent : "transparent"
                border.width: Theme.px(2)
                Behavior on color { ColorAnimation { duration: Theme.fast } }
            }
            Column {
                anchors { fill: parent; margins: Theme.px(18) }
                spacing: Theme.px(8)
                // Quality first: it is what decides.
                Row {
                    spacing: Theme.px(10)
                    Text {
                        textFormat: Text.PlainText
                        text: card.q.res || "—"
                        color: card.sel ? "#111" : (card.q.heavy ? "#fbbf24" : Theme.text)
                        font.pixelSize: Theme.fs(30); font.bold: true
                    }
                    Text {
                        textFormat: Text.PlainText
                        anchors.baseline: parent.children[0].baseline
                        visible: index === 0 && !card.q.failed && !card.q.weak
                        text: "★ " + I18n.s.sourceBest
                        color: card.sel ? Theme.accent : Theme.accent2
                        font.pixelSize: Theme.fs(17); font.bold: true
                    }
                    Text {
                        textFormat: Text.PlainText
                        anchors.baseline: parent.children[0].baseline
                        visible: !!card.q.rip
                        text: card.q.rip
                        color: card.sel ? "#444" : Theme.dim
                        font.pixelSize: Theme.fs(17)
                    }
                    Text {
                        textFormat: Text.PlainText
                        anchors.baseline: parent.children[0].baseline
                        visible: card.q.heavy
                        text: "⚠ " + I18n.s.sourceHeavy
                        color: card.sel ? "#9a6400" : "#fbbf24"
                        font.pixelSize: Theme.fs(17)
                    }
                }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: modelData.name.replace(/\n/g, " ")
                    color: card.sel ? "#222" : Theme.accent2
                    font.pixelSize: Theme.fs(18); font.bold: true
                    elide: Text.ElideRight
                }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: modelData.title.replace(/\n/g, "  ")
                    color: card.sel ? "#333" : Theme.dim
                    font.pixelSize: Theme.fs(17)
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                }
            }
            // The one that was playing last time.
            Text {
                textFormat: Text.PlainText
                visible: row.isLast(modelData)
                anchors { right: parent.right; rightMargin: Theme.px(16); top: parent.top; topMargin: Theme.px(14) }
                text: "↺ " + I18n.s.sourceLast
                color: card.sel ? "#14532d" : "#4ade80"
                font.pixelSize: Theme.fs(16); font.bold: true
            }
            // Bottom line: where it comes from, size, seeds.
            Text {
                textFormat: Text.PlainText
                anchors { left: parent.left; leftMargin: Theme.px(18); right: parent.right; rightMargin: Theme.px(18); bottom: parent.bottom; bottomMargin: Theme.px(14) }
                text: [modelData.kind === "torrent" ? "⇅ " + I18n.s.torrent : "▶ " + I18n.s.sourceDirect,
                       card.q.size, card.q.seeds ? "👤 " + card.q.seeds : "", modelData.addonName]
                      .filter(function(x) { return x }).join("   ·   ")
                color: card.sel ? "#444" : Theme.dim
                font.pixelSize: Theme.fs(16)
                elide: Text.ElideRight
            }
            MouseArea {
                id: mouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { lv.currentIndex = index; lv.forceActiveFocus(); row.play(index) }
            }
        }

        Keys.onReturnPressed: row.play(currentIndex)
        Keys.onEnterPressed: row.play(currentIndex)
    }
}
