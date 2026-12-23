import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// Sign in / create an account, or carry on as a guest. Shown the first
// time the app starts (welcome) and from Settings → Account.
FocusScope {
    id: dlg
    anchors.fill: parent
    visible: false
    z: 90

    property bool welcomeMode: false
    property string message: ""
    property bool messageIsError: false
    property Item returnFocus: null

    function open(welcome) {
        welcomeMode = welcome
        message = ""
        if (!visible) returnFocus = Window.activeFocusItem
        visible = true
        if (Accounts.current.email) email.text = Accounts.current.email
        Qt.callLater(function() { (Accounts.loginAvailable ? email : guestBtn).forceActiveFocus() })
    }
    function close() {
        visible = false
        password.text = ""
        if (returnFocus && returnFocus.visible) returnFocus.forceActiveFocus()
        else Theme.nav.focusContent()
    }
    function say(text, isError) { message = text; messageIsError = isError }
    function errorText(code) { return I18n.s["accountErr_" + code] || I18n.s.accountErr_unknown }

    function go(create) {
        if (Accounts.busy) return
        if (email.text.trim().indexOf("@") < 1) { say(errorText("email"), true); email.forceActiveFocus(); return }
        if (password.text.length < 6) { say(errorText("weak"), true); password.forceActiveFocus(); return }
        say(I18n.s.signingIn, false)
        Accounts.signIn(email.text.trim(), password.text, create, function(r) {
            if (r.ok) {
                Theme.nav.toast(I18n.s.signedInAs + " " + Accounts.current.email)
                dlg.close()
            } else {
                dlg.say(dlg.errorText(r.error), true)
            }
        })
    }
    function forgot() {
        if (email.text.trim().indexOf("@") < 1) { say(errorText("email"), true); email.forceActiveFocus(); return }
        Accounts.resetPassword(email.text.trim(), function(r) {
            dlg.say(r.ok ? I18n.s.resetSent : dlg.errorText(r.error), !r.ok)
        })
    }
    function leave() {
        if (welcomeMode) Accounts.continueAsGuest()
        close()
    }

    Keys.onEscapePressed: leave()
    Keys.onBackPressed: leave()

    Rectangle { anchors.fill: parent; color: Theme.bg; opacity: dlg.welcomeMode ? 0.97 : 0.85 }
    MouseArea { anchors.fill: parent }

    component Field: TextField {
        width: form.width
        height: Theme.px(76)
        color: Theme.text
        placeholderTextColor: Theme.dim
        font.pixelSize: Theme.fontNormal
        leftPadding: Theme.px(26)
        selectByMouse: true
        enabled: !Accounts.busy
        background: Rectangle {
            radius: Theme.px(16)
            color: Theme.bg
            border.color: parent.activeFocus ? Theme.focus : Theme.panel2
            border.width: Theme.px(3)
        }
    }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(parent.width * 0.86, Theme.px(1100))
        height: form.implicitHeight + Theme.px(100)
        radius: Theme.px(28)
        color: Theme.panel
        border.color: Theme.accent
        border.width: Theme.px(2)

        Column {
            id: form
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.px(50) }
            spacing: Theme.px(20)

            Row {
                spacing: Theme.px(28)
                Image {
                    source: "qrc:/PrivaTV/assets/jimmy-logo.png"
                    width: Theme.px(120); height: width
                    sourceSize.width: 256; sourceSize.height: 256
                    smooth: true; mipmap: true
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: form.width - Theme.px(150)
                    spacing: Theme.px(8)
                    Text {
                        textFormat: Text.PlainText
                        text: dlg.welcomeMode ? I18n.s.accountWelcome : I18n.s.accountTitle
                        color: Theme.text
                        font.pixelSize: Theme.fontTitle
                        font.bold: true
                    }
                    Text {
                        textFormat: Text.PlainText
                        text: I18n.s.calendarTagline
                        color: Theme.accent2
                        font.pixelSize: Theme.fontNormal
                        font.bold: true
                    }
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        text: I18n.s.accountWhy
                        color: Theme.dim
                        font.pixelSize: Theme.fontNormal
                        wrapMode: Text.WordWrap
                    }
                }
            }

            Text {
                textFormat: Text.PlainText
                visible: !Accounts.loginAvailable
                width: form.width
                text: I18n.s.accountOff
                color: Theme.accent2
                font.pixelSize: Theme.fontNormal
                wrapMode: Text.WordWrap
            }

            Field {
                id: email
                visible: Accounts.loginAvailable
                placeholderText: I18n.s.email
                inputMethodHints: Qt.ImhEmailCharactersOnly | Qt.ImhNoAutoUppercase
                KeyNavigation.down: password
                Keys.onReturnPressed: password.forceActiveFocus()
                Keys.onEnterPressed: password.forceActiveFocus()
            }
            Field {
                id: password
                visible: Accounts.loginAvailable
                placeholderText: I18n.s.password
                echoMode: TextInput.Password
                KeyNavigation.up: email
                KeyNavigation.down: signInBtn
                Keys.onReturnPressed: dlg.go(false)
                Keys.onEnterPressed: dlg.go(false)
            }

            Row {
                visible: Accounts.loginAvailable
                spacing: Theme.px(20)
                TvButton {
                    id: signInBtn
                    primary: true
                    text: Accounts.busy ? I18n.s.signingIn : I18n.s.signIn
                    KeyNavigation.right: createBtn
                    KeyNavigation.up: password
                    KeyNavigation.down: guestBtn
                    onClicked: dlg.go(false)
                }
                TvButton {
                    id: createBtn
                    text: I18n.s.createAccount
                    KeyNavigation.left: signInBtn
                    KeyNavigation.right: forgotBtn
                    KeyNavigation.up: password
                    KeyNavigation.down: guestBtn
                    onClicked: dlg.go(true)
                }
                TvButton {
                    id: forgotBtn
                    text: I18n.s.forgotPassword
                    KeyNavigation.left: createBtn
                    KeyNavigation.up: password
                    KeyNavigation.down: guestBtn
                    onClicked: dlg.forgot()
                }
            }

            Text {
                textFormat: Text.PlainText
                visible: dlg.message !== ""
                width: form.width
                text: (dlg.messageIsError ? "⚠ " : "") + dlg.message
                color: dlg.messageIsError ? "#ff8a80" : Theme.accent2
                font.pixelSize: Theme.fontNormal
                wrapMode: Text.WordWrap
            }
            Text {
                textFormat: Text.PlainText
                visible: Accounts.loginAvailable && Remote.addresses.length > 0
                width: form.width
                text: I18n.s.accountPhoneHint.replace("%1", Remote.addresses.length ? Remote.addresses[0] : "")
                color: Theme.dim
                font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
            }

            Rectangle { width: form.width; height: 1; color: Theme.panel2 }

            Row {
                spacing: Theme.px(24)
                TvButton {
                    id: guestBtn
                    text: dlg.welcomeMode ? I18n.s.continueAsGuest : I18n.s.close
                    KeyNavigation.up: Accounts.loginAvailable ? signInBtn : null
                    onClicked: dlg.leave()
                }
                Text {
                    textFormat: Text.PlainText
                    visible: dlg.welcomeMode
                    anchors.verticalCenter: parent.verticalCenter
                    width: form.width - guestBtn.width - Theme.px(24)
                    text: I18n.s.guestNote
                    color: Theme.dim
                    font.pixelSize: Theme.fontSmall
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
}
