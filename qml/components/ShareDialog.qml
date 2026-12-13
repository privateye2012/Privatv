import QtQuick
import PrivaTV
import PrivaTV.Core

// "Partilhar as tuas extensões com um amigo": a QR code the friend reads
// with the phone (same Wi-Fi), which opens a page to send the add-ons to
// their JIMMY or copy the links for later.
FocusScope {
    id: dlg
    anchors.fill: parent
    visible: false
    z: 100

    property var info: ({})
    property Item returnFocus: null

    function open() {
        info = Share.start()
        returnFocus = Window.activeFocusItem
        visible = true
        Qt.callLater(function() { closeBtn.forceActiveFocus() })
    }
    function close() {
        visible = false
        Share.stop()
        if (returnFocus) returnFocus.forceActiveFocus()
    }

    Keys.onEscapePressed: close()
    Keys.onBackPressed: close()
    Keys.onPressed: (event) => { if (event.key === Qt.Key_Backspace) { close(); event.accepted = true } }

    Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.75 }
    MouseArea { anchors.fill: parent }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(parent.width * 0.86, Theme.px(1240))
        height: Math.max(qrBox.height, text.implicitHeight) + Theme.px(100)
        radius: Theme.px(28)
        color: Theme.panel
        border.color: Theme.accent
        border.width: Theme.px(2)

        // The code, white with a quiet border (phones read it best that way).
        Rectangle {
            id: qrBox
            x: Theme.px(50); y: Theme.px(50)
            width: Theme.px(420); height: width
            radius: Theme.px(18)
            color: "white"
            Image {
                anchors.fill: parent
                anchors.margins: Theme.px(12)
                visible: !!dlg.info.url && dlg.info.remoteOn && (dlg.info.shared || []).length > 0
                source: visible ? "image://qr/" + encodeURIComponent(dlg.info.url) : ""
                sourceSize.width: 512; sourceSize.height: 512
                smooth: false
                fillMode: Image.PreserveAspectFit
            }
        }

        Column {
            id: text
            anchors { left: qrBox.right; leftMargin: Theme.px(50); right: parent.right; rightMargin: Theme.px(50); top: qrBox.top }
            spacing: Theme.px(16)

            Text {
                width: parent.width
                text: I18n.s.shareTitle
                color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
                wrapMode: Text.WordWrap
            }
            Text {
                width: parent.width
                visible: !dlg.info.remoteOn
                text: I18n.s.shareNeedsRemote
                color: "#fbbf24"; font.pixelSize: Theme.fontNormal
                wrapMode: Text.WordWrap
            }
            Text {
                width: parent.width
                visible: dlg.info.remoteOn
                text: I18n.s.shareSteps
                color: Theme.text; font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
                lineHeight: 1.25
            }
            Text {
                width: parent.width
                visible: dlg.info.remoteOn
                text: (dlg.info.shared || []).length
                      ? I18n.s.shareGoes.arg((dlg.info.shared || []).length) + "  " + (dlg.info.shared || []).join(" · ")
                      : I18n.s.shareNothing
                color: Theme.accent2; font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
                maximumLineCount: 4
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                visible: (dlg.info.skipped || []).length > 0
                text: I18n.s.shareSkipped.arg((dlg.info.skipped || []).join(", "))
                color: Theme.dim; font.pixelSize: Theme.px(17)
                wrapMode: Text.WordWrap
            }
            Text {
                width: parent.width
                visible: dlg.info.remoteOn
                text: I18n.s.shareKeeps
                color: Theme.dim; font.pixelSize: Theme.px(17)
                wrapMode: Text.WordWrap
            }
            TvButton {
                id: closeBtn
                text: I18n.s.close
                onClicked: dlg.close()
            }
        }
    }
}
