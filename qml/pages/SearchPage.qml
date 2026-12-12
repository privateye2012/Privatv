import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// Search across every add-on catalog that supports it.
FocusScope {
    id: page
    property var groups: []
    property bool searching: false

    Component.onCompleted: field.forceActiveFocus()

    function run() {
        var q = field.text.trim()
        groups = []
        if (q.length < 2) return
        searching = true
        doneTimer.restart()
        Addons.search(q, function(g) {
            if (field.text.trim() !== q) return
            page.groups = page.groups.concat([{ kind: "preset", items: g.items, name: g.name, type: g.type }])
        })
    }
    Timer { id: debounce; interval: 700; onTriggered: page.run() }
    Timer { id: doneTimer; interval: 8000; onTriggered: page.searching = false }

    TextField {
        id: field
        x: Theme.px(60); y: Theme.px(50)
        width: parent.width - Theme.px(120)
        height: Theme.px(80)
        placeholderText: "⌕  " + I18n.s.searchHint
        placeholderTextColor: Theme.dim
        color: Theme.text
        font.pixelSize: Theme.fontLarge
        leftPadding: Theme.px(30)
        selectByMouse: true
        background: Rectangle {
            radius: height / 2
            color: Theme.panel
            border.color: field.activeFocus ? Theme.focus : Theme.panel2
            border.width: Theme.px(3)
        }
        onTextChanged: debounce.restart()
        Keys.onReturnPressed: { debounce.stop(); page.run() }
        Keys.onDownPressed: if (results.count) results.forceActiveFocus()
    }

    ListView {
        id: results
        anchors { top: field.bottom; topMargin: Theme.px(40); left: parent.left; leftMargin: Theme.px(60); right: parent.right; bottom: parent.bottom }
        model: page.groups
        clip: true
        spacing: Theme.px(10)
        keyNavigationEnabled: true
        highlightRangeMode: ListView.ApplyRange
        preferredHighlightBegin: 0
        preferredHighlightEnd: Theme.px(400)
        highlightMoveDuration: Theme.normal
        cacheBuffer: Theme.px(600)
        delegate: CatalogRow {
            width: results.width
            descriptor: modelData
            title: (I18n.s["cat_" + modelData.name] || modelData.name) + " · " + (modelData.type === "movie" ? I18n.s.movies : modelData.type === "series" ? I18n.s.series : modelData.type)
            focus: ListView.isCurrentItem
        }
        Keys.onUpPressed: (event) => {
            if (currentIndex > 0) currentIndex--
            else field.forceActiveFocus()
        }
    }

    Text {
        anchors.centerIn: parent
        visible: page.groups.length === 0 && field.text.trim().length >= 2
        text: page.searching ? I18n.s.loading : I18n.s.noResults
        color: Theme.dim
        font.pixelSize: Theme.fontLarge
    }
}
