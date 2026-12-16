import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// Amigos: my invite (a QR and a code), adding a friend by their code (or
// reading their QR with the phone), then three lists: the chats (with a
// friend or a group), the friends, and the titles friends recommended.
FocusScope {
    id: page
    objectName: "friendsPage"

    property string tab: "chats"
    property string inviteCode: ""          // from a jimmytv://amigo link
    property bool picking: false            // choosing the friends of a new group
    property var picked: ({})

    readonly property real mx: Theme.px(Theme.phone ? 24 : 60)
    // A fixed list (the counts are read by each tab): a new count must not
    // rebuild the tabs, which would take the focus away.
    readonly property var tabs: ["chats", "friends", "recs"]
    function tabLabel(k) { return k === "chats" ? I18n.s.chats : k === "friends" ? I18n.s.friendsList : I18n.s.recsTab }
    function tabCount(k) { return k === "chats" ? Social.chats.length : k === "friends" ? Social.friends.length : Social.recs.length }
    function tabBadge(k) { return k === "chats" ? Social.unreadChats : k === "recs" ? Social.newRecs : 0 }
    readonly property var rows: tab === "chats" ? Social.chats : tab === "friends" ? Social.friends : Social.recs

    Component.onCompleted: {
        Social.refresh()
        // Chats first, unless the only news is a recommendation.
        tab = Social.newRecs > 0 && Social.unreadChats === 0 ? "recs" : "chats"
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
    function add() {
        var code = codeField.text
        if (!code.trim()) { codeField.forceActiveFocus(); return }
        Social.addFriend(code, function(r) {
            Social.clearPending()
            page.inviteCode = ""
            if (r.ok) {
                codeField.text = ""
                Theme.nav.toast((r.error === "already" ? I18n.s.friendAlready : I18n.s.friendAdded).replace("%1", r.name))
                page.tab = "friends"
            } else {
                Theme.nav.toast(I18n.s["friendErr_" + r.error] || I18n.s.friendErr_network)
            }
        })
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
                        text: I18n.s.friends
                        color: Theme.text
                        font.pixelSize: Theme.px(Theme.phone ? 40 : 50)
                        font.bold: true
                    }
                    Text {
                        width: col.width - Theme.px(80)
                        text: I18n.s.friendsSub
                        color: Theme.dim
                        font.pixelSize: Theme.px(Theme.phone ? 20 : 22)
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
                            text: I18n.s.myCode
                            color: Theme.dim
                            font.pixelSize: Theme.fontSmall
                        }
                        Text {
                            width: parent.width
                            text: Social.myCode ? Social.myCode.slice(0, 4) + "-" + Social.myCode.slice(4) : "…"
                            color: Theme.text
                            font.pixelSize: Theme.px(Theme.phone ? 34 : 44)
                            font.bold: true
                            font.letterSpacing: Theme.px(3)
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: 12
                        }
                        Text {
                            width: parent.width
                            text: I18n.s.myCodeHint
                            color: Theme.dim
                            font.pixelSize: Theme.px(Theme.phone ? 17 : 19)
                            wrapMode: Text.WordWrap
                            maximumLineCount: Theme.phone ? 5 : 3
                            elide: Text.ElideRight
                        }
                        Text {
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
                                id: tabText
                                anchors.verticalCenter: parent.verticalCenter
                                text: page.tabLabel(tabItem.key) + (tabItem.count ? "  " + tabItem.count : "")
                                color: tabItem.activeFocus || tabItem.on ? Theme.text : Theme.dim
                                font.pixelSize: Theme.px(Theme.phone ? 26 : 28)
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
                                    id: badgeText
                                    anchors.centerIn: parent
                                    text: tabItem.badgeCount
                                    color: "white"
                                    font.pixelSize: Theme.px(17)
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
                visible: Social.available && page.rows.length === 0
                width: col.width
                text: page.tab === "chats" ? I18n.s.noChats : page.tab === "friends" ? I18n.s.noFriends : I18n.s.noRecs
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
                    width: list.width
                    height: Theme.px(page.tab === "recs" ? (Theme.phone ? 170 : 150) : (Theme.phone ? 104 : 96))
                    focus: ListView.isCurrentItem
                    readonly property bool lit: activeFocus
                    readonly property var d: modelData
                    readonly property string name: page.tab === "chats" ? d.title : page.tab === "friends" ? d.name : d.name

                    function activate() {
                        if (page.tab === "chats") page.openChat(d.id)
                        else if (page.tab === "friends") page.talkTo(d.uid)
                        else Theme.nav.openItem({ type: d.type, id: d.id, name: d.name, poster: d.poster })
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.px(18)
                        color: row.lit ? Theme.panel2 : Theme.panel
                        border.color: row.lit && !firstAct.activeFocus && !secondAct.activeFocus ? Theme.focus : "transparent"
                        border.width: Theme.px(3)
                    }
                    MouseArea { anchors.fill: parent; onClicked: { list.currentIndex = row.index; row.activate() } }

                    // Who: a round mark with the initials (a group: the people icon);
                    // a recommendation: the poster.
                    Rectangle {
                        id: mark
                        visible: page.tab !== "recs"
                        x: Theme.px(18)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.px(Theme.phone ? 64 : 60); height: width; radius: width / 2
                        color: page.avatarColor(row.d.uid || row.d.other || row.d.id)
                        Text {
                            anchors.centerIn: parent
                            visible: !row.d.group
                            text: page.initials(row.name)
                            color: "white"
                            font.pixelSize: Theme.px(24)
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
                        visible: page.tab === "recs"
                        x: Theme.px(14)
                        anchors.verticalCenter: parent.verticalCenter
                        height: parent.height - Theme.px(24); width: height * 2 / 3
                        source: visible ? (row.d.poster || "") : ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        Rectangle { anchors.fill: parent; color: Theme.panel2; visible: poster.status !== Image.Ready; z: -1 }
                    }

                    Column {
                        anchors {
                            left: page.tab === "recs" ? poster.right : mark.right; leftMargin: Theme.px(18)
                            right: actions.left; rightMargin: Theme.px(12)
                            verticalCenter: parent.verticalCenter
                        }
                        spacing: Theme.px(4)
                        Row {
                            width: parent.width
                            spacing: Theme.px(10)
                            Text {
                                id: nameText
                                width: Math.min(implicitWidth, parent.width - (timeText.visible ? timeText.width + Theme.px(10) : 0)
                                                                - (dot.visible ? dot.width + Theme.px(10) : 0))
                                text: row.name || "?"
                                color: Theme.text
                                font.pixelSize: Theme.px(Theme.phone ? 26 : 26)
                                font.bold: !!row.d.unread
                                elide: Text.ElideRight
                            }
                            Rectangle {
                                id: dot
                                visible: !!row.d.unread
                                anchors.verticalCenter: nameText.verticalCenter
                                width: Theme.px(14); height: width; radius: width / 2
                                color: Theme.danger
                            }
                            Text {
                                id: timeText
                                visible: page.tab !== "friends" && !!row.d.at
                                anchors.verticalCenter: nameText.verticalCenter
                                text: page.when(row.d.at)
                                color: Theme.dim
                                font.pixelSize: Theme.px(18)
                            }
                        }
                        Text {
                            width: parent.width
                            visible: text !== ""
                            text: page.tab === "chats"
                                  ? (row.d.last ? (row.d.lastFrom === Accounts.current.id ? I18n.s.you + ": " : "") + row.d.last
                                                : (row.d.group ? row.d.people : ""))
                                  : page.tab === "recs" ? I18n.s.fromFriend.replace("%1", row.d.fromName || "?")
                                                          + (row.d.year ? "  ·  " + row.d.year : "")
                                  : ""
                            color: row.d.unread ? Theme.text : Theme.dim
                            font.pixelSize: Theme.px(Theme.phone ? 20 : 20)
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }
                        Text {
                            width: parent.width
                            visible: page.tab === "recs" && !!row.d.note
                            text: "“" + (row.d.note || "") + "”"
                            color: Theme.text
                            font.pixelSize: Theme.px(20)
                            font.italic: true
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                    }

                    // The row's own actions (→ from the row): talk / remove a
                    // friend; watch / take away a recommendation.
                    Row {
                        id: actions
                        anchors { right: parent.right; rightMargin: Theme.px(10); verticalCenter: parent.verticalCenter }
                        spacing: Theme.px(4)
                        visible: page.tab !== "chats"
                        TvButton {
                            id: firstAct
                            visible: !Theme.phone
                            text: page.tab === "friends" ? I18n.s.talk : I18n.s.watchNow
                            onClicked: row.activate()
                            Keys.onLeftPressed: row.forceActiveFocus()
                            KeyNavigation.right: secondAct
                        }
                        TvButton {
                            id: secondAct
                            property bool armed: false
                            text: armed ? I18n.s.confirmAsk : (page.tab === "friends" ? I18n.s.remove : I18n.s.dismiss)
                            onActiveFocusChanged: if (!activeFocus) armed = false
                            onClicked: {
                                if (page.tab === "friends" && !armed) { armed = true; return }
                                armed = false
                                if (page.tab === "friends") Social.removeFriend(row.d.uid, function() {})
                                else Social.removeRec(row.d.docId)
                                list.forceActiveFocus()
                            }
                            Keys.onLeftPressed: Theme.phone ? row.forceActiveFocus() : firstAct.forceActiveFocus()
                        }
                    }
                    Keys.onReturnPressed: activate()
                    Keys.onEnterPressed: activate()
                    Keys.onRightPressed: if (actions.visible) (Theme.phone ? secondAct : firstAct).forceActiveFocus()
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
