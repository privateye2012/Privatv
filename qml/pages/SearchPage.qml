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
    property string aiAsked: ""
    function askAi(auto) {
        var q = field.text.trim()
        if (q.length < 3 || q === aiAsked) return
        aiAsked = q
        thinking = true
        aiError = ""
        Ai.suggest(q, function(r) {
            if (page.aiAsked !== q) return          // a newer request took over
            page.thinking = false
            if (!r.ok) {
                if (!(auto && r.error === "none")) page.aiError = I18n.s["aiError_" + r.error] || I18n.s.aiError_network
                return
            }
            var rest = page.groups.filter(function(g) { return !g.ai })
            page.groups = [{ kind: "preset", ai: true, items: r.items, name: r.title || q, type: "" }].concat(rest)
            results.currentIndex = 0
            if (!auto || !field.activeFocus) results.forceActiveFocus()
        })
    }

    // A name ("Inception") or a request ("comédias dos anos 90 em família")?
    // Requests also go to the AI on their own, written or spoken.
    function looksLikeRequest(q) {
        var words = q.trim().split(/\s+/).filter(function(w) { return w }).length
        return words >= 4 || (words >= 2 && /(apetece|quero|algo|parecid|tipo|sobre|anos ?\d0|para ver|filmes? de|s[ée]ries? de|que (seja|tenha|n[ãa]o)|com |sem |recomend|sugere|melhores|engra[çc]ad|assustador|rom[âa]ntic|infantil|fam[íi]lia)/i.test(q))
    }
    Timer {
        id: aiTimer
        interval: 1500   // once the typing (or dictation) stops
        onTriggered: if (Ai.enabled && page.looksLikeRequest(field.text)) page.askAi(true)
    }
    // The 🔍 key (or "Falar e procurar" on the phone): start over.
    Keys.onPressed: (event) => {
        if (event.key === Qt.Key_Search) {
            field.text = ""; aiAsked = ""; groups = []; aiError = ""; thinking = false
            field.forceActiveFocus()
            event.accepted = true
        }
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
        onTextChanged: { debounce.restart(); aiTimer.restart(); if (text.trim() === "") { page.aiAsked = ""; page.thinking = false } }
        Keys.onReturnPressed: {
            debounce.stop(); page.run()
            aiTimer.stop()
            if (Ai.enabled && page.looksLikeRequest(text)) page.askAi(true)
        }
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
        onClicked: { page.aiAsked = ""; page.askAi(false) }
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
