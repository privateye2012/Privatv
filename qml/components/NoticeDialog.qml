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
    property string openUrl: ""      // a phone opens it in the browser (a QR would be on its own screen)
    property string openLabel: ""
    property Item returnFocus: null

    function show(props) {
        title = props.title || ""; tag = props.tag || ""; body = props.body || ""; note = props.note || ""
        qrUrl = props.qrUrl || ""; qrCaption = props.qrCaption || ""
        openUrl = props.openUrl || ""; openLabel = props.openLabel || ""
        returnFocus = Window.activeFocusItem
        flick.contentY = 0
        visible = true
        Qt.callLater(function() { (openBtn.visible ? openBtn : closeBtn).forceActiveFocus() })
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
        // A phone (upright): the full width, the code above the words.
        width: Theme.phone ? parent.width - Theme.px(32) : Math.min(parent.width * 0.86, Theme.px(1300))
        readonly property real qrSpace: qrBox.visible ? qrBox.height + qrCap.implicitHeight + Theme.px(12) : 0
        readonly property real pad: Theme.phone ? Theme.px(28) : Theme.px(50)
        height: Theme.phone ? Math.min(parent.height - Theme.px(40), content.implicitHeight + (qrBox.visible ? qrSpace + Theme.px(24) : 0) + pad * 2)
                            : Math.min(parent.height * 0.86, Math.max(content.implicitHeight, qrSpace) + Theme.px(100))
        radius: Theme.px(28)
        color: Theme.panel
        border.color: Theme.accent
        border.width: Theme.px(2)

        Rectangle {
            id: qrBox
            visible: dlg.qrUrl !== "" && !(Theme.phone && dlg.openUrl !== "")
            x: Theme.phone ? (box.width - width) / 2 : box.pad; y: box.pad
            width: visible ? (Theme.phone ? Math.min(box.width - box.pad * 2, Theme.px(320)) : Theme.px(360)) : 0; height: width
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
            textFormat: Text.PlainText
            id: qrCap
            visible: qrBox.visible
            anchors { top: qrBox.bottom; topMargin: Theme.px(12); horizontalCenter: qrBox.horizontalCenter }
            width: qrBox.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: dlg.qrCaption
            color: Theme.dim; font.pixelSize: Theme.fs(18)
        }

        Column {
            id: content
            x: Theme.phone || !qrBox.visible ? box.pad : qrBox.x + qrBox.width + box.pad
            y: Theme.phone && qrBox.visible ? box.pad + box.qrSpace + Theme.px(24) : box.pad
            width: box.width - x - box.pad
            spacing: Theme.px(14)
            Text {
                textFormat: Text.PlainText
                visible: dlg.tag !== ""
                text: dlg.tag
                color: "#fbbf24"; font.pixelSize: Theme.fontSmall; font.bold: true; font.letterSpacing: Theme.px(2)
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: dlg.title
                color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
                wrapMode: Text.WordWrap
            }
            Flickable {
                id: flick
                width: parent.width
                height: Math.max(Theme.px(80), Math.min(bodyText.implicitHeight,
                                 (Theme.phone ? box.parent.height - Theme.px(40) - content.y - box.pad - Theme.px(200)
                                              : box.parent.height * 0.86 - Theme.px(330))
                                 - (dlg.note ? noteText.implicitHeight : 0)))
                contentHeight: bodyText.implicitHeight
                clip: true
                interactive: Theme.phone   // touch scrolls; keys use ↑ ↓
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
                textFormat: Text.PlainText
                visible: flick.contentHeight > flick.height + 2
                text: flick.contentY + flick.height < flick.contentHeight - 2 ? "↓  " + I18n.s.noticeMore : "↑"
                color: Theme.accent2; font.pixelSize: Theme.fs(18)
            }
            Text {
                textFormat: Text.PlainText
                id: noteText
                visible: dlg.note !== ""
                width: parent.width
                text: dlg.note
                color: Theme.dim; font.pixelSize: Theme.fs(18)
                wrapMode: Text.WordWrap
            }
            Row {
                spacing: Theme.px(10)
                TvButton {
                    id: openBtn
                    visible: Theme.phone && dlg.openUrl !== ""
                    primary: true
                    text: dlg.openLabel
                    onClicked: Qt.openUrlExternally(dlg.openUrl)
                    KeyNavigation.right: closeBtn
                }
                TvButton {
                    id: closeBtn
                    text: I18n.s.close
                    onClicked: dlg.close()
                    KeyNavigation.left: openBtn
                }
            }
        }
    }
}
