import QtQuick
import PrivaTV
import PrivaTV.Core

// Someone sent me a friend request (they read my QR or typed my code):
// "Ana quer ser tua amiga. Aceitar?" — Aceitar, Recusar, Bloquear or Mais
// tarde (it stays in Amigos). Never on top of a film, nor on the Friends
// page (the request is in its list there).
FocusScope {
    id: dlg
    anchors.fill: parent
    visible: false
    z: 102

    property Item returnFocus: null
    property var req: ({})
    property bool armed: false          // keys pressed right as it opens do nothing
    property bool blockAsk: false       // "Bloquear" asks "Tens a certeza?"
    property bool held: false           // a film, or the Friends page

    function show() {
        var n = Social.notice
        if (held || !n || !n.uid) { if (visible && (!n || !n.uid)) close(); return }
        if (visible && req.uid === n.uid) return
        if (!visible) returnFocus = Window.activeFocusItem
        req = n
        blockAsk = false
        armed = false
        visible = true
        armTimer.restart()
        Qt.callLater(function() { yesBtn.forceActiveFocus() })
    }
    function close() {
        if (!visible) return
        visible = false
        Theme.nav.restoreFocus(returnFocus)
        Qt.callLater(show)                 // another one waiting
    }
    function later() { if (armed) { Social.dismissNotice(req.uid); close() } }
    onHeldChanged: if (held && visible) { visible = false; Theme.nav.restoreFocus(returnFocus) } else show()
    Connections { target: Social; function onRequestsChanged() { dlg.show() } }
    Timer { id: armTimer; interval: 700; onTriggered: dlg.armed = true }

    Keys.onEscapePressed: later()
    Keys.onBackPressed: later()
    Keys.onPressed: (event) => { if (event.key === Qt.Key_Backspace) { later(); event.accepted = true } }

    Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.75 }
    MouseArea { anchors.fill: parent; onClicked: dlg.later() }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(parent.width - Theme.px(32), Theme.px(Theme.phone ? 900 : 940))
        height: col.implicitHeight + Theme.px(Theme.phone ? 64 : 90)
        radius: Theme.px(28)
        color: Theme.panel
        border.color: Theme.accent
        border.width: Theme.px(2)
        MouseArea { anchors.fill: parent }

        Column {
            id: col
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.px(Theme.phone ? 32 : 45) }
            spacing: Theme.px(16)
            Row {
                spacing: Theme.px(20)
                Rectangle {
                    id: mark
                    width: Theme.px(84); height: width; radius: width / 2
                    color: Theme.accent
                    Text {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        text: (dlg.req.name || "?").split(/\s+/).filter(function(w) { return w }).slice(0, 2)
                                  .map(function(w) { return w[0] }).join("").toUpperCase()
                        color: "white"
                        font.pixelSize: Theme.fs(32)
                        font.bold: true
                    }
                }
                Column {
                    anchors.verticalCenter: mark.verticalCenter
                    width: col.width - mark.width - Theme.px(20)
                    spacing: Theme.px(4)
                    Text {
                        textFormat: Text.PlainText
                        text: I18n.s.friendRequest
                        color: Theme.accent2
                        font.pixelSize: Theme.fontSmall
                        font.bold: true
                    }
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        text: I18n.s.friendRequestAsk.replace("%1", dlg.req.name || "?")
                        color: Theme.text
                        font.pixelSize: Theme.fontLarge
                        font.bold: true
                        wrapMode: Text.WordWrap
                    }
                }
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: dlg.blockAsk ? I18n.s.blockHint.replace("%1", dlg.req.name || "?")
                                   : I18n.s.friendRequestHint
                color: Theme.dim
                font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
            }
            Flow {
                width: parent.width
                spacing: Theme.px(8)
                TvButton {
                    id: yesBtn
                    primary: true
                    text: I18n.s.accept
                    onClicked: {
                        if (!dlg.armed) return
                        var r = dlg.req
                        Social.accept(r.uid, function(res) {
                            Theme.nav.toast(res.ok ? I18n.s.friendAdded.replace("%1", r.name) : I18n.s.friendErr_network)
                        })
                        dlg.close()
                    }
                    KeyNavigation.right: noBtn
                }
                TvButton {
                    id: noBtn
                    text: I18n.s.decline
                    onClicked: { if (dlg.armed) { Social.decline(dlg.req.uid); dlg.close() } }
                    KeyNavigation.left: yesBtn
                    KeyNavigation.right: blockBtn
                }
                TvButton {
                    id: blockBtn
                    text: dlg.blockAsk ? I18n.s.confirmAsk : I18n.s.block
                    onActiveFocusChanged: if (!activeFocus) dlg.blockAsk = false
                    onClicked: {
                        if (!dlg.armed) return
                        if (!dlg.blockAsk) { dlg.blockAsk = true; return }
                        var r = dlg.req
                        Social.block(r.uid, r.name, function(res) {
                            Theme.nav.toast(res.ok ? I18n.s.blockedDone.replace("%1", r.name) : I18n.s.friendErr_network)
                        })
                        dlg.close()
                    }
                    KeyNavigation.left: noBtn
                    KeyNavigation.right: laterBtn
                }
                TvButton {
                    id: laterBtn
                    text: I18n.s.notNow
                    onClicked: dlg.later()
                    KeyNavigation.left: blockBtn
                }
            }
        }
    }
}
