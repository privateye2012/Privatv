import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// Search across every add-on catalog that supports it, plus browsing:
// Filmes / Séries, Mais vistos / Melhor avaliados / Novidades, and the
// categories (Ação, Comédia...). With nothing typed, the rows are the
// chosen category; with a name, the results follow the same filters.
FocusScope {
    id: page
    readonly property real side: Theme.px(Theme.phone ? 24 : 60)
    property var groups: []
    property bool searching: false
    property bool thinking: false       // waiting for the AI

    readonly property string cinemeta: "https://v3-cinemeta.strem.io/manifest.json"
    // Filters.
    property string type: ""            // "", "movie", "series"
    property string sort: "top"         // "top", "imdbRating", "year"
    property string genre: ""           // "" = every category
    readonly property var genreList: ["Action", "Adventure", "Animation", "Comedy", "Crime", "Documentary",
                                      "Drama", "Family", "Fantasy", "History", "Horror", "Mystery", "Romance",
                                      "Sci-Fi", "Thriller", "War", "Western", "Biography", "Sport"]
    readonly property bool typing: field.text.trim().length >= 2
    function genreName(g) { return I18n.s["genre_" + g] || g }
    function typeName(t) { return t === "movie" ? I18n.s.movies : I18n.s.series }

    // ---------------------------------------------------------- browsing
    // The rows with nothing typed: the chosen order, type and category.
    readonly property var browseRows: {
        var types = type ? [type] : ["movie", "series"]
        var sortName = sort === "top" ? I18n.s.cat_top : sort === "imdbRating" ? I18n.s.searchBest : I18n.s.searchNew
        var rows = []
        if (sort === "year") {
            // News: this year and the last two, per type (no category filter).
            var y = new Date().getFullYear()
            for (var k = 0; k < 3; ++k)
                types.forEach(function(t) {
                    rows.push({ kind: "catalog", addon: page.cinemeta, type: t, id: "year", genre: String(y - k),
                                title: String(y - k) + " · " + page.typeName(t) })
                })
            return rows
        }
        if (genre) {
            types.forEach(function(t) {
                rows.push({ kind: "catalog", addon: page.cinemeta, type: t, id: sort, genre: genre,
                            title: page.genreName(genre) + " · " + sortName + " · " + page.typeName(t) })
            })
            return rows
        }
        types.forEach(function(t) {
            rows.push({ kind: "catalog", addon: page.cinemeta, type: t, id: sort, genre: "",
                        title: sortName + " · " + page.typeName(t) })
        })
        // Then every category, for the first type chosen.
        genreList.forEach(function(g) {
            rows.push({ kind: "catalog", addon: page.cinemeta, type: types[0], id: sort, genre: g,
                        title: page.genreName(g) + " · " + page.typeName(types[0]) })
        })
        return rows
    }

    // The results of a name, with the same filters: the type, and the order.
    readonly property var shownGroups: {
        var out = []
        for (var i = 0; i < groups.length; ++i) {
            var g = groups[i]
            if (!g.ai && type && g.type !== type) continue
            var items = (g.items || []).filter(function(m) {
                return (!page.type || !m.type || m.type === page.type)
                       && (!page.genre || !m.genres || m.genres.indexOf(page.genre) >= 0 || g.ai)
            })
            if (!g.ai && sort === "imdbRating")
                items = items.slice().sort(function(a, b) { return (parseFloat(b.imdbRating) || 0) - (parseFloat(a.imdbRating) || 0) })
            else if (!g.ai && sort === "year")
                items = items.slice().sort(function(a, b) { return (parseInt(b.releaseInfo || b.year) || 0) - (parseInt(a.releaseInfo || a.year) || 0) })
            if (!items.length) continue
            var c = {}
            for (var key in g) c[key] = g[key]
            c.items = items
            out.push(c)
        }
        return out
    }
    readonly property var model: typing || jimmy ? shownGroups : browseRows

    // ---------------------------------------------- Jimmy, with or without AI
    // What he is told or asked goes to Ai, which always answers (with a
    // service, or Jimmy by himself): some words, a list of titles, or both.
    property string aiAsked: ""
    property string answer: ""
    property string aiNote: ""          // why it was not the AI answering
    function askAi(auto) {
        var q = field.text.trim()
        if (q.length < 2 || q === aiAsked) return
        aiAsked = q
        thinking = true
        answer = ""
        aiNote = ""
        Ai.suggest(q, function(r) {
            if (page.aiAsked !== q) return          // a newer request took over
            page.thinking = false
            // Not understood, on its own, and the search found something: that.
            if (r.guess && auto && !page.jimmy && page.groups.length) return
            page.answer = r.answer || (r.ok ? "" : I18n.s.jimmyNothing)
            page.aiNote = r.note || ""
            var rest = page.jimmy ? [] : page.groups.filter(function(g) { return !g.ai })
            if (r.items && r.items.length)
                rest = [{ kind: "preset", ai: true, items: r.items, name: r.title || q, type: "" }].concat(rest)
            page.groups = rest
            results.currentIndex = 0
            if (rest.length && (!auto || !field.activeFocus)) results.forceActiveFocus()
        })
    }

    // A name ("Inception") or a request ("comédias dos anos 90 em família")?
    // Requests also go to Jimmy on their own, written or spoken.
    function looksLikeRequest(q) {
        var words = q.trim().split(/\s+/).filter(function(w) { return w }).length
        if (words >= 3 && /^(quem|qual|quais|quando|onde|como|porqu|quant|o que|que|de que|em que|who|what|when|where|how|why|quien|cual|cuando|qui|quel)/i.test(q.trim())) return true
        return words >= 4 || (words >= 2 && /(apetece|quero|algo|parecid|tipo|sobre|anos ?\d0|para ver|filmes? de|s[ée]ries? de|que (seja|tenha|n[ãa]o)|com |sem |recomend|sugere|melhores|mais vist|engra[çc]ad|assustador|rom[âa]ntic|infantil|fam[íi]lia|terror|com[ée]dia)/i.test(q))
    }
    Timer {
        id: aiTimer
        interval: 1500   // once the typing (or dictation) stops
        onTriggered: if (page.jimmy ? field.text.trim().length >= 3 : page.looksLikeRequest(field.text)) page.askAi(true)
    }
    // The 🔍 key (or "Falar e procurar" on the phone): start over.
    Keys.onPressed: (event) => {
        if (event.key === Qt.Key_Search) {
            field.text = ""; aiAsked = ""; groups = []; answer = ""; aiNote = ""; thinking = false; jimmy = false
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
    // where you say what you feel like and Jimmy picks.
    property bool jimmy: false
    function setJimmy(on) {
        jimmy = on
        answer = ""
        aiNote = ""
        field.forceActiveFocus()
    }

    TextField {
        id: field
        x: page.side; y: Theme.px(Theme.phone ? 30 : 50)
        width: parent.width - 2 * page.side
        height: Theme.px(80)
        placeholderText: page.jimmy ? I18n.s.jimmyPlaceholder : I18n.s.searchHint
        placeholderTextColor: Theme.dim
        color: Theme.text
        font.pixelSize: page.jimmy ? Theme.fontNormal : Theme.phone ? Theme.px(28) : Theme.fontLarge
        leftPadding: page.jimmy ? Theme.px(92) : Theme.px(80)
        selectByMouse: true
        background: Rectangle {
            radius: height / 2
            color: page.jimmy ? "#2a2340" : Theme.panel
            border.color: field.activeFocus ? Theme.focus : (page.jimmy ? Theme.accent : Theme.panel2)
            border.width: Theme.px(3)
            Behavior on color { ColorAnimation { duration: Theme.normal } }
            LineIcon {
                visible: !page.jimmy
                anchors { left: parent.left; leftMargin: Theme.px(30); verticalCenter: parent.verticalCenter }
                width: Theme.px(34); height: width
                name: "search"; color: Theme.dim
            }
            // Jimmy listens: his face at the start of the box.
            Image {
                visible: page.jimmy
                anchors { left: parent.left; leftMargin: Theme.px(14); verticalCenter: parent.verticalCenter }
                width: Theme.px(58); height: width
                source: "qrc:/PrivaTV/assets/jimmy-logo-small.png"
                sourceSize.width: 128; sourceSize.height: 128
                smooth: true; mipmap: true
            }
        }
        onTextChanged: {
            aiTimer.restart()
            if (!page.jimmy) debounce.restart()
            if (text.trim() === "") { page.aiAsked = ""; page.thinking = false; page.answer = ""; page.aiNote = ""; page.groups = [] }
        }
        // OK on the remote, or the keyboard's Enter / Go (phones send it this way).
        onAccepted: {
            aiTimer.stop()
            if (page.jimmy) { page.aiAsked = ""; page.askAi(false); return }
            debounce.stop(); page.run()
            if (page.looksLikeRequest(text)) page.askAi(true)
        }
        Keys.onDownPressed: askJimmy.forceActiveFocus()
    }

    // Small, under the box: "Não sabes o que ver? Pergunta ao Jimmy".
    Item {
        id: askJimmy
        anchors { left: field.left; leftMargin: Theme.px(26); top: field.bottom; topMargin: Theme.px(12) }
        width: askText.x + askText.implicitWidth; height: Math.max(askIcon.height, askText.implicitHeight) + Theme.px(6)
        readonly property bool lit: activeFocus || askMouse.containsMouse
        Image {
            id: askIcon
            visible: !page.jimmy
            width: visible ? Theme.px(30) : 0; height: Theme.px(30)
            anchors.verticalCenter: askText.verticalCenter
            source: "qrc:/PrivaTV/assets/jimmy-logo-small.png"
            sourceSize.width: 64; sourceSize.height: 64
            smooth: true; mipmap: true
        }
        Text {
            textFormat: Text.PlainText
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
        MouseArea { id: askMouse; anchors.fill: parent; anchors.margins: -Theme.px(12); hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: page.setJimmy(!page.jimmy) }
        Keys.onReturnPressed: page.setJimmy(!page.jimmy)
        Keys.onEnterPressed: page.setJimmy(!page.jimmy)
        Keys.onUpPressed: field.forceActiveFocus()
        Keys.onDownPressed: filters.focusFirst()
    }
    Text {
        textFormat: Text.PlainText
        id: aiHint
        // Phone: under the button, on up to three lines (it is cut short otherwise).
        x: Theme.phone ? field.x + Theme.px(8) : askJimmy.x + askJimmy.width + Theme.px(24)
        y: Theme.phone ? askJimmy.y + askJimmy.height + Theme.px(8) : askJimmy.y + (askJimmy.height - height) / 2
        width: Theme.phone ? field.width - Theme.px(16) : field.x + field.width - x
        wrapMode: Theme.phone ? Text.WordWrap : Text.NoWrap
        maximumLineCount: Theme.phone ? 3 : 1
        visible: page.jimmy || page.aiNote !== ""
        text: page.aiNote !== "" ? page.aiNote : I18n.s.jimmyHint
        color: page.aiNote !== "" ? Theme.accent2 : Theme.dim
        font.pixelSize: Theme.fs(Theme.phone ? 22 : 17)
        elide: Text.ElideRight
    }

    // What Jimmy answered, in words.
    Rectangle {
        id: answerBox
        visible: page.answer !== "" && !page.thinking
        anchors { left: field.left; right: field.right; topMargin: Theme.px(18)
                  top: Theme.phone && aiHint.visible ? aiHint.bottom : askJimmy.bottom }
        height: Math.max(answerFace.height, answerText.implicitHeight) + Theme.px(32)
        radius: Theme.px(20)
        color: "#2a2340"
        Image {
            id: answerFace
            anchors { left: parent.left; leftMargin: Theme.px(18); top: parent.top; topMargin: Theme.px(16) }
            width: Theme.px(Theme.phone ? 48 : 44); height: width
            source: "qrc:/PrivaTV/assets/jimmy-logo-small.png"
            sourceSize.width: 128; sourceSize.height: 128
            smooth: true; mipmap: true
        }
        Text {
            id: answerText
            textFormat: Text.PlainText
            anchors { left: answerFace.right; leftMargin: Theme.px(18); right: parent.right; rightMargin: Theme.px(24)
                      verticalCenter: parent.verticalCenter }
            text: page.answer
            color: Theme.text
            font.pixelSize: Theme.phone ? Theme.fontSmall : Theme.px(24)
            lineHeight: 1.15
            wrapMode: Text.WordWrap
            maximumLineCount: Theme.phone ? 12 : 6
            elide: Text.ElideRight
        }
    }

    // ---------------------------------------------------------- filters
    // Line 1: Tudo · Filmes · Séries   |   Mais vistos · Melhor avaliados · Novidades
    // Line 2: the categories, sliding along.
    FocusScope {
        id: filters
        // Phone: both lines run to the screen's edge and slide sideways.
        anchors { left: field.left; top: answerBox.visible ? answerBox.bottom : Theme.phone && aiHint.visible ? aiHint.bottom : askJimmy.bottom; topMargin: Theme.px(18)
                  right: Theme.phone ? page.right : field.right }
        height: line1Flick.height + Theme.px(12) + genres.height
        property int col1: 0
        function focusFirst() { var b = chips1.itemAt(col1); if (b) b.forceActiveFocus() }
        readonly property var opts1: [
            { k: "type", v: "", label: I18n.s.calendarAll },
            { k: "type", v: "movie", label: I18n.s.movies },
            { k: "type", v: "series", label: I18n.s.series },
            // (Phones may have no 🔥 ✨: a blank gap instead.)
            { k: "sort", v: "top", label: (Theme.phone ? "" : "🔥 ") + I18n.s.cat_top },
            { k: "sort", v: "imdbRating", label: "★ " + I18n.s.searchBest },
            { k: "sort", v: "year", label: (Theme.phone ? "" : "✨ ") + I18n.s.searchNew }
        ]
        Flickable {
            id: line1Flick
            width: parent.width
            height: line1.height
            contentWidth: line1.width + Theme.px(24)
            interactive: contentWidth > width
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            clip: true
        Row {
            id: line1
            spacing: Theme.px(10)
            Repeater {
                id: chips1
                model: filters.opts1
                TvButton {
                    required property var modelData
                    required property int index
                    text: modelData.label
                    selected: page[modelData.k] === modelData.v
                    onClicked: page[modelData.k] = modelData.v
                    onActiveFocusChanged: if (activeFocus) {
                        filters.col1 = index
                        // Keep the one with focus in view.
                        if (x < line1Flick.contentX) line1Flick.contentX = x
                        else if (x + width > line1Flick.contentX + line1Flick.width)
                            line1Flick.contentX = Math.min(line1Flick.contentWidth - line1Flick.width, x + width - line1Flick.width + Theme.px(24))
                    }
                    Keys.onLeftPressed: (event) => {
                        if (index > 0) chips1.itemAt(index - 1).forceActiveFocus()
                        else event.accepted = false
                    }
                    Keys.onRightPressed: if (index < chips1.count - 1) chips1.itemAt(index + 1).forceActiveFocus()
                    Keys.onUpPressed: askJimmy.forceActiveFocus()
                    Keys.onDownPressed: genres.forceActiveFocus()
                }
            }
        }
        }
        // The categories: OK picks one (again: all of them).
        ListView {
            id: genres
            anchors { top: line1Flick.bottom; topMargin: Theme.px(12); left: parent.left; right: parent.right }
            height: Theme.px(56)
            rightMargin: Theme.px(24)
            boundsBehavior: Flickable.StopAtBounds
            orientation: ListView.Horizontal
            spacing: Theme.px(8)
            clip: true
            opacity: page.sort === "year" ? 0.4 : 1
            model: [""].concat(page.genreList)
            // Phone: the finger moves it (no pulling back to the current one).
            highlightRangeMode: Theme.phone ? ListView.NoHighlightRange : ListView.ApplyRange
            preferredHighlightBegin: Theme.px(200)
            preferredHighlightEnd: width - Theme.px(200)
            highlightMoveDuration: Theme.normal
            keyNavigationEnabled: true
            delegate: Rectangle {
                required property string modelData
                required property int index
                readonly property bool on: page.genre === modelData
                readonly property bool lit: genres.activeFocus && ListView.isCurrentItem
                height: genres.height
                width: gText.implicitWidth + Theme.px(36)
                radius: height / 2
                color: on ? Theme.accent : lit ? Theme.panel2 : Theme.panel
                border.width: Theme.px(3)
                border.color: lit ? Theme.focus : "transparent"
                Text {
                    textFormat: Text.PlainText
                    id: gText
                    anchors.centerIn: parent
                    text: modelData === "" ? I18n.s.searchAllGenres : page.genreName(modelData)
                    color: parent.on || parent.lit ? Theme.text : Theme.dim
                    font.pixelSize: Theme.fontSmall
                    font.bold: parent.on
                }
                MouseArea { anchors.fill: parent; onClicked: { genres.currentIndex = index; page.genre = modelData } }
            }
            Keys.onReturnPressed: page.genre = (page.genre === model[currentIndex] ? "" : model[currentIndex])
            Keys.onEnterPressed: page.genre = (page.genre === model[currentIndex] ? "" : model[currentIndex])
            Keys.onLeftPressed: (event) => { if (currentIndex > 0) currentIndex--; else event.accepted = false }
            Keys.onUpPressed: filters.focusFirst()
            Keys.onDownPressed: if (results.count) results.forceActiveFocus()
        }
    }

    ListView {
        id: results
        anchors { top: filters.bottom; topMargin: Theme.px(24); left: parent.left; leftMargin: page.side; right: parent.right; bottom: parent.bottom }
        model: page.model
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
            title: modelData.kind === "catalog" ? modelData.title
                 : modelData.ai ? I18n.s.jimmySuggests + " · " + modelData.name
                 : (I18n.s["cat_" + modelData.name] || modelData.name) + " · " + (modelData.type === "movie" ? I18n.s.movies : modelData.type === "series" ? I18n.s.series : modelData.type)
            focus: ListView.isCurrentItem
        }
        Keys.onUpPressed: (event) => {
            if (currentIndex > 0) currentIndex--
            else genres.forceActiveFocus()
        }
    }

    Text {
        textFormat: Text.PlainText
        anchors.centerIn: results
        width: results.width - page.side
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        visible: page.thinking || (page.shownGroups.length === 0 && page.typing && !page.jimmy)
        text: page.thinking ? I18n.s.jimmyThinking : page.searching ? I18n.s.loading : I18n.s.noResults
        color: Theme.dim
        font.pixelSize: Theme.fontLarge
    }
}
