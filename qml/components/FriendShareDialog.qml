import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// "Partilhar com amigos" from a film or series: send it into the chat with
// a friend or a group (it shows as a card that opens it), or put it
// straight on a friend's list ("Aconselhado pelos amigos").
FocusScope {
    id: dlg
    anchors.fill: parent
    visible: false
    z: 100

    property var item: ({})
    property Item returnFocus: null
    property var done: ({})           // what was sent already, by "<where>:<id>"

    // Groups first, then each friend.
    readonly property var targets: Social.chats.filter(function(c) { return c.group })
                                     .map(function(c) { return { group: true, id: c.id, name: c.title } })
                                     .concat(Social.friends.map(function(f) { return { group: false, id: f.uid, name: f.name } }))

    function open(meta) {
        item = { type: meta.type, id: meta.id, name: meta.name, poster: meta.poster || "",
                 year: String(meta.releaseInfo || meta.year || "").slice(0, 4) }
        done = {}
        note.text = ""
        returnFocus = Window.activeFocusItem
        visible = true
        Social.refresh()
        Qt.callLater(function() {
            if (!Social.available) (signBtn.visible ? signBtn : closeBtn).forceActiveFocus()
            else if (targets.length) { list.currentIndex = 0; list.forceActiveFocus() }
            else closeBtn.forceActiveFocus()
        })
    }
    function close() {
        visible = false
        Theme.nav.restoreFocus(returnFocus)
    }
    function mark(key) {
        var d = Object.assign({}, done)
        d[key] = true
        done = d
    }
    function toChat(t) {
        var send = function(chatId) {
            Social.sendTitle(chatId, dlg.item, note.text, function(r) {
                if (r.ok) { dlg.mark("chat:" + t.id); Theme.nav.toast(I18n.s.sentToChat.replace("%1", t.name)) }
                else Theme.nav.toast(I18n.s.friendErr_network)
            })
        }
        if (t.group) send(t.id)
        else Social.chatWith(t.id, function(r) { if (r.ok) send(r.id); else Theme.nav.toast(I18n.s.friendErr_network) })
    }
    function toList(t) {
        Social.recommend(t.id, dlg.item, note.text, function(r) {
            if (r.ok) { dlg.mark("list:" + t.id); Theme.nav.toast(I18n.s.sentToList.replace("%1", t.name)) }
            else Theme.nav.toast(I18n.s.friendErr_network)
        })
    }

    Keys.onEscapePressed: close()
    Keys.onBackPressed: close()

    Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.78 }
    MouseArea { anchors.fill: parent; onClicked: dlg.close() }

    Rectangle {
        id: panel
        anchors.centerIn: parent
        width: Math.min(parent.width - Theme.px(32), Theme.px(1000))
        height: Math.min(parent.height - Theme.px(60), col.height + Theme.px(60))
        radius: Theme.px(26)
        color: Theme.panel
        border.color: Theme.accent
        border.width: Theme.px(2)
        MouseArea { anchors.fill: parent }

        Column {
            id: col
            x: Theme.px(30); y: Theme.px(30)
            width: parent.width - Theme.px(60)
            spacing: Theme.px(16)

            Row {
                spacing: Theme.px(18)
                width: parent.width
                Image {
                    id: poster
                    width: Theme.px(90); height: width * 1.5
                    source: dlg.visible ? (dlg.item.poster || "") : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    visible: status === Image.Ready
                }
                Column {
                    width: parent.width - (poster.visible ? poster.width + parent.spacing : 0)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.px(6)
                    Text {
                        textFormat: Text.PlainText
                        text: I18n.s.shareFriends
                        color: Theme.dim
                        font.pixelSize: Theme.fontSmall
                    }
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        text: dlg.item.name || ""
                        color: Theme.text
                        font.pixelSize: Theme.fontLarge
                        font.bold: true
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }
                }
            }

            Text {
                textFormat: Text.PlainText
                width: parent.width
                visible: !Social.available || dlg.targets.length === 0
                text: !Social.cloud ? I18n.s.friendsOff : !Social.available ? I18n.s.friendsSignIn : I18n.s.noFriendsShare
                color: Theme.text
                font.pixelSize: Theme.fontNormal
                wrapMode: Text.WordWrap
            }

            TextField {
                id: note
                visible: Social.available && dlg.targets.length > 0
                width: parent.width
                height: Theme.px(64)
                placeholderText: I18n.s.shareNote
                placeholderTextColor: Theme.dim
                color: Theme.text
                font.pixelSize: Theme.fontNormal
                leftPadding: Theme.px(20)
                maximumLength: 300
                background: Rectangle {
                    radius: Theme.px(14)
                    color: Theme.panel2
                    border.color: note.activeFocus ? Theme.focus : "transparent"
                    border.width: Theme.px(3)
                }
                onAccepted: list.forceActiveFocus()
                Keys.onDownPressed: list.forceActiveFocus()
            }

            ListView {
                id: list
                visible: Social.available && dlg.targets.length > 0
                width: parent.width
                height: Math.min(contentHeight, dlg.height * 0.42)
                clip: true
                model: dlg.targets
                spacing: Theme.px(6)
                keyNavigationEnabled: true
                boundsBehavior: Flickable.StopAtBounds
                Keys.onUpPressed: if (currentIndex > 0) decrementCurrentIndex(); else note.forceActiveFocus()
                Keys.onDownPressed: if (currentIndex < count - 1) incrementCurrentIndex(); else closeBtn.forceActiveFocus()

                delegate: FocusScope {
                    id: row
                    required property var modelData
                    required property int index
                    width: list.width
                    height: Theme.px(Theme.phone ? 120 : 76)
                    focus: ListView.isCurrentItem
                    readonly property bool sentChat: !!dlg.done["chat:" + modelData.id]
                    readonly property bool sentList: !!dlg.done["list:" + modelData.id]
                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.px(14)
                        color: row.activeFocus ? Theme.panel2 : "transparent"
                    }
                    LineIcon {
                        id: ic
                        x: Theme.px(14)
                        y: Theme.phone ? Theme.px(16) : (parent.height - height) / 2
                        width: Theme.px(34); height: width
                        name: row.modelData.group ? "users" : "user"
                        color: Theme.accent2
                    }
                    Text {
                        textFormat: Text.PlainText
                        anchors { left: ic.right; leftMargin: Theme.px(14); verticalCenter: ic.verticalCenter }
                        width: Theme.phone ? row.width - Theme.px(80) : row.width - btns.width - Theme.px(90)
                        text: row.modelData.name
                        color: Theme.text
                        font.pixelSize: Theme.fontNormal
                        elide: Text.ElideRight
                    }
                    Row {
                        id: btns
                        anchors { right: parent.right; rightMargin: Theme.px(6) }
                        y: Theme.phone ? Theme.px(52) : (parent.height - height) / 2
                        spacing: Theme.px(4)
                        TvButton {
                            id: chatBtn
                            focus: true
                            height: Theme.px(64)
                            text: (row.sentChat ? "✓ " : "") + I18n.s.sendToChat
                            onClicked: dlg.toChat(row.modelData)
                            KeyNavigation.right: listBtn.visible ? listBtn : null
                        }
                        TvButton {
                            id: listBtn
                            visible: !row.modelData.group
                            height: Theme.px(64)
                            text: (row.sentList ? "✓ " : "") + I18n.s.sendToList
                            onClicked: dlg.toList(row.modelData)
                            KeyNavigation.left: chatBtn
                        }
                    }
                }
            }

            Row {
                spacing: Theme.px(10)
                TvButton {
                    id: signBtn
                    visible: Social.cloud && !Social.available
                    primary: true
                    text: I18n.s.accountSignIn
                    onClicked: { dlg.close(); Theme.nav.showAccount() }
                    KeyNavigation.right: closeBtn
                }
                TvButton {
                    id: closeBtn
                    text: I18n.s.close
                    onClicked: dlg.close()
                    KeyNavigation.left: signBtn.visible ? signBtn : null
                    Keys.onUpPressed: if (list.visible) list.forceActiveFocus(); else if (note.visible) note.forceActiveFocus()
                }
            }
        }
    }
}
