import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// "O meu perfil": who is using the box, and everything they keep:
// watching now, favourites and what they have already seen.
FocusScope {
    id: page

    property string tab: Library.continueWatching.length ? "watching"
                         : Library.favorites.length ? "favorites" : "watched"

    readonly property var tabs: [
        { key: "watching", icon: "▶", label: I18n.s.watchingBadge, count: Library.continueWatching.length },
        { key: "favorites", icon: "♥", label: I18n.s.favorites, count: Library.favorites.length },
        { key: "watched", icon: "✓", label: I18n.s.watchedPlural, count: Library.watched.length }
    ]
    readonly property var items: tab === "watching" ? Library.continueWatching
                               : tab === "favorites" ? Library.favorites : Library.watched
    readonly property color tabColor: tab === "watching" ? Theme.accent2 : tab === "favorites" ? "#ff4d6d" : "#4ade80"

    readonly property bool signedIn: Accounts.current.signedIn === true
    readonly property string who: signedIn ? Accounts.current.email : I18n.s.profileGuest

    function tabIndex() { return tab === "watching" ? 0 : tab === "favorites" ? 1 : 2 }
    function toGrid() {
        if (!grid.count) return
        grid.currentIndex = Math.max(0, grid.currentIndex)
        grid.forceActiveFocus()
    }
    Component.onCompleted: tabRep.itemAt(tabIndex()).forceActiveFocus()

    // ------------------------------------------------------------ header

    Rectangle {
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: Theme.px(330)
        gradient: Gradient {
            GradientStop { position: 0.0; color: Theme.bgTop }
            GradientStop { position: 1.0; color: Theme.bg }
        }
    }

    Item {
        id: header
        x: Theme.px(60); y: Theme.px(50)
        width: parent.width - Theme.px(120)
        height: Theme.px(150)

        // Avatar: the first letter of the account, or JIMMY for a guest.
        Rectangle {
            id: avatar
            width: Theme.px(140); height: width; radius: width / 2
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.accent2 }
                GradientStop { position: 1.0; color: Theme.accent }
            }
            border.color: "#40ffffff"; border.width: Theme.px(3)
            Text {
                anchors.centerIn: parent
                visible: page.signedIn
                text: page.who.charAt(0).toUpperCase()
                color: "white"
                font.pixelSize: Theme.px(70); font.bold: true
            }
            Image {
                anchors.centerIn: parent
                visible: !page.signedIn
                source: "qrc:/PrivaTV/assets/jimmy-logo.png"
                width: parent.width * 0.78; height: width
                sourceSize.width: 256; sourceSize.height: 256
                smooth: true; mipmap: true
            }
        }
        Column {
            anchors { left: avatar.right; leftMargin: Theme.px(36); verticalCenter: avatar.verticalCenter; right: accountBtn.left; rightMargin: Theme.px(24) }
            spacing: Theme.px(8)
            Text {
                text: I18n.s.profile
                color: Theme.dim
                font.pixelSize: Theme.fontSmall
                font.letterSpacing: Theme.px(2)
            }
            Text {
                width: parent.width
                text: page.who
                color: Theme.text
                font.pixelSize: Theme.px(50); font.bold: true
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                text: page.signedIn ? "☁  " + I18n.s.profileSynced : I18n.s.profileGuestNote
                color: page.signedIn ? Theme.accent2 : Theme.dim
                font.pixelSize: Theme.fontSmall
                elide: Text.ElideRight
            }
        }
        TvButton {
            id: accountBtn
            anchors { right: parent.right; verticalCenter: avatar.verticalCenter }
            visible: Accounts.loginAvailable
            text: page.signedIn ? I18n.s.syncNow : I18n.s.accountSignIn
            onClicked: page.signedIn ? Accounts.syncNow() : Theme.nav.showAccount()
            Keys.onDownPressed: tabRep.itemAt(page.tabIndex()).forceActiveFocus()
        }
    }

    // ------------------------------------------------------------ tabs: big counters

    Row {
        id: tabRow
        anchors { left: header.left; top: header.bottom; topMargin: Theme.px(40) }
        spacing: Theme.px(20)

        Repeater {
            id: tabRep
            model: page.tabs
            delegate: FocusScope {
                id: tile
                width: Theme.px(300); height: Theme.px(130)
                readonly property bool selected: page.tab === modelData.key
                readonly property color tint: modelData.key === "watching" ? Theme.accent2
                                            : modelData.key === "favorites" ? "#ff4d6d" : "#4ade80"
                scale: activeFocus ? 1.05 : 1
                Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.px(20)
                    color: tile.selected ? Qt.rgba(tile.tint.r, tile.tint.g, tile.tint.b, 0.16) : Theme.panel
                    border.color: tile.activeFocus ? Theme.focus : (tile.selected ? tile.tint : "transparent")
                    border.width: Theme.px(3)
                    Behavior on color { ColorAnimation { duration: Theme.fast } }
                }
                Text {
                    x: Theme.px(28); y: Theme.px(18)
                    text: modelData.count
                    color: tile.selected || tile.activeFocus ? Theme.text : Theme.dim
                    font.pixelSize: Theme.px(52); font.bold: true
                }
                Text {
                    anchors { right: parent.right; rightMargin: Theme.px(26); top: parent.top; topMargin: Theme.px(22) }
                    text: modelData.icon
                    color: tile.tint
                    font.pixelSize: Theme.px(40); font.bold: true
                }
                Text {
                    x: Theme.px(28)
                    anchors { bottom: parent.bottom; bottomMargin: Theme.px(18) }
                    text: modelData.label
                    color: tile.selected ? tile.tint : Theme.dim
                    font.pixelSize: Theme.fontNormal; font.bold: tile.selected
                }

                onActiveFocusChanged: if (activeFocus) page.tab = modelData.key
                Keys.onLeftPressed: (event) => {
                    if (index > 0) tabRep.itemAt(index - 1).forceActiveFocus()
                    else event.accepted = false            // to the menu
                }
                Keys.onRightPressed: if (index < tabRep.count - 1) tabRep.itemAt(index + 1).forceActiveFocus()
                Keys.onUpPressed: if (accountBtn.visible) accountBtn.forceActiveFocus()
                Keys.onDownPressed: page.toGrid()
                Keys.onReturnPressed: page.toGrid()
                MouseArea { anchors.fill: parent; onClicked: tile.forceActiveFocus() }
            }
        }
    }

    // ------------------------------------------------------------ posters

    GridView {
        id: grid
        anchors { top: tabRow.bottom; topMargin: Theme.px(40); left: header.left; right: parent.right; rightMargin: Theme.px(40); bottom: parent.bottom }
        model: page.items
        clip: true
        cellWidth: Theme.px(222)
        cellHeight: Theme.px(360)
        keyNavigationEnabled: true
        highlightMoveDuration: Theme.normal
        topMargin: Theme.px(12)
        // Leaving the first row upwards goes back to the counters.
        Keys.onUpPressed: (event) => {
            var perRow = Math.max(1, Math.floor(width / cellWidth))
            if (currentIndex < perRow) {
                tabRep.itemAt(page.tabIndex()).forceActiveFocus()
            } else moveCurrentIndexUp()
        }
        onModelChanged: currentIndex = Math.min(currentIndex, count - 1)

        delegate: FocusScope {
            width: grid.cellWidth; height: grid.cellHeight
            focus: GridView.isCurrentItem
            z: activeFocus ? 2 : 1
            PosterCard {
                anchors.horizontalCenter: parent.horizontalCenter
                y: Theme.px(10)
                item: modelData
                focus: true
                onActivated: { grid.currentIndex = index; Theme.nav.openItem(modelData) }
            }
        }
    }

    // Nothing here yet: say how to fill it.
    Column {
        visible: grid.count === 0
        anchors { horizontalCenter: grid.horizontalCenter; top: grid.top; topMargin: Theme.px(80) }
        spacing: Theme.px(14)
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: page.tab === "watching" ? "▶" : page.tab === "favorites" ? "♥" : "✓"
            color: page.tabColor
            opacity: 0.6
            font.pixelSize: Theme.px(90); font.bold: true
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: page.tab === "watching" ? I18n.s.profileEmptyWatching
                  : page.tab === "favorites" ? I18n.s.profileEmptyFavorites : I18n.s.profileEmptyWatched
            color: Theme.dim
            font.pixelSize: Theme.fontNormal
        }
    }
}
