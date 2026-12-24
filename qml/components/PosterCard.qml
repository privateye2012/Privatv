import QtQuick
import PrivaTV
import PrivaTV.Core

// A poster in a catalog row. Grows and gets a white frame when selected.
Item {
    id: card
    // The smallest picture the servers offer that is not smaller than the
    // card (it would look blurred): less to download and decode while
    // scrolling. (TMDB sizes, Cinemeta/metahub sizes.)
    function light(u) {
        u = String(u || "")
        if (u.indexOf("image.tmdb.org/t/p/") >= 0)
            return u.replace(/\/t\/p\/(w\d+|original)\//, card.landscape ? "/t/p/w780/" : "/t/p/w342/")
        if (u.indexOf("images.metahub.space/") >= 0)
            return u.replace("/poster/large/", "/poster/medium/")
                    .replace("/background/large/", "/background/medium/")
        return u
    }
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

    // Phone: bigger posters (a little over two and a half across).
    width: Theme.px(landscape ? 340 : Theme.phone ? 206 : 190)
    // Phone: the picture only (touch: no frame, no growing).
    height: frame.height + Theme.px(Theme.phone ? 8 : card.wide ? 14 : 52)
    // TV, wide card: the title's logo on the picture, no name under it.
    readonly property bool wide: card.landscape && (!Theme.phone || card.isTv)
    // A channel: its picture is a logo, shown whole on a plain tile.
    readonly property bool isTv: card.item.type === "tv" || card.item.type === "channel"
    readonly property bool logoTile: card.isTv && !card.item.background
    z: activeFocus ? 2 : 1

    Item {
        id: frame
        width: parent.width
        height: card.landscape ? width * 9 / 16 : width * 1.5
        scale: card.activeFocus && !Theme.phone ? 1.06 : 1.0
        transformOrigin: Item.Bottom
        Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }

        // Rows make many of these cards at once (moving down makes a whole
        // row), and a TV box takes its time with each part: what most cards
        // do not need is only made for the ones that do (the Loaders).

        // While the picture comes: a tile coloured from the title. If it
        // takes long, or there is none: with the name, year and kind.
        Rectangle {
            id: blank
            anchors.fill: parent
            radius: Theme.px(8)
            visible: poster.status !== Image.Ready
            color: visible ? Qt.hsla(hue, 0.37, 0.21, 1) : "black"
            readonly property real hue: {
                var n = String(card.item.name || card.item.id || ""), h = 0
                for (var i = 0; i < n.length; ++i) h = (h * 31 + n.charCodeAt(i)) % 360
                return h / 360
            }
        }
        Timer { interval: 350; running: poster.status === Image.Loading || cardLogo.status === Image.Loading; onTriggered: blankText.wanted = true }
        Loader {
            id: blankText
            property bool wanted: false
            anchors.fill: parent
            active: String(poster.source) === "" || poster.status === Image.Error || (wanted && poster.status === Image.Loading)
            sourceComponent: BlankTile {}
        }
        Loader {
            anchors.fill: parent
            active: card.logoTile && poster.status === Image.Ready
            sourceComponent: Rectangle {
                radius: Theme.px(8)
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#3a3d52" }
                    GradientStop { position: 1.0; color: "#232536" }
                }
            }
        }
        Image {
            id: poster
            anchors.fill: parent
            anchors.margins: card.logoTile ? Theme.px(18) : 0
            anchors.bottomMargin: card.logoTile ? Theme.px(card.landscape ? 52 : 18) : 0
            source: Theme.seen(card, card.light(card.landscape ? (Theme.backdropOf(card.item) || card.item.poster || "") : (card.item.poster || "")))
            fillMode: card.logoTile ? Image.PreserveAspectFit : Image.PreserveAspectCrop
            asynchronous: true
            cache: true
            // Decode at display size only: saves a lot of memory and time.
            // (In the screen's own pixels: any less looks blurred on a TV.)
            sourceSize.width: Math.round(width * Math.min(2, Screen.devicePixelRatio))
            sourceSize.height: Math.round(height * Math.min(2, Screen.devicePixelRatio))
            opacity: status === Image.Ready ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.normal } }
            // A network that drops a request now and then (phones): try
            // again a couple of times before leaving the coloured tile.
            property int tries: 0
            onStatusChanged: if (status === Image.Error && tries < 2) retry.restart()
            Timer {
                id: retry
                interval: 1500 + poster.tries * 2500
                onTriggered: {
                    var u = String(poster.source)
                    // A picture it could not read: metahub's other size
                    // (another file, often another format) before the same again.
                    if (u.indexOf("images.metahub.space/") >= 0 && poster.tries === 0)
                        u = u.indexOf("/small/") >= 0 ? u.replace("/small/", "/medium/") : u.replace("/medium/", "/large/")
                    poster.tries++
                    poster.source = ""
                    poster.source = u
                }
            }
        }

        Item {
            visible: card.wide && poster.status === Image.Ready
            anchors.fill: parent
            Rectangle {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: parent.height * 0.6
                visible: !card.logoTile
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#00000000" }
                    GradientStop { position: 1.0; color: "#b0000000" }
                }
            }
            Image {
                id: cardLogo
                anchors { left: parent.left; bottom: parent.bottom; margins: Theme.px(14); bottomMargin: Theme.px(card.shownProgress >= 0 ? 18 : 12) }
                width: parent.width * 0.62; height: parent.height * 0.36
                source: card.wide && !card.isTv ? Theme.logoOf(card.item) : ""
                fillMode: Image.PreserveAspectFit
                horizontalAlignment: Image.AlignLeft
                verticalAlignment: Image.AlignBottom
                asynchronous: true
                sourceSize.height: 120
            }
            Loader {
                // (A logo that is on its way is not worth the name for a blink.)
                active: card.wide && (String(cardLogo.source) === "" || cardLogo.status === Image.Error || (blankText.wanted && cardLogo.status !== Image.Ready))
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: Theme.px(14); bottomMargin: Theme.px(card.shownProgress >= 0 ? 18 : 12) }
                sourceComponent: Text {
                    textFormat: Text.PlainText
                    text: card.item.name || ""
                    color: "white"
                    font.pixelSize: Theme.fs(24); font.bold: true
                    elide: Text.ElideRight
                    style: Text.Raised; styleColor: "#a0000000"
                }
            }
        }

        // Phone: softly rounded posters.
        Loader { anchors.fill: parent; active: Theme.phone; sourceComponent: RoundCorners { radius: Theme.px(18) } }

        // What the library or an alert has to say about it.
        Loader {
            anchors.fill: parent
            active: card.seen || card.seenEpisodes > 0 || card.st.favorite || card.st.watching || card.shownProgress >= 0
                    || !!card.item.alertLabel || !!card.item.newEpisode
            sourceComponent: Marks {}
        }

        Rectangle {
            anchors.fill: parent
            anchors.margins: -Theme.px(5)
            color: "transparent"
            radius: Theme.px(12)
            border.width: Theme.px(4)
            border.color: Theme.focus
            opacity: Theme.phone ? 0 : card.activeFocus ? 1 : (mouse.containsMouse ? 0.5 : 0)
            Behavior on opacity { NumberAnimation { duration: Theme.fast } }
        }
    }

    Text {
        textFormat: Text.PlainText
        visible: !Theme.phone && !card.wide
        anchors { top: frame.bottom; topMargin: Theme.px(12); left: parent.left; right: parent.right }
        text: card.item.name || ""
        color: card.lit ? Theme.text : Theme.dim
        font.pixelSize: Theme.fontSmall
        font.bold: card.activeFocus
        elide: Text.ElideRight
    }

    component BlankTile: Rectangle {
        radius: Theme.px(8)
        gradient: Gradient {
            GradientStop { position: 0.0; color: Qt.hsla(blank.hue, 0.35, 0.30, 1) }
            GradientStop { position: 1.0; color: Qt.hsla((blank.hue + 0.08) % 1, 0.40, 0.13, 1) }
        }
        Text {
            textFormat: Text.PlainText
            anchors { top: parent.top; left: parent.left; margins: Theme.px(12) }
            // (not under a tag, which goes in the same corner)
            visible: card.landscape || !(card.st.watching || card.item.newEpisode || card.item.alertLabel)
            text: card.isSeries ? "▤" : card.item.type === "tv" || card.item.type === "channel" ? "◉" : "▶"
            color: "#80ffffff"
            font.pixelSize: Theme.fs(26)
        }
        Column {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: Theme.px(14) }
            spacing: Theme.px(6)
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: card.item.name || ""
                color: "#f2f2f7"
                font.pixelSize: card.landscape ? Theme.px(22) : Theme.px(24)
                font.bold: true
                wrapMode: Text.WordWrap
                maximumLineCount: 4
                elide: Text.ElideRight
                lineHeight: 1.05
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                visible: text !== ""
                text: String(card.item.releaseInfo || card.item.year || "").substring(0, 4)
                color: "#b0ffffff"
                font.pixelSize: Theme.fs(17)
            }
        }
    }

    component Marks: Item {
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
        // An alert: which episode is out, or the quality now there.
        Badge {
            shown: !!card.item.alertLabel
            anchors { left: parent.left; top: parent.top; margins: Theme.px(8) }
            label: card.item.alertLabel || ""
            labelSize: Theme.fs(18)
        }
        // "Novos episódios": which one is out.
        Badge {
            shown: !!card.item.newEpisode && !card.st.watching
            anchors { left: parent.left; top: parent.top; margins: Theme.px(8) }
            label: card.item.newEpisode ? "<font color='#fbbf24'>●</font> " + I18n.s.newEpisodeTag.replace("%1", card.item.newEpisode.season).replace("%2", card.item.newEpisode.episode) : ""
            labelSize: Theme.fs(18)
        }
        Badge {
            shown: card.st.watching && !card.landscape && !card.item.alertLabel
            anchors { left: parent.left; top: parent.top; margins: Theme.px(8) }
            label: "<font color='" + Theme.accent2 + "'>▶</font> " + I18n.s.watchingBadge
            labelSize: Theme.fs(18)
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
            labelSize: card.seen ? Theme.px(30) : Theme.fs(18)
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
