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
                if (!(auto && r.error === "none" && page.groups.length)) page.aiError = I18n.s["aiError_" + r.error] || I18n.s.aiError_network
                return
            }
            var rest = page.jimmy ? [] : page.groups.filter(function(g) { return !g.ai })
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
            field.text = ""; aiAsked = ""; groups = []; aiError = ""; thinking = false; jimmy = false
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
            if (!g.items || !g.items.length) return
            // Jimmy's picks first, then films, series, and the rest (channels…).
            function rank(x) { return x.ai ? 0 : x.type === "movie" ? 1 : x.type === "series" ? 2 : 3 }
            var list = page.groups.concat([{ kind: "preset", items: g.items, name: g.name, type: g.type }])
            page.groups = list.map(function(x, i) { return { x: x, i: i } })
                              .sort(function(a, b) { return (rank(a.x) - rank(b.x)) || (a.i - b.i) })
                              .map(function(o) { return o.x })
        })
    }
    Timer { id: debounce; interval: 700; onTriggered: page.run() }
    Timer { id: doneTimer; interval: 8000; onTriggered: page.searching = false }

    // Two ways in: the normal search (names), and "Pergunta ao Jimmy",
    // where you say what you feel like and the assistant picks.
    property bool jimmy: false
    function setJimmy(on) {
        jimmy = on
        aiError = ""
        field.forceActiveFocus()
    }

    TextField {
        id: field
        x: Theme.px(60); y: Theme.px(50)
        width: parent.width - Theme.px(120)
        height: Theme.px(80)
        placeholderText: page.jimmy ? I18n.s.jimmyPlaceholder : "⌕  " + I18n.s.searchHint
        placeholderTextColor: Theme.dim
        color: Theme.text
        font.pixelSize: page.jimmy ? Theme.fontNormal : Theme.fontLarge
        leftPadding: page.jimmy ? Theme.px(92) : Theme.px(30)
        selectByMouse: true
        background: Rectangle {
            radius: height / 2
            color: page.jimmy ? "#2a2340" : Theme.panel
            border.color: field.activeFocus ? Theme.focus : (page.jimmy ? Theme.accent : Theme.panel2)
            border.width: Theme.px(3)
            Behavior on color { ColorAnimation { duration: Theme.normal } }
            // Jimmy listens: his face at the start of the box.
            Image {
                visible: page.jimmy
                anchors { left: parent.left; leftMargin: Theme.px(14); verticalCenter: parent.verticalCenter }
                width: Theme.px(58); height: width
                source: "qrc:/PrivaTV/assets/jimmy-logo.png"
                sourceSize.width: 128; sourceSize.height: 128
                smooth: true; mipmap: true
            }
        }
        onTextChanged: {
            if (!page.jimmy) { debounce.restart(); aiTimer.restart() }
            if (text.trim() === "") { page.aiAsked = ""; page.thinking = false }
        }
        Keys.onReturnPressed: {
            aiTimer.stop()
            if (page.jimmy) { page.aiAsked = ""; page.askAi(false); return }
            debounce.stop(); page.run()
            if (Ai.enabled && page.looksLikeRequest(text)) page.askAi(true)
        }
        Keys.onDownPressed: {
            if (askJimmy.visible) askJimmy.forceActiveFocus()
            else if (results.count) results.forceActiveFocus()
        }
    }

    // Small, under the box: "Não sabes o que ver? Pergunta ao Jimmy".
    Item {
        id: askJimmy
        visible: Ai.enabled
        anchors { left: field.left; leftMargin: Theme.px(26); top: field.bottom; topMargin: Theme.px(12) }
        width: askText.x + askText.implicitWidth; height: Math.max(askIcon.height, askText.implicitHeight) + Theme.px(6)
        readonly property bool lit: activeFocus || askMouse.containsMouse
        Image {
            id: askIcon
            visible: !page.jimmy
            width: visible ? Theme.px(30) : 0; height: Theme.px(30)
            anchors.verticalCenter: askText.verticalCenter
            source: "qrc:/PrivaTV/assets/jimmy-logo.png"
            sourceSize.width: 64; sourceSize.height: 64
            smooth: true; mipmap: true
        }
        Text {
            id: askText
            x: askIcon.width + (askIcon.visible ? Theme.px(10) : 0)
            text: page.jimmy ? "←  " + I18n.s.jimmyBack : I18n.s.askJimmy
            color: askJimmy.lit ? Theme.text : Theme.accent2
            font.pixelSize: Theme.fontSmall
            font.bold: askJimmy.lit
        }
        Rectangle {
            anchors { top: askText.bottom; left: askText.left }
            width: askJimmy.activeFocus ? askText.implicitWidth : 0
            height: Theme.px(2); color: Theme.focus
            Behavior on width { NumberAnimation { duration: Theme.normal } }
        }
        MouseArea { id: askMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: page.setJimmy(!page.jimmy) }
        Keys.onReturnPressed: page.setJimmy(!page.jimmy)
        Keys.onEnterPressed: page.setJimmy(!page.jimmy)
        Keys.onUpPressed: field.forceActiveFocus()
        Keys.onDownPressed: if (results.count) results.forceActiveFocus()
    }
    Text {
        id: aiHint
        anchors { left: field.left; leftMargin: Theme.px(26); top: askJimmy.bottom; topMargin: Theme.px(6); right: field.right }
        visible: Ai.enabled && (page.jimmy || page.aiError !== "")
        text: page.aiError !== "" ? "⚠ " + page.aiError : I18n.s.jimmyHint
        color: page.aiError !== "" ? Theme.accent2 : Theme.dim
        font.pixelSize: Theme.px(17)
        elide: Text.ElideRight
    }

    ListView {
        id: results
        anchors { top: field.bottom; topMargin: aiHint.visible ? Theme.px(100) : Theme.px(64); left: parent.left; leftMargin: Theme.px(60); right: parent.right; bottom: parent.bottom }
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
            title: modelData.ai ? I18n.s.jimmySuggests + " · " + modelData.name
                 : (I18n.s["cat_" + modelData.name] || modelData.name) + " · " + (modelData.type === "movie" ? I18n.s.movies : modelData.type === "series" ? I18n.s.series : modelData.type)
            focus: ListView.isCurrentItem
        }
        Keys.onUpPressed: (event) => {
            if (currentIndex > 0) currentIndex--
            else if (askJimmy.visible) askJimmy.forceActiveFocus()
            else field.forceActiveFocus()
        }
    }

    Text {
        anchors.centerIn: parent
        visible: page.thinking || (page.groups.length === 0 && field.text.trim().length >= 2 && !page.jimmy)
        text: page.thinking ? I18n.s.jimmyThinking : page.searching ? I18n.s.loading : I18n.s.noResults
        color: Theme.dim
        font.pixelSize: Theme.fontLarge
    }
}
