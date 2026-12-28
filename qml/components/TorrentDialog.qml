import QtQuick
import PrivaTV
import PrivaTV.Core

// Torrents are off until someone here turns them on, knowing what it means:
// this device also sends parts of what it shows to other people. "Not now"
// is where the focus starts: nobody says yes by pressing OK once too often.
FocusScope {
    id: dlg
    anchors.fill: parent
    visible: false
    z: 102

    property bool held: false          // there is nothing else for what was asked
    property var answer: null
    property Item returnFocus: null

    function ask(onlyThese, done) {
        if (Settings.values.torrentsOn) { if (done) done(true); return }
        if (!visible) returnFocus = Window.activeFocusItem
        held = onlyThese
        answer = done || null
        visible = true
        Qt.callLater(function() { noBtn.forceActiveFocus() })
    }
    function finish(yes) {
        if (!visible) return
        var done = answer
        answer = null
        visible = false
        if (yes) Settings.set("torrentsOn", true)
        Theme.nav.restoreFocus(returnFocus)
        if (done) done(yes)
    }
    // Turned on from the phone meanwhile.
    readonly property bool on: Settings.values.torrentsOn === true
    onOnChanged: if (on && visible) finish(true)

    Keys.onEscapePressed: finish(false)
    Keys.onBackPressed: finish(false)
    Keys.onPressed: (event) => { if (event.key === Qt.Key_Backspace) finish(false); event.accepted = true }

    Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.8 }
    MouseArea { anchors.fill: parent }

    Rectangle {
        anchors.centerIn: parent
        width: Theme.phone ? parent.width - Theme.px(32) : Math.min(parent.width * 0.7, Theme.px(1050))
        height: Math.min(parent.height - Theme.px(32), col.implicitHeight + Theme.px(Theme.phone ? 56 : 100))
        radius: Theme.px(28)
        color: Theme.panel
        border.color: Theme.accent
        border.width: Theme.px(2)

        Column {
            id: col
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.px(Theme.phone ? 28 : 50) }
            spacing: Theme.px(18)
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: I18n.s.torrentsAsk
                color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
                wrapMode: Text.WordWrap
            }
            Text {
                textFormat: Text.PlainText
                visible: dlg.held
                width: parent.width
                text: I18n.s.torrentsHeld
                color: Theme.accent2; font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: I18n.s.torrentsWhat
                color: Theme.text; font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
                lineHeight: 1.2
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: I18n.s.torrentsLater
                color: Theme.dim; font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
            }
            Flow {
                width: parent.width
                spacing: Theme.px(16)
                topPadding: Theme.px(10)
                TvButton {
                    id: noBtn
                    primary: true
                    text: I18n.s.torrentsNo
                    onClicked: dlg.finish(false)
                    KeyNavigation.right: yesBtn
                    Keys.onDownPressed: yesBtn.forceActiveFocus()
                }
                TvButton {
                    id: yesBtn
                    text: I18n.s.torrentsYes
                    onClicked: dlg.finish(true)
                    KeyNavigation.left: noBtn
                    Keys.onUpPressed: noBtn.forceActiveFocus()
                }
            }
        }
    }
}
