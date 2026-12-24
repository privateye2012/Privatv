import QtQuick
import PrivaTV
import PrivaTV.Core

// Main menu on the left. Narrow (icons only) while browsing, opens with
// labels when it has focus or the mouse is over it.
FocusScope {
    id: bar
    property string current: "home"
    signal selected(string section)

    readonly property bool open: activeFocus || hover.hovered
    width: open ? Theme.px(300) : Theme.px(100)
    Behavior on width { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }

    // Pesquisar first, then the rest.
    readonly property var sections: [
        { key: "search", icon: "search" },
        { key: "home", icon: "home" },
        { key: "movies", icon: "film" },
        { key: "series", icon: "stack" },
        { key: "calendar", icon: "calendar" },
        { key: "friends", icon: "users" },
        { key: "tv", icon: "tv" },
        { key: "arcade", icon: "game" },
        { key: "addons", icon: "grid" },
        { key: "settings", icon: "gear" }
    ].filter(function(s) { return s.key !== "arcade" || Settings.values.gamesOn !== false })

    HoverHandler { id: hover }

    Rectangle {
        anchors.fill: parent
        visible: bar.open
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: "#f2090a10" }
            GradientStop { position: 1.0; color: bar.open ? "#e6090a10" : "#00090a10" }
        }
    }

    // JIMMY, the black-and-tan dog: best friend of movies and series.
    // On "O meu perfil" (under the name) he starts running.
    Item {
        id: logo
        x: Theme.px(22)
        y: Theme.px(28)
        width: logoImg.width + (bar.open ? Math.max(logoText.implicitWidth, profileChip.width) + Theme.px(14) : 0)
        height: logoImg.height
        readonly property bool running: profileChip.activeFocus || chipMouse.containsMouse

        Image {
            id: logoImg
            source: "qrc:/PrivaTV/assets/jimmy-logo-small.png"
            width: Theme.px(60); height: width
            sourceSize.width: 128; sourceSize.height: 128
            smooth: true
            mipmap: true
            visible: !logo.running
        }
        Loader {
            // (A big picture: only from the first time he runs.)
            property bool ran: false
            readonly property bool now: logo.running
            onNowChanged: if (now) ran = true
            anchors.fill: logoImg
            active: ran
            sourceComponent: AnimatedSprite {
                visible: logo.running
                running: logo.running
                source: "qrc:/PrivaTV/assets/jimmy-run.png"
                frameWidth: 128; frameHeight: 128
                frameCount: 48
                frameRate: 16
                interpolate: false
                smooth: true
            }
        }
        Text {
            textFormat: Text.PlainText
            id: logoText
            visible: bar.open
            anchors { left: logoImg.right; leftMargin: Theme.px(14); top: logoImg.top; topMargin: -Theme.px(4) }
            text: "JIMMY"
            color: Theme.text
            font.pixelSize: Theme.fs(36)
            font.bold: true
            font.letterSpacing: Theme.px(3)
        }

        // "O meu perfil", small, right under the name.
        FocusScope {
            id: profileChip
            opacity: bar.open ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.fast } }
            anchors { left: logoText.left; leftMargin: -Theme.px(8); top: logoText.bottom; topMargin: -Theme.px(2) }
            width: chipText.implicitWidth + Theme.px(16)
            height: chipText.implicitHeight + Theme.px(6)
            readonly property bool isCurrent: bar.current === "profile"
            readonly property bool lit: activeFocus || chipMouse.containsMouse
            Rectangle {
                anchors.fill: parent
                radius: height / 2
                color: profileChip.lit ? Theme.focus : "transparent"
                Behavior on color { ColorAnimation { duration: Theme.fast } }
            }
            Text {
                textFormat: Text.PlainText
                id: chipText
                anchors.centerIn: parent
                text: I18n.s.profile
                color: profileChip.lit ? "#111" : (profileChip.isCurrent ? Theme.accent2 : Theme.dim)
                font.pixelSize: Theme.fs(17)
                font.bold: profileChip.lit || profileChip.isCurrent
            }
            MouseArea {
                id: chipMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: bar.selected("profile")
            }
            Keys.onReturnPressed: bar.selected("profile")
            Keys.onEnterPressed: bar.selected("profile")
            Keys.onDownPressed: menu.forceActiveFocus()
        }
    }

    ListView {
        id: menu
        anchors { top: logo.bottom; topMargin: Theme.px(50); left: parent.left; right: parent.right; bottom: remoteInfo.top }
        model: bar.sections
        focus: true
        interactive: false
        spacing: Theme.px(6)
        keyNavigationEnabled: true
        currentIndex: 0
        Keys.onUpPressed: (event) => {
            if (currentIndex > 0) decrementCurrentIndex()
            else profileChip.forceActiveFocus()
        }

        delegate: Item {
            id: entry
            width: menu.width
            height: Theme.px(72)
            readonly property bool isCurrent: bar.current === modelData.key
            readonly property bool lit: (ListView.isCurrentItem && menu.activeFocus) || entryMouse.containsMouse

            Rectangle {
                anchors { fill: parent; leftMargin: Theme.px(14); rightMargin: Theme.px(14) }
                radius: Theme.px(14)
                color: entry.lit ? Theme.focus : (entry.isCurrent ? Theme.panel2 : "transparent")
                Behavior on color { ColorAnimation { duration: Theme.fast } }
            }
            Rectangle {
                visible: entry.isCurrent
                x: Theme.px(4); width: Theme.px(5); height: Theme.px(36)
                anchors.verticalCenter: parent.verticalCenter
                radius: width / 2
                color: Theme.accent
            }
            LineIcon {
                id: entryIcon
                x: Theme.px(36)
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.px(32); height: width
                name: modelData.icon
                color: entry.lit ? "#111" : (entry.isCurrent ? Theme.accent2 : Theme.dim)
            }
            // New messages or recommendations from friends.
            Rectangle {
                visible: modelData.key === "friends" && Social.unread > 0
                anchors { left: entryIcon.right; leftMargin: -Theme.px(8); top: entryIcon.top; topMargin: -Theme.px(6) }
                width: Math.max(height, unreadText.implicitWidth + Theme.px(10)); height: Theme.px(24)
                radius: height / 2
                color: Theme.danger
                Text {
                    textFormat: Text.PlainText
                    id: unreadText
                    anchors.centerIn: parent
                    text: Social.unread > 9 ? "9+" : Social.unread
                    color: "white"
                    font.pixelSize: Theme.fs(15)
                    font.bold: true
                }
            }
            Text {
                textFormat: Text.PlainText
                x: Theme.px(88)
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.s[modelData.key]
                opacity: bar.open ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: Theme.fast } }
                font.pixelSize: Theme.fontNormal
                font.bold: entry.isCurrent
                color: entry.lit ? "#111" : Theme.text
            }
            MouseArea {
                id: entryMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { menu.currentIndex = index; bar.selected(modelData.key) }
            }
            Keys.onReturnPressed: bar.selected(modelData.key)
            Keys.onEnterPressed: bar.selected(modelData.key)
            focus: ListView.isCurrentItem
        }
    }

    Column {
        id: remoteInfo
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: Theme.px(26) }
        spacing: Theme.px(4)
        visible: bar.open && Remote.running && Remote.addresses.length > 0
        Text {
            textFormat: Text.PlainText
            text: I18n.s.remote
            color: Theme.dim
            font.pixelSize: Theme.fs(17)
        }
        Text {
            textFormat: Text.PlainText
            width: parent.width
            text: Remote.addresses.length ? Remote.addresses[0].replace("http://", "") : ""
            color: Theme.text
            font.pixelSize: Theme.fs(19)
            elide: Text.ElideRight
        }
        Text {
            textFormat: Text.PlainText
            text: I18n.s.pin + " " + Settings.values.remotePin
            color: Theme.accent2
            font.pixelSize: Theme.fs(19)
            font.bold: true
        }
    }

    function syncIndex() {
        for (var i = 0; i < sections.length; ++i)
            if (sections[i].key === current) menu.currentIndex = i
        // Opening the menu lands on the profile when that is the page shown.
        if (current === "profile") profileChip.focus = true
        else menu.focus = true
    }
    onCurrentChanged: syncIndex()
    Component.onCompleted: syncIndex()
}
