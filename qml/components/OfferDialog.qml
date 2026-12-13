import QtQuick
import PrivaTV
import PrivaTV.Core

// Another JIMMY wants to share its add-ons: ask before installing. What
// this JIMMY already has stays as it is; only the new ones are added.
FocusScope {
    id: dlg
    anchors.fill: parent
    visible: false
    z: 101

    property Item returnFocus: null
    readonly property var fresh: Share.offer.filter(function(a) { return !a.installed })

    function open() {
        if (!visible) {
            returnFocus = Window.activeFocusItem
            visible = true
        }
        Qt.callLater(function() { (fresh.length ? yesBtn : noBtn).forceActiveFocus() })
    }
    function close() {
        visible = false
        if (returnFocus) returnFocus.forceActiveFocus()
    }
    function no() { Share.decline(); close() }

    Keys.onEscapePressed: no()
    Keys.onBackPressed: no()
    Keys.onPressed: (event) => { if (event.key === Qt.Key_Backspace) { no(); event.accepted = true } }

    Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.75 }
    MouseArea { anchors.fill: parent }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(parent.width * 0.7, Theme.px(1000))
        height: col.implicitHeight + Theme.px(100)
        radius: Theme.px(28)
        color: Theme.panel
        border.color: Theme.accent
        border.width: Theme.px(2)

        Column {
            id: col
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.px(50) }
            spacing: Theme.px(18)
            Text {
                width: parent.width
                text: I18n.s.offerTitle.arg(Share.offerFrom)
                color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
                wrapMode: Text.WordWrap
            }
            Text {
                width: parent.width
                text: dlg.fresh.length ? I18n.s.offerNew.arg(dlg.fresh.length) : I18n.s.offerNone
                color: Theme.dim; font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
            }
            Flow {
                width: parent.width
                spacing: Theme.px(10)
                Repeater {
                    model: Share.offer.slice(0, 24)
                    Rectangle {
                        height: Theme.px(46)
                        width: chip.implicitWidth + Theme.px(32)
                        radius: height / 2
                        color: modelData.installed ? "transparent" : Theme.panel2
                        border.color: Theme.panel2; border.width: Theme.px(2)
                        Text {
                            id: chip
                            anchors.centerIn: parent
                            text: (modelData.installed ? "✓ " : "+ ") + modelData.name
                            color: modelData.installed ? Theme.dim : Theme.text
                            font.pixelSize: Theme.px(18)
                        }
                    }
                }
            }
            Row {
                spacing: Theme.px(16)
                topPadding: Theme.px(10)
                TvButton {
                    id: yesBtn
                    visible: dlg.fresh.length > 0
                    primary: true
                    text: I18n.s.offerInstall.arg(dlg.fresh.length)
                    onClicked: { Share.accept(); dlg.close() }
                    KeyNavigation.right: noBtn
                }
                TvButton {
                    id: noBtn
                    text: dlg.fresh.length ? I18n.s.offerLater : I18n.s.close
                    onClicked: dlg.no()
                    KeyNavigation.left: yesBtn
                }
            }
        }
    }
}
