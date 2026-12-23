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

    // No box: the corner of the screen darkens a little behind the text.
    anchors { right: parent.right; top: parent.top }
    width: parent ? Math.min(parent.width, Theme.px(760)) : Theme.px(760)
    height: Theme.px(230)
    color: "transparent"
    opacity: 0
    visible: opacity > 0
    z: 1000
    Behavior on opacity { NumberAnimation { duration: Theme.normal } }
    readonly property color tint: current && current.kind === "quality" ? "#4ade80" : "#fbbf24"

    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: "#00000000" }
            GradientStop { position: 0.45; color: "#a0000000" }
            GradientStop { position: 1.0; color: "#d0000000" }
        }
    }
    Row {
        id: content
        anchors { right: parent.right; rightMargin: Theme.px(56); top: parent.top; topMargin: Theme.px(44) - (1 - card.opacity) * Theme.px(20) }
        spacing: Theme.px(22)
        layoutDirection: Qt.RightToLeft
        Image {
            id: poster
            height: Theme.px(130); width: height * 2 / 3
            source: card.current ? (card.current.poster || "") : ""
            fillMode: Image.PreserveAspectCrop
            sourceSize.width: 160
            asynchronous: true
        }
        Column {
            width: Theme.px(440)
            anchors.verticalCenter: poster.verticalCenter
            spacing: Theme.px(6)
            Text {
                textFormat: Text.PlainText
                anchors.right: parent.right
                text: !card.current ? "" : card.current.kind === "quality" ? I18n.s.alertQualityTitle.replace("%1", card.current.quality)
                                                                           : I18n.s.alertEpisodeTitle
                color: card.tint
                font.pixelSize: Theme.fontSmall; font.bold: true
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                horizontalAlignment: Text.AlignRight
                text: card.current ? card.current.name || "" : ""
                color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
                style: Text.Raised; styleColor: "#80000000"
                elide: Text.ElideRight
            }
            // The thin line, like a focused text button.
            Rectangle {
                anchors.right: parent.right
                width: Theme.px(90); height: Theme.px(3); radius: height / 2
                color: card.tint
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                horizontalAlignment: Text.AlignRight
                text: !card.current ? "" : card.current.kind === "episode"
                      ? "T" + card.current.season + " E" + card.current.episode + (card.current.title && !/^(episode|episódio|episodio|épisode)\s*\d+$/i.test(card.current.title) ? " · " + card.current.title : "")
                      : I18n.s.alertWhere
                color: Theme.dim; font.pixelSize: Theme.fontSmall
                elide: Text.ElideRight
            }
        }
    }
    Timer { id: hideTimer; interval: 9000; onTriggered: { card.opacity = 0; nextTimer.restart() } }
    Timer { id: nextTimer; interval: 600; onTriggered: card.next() }
}
