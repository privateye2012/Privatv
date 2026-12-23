import QtQuick
import PrivaTV
import PrivaTV.Core

// A friend wrote (or recommended a title): a card in the corner for a few
// seconds, with a short chime. It takes no focus (the chat is in Amigos;
// on a phone a tap on it opens it). Never during a film: no card and no
// sound then; when it ends, one card says what came in meanwhile.
Item {
    id: card
    property bool held: false           // a film is playing
    property var waiting: []            // came in while held or while another was showing
    property bool duringFilm: false     // some of "waiting" came in during the film
    property var current: null          // {kind, title/fromName, text, ...} or {kind: "summary", ...}

    function add(what) {
        waiting = waiting.concat([what])
        if (held) duringFilm = true
        next()
    }
    function next() {
        if (held || shown || !waiting.length) return
        var list = waiting
        var c
        waiting = []
        if (list.length === 1) {
            c = Object.assign({}, list[0])
        } else {
            var names = []
            var msgs = 0, recs = 0
            list.forEach(function(w) {
                if (w.kind === "rec") recs++; else msgs++
                var n = w.fromName || w.title || ""
                if (n && names.indexOf(n) < 0) names.push(n)
            })
            c = { kind: "summary", messages: msgs, recs: recs, names: names }
        }
        c.film = duringFilm
        current = c
        duringFilm = false
        shown = true
        hideTimer.restart()
        NavSound.play(3)                 // the chime (its own setting; not during a film)
    }
    property bool shown: false
    onHeldChanged: {
        if (held && shown) { shown = false; hideTimer.stop(); nextTimer.stop() }
        if (!held) nextTimer.restart()   // a moment after the film closes
    }
    function open() {
        if (!current) return
        shown = false
        if (current.kind === "rec") Theme.nav.openItem({ type: current.type, id: current.id, name: current.name, poster: current.poster })
        else if (current.kind === "message") Theme.nav.openChat(current.chatId)
        else Theme.nav.openFriends()
    }

    readonly property string heading: !current ? ""
        : current.kind === "summary" ? (current.film ? I18n.s.friendsWhileFilm : I18n.s.friendsNews)
        : current.kind === "rec" ? I18n.s.recFrom.replace("%1", current.fromName || "?")
        : current.group ? I18n.s.messageIn.replace("%1", current.fromName || "?").replace("%2", current.title || "")
        : I18n.s.messageFrom.replace("%1", current.fromName || current.title || "?")
    readonly property string line: !current ? ""
        : current.kind === "summary"
          ? [current.messages ? I18n.s.newMessagesN.replace("%1", current.messages) : "",
             current.recs ? I18n.s.newRecsN.replace("%1", current.recs) : ""].filter(function(x) { return x }).join(" · ")
            + (current.names.length ? " · " + current.names.slice(0, 3).join(", ") : "")
        : current.kind === "rec" ? (current.name || "")
        : (current.text || "")

    anchors { right: parent.right; top: parent.top }
    width: Theme.phone ? parent.width : Math.min(parent.width, Theme.px(760))
    height: Theme.px(Theme.phone ? 150 : 200)
    opacity: shown ? 1 : 0
    visible: opacity > 0
    z: 1001
    Behavior on opacity { NumberAnimation { duration: Theme.normal } }

    // No box on the TV (the corner darkens, like the other alerts); a
    // banner on the phone.
    Rectangle {
        anchors.fill: parent
        visible: !Theme.phone
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: "#00000000" }
            GradientStop { position: 0.45; color: "#a0000000" }
            GradientStop { position: 1.0; color: "#d0000000" }
        }
    }
    Rectangle {
        visible: Theme.phone
        anchors { fill: parent; margins: Theme.px(12) }
        radius: Theme.px(22)
        color: Theme.panel
        border.color: Theme.accent
        border.width: Theme.px(2)
    }
    MouseArea { anchors.fill: parent; enabled: card.shown; onClicked: card.open() }

    Row {
        id: content
        anchors { right: parent.right; rightMargin: Theme.px(Theme.phone ? 34 : 56)
                  top: parent.top; topMargin: Theme.px(Theme.phone ? 34 : 44) - (1 - card.opacity) * Theme.px(20) }
        spacing: Theme.px(20)
        layoutDirection: Theme.phone ? Qt.LeftToRight : Qt.RightToLeft
        Rectangle {
            id: mark
            width: Theme.px(Theme.phone ? 76 : 84); height: width; radius: width / 2
            color: Theme.accent
            visible: !(card.current && card.current.kind === "rec" && card.current.poster)
            LineIcon {
                anchors.centerIn: parent
                width: parent.width * 0.55; height: width
                name: card.current && card.current.kind === "summary" ? "users" : "chat"
                color: "white"
            }
        }
        Image {
            visible: !mark.visible
            height: Theme.px(Theme.phone ? 84 : 120); width: height * 2 / 3
            source: card.current && card.current.kind === "rec" ? (card.current.poster || "") : ""
            fillMode: Image.PreserveAspectCrop
            sourceSize.width: 160
            asynchronous: true
        }
        Column {
            width: (Theme.phone ? card.width - Theme.px(68) : Theme.px(500)) - mark.width - content.spacing
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.px(6)
            Text {
                textFormat: Text.PlainText
                width: parent.width
                horizontalAlignment: Theme.phone ? Text.AlignLeft : Text.AlignRight
                text: card.heading
                color: Theme.accent2
                font.pixelSize: Theme.fontSmall; font.bold: true
                elide: Text.ElideRight
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                horizontalAlignment: Theme.phone ? Text.AlignLeft : Text.AlignRight
                text: card.line
                color: Theme.text; font.pixelSize: Theme.phone ? Theme.fontNormal : Theme.fontLarge; font.bold: true
                style: Text.Raised; styleColor: "#80000000"
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                visible: !Theme.phone
                horizontalAlignment: Text.AlignRight
                text: I18n.s.friendsWhere
                color: Theme.dim; font.pixelSize: Theme.fontSmall
                elide: Text.ElideRight
            }
        }
    }
    Timer { id: hideTimer; interval: 8000; onTriggered: { card.shown = false; nextTimer.restart() } }
    Timer { id: nextTimer; interval: 1200; onTriggered: card.next() }
}
