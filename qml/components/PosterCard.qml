import QtQuick
import PrivaTV
import PrivaTV.Core

// A poster in a catalog row. Grows and gets a white frame when selected.
Item {
    id: card
    property var item: ({})
    property real progress: -1          // 0..1 for "continue watching"
    property bool landscape: false
    signal activated()

    readonly property bool lit: activeFocus || mouse.containsMouse
    // Favourite / watching / watched, kept up to date with the library.
    readonly property var st: (Library.revision, Library.state(card.item.id || ""))
    readonly property bool isSeries: card.item.type === "series"
    readonly property bool seen: st.watched && !st.watching
    readonly property int seenEpisodes: isSeries && !st.watched ? st.episodesWatched : 0
    readonly property real shownProgress: card.progress >= 0 ? card.progress : (st.watching ? st.progress : -1)

    width: Theme.px(landscape ? 340 : 190)
    height: frame.height + Theme.px(52)
    z: activeFocus ? 2 : 1

    Item {
        id: frame
        width: parent.width
        height: card.landscape ? width * 9 / 16 : width * 1.5
        scale: card.activeFocus ? 1.06 : 1.0
        transformOrigin: Item.Bottom
        Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }

        Rectangle {
            anchors.fill: parent
            color: Theme.panel2
            radius: Theme.px(8)
            Text {
                anchors.fill: parent
                anchors.margins: Theme.px(12)
                visible: poster.status !== Image.Ready
                text: card.item.name || ""
                color: Theme.dim
                font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
            }
        }

        Image {
            id: poster
            anchors.fill: parent
            source: card.landscape ? (card.item.background || card.item.poster || "") : (card.item.poster || "")
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            // Decode at display size only: saves a lot of memory and time.
            sourceSize.width: width
            sourceSize.height: height
            opacity: status === Image.Ready ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        }

        // Seen: the poster rests a little darker under a green tick.
        Rectangle {
            anchors.fill: parent
            radius: Theme.px(8)
            visible: card.seen
            gradient: Gradient {
                GradientStop { position: 0.45; color: "#00000000" }
                GradientStop { position: 1.0; color: "#c0000000" }
            }
        }

        // Watching: pill top-left and the progress line at the bottom.
        Badge {
            shown: card.st.watching && !card.landscape
            anchors { left: parent.left; top: parent.top; margins: Theme.px(8) }
            label: "<font color='" + Theme.accent2 + "'>▶</font> " + I18n.s.watchingBadge
            labelSize: Theme.px(18)
        }
        // Favourite: heart top-right.
        Badge {
            shown: card.st.favorite
            anchors { right: parent.right; top: parent.top; margins: Theme.px(8) }
            label: "♥"
            labelColor: "#ff4d6d"
            labelSize: Theme.px(28)
        }
        // Watched: green tick bottom-right (series: how many episodes).
        Badge {
            shown: card.seen || card.seenEpisodes > 0
            anchors { right: parent.right; bottom: parent.bottom; margins: Theme.px(10); bottomMargin: Theme.px(card.shownProgress >= 0 ? 16 : 10) }
            label: card.seen ? "✓" : "<font color='#4ade80'>✓</font> " + card.seenEpisodes + " " + I18n.s.episodesShort
            labelColor: card.seen ? "#4ade80" : "#ffffff"
            labelSize: card.seen ? Theme.px(30) : Theme.px(18)
        }

        Rectangle {
            visible: card.shownProgress >= 0
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: Theme.px(6)
            color: "#80000000"
            Rectangle {
                width: parent.width * Math.max(0, Math.min(1, card.shownProgress))
                height: parent.height
                color: Theme.accent
            }
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: -Theme.px(5)
            color: "transparent"
            radius: Theme.px(12)
            border.width: Theme.px(4)
            border.color: Theme.focus
            opacity: card.activeFocus ? 1 : (mouse.containsMouse ? 0.5 : 0)
            Behavior on opacity { NumberAnimation { duration: Theme.fast } }
        }
    }

    Text {
        anchors { top: frame.bottom; topMargin: Theme.px(12); left: parent.left; right: parent.right }
        text: card.item.name || ""
        color: card.lit ? Theme.text : Theme.dim
        font.pixelSize: Theme.fontSmall
        font.bold: card.activeFocus
        elide: Text.ElideRight
    }

    // A plain symbol over the poster (no button look); the outline keeps it
    // readable on any image.
    component Badge: Text {
        property bool shown: false
        property string label: ""
        property color labelColor: "#ffffff"
        property int labelSize: Theme.px(22)
        text: label
        textFormat: Text.StyledText
        color: labelColor
        font.pixelSize: labelSize
        font.bold: true
        style: Text.Outline
        styleColor: "#b0000000"
        visible: opacity > 0
        opacity: shown ? 1 : 0
        scale: shown ? 1 : 0.6
        Behavior on opacity { NumberAnimation { duration: Theme.normal } }
        Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutBack } }
    }

    Keys.onReturnPressed: card.activated()
    Keys.onEnterPressed: card.activated()

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: card.activated()
    }
}
