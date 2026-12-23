import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// Amigos: my invite (a QR and a code), asking someone to be a friend by
// their code (or reading their QR with the phone), then the lists: the
// chats (with a friend or a group), the friends (with the requests to
// answer), the titles friends recommended, and who is blocked.
FocusScope {
    id: page
    objectName: "friendsPage"

    property string tab: "chats"
    property string inviteCode: ""          // from a jimmytv://amigo link
    property bool picking: false            // choosing the friends of a new group
    property var picked: ({})
    property var asking: null               // {uid, name, code, blocked}: "Adicionar X como amigo?"

    readonly property real mx: Theme.px(Theme.phone ? 24 : 60)
    // A fixed list (the counts are read by each tab): a new count must not
    // rebuild the tabs, which would take the focus away.
    readonly property var tabs: ["chats", "friends", "recs", "blocked"]
    function tabLabel(k) {
        return k === "chats" ? I18n.s.chats : k === "friends" ? I18n.s.friendsList
             : k === "recs" ? I18n.s.recsTab : I18n.s.blockedTab
    }
    function tabCount(k) {
        return k === "chats" ? Social.chats.length : k === "friends" ? Social.friends.length
             : k === "recs" ? Social.recs.length : Social.blocked.length
    }
    function tabBadge(k) {
        return k === "chats" ? Social.unreadChats : k === "recs" ? Social.newRecs
             : k === "friends" ? Social.requests.length : 0
    }
    function tagged(list, kind) { return list.map(function(x) { return Object.assign({ kind: kind }, x) }) }
    // Amigos: the requests to answer first, then the ones sent, then the friends.
    readonly property var rows: tab === "chats" ? tagged(Social.chats, "chat")
                              : tab === "friends" ? tagged(Social.requests, "in").concat(tagged(Social.sent, "out"))
                                                                              .concat(tagged(Social.friends, "friend"))
                              : tab === "recs" ? tagged(Social.recs, "rec") : tagged(Social.blocked, "blocked")

    Component.onCompleted: {
        Social.refresh()
        // Chats first, unless the only news is a recommendation.
        tab = Social.requests.length > 0 ? "friends"
            : Social.newRecs > 0 && Social.unreadChats === 0 ? "recs" : "chats"
        if (Social.pendingCode) inviteCode = Social.pendingCode
        Qt.callLater(function() {
            if (!Social.available) offBtn.forceActiveFocus()
            else if (inviteCode) addNow(inviteCode)
            else if (!Theme.phone) tabRep.itemAt(Math.max(0, tabIndex())).forceActiveFocus()
        })
    }
    Connections {
        target: Social
        function onPendingCodeChanged() { if (Social.pendingCode && Social.available) page.addNow(Social.pendingCode) }
        function onCodeScanned(code) { page.addNow(code) }
        function onScanFailed(why) { if (why !== "cancel") Theme.nav.toast(I18n.s.scanFailed) }
    }
    // The recommendations count as seen once their list is open.
    Timer { interval: 2500; running: page.tab === "recs" && Social.newRecs > 0; onTriggered: Social.markRecsSeen() }

    function tabIndex() { return tabs.indexOf(tab) }
    function addNow(code) {
        codeField.text = code
        add()
    }
    // A code (typed, from a QR or a link): whose it is, then "Adicionar X
    // como amigo?"; yes sends them a request, which they accept.
    function add() {
        var code = codeField.text
        if (!code.trim()) { codeField.forceActiveFocus(); return }
        Social.lookupCode(code, function(r) {
            Social.clearPending()
            page.inviteCode = ""
            if (r.ok) {
                page.asking = r
                Qt.callLater(function() { askYes.forceActiveFocus() })
            } else if (r.error === "already") {
                Theme.nav.toast(I18n.s.friendAlready.replace("%1", r.name))
            } else {
                Theme.nav.toast(I18n.s["friendErr_" + r.error] || I18n.s.friendErr_network)
            }
        })
    }
    function sendAsk() {
        var a = page.asking
        page.asking = null
        addBtn.forceActiveFocus()
        Social.sendRequest(a.uid, a.name, a.code, function(r) {
            if (r.ok) {
                codeField.text = ""
                page.tab = "friends"
                Theme.nav.toast((r.accepted ? I18n.s.friendAdded : I18n.s.requestSent).replace("%1", a.name))
            } else {
                Theme.nav.toast(r.error === "sent" ? I18n.s.requestAlready.replace("%1", a.name)
                               : r.error === "refused" ? I18n.s.requestRefused : I18n.s.friendErr_network)
            }
        })
    }
    function answer(kind, d, key) {
        if (key === "talk") page.talkTo(d.uid)
        else if (key === "watch") Theme.nav.openItem({ type: d.type, id: d.id, name: d.name, poster: d.poster })
        else if (key === "dismiss") Social.removeRec(d.docId)
        else if (key === "remove") Social.removeFriend(d.uid, function() {})
        else if (key === "accept") Social.accept(d.uid, function(r) {
            Theme.nav.toast(r.ok ? I18n.s.friendAdded.replace("%1", d.name) : I18n.s.friendErr_network)
        })
        else if (key === "decline") Social.decline(d.uid)
        else if (key === "cancel") Social.cancelRequest(d.uid)
        else if (key === "block") Social.block(d.uid, d.name, function(r) {
            Theme.nav.toast(r.ok ? I18n.s.blockedDone.replace("%1", d.name) : I18n.s.friendErr_network)
        })
        else if (key === "unblock") Social.unblock(d.uid, function(r) {
            Theme.nav.toast(r.ok ? I18n.s.unblockedDone.replace("%1", d.name) : I18n.s.friendErr_network)
        })
    }
    // What each kind of line offers (→ from the line). The ones marked
    // "confirm" ask "Tens a certeza?" first.
    function actionsFor(kind) {
        switch (kind) {
        case "rec": return [{ key: "watch", label: I18n.s.watchNow, tv: true }, { key: "dismiss", label: I18n.s.dismiss }]
        case "in": return [{ key: "accept", label: I18n.s.accept, strong: true }, { key: "decline", label: I18n.s.decline },
                           { key: "block", label: I18n.s.block, confirm: true }]
        case "out": return [{ key: "cancel", label: I18n.s.cancelRequest }]
        case "friend": return [{ key: "talk", label: I18n.s.talk, tv: true }, { key: "remove", label: I18n.s.remove, confirm: true },
                               { key: "block", label: I18n.s.block, confirm: true }]
        case "blocked": return [{ key: "unblock", label: I18n.s.unblock }]
        }
        return []
    }
    function openChat(id) { Theme.nav.openChat(id) }
    function talkTo(uid) {
        Social.chatWith(uid, function(r) {
            if (r.ok) page.openChat(r.id)
            else Theme.nav.toast(I18n.s.friendErr_network)
        })
    }
    function initials(name) {
        var p = String(name || "?").trim().split(/\s+/)
        return ((p[0] || "?")[0] + (p.length > 1 ? p[p.length - 1][0] : "")).toUpperCase()
    }
    function when(ms) {
        if (!ms) return ""
        var d = new Date(ms), now = new Date()
        if (now - d < 60000) return I18n.s.justNow
        if (d.toDateString() === now.toDateString())
            return Qt.formatTime(d, "hh:mm")
        return Qt.formatDate(d, "d MMM")
    }
    function avatarColor(s) {
        var h = 0
        s = String(s || "")
        for (var i = 0; i < s.length; ++i) h = (h * 31 + s.charCodeAt(i)) % 360
        return Qt.hsla(h / 360, 0.45, 0.42, 1)
    }
    function ensureVisible(item) {
        if (!item) return
        var p = item.mapToItem(flick.contentItem, 0, 0)
        if (p.y < flick.contentY + Theme.px(20))
            flick.contentY = Math.max(0, p.y - Theme.px(Theme.phone ? 20 : 120))
        else if (p.y + item.height > flick.contentY + flick.height - Theme.px(20))
            flick.contentY = Math.min(flick.contentHeight - flick.height, p.y + item.height - flick.height + Theme.px(60))
    }

    Rectangle {
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: Theme.px(360)
        gradient: Gradient {
            GradientStop { position: 0.0; color: Theme.bgTop }
            GradientStop { position: 1.0; color: Theme.bg }
        }
    }

    Flickable {
        id: flick
        anchors.fill: parent
        contentHeight: col.height + Theme.px(80)
        boundsBehavior: Flickable.StopAtBounds
        Behavior on contentY { enabled: !Theme.phone; NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }

        Column {
            id: col
            x: page.mx
            y: Theme.px(Theme.phone ? 28 : 50)
            width: page.width - page.mx * 2
            spacing: Theme.px(Theme.phone ? 22 : 30)

            // ---------------------------------------------------- title
            Row {
                spacing: Theme.px(18)
                LineIcon {
                    visible: Theme.phone
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.px(40); height: width
                    name: "back"; color: Theme.text
                    MouseArea { anchors { fill: parent; margins: -Theme.px(14) } onClicked: Theme.nav.goBack() }
                }
                LineIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.px(Theme.phone ? 44 : 54); height: width
                    name: "users"; color: Theme.accent2
                }
                Column {
                    Text {
                        textFormat: Text.PlainText
                        text: I18n.s.friends
                        color: Theme.text
                        font.pixelSize: Theme.fs(Theme.phone ? 40 : 50)
                        font.bold: true
                    }
                    Text {
                        textFormat: Text.PlainText
                        width: col.width - parent.x
                        text: I18n.s.friendsSub
                        color: Theme.dim
                        font.pixelSize: Theme.fs(Theme.phone ? 20 : 22)
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // ---------------------------------------------------- off
            Column {
                visible: !Social.available
                width: col.width
                spacing: Theme.px(18)
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: Social.cloud ? I18n.s.friendsSignIn : I18n.s.friendsOff
                    color: Theme.text
                    font.pixelSize: Theme.fontNormal
                    wrapMode: Text.WordWrap
                }
                TvButton {
                    id: offBtn
                    visible: Social.cloud
                    primary: true
                    text: I18n.s.accountSignIn
                    onClicked: Theme.nav.showAccount()
                }
            }

            // ---------------------------------------------------- invite + add
            Flow {
                visible: Social.available
                width: col.width
                spacing: Theme.px(24)

                // My invite: the QR a phone reads, and the code to type.
                Rectangle {
                    id: myCard
                    width: Theme.phone ? col.width : Theme.px(720)
                    height: Theme.phone ? myCol.height + Theme.px(40) : Theme.px(300)
                    radius: Theme.px(24)
                    color: Theme.panel
                    Rectangle {
                        id: qrBox
                        x: Theme.px(20)
                        y: Theme.phone ? Theme.px(20) : (parent.height - height) / 2
                        width: Theme.px(Theme.phone ? 200 : 250); height: width
                        radius: Theme.px(16)
                        color: "white"
                        Image {
                            anchors { fill: parent; margins: Theme.px(10) }
                            source: Social.inviteLink ? "image://qr/" + encodeURIComponent(Social.inviteLink) : ""
                            smooth: false
                            fillMode: Image.PreserveAspectFit
                        }
                        BusyIndicator {
                            anchors.centerIn: parent
                            running: !Social.inviteLink
                            visible: running
                        }
                    }
                    Column {
                        id: myCol
                        anchors { left: qrBox.right; leftMargin: Theme.px(24); right: parent.right; rightMargin: Theme.px(20) }
                        y: Theme.phone ? Theme.px(20) : (parent.height - height) / 2
                        spacing: Theme.px(8)
                        Text {
                            textFormat: Text.PlainText
                            text: I18n.s.myCode
                            color: Theme.dim
                            font.pixelSize: Theme.fontSmall
                        }
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            text: Social.myCode ? Social.myCode.slice(0, 4) + "-" + Social.myCode.slice(4) : "…"
                            color: Theme.text
                            font.pixelSize: Theme.fs(Theme.phone ? 34 : 44)
                            font.bold: true
                            font.letterSpacing: Theme.px(3)
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: 12
                        }
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            text: I18n.s.myCodeHint
                            color: Theme.dim
                            font.pixelSize: Theme.fs(Theme.phone ? 17 : 19)
                            wrapMode: Text.WordWrap
                            maximumLineCount: Theme.phone ? 5 : 3
                            elide: Text.ElideRight
                        }
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            text: I18n.s.yourName + ": " + Social.myName
                            color: Theme.accent2
                            font.pixelSize: Theme.fontSmall
                            elide: Text.ElideRight
                        }
                    }
                }

                Rectangle {
                    id: addCard
                    width: Theme.phone ? col.width : col.width - myCard.width - Theme.px(24)
                    height: Theme.phone ? addCol.height + Theme.px(40) : myCard.height
                    radius: Theme.px(24)
                    color: Theme.panel
                    Column {
                        id: addCol
                        x: Theme.px(24); y: Theme.px(20)
                        width: parent.width - Theme.px(48)
                        spacing: Theme.px(12)
                        Text {
                            textFormat: Text.PlainText
                            text: I18n.s.addFriend
                            color: Theme.text
                            font.pixelSize: Theme.fontNormal
                            font.bold: true
                        }
                        TextField {
                            id: codeField
                            width: parent.width
                            height: Theme.px(Theme.phone ? 76 : 64)
                            placeholderText: I18n.s.friendCodeHint
                            placeholderTextColor: Theme.dim
                            color: Theme.text
                            font.pixelSize: Theme.fontNormal
                            font.capitalization: Font.AllUppercase
                            leftPadding: Theme.px(20)
                            inputMethodHints: Qt.ImhUppercaseOnly | Qt.ImhNoPredictiveText
                            background: Rectangle {
                                radius: Theme.px(14)
                                color: Theme.panel2
                                border.color: codeField.activeFocus ? Theme.focus : "transparent"
                                border.width: Theme.px(3)
                            }
                            onAccepted: page.add()
                            Keys.onDownPressed: addBtn.forceActiveFocus()
                            Keys.onUpPressed: flick.contentY = 0
                            onActiveFocusChanged: if (activeFocus) page.ensureVisible(addCard)
                        }
                        Row {
                            spacing: Theme.px(10)
                            TvButton {
                                id: addBtn
                                primary: true
                                text: Social.busy ? I18n.s.loading : I18n.s.add
                                onClicked: page.add()
                                KeyNavigation.up: codeField
                                KeyNavigation.right: scanBtn.visible ? scanBtn : codeBtn
                                Keys.onDownPressed: tabRep.itemAt(Math.max(0, page.tabIndex())).forceActiveFocus()
                            }
                            TvButton {
                                id: scanBtn
                                visible: Social.canScan
                                text: I18n.s.scanQr
                                onClicked: Social.scan()
                                KeyNavigation.up: codeField
                                KeyNavigation.left: addBtn
                                KeyNavigation.right: codeBtn
                                Keys.onDownPressed: tabRep.itemAt(Math.max(0, page.tabIndex())).forceActiveFocus()
                            }
                            TvButton {
                                id: codeBtn
                                property bool armed: false
                                text: armed ? I18n.s.confirmAsk : I18n.s.newCode
                                onClicked: {
                                    if (!armed) { armed = true; return }
                                    armed = false
                                    Social.newCode(function(r) {
                                        Theme.nav.toast(r.ok ? I18n.s.newCodeDone : I18n.s.friendErr_network)
                                    })
                                }
                                onActiveFocusChanged: if (!activeFocus) armed = false
                                KeyNavigation.up: codeField
                                KeyNavigation.left: scanBtn.visible ? scanBtn : addBtn
                                KeyNavigation.right: nameBtn
                                Keys.onDownPressed: tabRep.itemAt(Math.max(0, page.tabIndex())).forceActiveFocus()
                            }
                            TvButton {
                                id: nameBtn
                                visible: !Theme.phone
                                text: I18n.s.changeName
                                onClicked: { nameField.visible = true; nameField.text = Social.myName; nameField.forceActiveFocus() }
                                KeyNavigation.up: codeField
                                KeyNavigation.left: codeBtn
                                Keys.onDownPressed: tabRep.itemAt(Math.max(0, page.tabIndex())).forceActiveFocus()
                            }
                        }
                        Text {
                            textFormat: Text.PlainText
                            visible: Theme.phone
                            text: I18n.s.changeName
                            color: Theme.accent2
                            font.pixelSize: Theme.fontSmall
                            font.underline: true
                            MouseArea {
                                anchors { fill: parent; margins: -Theme.px(12) }
                                onClicked: { nameField.visible = true; nameField.text = Social.myName; nameField.forceActiveFocus() }
                            }
                        }
                        TextField {
                            id: nameField
                            visible: false
                            width: parent.width
                            height: Theme.px(64)
                            placeholderText: I18n.s.yourName
                            placeholderTextColor: Theme.dim
                            color: Theme.text
                            font.pixelSize: Theme.fontNormal
                            leftPadding: Theme.px(20)
                            maximumLength: 40
                            background: Rectangle {
                                radius: Theme.px(14)
                                color: Theme.panel2
                                border.color: nameField.activeFocus ? Theme.focus : "transparent"
                                border.width: Theme.px(3)
                            }
                            onAccepted: {
                                if (text.trim()) Social.setName(text)
                                visible = false
                                addBtn.forceActiveFocus()
                            }
                            Keys.onEscapePressed: { visible = false; addBtn.forceActiveFocus() }
                            onActiveFocusChanged: if (activeFocus) page.ensureVisible(addCard)
                        }
                    }
                }
            }

            // ---------------------------------------------------- tabs
            Flickable {
                id: tabFlick
                visible: Social.available
                width: col.width
                height: Theme.px(64)
                contentWidth: tabRow.width
                flickableDirection: Flickable.HorizontalFlick
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                interactive: contentWidth > width
                Row {
                    id: tabRow
                    spacing: Theme.px(Theme.phone ? 22 : 36)
                    Repeater {
                        id: tabRep
                        model: page.tabs
                        FocusScope {
                            id: tabItem
                            required property var modelData
                            required property int index
                            readonly property string key: modelData
                            readonly property int count: page.tabCount(key)
                            readonly property int badgeCount: page.tabBadge(key)
                            readonly property bool on: page.tab === key
                            width: tabText.implicitWidth + (badge.visible ? badge.width + Theme.px(10) : 0)
                            height: tabFlick.height
                            Text {
                                textFormat: Text.PlainText
                                id: tabText
                                anchors.verticalCenter: parent.verticalCenter
                                text: page.tabLabel(tabItem.key) + (tabItem.count ? "  " + tabItem.count : "")
                                color: tabItem.activeFocus || tabItem.on ? Theme.text : Theme.dim
                                font.pixelSize: Theme.fs(Theme.phone ? 26 : 28)
                                font.bold: tabItem.on
                            }
                            Rectangle {
                                id: badge
                                visible: tabItem.badgeCount > 0
                                anchors { left: tabText.right; leftMargin: Theme.px(10); verticalCenter: parent.verticalCenter }
                                width: Math.max(height, badgeText.implicitWidth + Theme.px(12)); height: Theme.px(28)
                                radius: height / 2
                                color: Theme.danger
                                Text {
                                    textFormat: Text.PlainText
                                    id: badgeText
                                    anchors.centerIn: parent
                                    text: tabItem.badgeCount
                                    color: "white"
                                    font.pixelSize: Theme.fs(17)
                                    font.bold: true
                                }
                            }
                            Rectangle {
                                anchors { bottom: parent.bottom; left: parent.left }
                                width: tabItem.on || tabItem.activeFocus ? tabText.implicitWidth : 0
                                height: Theme.px(4); radius: height / 2
                                color: tabItem.activeFocus ? Theme.focus : Theme.accent
                                Behavior on width { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
                            }
                            MouseArea { anchors.fill: parent; onClicked: page.tab = tabItem.key }
                            onActiveFocusChanged: if (activeFocus) { page.tab = key; page.ensureVisible(tabFlick) }
                            Keys.onLeftPressed: if (index > 0) tabRep.itemAt(index - 1).forceActiveFocus()
                            Keys.onRightPressed: {
                                if (index < tabRep.count - 1) tabRep.itemAt(index + 1).forceActiveFocus()
                                else groupBtn.forceActiveFocus()
                            }
                            Keys.onUpPressed: addBtn.forceActiveFocus()
                            Keys.onDownPressed: list.enter()
                        }
                    }
                    TvButton {
                        id: groupBtn
                        height: tabFlick.height
                        visible: Social.friends.length > 0
                        icon: "+"
                        text: I18n.s.newGroup
                        onClicked: { page.picked = {}; groupField.text = ""; page.picking = true; groupField.forceActiveFocus() }
                        Keys.onLeftPressed: tabRep.itemAt(tabRep.count - 1).forceActiveFocus()
                        Keys.onUpPressed: addBtn.forceActiveFocus()
                        Keys.onDownPressed: list.enter()
                    }
                }
            }

            // ---------------------------------------------------- the list
            Text {
                textFormat: Text.PlainText
                visible: Social.available && page.rows.length === 0
                width: col.width
                text: page.tab === "chats" ? I18n.s.noChats : page.tab === "friends" ? I18n.s.noFriends : page.tab === "recs" ? I18n.s.noRecs : I18n.s.noBlocked
                color: Theme.dim
                font.pixelSize: Theme.fontNormal
                wrapMode: Text.WordWrap
            }

            ListView {
                id: list
                visible: Social.available
                width: col.width
                height: contentHeight
                interactive: false
                model: page.rows
                spacing: Theme.px(10)
                keyNavigationEnabled: true
                function enter() {
                    if (!count) return
                    currentIndex = Math.max(0, Math.min(currentIndex, count - 1))
                    forceActiveFocus()
                }
                onCurrentItemChanged: if (activeFocus) page.ensureVisible(currentItem)
                onActiveFocusChanged: if (activeFocus) page.ensureVisible(currentItem)
                Keys.onUpPressed: {
                    if (currentIndex > 0) decrementCurrentIndex()
                    else tabRep.itemAt(Math.max(0, page.tabIndex())).forceActiveFocus()
                }

                delegate: FocusScope {
                    id: row
                    required property var modelData
                    required property int index
                    readonly property var d: modelData
                    readonly property string kind: d.kind
                    readonly property string name: kind === "chat" ? d.title : d.name
                    // On a phone a tap on the line talks / opens: no button for it.
                    readonly property var acts: page.actionsFor(kind).filter(function(a) { return !(Theme.phone && a.tv) })
                    readonly property bool below: Theme.phone && acts.length > 0     // phone: the buttons under the name
                    width: list.width
                    height: Math.max(Theme.px(kind === "rec" ? (Theme.phone ? 170 : 150) : (Theme.phone ? 104 : 96)),
                                     info.height + Theme.px(28) + (below ? actRow.height : 0))
                    focus: ListView.isCurrentItem
                    readonly property bool lit: activeFocus

                    function activate() {
                        if (kind === "chat") page.openChat(d.id)
                        else if (kind === "friend") page.talkTo(d.uid)
                        else if (kind === "rec") page.answer(kind, d, "watch")
                        else if (acts.length) actRep.itemAt(0).forceActiveFocus()
                    }
                    function actionAt(i) { return i >= 0 && i < actRep.count ? actRep.itemAt(i) : null }

                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.px(18)
                        color: row.lit ? Theme.panel2 : Theme.panel
                        border.color: row.activeFocus && !actRow.anyFocus ? Theme.focus : "transparent"
                        border.width: Theme.px(3)
                    }
                    MouseArea { anchors.fill: parent; onClicked: { list.currentIndex = row.index; row.activate() } }

                    // Who: a round mark with the initials (a group: the people icon);
                    // a recommendation: the poster.
                    Rectangle {
                        id: mark
                        visible: row.kind !== "rec"
                        x: Theme.px(18)
                        y: row.below ? Theme.px(16) : (row.height - height) / 2
                        width: Theme.px(Theme.phone ? 64 : 60); height: width; radius: width / 2
                        color: row.kind === "blocked" ? "#4a4d5e" : page.avatarColor(row.d.uid || row.d.other || row.d.id)
                        Text {
                            textFormat: Text.PlainText
                            anchors.centerIn: parent
                            visible: !row.d.group
                            text: page.initials(row.name)
                            color: "white"
                            font.pixelSize: Theme.fs(24)
                            font.bold: true
                        }
                        LineIcon {
                            anchors.centerIn: parent
                            visible: !!row.d.group
                            width: parent.width * 0.6; height: width
                            name: "users"; color: "white"
                        }
                    }
                    Image {
                        id: poster
                        visible: row.kind === "rec"
                        x: Theme.px(14)
                        y: Theme.px(12)
                        height: Theme.px(Theme.phone ? 146 : 126); width: height * 2 / 3
                        source: visible ? (row.d.poster || "") : ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        Rectangle { anchors.fill: parent; color: Theme.panel2; visible: poster.status !== Image.Ready; z: -1 }
                    }

                    Column {
                        id: info
                        anchors {
                            left: row.kind === "rec" ? poster.right : mark.right; leftMargin: Theme.px(18)
                            right: row.below ? parent.right : actRow.left; rightMargin: Theme.px(12)
                        }
                        y: row.below ? Theme.px(14) : (row.height - height) / 2
                        spacing: Theme.px(4)
                        Row {
                            width: parent.width
                            spacing: Theme.px(10)
                            Text {
                                textFormat: Text.PlainText
                                id: nameText
                                width: Math.min(implicitWidth, parent.width - (timeText.visible ? timeText.width + Theme.px(10) : 0)
                                                                - (dot.visible ? dot.width + Theme.px(10) : 0))
                                text: row.name || "?"
                                color: row.kind === "blocked" ? Theme.dim : Theme.text
                                font.pixelSize: Theme.fs(26)
                                font.bold: !!row.d.unread || row.kind === "in"
                                elide: Text.ElideRight
                            }
                            Rectangle {
                                id: dot
                                visible: !!row.d.unread || row.kind === "in"
                                anchors.verticalCenter: nameText.verticalCenter
                                width: Theme.px(14); height: width; radius: width / 2
                                color: Theme.danger
                            }
                            Text {
                                textFormat: Text.PlainText
                                id: timeText
                                visible: (row.kind === "chat" || row.kind === "rec" || row.kind === "in") && !!row.d.at
                                anchors.verticalCenter: nameText.verticalCenter
                                text: page.when(row.d.at)
                                color: Theme.dim
                                font.pixelSize: Theme.fs(18)
                            }
                        }
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            visible: text !== ""
                            text: row.kind === "chat"
                                  ? (row.d.last ? (row.d.lastFrom === Accounts.current.id ? I18n.s.you + ": " : "") + row.d.last
                                                : (row.d.group ? row.d.people : ""))
                                  : row.kind === "rec" ? I18n.s.fromFriend.replace("%1", row.d.fromName || "?")
                                                         + (row.d.year ? "  ·  " + row.d.year : "")
                                  : row.kind === "in" ? I18n.s.requestIn
                                  : row.kind === "out" ? I18n.s.requestOut
                                  : row.kind === "blocked" ? I18n.s.blockedHint
                                  : ""
                            color: row.d.unread || row.kind === "in" ? Theme.text : Theme.dim
                            font.pixelSize: Theme.fs(20)
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            visible: row.kind === "rec" && !!row.d.note
                            text: "“" + (row.d.note || "") + "”"
                            color: Theme.text
                            font.pixelSize: Theme.fs(20)
                            font.italic: true
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                    }

                    // The line's own actions: → from the line, ← back to it.
                    Row {
                        id: actRow
                        readonly property bool anyFocus: {
                            for (var i = 0; i < actRep.count; ++i)
                                if (actRep.itemAt(i) && actRep.itemAt(i).activeFocus) return true
                            return false
                        }
                        anchors { right: parent.right; rightMargin: Theme.px(10) }
                        y: row.below ? row.height - height - Theme.px(6) : (row.height - height) / 2
                        spacing: Theme.px(4)
                        Repeater {
                            id: actRep
                            model: row.acts
                            TvButton {
                                required property var modelData
                                required property int index
                                property bool armed: false
                                height: Theme.px(Theme.phone ? 60 : 64)
                                primary: !!modelData.strong
                                text: armed ? I18n.s.confirmAsk : modelData.label
                                onActiveFocusChanged: if (!activeFocus) armed = false
                                onClicked: {
                                    if (modelData.confirm && !armed) { armed = true; return }
                                    armed = false
                                    list.forceActiveFocus()
                                    page.answer(row.kind, row.d, modelData.key)
                                }
                                Keys.onLeftPressed: (row.actionAt(index - 1) || row).forceActiveFocus()
                                Keys.onRightPressed: { var n = row.actionAt(index + 1); if (n) n.forceActiveFocus() }
                            }
                        }
                    }
                    Keys.onReturnPressed: activate()
                    Keys.onEnterPressed: activate()
                    Keys.onRightPressed: if (actRep.count) actRep.itemAt(0).forceActiveFocus()
                }
            }
        }
    }

    // -------------------------------------------------------- "Adicionar X como amigo?"
    FocusScope {
        id: askDlg
        anchors.fill: parent
        visible: page.asking !== null
        z: 60
        function no() { page.asking = null; addBtn.forceActiveFocus() }
        Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.78 }
        MouseArea { anchors.fill: parent; onClicked: askDlg.no() }
        Keys.onEscapePressed: no()
        Keys.onBackPressed: no()
        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width - Theme.px(32), Theme.px(820))
            height: askCol.height + Theme.px(64)
            radius: Theme.px(26)
            color: Theme.panel
            border.color: Theme.accent
            border.width: Theme.px(2)
            MouseArea { anchors.fill: parent }
            Column {
                id: askCol
                x: Theme.px(32); y: Theme.px(32)
                width: parent.width - Theme.px(64)
                spacing: Theme.px(16)
                Row {
                    spacing: Theme.px(18)
                    Rectangle {
                        width: Theme.px(72); height: width; radius: width / 2
                        color: page.avatarColor(page.asking ? page.asking.uid : "")
                        Text {
                            textFormat: Text.PlainText
                            anchors.centerIn: parent
                            text: page.initials(page.asking ? page.asking.name : "")
                            color: "white"
                            font.pixelSize: Theme.fs(28)
                            font.bold: true
                        }
                    }
                    Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        width: askCol.width - Theme.px(90)
                        text: I18n.s.askAdd.replace("%1", page.asking ? page.asking.name : "")
                        color: Theme.text
                        font.pixelSize: Theme.fontLarge
                        font.bold: true
                        wrapMode: Text.WordWrap
                    }
                }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: I18n.s.askAddHint.replace("%1", page.asking ? page.asking.name : "")
                          + (page.asking && page.asking.blocked ? " " + I18n.s.askAddBlocked : "")
                    color: Theme.dim
                    font.pixelSize: Theme.fontSmall
                    wrapMode: Text.WordWrap
                }
                Row {
                    spacing: Theme.px(10)
                    TvButton {
                        id: askYes
                        primary: true
                        text: I18n.s.sendRequest
                        onClicked: page.sendAsk()
                        KeyNavigation.right: askNo
                    }
                    TvButton {
                        id: askNo
                        text: I18n.s.cancel
                        onClicked: askDlg.no()
                        KeyNavigation.left: askYes
                    }
                }
            }
        }
    }

    // -------------------------------------------------------- new group
    FocusScope {
        id: groupDlg
        anchors.fill: parent
        visible: page.picking
        z: 50
        Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.78 }
        MouseArea { anchors.fill: parent; onClicked: page.picking = false }
        Keys.onEscapePressed: { page.picking = false; groupBtn.forceActiveFocus() }
        Keys.onBackPressed: { page.picking = false; groupBtn.forceActiveFocus() }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width - Theme.px(32), Theme.px(860))
            height: Math.min(parent.height - Theme.px(60), gCol.height + Theme.px(60))
            radius: Theme.px(26)
            color: Theme.panel
            border.color: Theme.accent
            border.width: Theme.px(2)
            MouseArea { anchors.fill: parent }
            Column {
                id: gCol
                x: Theme.px(30); y: Theme.px(30)
                width: parent.width - Theme.px(60)
                spacing: Theme.px(14)
                Text {
                    textFormat: Text.PlainText
                    text: I18n.s.newGroup
                    color: Theme.text
                    font.pixelSize: Theme.fontLarge
                    font.bold: true
                }
                TextField {
                    id: groupField
                    width: parent.width
                    height: Theme.px(64)
                    placeholderText: I18n.s.groupName
                    placeholderTextColor: Theme.dim
                    color: Theme.text
                    font.pixelSize: Theme.fontNormal
                    leftPadding: Theme.px(20)
                    maximumLength: 60
                    background: Rectangle {
                        radius: Theme.px(14)
                        color: Theme.panel2
                        border.color: groupField.activeFocus ? Theme.focus : "transparent"
                        border.width: Theme.px(3)
                    }
                    onAccepted: pickList.forceActiveFocus()
                    Keys.onDownPressed: pickList.forceActiveFocus()
                }
                Text {
                    textFormat: Text.PlainText
                    text: I18n.s.pickFriends
                    color: Theme.dim
                    font.pixelSize: Theme.fontSmall
                }
                ListView {
                    id: pickList
                    width: parent.width
                    height: Math.min(contentHeight, groupDlg.height * 0.42)
                    clip: true
                    model: Social.friends
                    spacing: Theme.px(6)
                    keyNavigationEnabled: true
                    boundsBehavior: Flickable.StopAtBounds
                    Keys.onUpPressed: if (currentIndex > 0) decrementCurrentIndex(); else groupField.forceActiveFocus()
                    Keys.onDownPressed: if (currentIndex < count - 1) incrementCurrentIndex(); else createBtn.forceActiveFocus()
                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        readonly property bool chosen: !!page.picked[modelData.uid]
                        width: pickList.width
                        height: Theme.px(68)
                        radius: Theme.px(14)
                        color: ListView.isCurrentItem && pickList.activeFocus ? Theme.panel2 : "transparent"
                        border.color: ListView.isCurrentItem && pickList.activeFocus ? Theme.focus : "transparent"
                        border.width: Theme.px(3)
                        function toggle() {
                            var p = Object.assign({}, page.picked)
                            if (p[modelData.uid]) delete p[modelData.uid]
                            else if (Object.keys(p).length < 7) p[modelData.uid] = true
                            page.picked = p
                        }
                        Rectangle {
                            x: Theme.px(16)
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.px(32); height: width; radius: Theme.px(8)
                            color: parent.chosen ? Theme.accent : "transparent"
                            border.color: parent.chosen ? Theme.accent : Theme.dim
                            border.width: Theme.px(2)
                            LineIcon {
                                anchors.centerIn: parent
                                visible: parent.parent.chosen
                                width: parent.width * 0.8; height: width
                                name: "check"; color: "white"
                            }
                        }
                        Text {
                            textFormat: Text.PlainText
                            x: Theme.px(66)
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - x - Theme.px(16)
                            text: modelData.name
                            color: Theme.text
                            font.pixelSize: Theme.fontNormal
                            elide: Text.ElideRight
                        }
                        MouseArea { anchors.fill: parent; onClicked: { pickList.currentIndex = index; parent.toggle() } }
                        Keys.onReturnPressed: toggle()
                        Keys.onEnterPressed: toggle()
                    }
                }
                Row {
                    spacing: Theme.px(10)
                    TvButton {
                        id: createBtn
                        primary: true
                        text: I18n.s.createGroup
                        enabled: Object.keys(page.picked).length > 0
                        opacity: enabled ? 1 : 0.5
                        onClicked: {
                            Social.createGroup(groupField.text, Object.keys(page.picked), function(r) {
                                page.picking = false
                                if (r.ok) { page.tab = "chats"; page.openChat(r.id) }
                                else Theme.nav.toast(I18n.s.friendErr_network)
                            })
                        }
                        KeyNavigation.right: cancelBtn
                        Keys.onUpPressed: pickList.forceActiveFocus()
                    }
                    TvButton {
                        id: cancelBtn
                        text: I18n.s.close
                        onClicked: { page.picking = false; groupBtn.forceActiveFocus() }
                        KeyNavigation.left: createBtn
                        Keys.onUpPressed: pickList.forceActiveFocus()
                    }
                }
            }
        }
    }
}
