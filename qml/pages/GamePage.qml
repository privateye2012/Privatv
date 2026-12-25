import QtQuick
import PrivaTV
import PrivaTV.Core

import "../games/Games.js" as Games

// One game of the arcade, on the whole screen: how to play, the game, a
// pause (Back), and at the end the score (sent to the month's ranking).
// With `replay` it plays back someone's saved game instead.
FocusScope {
    id: page
    readonly property bool fullScreen: true
    property string game: "voa"
    property var replay: null          // {seed, inputs, ticks, score, name}
    property string state_: "ready"    // ready, play, pause, over
    property var outcome: null         // what submit answered
    property bool sending: false
    property int mineBest: 0

    function esc(t) { return String(t || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;") }
    readonly property string title: I18n.s["game_" + game] || game
    readonly property color tint: game === "voa" ? "#a78bfa" : game === "corre" ? "#38bdf8" : game === "chuva" ? "#f472b6" : "#7dd3fc"

    // A phone plays sideways: the game fills the screen.
    Component.onDestruction: Playback.sideways = false
    onVisibleChanged: Playback.sideways = visible
    Component.onCompleted: {
        Playback.sideways = true
        // The game's scenery behind the "how to play".
        host.s = Games.create(game, replay ? Number(replay.seed) : Games.monthSeed(Arcade.month, game))
        host.best = Arcade.rankingOn ? Arcade.localBest(game) : Arcade.record(game)
        if (!replay && Arcade.rankingOn) {
            Arcade.mine(game, function(m) { if (m && m.score > host.best) host.best = m.score; page.mineBest = m ? m.score : 0 })
            Arcade.top(game, Arcade.month, 1, false, function(rows) {
                if (rows && rows.length) host.leader = "1.º " + rows[0].name + "  ·  " + rows[0].score.toLocaleString(Qt.locale(), "f", 0)
            })
        } else if (replay) {
            host.leader = I18n.s.gameReplayOf.replace("%1", replay.name || "")
        }
        readyBtn.forceActiveFocus()
    }

    function begin() {
        outcome = null
        host.start(replay ? Number(replay.seed) : Arcade.rankingOn ? Games.monthSeed(Arcade.month, game) : 0)
        state_ = "play"
        keySink.forceActiveFocus()
    }
    function pause() {
        if (state_ !== "play") return
        host.running = false
        host.releaseAll()
        state_ = "pause"
        resumeBtn.forceActiveFocus()
    }
    function resume() {
        state_ = "play"
        host.running = true
        keySink.forceActiveFocus()
    }
    function finished() {
        state_ = "over"
        // Still pressing OK from the game: the result stays a moment
        // before OK can start another one.
        keySink.forceActiveFocus()
        settle.restart()
        if (replay) return
        var r = host.result()
        console.log("Arcade: " + game + " ended, score " + r.score + ", level " + r.level + ", " + r.ticks + " ticks")
        if (r.score > host.best) host.best = r.score
        sending = true
        Arcade.submit(game, r, function(res) {
            page.sending = false
            page.outcome = res
        })
        Settings.set("gamePlays", (Number(Settings.values.gamePlays) || 0) + 1)
    }

    // Holds the focus while playing: the keys go up to the page.
    Item { id: keySink; focus: true }
    Timer { id: settle; interval: 1500; onTriggered: if (page.state_ === "over") againBtn.forceActiveFocus() }

    Rectangle { anchors.fill: parent; color: "black" }
    // Always the game's own 16:9, as big as fits and centred (black round
    // it): a phone held upright, or a very long one sideways, no longer
    // stretches the ground over the rest of the screen.
    GameView {
        id: host
        anchors.centerIn: parent
        width: Math.min(parent.width, parent.height * 16 / 9)
        height: width * 9 / 16
        game: page.game
        replay: page.replay
        onEnded: page.finished()
    }

    // The game's keys (and Back for the pause).
    function bitOf(k) {
        return k === Qt.Key_Up ? Games.UP : k === Qt.Key_Down ? Games.DOWN : k === Qt.Key_Left ? Games.LEFT
             : k === Qt.Key_Right ? Games.RIGHT
             : k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Select || k === Qt.Key_Space ? Games.OK : 0
    }
    Keys.onPressed: (event) => {
        var k = event.key
        if (page.state_ !== "play") return
        if (k === Qt.Key_Escape || k === Qt.Key_Back || k === Qt.Key_Backspace) {
            if (page.replay) { host.running = false; Theme.nav.goBack() } else page.pause()
            event.accepted = true
            return
        }
        if (page.replay) {
            // OK: faster (1x, 2x, 4x).
            if (bitOf(k) === Games.OK && !event.isAutoRepeat) host.speed = host.speed >= 4 ? 1 : host.speed * 2
            event.accepted = true
            return
        }
        var b = bitOf(k)
        if (b) { if (!event.isAutoRepeat) host.keyDown(b); event.accepted = true }
    }
    Keys.onReleased: (event) => {
        if (page.state_ !== "play" || page.replay) return
        var b = bitOf(event.key)
        if (b) { if (!event.isAutoRepeat) host.keyUp(b); event.accepted = true }
    }

    // Phone: a tap anywhere on the game is OK too (flap, jump...).
    MouseArea {
        anchors.fill: parent
        enabled: System.touchScreen && page.state_ === "play" && !page.replay
        onPressed: host.keyDown(Games.OK)
        onReleased: host.keyUp(Games.OK)
        onCanceled: host.keyUp(Games.OK)
    }

    // Phone: the remote's arrows and OK on the screen.
    TouchPad {
        anchors.fill: parent
        visible: System.touchScreen && page.state_ === "play" && !page.replay
        onDown: (bit) => host.keyDown(bit)
        onUp: (bit) => host.keyUp(bit)
    }

    // Replays: who played it, and how fast it goes.
    Text {
        textFormat: Text.PlainText
        visible: page.replay !== null && page.state_ === "play"
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: Theme.px(30) }
        text: "▶ " + host.speed + "×   ·   " + I18n.s.gameReplaySpeed
        color: "white"; font.pixelSize: Theme.fs(24); font.bold: true
        style: Text.Outline; styleColor: "#a0000000"
    }

    // ------------------------------------------------------------ layers
    component Layer: Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0.0; color: "#c0000000" }
            GradientStop { position: 1.0; color: "#e6000000" }
        }
    }

    // Before: the name, how to play, the record.
    Layer {
        visible: page.state_ === "ready"
        Column {
            anchors.centerIn: parent
            spacing: Theme.px(18)
            width: Math.min(parent.width * 0.7, Theme.px(1100))
            Text {
                textFormat: Text.PlainText
                anchors.horizontalCenter: parent.horizontalCenter
                text: page.title
                color: page.tint; font.pixelSize: Theme.fs(88); font.bold: true
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: page.replay ? I18n.s.gameReplayIntro.replace("%1", page.replay.name || "")
                                    .replace("%2", Number(page.replay.score).toLocaleString(Qt.locale(), "f", 0))
                                  : I18n.s["gameHow_" + page.game]
                color: Theme.text; font.pixelSize: Theme.fs(32)
                lineHeight: 1.2
            }
            Text {
                textFormat: Text.PlainText
                visible: !page.replay
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: I18n.s.gameRulesAll + (Arcade.rankingOn ? " " + I18n.s.gameSameCourse : "")
                color: Theme.dim; font.pixelSize: Theme.fs(24)
            }
            // The sponsor, shown as such (no wait, no sound).
            Text {
                visible: !page.replay && Arcade.sponsored
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: "<font color='#fbbf24'>" + I18n.s.sponsorTag + "</font>   " + I18n.s.sponsorArcadeBy.replace("%1", page.esc(Arcade.config.sponsorName))
                      + (Arcade.config.sponsorText ? "  ·  " + page.esc(Arcade.config.sponsorText) : "")
                textFormat: Text.StyledText
                color: Theme.dim; font.pixelSize: Theme.fs(22)
            }
            Text {
                textFormat: Text.PlainText
                visible: !page.replay && host.best > 0
                anchors.horizontalCenter: parent.horizontalCenter
                text: (Arcade.rankingOn ? I18n.s.gameYourBest : I18n.s.gameYourRecord).replace("%1", host.best.toLocaleString(Qt.locale(), "f", 0))
                color: "#fbbf24"; font.pixelSize: Theme.fs(28); font.bold: true
            }
            Item { width: 1; height: Theme.px(10) }
            TvButton {
                id: readyBtn
                anchors.horizontalCenter: parent.horizontalCenter
                primary: true; icon: "▶"
                text: page.replay ? I18n.s.gameWatch : I18n.s.gameStart
                onClicked: page.begin()
                Keys.onEscapePressed: Theme.nav.goBack()
                Keys.onBackPressed: Theme.nav.goBack()
            }
        }
    }

    // Pause.
    Layer {
        visible: page.state_ === "pause"
        Column {
            anchors.centerIn: parent
            spacing: Theme.px(26)
            Text {
                textFormat: Text.PlainText
                anchors.horizontalCenter: parent.horizontalCenter
                text: I18n.s.gamePaused
                color: "white"; font.pixelSize: Theme.fs(80); font.bold: true
            }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.px(30)
                TvButton {
                    id: resumeBtn
                    primary: true; icon: "▶"; text: I18n.s.gameResume
                    onClicked: page.resume()
                    KeyNavigation.right: restartBtn
                    Keys.onEscapePressed: Theme.nav.goBack()
                    Keys.onBackPressed: Theme.nav.goBack()
                }
                TvButton {
                    id: restartBtn
                    text: "↻  " + I18n.s.gameRestart
                    onClicked: page.begin()
                    KeyNavigation.left: resumeBtn
                    KeyNavigation.right: quitBtn
                    Keys.onEscapePressed: Theme.nav.goBack()
                }
                TvButton {
                    id: quitBtn
                    text: I18n.s.gameQuit
                    onClicked: Theme.nav.goBack()
                    KeyNavigation.left: restartBtn
                    Keys.onEscapePressed: Theme.nav.goBack()
                }
            }
        }
    }

    // The end: the score, a record, the place in the ranking.
    Layer {
        visible: page.state_ === "over"
        readonly property var s: (host.frame, host.s)
        Column {
            anchors.centerIn: parent
            spacing: Theme.px(16)
            width: Math.min(parent.width * 0.8, Theme.px(1200))
            Text {
                textFormat: Text.PlainText
                anchors.horizontalCenter: parent.horizontalCenter
                text: page.replay ? I18n.s.gameReplayEnd
                      : (host.frame, host.s && host.s.won) ? I18n.s.gameWon : I18n.s.gameOver
                color: (host.frame, host.s && host.s.won) ? "#fbbf24" : "white"
                font.pixelSize: Theme.fs(64); font.bold: true
            }
            Text {
                textFormat: Text.PlainText
                anchors.horizontalCenter: parent.horizontalCenter
                text: (host.frame, host.s ? host.s.score.toLocaleString(Qt.locale(), "f", 0) : "")
                color: page.tint; font.pixelSize: Theme.fs(140); font.bold: true
            }
            Text {
                textFormat: Text.PlainText
                anchors.horizontalCenter: parent.horizontalCenter
                text: (host.frame, host.s ? I18n.s.gameReached.replace("%1", host.s.level).replace("%2", Games.LEVELS) : "")
                color: Theme.dim; font.pixelSize: Theme.fs(28)
            }
            // A replay: does it really reach the score it claims?
            Text {
                textFormat: Text.PlainText
                visible: page.replay !== null
                anchors.horizontalCenter: parent.horizontalCenter
                readonly property bool ok: (host.frame, host.s && page.replay && host.s.score === Number(page.replay.score))
                text: ok ? "✓  " + I18n.s.gameVerified : "×  " + I18n.s.gameNotVerified
                color: ok ? "#4ade80" : "#f87171"; font.pixelSize: Theme.fs(32); font.bold: true
            }
            Text {
                textFormat: Text.PlainText
                visible: !page.replay
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                readonly property var o: page.outcome
                text: page.sending ? I18n.s.gameSending
                      : !o ? ""
                      : !Arcade.rankingOn ? (o.record ? "★  " + I18n.s.gameNewRecordLocal : "")
                      : !o.online ? (o.record ? I18n.s.gameNewRecordLocal : I18n.s.gameSignInToRank)
                      : !o.ok ? I18n.s.gameSendFailed
                      : !o.rank ? I18n.s.gameNoPoints
                      : (o.record ? "★  " + I18n.s.gameNewRecord + "   ·   " : "")
                        + (o.rank === 1 ? I18n.s.gameFirst : I18n.s.gameRank.replace("%1", o.rank))
                color: o && o.record ? "#fbbf24" : Theme.text
                font.pixelSize: Theme.fs(34); font.bold: true
            }
            Text {
                textFormat: Text.PlainText
                visible: !page.replay && page.outcome !== null && page.outcome.online === true && page.outcome.ok === true
                anchors.horizontalCenter: parent.horizontalCenter
                text: Arcade.config.prize ? I18n.s.gamePrizeLine.replace("%1", Arcade.daysLeft).replace("%2", Arcade.config.prize)
                                          : I18n.s.gameGloryLine.replace("%1", Arcade.daysLeft)
                color: Theme.dim; font.pixelSize: Theme.fs(24)
            }
            Item { width: 1; height: Theme.px(14) }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.px(30)
                TvButton {
                    id: againBtn
                    primary: true; icon: page.replay ? "↻" : "▶"
                    text: page.replay ? I18n.s.gameWatchAgain : I18n.s.gamePlayAgain
                    onClicked: page.begin()
                    KeyNavigation.right: backBtn
                    Keys.onEscapePressed: Theme.nav.goBack()
                    Keys.onBackPressed: Theme.nav.goBack()
                }
                TvButton {
                    id: backBtn
                    text: Arcade.rankingOn ? I18n.s.gameToRanking : I18n.s.back
                    onClicked: Theme.nav.goBack()
                    KeyNavigation.left: againBtn
                    Keys.onEscapePressed: Theme.nav.goBack()
                }
            }
        }
    }
}
