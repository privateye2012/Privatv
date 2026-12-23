import QtQuick
import PrivaTV
import PrivaTV.Core

// "Partilhar com um amigo".
// With an account: a share code (8 letters) made from what is ticked; the
// friend types it in their JIMMY (Extensões → Receber partilha), in any
// house, for 7 days, or reads the QR with JIMMY on the phone. Ticking
// something else makes a new code.
// Without an account: a code too, but for a JIMMY on the same Wi-Fi and only
// while this is open. Its QR opens a page on the friend's phone to send it
// to their JIMMY or copy the links.
FocusScope {
    id: dlg
    anchors.fill: parent
    visible: false
    z: 100

    property var info: ({})
    readonly property bool cloudMode: Social.available
    property string code: ""             // the share code (cloud mode)
    // The code on screen: from the account, or this box's own.
    readonly property string shownCode: cloudMode ? code : info.remoteOn && anything ? String(info.code || "") : ""
    property bool making: false
    property bool failed: false
    function makeCode() {
        if (!cloudMode || !visible) return
        making = true
        failed = false
        Social.makeShare(function(r) {
            dlg.making = false
            if (r.ok) dlg.code = r.code
            else { dlg.code = ""; dlg.failed = true }
        })
    }
    Timer { id: remake; interval: 900; onTriggered: dlg.makeCode() }
    // What can be shared at all (with nothing ticked, no code).
    readonly property bool anything: (include.addons && (info.shared || []).length > 0)
                                     || include.settings || (include.favorites && info.favorites > 0)
                                     || (include.picks && info.picks > 0)
    // What goes along: add-ons always offered; the rest the person picks.
    property var include: ({ addons: true, settings: false, favorites: false, picks: false })
    function toggle(key) {
        var c = Object.assign({}, include)
        c[key] = !c[key]
        include = c
        info = Share.setInclude(include)
        if (cloudMode) { code = ""; if (anything) { making = true; remake.restart() } else { making = false; remake.stop() } }
    }
    property Item returnFocus: null
    property Item firstPart: null
    readonly property Item partAddons: firstPart || closeBtn

    function open() {
        info = Share.start(include)
        returnFocus = Window.activeFocusItem
        visible = true
        code = ""
        if (cloudMode && anything) makeCode()
        Qt.callLater(function() { partAddons.forceActiveFocus() })
    }
    function close() {
        visible = false
        Share.stop()
        Theme.nav.restoreFocus(returnFocus)
    }

    Keys.onEscapePressed: close()
    Keys.onBackPressed: close()
    Keys.onPressed: (event) => { if (event.key === Qt.Key_Backspace) { close(); event.accepted = true } }

    Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.75 }
    MouseArea { anchors.fill: parent }

    // On a TV: the code on the left, the words on the right. On a phone
    // (upright): the code on top, the words under it, scrolling if long.
    readonly property real pad: Theme.phone ? Theme.px(28) : Theme.px(50)
    Rectangle {
        id: panel
        anchors.centerIn: parent
        width: Theme.phone ? parent.width - Theme.px(32) : Math.min(parent.width * 0.86, Theme.px(1240))
        readonly property real full: Theme.phone ? qrBox.height + Theme.px(30) + text.implicitHeight + dlg.pad * 2
                                                 : Math.max(qrBox.height, text.implicitHeight) + Theme.px(100)
        height: Math.min(full, parent.height - Theme.px(40))
        radius: Theme.px(28)
        color: Theme.panel
        border.color: Theme.accent
        border.width: Theme.px(2)
        clip: true

        Flickable {
            id: body
            anchors.fill: parent
            contentHeight: panel.full
            boundsBehavior: Flickable.StopAtBounds
            interactive: contentHeight > height

        // The code, white with a quiet border (phones read it best that way).
        Rectangle {
            id: qrBox
            x: Theme.phone ? (body.width - width) / 2 : dlg.pad; y: dlg.pad
            width: Theme.phone ? Math.min(body.width - dlg.pad * 2, Theme.px(380)) : Theme.px(420); height: width
            radius: Theme.px(18)
            color: "white"
            Image {
                anchors.fill: parent
                anchors.margins: Theme.px(12)
                visible: dlg.shownCode !== ""
                source: !visible ? "" : dlg.cloudMode ? "image://qr/" + encodeURIComponent(Social.shareLink(dlg.code))
                                                      : "image://qr/" + encodeURIComponent(dlg.info.url)
                sourceSize.width: 512; sourceSize.height: 512
                smooth: false
                fillMode: Image.PreserveAspectFit
            }
        }

        Column {
            id: text
            x: Theme.phone ? dlg.pad : qrBox.x + qrBox.width + dlg.pad
            y: Theme.phone ? qrBox.y + qrBox.height + Theme.px(30) : qrBox.y
            width: body.width - x - dlg.pad
            spacing: Theme.px(16)

            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: I18n.s.shareTitleAll
                color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
                wrapMode: Text.WordWrap
            }
            // The code, big, to read out or type.
            Text {
                textFormat: Text.PlainText
                visible: dlg.cloudMode || !!dlg.info.remoteOn
                text: dlg.shownCode ? dlg.shownCode.slice(0, 4) + "-" + dlg.shownCode.slice(4)
                      : dlg.making ? "…" : dlg.failed ? I18n.s.shareCodeFailed : !dlg.anything ? I18n.s.shareNothingTicked : "…"
                color: dlg.shownCode ? Theme.text : Theme.dim
                font.pixelSize: dlg.shownCode ? Theme.px(Theme.phone ? 46 : 60) : Theme.fontNormal
                font.bold: true
                font.letterSpacing: dlg.shownCode ? Theme.px(4) : 0
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                visible: !dlg.cloudMode && !dlg.info.remoteOn
                text: I18n.s.shareNeedsRemote
                color: "#fbbf24"; font.pixelSize: Theme.fontNormal
                wrapMode: Text.WordWrap
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                visible: dlg.cloudMode || !!dlg.info.remoteOn
                text: dlg.cloudMode ? I18n.s.shareStepsCode : I18n.s.shareSteps
                color: Theme.text; font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
                lineHeight: 1.25
            }
            // What goes: a tick per part, OK switches it.
            Column {
                visible: dlg.cloudMode || !!dlg.info.remoteOn
                spacing: 0
                Repeater {
                    id: parts
                    model: [
                        { key: "addons", label: I18n.s.sharePartAddons.arg(dlg.info.addonCount || 0) },
                        { key: "settings", label: I18n.s.sharePartSettings },
                        { key: "favorites", label: I18n.s.sharePartFavorites.arg(dlg.info.favoriteCount || 0) },
                        { key: "picks", label: I18n.s.sharePartPicks }
                    ]
                    TvButton {
                        id: partBtn
                        objectName: "part_" + modelData.key
                        height: Theme.px(52)
                        text: modelData.label
                        icon: dlg.include[modelData.key] ? "☑" : "☐"
                        selected: dlg.include[modelData.key] === true
                        onClicked: dlg.toggle(modelData.key)
                        Keys.onUpPressed: if (index > 0) parts.itemAt(index - 1).forceActiveFocus()
                        Keys.onDownPressed: index < 3 ? parts.itemAt(index + 1).forceActiveFocus() : closeBtn.forceActiveFocus()
                        Component.onCompleted: if (index === 0) dlg.firstPart = partBtn
                    }
                }
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                visible: dlg.cloudMode || !!dlg.info.remoteOn
                text: (dlg.info.shared || []).length
                      ? I18n.s.shareGoes.arg((dlg.info.shared || []).length) + "  " + (dlg.info.shared || []).join(" · ")
                      : I18n.s.shareNothing
                color: Theme.accent2; font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
                maximumLineCount: 4
                elide: Text.ElideRight
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                visible: (dlg.info.skipped || []).length > 0
                text: I18n.s.shareSkipped.arg((dlg.info.skipped || []).join(", "))
                color: Theme.dim; font.pixelSize: Theme.fs(17)
                wrapMode: Text.WordWrap
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                visible: dlg.cloudMode || !!dlg.info.remoteOn
                text: I18n.s.shareKeepsAll
                color: Theme.dim; font.pixelSize: Theme.fs(17)
                wrapMode: Text.WordWrap
            }
            TvButton {
                id: closeBtn
                text: I18n.s.close
                Keys.onUpPressed: if (parts.count) parts.itemAt(parts.count - 1).forceActiveFocus()
                onClicked: dlg.close()
            }
        }
        }
    }
}
