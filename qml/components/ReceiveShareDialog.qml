import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// "Receber partilha": the code a friend gave (8 letters, from their
// "Partilhar com um amigo"). Then the usual question shows: what comes,
// with boxes, and "Receber". Nothing changes before that.
FocusScope {
    id: dlg
    anchors.fill: parent
    visible: false
    z: 100
    property Item returnFocus: null

    function open() {
        returnFocus = Window.activeFocusItem
        field.text = ""
        visible = true
        Qt.callLater(function() { field.forceActiveFocus() })
    }
    function close() {
        visible = false
        Theme.nav.restoreFocus(returnFocus)
    }
    property bool looking: false
    function enter(code) { field.text = code; go() }   // (screenshot tool)
    function go() {
        if (looking) return
        if (!Social.codeFrom(field.text)) { Theme.nav.toast(I18n.s.shareErr_code); field.forceActiveFocus(); return }
        var code = field.text
        looking = true
        // Found: the "Receber" question takes its place.
        Theme.nav.redeemShare(code, function(ok) {
            dlg.looking = false
            if (ok) dlg.visible = false
            else if (dlg.visible) field.forceActiveFocus()
        })
    }

    Keys.onEscapePressed: close()
    Keys.onBackPressed: close()

    Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.75 }
    MouseArea { anchors.fill: parent; onClicked: dlg.close() }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(parent.width - Theme.px(32), Theme.px(860))
        height: col.implicitHeight + Theme.px(Theme.phone ? 56 : 90)
        radius: Theme.px(28)
        color: Theme.panel
        border.color: Theme.accent
        border.width: Theme.px(2)
        MouseArea { anchors.fill: parent }
        Column {
            id: col
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.px(Theme.phone ? 28 : 45) }
            spacing: Theme.px(16)
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: I18n.s.receiveShare
                color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
                wrapMode: Text.WordWrap
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: I18n.s.receiveShareHint
                color: Theme.dim; font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
            }
            TextField {
                id: field
                width: parent.width
                height: Theme.px(Theme.phone ? 76 : 68)
                placeholderText: I18n.s.shareCodeHint
                placeholderTextColor: Theme.dim
                color: Theme.text
                font.pixelSize: Theme.fontNormal
                font.capitalization: Font.AllUppercase
                font.letterSpacing: Theme.px(2)
                leftPadding: Theme.px(20)
                inputMethodHints: Qt.ImhUppercaseOnly | Qt.ImhNoPredictiveText
                background: Rectangle {
                    radius: Theme.px(14)
                    color: Theme.panel2
                    border.color: field.activeFocus ? Theme.focus : "transparent"
                    border.width: Theme.px(3)
                }
                onAccepted: dlg.go()
                Keys.onDownPressed: okBtn.forceActiveFocus()
            }
            Row {
                spacing: Theme.px(10)
                TvButton {
                    id: okBtn
                    primary: true
                    text: Social.busy || dlg.looking ? I18n.s.loading : I18n.s.receive
                    onClicked: dlg.go()
                    KeyNavigation.right: scanBtn.visible ? scanBtn : cancelBtn
                    Keys.onUpPressed: field.forceActiveFocus()
                }
                TvButton {
                    id: scanBtn
                    visible: Social.canScan
                    text: I18n.s.scanQr
                    onClicked: { dlg.visible = false; Social.scan() }
                    KeyNavigation.left: okBtn
                    KeyNavigation.right: cancelBtn
                    Keys.onUpPressed: field.forceActiveFocus()
                }
                TvButton {
                    id: cancelBtn
                    text: I18n.s.cancel
                    onClicked: dlg.close()
                    KeyNavigation.left: scanBtn.visible ? scanBtn : okBtn
                    Keys.onUpPressed: field.forceActiveFocus()
                }
            }
        }
    }
}
