import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// Installed add-ons and installing new ones by URL (same as Stremio).
FocusScope {
    id: page
    property bool installing: false

    Component.onCompleted: list.forceActiveFocus()

    function install() {
        var u = urlField.text.trim()
        if (!u) return
        installing = true
        Addons.install(u, function(ok, message) {
            page.installing = false
            if (ok) {
                urlField.text = ""
                Theme.nav.toast(I18n.s.addonInstalled + ": " + message)
            } else {
                Theme.nav.toast(I18n.s.addonFailed)
            }
        })
    }

    Text {
        id: heading
        x: Theme.px(60); y: Theme.px(50)
        text: I18n.s.addons
        color: Theme.text
        font.pixelSize: Theme.fontTitle
        font.bold: true
    }
    Text {
        id: hint
        anchors { left: heading.left; top: heading.bottom; topMargin: Theme.px(10) }
        width: parent.width - Theme.px(120)
        text: I18n.s.addonsHint + (Remote.running && Remote.addresses.length
              ? "   ·   " + I18n.s.remote + ": " + Remote.addresses[0] + "  (" + I18n.s.pin + " " + Settings.values.remotePin + ")" : "")
        color: Theme.dim
        font.pixelSize: Theme.fontSmall
        wrapMode: Text.WordWrap
    }

    Row {
        id: installRow
        anchors { left: heading.left; top: hint.bottom; topMargin: Theme.px(24) }
        spacing: Theme.px(16)
        TextField {
            id: urlField
            width: page.width - Theme.px(400)
            height: Theme.px(68)
            placeholderText: I18n.s.addonUrlHint
            placeholderTextColor: Theme.dim
            color: Theme.text
            font.pixelSize: Theme.fontSmall
            leftPadding: Theme.px(24)
            selectByMouse: true
            background: Rectangle {
                radius: Theme.px(14)
                color: Theme.panel
                border.color: urlField.activeFocus ? Theme.focus : Theme.panel2
                border.width: Theme.px(3)
            }
            Keys.onReturnPressed: page.install()
            Keys.onDownPressed: list.forceActiveFocus()
            KeyNavigation.right: installBtn
        }
        TvButton {
            id: installBtn
            primary: true
            text: page.installing ? I18n.s.loading : I18n.s.install
            height: Theme.px(68)
            onClicked: page.install()
            KeyNavigation.left: urlField
            Keys.onDownPressed: list.forceActiveFocus()
        }
    }

    ListView {
        id: list
        anchors { top: installRow.bottom; topMargin: Theme.px(30); left: parent.left; leftMargin: Theme.px(60); right: parent.right; rightMargin: Theme.px(60); bottom: parent.bottom }
        model: Addons.addons
        clip: true
        spacing: Theme.px(12)
        keyNavigationEnabled: true
        highlightMoveDuration: Theme.normal
        Keys.onUpPressed: (event) => {
            if (currentIndex > 0) currentIndex--
            else urlField.forceActiveFocus()
        }

        delegate: FocusScope {
            id: entry
            width: list.width
            height: Theme.px(120)
            focus: ListView.isCurrentItem
            readonly property bool sel: entry.activeFocus

            Rectangle {
                anchors.fill: parent
                radius: Theme.px(16)
                color: entry.sel ? Theme.panel2 : Theme.panel
                border.color: entry.sel ? Theme.focus : "transparent"
                border.width: Theme.px(3)
            }
            Rectangle {
                id: logoBox
                anchors { left: parent.left; leftMargin: Theme.px(20); verticalCenter: parent.verticalCenter }
                width: Theme.px(80); height: width; radius: Theme.px(12)
                color: Theme.bg
                Image {
                    anchors.fill: parent; anchors.margins: Theme.px(8)
                    source: modelData.logo || ""
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    sourceSize.width: width
                }
                Text {
                    anchors.centerIn: parent
                    visible: !modelData.logo
                    text: (modelData.name || "?").charAt(0)
                    color: Theme.accent2
                    font.pixelSize: Theme.px(36); font.bold: true
                }
            }
            Column {
                anchors { left: logoBox.right; leftMargin: Theme.px(24); right: actions.left; rightMargin: Theme.px(20); verticalCenter: parent.verticalCenter }
                spacing: Theme.px(6)
                Text {
                    text: modelData.name + "  ·  " + modelData.version
                    color: Theme.text; font.pixelSize: Theme.fontNormal; font.bold: true
                }
                Text {
                    width: parent.width
                    text: modelData.description || modelData.transportUrl
                    color: Theme.dim; font.pixelSize: Theme.px(18)
                    elide: Text.ElideRight
                }
            }
            Row {
                id: actions
                anchors { right: parent.right; rightMargin: Theme.px(20); verticalCenter: parent.verticalCenter }
                spacing: Theme.px(12)
                TvButton {
                    id: upBtn
                    text: "▲"
                    focus: true
                    onClicked: Addons.move(modelData.transportUrl, -1)
                    KeyNavigation.right: downBtn
                }
                TvButton {
                    id: downBtn
                    text: "▼"
                    onClicked: Addons.move(modelData.transportUrl, 1)
                    KeyNavigation.left: upBtn
                    KeyNavigation.right: removeBtn.visible ? removeBtn : null
                }
                TvButton {
                    id: removeBtn
                    visible: !modelData.protected
                    text: I18n.s.remove
                    onClicked: Addons.remove(modelData.transportUrl)
                    KeyNavigation.left: downBtn
                }
            }
            MouseArea {
                anchors.fill: parent
                z: -1
                onClicked: { list.currentIndex = index; list.forceActiveFocus() }
            }
        }
    }
}
