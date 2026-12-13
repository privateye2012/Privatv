import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// Search across every add-on catalog that supports it.
FocusScope {
    id: page
    property var groups: []
    property bool searching: false
    property bool thinking: false       // waiting for the AI
    property string aiError: ""

    // "What do you feel like watching?": the AI's list goes first.
    function askAi() {
        var q = field.text.trim()
        if (q.length < 3 || thinking) return
        thinking = true
        aiError = ""
        Ai.suggest(q, function(r) {
            page.thinking = false
            if (!r.ok) { page.aiError = I18n.s["aiError_" + r.error] || I18n.s.aiError_network; return }
            var rest = page.groups.filter(function(g) { return !g.ai })
            page.groups = [{ kind: "preset", ai: true, items: r.items, name: r.title || q, type: "" }].concat(rest)
            results.currentIndex = 0
            results.forceActiveFocus()
        })
    }

    Component.onCompleted: field.forceActiveFocus()

    function run() {
        var q = field.text.trim()
        groups = groups.filter(function(g) { return g.ai })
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
        width: parent.width - Theme.px(120) - (aiBtn.visible ? aiBtn.width + Theme.px(24) : 0)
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
        Keys.onRightPressed: (event) => {
            if (aiBtn.visible && cursorPosition === text.length) aiBtn.forceActiveFocus()
            else event.accepted = false
        }
    }

    TvButton {
        id: aiBtn
        visible: Ai.enabled
        anchors { left: field.right; leftMargin: Theme.px(24); verticalCenter: field.verticalCenter }
        icon: "✨"
        text: page.thinking ? I18n.s.aiThinking : I18n.s.aiAsk
        primary: field.text.trim().length >= 3
        onClicked: page.askAi()
        Keys.onLeftPressed: field.forceActiveFocus()
        Keys.onDownPressed: if (results.count) results.forceActiveFocus()
    }
    Text {
        id: aiHint
        anchors { left: field.left; leftMargin: Theme.px(30); top: field.bottom; topMargin: Theme.px(10) }
        width: page.width - Theme.px(180)
        visible: Ai.enabled
        text: page.aiError !== "" ? "⚠ " + page.aiError : I18n.s.aiHint
        color: page.aiError !== "" ? Theme.accent2 : Theme.dim
        font.pixelSize: Theme.fontSmall
        elide: Text.ElideRight
    }

    ListView {
        id: results
        anchors { top: field.bottom; topMargin: Theme.px(60); left: parent.left; leftMargin: Theme.px(60); right: parent.right; bottom: parent.bottom }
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
            title: modelData.ai ? "✨ " + modelData.name
                 : (I18n.s["cat_" + modelData.name] || modelData.name) + " · " + (modelData.type === "movie" ? I18n.s.movies : modelData.type === "series" ? I18n.s.series : modelData.type)
            focus: ListView.isCurrentItem
        }
        Keys.onUpPressed: (event) => {
            if (currentIndex > 0) currentIndex--
            else field.forceActiveFocus()
        }
    }

    Text {
        anchors.centerIn: parent
        visible: page.thinking || (page.groups.length === 0 && field.text.trim().length >= 2)
        text: page.thinking ? "✨ " + I18n.s.aiThinkingLong : page.searching ? I18n.s.loading : I18n.s.noResults
        color: Theme.dim
        font.pixelSize: Theme.fontLarge
    }
}
