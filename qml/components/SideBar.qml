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

    readonly property var sections: [
        { key: "home", icon: "⌂" },
        { key: "movies", icon: "▶" },
        { key: "series", icon: "▤" },
        { key: "tv", icon: "◉" },
        { key: "search", icon: "⌕" },
        { key: "addons", icon: "✚" },
        { key: "settings", icon: "⚙" }
    ]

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
    Item {
        id: logo
        x: Theme.px(22)
        y: Theme.px(28)
        width: logoImg.width + (bar.open ? logoText.implicitWidth + Theme.px(14) : 0)
        height: logoImg.height
        Image {
            id: logoImg
            source: "qrc:/PrivaTV/assets/jimmy-logo.png"
            width: Theme.px(60); height: width
            sourceSize.width: 128; sourceSize.height: 128
            smooth: true
            mipmap: true
        }
        Text {
            id: logoText
            visible: bar.open
            anchors { left: logoImg.right; leftMargin: Theme.px(14); verticalCenter: logoImg.verticalCenter }
            text: "JIMMY"
            color: Theme.text
            font.pixelSize: Theme.px(36)
            font.bold: true
            font.letterSpacing: Theme.px(3)
        }
    }

    // "O meu perfil", small, under the logo: avatar (and name when open).
    FocusScope {
        id: profileChip
        x: Theme.px(14)
        anchors { top: logo.bottom; topMargin: Theme.px(24) }
        width: bar.width - Theme.px(28)
        height: Theme.px(64)
        readonly property bool signedIn: Accounts.current.signedIn === true
        readonly property bool isCurrent: bar.current === "profile"
        readonly property bool lit: activeFocus || chipMouse.containsMouse

        Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: profileChip.lit ? Theme.focus : (profileChip.isCurrent && bar.open ? Theme.panel2 : "transparent")
            Behavior on color { ColorAnimation { duration: Theme.fast } }
        }
        Rectangle {
            id: chipAvatar
            x: Theme.px(14)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.px(44); height: width; radius: width / 2
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.accent2 }
                GradientStop { position: 1.0; color: Theme.accent }
            }
            border.color: profileChip.isCurrent ? Theme.focus : "#40ffffff"
            border.width: Theme.px(profileChip.isCurrent ? 3 : 1)
            Text {
                anchors.centerIn: parent
                text: profileChip.signedIn ? String(Accounts.current.email).charAt(0).toUpperCase() : "☻"
                color: "white"
                font.pixelSize: Theme.px(profileChip.signedIn ? 22 : 24); font.bold: true
            }
        }
        Column {
            anchors { left: chipAvatar.right; leftMargin: Theme.px(14); right: parent.right; rightMargin: Theme.px(16); verticalCenter: parent.verticalCenter }
            opacity: bar.open ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: Theme.fast } }
            Text {
                width: parent.width
                text: profileChip.signedIn ? Accounts.current.email : I18n.s.profileGuest
                color: profileChip.lit ? "#111" : Theme.text
                font.pixelSize: Theme.px(19); font.bold: true
                elide: Text.ElideRight
            }
            Text {
                text: I18n.s.profile
                color: profileChip.lit ? "#444" : Theme.dim
                font.pixelSize: Theme.px(15)
            }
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

    ListView {
        id: menu
        anchors { top: profileChip.bottom; topMargin: Theme.px(20); left: parent.left; right: parent.right; bottom: remoteInfo.top }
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
            Text {
                x: Theme.px(36)
                anchors.verticalCenter: parent.verticalCenter
                text: modelData.icon
                font.pixelSize: Theme.px(30)
                color: entry.lit ? "#111" : (entry.isCurrent ? Theme.accent2 : Theme.dim)
            }
            Text {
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
            text: I18n.s.remote
            color: Theme.dim
            font.pixelSize: Theme.px(17)
        }
        Text {
            width: parent.width
            text: Remote.addresses.length ? Remote.addresses[0].replace("http://", "") : ""
            color: Theme.text
            font.pixelSize: Theme.px(19)
            elide: Text.ElideRight
        }
        Text {
            text: I18n.s.pin + " " + Settings.values.remotePin
            color: Theme.accent2
            font.pixelSize: Theme.px(19)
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
}
