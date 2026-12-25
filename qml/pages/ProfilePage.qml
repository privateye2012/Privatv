import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core
import "../games/Games.js" as Games

// "O meu perfil": who is using the box, and everything they keep:
// watching now, favourites and what they have already seen.
FocusScope {
    id: page

    property string tab: Library.continueWatching.length ? "watching"
                         : Library.favorites.length ? "favorites" : "watched"

    readonly property var tabs: [
        { key: "watching", icon: "▶", label: I18n.s.watchingBadge, count: Library.continueWatching.length },
        { key: "favorites", icon: "♥", label: I18n.s.favorites, count: Library.favorites.length },
        { key: "later", icon: "◷", label: Theme.phone ? I18n.s.laterShort : I18n.s.later, count: Library.later.length },
        { key: "watched", icon: "✓", label: I18n.s.watchedPlural, count: Library.watched.length },
        { key: "alerts", icon: "⚑", label: I18n.s.alerts, count: Alerts.inbox.length + Alerts.watching.length }
    ]
    // The alerts tab: what happened (newest first), then the films still
    // waiting for a quality. Each one opens or closes from its own line.
    readonly property var alertRows: Alerts.inbox.map(function(a) { return { wait: false, a: a } })
                                     .concat(Alerts.watching.map(function(w) { return { wait: true, a: w } }))
    // Seen once the tab is open for a moment.
    Timer { interval: 2500; running: page.tab === "alerts" && Alerts.unread > 0; onTriggered: Alerts.markAllRead() }
    readonly property var items: tab === "watching" ? Library.continueWatching
                               : tab === "favorites" ? Library.favorites
                               : tab === "later" ? Library.later
                               : tab === "alerts" ? alertRows : Library.watched
    readonly property color tabColor: tab === "watching" ? Theme.accent2 : tab === "favorites" ? "#ff4d6d"
                                    : tab === "later" ? "#fbbf24" : tab === "alerts" ? "#38bdf8" : "#4ade80"

    readonly property bool signedIn: Accounts.current.signedIn === true
    readonly property string who: signedIn ? Accounts.current.email : I18n.s.profileGuest

    readonly property var stats: Library.stats
    // 12 h 30 min / 45 min
    function dur(sec) {
        var h = Math.floor(sec / 3600), m = Math.floor(sec % 3600 / 60)
        return h > 0 ? h + " h" + (m ? " " + m + " min" : "") : m + " min"
    }
    function tabIndex() { return Math.max(0, tabs.map(function(t) { return t.key }).indexOf(tab)) }
    function toGrid() {
        if (tab === "alerts") { alertList.enter(); return }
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

    // Everything above the posters slides away while you look at them.
    Item {
        id: topArea
        width: parent.width
        height: tabRow.y + tabRow.height
        y: !Theme.phone && (grid.activeFocus || alertList.activeFocus) ? -(tabRow.y - Theme.px(24)) : 0
        Behavior on y { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }

        Item {
            id: header
            x: Theme.px(Theme.phone ? 30 : 60); y: Theme.px(Theme.phone ? 34 : 50)
            width: parent.width - Theme.px(Theme.phone ? 60 : 120)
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
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    visible: page.signedIn
                    text: page.who.charAt(0).toUpperCase()
                    color: "white"
                    font.pixelSize: Theme.fs(70); font.bold: true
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
                anchors { left: avatar.right; leftMargin: Theme.px(36); verticalCenter: avatar.verticalCenter; right: accountBtn.visible ? accountBtn.left : parent.right; rightMargin: Theme.px(24) }
                spacing: Theme.px(8)
                Text {
                    textFormat: Text.PlainText
                    visible: !Theme.phone      // (no room above the name)
                    text: I18n.s.profile
                    color: Theme.dim
                    font.pixelSize: Theme.fontSmall
                    font.letterSpacing: Theme.px(2)
                }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: page.who
                    color: Theme.text
                    font.pixelSize: Theme.fs(50); font.bold: true
                    fontSizeMode: Text.HorizontalFit; minimumPixelSize: Theme.fs(30)
                    elide: Text.ElideRight
                }
                // What you have seen, at a glance.
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    visible: text !== ""
                    text: {
                        var w = Library.watched, films = 0, shows = 0, eps = 0
                        for (var i = 0; i < w.length; ++i) {
                            if (w[i].type === "movie") films++
                            else if (w[i].type === "series") { shows++; eps += w[i].episodes || 0 }
                        }
                        var parts = []
                        if (films) parts.push(I18n.s.statFilms.replace("%1", films))
                        if (shows) parts.push(I18n.s.statShows.replace("%1", shows))
                        if (eps) parts.push(I18n.s.statEpisodes.replace("%1", eps))
                        return parts.join("   ·   ")
                    }
                    color: Theme.text
                    opacity: 0.8
                    font.pixelSize: Theme.fontSmall; font.bold: true
                    elide: Text.ElideRight
                }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: page.signedIn ? "☁  " + I18n.s.profileSynced : I18n.s.profileGuestNote
                    color: page.signedIn ? Theme.accent2 : Theme.dim
                    font.pixelSize: Theme.fontSmall
                    wrapMode: Theme.phone ? Text.WordWrap : Text.NoWrap; maximumLineCount: Theme.phone ? 2 : 1
                    elide: Text.ElideRight
                }
            }
            TvButton {
                id: accountBtn
                anchors { right: parent.right; verticalCenter: avatar.verticalCenter }
                visible: Accounts.loginAvailable
                text: page.signedIn ? I18n.s.syncNow : I18n.s.accountSignIn
                onClicked: page.signedIn ? Accounts.syncNow() : Theme.nav.showAccount()
                Keys.onDownPressed: (page.gamesOn ? gameTile : tabRep.itemAt(page.tabIndex())).forceActiveFocus()
            }
        }

        // ------------------------------------------------ stats and the game
        Row {
            id: statsBand
            // Phone: the counters only (the screen is narrow).
            visible: !Theme.phone
            anchors { left: header.left; top: header.bottom; topMargin: Theme.px(36) }
            width: header.width
            spacing: Theme.px(20)
            readonly property int cards: page.gamesOn ? 3 : 2
            readonly property real cardW: (width - spacing * (cards - 1)) / cards
            readonly property real cardH: Theme.px(210)

            // Time spent watching.
            Rectangle {
                width: statsBand.cardW; height: statsBand.cardH
                radius: Theme.px(20)
                color: Theme.panel
                Column {
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.px(26) }
                    spacing: Theme.px(6)
                    Text { textFormat: Text.PlainText; text: I18n.s.statTime; color: Theme.dim; font.pixelSize: Theme.fontSmall; font.letterSpacing: Theme.px(1) }
                    Text {
                        textFormat: Text.PlainText
                        text: page.stats.total >= 60 ? page.dur(page.stats.total) : I18n.s.statNothing
                        color: Theme.text; font.pixelSize: Theme.fs(54); font.bold: true
                    }
                    Text {
                        textFormat: Text.PlainText
                        text: I18n.s.statWeek.replace("%1", page.dur(page.stats.week))
                        color: Theme.accent2; font.pixelSize: Theme.fontSmall; font.bold: true
                    }
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width; elide: Text.ElideRight
                        text: page.stats.streak > 0 ? "▲  " + I18n.s.statStreak.replace("%1", page.stats.streak) : I18n.s.statNoStreak
                        color: page.stats.streak > 0 ? "#fbbf24" : Theme.dim
                        font.pixelSize: Theme.fontSmall
                    }
                }
            }

            // The last 7 days, as bars.
            Rectangle {
                id: weekCard
                width: statsBand.cardW; height: statsBand.cardH
                radius: Theme.px(20)
                color: Theme.panel
                readonly property var days: page.stats.last7 || [0, 0, 0, 0, 0, 0, 0]
                readonly property real most: Math.max(1800, Math.max.apply(null, days))
                Text {
                    textFormat: Text.PlainText
                    x: Theme.px(26); y: Theme.px(26)
                    text: I18n.s.statLast7; color: Theme.dim; font.pixelSize: Theme.fontSmall; font.letterSpacing: Theme.px(1)
                }
                Row {
                    id: bars
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: Theme.px(26); bottomMargin: Theme.px(18) }
                    height: Theme.px(124)
                    spacing: Theme.px(10)
                    Repeater {
                        model: 7
                        Item {
                            width: (bars.width - bars.spacing * 6) / 7
                            height: bars.height
                            readonly property real v: weekCard.days[index] || 0
                            readonly property bool today: index === 6
                            Text {
                                textFormat: Text.PlainText
                                anchors { horizontalCenter: parent.horizontalCenter; bottom: bar.top; bottomMargin: Theme.px(4) }
                                visible: parent.v >= 60
                                text: parent.v >= 3600 ? Math.round(parent.v / 360) / 10 + "h" : Math.round(parent.v / 60) + "m"
                                color: parent.today ? Theme.text : Theme.dim
                                font.pixelSize: Theme.fs(15)
                            }
                            Rectangle {
                                id: bar
                                anchors { horizontalCenter: parent.horizontalCenter; bottom: dayName.top; bottomMargin: Theme.px(6) }
                                width: parent.width * 0.62
                                height: Math.max(Theme.px(6), (parent.height - Theme.px(52)) * parent.v / weekCard.most)
                                radius: Theme.px(6)
                                color: parent.today ? Theme.accent2 : Theme.accent
                                opacity: parent.v > 0 ? (parent.today ? 1 : 0.75) : 0.2
                                Behavior on height { NumberAnimation { duration: Theme.slow; easing.type: Easing.OutCubic } }
                            }
                            Text {
                                textFormat: Text.PlainText
                                id: dayName
                                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
                                text: I18n.s.weekdaysShort.split(",")[(new Date(Date.now() - (6 - index) * 86400000)).getDay()]
                                color: parent.today ? Theme.text : Theme.dim
                                font.pixelSize: Theme.fs(17); font.bold: parent.today
                            }
                        }
                    }
                }
            }

            // Jimmy's game: where you got to, OK to play.
            FocusScope {
                id: gameTile
                visible: page.gamesOn
                width: statsBand.cardW; height: statsBand.cardH
                scale: activeFocus ? 1.03 : 1
                Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
                Rectangle {
                    anchors.fill: parent
                    radius: Theme.px(20)
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: gameTile.activeFocus ? "#3a2f12" : Theme.panel }
                        GradientStop { position: 1.0; color: gameTile.activeFocus ? "#4c3aa8" : "#1d1a33" }
                    }
                    border.color: gameTile.activeFocus ? Theme.focus : "transparent"
                    border.width: Theme.px(3)
                }
                // Every game with its record; OK opens the list to choose
                // one (more games can come: it grows with them).
                Column {
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.px(26) }
                    spacing: Theme.px(8)
                    Text { textFormat: Text.PlainText; text: I18n.s.gamesMine; color: Theme.dim; font.pixelSize: Theme.fontSmall; font.letterSpacing: Theme.px(1) }
                    Grid {
                        width: parent.width
                        columns: 2
                        columnSpacing: Theme.px(18)
                        rowSpacing: Theme.px(4)
                        Repeater {
                            model: page.allGames
                            Row {
                                required property string modelData
                                width: (parent.width - Theme.px(18)) / 2
                                spacing: Theme.px(8)
                                Text {
                                    textFormat: Text.PlainText
                                    width: parent.width - recText.width - parent.spacing
                                    text: page.gameTitle(modelData)
                                    color: Theme.text; font.pixelSize: Theme.fs(18)
                                    elide: Text.ElideRight
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    id: recText
                                    text: page.gameRecord(modelData).toLocaleString(Qt.locale(), "f", 0)
                                    color: "#fbbf24"; font.pixelSize: Theme.fs(18); font.bold: true
                                }
                            }
                        }
                    }
                }
                // Play: a plain label that lights up with the card.
                Text {
                    textFormat: Text.PlainText
                    anchors { right: parent.right; rightMargin: Theme.px(26); bottom: parent.bottom; bottomMargin: Theme.px(18) }
                    text: I18n.s.gamesChoose
                    color: gameTile.activeFocus ? Theme.text : Theme.accent2
                    font.pixelSize: Theme.fontNormal; font.bold: true
                    Rectangle {
                        anchors { left: parent.left; right: parent.right; top: parent.bottom; topMargin: Theme.px(4) }
                        height: Theme.px(3); radius: height / 2
                        color: Theme.text
                        visible: gameTile.activeFocus
                    }
                }
                MouseArea { anchors.fill: parent; onClicked: gamesPopup.open() }
                Keys.onUpPressed: if (accountBtn.visible) accountBtn.forceActiveFocus()
                Keys.onDownPressed: tabRep.itemAt(page.tabIndex()).forceActiveFocus()
                Keys.onReturnPressed: gamesPopup.open()
                Keys.onEnterPressed: gamesPopup.open()
            }
        }

        // Phone: the games as one line (the cards above are for the TV).
        Text {
            textFormat: Text.PlainText
            id: phoneGames
            visible: Theme.phone && page.gamesOn
            anchors { left: header.left; top: header.bottom; topMargin: Theme.px(26) }
            height: visible ? implicitHeight : 0
            text: "▶  " + I18n.s.gamesTitle + "  ›"
            color: Theme.accent2
            font.pixelSize: Theme.fontNormal; font.bold: true
            MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(14); onClicked: gamesPopup.open() }
        }

        // ------------------------------------------------------------ tabs: big counters

        Row {
            id: tabRow
            anchors { left: header.left; top: Theme.phone ? phoneGames.bottom : statsBand.bottom; topMargin: Theme.px(30) }
            spacing: Theme.px(Theme.phone ? 12 : 20)
            readonly property real tileW: (header.width - spacing * (page.tabs.length - 1)) / page.tabs.length

            Repeater {
                id: tabRep
                model: page.tabs
                delegate: FocusScope {
                    id: tile
                    width: tabRow.tileW; height: Theme.px(Theme.phone ? 104 : 120)
                    readonly property bool selected: page.tab === modelData.key
                    readonly property color tint: modelData.key === "watching" ? Theme.accent2
                                                : modelData.key === "favorites" ? "#ff4d6d" : modelData.key === "later" ? "#fbbf24" : modelData.key === "alerts" ? "#38bdf8" : "#4ade80"
                    scale: activeFocus && !Theme.phone ? 1.05 : 1
                    Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }

                    // Phone: the count and the word, the chosen one underlined.
                    Rectangle {
                        visible: !Theme.phone
                        anchors.fill: parent
                        radius: Theme.px(20)
                        color: tile.selected ? Qt.rgba(tile.tint.r, tile.tint.g, tile.tint.b, 0.16) : Theme.panel
                        border.color: tile.activeFocus ? Theme.focus : (tile.selected ? tile.tint : "transparent")
                        border.width: Theme.px(3)
                        Behavior on color { ColorAnimation { duration: Theme.fast } }
                    }
                    Rectangle {
                        visible: Theme.phone
                        anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
                        width: tile.selected ? parent.width * 0.6 : 0; height: Theme.px(4); radius: height / 2
                        color: tile.tint
                        Behavior on width { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
                    }
                    Text {
                        textFormat: Text.PlainText
                        x: Theme.phone ? (parent.width - width) / 2 : Theme.px(28); y: Theme.px(Theme.phone ? 4 : 18)
                        text: modelData.count
                        color: tile.selected || tile.activeFocus ? Theme.text : Theme.dim
                        font.pixelSize: Theme.fs(Theme.phone ? 40 : 52); font.bold: true
                    }
                    Text {
                        textFormat: Text.PlainText
                        visible: !Theme.phone
                        anchors { right: parent.right; rightMargin: Theme.px(26); top: parent.top; topMargin: Theme.px(22) }
                        text: modelData.icon
                        color: tile.tint
                        font.pixelSize: Theme.fs(40); font.bold: true
                    }
                    Text {
                        textFormat: Text.PlainText
                        x: Theme.phone ? (parent.width - width) / 2 : Theme.px(28)
                        width: Theme.phone ? Math.min(implicitWidth, tabRow.tileW + Theme.px(10)) : implicitWidth
                        elide: Text.ElideRight
                        font.pixelSize: Theme.phone ? Theme.fontSmall : Theme.fontNormal
                        fontSizeMode: Theme.phone ? Text.HorizontalFit : Text.FixedSize; minimumPixelSize: 8
                        anchors { bottom: parent.bottom; bottomMargin: Theme.px(18) }
                        text: modelData.label
                        color: tile.selected ? tile.tint : Theme.dim
                        font.bold: tile.selected
                    }

                    onActiveFocusChanged: if (activeFocus) page.tab = modelData.key
                    Keys.onLeftPressed: (event) => {
                        if (index > 0) tabRep.itemAt(index - 1).forceActiveFocus()
                        else event.accepted = false            // to the menu
                    }
                    Keys.onRightPressed: if (index < tabRep.count - 1) tabRep.itemAt(index + 1).forceActiveFocus()
                    Keys.onUpPressed: {
                        if (page.gamesOn) gameTile.forceActiveFocus()
                        else if (accountBtn.visible) accountBtn.forceActiveFocus()
                    }
                    Keys.onDownPressed: page.toGrid()
                    Keys.onReturnPressed: page.toGrid()
                    MouseArea { anchors.fill: parent; onClicked: tile.forceActiveFocus() }
                }
            }
        }
    }

    // ------------------------------------------------------------ posters

    // The tab's titles in rows by kind: films, series, the rest. "A ver"
    // uses wide cards with the picture and how far you got.
    readonly property var sections: {
        if (tab === "alerts") return []
        var by = { movie: [], series: [], other: [] }
        for (var i = 0; i < items.length; ++i) {
            var t = items[i].type
            by[t === "movie" ? "movie" : t === "series" ? "series" : "other"].push(items[i])
        }
        var wide = tab === "watching"
        var out = []
        if (by.movie.length) out.push({ kind: "preset", landscape: wide, items: by.movie, title: I18n.s.movies + "  ·  " + by.movie.length })
        if (by.series.length) out.push({ kind: "preset", landscape: wide, items: by.series, title: I18n.s.series + "  ·  " + by.series.length })
        if (by.other.length) out.push({ kind: "preset", landscape: wide, items: by.other, title: I18n.s.profileOther + "  ·  " + by.other.length })
        return out
    }

    ListView {
        id: grid
        anchors { top: topArea.bottom; topMargin: Theme.px(30); left: parent.left; leftMargin: Theme.px(Theme.phone ? 24 : 52); right: parent.right; bottom: parent.bottom }
        model: page.sections
        clip: true
        spacing: Theme.px(8)
        keyNavigationEnabled: true
        highlightRangeMode: ListView.ApplyRange
        preferredHighlightBegin: 0
        preferredHighlightEnd: height * 0.6
        highlightMoveDuration: Theme.normal
        highlightMoveVelocity: -1
        onModelChanged: currentIndex = Math.max(0, Math.min(currentIndex, count - 1))
        // Leaving the first row upwards goes back to the counters.
        Keys.onUpPressed: {
            if (currentIndex <= 0) tabRep.itemAt(page.tabIndex()).forceActiveFocus()
            else decrementCurrentIndex()
        }
        delegate: CatalogRow {
            width: grid.width
            descriptor: modelData
            items: modelData.items
            title: modelData.title
            focus: ListView.isCurrentItem
        }
    }

    ListView {
        id: alertList
        visible: page.tab === "alerts"
        anchors { top: topArea.bottom; topMargin: Theme.px(24); left: parent.left; leftMargin: Theme.px(60); right: parent.right; rightMargin: Theme.px(60); bottom: parent.bottom }
        model: page.tab === "alerts" ? page.alertRows : []
        clip: true
        spacing: 0
        keyNavigationEnabled: false
        highlightRangeMode: ListView.ApplyRange
        preferredHighlightBegin: Theme.px(40)
        preferredHighlightEnd: height * 0.7
        highlightMoveDuration: Theme.normal
        highlightMoveVelocity: -1
        readonly property int inboxCount: Alerts.inbox.length
        onCountChanged: {
            if (!count) { if (activeFocus || headerItem && headerItem.activeFocus) tabRep.itemAt(page.tabIndex()).forceActiveFocus(); return }
            currentIndex = Math.max(0, Math.min(currentIndex, count - 1))
        }
        function enter() {
            if (!count) return
            currentIndex = Math.max(0, Math.min(currentIndex, count - 1))
            forceActiveFocus()
        }
        Keys.onUpPressed: {
            if (currentIndex > 0) currentIndex--
            else if (inboxCount > 1) headerItem.closeAll.forceActiveFocus()
            else tabRep.itemAt(page.tabIndex()).forceActiveFocus()
        }
        Keys.onDownPressed: if (currentIndex < count - 1) currentIndex++

        // "Fechar todos", over the list, when there is more than one.
        header: Item {
            property alias closeAll: closeAllBtn
            width: alertList.width
            height: alertList.inboxCount > 1 ? Theme.px(70) : 0
            TvButton {
                id: closeAllBtn
                visible: alertList.inboxCount > 1
                anchors { right: parent.right; top: parent.top }
                text: "×  " + I18n.s.notifCloseAll
                onClicked: {
                    Alerts.clear()
                    Theme.nav.toast(I18n.s.notifAllClosed)
                    if (alertList.count) alertList.enter()
                    else tabRep.itemAt(page.tabIndex()).forceActiveFocus()
                }
                Keys.onUpPressed: tabRep.itemAt(page.tabIndex()).forceActiveFocus()
                Keys.onDownPressed: alertList.enter()
            }
        }

        delegate: FocusScope {
            id: row
            required property var modelData
            required property int index
            readonly property var a: modelData.a
            readonly property bool wait: modelData.wait
            readonly property bool lit: ListView.isCurrentItem && alertList.activeFocus
            // The first of each group says which group it is.
            readonly property bool groupStart: index === 0 || (wait && !page.alertRows[index - 1].wait)
            readonly property color tint: wait ? "#38bdf8" : Theme.alertTint(a)
            property int act: 0          // 0 open, 1 close
            focus: ListView.isCurrentItem
            width: alertList.width
            height: (groupStart ? Theme.px(56) : 0) + Theme.px(150)

            Text {
                textFormat: Text.PlainText
                visible: row.groupStart
                y: Theme.px(8)
                text: (row.wait ? I18n.s.alertsWaiting : I18n.s.alertsInbox) + "  ·  "
                      + (row.wait ? Alerts.watching.length : Alerts.inbox.length)
                color: Theme.dim
                font.pixelSize: Theme.fontNormal; font.bold: true
            }
            Item {
                id: line
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: Theme.px(150)
                // A soft light behind the line you are on, no box.
                Rectangle {
                    anchors.fill: parent
                    opacity: row.lit ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Theme.fast } }
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.07) }
                        GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0.0) }
                    }
                }
                // The colour of the kind, down the left edge.
                Rectangle {
                    x: 0; width: Theme.px(4); radius: width / 2
                    anchors { top: parent.top; bottom: parent.bottom; margins: Theme.px(18) }
                    color: row.tint
                    opacity: row.lit ? 1 : 0.5
                }
                Image {
                    id: pic
                    x: Theme.px(24)
                    anchors.verticalCenter: parent.verticalCenter
                    height: Theme.px(120); width: height * 2 / 3
                    source: row.a.poster || ""
                    fillMode: Image.PreserveAspectCrop
                    sourceSize.width: 140
                    asynchronous: true
                }
                Column {
                    anchors { left: pic.right; leftMargin: Theme.px(26); right: acts.left; rightMargin: Theme.px(30); verticalCenter: parent.verticalCenter }
                    spacing: Theme.px(6)
                    Row {
                        spacing: Theme.px(12)
                        Text {
                            textFormat: Text.PlainText
                            text: row.wait ? "⚑  " + row.a.quality
                                           : row.a.kind === "quality" ? I18n.s.alertQualityTitle.replace("%1", row.a.quality)
                                                                      : I18n.s.alertEpisodeTitle
                            color: row.tint
                            font.pixelSize: Theme.fontSmall; font.bold: true
                        }
                        Text {
                            textFormat: Text.PlainText
                            visible: !row.wait && !row.a.read
                            text: "●  " + I18n.s.notifNew
                            color: Theme.danger
                            font.pixelSize: Theme.fontSmall; font.bold: true
                        }
                    }
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        text: row.a.name || ""
                        color: row.lit ? "white" : Theme.text
                        font.pixelSize: Theme.fontLarge; font.bold: true
                        elide: Text.ElideRight
                    }
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        text: row.wait ? I18n.s.notifWaitingFor.replace("%1", row.a.quality).replace("%2", Theme.ago(row.a.added || 0))
                                       : (row.a.kind === "episode" ? Theme.alertDetail(row.a) + "   ·   " : "") + Theme.ago(row.a.at)
                        color: Theme.dim
                        font.pixelSize: Theme.fontSmall
                        elide: Text.ElideRight
                    }
                }
                // Abrir · Fechar: plain words, the chosen one underlined.
                Row {
                    id: acts
                    anchors { right: parent.right; rightMargin: Theme.px(16); verticalCenter: parent.verticalCenter }
                    spacing: Theme.px(40)
                    opacity: row.lit ? 1 : 0.55
                    Repeater {
                        model: [I18n.s.notifOpen, row.wait ? I18n.s.notifCancel : "×  " + I18n.s.notifClose]
                        Item {
                            required property string modelData
                            required property int index
                            readonly property bool on: row.lit && row.act === index
                            width: actText.implicitWidth; height: actText.implicitHeight + Theme.px(12)
                            Text {
                                textFormat: Text.PlainText
                                id: actText
                                text: modelData
                                color: parent.on ? "white" : "#b4b4c4"
                                font.pixelSize: Theme.fontNormal; font.bold: parent.on
                            }
                            Rectangle {
                                anchors { left: parent.left; bottom: parent.bottom }
                                height: Theme.px(3); radius: height / 2
                                width: parent.on ? actText.width : 0
                                color: Theme.accent
                                Behavior on width { NumberAnimation { duration: Theme.fast * 2; easing.type: Easing.OutCubic } }
                            }
                        }
                    }
                }
            }
            Keys.onLeftPressed: (event) => { if (act > 0) act-- ; else event.accepted = false }
            Keys.onRightPressed: if (act < 1) act++
            function activate() {
                if (act === 0) { Theme.nav.openItem(a); return }
                if (wait) {
                    Alerts.setQualityAlert(a, "")
                    Theme.nav.toast(I18n.s.alertRemoved)
                } else {
                    Alerts.remove(a.id, a.kind)
                    Theme.nav.toast(I18n.s.notifClosed)
                }
            }
            Keys.onReturnPressed: activate()
            Keys.onEnterPressed: activate()
        }
    }

    // Nothing here yet: say how to fill it.
    Column {
        visible: page.tab === "alerts" ? alertList.count === 0 : grid.count === 0
        anchors { horizontalCenter: grid.horizontalCenter; top: grid.top; topMargin: Theme.px(80) }
        spacing: Theme.px(14)
        Text {
            textFormat: Text.PlainText
            anchors.horizontalCenter: parent.horizontalCenter
            text: page.tab === "watching" ? "▶" : page.tab === "favorites" ? "♥" : page.tab === "later" ? "◷" : page.tab === "alerts" ? "⚑" : "✓"
            color: page.tabColor
            opacity: 0.6
            font.pixelSize: Theme.fs(90); font.bold: true
        }
        Text {
            textFormat: Text.PlainText
            anchors.horizontalCenter: parent.horizontalCenter
            text: page.tab === "watching" ? I18n.s.profileEmptyWatching
                  : page.tab === "favorites" ? I18n.s.profileEmptyFavorites
                  : page.tab === "later" ? I18n.s.profileEmptyLater
                  : page.tab === "alerts" ? I18n.s.profileEmptyAlerts : I18n.s.profileEmptyWatched
            color: Theme.dim
            font.pixelSize: Theme.fontNormal
        }
    }

    // ------------------------------------------------------------ the games
    readonly property bool gamesOn: Settings.values.gamesOn !== false   // Definições → Jogos
    readonly property var allGames: ["maze"].concat(Games.GAMES)
    function gameTitle(g) { return g === "maze" ? I18n.s.gameName : (I18n.s["game_" + g] || g) }
    function gameRecord(g) {
        return g === "maze" ? (Number(Settings.values.gameBest) || 0) : (Arcade.revision, Settings.values.arcadeBests, Arcade.record(g))
    }
    function playGame(g) {
        gamesPopup.close(false)
        if (g === "maze") gameLayer.open()
        else Theme.nav.playGame(g)
    }

    // Choose a game: one line each, with how to play and the record.
    FocusScope {
        id: gamesPopup
        anchors.fill: parent
        visible: false
        z: 9
        function open() { visible = true; gamesList.forceActiveFocus() }
        function close(back) { visible = false; if (back !== false) gameTile.forceActiveFocus() }
        Keys.onEscapePressed: close()
        Keys.onBackPressed: close()
        Rectangle { anchors.fill: parent; color: "#d00c0d13" }
        MouseArea { anchors.fill: parent; onClicked: gamesPopup.close() }
        Rectangle {
            id: gamesPanel
            anchors.centerIn: parent
            width: Math.min(parent.width - Theme.px(80), Theme.px(980))
            height: Math.min(parent.height - Theme.px(80), gamesHead.height + gamesList.contentHeight + Theme.px(90))
            radius: Theme.px(24)
            color: Theme.panel
            border.color: "#30ffffff"; border.width: 1
            MouseArea { anchors.fill: parent }
            Text {
                textFormat: Text.PlainText
                id: gamesHead
                anchors { left: parent.left; top: parent.top; margins: Theme.px(36) }
                text: I18n.s.gamesTitle
                color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
            }
            ListView {
                id: gamesList
                anchors { left: parent.left; right: parent.right; top: gamesHead.bottom; bottom: parent.bottom
                          leftMargin: Theme.px(20); rightMargin: Theme.px(20); topMargin: Theme.px(18); bottomMargin: Theme.px(24) }
                clip: true
                model: page.allGames
                spacing: Theme.px(6)
                keyNavigationEnabled: true
                delegate: Item {
                    id: gl
                    required property string modelData
                    required property int index
                    readonly property bool lit: ListView.isCurrentItem && gamesList.activeFocus
                    width: gamesList.width
                    height: Theme.px(Theme.phone ? 120 : 104)
                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.px(16)
                        color: gl.lit ? "#2a2a40" : "transparent"
                        border.color: gl.lit ? Theme.focus : "transparent"; border.width: Theme.px(2)
                    }
                    Column {
                        anchors { left: parent.left; leftMargin: Theme.px(20); right: recCol.left; rightMargin: Theme.px(20); verticalCenter: parent.verticalCenter }
                        spacing: Theme.px(4)
                        Text {
                            textFormat: Text.PlainText
                            text: page.gameTitle(gl.modelData)
                            color: Theme.text; font.pixelSize: Theme.fontNormal; font.bold: true
                        }
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            text: gl.modelData === "maze" ? I18n.s.gameHintShort : (I18n.s["gameHow_" + gl.modelData] || "")
                            color: Theme.dim; font.pixelSize: Theme.fs(17)
                            wrapMode: Text.WordWrap; maximumLineCount: 2; elide: Text.ElideRight
                        }
                    }
                    Column {
                        id: recCol
                        anchors { right: parent.right; rightMargin: Theme.px(20); verticalCenter: parent.verticalCenter }
                        Text {
                            textFormat: Text.PlainText
                            anchors.right: parent.right
                            text: I18n.s.gameRecord
                            color: Theme.dim; font.pixelSize: Theme.fs(16)
                        }
                        Text {
                            textFormat: Text.PlainText
                            anchors.right: parent.right
                            text: page.gameRecord(gl.modelData).toLocaleString(Qt.locale(), "f", 0)
                            color: "#fbbf24"; font.pixelSize: Theme.fs(30); font.bold: true
                        }
                    }
                    MouseArea { anchors.fill: parent; onClicked: page.playGame(gl.modelData) }
                }
                Keys.onReturnPressed: page.playGame(page.allGames[currentIndex])
                Keys.onEnterPressed: page.playGame(page.allGames[currentIndex])
            }
        }
    }

    // ------------------------------------------------------------ the game
    FocusScope {
        id: gameLayer
        anchors.fill: parent
        visible: false
        z: 10
        function open() { visible = true; forceActiveFocus() }
        function close() { visible = false; (Theme.phone ? page : gameTile).forceActiveFocus() }

        Rectangle { anchors.fill: parent; color: Theme.bg }
        MouseArea { anchors.fill: parent }   // nothing underneath
        Column {
            anchors.centerIn: parent
            spacing: Theme.px(12)
            // Level, lives, score and record; under it, the bones left.
            Item {
                width: profileGame.width; height: Theme.px(56)
                Row {
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    spacing: Theme.px(18)
                    Text { textFormat: Text.PlainText; text: I18n.s.gameName; color: Theme.dim; font.pixelSize: Theme.fontNormal; anchors.verticalCenter: parent.verticalCenter }
                    Text {
                        textFormat: Text.PlainText
                        text: I18n.s.gameLevel.replace("%1", profileGame.level).replace("!", "")
                        color: "#fbbf24"; font.pixelSize: Theme.fs(38); font.bold: true
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.px(6)
                        Repeater {
                            model: 3
                            Image {
                                source: "qrc:/PrivaTV/assets/jimmy-logo-small.png"
                                width: Theme.px(34); height: width; smooth: true; sourceSize.width: 68; sourceSize.height: 68
                                opacity: index < profileGame.lives ? 1 : 0.15
                            }
                        }
                    }
                }
                Row {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    spacing: Theme.px(28)
                    Column {
                        Text { textFormat: Text.PlainText; anchors.right: parent.right; text: I18n.s.gamePoints; color: Theme.dim; font.pixelSize: Theme.fs(16) }
                        Text { textFormat: Text.PlainText; anchors.right: parent.right; text: profileGame.score; color: Theme.text; font.pixelSize: Theme.fs(32); font.bold: true }
                    }
                    Column {
                        Text { textFormat: Text.PlainText; anchors.right: parent.right; text: I18n.s.gameRecord; color: Theme.dim; font.pixelSize: Theme.fs(16) }
                        Text {
                            textFormat: Text.PlainText
                            anchors.right: parent.right
                            text: Math.max(profileGame.best, profileGame.score)
                            color: profileGame.score > profileGame.best && profileGame.best > 0 ? "#fbbf24" : Theme.accent2
                            font.pixelSize: Theme.fs(32); font.bold: true
                        }
                    }
                }
            }
            Rectangle {
                width: profileGame.width; height: Theme.px(8); radius: height / 2
                color: Theme.panel
                Rectangle {
                    height: parent.height; radius: parent.radius
                    width: parent.width * (profileGame.total > 0 ? 1 - profileGame.remaining / profileGame.total : 0)
                    color: "#f5ecd9"
                    Behavior on width { NumberAnimation { duration: 200 } }
                }
            }
            Item {
                width: profileGame.width; height: profileGame.height
                LoadingGame {
                    id: profileGame
                    active: gameLayer.visible
                    width: Math.min(gameLayer.width - Theme.px(80), (gameLayer.height - Theme.px(230)) * cols / rows)
                    height: width * rows / cols
                }
                // Before the first arrow: what to do.
                Rectangle {
                    anchors.centerIn: parent
                    width: Theme.px(620); height: startCol.height + Theme.px(56)
                    radius: Theme.px(24)
                    color: "#ee101119"
                    border.color: "#fbbf24"; border.width: Theme.px(3)
                    visible: opacity > 0
                    opacity: !profileGame.played ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Theme.normal } }
                    Column {
                        id: startCol
                        anchors.centerIn: parent
                        width: parent.width - Theme.px(60)
                        spacing: Theme.px(10)
                        AnimatedSprite {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: Theme.px(120); height: width
                            source: "qrc:/PrivaTV/assets/jimmy-run.png"
                            frameWidth: 128; frameHeight: 128
                            frameCount: 48; frameRate: 16
                            interpolate: false
                            running: gameLayer.visible
                        }
                        Text {
                            textFormat: Text.PlainText
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: I18n.s.gameLevel.replace("%1", profileGame.level).replace("!", "")
                            color: "#fbbf24"; font.pixelSize: Theme.fs(44); font.bold: true
                        }
                        Text {
                            textFormat: Text.PlainText
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: I18n.s.gameStartProfile
                            color: Theme.text; font.pixelSize: Theme.fontNormal; font.bold: true
                        }
                        Text {
                            textFormat: Text.PlainText
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            text: I18n.s.gameRules
                            color: Theme.dim; font.pixelSize: Theme.fontSmall
                        }
                    }
                }
            }
            Text {
                textFormat: Text.PlainText
                text: I18n.s.gameHintProfile
                color: Theme.dim; font.pixelSize: Theme.fontSmall
            }
        }
        // Phone: the arrows on the screen (no OK: the maze needs none).
        TouchPad {
            anchors.fill: parent
            visible: System.touchScreen
            showOk: false
            onDown: (bit) => {
                if (bit === Games.LEFT) profileGame.turn(-1, 0)
                else if (bit === Games.RIGHT) profileGame.turn(1, 0)
                else if (bit === Games.UP) profileGame.turn(0, -1)
                else if (bit === Games.DOWN) profileGame.turn(0, 1)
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
