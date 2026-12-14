import QtQuick
import PrivaTV
import PrivaTV.Core

// A new alert (a new episode, a film in the quality you wanted), shown for
// a few seconds in the top-right corner. It takes no focus: the alerts stay
// in "O meu perfil" → Avisos. Never on top of a film: they wait for it to end.
Rectangle {
    id: card
    property var queue: []
    property var current: null
    property bool held: false          // a film is playing
    function add(a) { queue = queue.concat([a]); next() }
    function next() {
        if (held || opacity > 0 || !queue.length) return
        current = queue[0]
        queue = queue.slice(1)
        opacity = 1
        hideTimer.restart()
    }
    onHeldChanged: if (held) { opacity = 0; hideTimer.stop() } else next()

    anchors { right: parent.right; rightMargin: Theme.px(40) }
    y: Theme.px(40) - (1 - opacity) * Theme.px(30)
    width: Theme.px(640)
    height: Theme.px(150)
    radius: Theme.px(20)
    color: "#f0161824"
    border.color: current && current.kind === "quality" ? "#4ade80" : "#fbbf24"
    border.width: Theme.px(3)
    opacity: 0
    visible: opacity > 0
    z: 1000
    clip: true
    Behavior on opacity { NumberAnimation { duration: Theme.normal } }

    Image {
        id: poster
        anchors { left: parent.left; top: parent.top; bottom: parent.bottom; margins: Theme.px(14) }
        width: height * 2 / 3
        source: card.current ? (card.current.poster || "") : ""
        fillMode: Image.PreserveAspectCrop
        sourceSize.width: 160
        asynchronous: true
    }
    Column {
        anchors { left: poster.right; leftMargin: Theme.px(20); right: parent.right; rightMargin: Theme.px(20); verticalCenter: parent.verticalCenter }
        spacing: Theme.px(6)
        Text {
            text: !card.current ? "" : card.current.kind === "quality" ? "● " + I18n.s.alertQualityTitle.replace("%1", card.current.quality)
                                                                       : "● " + I18n.s.alertEpisodeTitle
            color: card.current && card.current.kind === "quality" ? "#4ade80" : "#fbbf24"
            font.pixelSize: Theme.fontSmall; font.bold: true
        }
        Text {
            width: parent.width
            text: card.current ? card.current.name || "" : ""
            color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
            elide: Text.ElideRight
        }
        Text {
            width: parent.width
            text: !card.current ? "" : card.current.kind === "episode"
                  ? "T" + card.current.season + " E" + card.current.episode + (card.current.title && !/^(episode|episódio|episodio|épisode)\s*\d+$/i.test(card.current.title) ? " · " + card.current.title : "")
                  : I18n.s.alertWhere
            color: Theme.dim; font.pixelSize: Theme.fontSmall
            elide: Text.ElideRight
        }
    }
    Timer { id: hideTimer; interval: 9000; onTriggered: { card.opacity = 0; nextTimer.restart() } }
    Timer { id: nextTimer; interval: 600; onTriggered: card.next() }
}
