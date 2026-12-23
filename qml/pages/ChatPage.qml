import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// One chat (a friend or a group): the messages, newest at the bottom, and
// the line to write. A film or series sent here shows as a card that opens
// it, or goes to "Ver mais tarde".
FocusScope {
    id: page
    property string chatId: ""
    readonly property real mx: Theme.px(Theme.phone ? 18 : 60)
    property int revision: 0     // Social.chat() is a function: re-read on change

    Component.onCompleted: {
        Social.open(chatId)
        Qt.callLater(function() { input.forceActiveFocus() })
    }
    Component.onDestruction: if (Social.openChat === chatId) Social.close()
    Connections {
        target: Social
        function onChatsChanged() { page.revision++ }
    }
    readonly property var chat: { revision; return Social.chat(chatId) }

    function send() {
        var t = input.text.trim()
        if (!t) return
        input.text = ""
        Social.send(chatId, t, function(r) { if (!r.ok) Theme.nav.toast(I18n.s.friendErr_network) })
    }

    Rectangle { anchors.fill: parent; color: Theme.bg }

    // -------------------------------------------------------- header
    Rectangle {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: Theme.px(Theme.phone ? 110 : 130)
        color: Theme.panel
        Row {
            x: page.mx
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.px(16)
            LineIcon {
                visible: Theme.phone
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.px(44); height: width
                name: "back"; color: Theme.text
                MouseArea { anchors { fill: parent; margins: -Theme.px(14) } onClicked: Theme.nav.goBack() }
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.px(64); height: width; radius: width / 2
                color: Theme.accent
                LineIcon {
                    anchors.centerIn: parent
                    width: parent.width * 0.6; height: width
                    name: page.chat.group ? "users" : "user"; color: "white"
                }
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: head.width - page.mx * 2 - Theme.px(200) - (leaveBtn.visible ? leaveBtn.width : 0)
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: page.chat.title || "…"
                    color: Theme.text
                    font.pixelSize: Theme.fs(Theme.phone ? 30 : 34)
                    font.bold: true
                    elide: Text.ElideRight
                }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    visible: !!page.chat.group
                    text: I18n.s.you + ", " + (page.chat.people || "")
                    color: Theme.dim
                    font.pixelSize: Theme.fs(19)
                    elide: Text.ElideRight
                }
            }
        }
        // A group: leave it. A friend: block them (no more friend, chat or
        // recommendations; "Amigos" → "Bloqueados" undoes it).
        TvButton {
            id: leaveBtn
            visible: !!page.chat.group || !!page.chat.other
            property bool armed: false
            anchors { right: parent.right; rightMargin: page.mx; verticalCenter: parent.verticalCenter }
            text: armed ? I18n.s.confirmAsk : page.chat.group ? I18n.s.leaveGroup : I18n.s.block
            onActiveFocusChanged: if (!activeFocus) armed = false
            onClicked: {
                if (!armed) { armed = true; return }
                armed = false
                if (page.chat.group) {
                    Social.leaveGroup(page.chatId, function(r) { if (r.ok) Theme.nav.goBack() })
                } else {
                    var name = page.chat.title
                    Social.block(page.chat.other, name, function(r) {
                        Theme.nav.toast(r.ok ? I18n.s.blockedDone.replace("%1", name) : I18n.s.friendErr_network)
                    })
                    Theme.nav.goBack()
                }
            }
            Keys.onDownPressed: msgs.enter()
        }
    }

    // -------------------------------------------------------- messages
    ListView {
        id: msgs
        anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: bar.top
                  leftMargin: page.mx; rightMargin: page.mx }
        clip: true
        model: Social.messages
        spacing: Theme.px(10)
        topMargin: Theme.px(20); bottomMargin: Theme.px(20)
        keyNavigationEnabled: true
        highlightMoveDuration: Theme.normal
        boundsBehavior: Flickable.StopAtBounds
        // Always at the newest one (unless reading older ones with the remote).
        onCountChanged: if (!activeFocus) Qt.callLater(positionViewAtEnd)
        function enter() {
            if (!count) return
            currentIndex = count - 1
            forceActiveFocus()
        }
        Keys.onDownPressed: {
            if (currentIndex < count - 1) incrementCurrentIndex()
            else input.forceActiveFocus()
        }
        Keys.onUpPressed: {
            if (currentIndex > 0) decrementCurrentIndex()
            else if (leaveBtn.visible) leaveBtn.forceActiveFocus()
        }

        Text {
            textFormat: Text.PlainText
            anchors.centerIn: parent
            visible: msgs.count === 0
            width: parent.width * 0.8
            horizontalAlignment: Text.AlignHCenter
            text: I18n.s.chatEmpty
            color: Theme.dim
            font.pixelSize: Theme.fontNormal
            wrapMode: Text.WordWrap
        }

        delegate: Item {
            id: m
            required property var modelData
            required property int index
            readonly property var d: modelData
            readonly property bool mine: !!d.mine
            readonly property bool titleCard: d.kind === "title"
            readonly property bool lit: ListView.isCurrentItem && msgs.activeFocus
            readonly property bool showName: !!page.chat.group && !mine
                                             && (index === 0 || Social.messages[index - 1].from !== d.from)
            width: msgs.width
            height: bubble.height + (showName ? nameLbl.height + Theme.px(4) : 0)

            Text {
                textFormat: Text.PlainText
                id: nameLbl
                visible: m.showName
                x: Theme.px(14)
                text: m.d.name || ""
                color: Theme.accent2
                font.pixelSize: Theme.fs(18)
                font.bold: true
            }

            Rectangle {
                id: bubble
                y: m.showName ? nameLbl.height + Theme.px(4) : 0
                x: m.mine ? m.width - width : 0
                readonly property real maxW: m.width * (Theme.phone ? 0.82 : 0.6)
                width: m.titleCard ? Math.min(maxW, Theme.px(560))
                                   : Math.min(maxW, Math.max(body.implicitWidth, stamp.implicitWidth) + Theme.px(32))
                height: (m.titleCard ? card.height : body.height) + stamp.height + Theme.px(28)
                radius: Theme.px(20)
                color: m.mine ? (m.d.failed ? "#5a2230" : Theme.accent) : Theme.panel2
                opacity: m.d.pending ? 0.7 : 1
                border.color: m.lit ? Theme.focus : "transparent"
                border.width: Theme.px(3)

                Text {
                    textFormat: Text.PlainText
                    id: body
                    visible: !m.titleCard
                    x: Theme.px(16); y: Theme.px(12)
                    width: Math.min(implicitWidth, bubble.maxW - Theme.px(32))
                    text: m.d.text || ""
                    color: "white"
                    font.pixelSize: Theme.fs(Theme.phone ? 24 : 24)
                    wrapMode: Text.Wrap
                }

                // A film or series: poster, name, the note, and what to do.
                Item {
                    id: card
                    visible: m.titleCard
                    x: Theme.px(14); y: Theme.px(14)
                    width: bubble.width - Theme.px(28)
                    height: visible ? Math.max(cardPoster.height, cardText.height) : 0
                    Image {
                        id: cardPoster
                        width: Theme.px(110); height: width * 1.5
                        source: m.titleCard ? (m.d.poster || "") : ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        Rectangle { anchors.fill: parent; z: -1; color: "#33000000" }
                    }
                    Column {
                        id: cardText
                        anchors { left: cardPoster.right; leftMargin: Theme.px(14); right: parent.right }
                        spacing: Theme.px(6)
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            text: m.d.title || ""
                            color: "white"
                            font.pixelSize: Theme.fs(24)
                            font.bold: true
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            text: (m.d.type === "series" ? I18n.s.show : I18n.s.movie) + (m.d.year ? " · " + m.d.year : "")
                            color: "#ddffffff"
                            font.pixelSize: Theme.fs(18)
                        }
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            visible: !!m.d.text
                            text: "“" + (m.d.text || "") + "”"
                            color: "white"
                            font.pixelSize: Theme.fs(20)
                            font.italic: true
                            wrapMode: Text.WordWrap
                        }
                        Text {
                            textFormat: Text.PlainText
                            text: I18n.s.seeDetails + " ›"
                            color: m.mine ? "white" : Theme.accent2
                            font.pixelSize: Theme.fs(20)
                            font.bold: true
                            font.underline: m.lit
                        }
                    }
                }
                Text {
                    textFormat: Text.PlainText
                    id: stamp
                    anchors { right: parent.right; rightMargin: Theme.px(14); bottom: parent.bottom; bottomMargin: Theme.px(8) }
                    text: m.d.failed ? I18n.s.sendFailed : m.d.pending ? "…" : Qt.formatTime(new Date(m.d.at), "hh:mm")
                    color: "#bbffffff"
                    font.pixelSize: Theme.fs(16)
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: m.titleCard
                    onClicked: Theme.nav.openItem({ type: m.d.type, id: m.d.id, name: m.d.title, poster: m.d.poster })
                }
            }
            Keys.onReturnPressed: if (titleCard) Theme.nav.openItem({ type: d.type, id: d.id, name: d.title, poster: d.poster })
            Keys.onEnterPressed: if (titleCard) Theme.nav.openItem({ type: d.type, id: d.id, name: d.title, poster: d.poster })
        }
    }

    // -------------------------------------------------------- write
    Rectangle {
        id: bar
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: Theme.px(Theme.phone ? 110 : 110)
        color: Theme.panel
        TextField {
            id: input
            anchors { left: parent.left; leftMargin: page.mx; right: sendBtn.left; rightMargin: Theme.px(12)
                      verticalCenter: parent.verticalCenter }
            height: Theme.px(Theme.phone ? 78 : 70)
            placeholderText: I18n.s.writeMessage
            placeholderTextColor: Theme.dim
            color: Theme.text
            font.pixelSize: Theme.fontNormal
            leftPadding: Theme.px(22)
            maximumLength: 2000
            background: Rectangle {
                radius: height / 2
                color: Theme.panel2
                border.color: input.activeFocus ? Theme.focus : "transparent"
                border.width: Theme.px(3)
            }
            onAccepted: page.send()
            Keys.onUpPressed: msgs.enter()
            Keys.onRightPressed: (event) => {
                if (cursorPosition === text.length) sendBtn.forceActiveFocus()
                else event.accepted = false
            }
        }
        Rectangle {
            id: sendBtn
            anchors { right: parent.right; rightMargin: page.mx; verticalCenter: parent.verticalCenter }
            width: Theme.px(Theme.phone ? 78 : 70); height: width; radius: width / 2
            color: activeFocus ? Theme.focus : Theme.accent
            activeFocusOnTab: true
            LineIcon {
                anchors.centerIn: parent
                width: parent.width * 0.5; height: width
                name: "send"; color: sendBtn.activeFocus ? "#111" : "white"
            }
            MouseArea { anchors.fill: parent; onClicked: page.send() }
            Keys.onReturnPressed: page.send()
            Keys.onEnterPressed: page.send()
            Keys.onLeftPressed: input.forceActiveFocus()
            Keys.onUpPressed: msgs.enter()
        }
    }
}
