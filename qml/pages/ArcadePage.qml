import QtQuick
import PrivaTV
import PrivaTV.Core
import "../games/Games.js" as Games

// Jimmy's arcade: four games played with the arrows, a ranking for each
// one every month, and the month's prize (config/public, if there is one)
// for whoever is first at the end of it. Any game in the ranking can be
// watched again (OK on the name). Also: the contest rules, the sponsor
// (shown as such) and a way to support the app.
FocusScope {
    id: page

    readonly property var games: Games.GAMES
    property int current: 0
    readonly property string game: games[current]
    property string shownMonth: Arcade.month        // this month or the one before
    readonly property bool pastMonth: shownMonth !== Arcade.month
    property var boards: ({})       // "<month>_<game>" -> rows
    property var mines: ({})        // game -> {score, rank}
    property var lastWinners: []
    property bool loading: false
    property var records: ({})      // game -> best ever on this box (ranking off)
    readonly property bool ranked: Arcade.rankingOn

    readonly property var rows: boards[shownMonth + "_" + game] || []
    readonly property var winnerOfShown: lastWinners.filter(function(w) { return w.game === page.game })[0] || null

    function tintOf(g) { return g === "voa" ? "#a78bfa" : g === "corre" ? "#38bdf8" : g === "chuva" ? "#f472b6" : "#7dd3fc" }
    function monthName(m) {
        var n = Number(String(m).split("-")[1]) - 1
        var name = Qt.locale().standaloneMonthName(n, Locale.LongFormat)
        return name.charAt(0).toUpperCase() + name.slice(1)
    }
    function fmt(n) { return Number(n || 0).toLocaleString(Qt.locale(), "f", 0) }
    readonly property var cfg: Arcade.config
    readonly property string prize: cfg.prize || ""

    // The buttons at the top, left to right (only the ones shown).
    function headerBtns() {
        return [rulesBtn, sponsorBtn, supportBtn, nameBtn].filter(function(b) { return b.visible })
    }
    function headerMove(from, d) {
        var l = headerBtns(), i = l.indexOf(from) + d
        if (i >= 0 && i < l.length) { l[i].forceActiveFocus(); return true }
        return false
    }
    function esc(t) { return String(t || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;") }
    function showRules() {
        notice.show({
            title: I18n.s.arcadeRulesTitle,
            body: I18n.s.arcadeRulesText
                .replace("%1", esc(cfg.organizer || I18n.s.arcadeOrganizerDefault))
                .replace("%2", prize ? I18n.s.arcadeRulesPrize.replace("%1", "<b>" + esc(prize) + "</b>") : I18n.s.arcadeRulesNoPrize)
                .replace("%3", esc(cfg.contact || I18n.s.arcadeContactDefault))
                .replace(/\n/g, "<br>"),
            note: I18n.s.arcadeRulesUpdated.replace("%1", page.monthName(Arcade.month))
        })
    }
    function showSponsor() {
        notice.show({
            tag: I18n.s.sponsorTag, title: cfg.sponsorName,
            body: esc(cfg.sponsorText || ""),
            note: I18n.s.sponsorNote,
            qrUrl: cfg.sponsorUrl || "", qrCaption: I18n.s.qrScanMore
        })
    }
    function showSupport() {
        notice.show({
            title: I18n.s.supportTitle,
            body: esc(cfg.supportText || I18n.s.supportTextDefault)
                  + "<br><br><b>" + esc(I18n.s.supportNoPiracyTitle) + "</b><br>" + esc(I18n.s.supportNoPiracy)
                  + (cfg.supportMbway ? "<br><br><b>MB WAY:</b>  " + esc(cfg.supportMbway) : ""),
            note: I18n.s.supportDisclaimer,
            qrUrl: cfg.supportUrl || "", qrCaption: I18n.s.qrScanSupport,
            openUrl: cfg.supportUrl || "", openLabel: I18n.s.supportOpen
        })
    }

    function load(fresh) {
        var r = {}
        for (var j = 0; j < games.length; ++j) r[games[j]] = Arcade.record(games[j])
        records = r
        if (!Arcade.rankingOn) return
        for (var i = 0; i < games.length; ++i) (function(g) {
            Arcade.top(g, page.shownMonth, 10, fresh, function(rows) {
                var b = Object.assign({}, page.boards); b[page.shownMonth + "_" + g] = rows; page.boards = b
            })
            if (page.shownMonth !== Arcade.month)
                Arcade.top(g, Arcade.month, 10, fresh, function(rows) {
                    var b = Object.assign({}, page.boards); b[Arcade.month + "_" + g] = rows; page.boards = b
                })
            Arcade.mine(g, function(m) { var x = Object.assign({}, page.mines); x[g] = m; page.mines = x })
        })(games[i])
        Arcade.winners(Arcade.lastMonth, function(w) { page.lastWinners = w })
    }
    Component.onCompleted: { load(false); cards.itemAt(0).forceActiveFocus() }
    // Back from a game: the new scores.
    onVisibleChanged: if (visible) load(false)
    Connections { target: Arcade; function onChanged() { page.load(false) } }
    // Ranking turned off while on the page: focus cannot stay on its buttons.
    onRankedChanged: if (!ranked && !cards.itemAt(current).activeFocus) cards.itemAt(current).forceActiveFocus()

    // Someone's game, watched again.
    function watch(row) {
        Arcade.replay(shownMonth, game, row.uid, function(r) {
            if (!r.ok) { Theme.nav.toast(I18n.s.arcadeNoReplay); return }
            r.name = row.name
            Theme.nav.playGame(page.game, r)
        })
    }
    // Admin: check the game plays back to its score, then give the prize.
    function giveVerified(row) {
        Theme.nav.toast(I18n.s.arcadeChecking)
        Arcade.replay(shownMonth, game, row.uid, function(r) {
            if (!r.ok) { Theme.nav.toast(I18n.s.arcadeNoReplay); return }
            // Everyone plays the month's course: another one cannot win.
            if (Number(r.seed) !== Games.monthSeed(page.shownMonth, page.game)) { Theme.nav.toast(I18n.s.arcadeCheckCourse); return }
            var end = Games.simulate(page.game, Number(r.seed), r.inputs, Number(r.ticks))
            if (end.score !== Number(row.score)) {
                Theme.nav.toast(I18n.s.arcadeCheckFailed.replace("%1", page.fmt(end.score)).replace("%2", page.fmt(row.score)))
                return
            }
            Arcade.award(page.shownMonth, page.game, row.uid, row.name, Number(row.score), function(res) {
                Theme.nav.toast(res.ok ? I18n.s.arcadeAwarded.replace("%1", row.name)
                                       : res.error === "done" ? I18n.s.arcadeAlreadyAwarded : I18n.s.arcadeAwardFailed)
                if (res.ok) Arcade.winners(Arcade.lastMonth, function(w) { page.lastWinners = w })
            })
        })
    }

    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0.0; color: "#1a1035" }
            GradientStop { position: 0.45; color: Theme.bg }
        }
    }

    // ------------------------------------------------------------ header
    Item {
        id: header
        x: Theme.px(Theme.phone ? 24 : 60); y: Theme.px(44)
        width: parent.width - Theme.px(Theme.phone ? 48 : 120)
        height: Theme.phone ? prizeCol.y + (prizeCol.visible ? prizeCol.height : 0) : Theme.px(190)

        JimmyDog {
            id: headDog
            size: Theme.px(Theme.phone ? 80 : 96)
            y: Theme.px(10)
            running: true
        }
        Column {
            id: headCol
            anchors { left: headDog.right; leftMargin: Theme.px(24); top: parent.top }
            width: Theme.phone ? header.width - headDog.width - Theme.px(24) : implicitWidth
            spacing: Theme.px(6)
            Text { textFormat: Text.PlainText; text: I18n.s.arcadeTitle; color: Theme.text; font.pixelSize: Theme.phone ? Theme.fontTitle * 0.8 : Theme.fontTitle; font.bold: true }
            Text {
                textFormat: Text.PlainText
                width: Theme.phone ? parent.width : implicitWidth
                wrapMode: Theme.phone ? Text.WordWrap : Text.NoWrap
                text: page.ranked ? I18n.s.arcadeSubtitle : I18n.s.arcadeSubtitleLocal
                color: Theme.dim; font.pixelSize: Theme.fontNormal
            }
            Row {
                spacing: Theme.px(10)
                TvButton {
                    id: rulesBtn
                    visible: page.ranked
                    implicitHeight: Theme.px(48)
                    text: I18n.s.arcadeRules
                    onClicked: page.showRules()
                    Keys.onRightPressed: page.headerMove(rulesBtn, 1)
                    Keys.onLeftPressed: (event) => { event.accepted = false }
                    Keys.onDownPressed: cards.itemAt(page.current).forceActiveFocus()
                }
                TvButton {
                    id: sponsorBtn
                    visible: Arcade.sponsored
                    implicitHeight: Theme.px(48)
                    text: I18n.s.sponsorBy.replace("%1", page.cfg.sponsorName || "")
                    onClicked: page.showSponsor()
                    Keys.onRightPressed: page.headerMove(sponsorBtn, 1)
                    Keys.onLeftPressed: page.headerMove(sponsorBtn, -1)
                    Keys.onDownPressed: cards.itemAt(page.current).forceActiveFocus()
                }
                TvButton {
                    id: supportBtn
                    visible: Arcade.canSupport
                    implicitHeight: Theme.px(48)
                    text: "♥  " + I18n.s.supportTitle
                    onClicked: page.showSupport()
                    Keys.onRightPressed: page.headerMove(supportBtn, 1)
                    Keys.onLeftPressed: page.headerMove(supportBtn, -1)
                    Keys.onDownPressed: cards.itemAt(page.current).forceActiveFocus()
                }
            }
        }
        // The prize of the month and the time left.
        Column {
            id: prizeCol
            visible: page.ranked
            // TV: top right; phone: under the title, full width.
            x: Theme.phone ? 0 : parent.width - width
            y: Theme.phone ? Math.max(headDog.y + headDog.height, headCol.height) + Theme.px(16) : 0
            spacing: Theme.px(4)
            Text {
                textFormat: Text.PlainText
                anchors.right: Theme.phone ? undefined : parent.right
                text: (page.prize ? I18n.s.arcadePrizeOf : I18n.s.arcadeRankingOf).replace("%1", page.monthName(Arcade.month))
                color: "#fbbf24"; font.pixelSize: Theme.fontSmall; font.bold: true
                font.letterSpacing: Theme.px(1)
            }
            Row {
                anchors.right: Theme.phone ? undefined : parent.right
                spacing: Theme.px(14)
                Text {
                    textFormat: Text.PlainText
                    anchors.baseline: daysText.baseline
                    text: page.prize || I18n.s.arcadeGlory
                    color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
                    width: Math.min(implicitWidth, page.width * (Theme.phone ? 0.5 : 0.32))
                    elide: Text.ElideRight
                }
                Text {
                    textFormat: Text.PlainText
                    id: daysText
                    text: Arcade.daysLeft === 1 ? I18n.s.arcadeLastDay : I18n.s.arcadeDaysLeft.replace("%1", Arcade.daysLeft)
                    color: Theme.accent2; font.pixelSize: Theme.fontLarge; font.bold: true
                }
            }
            Row {
                anchors.right: Theme.phone ? undefined : parent.right
                spacing: Theme.px(6)
                Text {
                    textFormat: Text.PlainText
                    anchors.verticalCenter: parent.verticalCenter
                    text: Arcade.online ? I18n.s.arcadePlayingAs : I18n.s.arcadeGuest
                    color: Theme.dim; font.pixelSize: Theme.fontSmall
                }
                TvButton {
                    id: nameBtn
                    visible: Arcade.online
                    implicitHeight: Theme.px(48)
                    text: Arcade.playerName + "  ✎"
                    onClicked: nameLayer.open()
                    Keys.onDownPressed: cards.itemAt(page.current).forceActiveFocus()
                    Keys.onLeftPressed: (event) => { if (!page.headerMove(nameBtn, -1)) event.accepted = false }
                }
            }
        }
    }

    // ------------------------------------------------------------ the games
    // TV: the four in a line; phone: two by two.
    Grid {
        id: cardRow
        anchors { left: parent.left; leftMargin: Theme.px(Theme.phone ? 24 : 60); top: header.bottom; topMargin: Theme.px(26) }
        columns: Theme.phone ? 2 : 4
        spacing: Theme.px(30)
        rowSpacing: Theme.px(Theme.phone ? 24 : 30)
        Repeater {
            id: cards
            model: page.games
            FocusScope {
                id: card
                required property string modelData
                required property int index
                readonly property var topRows: page.boards[Arcade.month + "_" + modelData] || []
                readonly property var mine: page.mines[modelData] || null
                width: Theme.phone ? (page.width - Theme.px(48) - Theme.px(30)) / 2
                                   : (page.width - Theme.px(120) - Theme.px(30) * 3) / 4
                height: Theme.phone ? art.height + nameCol.height + Theme.px(20) : Theme.px(300)
                onActiveFocusChanged: if (activeFocus) page.current = index

                Rectangle {
                    id: art
                    width: parent.width; height: Theme.phone ? width * 0.8 : Theme.px(190)
                    radius: Theme.px(18)
                    clip: true
                    scale: card.activeFocus ? 1.05 : 1
                    Behavior on scale { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: card.modelData === "voa" ? "#4c1d95" : card.modelData === "corre" ? "#0369a1"
                                                             : card.modelData === "chuva" ? "#831843" : "#e0f2fe" }
                        GradientStop { position: 1.0; color: card.modelData === "voa" ? "#f97316" : card.modelData === "corre" ? "#22c55e"
                                                             : card.modelData === "chuva" ? "#2e1065" : "#94a3b8" }
                    }
                    // A little of each game.
                    Item {
                        anchors.fill: parent
                        Rectangle {   // voa: a trunk with a gap
                            visible: card.modelData === "voa"
                            x: parent.width * 0.68; width: parent.width * 0.13; height: parent.height * 0.32; color: "#7c4a21"
                        }
                        Rectangle {
                            visible: card.modelData === "voa"
                            x: parent.width * 0.68; y: parent.height * 0.68; width: parent.width * 0.13; height: parent.height * 0.32; color: "#7c4a21"
                        }
                        Rectangle {   // corre: a red hydrant
                            visible: card.modelData === "corre"
                            x: parent.width * 0.72; y: parent.height * 0.58; width: parent.width * 0.07; height: parent.height * 0.3; radius: Theme.px(4); color: "#dc2626"
                        }
                        Rectangle {
                            visible: card.modelData === "corre"
                            y: parent.height * 0.86; width: parent.width; height: parent.height * 0.14; color: "#a16207"
                        }
                        Slipper { visible: card.modelData === "chuva"; size: Theme.px(56); x: parent.width * 0.72; y: Theme.px(22); rotation: 30 }
                        Bone { visible: card.modelData === "chuva" || card.modelData === "corre"; gold: card.modelData === "chuva"; size: Theme.px(52); x: parent.width * 0.5; y: Theme.px(30); rotation: -20 }
                        Repeater {    // neve: trees
                            model: card.modelData === "neve" ? 3 : 0
                            Rectangle {
                                required property int index
                                x: parent.width * (0.55 + index * 0.14); y: parent.height * (0.18 + (index % 2) * 0.4)
                                width: Theme.px(46); height: width; radius: width / 2; color: "#166534"; border.color: "#052e16"; border.width: Theme.px(3)
                            }
                        }
                        JimmyDog {
                            size: Theme.px(86)
                            x: parent.width * 0.12; y: parent.height * (card.modelData === "voa" ? 0.3 : 0.42)
                            running: card.activeFocus
                            tilt: card.modelData === "voa" ? -1 : 0
                        }
                    }
                    Rectangle {
                        anchors.fill: parent
                        radius: parent.radius
                        color: "transparent"
                        border.width: Theme.px(4); border.color: Theme.focus
                        opacity: card.activeFocus ? 1 : 0
                    }
                }
                Column {
                    id: nameCol
                    anchors { top: art.bottom; topMargin: Theme.px(14); left: parent.left; right: parent.right }
                    spacing: Theme.px(4)
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        elide: Text.ElideRight
                        text: I18n.s["game_" + card.modelData]
                        color: card.activeFocus ? "white" : Theme.text
                        font.pixelSize: Theme.phone ? Theme.fontNormal * 1.1 : Theme.fontLarge * 0.9; font.bold: true
                    }
                    Text { textFormat: Text.PlainText;   // ranking off: the record of this box
                        visible: !page.ranked
                        width: parent.width
                        elide: Text.ElideRight
                        text: page.records[card.modelData] ? I18n.s.arcadeRecord.replace("%1", page.fmt(page.records[card.modelData]))
                                                           : I18n.s.arcadeNeverPlayed
                        color: page.records[card.modelData] ? "#fbbf24" : Theme.dim; font.pixelSize: Theme.fontSmall
                        font.bold: !!page.records[card.modelData]
                    }
                    Text {
                        visible: page.ranked
                        width: parent.width
                        elide: Text.ElideRight
                        text: card.topRows.length ? "<font color='#fbbf24'>1.º</font> " + page.esc(card.topRows[0].name) + "  ·  " + page.fmt(card.topRows[0].score)
                                              : I18n.s.arcadeNobodyYet
                        textFormat: Text.StyledText
                        color: Theme.text; font.pixelSize: Theme.fontSmall
                    }
                    Text {
                        textFormat: Text.PlainText
                        visible: page.ranked
                        width: parent.width
                        elide: Text.ElideRight
                        text: !card.mine || !card.mine.score ? I18n.s.arcadeNotPlayed
                              : I18n.s.arcadeYou.replace("%1", page.fmt(card.mine.score))
                                + (card.mine.rank ? "  ·  " + card.mine.rank + ".º" : "")
                        color: Theme.dim; font.pixelSize: Theme.fontSmall
                    }
                }

                Keys.onLeftPressed: (event) => { if (index > 0) cards.itemAt(index - 1).forceActiveFocus(); else event.accepted = false }
                Keys.onRightPressed: if (index < cards.count - 1) cards.itemAt(index + 1).forceActiveFocus()
                Keys.onUpPressed: { var h = page.headerBtns(); if (h.length) h[0].forceActiveFocus() }
                Keys.onDownPressed: if (page.ranked) monthBtn.forceActiveFocus()
                MouseArea { anchors.fill: parent; onClicked: Theme.nav.playGame(card.modelData) }
                Keys.onReturnPressed: Theme.nav.playGame(modelData)
                Keys.onEnterPressed: Theme.nav.playGame(modelData)
            }
        }
    }

    // ------------------------------------------------------------ ranking
    Item {
        id: boardArea
        visible: page.ranked
        anchors { left: parent.left; leftMargin: Theme.px(Theme.phone ? 24 : 60); top: cardRow.bottom; topMargin: Theme.px(26); bottom: parent.bottom }
        width: Theme.phone ? parent.width - Theme.px(48) : (parent.width - Theme.px(120)) * 0.6

        Row {
            id: boardHead
            spacing: Theme.px(20)
            Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.s.arcadeRanking.replace("%1", page.monthName(page.shownMonth)) + "  ·  " + I18n.s["game_" + page.game]
                color: page.tintOf(page.game); font.pixelSize: Theme.fontNormal; font.bold: true
            }
            TvButton {
                id: monthBtn
                implicitHeight: Theme.px(50)
                text: page.pastMonth ? "‹  " + page.monthName(Arcade.month) : "‹  " + page.monthName(Arcade.lastMonth)
                onClicked: { page.shownMonth = page.pastMonth ? Arcade.month : Arcade.lastMonth; page.load(false) }
                Keys.onUpPressed: cards.itemAt(page.current).forceActiveFocus()
                Keys.onDownPressed: if (board.count) { board.currentIndex = 0; board.forceActiveFocus() }
                Keys.onLeftPressed: (event) => { event.accepted = false }
            }
        }
        // Who won that month (past months).
        Text {
            textFormat: Text.PlainText
            id: winnerLine
            anchors { top: boardHead.bottom; topMargin: Theme.px(2) }
            visible: page.pastMonth
            text: page.winnerOfShown ? "🏆  " + I18n.s.arcadeWinnerWas.replace("%1", page.winnerOfShown.name).replace("%2", page.fmt(page.winnerOfShown.score))
                                     : I18n.s.arcadeNoWinnerYet
            color: "#fbbf24"; font.pixelSize: Theme.fontSmall; font.bold: true
        }

        ListView {
            id: board
            anchors { top: page.pastMonth ? winnerLine.bottom : boardHead.bottom; topMargin: Theme.px(10); left: parent.left; right: parent.right; bottom: parent.bottom }
            model: page.rows
            clip: true
            keyNavigationEnabled: true
            highlightRangeMode: ListView.ApplyRange
            preferredHighlightBegin: 0; preferredHighlightEnd: height * 0.8
            highlightMoveDuration: Theme.normal
            Keys.onUpPressed: { if (currentIndex > 0) currentIndex--; else monthBtn.forceActiveFocus() }
            delegate: FocusScope {
                id: line
                required property var modelData
                required property int index
                readonly property bool lit: ListView.isCurrentItem && board.activeFocus
                // Admin, a past month, nobody given the prize yet: the prize.
                readonly property bool canAward: Arcade.isAdmin && page.pastMonth && !page.winnerOfShown
                property int act: 0
                focus: ListView.isCurrentItem
                width: board.width
                height: Theme.px(62)
                Rectangle {
                    anchors.fill: parent
                    opacity: line.lit ? 1 : 0
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.08) }
                        GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0) }
                    }
                }
                // 1, 2, 3 in gold, silver and bronze.
                Rectangle {
                    id: medal
                    x: Theme.px(10)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.px(42); height: width; radius: width / 2
                    color: line.index === 0 ? "#fbbf24" : line.index === 1 ? "#cbd5e1" : line.index === 2 ? "#d97706" : "transparent"
                    Text {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        text: line.index + 1
                        color: line.index < 3 ? "#111" : Theme.dim
                        font.pixelSize: Theme.fontSmall; font.bold: true
                    }
                }
                Text {
                    textFormat: Text.PlainText
                    anchors { left: medal.right; leftMargin: Theme.px(18); verticalCenter: parent.verticalCenter }
                    width: parent.width * 0.42
                    elide: Text.ElideRight
                    text: line.modelData.name + (line.modelData.me ? "  ·  " + I18n.s.arcadeMe : "")
                    color: line.modelData.me ? Theme.accent2 : line.lit ? "white" : Theme.text
                    font.pixelSize: Theme.fontNormal; font.bold: line.index < 3 || line.modelData.me
                }
                Text {
                    textFormat: Text.PlainText
                    anchors { right: scoreText.left; rightMargin: Theme.px(26); verticalCenter: parent.verticalCenter }
                    text: (line.modelData.won ? "★ " : "") + I18n.s.arcadeLevelShort.replace("%1", line.modelData.level)
                    color: line.modelData.won ? "#fbbf24" : Theme.dim; font.pixelSize: Theme.fontSmall
                }
                Text {
                    textFormat: Text.PlainText
                    id: scoreText
                    anchors { right: acts.left; rightMargin: Theme.px(26); verticalCenter: parent.verticalCenter }
                    text: page.fmt(line.modelData.score)
                    color: line.index === 0 ? "#fbbf24" : Theme.text
                    font.pixelSize: Theme.fontNormal; font.bold: true
                }
                // ▶ watch the game · (admin) give the prize
                Row {
                    id: acts
                    anchors { right: parent.right; rightMargin: Theme.px(10); verticalCenter: parent.verticalCenter }
                    spacing: Theme.px(24)
                    opacity: line.lit ? 1 : 0.0
                    Repeater {
                        model: line.canAward ? ["▶ " + I18n.s.arcadeWatch, "🏆 " + I18n.s.arcadeGive] : ["▶ " + I18n.s.arcadeWatch]
                        Item {
                            required property string modelData
                            required property int index
                            readonly property bool on: line.lit && line.act === index
                            width: t.implicitWidth; height: t.implicitHeight + Theme.px(10)
                            Text { textFormat: Text.PlainText; id: t; text: modelData; color: parent.on ? "white" : "#b4b4c4"; font.pixelSize: Theme.fontSmall; font.bold: parent.on }
                            Rectangle {
                                anchors.bottom: parent.bottom
                                height: Theme.px(3); radius: height / 2
                                width: parent.on ? t.width : 0; color: Theme.accent
                                Behavior on width { NumberAnimation { duration: Theme.fast * 2 } }
                            }
                        }
                    }
                }
                Keys.onRightPressed: if (canAward && act < 1) act++
                Keys.onLeftPressed: (event) => { if (act > 0) act--; else event.accepted = false }
                Keys.onReturnPressed: act === 1 ? page.giveVerified(modelData) : page.watch(modelData)
                Keys.onEnterPressed: act === 1 ? page.giveVerified(modelData) : page.watch(modelData)
            }
        }
        Text {
            textFormat: Text.PlainText
            visible: board.count === 0
            anchors { top: boardHead.bottom; topMargin: Theme.px(40); left: parent.left; leftMargin: Theme.px(10) }
            width: parent.width * 0.9
            wrapMode: Text.WordWrap
            text: Arcade.limited ? I18n.s.arcadeLimited
                  : !Accounts.loginAvailable ? I18n.s.arcadeNoCloud
                  : page.pastMonth ? I18n.s.arcadeEmptyPast : I18n.s.arcadeEmpty
            color: Theme.dim; font.pixelSize: Theme.fontNormal
        }
    }

    // Ranking off: the records stay on this box.
    Text {
        textFormat: Text.PlainText
        visible: !page.ranked && y + height < page.height      // (left out where there is no room)
        anchors { left: parent.left; leftMargin: Theme.px(Theme.phone ? 24 : 60); right: parent.right; rightMargin: Theme.px(Theme.phone ? 24 : 60)
                  top: cardRow.bottom; topMargin: Theme.px(40) }
        wrapMode: Text.WordWrap
        text: I18n.s.arcadeLocalHint
        color: Theme.dim; font.pixelSize: Theme.fontNormal
        lineHeight: 1.2
    }

    // ------------------------------------------------------------ side
    Column {
        visible: page.ranked && !Theme.phone
        anchors { left: boardArea.right; leftMargin: Theme.px(50); right: parent.right; rightMargin: Theme.px(60); top: boardArea.top }
        spacing: Theme.px(12)
        Text {
            textFormat: Text.PlainText
            text: I18n.s.arcadeWinnersOf.replace("%1", page.monthName(Arcade.lastMonth))
            color: Theme.dim; font.pixelSize: Theme.fontSmall; font.bold: true
        }
        Repeater {
            model: page.games
            Row {
                required property string modelData
                readonly property var w: page.lastWinners.filter(function(x) { return x.game === modelData })[0] || null
                spacing: Theme.px(12)
                Rectangle { anchors.verticalCenter: parent.verticalCenter; width: Theme.px(10); height: width; radius: width / 2; color: page.tintOf(parent.modelData) }
                Text {
                    textFormat: Text.PlainText
                    text: I18n.s["game_" + parent.modelData] + ":  " + (parent.w ? "🏆 " + parent.w.name + "  ·  " + page.fmt(parent.w.score) : "—")
                    color: parent.w ? Theme.text : Theme.dim; font.pixelSize: Theme.fontSmall
                }
            }
        }
        Item { width: 1; height: Theme.px(12) }
        Text {
            textFormat: Text.PlainText
            visible: Arcade.prizes > 0
            text: "🎁  " + I18n.s.arcadePrizesWon.replace("%1", Arcade.prizes)
            color: "#4ade80"; font.pixelSize: Theme.fontNormal; font.bold: true
        }
        Text {
            textFormat: Text.PlainText
            width: parent.width
            wrapMode: Text.WordWrap
            text: I18n.s.arcadeHowPrize
            color: Theme.dim; font.pixelSize: Theme.fs(18)
            lineHeight: 1.15
        }
        Text {
            textFormat: Text.PlainText
            visible: Arcade.isAdmin
            width: parent.width
            wrapMode: Text.WordWrap
            text: "◆  " + I18n.s.arcadeAdminHint
            color: "#fbbf24"; font.pixelSize: Theme.fs(18)
        }
    }

    // ------------------------------------------------------------ the name
    FocusScope {
        id: nameLayer
        anchors.fill: parent
        visible: false
        z: 20
        function open() { visible = true; nameField.value = Arcade.playerName; diceBtn.forceActiveFocus() }
        function close() { visible = false; nameBtn.forceActiveFocus() }
        Rectangle { anchors.fill: parent; color: "#e6000000" }
        Column {
            anchors.centerIn: parent
            width: Math.min(parent.width - Theme.px(40), Theme.px(900))
            spacing: Theme.px(18)
            Text { textFormat: Text.PlainText; text: I18n.s.arcadeNameTitle; color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true }
            Text { textFormat: Text.PlainText; width: parent.width; wrapMode: Text.WordWrap; text: I18n.s.arcadeNameHint; color: Theme.dim; font.pixelSize: Theme.fontSmall }
            TextRow {
                id: nameField
                width: parent.width
                label: I18n.s.arcadeNameLabel
                onSaved: (t) => { if (!Arcade.setPlayerName(t)) Theme.nav.toast(I18n.s.arcadeNameBad) }
                Keys.onDownPressed: diceBtn.forceActiveFocus()
            }
            Row {
                spacing: Theme.px(24)
                TvButton {
                    id: diceBtn
                    text: "🎲  " + I18n.s.arcadeNameRandom
                    onClicked: { var n = Arcade.randomName(); Arcade.setPlayerName(n); nameField.value = n }
                    KeyNavigation.right: doneBtn
                    Keys.onUpPressed: nameField.forceActiveFocus()
                }
                TvButton {
                    id: doneBtn
                    primary: true
                    text: I18n.s.arcadeNameDone
                    onClicked: nameLayer.close()
                    KeyNavigation.left: diceBtn
                    Keys.onUpPressed: nameField.forceActiveFocus()
                }
            }
        }
        Keys.onEscapePressed: close()
        Keys.onBackPressed: close()
    }

    NoticeDialog { id: notice }
}
