import QtQuick
import PrivaTV
import PrivaTV.Core

// The sources of a movie (or episode) as a row of cards: ← → to choose,
// OK to play. Light sources for the box come first; 4K / HEVC are marked.
FocusScope {
    id: row
    property var meta: ({})
    property string videoId: ""
    property string videoTitle: ""
    property bool done: false
    property var sources: []
    readonly property int count: sources.length
    height: Theme.px(262)

    // Quality read from the stream's name and title, as add-ons write it, and
    // a score that balances good picture, many seeders and a sensible size:
    // 1080p/720p first; more seeders = starts faster and does not stall;
    // very big files (and 4K/HEVC, too heavy for the box) go down the list.
    function describe(s) {
        var t = (s.name + " " + s.title).toLowerCase()
        var res = /2160|4k|uhd/.test(t) ? "4K" : /1080/.test(t) ? "1080p" : /720/.test(t) ? "720p"
                : /480|576|\bsd\b|cam|\bts\b|telesync/.test(t) ? "SD" : ""
        var heavy = res === "4K" || /hevc|x265|h\.?265|10.?bit|\bhdr|dolby.?vision|\bdv\b|av1/.test(t)
        var m = s.title.match(/(\d+(?:[.,]\d+)?)\s*(gb|mb)/i)
        var gb = m ? parseFloat(m[1].replace(",", ".")) / (m[2].toLowerCase() === "mb" ? 1024 : 1) : 0
        var seedMatch = s.title.match(/👤\s*(\d+)/) || s.title.match(/(\d+)\s*seed/i)
        var seeds = seedMatch ? Number(seedMatch[1]) : 0
        var episode = meta.type === "series"
        var score = res === "1080p" ? 40 : res === "720p" ? 32 : res === "4K" ? 18 : res === "SD" ? 6 : 20
        if (heavy) score -= 15
        if (s.kind === "torrent") score += 12 * Math.log(1 + seeds) / Math.LN10   // 10 → 12, 100 → 24, 1000 → 36
        else score += 26                                                        // direct link: no seeders needed
        if (s.kind === "torrent" && seeds === 0) score -= 15
        // Size: a 1080p movie looks good at 1.5–4 GB (an episode at 0.3–1.5 GB).
        var big = episode ? 2 : 5, tiny = episode ? 0.15 : 0.7
        if (gb > big) score -= Math.min(30, (gb - big) * (episode ? 8 : 3))
        if (gb > 0 && gb < tiny) score -= 8
        return {
            res: res, heavy: heavy, seeds: seeds ? String(seeds) : "", score: score,
            size: gb ? (gb >= 1 ? gb.toFixed(1) + " GB" : Math.round(gb * 1024) + " MB") : ""
        }
    }

    // The source used last time for this title/episode (Continuar a ver):
    // the row lands on it, so it is clear which one was playing.
    property var last: ({})
    property bool lastApplied: false
    function isLast(s) {
        if (!last.url) return false
        // Same link and same card (some add-ons share one link between
        // several entries), or the same card with a refreshed link.
        return s.name === last.name && s.addonName === last.addonName && (s.url === last.url || s.title === last.title)
    }

    property int generation: 0
    function load() {
        var gen = ++generation
        sources = []
        done = false
        var l = meta && meta.id ? Library.lastSource(meta.id) : ({})
        last = l && l.videoId === videoId ? l : ({})
        lastApplied = false
        if (!meta || !meta.type || !videoId) return
        Addons.loadStreams(meta.type, videoId, function(group) {
            if (gen !== row.generation) return
            var list = row.sources.slice()
            for (var i = 0; i < group.streams.length; ++i) {
                var s = group.streams[i]
                var src = { addonName: group.addonName, name: s.name || "", title: s.title || "",
                            url: s.url, kind: s.kind, headers: s.headers || [] }
                src.q = describe(src)
                list.push(src)
            }
            // 720p first (lightest good picture for the box), then 1080p, then
            // 4K; unknown and low quality last. Inside each: seeders and size.
            var group = { "720p": 0, "1080p": 1, "4K": 2, "": 3, "SD": 4 }
            list.sort(function(a, b) { return (group[a.q.res] - group[b.q.res]) || (b.q.score - a.q.score) })
            // Keep the one under focus where it is while more arrive.
            var cur = list.length && lv.currentIndex >= 0 && row.sources[lv.currentIndex] ? row.sources[lv.currentIndex].url : ""
            row.sources = list
            var landed = false
            if (!row.lastApplied && row.last.url)
                for (var k = 0; k < list.length; ++k) if (row.isLast(list[k])) {
                    lv.currentIndex = k; lv.positionViewAtIndex(k, ListView.Center)
                    row.lastApplied = landed = true; break
                }
            if (!landed && cur) for (var j = 0; j < list.length; ++j) if (list[j].url === cur) { lv.currentIndex = j; break }
        }, function() { if (gen === row.generation) { row.done = true; warmTimer.restart() } })
    }
    onVideoIdChanged: Qt.callLater(load)
    Component.onCompleted: Qt.callLater(load)

    // Warm up the source under focus (the best one at first): when OK is
    // pressed the torrent already has its metadata and first megabytes.
    Timer {
        id: warmTimer
        interval: 1200
        onTriggered: {
            var s = row.sources[Math.max(0, lv.currentIndex)]
            if (s && s.kind === "torrent" && row.visible) Torrents.warm(s.url)
        }
    }

    function play(i) {
        var s = sources[i]
        if (!s) return
        if (meta && meta.id)
            Library.rememberSource(meta.id, { videoId: videoId, url: s.url, name: s.name, title: s.title, addonName: s.addonName })
        last = { videoId: videoId, url: s.url, name: s.name, title: s.title, addonName: s.addonName }
        Theme.nav.play({
            url: s.url,
            headers: s.headers,
            title: meta.name || "",
            subtitle: videoTitle !== meta.name ? videoTitle : "",
            meta: meta,
            videoId: videoId,
            videoTitle: videoTitle,
            torrent: s.kind === "torrent"
        })
    }

    Text {
        id: heading
        text: I18n.s.streams + (row.count ? "  ·  " + row.count : "")
        color: Theme.text
        font.pixelSize: Theme.fontNormal
        font.bold: true
    }
    Text {
        anchors { left: heading.right; leftMargin: Theme.px(18); baseline: heading.baseline }
        text: row.count === 0 ? (row.done ? I18n.s.noStreams : I18n.s.searchingStreams)
              : I18n.s.sourcesOrder + (row.done ? "" : "  ·  " + I18n.s.searchingStreams)
        color: Theme.dim
        font.pixelSize: Theme.fontSmall
    }

    ListView {
        id: lv
        anchors { top: heading.bottom; left: parent.left; right: parent.right; bottom: parent.bottom }
        // Cards that scroll off to the left must not slide under the menu;
        // the margins leave room for the chosen card to grow.
        topMargin: Theme.px(16)
        leftMargin: Theme.px(12)
        anchors.leftMargin: -Theme.px(12)
        orientation: ListView.Horizontal
        model: row.sources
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
            width: Theme.px(380)
            height: lv.height - lv.topMargin - Theme.px(4)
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
                        text: card.q.res || "—"
                        color: card.sel ? "#111" : (card.q.heavy ? "#fbbf24" : Theme.text)
                        font.pixelSize: Theme.px(30); font.bold: true
                    }
                    Text {
                        anchors.baseline: parent.children[0].baseline
                        visible: (card.q.res === "720p" || card.q.res === "1080p" || card.q.res === "4K")
                                 && (index === 0 || row.sources[index - 1].q.res !== card.q.res)
                        text: "★ " + I18n.s.sourceBest
                        color: card.sel ? Theme.accent : Theme.accent2
                        font.pixelSize: Theme.px(17); font.bold: true
                    }
                    Text {
                        anchors.baseline: parent.children[0].baseline
                        visible: card.q.heavy
                        text: "⚠ " + I18n.s.sourceHeavy
                        color: card.sel ? "#9a6400" : "#fbbf24"
                        font.pixelSize: Theme.px(17)
                    }
                }
                Text {
                    width: parent.width
                    text: modelData.name.replace(/\n/g, " ")
                    color: card.sel ? "#222" : Theme.accent2
                    font.pixelSize: Theme.px(18); font.bold: true
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    text: modelData.title.replace(/\n/g, "  ")
                    color: card.sel ? "#333" : Theme.dim
                    font.pixelSize: Theme.px(17)
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                }
            }
            // The one that was playing last time.
            Text {
                visible: row.isLast(modelData)
                anchors { right: parent.right; rightMargin: Theme.px(16); top: parent.top; topMargin: Theme.px(14) }
                text: "↺ " + I18n.s.sourceLast
                color: card.sel ? "#14532d" : "#4ade80"
                font.pixelSize: Theme.px(16); font.bold: true
            }
            // Bottom line: where it comes from, size, seeds.
            Text {
                anchors { left: parent.left; leftMargin: Theme.px(18); right: parent.right; rightMargin: Theme.px(18); bottom: parent.bottom; bottomMargin: Theme.px(14) }
                text: [modelData.kind === "torrent" ? "⇅ " + I18n.s.torrent : "▶ " + I18n.s.sourceDirect,
                       card.q.size, card.q.seeds ? "👤 " + card.q.seeds : "", modelData.addonName]
                      .filter(function(x) { return x }).join("   ·   ")
                color: card.sel ? "#444" : Theme.dim
                font.pixelSize: Theme.px(16)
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
