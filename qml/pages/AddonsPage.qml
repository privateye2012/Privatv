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
    property string category: ""         // "" = all
    property string query: ""
    readonly property var categoryList: {
        var defs = [["", I18n.s.addonsCatAll], ["movie", I18n.s.movies], ["series", I18n.s.series],
                    ["anime", I18n.s.addonsCatAnime], ["subtitles", I18n.s.addonsCatSubs], ["tv", I18n.s.addonsCatTv]]
        var out = []
        for (var i = 0; i < defs.length; ++i) {
            var n = 0
            for (var j = 0; j < catalog.length; ++j)
                if (!defs[i][0] || (catalog[j].categories || []).indexOf(defs[i][0]) >= 0) n++
            if (n > 0 || !defs[i][0]) out.push({ id: defs[i][0], label: defs[i][1] + "  " + n })
        }
        return out
    }
    // The catalogue as shown: category and search applied.
    readonly property var shown: {
        var q = query.trim().toLowerCase()
        return catalog.filter(function(x) {
            return (!category || (x.categories || []).indexOf(category) >= 0)
                && (!q || (x.name + " " + (x.description || "")).toLowerCase().indexOf(q) >= 0)
        })
    }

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
            // The lists are made again: the remote stays on the one it was
            // on (or in its place, if it is gone).
            var i = list.currentIndex, on = page.installed[i]
            page.installed = Addons.addons
            if (!page.discover) {
                for (var k = 0; on && k < page.installed.length; ++k)
                    if (page.installed[k].transportUrl === on.transportUrl) i = k
                page.stayAt(i)
                return
            }
            Addons.browse(function(l) {
                page.catalog = l
                page.stayAt(i)
            })
        }
    }
    property var installed: []
    function stayAt(i) {
        list.currentIndex = Math.max(0, Math.min(i, list.count - 1))
        list.positionViewAtIndex(list.currentIndex, ListView.Contain)
    }
    // And on the same button: ▼ pressed twice moves the same one twice.
    property string act: "up"
    function change(url, what) {
        act = what === "down" ? "down" : "up"
        if (what === "remove") Addons.remove(url)
        else Addons.move(url, what === "up" ? -1 : 1)
    }
    function installFromCatalog(item) {
        installing = true
        Addons.install(item.transportUrl, function(ok, message) {
            page.installing = false
            Theme.nav.toast(ok ? I18n.s.addonInstalled + ": " + message : I18n.s.addonFailed)
        })
    }

    Component.onCompleted: { installed = Addons.addons; list.forceActiveFocus() }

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
        textFormat: Text.PlainText
        id: heading
        x: Theme.px(Theme.phone ? 30 : 60); y: Theme.px(Theme.phone ? 34 : 50)
        text: I18n.s.addons
        color: Theme.text
        font.pixelSize: Theme.phone ? Theme.fontLarge * 1.3 : Theme.fontTitle
        font.bold: true
    }
    ReceiveShareDialog { id: receiveDialog }
    ShareDialog { id: shareDialog }
    function devShare() { shareDialog.open() }
    function devReceive(code) { receiveDialog.open(); if (code) receiveDialog.enter(code) }

    Text {
        textFormat: Text.PlainText
        id: hint
        anchors { left: heading.left; top: heading.bottom; topMargin: Theme.px(10) }
        width: parent.width - Theme.px(Theme.phone ? 60 : 120)
        text: I18n.s.addonsHint
        color: Theme.dim
        font.pixelSize: Theme.fontSmall
        wrapMode: Text.WordWrap
    }

    // Share these add-ons with a friend, or receive theirs: code or QR.
    Row {
        id: shareRow
        anchors { left: heading.left; top: hint.bottom; topMargin: Theme.px(18) }
        spacing: Theme.px(16)
        ShareTile {
            id: shareTile
            objectName: "shareTile"
            icon: "▦"
            title: I18n.s.shareAddons
            subtitle: I18n.s.shareAddonsHint
            onClicked: shareDialog.open()
            KeyNavigation.right: receiveTile
            Keys.onDownPressed: urlField.forceActiveFocus()
        }
        ShareTile {
            id: receiveTile
            objectName: "receiveTile"
            icon: "⤓"
            title: I18n.s.receiveAddons
            subtitle: I18n.s.receiveAddonsHint
            onClicked: receiveDialog.open()
            KeyNavigation.left: shareTile
            Keys.onDownPressed: urlField.forceActiveFocus()
        }
    }
    component ShareTile: Rectangle {
        id: tile
        property string icon: ""
        property string title: ""
        property string subtitle: ""
        signal clicked()
        activeFocusOnTab: true
        width: Theme.phone ? (page.width - Theme.px(60) - shareRow.spacing) / 2 : Theme.px(520)
        height: Theme.px(Theme.phone ? 120 : 92)
        radius: Theme.px(16)
        color: tile.activeFocus || tileMouse.containsMouse ? Theme.panel2 : Theme.panel
        border.color: tile.activeFocus ? Theme.focus : Theme.accent
        border.width: Theme.px(tile.activeFocus ? 3 : 2)
        Text {
            textFormat: Text.PlainText
            id: tileIcon
            anchors { left: parent.left; leftMargin: Theme.px(Theme.phone ? 16 : 24); verticalCenter: parent.verticalCenter }
            text: tile.icon
            color: Theme.accent2
            font.pixelSize: Theme.fs(36)
        }
        Column {
            anchors { left: tileIcon.right; leftMargin: Theme.px(Theme.phone ? 12 : 20); right: parent.right; rightMargin: Theme.px(12); verticalCenter: parent.verticalCenter }
            spacing: Theme.px(4)
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: tile.title
                color: Theme.text; font.pixelSize: Theme.fontNormal; font.bold: true
                elide: Text.ElideRight
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: tile.subtitle
                color: Theme.dim; font.pixelSize: Theme.fs(18)
                wrapMode: Text.WordWrap
                maximumLineCount: Theme.phone ? 2 : 1
                elide: Text.ElideRight
            }
        }
        Keys.onReturnPressed: tile.clicked()
        Keys.onEnterPressed: tile.clicked()
        Keys.onSpacePressed: tile.clicked()
        MouseArea {
            id: tileMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: { tile.forceActiveFocus(); tile.clicked() }
        }
    }

    // The phone is the easy way to type an address.
    Rectangle {
        id: phoneTip
        // (On the phone itself: no need.)
        visible: !Theme.phone && Remote.running && Remote.addresses.length > 0
        anchors { left: heading.left; top: shareRow.bottom; topMargin: Theme.px(18) }
        width: Math.min(page.width - Theme.px(120), tipText.implicitWidth + Theme.px(48))
        height: visible ? tipText.implicitHeight + Theme.px(28) : 0
        radius: Theme.px(14)
        color: Theme.panel
        border.color: Theme.accent; border.width: Theme.px(2)
        Text {
            textFormat: Text.PlainText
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
        anchors { left: heading.left; top: phoneTip.visible ? phoneTip.bottom : shareRow.bottom; topMargin: Theme.px(24) }
        spacing: Theme.px(16)
        TextField {
            id: urlField
            width: Theme.phone ? page.width - heading.x - Theme.px(24) - installBtn.width - installRow.spacing : page.width - Theme.px(400)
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
            Keys.onUpPressed: shareTile.forceActiveFocus()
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
            Keys.onUpPressed: shareTile.forceActiveFocus()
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
            Keys.onDownPressed: (page.discover ? findField : list).forceActiveFocus()
        }
        Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            visible: page.discover
            width: Math.min(implicitWidth, Math.max(0, list.width - x))
            elide: Text.ElideRight
            text: page.loadingCatalog ? I18n.s.loading : Theme.phone ? "" : I18n.s.addonsDiscoverHint
            color: Theme.dim; font.pixelSize: Theme.fontSmall
        }
    }

    // Discover: search and categories (on as many lines as it takes).
    Flow {
        id: filters
        visible: page.discover
        anchors { left: heading.left; top: tabs.bottom; topMargin: Theme.px(20); right: list.right }
        height: visible ? implicitHeight : 0
        spacing: Theme.px(12)
        TextField {
            id: findField
            width: Theme.phone ? filters.width : Theme.px(420); height: Theme.px(60)
            placeholderText: I18n.s.addonsSearch
            placeholderTextColor: Theme.dim
            color: Theme.text
            font.pixelSize: Theme.fontSmall
            leftPadding: Theme.px(62)
            onTextChanged: { page.query = text; list.currentIndex = 0 }
            background: Rectangle {
                radius: Theme.px(14)
                color: Theme.panel
                border.color: findField.activeFocus ? Theme.focus : Theme.panel2
                border.width: Theme.px(3)
                LineIcon {
                    anchors { left: parent.left; leftMargin: Theme.px(22); verticalCenter: parent.verticalCenter }
                    width: Theme.px(28); height: width
                    name: "search"; color: Theme.dim
                }
            }
            Keys.onUpPressed: tabDiscover.forceActiveFocus()
            Keys.onDownPressed: list.forceActiveFocus()
            Keys.onReturnPressed: list.forceActiveFocus()
            Keys.onRightPressed: (event) => {
                if (cursorPosition >= text.length && catRepeater.count) catRepeater.itemAt(0).forceActiveFocus()
                else event.accepted = false
            }
        }
        Repeater {
            id: catRepeater
            model: page.categoryList
            TvButton {
                height: Theme.px(60)
                text: modelData.label
                primary: page.category === modelData.id
                onClicked: { page.category = modelData.id; list.currentIndex = 0 }
                Keys.onLeftPressed: (index > 0 ? catRepeater.itemAt(index - 1) : findField).forceActiveFocus()
                Keys.onRightPressed: if (index < catRepeater.count - 1) catRepeater.itemAt(index + 1).forceActiveFocus()
                Keys.onUpPressed: tabDiscover.forceActiveFocus()
                Keys.onDownPressed: list.forceActiveFocus()
            }
        }
    }
    Text {
        textFormat: Text.PlainText
        visible: page.discover && !page.loadingCatalog && page.shown.length === 0
        anchors { left: heading.left; top: filters.bottom; topMargin: Theme.px(30) }
        text: I18n.s.addonsNone
        color: Theme.dim; font.pixelSize: Theme.fontNormal
    }

    ListView {
        id: list
        anchors { top: filters.visible ? filters.bottom : tabs.bottom; topMargin: Theme.px(24); left: parent.left; leftMargin: Theme.px(Theme.phone ? 30 : 60); right: parent.right; rightMargin: Theme.px(Theme.phone ? 30 : 60); bottom: parent.bottom }
        model: page.discover ? page.shown : page.installed
        clip: true
        spacing: Theme.px(12)
        keyNavigationEnabled: true
        highlightMoveDuration: Theme.normal
        Keys.onUpPressed: (event) => {
            if (currentIndex > 0) currentIndex--
            else (page.discover ? findField : tabInstalled).forceActiveFocus()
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
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    visible: !modelData.logo
                    text: (modelData.name || "?").charAt(0)
                    color: Theme.accent2
                    font.pixelSize: Theme.fs(36); font.bold: true
                }
            }
            Column {
                anchors { left: logoBox.right; leftMargin: Theme.px(24); right: actions.left; rightMargin: Theme.px(20); verticalCenter: parent.verticalCenter }
                spacing: Theme.px(6)
                Text {
                    textFormat: Text.PlainText
                    text: modelData.name + (modelData.version ? "  ·  " + modelData.version : "")
                    color: Theme.text; font.pixelSize: Theme.fontNormal; font.bold: true
                }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: modelData.description || modelData.transportUrl
                    color: Theme.dim; font.pixelSize: Theme.fs(18)
                    wrapMode: Theme.phone ? Text.Wrap : Text.NoWrap; maximumLineCount: Theme.phone ? 2 : 1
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
                    visible: !page.discover && !Theme.phone
                    text: "▲"
                    focus: !page.discover && page.act !== "down"
                    onClicked: page.change(modelData.transportUrl, "up")
                    KeyNavigation.right: downBtn
                }
                TvButton {
                    id: downBtn
                    visible: !page.discover && !Theme.phone
                    text: "▼"
                    focus: !page.discover && page.act === "down"
                    onClicked: page.change(modelData.transportUrl, "down")
                    KeyNavigation.left: upBtn
                    KeyNavigation.right: removeBtn.visible ? removeBtn : null
                }
                TvButton {
                    id: removeBtn
                    visible: !page.discover && !modelData.protected
                    text: I18n.s.remove
                    onClicked: page.change(modelData.transportUrl, "remove")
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
