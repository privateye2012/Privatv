import QtQuick
import PrivaTV
import PrivaTV.Core

// While a film opens: who is in it, one person at a time, each with a
// different fact (Tmdb.castFacts). Everyone once, then again with another.
// `side`: the narrow column beside the game; otherwise photo and text side
// by side.
Item {
    id: cf
    property var people: []
    property bool running: false
    property bool side: false
    property real photoPart: 0.72         // of the column's width
    property real u: Theme.u
    function s(v) { return Math.round(v * u) }
    readonly property bool any: cards.length > 0
    property var cards: []
    property int index: 0
    readonly property var card: cards[index] || null
    implicitHeight: body.height

    onPeopleChanged: { cards = deal(); index = 0 }

    function list(a) {
        a = a || []
        return a.length < 2 ? (a[0] || "") : a.slice(0, -1).join(", ") + " " + I18n.s.listAnd + " " + a[a.length - 1]
    }
    // Everything there is to say about one person.
    function factsOf(p) {
        var t = I18n.s, out = [], loc = Qt.locale(I18n.language.replace("-", "_"))
        var born = p.born || "", full = born.length === 10
        var day = full ? new Date(Number(born.slice(0, 4)), Number(born.slice(5, 7)) - 1, Number(born.slice(8))) : null
        var when = full ? day.toLocaleDateString(loc, t.castDate) : born
        if (when && p.place) out.push((full ? t.castBornDayIn : t.castBornYearIn).replace("%1", when).replace("%2", p.place))
        else if (full) out.push(t.castBornDay.replace("%1", when))
        var first = p.premiere || ""
        if (full && first.length === 10) {
            var age = Number(first.slice(0, 4)) - Number(born.slice(0, 4)) - (first.slice(5) < born.slice(5) ? 1 : 0)
            if (age > 0 && age < 110) out.push(t.castAge.replace("%1", age))
        }
        if (p.awards && p.awards.length)
            out.push(p.awardCount > p.awards.length ? t.castAwards.replace("%1", p.awardCount).replace("%2", list(p.awards))
                                                    : t.castAward.replace("%1", list(p.awards)))
        if (p.height) out.push(t.castHeight.replace("%1", Number(p.height).toLocaleString(loc, "f", 2)))
        if (p.languages && p.languages.length > 1) out.push(t.castLanguages.replace("%1", list(p.languages)))
        if (p.instruments && p.instruments.length) out.push(t.castInstruments.replace("%1", list(p.instruments)))
        if (p.bio) out.push(p.bio)
        return out
    }
    function shuffled(a) {
        a = a.slice()
        for (var i = a.length - 1; i > 0; --i) { var k = Math.floor(Math.random() * (i + 1)); var x = a[i]; a[i] = a[k]; a[k] = x }
        return a
    }
    function deal() {
        var all = (people || []).map(function(p) { return { p: p, facts: shuffled(factsOf(p)) } })
        var out = []
        for (var round = 0; round < 7; ++round)
            all.forEach(function(x) {
                if (round < x.facts.length || (round === 0 && !x.facts.length))
                    out.push({ name: x.p.name, character: x.p.character || "", photo: x.p.photo || "", fact: x.facts[round] || "" })
            })
        return out
    }
    Timer {
        // Time to read it: longer texts stay longer.
        interval: 5000 + (cf.card ? cf.card.fact.length * 35 : 0)
        repeat: true
        running: cf.running && cf.cards.length > 1
        onTriggered: change.restart()
    }
    SequentialAnimation {
        id: change
        NumberAnimation { target: body; property: "opacity"; to: 0; duration: Theme.normal }
        ScriptAction { script: cf.index = (cf.index + 1) % Math.max(1, cf.cards.length) }
        NumberAnimation { target: body; property: "opacity"; to: 1; duration: Theme.normal }
    }
    // The next photo is fetched before its turn.
    Image {
        visible: false
        asynchronous: true
        sourceSize.width: 500
        source: cf.running && cf.cards.length > 1 ? cf.cards[(cf.index + 1) % cf.cards.length].photo : ""
    }

    Item {
        id: body
        width: parent.width
        height: cf.side ? photo.height + cf.s(18) + words.height : Math.max(photo.height, words.height)
        Rectangle {
            id: photo
            anchors.horizontalCenter: cf.side ? parent.horizontalCenter : undefined
            width: cf.side ? Math.min(cf.width * cf.photoPart, cf.s(240)) : cf.s(170)
            height: Math.round(width * 1.25)
            color: "#26ffffff"
            Text {
                textFormat: Text.PlainText
                anchors.centerIn: parent
                visible: face.status !== Image.Ready
                text: cf.card ? cf.card.name.split(" ").filter(function(w) { return w }).map(function(w) { return w[0] }).slice(0, 2).join("") : ""
                color: "#b0ffffff"; font.pixelSize: photo.width * 0.32; font.bold: true
            }
            Image {
                id: face
                anchors.fill: parent
                asynchronous: true
                fillMode: Image.PreserveAspectCrop
                verticalAlignment: Image.AlignTop       // faces are at the top
                sourceSize.width: 500
                source: cf.card ? cf.card.photo : ""
            }
            Rectangle { anchors.fill: parent; color: "transparent"; border.color: "#40ffffff"; border.width: Math.max(1, cf.s(2)) }
        }
        Column {
            id: words
            anchors {
                left: cf.side ? parent.left : photo.right
                leftMargin: cf.side ? 0 : cf.s(28)
                right: parent.right
                top: cf.side ? photo.bottom : undefined
                topMargin: cf.side ? cf.s(18) : 0
                verticalCenter: cf.side ? undefined : parent.verticalCenter
            }
            spacing: cf.s(6)
            readonly property int align: cf.side ? Text.AlignHCenter : Text.AlignLeft
            Text {
                textFormat: Text.PlainText
                width: parent.width; horizontalAlignment: words.align
                text: I18n.s.castTitle
                color: Theme.accent2; font.pixelSize: cf.s(18); font.bold: true
                elide: Text.ElideRight
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width; horizontalAlignment: words.align
                text: cf.card ? cf.card.name : ""
                color: "white"; font.pixelSize: cf.s(30); font.bold: true
                wrapMode: Text.WordWrap; maximumLineCount: 2; elide: Text.ElideRight
            }
            Text {
                textFormat: Text.PlainText
                visible: text !== ""
                width: parent.width; horizontalAlignment: words.align
                text: cf.card && cf.card.character ? I18n.s.castAs.replace("%1", cf.card.character) : ""
                color: Theme.dim; font.pixelSize: cf.s(20)
                elide: Text.ElideRight
            }
            Text {
                textFormat: Text.PlainText
                visible: text !== ""
                width: parent.width; horizontalAlignment: words.align
                topPadding: cf.s(8)
                text: cf.card ? cf.card.fact : ""
                color: "#e8ffffff"; font.pixelSize: cf.s(23); lineHeight: 1.15
                wrapMode: Text.WordWrap; maximumLineCount: cf.side ? 9 : 6; elide: Text.ElideRight
            }
        }
    }
}
