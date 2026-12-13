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
                                     else gameTile.forceActiveFocus()
                Keys.onUpPressed: if (accountBtn.visible) accountBtn.forceActiveFocus()
                Keys.onDownPressed: page.toGrid()
                Keys.onReturnPressed: page.toGrid()
                MouseArea { anchors.fill: parent; onClicked: tile.forceActiveFocus() }
            }
        }
    }

    // Jimmy's game: the level you got to and your best, OK to play.
    FocusScope {
        id: gameTile
        anchors { left: tabRow.right; leftMargin: Theme.px(20); top: tabRow.top }
        width: Theme.px(400); height: Theme.px(130)
        scale: activeFocus ? 1.05 : 1
        Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
        Rectangle {
            anchors.fill: parent
            radius: Theme.px(20)
            color: gameTile.activeFocus ? "#33fbbf24" : Theme.panel
            border.color: gameTile.activeFocus ? Theme.focus : "transparent"
            border.width: Theme.px(3)
        }
        AnimatedSprite {
            id: tileDog
            anchors { right: parent.right; rightMargin: Theme.px(18); verticalCenter: parent.verticalCenter }
            width: Theme.px(84); height: width
            source: "qrc:/PrivaTV/assets/jimmy-run.png"
            frameWidth: 128; frameHeight: 128
            frameCount: 48; frameRate: 16
            interpolate: false
            running: gameTile.activeFocus
        }
        Text {
            x: Theme.px(28); y: Theme.px(18)
            text: I18n.s.gameLevel.replace("%1", Math.max(1, Number(Settings.values.gameLevel) || 1)).replace("!", "")
            color: gameTile.activeFocus ? Theme.text : "#fbbf24"
            font.pixelSize: Theme.px(40); font.bold: true
        }
        Text {
            x: Theme.px(28)
            anchors { bottom: parent.bottom; bottomMargin: Theme.px(18) }
            width: tileDog.x - x - Theme.px(10)
            elide: Text.ElideRight
            text: I18n.s.gameBest.replace("%1", Number(Settings.values.gameBest) || 0)
            color: gameTile.activeFocus ? "#fbbf24" : Theme.dim
            font.pixelSize: Theme.fontSmall; font.bold: true
        }
        Keys.onLeftPressed: tabRep.itemAt(tabRep.count - 1).forceActiveFocus()
        Keys.onUpPressed: if (accountBtn.visible) accountBtn.forceActiveFocus()
        Keys.onDownPressed: page.toGrid()
        Keys.onReturnPressed: gameLayer.open()
        Keys.onEnterPressed: gameLayer.open()
        MouseArea { anchors.fill: parent; onClicked: gameLayer.open() }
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

    // ------------------------------------------------------------ the game
    FocusScope {
        id: gameLayer
        anchors.fill: parent
        visible: false
        z: 10
        function open() { visible = true; forceActiveFocus() }
        function close() { visible = false; gameTile.forceActiveFocus() }

        Rectangle { anchors.fill: parent; color: Theme.bg }
        MouseArea { anchors.fill: parent }   // nothing underneath
        Column {
            anchors.centerIn: parent
            spacing: Theme.px(14)
            Item {
                width: profileGame.width; height: Theme.px(52)
                Text {
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    text: (profileGame.played ? I18n.s.gameName : I18n.s.gameStartProfile)
                          + "   ·   " + I18n.s.gameLevel.replace("%1", profileGame.level).replace("!", "")
                    color: "white"; font.pixelSize: Theme.fontNormal; font.bold: true
                }
                Row {
                    anchors { right: profScore.left; rightMargin: Theme.px(16); verticalCenter: parent.verticalCenter }
                    spacing: Theme.px(6)
                    Repeater {
                        model: Math.max(0, profileGame.lives)
                        Image { source: "qrc:/PrivaTV/assets/jimmy-logo.png"; width: Theme.px(34); height: width; smooth: true }
                    }
                }
                Text {
                    id: profScore
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    text: profileGame.score + "   ·   " + I18n.s.gameBest.replace("%1", Math.max(profileGame.best, profileGame.score))
                    color: Theme.accent2; font.pixelSize: Theme.fontNormal; font.bold: true
                }
            }
            LoadingGame {
                id: profileGame
                active: gameLayer.visible
                width: Math.min(gameLayer.width - Theme.px(80), (gameLayer.height - Theme.px(200)) * cols / rows)
                height: width * rows / cols
            }
            Text {
                text: I18n.s.gameHintProfile
                color: Theme.dim; font.pixelSize: Theme.fontSmall
            }
        }
        Keys.onPressed: (event) => {
            const k = event.key
            if (k === Qt.Key_Left) profileGame.turn(-1, 0)
            else if (k === Qt.Key_Right) profileGame.turn(1, 0)
            else if (k === Qt.Key_Up) profileGame.turn(0, -1)
            else if (k === Qt.Key_Down) profileGame.turn(0, 1)
            else if (k === Qt.Key_Escape || k === Qt.Key_Back || k === Qt.Key_Backspace) gameLayer.close()
            event.accepted = true
        }
    }
}
