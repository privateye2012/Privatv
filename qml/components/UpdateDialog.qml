import QtQuick
import PrivaTV
import PrivaTV.Core

// "There is a new version" popup, then the progress of the update. The
// update carries on if the popup is hidden; the app restarts at the end.
FocusScope {
    id: dlg
    anchors.fill: parent
    visible: false
    z: 100

    readonly property bool busy: Updater.state === "updating"
    readonly property bool failed: Updater.state === "failed"
    property Item returnFocus: null

    function open() {
        if (!visible) {
            returnFocus = Window.activeFocusItem
            visible = true
        }
        Qt.callLater(function() { (failed ? okBtn : busy ? hideBtn : nowBtn).forceActiveFocus() })
    }
    function close() {
        visible = false
        Theme.nav.restoreFocus(returnFocus)
    }
    function dismiss() {
        if (Updater.state === "available") Updater.later()
        close()
    }
    // Move the focus when the buttons change (update started / failed).
    Connections {
        target: Updater
        function onChanged() {
            if (!dlg.visible) return
            if (dlg.failed && !okBtn.activeFocus) okBtn.forceActiveFocus()
            else if (dlg.busy && !hideBtn.activeFocus) hideBtn.forceActiveFocus()
        }
    }

    Keys.onEscapePressed: dismiss()
    Keys.onBackPressed: dismiss()
    Keys.onPressed: (event) => {
        if (event.key === Qt.Key_Backspace) { dismiss(); event.accepted = true }
    }

    Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.72 }
    MouseArea { anchors.fill: parent }   // nothing behind can be clicked

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.min(parent.width * 0.8, Theme.px(1000))
        height: content.implicitHeight + Theme.px(100)
        radius: Theme.px(28)
        color: Theme.panel
        border.color: Theme.accent
        border.width: Theme.px(2)

        Column {
            id: content
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.px(50) }
            spacing: Theme.px(22)

            Row {
                spacing: Theme.px(28)
                Image {
                    source: "qrc:/PrivaTV/assets/jimmy-logo.png"
                    width: Theme.px(110); height: width
                    sourceSize.width: 256; sourceSize.height: 256
                    smooth: true; mipmap: true
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.px(8)
                    width: content.width - Theme.px(140)
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        text: dlg.failed ? I18n.s.updateFailed : dlg.busy ? I18n.s.updating : I18n.s.updateTitle
                        color: Theme.text
                        font.pixelSize: Theme.fontLarge
                        font.bold: true
                        wrapMode: Text.WordWrap
                    }
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        visible: dlg.busy && Updater.step !== ""
                        text: Updater.step + (Updater.progress >= 0 && Updater.step.indexOf("compilar") >= 0 ? "  ·  " + Updater.progress + "%" : "")
                        color: Theme.accent2
                        font.pixelSize: Theme.fontNormal
                    }
                }
            }

            // Progress of the build (cmake's percentage).
            Rectangle {
                visible: dlg.busy
                width: parent.width
                height: Theme.px(12)
                radius: height / 2
                color: Theme.bg
                Rectangle {
                    height: parent.height
                    radius: height / 2
                    color: Theme.accent
                    width: Updater.progress >= 0 ? parent.width * Updater.progress / 100 : parent.width * 0.25
                    x: Updater.progress >= 0 ? 0 : (parent.width - width) * pulse.t
                    Behavior on width { NumberAnimation { duration: 600 } }
                }
                QtObject { id: pulse; property real t: 0 }
                SequentialAnimation {
                    running: dlg.visible && dlg.busy && Updater.progress < 0
                    loops: Animation.Infinite
                    NumberAnimation { target: pulse; property: "t"; from: 0; to: 1; duration: 1100; easing.type: Easing.InOutSine }
                    NumberAnimation { target: pulse; property: "t"; from: 1; to: 0; duration: 1100; easing.type: Easing.InOutSine }
                }
            }

            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: dlg.failed ? I18n.s.updateFailedText : dlg.busy ? I18n.s.updatingText : I18n.s.updateText
                color: Theme.dim
                font.pixelSize: Theme.fontNormal
                wrapMode: Text.WordWrap
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                visible: dlg.failed && Updater.detail !== ""
                text: Updater.detail
                color: Theme.dim
                font.pixelSize: Theme.fontSmall
                font.family: "monospace"
                wrapMode: Text.WrapAnywhere
                maximumLineCount: 6
                elide: Text.ElideRight
            }

            Row {
                spacing: Theme.px(24)
                topPadding: Theme.px(10)
                TvButton {
                    id: nowBtn
                    visible: !dlg.busy && !dlg.failed
                    primary: true
                    icon: "⬇"
                    text: I18n.s.updateNow
                    KeyNavigation.right: laterBtn
                    onClicked: Updater.update()
                }
                TvButton {
                    id: laterBtn
                    visible: !dlg.busy && !dlg.failed
                    text: I18n.s.updateLater
                    KeyNavigation.left: nowBtn
                    onClicked: dlg.dismiss()
                }
                TvButton {
                    id: hideBtn
                    visible: dlg.busy
                    text: I18n.s.updateHide
                    onClicked: dlg.close()
                }
                TvButton {
                    id: okBtn
                    visible: dlg.failed
                    text: "OK"
                    onClicked: dlg.close()
                }
            }
        }
    }
}
