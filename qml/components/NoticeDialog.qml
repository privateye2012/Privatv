import QtQuick
import PrivaTV
import PrivaTV.Core

// A text over the page: the arcade's contest rules, the sponsor, how to
// support the app, the legal note. Optionally a QR code to open a link on
// the phone. ↑/↓ scroll a long text, OK or Back closes.
FocusScope {
    id: dlg
    anchors.fill: parent
    visible: false
    z: 100

    property string title: ""
    property string tag: ""          // small label above the title (e.g. "PATROCÍNIO")
    property string body: ""         // StyledText
    property string note: ""         // the small print under the text
    property string qrUrl: ""
    property string qrCaption: ""
    property Item returnFocus: null

    function show(props) {
        title = props.title || ""; tag = props.tag || ""; body = props.body || ""; note = props.note || ""
        qrUrl = props.qrUrl || ""; qrCaption = props.qrCaption || ""
        returnFocus = Window.activeFocusItem
        flick.contentY = 0
        visible = true
        Qt.callLater(function() { closeBtn.forceActiveFocus() })
    }
    function close() {
        visible = false
        Theme.nav.restoreFocus(returnFocus)
    }

    Keys.onEscapePressed: close()
    Keys.onBackPressed: close()
    Keys.onPressed: (event) => { if (event.key === Qt.Key_Backspace) { close(); event.accepted = true } }
    Keys.onUpPressed: flick.contentY = Math.max(0, flick.contentY - Theme.px(160))
    Keys.onDownPressed: flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, flick.contentY + Theme.px(160)))

    Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.8 }
    MouseArea { anchors.fill: parent }

    Rectangle {
        id: box
        anchors.centerIn: parent
        width: Math.min(parent.width * 0.86, Theme.px(1300))
        height: Math.min(parent.height * 0.86, Math.max(content.implicitHeight,
                         qrBox.visible ? qrBox.height + qrCap.implicitHeight + Theme.px(12) : 0) + Theme.px(100))
        radius: Theme.px(28)
        color: Theme.panel
        border.color: Theme.accent
        border.width: Theme.px(2)

        Rectangle {
            id: qrBox
            visible: dlg.qrUrl !== ""
            x: Theme.px(50); y: Theme.px(50)
            width: visible ? Theme.px(360) : 0; height: width
            radius: Theme.px(18)
            color: "white"
            Image {
                anchors.fill: parent
                anchors.margins: Theme.px(12)
                source: dlg.visible && dlg.qrUrl ? "image://qr/" + encodeURIComponent(dlg.qrUrl) : ""
                sourceSize.width: 512; sourceSize.height: 512
                smooth: false
                fillMode: Image.PreserveAspectFit
            }
        }
        Text {
            id: qrCap
            visible: qrBox.visible
            anchors { top: qrBox.bottom; topMargin: Theme.px(12); horizontalCenter: qrBox.horizontalCenter }
            width: qrBox.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: dlg.qrCaption
            color: Theme.dim; font.pixelSize: Theme.px(18)
        }

        Column {
            id: content
            anchors { left: qrBox.visible ? qrBox.right : parent.left; leftMargin: Theme.px(50)
                      right: parent.right; rightMargin: Theme.px(50); top: parent.top; topMargin: Theme.px(50) }
            spacing: Theme.px(14)
            Text {
                visible: dlg.tag !== ""
                text: dlg.tag
                color: "#fbbf24"; font.pixelSize: Theme.fontSmall; font.bold: true; font.letterSpacing: Theme.px(2)
            }
            Text {
                width: parent.width
                text: dlg.title
                color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
                wrapMode: Text.WordWrap
            }
            Flickable {
                id: flick
                width: parent.width
                height: Math.min(bodyText.implicitHeight, box.parent.height * 0.86 - Theme.px(330)
                                 - (dlg.note ? noteText.implicitHeight : 0))
                contentHeight: bodyText.implicitHeight
                clip: true
                interactive: false
                Behavior on contentY { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
                Text {
                    id: bodyText
                    width: flick.width
                    text: dlg.body
                    textFormat: Text.StyledText
                    color: Theme.text; font.pixelSize: Theme.fontSmall
                    wrapMode: Text.WordWrap
                    lineHeight: 1.25
                }
            }
            // More below: ↓
            Text {
                visible: flick.contentHeight > flick.height + 2
                text: flick.contentY + flick.height < flick.contentHeight - 2 ? "↓  " + I18n.s.noticeMore : "↑"
                color: Theme.accent2; font.pixelSize: Theme.px(18)
            }
            Text {
                id: noteText
                visible: dlg.note !== ""
                width: parent.width
                text: dlg.note
                color: Theme.dim; font.pixelSize: Theme.px(18)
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
