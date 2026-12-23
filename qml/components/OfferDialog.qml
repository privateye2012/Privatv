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
    readonly property var parts: Share.offerParts
    // What the person takes: all on; OK on a line switches it.
    property var take: ({ addons: true, settings: true, favorites: true, picks: true })
    readonly property var lines: {
        var l = []
        if (fresh.length) l.push({ key: "addons", label: I18n.s.offerPartAddons.arg(fresh.length) })
        if (parts.settings) l.push({ key: "settings", label: I18n.s.offerPartSettings.arg(parts.settings) })
        if (parts.favorites) l.push({ key: "favorites", label: I18n.s.offerPartFavorites.arg(parts.favorites) })
        if (parts.picks) l.push({ key: "picks", label: I18n.s.offerPartPicks.arg(parts.picks) })
        return l
    }
    readonly property bool anything: lines.some(function(x) { return take[x.key] })
    function toggle(key) { var c = Object.assign({}, take); c[key] = !c[key]; take = c }

    function open() {
        if (!visible) {
            returnFocus = Window.activeFocusItem
            visible = true
            take = { addons: true, settings: true, favorites: true, picks: true }
        }
        Qt.callLater(function() { (lines.length ? yesBtn : noBtn).forceActiveFocus() })
    }
    function close() {
        visible = false
        Theme.nav.restoreFocus(returnFocus)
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
                textFormat: Text.PlainText
                width: parent.width
                text: I18n.s.offerTitleAll.arg(Share.offerFrom)
                color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
                wrapMode: Text.WordWrap
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: dlg.lines.length ? I18n.s.offerPick : I18n.s.offerNone
                color: Theme.dim; font.pixelSize: Theme.fontSmall
                wrapMode: Text.WordWrap
            }
            Column {
                Repeater {
                    id: lineRep
                    model: dlg.lines
                    TvButton {
                        height: Theme.px(52)
                        text: modelData.label
                        icon: dlg.take[modelData.key] ? "☑" : "☐"
                        selected: dlg.take[modelData.key] === true
                        onClicked: dlg.toggle(modelData.key)
                        Keys.onUpPressed: if (index > 0) lineRep.itemAt(index - 1).forceActiveFocus()
                        Keys.onDownPressed: index < lineRep.count - 1 ? lineRep.itemAt(index + 1).forceActiveFocus() : yesBtn.forceActiveFocus()
                    }
                }
            }
            Flow {
                visible: dlg.fresh.length > 0 && dlg.take.addons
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
                            textFormat: Text.PlainText
                            id: chip
                            anchors.centerIn: parent
                            text: (modelData.installed ? "✓ " : "+ ") + modelData.name
                            color: modelData.installed ? Theme.dim : Theme.text
                            font.pixelSize: Theme.fs(18)
                        }
                    }
                }
            }
            Row {
                spacing: Theme.px(16)
                topPadding: Theme.px(10)
                TvButton {
                    id: yesBtn
                    visible: dlg.lines.length > 0
                    enabled: dlg.anything
                    opacity: enabled ? 1 : 0.4
                    primary: true
                    text: I18n.s.offerAccept
                    onClicked: { Share.accept(dlg.take); dlg.close() }
                    KeyNavigation.right: noBtn
                    Keys.onUpPressed: if (lineRep.count) lineRep.itemAt(lineRep.count - 1).forceActiveFocus()
                }
                TvButton {
                    id: noBtn
                    text: dlg.lines.length ? I18n.s.offerLater : I18n.s.close
                    onClicked: dlg.no()
                    KeyNavigation.left: yesBtn
                    Keys.onUpPressed: if (lineRep.count) lineRep.itemAt(lineRep.count - 1).forceActiveFocus()
                }
            }
        }
    }
}
