import QtQuick
import PrivaTV
import PrivaTV.Core

// One horizontal row of posters: an add-on catalog, "continue watching",
// favourites or search results.
FocusScope {
    id: row
    // {kind: "catalog"|"continue"|"favorites"|"preset", addon, type, id, name, items}
    property var descriptor: ({})
    property string title: ""
    property var items: []
    property bool loading: false
    property bool loadingMore: false
    property bool exhausted: false
    // TV: wide pictures with the title's logo (Settings: "Cartões largos").
    readonly property bool tv: descriptor.kind === "tv" || descriptor.type === "tv" || descriptor.type === "channel"
    readonly property bool landscape: tv || descriptor.kind === "continue" || descriptor.landscape === true
                                      || (!Theme.phone && Settings.values.wideCards !== false && descriptor.kind !== "genres")
    readonly property bool empty: !loading && items.length === 0
    signal itemFocused(var item)
    readonly property var nextItem: items[list.currentIndex + 1] || null

    height: empty ? 0 : header.height + list.height + Theme.px(28)
    visible: !empty

    Component.onCompleted: load()

    function load() {
        var k = descriptor.kind
        if (k === "continue") {
            items = Qt.binding(function() { return Library.continueWatching })
        } else if (k === "favorites") {
            items = Qt.binding(function() { return Library.favorites })
        } else if (k === "later") {
            items = Qt.binding(function() { return Library.later })
        } else if (k === "friends") {
            // Recommended by friends: each one is a title as add-ons give it.
            items = Qt.binding(function() {
                return Social.recs.map(function(r) {
                    return { type: r.type, id: r.id, name: r.name, poster: r.poster, releaseInfo: r.year,
                             friendNote: r.fromName }
                })
            })
        } else if (k === "newEpisodes") {
            loading = true
            Addons.newEpisodes(descriptor.series, function(list) {
                row.loading = false
                // Only what hasn't been seen yet.
                row.items = list.filter(function(m) { return !Library.isWatched(m.id, m.newEpisode.id) })
            })
        } else if (k === "because") {
            loading = true
            Addons.recommendFor(descriptor.type, descriptor.id, descriptor.exclude, function(r) {
                row.loading = false
                row.items = r.items.slice(0, 30)
            })
        } else if (k === "tv") {
            // Channels of the user's list (all of them: "Ver tudo", or the
            // list on top of the page).
            items = Theme.nav.channelsOf(descriptor.group).slice(0, 80).map(function(c) {
                return { live: true, type: "tv", id: "iptv:" + c.name, name: c.name, poster: c.logo || "", url: c.url,
                         epgKey: c.epgKey || "", group: row.descriptor.group, genres: [c.group || ""] }
            })
        } else if (k === "preset") {
            if (!items.length) items = descriptor.items || []
        } else {
            loading = true
            // Called once from the saved copy (instantly) and again when the
            // network brings something new; don't move the row under the user.
            Addons.loadCatalogGenre(descriptor.addon, descriptor.type, descriptor.id, 0, descriptor.genre || "", function(list) {
                row.loading = false
                if (row.items.length && (row.activeFocus || row.loadingMore || row.items.length > 40))
                    return
                row.items = list
                row.exhausted = false
            })
        }
    }

    function loadMore() {
        if (descriptor.kind !== "catalog" || loading || loadingMore || exhausted || items.length < 20)
            return
        loadingMore = true
        Addons.loadCatalogGenre(descriptor.addon, descriptor.type, descriptor.id, items.length, descriptor.genre || "", function(list) {
            row.loadingMore = false
            if (!list.length) { row.exhausted = true; return }
            row.items = row.items.concat(list)
        })
    }

    Text {
        textFormat: Text.PlainText
        id: header
        x: Theme.px(8)
        text: row.title
        color: row.activeFocus || Theme.phone ? Theme.text : Theme.dim
        font.pixelSize: Theme.fontLarge
        font.bold: true
        Behavior on color { ColorAnimation { duration: Theme.fast } }
    }

    // Phone: the whole catalog, as a grid.
    Item {
        visible: Theme.phone && (row.descriptor.kind === "catalog" || row.descriptor.kind === "tv") && row.items.length >= 10
        anchors { right: parent.right; rightMargin: Theme.px(24); verticalCenter: header.verticalCenter }
        width: allText.implicitWidth + Theme.px(30); height: allText.implicitHeight
        Text {
            textFormat: Text.PlainText
            id: allText
            text: I18n.s.seeAllShort
            color: Theme.accent2
            font.pixelSize: Theme.fontSmall; font.bold: true
        }
        LineIcon {
            anchors { left: allText.right; leftMargin: Theme.px(6); verticalCenter: allText.verticalCenter }
            width: Theme.px(22); height: width
            name: "chevron"; color: Theme.accent2
        }
        MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(16); 
                    onClicked: row.descriptor.kind === "tv" ? Theme.nav.openChannels(row.descriptor.group) : Theme.nav.openCatalog(row.descriptor, row.title) }
    }

    Text {
        textFormat: Text.PlainText
        anchors { left: header.right; leftMargin: Theme.px(16); baseline: header.baseline }
        visible: row.loading
        text: I18n.s.loading
        color: Theme.dim
        font.pixelSize: Theme.fontSmall
    }

    ListView {
        id: list
        anchors { top: header.bottom; topMargin: Theme.px(16); left: parent.left; right: parent.right }
        height: (row.landscape ? Theme.px(340) * 9 / 16 : Theme.px(Theme.phone ? 206 : 190) * 1.5) + Theme.px(Theme.phone ? 16 : row.landscape ? 34 : 60)
        orientation: ListView.Horizontal
        spacing: Theme.px(Theme.phone ? 18 : 22)
        focus: true
        clip: false
        model: row.items
        cacheBuffer: Theme.px(800)
        boundsBehavior: Flickable.StopAtBounds
        leftMargin: Theme.px(8)
        rightMargin: Theme.px(Theme.phone ? 24 : 80)
        // Keep the selected poster in view, scrolling smoothly.
        highlightRangeMode: ListView.ApplyRange
        preferredHighlightBegin: Theme.px(8)
        preferredHighlightEnd: width - Theme.px(260)
        highlightMoveDuration: Theme.normal
        highlightMoveVelocity: -1

        onCurrentIndexChanged: {
            if (row.activeFocus && currentIndex >= 0 && currentIndex < row.items.length)
                row.itemFocused(row.items[currentIndex])
            if (currentIndex >= row.items.length - 6)
                row.loadMore()
        }

        delegate: PosterCard {
            item: modelData
            landscape: row.landscape
            focus: ListView.isCurrentItem
            progress: row.landscape && modelData.duration > 0 && modelData.position > 0 ? modelData.position / modelData.duration : -1
            onActivated: {
                list.currentIndex = index
                Theme.nav.openItem(modelData)
            }
        }
    }

    onActiveFocusChanged: {
        if (activeFocus && list.currentIndex >= 0 && list.currentIndex < items.length)
            itemFocused(items[list.currentIndex])
    }
    // The focused row may finish loading after it got focus.
    onItemsChanged: if (activeFocus && items.length > 0 && list.currentIndex >= 0) itemFocused(items[Math.min(list.currentIndex, items.length - 1)])
}
