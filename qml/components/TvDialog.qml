import QtQuick
import PrivaTV
import PrivaTV.Core

// "Ver na TV": which TV. The ones whose browser is open at this phone's
// address, the ones with a player of their own (DLNA), and how to add one:
// the address to type, in big letters. A TV that opens it shows up at once.
FocusScope {
    id: dlg
    anchors.fill: parent
    visible: false
    z: 100
    property var what: null
    property Item returnFocus: null
    signal chosen(string id, string name, var what)

    readonly property bool wifi: Remote.tvAddress !== "" && Remote.tvAddress.indexOf("127.") !== 0

    function open(w) {
        what = w
        returnFocus = Window.activeFocusItem
        if (!Remote.running) Settings.set("remoteEnabled", true)
        Remote.findTvs()
        visible = true
        Qt.callLater(function() { (list.count ? list : closeBtn).forceActiveFocus() })
    }
    function close() {
        visible = false
        if (what && what.cancelled) what.cancelled()
        Theme.nav.restoreFocus(returnFocus)
    }
    function pick(t) {
        visible = false
        chosen(t.id, t.name, what)
    }
    Timer { interval: 5000; repeat: true; running: dlg.visible; onTriggered: Remote.findTvs() }

    Keys.onEscapePressed: close()
    Keys.onBackPressed: close()

    Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.78 }
    MouseArea { anchors.fill: parent; onClicked: dlg.close() }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(parent.width - Theme.px(32), Theme.px(1000))
        height: Math.min(parent.height - Theme.px(40), col.height + Theme.px(60))
        radius: Theme.px(26)
        color: Theme.panel
        border.color: Theme.accent
        border.width: Theme.px(2)
        MouseArea { anchors.fill: parent }

        Flickable {
            id: flick
            anchors { fill: parent; margins: Theme.px(30) }
            contentHeight: col.height
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            Column {
                id: col
                width: flick.width
                spacing: Theme.px(18)
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: I18n.s.tvPick
                    color: Theme.text
                    font.pixelSize: Theme.fontLarge; font.bold: true
                    wrapMode: Text.WordWrap
                }
                ListView {
                    id: list
                    width: parent.width
                    height: contentHeight
                    interactive: false
                    visible: count > 0
                    model: Remote.tvs
                    // (One that has just shown up: ready for OK.)
                    onCountChanged: if (dlg.visible && count && closeBtn.activeFocus) forceActiveFocus()
                    spacing: Theme.px(6)
                    keyNavigationEnabled: true
                    Keys.onDownPressed: if (currentIndex < count - 1) incrementCurrentIndex(); else closeBtn.forceActiveFocus()
                    Keys.onReturnPressed: if (Remote.tvs[currentIndex]) dlg.pick(Remote.tvs[currentIndex])
                    Keys.onEnterPressed: if (Remote.tvs[currentIndex]) dlg.pick(Remote.tvs[currentIndex])
                    delegate: Item {
                        id: row
                        required property var modelData
                        required property int index
                        width: list.width
                        height: Math.max(Theme.px(92), names.height + Theme.px(24))
                        Rectangle {
                            anchors.fill: parent; radius: Theme.px(14)
                            color: tap.pressed || (list.activeFocus && row.ListView.isCurrentItem) ? Theme.panel2 : "transparent"
                        }
                        LineIcon {
                            id: ic
                            x: Theme.px(12); anchors.verticalCenter: parent.verticalCenter
                            width: Theme.px(46); height: width
                            name: "tv"; color: Theme.accent2
                        }
                        Column {
                            id: names
                            anchors { left: ic.right; leftMargin: Theme.px(20); right: parent.right; verticalCenter: parent.verticalCenter }
                            spacing: Theme.px(4)
                            Text {
                                textFormat: Text.PlainText
                                width: parent.width
                                text: row.modelData.name
                                color: Theme.text; font.pixelSize: Theme.fontNormal; font.bold: true
                                elide: Text.ElideRight
                            }
                            Text {
                                textFormat: Text.PlainText
                                width: parent.width
                                text: row.modelData.kind === "web" ? I18n.s.tvByBrowser : I18n.s.tvByDlna
                                color: Theme.dim; font.pixelSize: Theme.fontSmall
                                wrapMode: Text.WordWrap
                            }
                        }
                        MouseArea { id: tap; anchors.fill: parent; onClicked: dlg.pick(row.modelData) }
                    }
                }
                Rectangle { visible: list.visible; width: parent.width; height: 1; color: "#22ffffff" }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    // (A TV's own player may not show the subtitles, or not know
                    // the film: the page in its browser does not depend on it.)
                    text: !dlg.wifi ? I18n.s.tvNoWifi : !list.visible ? I18n.s.tvHow
                        : Remote.tvs.some(function(t) { return t.kind === "web" }) ? I18n.s.tvHowOther : I18n.s.tvHowSubs
                    color: Theme.text
                    font.pixelSize: Theme.fontNormal
                    wrapMode: Text.WordWrap
                    lineHeight: 1.2
                }
                Text {
                    textFormat: Text.PlainText
                    visible: dlg.wifi
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: Remote.tvAddress
                    color: Theme.accent2
                    font.pixelSize: Theme.px(58); font.bold: true
                    fontSizeMode: Text.HorizontalFit; minimumPixelSize: Theme.fontNormal
                }
                Text {
                    textFormat: Text.PlainText
                    visible: dlg.wifi
                    width: parent.width
                    text: I18n.s.tvHowThen
                    color: Theme.dim
                    font.pixelSize: Theme.fontSmall
                    wrapMode: Text.WordWrap
                    lineHeight: 1.2
                }
                TvButton {
                    id: closeBtn
                    text: I18n.s.close
                    onClicked: dlg.close()
                    Keys.onUpPressed: if (list.visible) list.forceActiveFocus()
                }
            }
        }
    }
}
