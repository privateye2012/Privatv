import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// Installed add-ons and installing new ones by URL (same as Stremio).
FocusScope {
    id: page
    property bool installing: false
    property bool discover: false        // false: installed, true: official catalogue
    property var catalog: []
    property bool loadingCatalog: false

    function showDiscover(on) {
        discover = on
        list.currentIndex = 0
        if (on) {
            loadingCatalog = true
            Addons.browse(function(l) { page.catalog = l; page.loadingCatalog = false })
        }
    }
    Connections {
        target: Addons
        function onAddonsChanged() {
            if (!page.discover) return
            Addons.browse(function(l) {
                var i = list.currentIndex
                page.catalog = l
                list.currentIndex = Math.min(i, l.length - 1)
            })
        }
    }
    function installFromCatalog(item) {
        installing = true
        Addons.install(item.transportUrl, function(ok, message) {
            page.installing = false
            Theme.nav.toast(ok ? I18n.s.addonInstalled + ": " + message : I18n.s.addonFailed)
        })
    }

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
        text: I18n.s.addonsHint
        color: Theme.dim
        font.pixelSize: Theme.fontSmall
        wrapMode: Text.WordWrap
    }

    // The phone is the easy way to type an address.
    Rectangle {
        id: phoneTip
        visible: Remote.running && Remote.addresses.length > 0
        anchors { left: heading.left; top: hint.bottom; topMargin: Theme.px(18) }
        width: Math.min(page.width - Theme.px(120), tipText.implicitWidth + Theme.px(48))
        height: visible ? tipText.implicitHeight + Theme.px(28) : 0
        radius: Theme.px(14)
        color: Theme.panel
        border.color: Theme.accent; border.width: Theme.px(2)
        Text {
            id: tipText
            anchors { left: parent.left; leftMargin: Theme.px(24); verticalCenter: parent.verticalCenter }
            width: page.width - Theme.px(170)
            text: "📱  " + I18n.s.addonsPhone.replace("%1", Remote.addresses.length ? Remote.addresses[0] : "")
                                             .replace("%2", Settings.values.remotePin)
            color: Theme.text
            font.pixelSize: Theme.fontSmall
            wrapMode: Text.WordWrap
        }
    }

    Row {
        id: installRow
        anchors { left: heading.left; top: phoneTip.visible ? phoneTip.bottom : hint.bottom; topMargin: Theme.px(24) }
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
            Keys.onDownPressed: tabInstalled.forceActiveFocus()
            KeyNavigation.right: installBtn
        }
        TvButton {
            id: installBtn
            primary: true
            text: page.installing ? I18n.s.loading : I18n.s.install
            height: Theme.px(68)
            onClicked: page.install()
            KeyNavigation.left: urlField
            Keys.onDownPressed: tabInstalled.forceActiveFocus()
        }
    }

    Row {
        id: tabs
        anchors { left: heading.left; top: installRow.bottom; topMargin: Theme.px(24) }
        spacing: Theme.px(12)
        TvButton {
            id: tabInstalled
            text: I18n.s.addonsInstalled
            primary: !page.discover
            onClicked: page.showDiscover(false)
            KeyNavigation.right: tabDiscover
            KeyNavigation.up: urlField
            Keys.onDownPressed: list.forceActiveFocus()
        }
        TvButton {
            id: tabDiscover
            text: I18n.s.addonsDiscover
            primary: page.discover
            onClicked: page.showDiscover(true)
            KeyNavigation.left: tabInstalled
            KeyNavigation.up: urlField
            Keys.onDownPressed: list.forceActiveFocus()
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: page.discover
            text: page.loadingCatalog ? I18n.s.loading : I18n.s.addonsDiscoverHint
            color: Theme.dim; font.pixelSize: Theme.fontSmall
        }
    }

    ListView {
        id: list
        anchors { top: tabs.bottom; topMargin: Theme.px(24); left: parent.left; leftMargin: Theme.px(60); right: parent.right; rightMargin: Theme.px(60); bottom: parent.bottom }
        model: page.discover ? page.catalog : Addons.addons
        clip: true
        spacing: Theme.px(12)
        keyNavigationEnabled: true
        highlightMoveDuration: Theme.normal
        Keys.onUpPressed: (event) => {
            if (currentIndex > 0) currentIndex--
            else (page.discover ? tabDiscover : tabInstalled).forceActiveFocus()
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
                    text: modelData.name + (modelData.version ? "  ·  " + modelData.version : "")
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
                    id: getBtn
                    visible: page.discover
                    focus: page.discover
                    primary: !modelData.installed && !modelData.needsSetup
                    text: modelData.installed ? I18n.s.addonsInstalledOne
                          : modelData.needsSetup ? I18n.s.addonsSetupPhone : I18n.s.install
                    onClicked: if (!modelData.installed && !modelData.needsSetup && !page.installing) page.installFromCatalog(modelData)
                }
                TvButton {
                    id: upBtn
                    visible: !page.discover
                    text: "▲"
                    focus: !page.discover
                    onClicked: Addons.move(modelData.transportUrl, -1)
                    KeyNavigation.right: downBtn
                }
                TvButton {
                    id: downBtn
                    visible: !page.discover
                    text: "▼"
                    onClicked: Addons.move(modelData.transportUrl, 1)
                    KeyNavigation.left: upBtn
                    KeyNavigation.right: removeBtn.visible ? removeBtn : null
                }
                TvButton {
                    id: removeBtn
                    visible: !page.discover && !modelData.protected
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
