import QtQuick
import PrivaTV
import PrivaTV.Core

// A whole catalog as a grid of posters ("Ver tudo" on the phone): more
// load as you reach the end.
FocusScope {
    id: page
    property var descriptor: ({})
    property string title: ""
    property var items: []
    property bool loading: false
    property bool exhausted: false

    Component.onCompleted: more()

    function more() {
        if (loading || exhausted) return
        loading = true
        var d = descriptor
        Addons.loadCatalogGenre(d.addon, d.type, d.id, items.length, d.genre || "", function(list) {
            page.loading = false
            // The first call may answer twice (saved copy, then network).
            if (page.items.length && list.length && list[0].id === page.items[0].id) { page.items = list; return }
            if (!list.length) { page.exhausted = true; return }
            page.items = page.items.concat(list)
        })
    }

    Item {
        id: head
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: Theme.px(110)
        LineIcon {
            id: backIcon
            anchors { left: parent.left; leftMargin: Theme.px(24); verticalCenter: parent.verticalCenter }
            width: Theme.px(44); height: width
            name: "back"; color: Theme.text
            MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(20); onClicked: Theme.nav.goBack() }
        }
        Text {
            textFormat: Text.PlainText
            anchors { left: backIcon.right; leftMargin: Theme.px(20); right: parent.right; rightMargin: Theme.px(24); verticalCenter: parent.verticalCenter }
            text: page.title
            color: Theme.text
            font.pixelSize: Theme.fontLarge; font.bold: true
            elide: Text.ElideRight
        }
    }

    GridView {
        id: grid
        anchors { top: head.bottom; left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: Theme.px(24); rightMargin: Theme.px(6) }
        readonly property int columns: Math.max(3, Math.floor(width / Theme.px(200)))
        cellWidth: Math.floor(width / columns)
        cellHeight: (cellWidth - Theme.px(18)) * 1.5 + Theme.px(24)
        model: page.items
        focus: true
        clip: true
        keyNavigationEnabled: true
        cacheBuffer: Theme.px(1200)
        onContentYChanged: if (contentY + height > contentHeight - cellHeight * 3) page.more()
        onCurrentIndexChanged: if (currentIndex >= count - columns * 2) page.more()
        delegate: Item {
            width: grid.cellWidth; height: grid.cellHeight
            PosterCard {
                width: grid.cellWidth - Theme.px(18)
                item: modelData
                focus: GridView.isCurrentItem
                onActivated: { grid.currentIndex = index; Theme.nav.openItem(modelData) }
            }
        }
    }

    Text {
        textFormat: Text.PlainText
        anchors.centerIn: grid
        visible: !page.loading && page.items.length === 0
        text: I18n.s.noResults
        color: Theme.dim
        font.pixelSize: Theme.fontNormal
    }
}
