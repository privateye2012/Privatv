import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// All settings in one scrolling list. ↑/↓ move between rows, ←/→ change a
// value, OK edits text. Everything is saved immediately.
FocusScope {
    id: page

    readonly property bool android: Qt.platform.os === "android"
    function esc(t) { return String(t || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;") }
    function showSupport() {
        var cfg = Arcade.config
        var url = cfg.supportUrl || ""
        notice.show({
            title: I18n.s.supportTitle,
            body: esc(cfg.supportText || I18n.s.supportTextDefault)
                  + "<br><br><b>" + esc(I18n.s.supportNoPiracyTitle) + "</b><br>" + esc(I18n.s.supportNoPiracy)
                  + (cfg.supportMbway ? "<br><br><b>MB WAY:</b>  " + esc(cfg.supportMbway) : "")
                  + (!url && !cfg.supportMbway ? "<br><br>" + esc(I18n.s.supportSoon) : ""),
            note: I18n.s.supportDisclaimer,
            qrUrl: url, qrCaption: I18n.s.qrScanSupport,
            openUrl: url, openLabel: I18n.s.supportOpen
        })
    }
    readonly property string sourceUrl: "https://github.com/privateye2012/Privatv"
    function onOff() { return [{ value: true, label: I18n.s.on }, { value: false, label: I18n.s.off }] }
    function langList() {
        return I18n.languages.map(function(l) { return { value: l.code, label: l.name } })
    }

    // Rows are found each time: the Wi-Fi and Bluetooth lists change.
    function rows() {
        var r = []
        for (var g = 0; g < col.children.length; ++g) {
            var grp = col.children[g]
            if (!grp.visible) continue
            for (var i = 0; i < grp.children.length; ++i)
                if (grp.children[i].objectName === "row" && grp.children[i].visible) r.push({ item: grp.children[i], i: i })
        }
        // By position on screen (list items are added at the end of children);
        // before the first layout every y is 0, so fall back to the order.
        r.sort(function(a, b) { return (a.item.y - b.item.y) || (a.i - b.i) })
        return r.map(function(x) { return x.item })
    }
    Component.onCompleted: tabs.focusCurrent()

    // Categories: Conta, Geral, Rede, Leitor, Legendas e áudio...
    readonly property var cats: [
        { key: "account", label: I18n.s.account, show: Accounts.loginAvailable },
        { key: "general", label: I18n.s.general, show: true },
        { key: "network", label: I18n.s.network, show: !android },
        { key: "player", label: I18n.s.player, show: true },
        { key: "subs", label: I18n.s.subsAudio, show: true },
        { key: "alerts", label: I18n.s.alerts, show: true },
        { key: "tv", label: I18n.s.tvSection, show: true },
        { key: "ai", label: I18n.s.aiSection, show: true },
        { key: "more", label: I18n.s.settingsMore, show: true },
        { key: "about", label: I18n.s.about, show: true }
    ].filter(function(c) { return c.show })
    property string cat: "general"
    onCatChanged: flick.contentY = 0
    // A row that had focus can disappear (signed in or out): go to the first one.
    function fixFocus() {
        var f = Window.activeFocusItem
        if (!page.visible || (f && f !== page && f.visible)) return
        var r = rows()
        if (r.length) { r[0].forceActiveFocus(); ensureVisible(r[0]) }
    }
    onActiveFocusChanged: if (activeFocus) Qt.callLater(fixFocus)
    function move(d) {
        var vis = rows()
        var i = 0
        for (var k = 0; k < vis.length; ++k) if (vis[k].activeFocus) i = k
        var n = Math.max(0, Math.min(vis.length - 1, i + d))
        if (n === i) return false
        vis[n].forceActiveFocus()
        ensureVisible(vis[n])
        return true
    }
    function ensureVisible(item) {
        var y = item.mapToItem(col, 0, 0).y
        var m = Theme.px(120)
        if (y - m < flick.contentY) flick.contentY = Math.max(0, y - m)
        else if (y + item.height + m > flick.contentY + flick.height)
            flick.contentY = Math.min(flick.contentHeight - flick.height, y + item.height + m - flick.height)
    }
    function aiInfo() {
        var l = Ai.providers()
        for (var i = 0; i < l.length; ++i) if (l[i].value === Settings.values.aiProvider) return l[i]
        return {}
    }
    function syncText() {
        switch (Accounts.syncState) {
        case "syncing": return I18n.s.syncing
        case "error": return I18n.s.syncError
        case "expired": return I18n.s.syncExpired
        default:
            return Accounts.lastSync > 0 ? I18n.s.syncedAt + " " + Qt.formatDateTime(new Date(Accounts.lastSync), "dd/MM HH:mm") : ""
        }
    }
    function btSummary() {
        var c = System.btDevices.filter(function(d) { return d.connected })
        if (!c.length) return I18n.s.on
        return c.length === 1 ? c[0].name : I18n.s.btConnectedLabel + ": " + c.length
    }

    Keys.onUpPressed: (event) => { if (!move(-1)) tabs.focusCurrent() }
    Keys.onDownPressed: (event) => { event.accepted = move(1) }

    component Header: Text {
        textFormat: Text.PlainText
        topPadding: Theme.px(Theme.phone ? 22 : 36)
        bottomPadding: Theme.px(10)
        leftPadding: Theme.px(10)
        color: Theme.accent2
        font.pixelSize: Theme.phone ? Theme.fontNormal : Theme.fontLarge
        font.bold: true
    }
    component Info: Text {
        textFormat: Text.PlainText
        width: col.width
        leftPadding: Theme.px(24)
        rightPadding: Theme.px(24)
        color: Theme.dim
        font.pixelSize: Theme.fontSmall
        wrapMode: Text.WordWrap
    }
    component ActionRow: FocusScope {
        objectName: "row"
        property alias text: btn.text
        signal clicked()
        width: col.width
        height: Theme.px(90)
        onVisibleChanged: if (!visible) Qt.callLater(page.fixFocus)
        TvButton { id: btn; x: Theme.px(16); anchors.verticalCenter: parent.verticalCenter; focus: true; onClicked: parent.clicked() }
    }

    // Opens its own screen (Wi-Fi, Bluetooth). OK or ▶ opens it.
    component NavRow: FocusScope {
        id: nr
        objectName: "row"
        property string icon: ""
        property string label: ""
        property string value: ""
        signal open()
        width: col.width
        height: Theme.px(Theme.phone ? 100 : 84)
        Rectangle {
            anchors.fill: parent
            radius: Theme.px(14)
            color: nr.activeFocus ? Theme.panel2 : (ma.containsMouse || Theme.phone ? Theme.panel : "transparent")
            border.color: nr.activeFocus ? Theme.focus : "transparent"
            border.width: Theme.px(3)
        }
        Text {
            textFormat: Text.PlainText
            anchors { left: parent.left; leftMargin: Theme.px(24); verticalCenter: parent.verticalCenter }
            text: nr.icon + "   " + nr.label
            color: Theme.text
            font.pixelSize: Theme.fontNormal
        }
        Text {
            textFormat: Text.PlainText
            anchors { right: arrow.left; rightMargin: Theme.px(20); verticalCenter: parent.verticalCenter }
            width: Math.min(implicitWidth, nr.width * 0.55)
            horizontalAlignment: Text.AlignRight
            text: nr.value
            color: nr.activeFocus ? Theme.accent2 : Theme.dim
            font.pixelSize: Theme.fontSmall
            elide: Text.ElideRight
        }
        Text {
            textFormat: Text.PlainText
            id: arrow
            anchors { right: parent.right; rightMargin: Theme.px(24); verticalCenter: parent.verticalCenter }
            text: "›"; color: nr.activeFocus ? Theme.text : Theme.dim; font.pixelSize: Theme.fs(40)
        }
        MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; onClicked: { nr.forceActiveFocus(); nr.open() } }
        Keys.onReturnPressed: nr.open()
        Keys.onEnterPressed: nr.open()
        Keys.onRightPressed: nr.open()
    }

    Text {
        textFormat: Text.PlainText
        id: heading
        x: Theme.px(Theme.phone ? 24 : 60); y: Theme.px(Theme.phone ? 30 : 50)
        text: I18n.s.settings
        color: Theme.text
        font.pixelSize: Theme.phone ? Theme.fontTitle * 0.82 : Theme.fontTitle
        font.bold: true
    }

    FocusScope {
        id: tabs
        anchors { left: Theme.phone ? parent.left : heading.left; leftMargin: Theme.phone ? 0 : -Theme.px(10); top: heading.bottom
                  topMargin: Theme.px(Theme.phone ? 12 : 20); right: parent.right; rightMargin: Theme.phone ? 0 : Theme.px(60) }
        height: tabRow.height
        property int current: Math.max(0, page.cats.findIndex(function(c) { return c.key === page.cat }))
        function focusCurrent() { var b = tabRep.itemAt(current); if (b) b.forceActiveFocus() }
        function go(i) {
            if (i < 0 || i >= page.cats.length) return false
            page.cat = page.cats[i].key
            tabRep.itemAt(i).forceActiveFocus()
            return true
        }
        // Phone: one line that slides sideways, not three lines of tabs.
        function reveal(b) {
            if (!Theme.phone || !b) return
            var m = Theme.px(40)
            if (b.x - m < tabFlick.contentX) tabFlick.contentX = Math.max(0, b.x - m)
            else if (b.x + b.width + m > tabFlick.contentX + tabFlick.width)
                tabFlick.contentX = Math.min(tabFlick.contentWidth - tabFlick.width, b.x + b.width + m - tabFlick.width)
        }
        Flickable {
            id: tabFlick
            width: parent.width
            height: tabRow.height
            contentWidth: Theme.phone ? tabRow.childrenRect.width + Theme.px(48) : width
            interactive: Theme.phone
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            clip: Theme.phone
            Behavior on contentX { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
        Flow {
            id: tabRow
            x: Theme.phone ? Theme.px(14) : 0
            width: Theme.phone ? Theme.px(4000) : parent.width
            spacing: Theme.px(10)
            Repeater {
                id: tabRep
                model: page.cats
                TvButton {
                    required property var modelData
                    required property int index
                    text: modelData.label
                    selected: page.cat === modelData.key
                    onClicked: page.cat = modelData.key
                    // Walking along the tabs shows each category at once.
                    onActiveFocusChanged: if (activeFocus) { page.cat = modelData.key; tabs.reveal(this) }
                    onSelectedChanged: if (selected) tabs.reveal(this)
                }
            }
        }
        }
        Keys.onLeftPressed: (event) => { if (!go(current - 1)) event.accepted = false }
        Keys.onRightPressed: go(current + 1)
        Keys.onUpPressed: (event) => event.accepted = true
        Keys.onDownPressed: {
            var r = page.rows()
            if (r.length) { r[0].forceActiveFocus(); page.ensureVisible(r[0]) }
        }
    }

    Flickable {
        id: flick
        anchors { top: tabs.bottom; topMargin: Theme.px(10); left: parent.left; leftMargin: Theme.px(Theme.phone ? 20 : 50)
                  right: parent.right; rightMargin: Theme.px(Theme.phone ? 20 : 80); bottom: parent.bottom }
        contentHeight: col.height + Theme.px(80)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Behavior on contentY { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }

        Column {
            id: col
            width: Math.min(flick.width, Theme.px(1300))
            spacing: Theme.px(6)

            // One category at a time (the tabs above).
            Column {
                readonly property string cat: "account"
                visible: page.cat === cat
                width: col.width
                spacing: Theme.px(6)
                Header { text: I18n.s.account; visible: Accounts.loginAvailable }
                Info {
                    visible: Accounts.loginAvailable
                    text: Accounts.current.signedIn ? I18n.s.signedInAs + " " + Accounts.current.email + "\n" + page.syncText()
                                                    : I18n.s.accountGuest
                }
                ActionRow {
                    visible: Accounts.loginAvailable && (!Accounts.current.signedIn || Accounts.syncState === "expired")
                    text: Accounts.current.signedIn ? I18n.s.signInAgain : I18n.s.accountSignIn
                    onClicked: Theme.nav.showAccount()
                }
                ActionRow {
                    visible: Accounts.current.signedIn && Accounts.syncState !== "expired"
                    text: Accounts.syncState === "syncing" ? I18n.s.syncing : I18n.s.syncNow
                    onClicked: Accounts.syncNow()
                }
                ActionRow {
                    visible: Accounts.current.signedIn
                    text: I18n.s.signOut
                    onClicked: Accounts.signOut()
                }
            }
            Column {
                readonly property string cat: "general"
                visible: page.cat === cat
                width: col.width
                spacing: Theme.px(6)
                Header { text: I18n.s.general }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.interfaceLanguage
                    options: page.langList()
                    value: Settings.values.language
                    onChosen: (v) => Settings.set("language", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.contentLanguage
                    options: [
                        { value: "pt-PT", label: "Português (Portugal)" },
                        { value: "pt-BR", label: "Português (Brasil)" },
                        { value: "en-US", label: "English" },
                        { value: "es-ES", label: "Español" },
                        { value: "fr-FR", label: "Français" }
                    ]
                    value: Settings.values.contentLanguage
                    onChosen: (v) => Settings.set("contentLanguage", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.uiScale
                    options: [0.8, 0.9, 1.0, 1.1, 1.25, 1.4].map(function(x) { return { value: x, label: Math.round(x * 100) + "%" } })
                    value: Settings.values.uiScale
                    onChosen: (v) => Settings.set("uiScale", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.animations
                    options: page.onOff()
                    value: Settings.values.animations
                    onChosen: (v) => Settings.set("animations", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.navSounds
                    hint: I18n.s.navSoundsHint
                    options: page.onOff()
                    value: Settings.values.navSounds
                    onChosen: (v) => { Settings.set("navSounds", v); if (v) NavSound.play(1) }
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    visible: TvHome.available
                    label: I18n.s.tvHomeSet
                    hint: I18n.s.tvHomeSetHint
                    options: page.onOff()
                    value: Settings.values.tvHome !== false
                    onChosen: (v) => Settings.set("tvHome", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.gamesSet
                    hint: I18n.s.gamesSetHint
                    options: page.onOff()
                    value: Settings.values.gamesOn !== false
                    onChosen: (v) => Settings.set("gamesOn", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    visible: !Theme.phone
                    label: I18n.s.heroTrailerSet
                    hint: I18n.s.heroTrailerSetHint
                    options: page.onOff()
                    value: Settings.values.heroTrailer !== false
                    onChosen: (v) => Settings.set("heroTrailer", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    visible: !Theme.phone
                    label: I18n.s.wideCardsSet
                    options: page.onOff()
                    value: Settings.values.wideCards !== false
                    onChosen: (v) => Settings.set("wideCards", v)
                }

                // ---------------------------------------------- Network
                // Android has its own network and Bluetooth settings.
            }
            Column {
                readonly property string cat: "network"
                visible: page.cat === cat
                width: col.width
                spacing: Theme.px(6)
                Header { text: I18n.s.network; visible: !page.android }
                NavRow {
                    visible: !page.android
                    icon: "📶"
                    label: I18n.s.wifi
                    value: !System.wifiAvailable ? I18n.s.unavailable
                           : !System.wifiEnabled ? I18n.s.off
                           : System.wifiStatus === "cable" ? I18n.s.wifiStatusCable
                           : System.wifiStatus || I18n.s.wifiStatusNone
                    onOpen: Theme.nav.openDevices("wifi")
                }
                NavRow {
                    visible: !page.android
                    icon: "ᛒ"
                    label: I18n.s.bluetooth
                    value: !System.btAvailable ? I18n.s.unavailable
                           : !System.btPowered ? I18n.s.off
                           : page.btSummary()
                    onOpen: Theme.nav.openDevices("bt")
                }
            }
            Column {
                readonly property string cat: "player"
                visible: page.cat === cat
                width: col.width
                spacing: Theme.px(6)
                Header { text: I18n.s.player }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.hwdec
                    hint: I18n.s.hwdecHint
                    options: [
                        { value: "auto-safe", label: I18n.s.auto },
                        { value: "auto-copy-safe", label: I18n.s.hwdecCopy },
                        { value: "drm,drm-copy", label: I18n.s.hwdecDrmDirect },
                        { value: "drm-copy", label: I18n.s.hwdecDrm },
                        { value: "no", label: I18n.s.off }
                    ]
                    value: Settings.values.hwdec
                    onChosen: (v) => Settings.set("hwdec", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    visible: System.filmLayer
                    label: I18n.s.filmPlace
                    hint: I18n.s.filmPlaceHint
                    options: [{ value: "auto", label: I18n.s.auto }, { value: "app", label: I18n.s.filmPlaceApp }]
                    value: Settings.values.filmPlace
                    onChosen: (v) => Settings.set("filmPlace", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.lowPower
                    hint: I18n.s.lowPowerHint
                    options: page.onOff()
                    value: Settings.values.lowPower
                    onChosen: (v) => Settings.set("lowPower", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.qualityDefault
                    hint: I18n.s.qualityDefaultHint
                    options: [{ value: "auto", label: I18n.s.qualityAuto }, { value: "4K", label: "4K" },
                              { value: "1080p", label: "1080p" }, { value: "720p", label: "720p" },
                              { value: "SD", label: I18n.s.qualitySD }]
                    value: Settings.values.quality || "auto"
                    onChosen: (v) => Settings.set("quality", v)
                }
                ActionRow {
                    text: System.speedState === "running" ? I18n.s.speedRunning
                          : System.speedState === "done" ? I18n.s.speedResult.replace("%1", System.speedMbps.toFixed(System.speedMbps < 10 ? 1 : 0))
                          : System.speedState === "error" ? I18n.s.speedError : I18n.s.speedTest
                    onClicked: System.speedTest()
                }
                ActionRow {
                    visible: System.speedState === "done" && Settings.values.quality !== System.speedQuality
                    text: I18n.s.speedUse.replace("%1", System.speedQuality === "SD" ? I18n.s.qualitySD : System.speedQuality)
                    onClicked: { Settings.set("quality", System.speedQuality); Theme.nav.toast(I18n.s.speedApplied) }
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.introAuto
                    hint: I18n.s.introAutoHint
                    options: page.onOff()
                    value: Settings.values.introAuto === true
                    onChosen: (v) => Settings.set("introAuto", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.autoNextSet
                    hint: I18n.s.autoNextSetHint
                    options: page.onOff()
                    value: Settings.values.autoNext !== false
                    onChosen: (v) => Settings.set("autoNext", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    visible: Settings.values.autoNext !== false
                    label: I18n.s.stillAskSet
                    hint: I18n.s.stillAskSetHint
                    options: [0, 2, 3, 4, 5, 8].map(function(x) { return { value: x, label: x === 0 ? I18n.s.off : I18n.s.stillAskAfter.arg(x) } })
                    value: Settings.values.stillAsk || 0
                    onChosen: (v) => Settings.set("stillAsk", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.spoilersSet
                    hint: I18n.s.spoilersSetHint
                    options: page.onOff()
                    value: Settings.values.hideSpoilers === true
                    onChosen: (v) => Settings.set("hideSpoilers", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    visible: System.filmLayer
                    label: I18n.s.matchRateSet
                    hint: I18n.s.matchRateSetHint
                    options: page.onOff()
                    value: Settings.values.matchRate === true
                    onChosen: (v) => Settings.set("matchRate", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.passthrough
                    hint: I18n.s.passthroughHint
                    options: page.onOff()
                    value: !!Settings.values.passthrough
                    onChosen: (v) => Settings.set("passthrough", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.voice
                    hint: I18n.s.voiceHint
                    options: [{ value: "off", label: I18n.s.off }, { value: "clear", label: I18n.s.voiceClear },
                              { value: "night", label: I18n.s.voiceNight }]
                    value: Settings.values.voice || "off"
                    onChosen: (v) => Settings.set("voice", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.cacheSecs
                    options: [10, 20, 30, 60, 120].map(function(x) { return { value: x, label: x + " s" } })
                    value: Settings.values.cacheSecs
                    onChosen: (v) => Settings.set("cacheSecs", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    visible: !page.android
                    label: I18n.s.audioDevice
                    options: Settings.audioDevices().map(function(d) { return { value: d.value, label: d.value === "auto" ? I18n.s.audioAuto : d.label } })
                    value: Settings.values.audioDevice
                    onChosen: (v) => Settings.set("audioDevice", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.seekStep
                    options: [5, 10, 15, 30, 60].map(function(x) { return { value: x, label: x + " s" } })
                    value: Settings.values.seekStep
                    onChosen: (v) => Settings.set("seekStep", v)
                }
            }
            Column {
                readonly property string cat: "subs"
                visible: page.cat === cat
                width: col.width
                spacing: Theme.px(6)
                Header { text: I18n.s.subsAudio }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.subScale
                    options: [0.5, 0.6, 0.7, 0.8, 0.9, 1.0, 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 1.8, 1.9, 2.0, 2.2, 2.5].map(function(x) { return { value: x, label: Math.round(x * 100) + "%" } })
                    value: Settings.values.subScale
                    onChosen: (v) => Settings.set("subScale", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.subColor
                    options: [{ value: "#FFFFFF", label: I18n.s.white }, { value: "#FFFF00", label: I18n.s.yellow }]
                    value: Settings.values.subColor
                    onChosen: (v) => Settings.set("subColor", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.subUpright
                    hint: I18n.s.subUprightHint
                    options: [{ value: true, label: I18n.s.subUprightOn }, { value: false, label: I18n.s.subUprightOff }]
                    value: Settings.values.subUpright
                    onChosen: (v) => Settings.set("subUpright", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.subStyle
                    options: [{ value: "outline", label: I18n.s.subStyleOutline }, { value: "strong", label: I18n.s.subStyleStrong }]
                    value: Settings.values.subStyle || "outline"
                    onChosen: (v) => Settings.set("subStyle", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.subFont
                    options: [{ value: "sans-serif", label: I18n.s.subFontSans }, { value: "serif", label: I18n.s.subFontSerif },
                              { value: "monospace", label: I18n.s.subFontMono }]
                    value: Settings.values.subFont
                    onChosen: (v) => Settings.set("subFont", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.subBold
                    options: page.onOff()
                    value: Settings.values.subBold
                    onChosen: (v) => Settings.set("subBold", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.subPosSet
                    options: [{ value: "low", label: I18n.s.subPosLow }, { value: "mid", label: I18n.s.subPosMid }, { value: "high", label: I18n.s.subPosHigh }]
                    value: Settings.values.subPos || "low"
                    onChosen: (v) => Settings.set("subPos", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.subCleanSet
                    hint: I18n.s.subCleanSetHint
                    options: page.onOff()
                    value: Settings.values.subClean === true
                    onChosen: (v) => Settings.set("subClean", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.subCommunitySetting
                    hint: I18n.s.subCommunityHint
                    options: page.onOff()
                    value: Settings.values.subCommunity
                    onChosen: (v) => Settings.set("subCommunity", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.subAutoSyncSet
                    hint: I18n.s.subAutoSyncSetHint
                    options: page.onOff()
                    value: Settings.values.subAutoSync !== false
                    onChosen: (v) => Settings.set("subAutoSync", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.audioLang
                    options: [
                        { value: "por,pt,eng,en", label: "Português (Portugal)" },
                        { value: "eng,en,por,pt", label: "English" },
                        { value: "spa,es,eng,en", label: "Español" },
                        { value: "fre,fra,fr,eng,en", label: "Français" }
                    ]
                    value: Settings.values.audioLang
                    onChosen: (v) => Settings.set("audioLang", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.subLang
                    options: [
                        { value: "por,pt,pt-PT,pob,pb", label: "Português (Portugal)" },
                        { value: "pob,pb,por,pt", label: "Português (Brasil)" },
                        { value: "eng,en", label: "English" },
                        { value: "spa,es", label: "Español" },
                        { value: "fre,fra,fr", label: "Français" }
                    ]
                    value: Settings.values.subLang
                    onChosen: (v) => Settings.set("subLang", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.subLang2
                    hint: I18n.s.subLang2Hint
                    options: [
                        { value: "none", label: I18n.s.none },
                        { value: "eng,en", label: "English" },
                        { value: "por,pt,pt-PT", label: "Português (Portugal)" },
                        { value: "pob,pb", label: "Português (Brasil)" },
                        { value: "spa,es", label: "Español" },
                        { value: "fre,fra,fr", label: "Français" }
                    ]
                    value: Settings.values.subLang2
                    onChosen: (v) => Settings.set("subLang2", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.autoSubs
                    hint: I18n.s.autoSubsHint
                    options: [{ value: "yes", label: I18n.s.autoSubsAlways }, { value: "foreign", label: I18n.s.autoSubsForeign },
                              { value: "no", label: I18n.s.off }]
                    value: !Settings.values.autoSubs ? "no" : Settings.values.subForeign === true ? "foreign" : "yes"
                    onChosen: (v) => { Settings.set("autoSubs", v !== "no"); Settings.set("subForeign", v === "foreign") }
                }
            }
            Column {
                readonly property string cat: "alerts"
                visible: page.cat === cat
                width: col.width
                spacing: Theme.px(6)
                Header { text: I18n.s.alerts }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.alertEpisodesSet
                    hint: I18n.s.alertEpisodesSetHint
                    options: page.onOff()
                    value: Settings.values.alertEpisodes !== false
                    onChosen: (v) => Settings.set("alertEpisodes", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.alertPopupSet
                    hint: I18n.s.alertPopupSetHint
                    options: page.onOff()
                    value: Settings.values.alertPopup !== false
                    onChosen: (v) => Settings.set("alertPopup", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.alertBellSet
                    hint: I18n.s.alertBellSetHint
                    options: page.onOff()
                    value: Settings.values.alertBell !== false
                    onChosen: (v) => Settings.set("alertBell", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.alertPhoneSet
                    hint: I18n.s.alertPhoneSetHint
                    options: page.onOff()
                    value: Settings.values.alertPhone !== false
                    onChosen: (v) => Settings.set("alertPhone", v)
                }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.friendSoundSet
                    hint: I18n.s.friendSoundSetHint
                    options: page.onOff()
                    value: Settings.values.friendSound !== false
                    onChosen: (v) => { Settings.set("friendSound", v); if (v) NavSound.play(3) }
                }
            }
            Column {
                readonly property string cat: "tv"
                visible: page.cat === cat
                width: col.width
                spacing: Theme.px(6)
                Header { text: I18n.s.tvSection }
                TextRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.m3uUrls
                    placeholder: "https://…/lista.m3u"
                    value: (Settings.values.m3uUrls || []).join(" ")
                    onSaved: (t) => { Settings.set("m3uUrls", t.split(/\s+/).filter(function(x) { return x.length > 0 })); Iptv.reload() }
                }
                TextRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.epgUrl
                    hint: I18n.s.epgHint
                    placeholder: "https://…/guide.xml.gz"
                    value: Settings.values.epgUrl
                    onSaved: (t) => { Settings.set("epgUrl", t.trim()); Iptv.reload() }
                }
                ActionRow { text: I18n.s.reloadLists; onClicked: { Iptv.reload(); Theme.nav.toast(I18n.s.loading) } }
            }
            Column {
                readonly property string cat: "ai"
                visible: page.cat === cat
                width: col.width
                spacing: Theme.px(6)
                Header { text: I18n.s.metadata }
                TextRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.tmdbKey
                    hint: I18n.s.tmdbHint
                    value: Settings.values.tmdbKey
                    onSaved: (t) => Settings.set("tmdbKey", t.trim())
                }

                // ---------------------------------------------- AI assistant
                Header { text: I18n.s.aiSection }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.aiProvider
                    hint: I18n.s.aiProviderHint
                    options: Ai.providers().map(function(p) { return { value: p.value, label: p.value === "off" ? I18n.s.off : p.value === "free" ? I18n.s.aiProviderFree : p.label } })
                    value: Settings.values.aiProvider
                    onChosen: (v) => { Settings.set("aiProvider", v); Settings.set("aiModel", "") }
                }
                TextRow {
                    objectName: "row"; width: col.width
                    visible: page.aiInfo().needsKey === true
                    label: I18n.s.aiKey
                    hint: page.aiInfo().keyUrl ? I18n.s.aiKeyHint + " " + page.aiInfo().keyUrl : ""
                    value: Settings.values.aiKey || ""
                    onSaved: (t) => Settings.set("aiKey", t.trim())
                }
                TextRow {
                    objectName: "row"; width: col.width
                    visible: Settings.values.aiProvider === "custom"
                    label: I18n.s.aiUrl
                    placeholder: "https://…/v1/chat/completions"
                    value: Settings.values.aiUrl || ""
                    onSaved: (t) => Settings.set("aiUrl", t.trim())
                }
                TextRow {
                    objectName: "row"; width: col.width
                    visible: Settings.values.aiProvider !== "off"
                    label: I18n.s.aiModel
                    hint: I18n.s.aiModelHint
                    placeholder: page.aiInfo().model || ""
                    value: Settings.values.aiModel || ""
                    onSaved: (t) => Settings.set("aiModel", t.trim())
                }
            }
            Column {
                readonly property string cat: "more"
                visible: page.cat === cat
                width: col.width
                spacing: Theme.px(6)
                Header { text: I18n.s.torrents }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.torrentsSet
                    hint: I18n.s.torrentsHint
                    options: page.onOff()
                    value: Settings.values.torrentsOn === true
                    onChosen: (v) => { if (v) Theme.nav.askTorrents(false, null); else Settings.set("torrentsOn", false) }
                }
                TextRow {
                    objectName: "row"; width: col.width
                    visible: Settings.values.torrentsOn === true
                    label: I18n.s.streamingServer
                    hint: I18n.s.streamingHint
                    value: Settings.values.streamingServer
                    onSaved: (t) => Settings.set("streamingServer", t.trim())
                }

                Header { text: I18n.s.remote }
                OptionRow {
                    objectName: "row"; width: col.width
                    label: I18n.s.remoteEnabled
                    options: page.onOff()
                    value: Settings.values.remoteEnabled
                    onChosen: (v) => Settings.set("remoteEnabled", v)
                }
                Info {
                    visible: Remote.running
                    text: I18n.s.remoteHint + "\n" + Remote.addresses.join("   ") + "      " + I18n.s.pin + ": " + Settings.values.remotePin
                    color: Theme.text
                    font.pixelSize: Theme.fontNormal
                }
            }
            Column {
                readonly property string cat: "about"
                visible: page.cat === cat
                width: col.width
                spacing: Theme.px(6)
                Header { text: I18n.s.about }
                // Donations: always here. Who gives gets nothing more (the app is
                // the same for everyone), and the text says plainly that JIMMY
                // does not encourage piracy.
                ActionRow {
                    text: "♥  " + I18n.s.supportTitle
                    onClicked: page.showSupport()
                }
                Info { visible: System.temperature > 0
                       text: I18n.s.boxTemp + ": " + System.temperature + " °C" + (System.hot ? "  ·  " + I18n.s.boxTempHot : "") }
                Info { text: "JIMMY · " + I18n.s.version + " " + Qt.application.version + (Updater.version ? " (" + Updater.version + ")" : "") }
                ActionRow {
                    text: Updater.state === "checking" ? I18n.s.updateChecking
                        : Updater.state === "available" ? "⬇  " + I18n.s.updateNow
                        : Updater.state === "updating" ? I18n.s.updating + (Updater.progress >= 0 ? " " + Updater.progress + "%" : "")
                        : I18n.s.updateCheck
                    onClicked: {
                        if (Updater.state === "available" || Updater.state === "updating" || Updater.state === "failed")
                            Theme.nav.showUpdate()
                        else
                            Updater.check(true)
                    }
                }
                Info {
                    visible: text !== ""
                    text: Updater.state === "latest" ? I18n.s.updateLatest
                        : Updater.state === "preparing" ? I18n.s.updatePreparing
                        : Updater.state === "available" ? (Updater.canUpdate ? I18n.s.updateAvailable : I18n.s.updateManual)
                        : Updater.state === "error" ? (Updater.detail === "network" ? I18n.s.updateNoNet : I18n.s.updateNoGit)
                        : ""
                }
                ActionRow {
                    text: I18n.s.legalTitle
                    onClicked: notice.show({ title: I18n.s.legalTitle, body: I18n.s.legalText.replace(/\n/g, "<br>") })
                }
                ActionRow {
                    text: I18n.s.licences
                    onClicked: notice.show({ title: I18n.s.licences, body: page.esc(System.licences()).replace(/(\S.{60,})\n(?=[^\s])/g, "$1 ").replace(/\n/g, "<br>"),
                                             qrUrl: page.sourceUrl, qrCaption: I18n.s.licencesSource,
                                             openUrl: page.sourceUrl, openLabel: I18n.s.licencesSource })
                }
                ActionRow { text: I18n.s.diagTitle; onClicked: diag.show() }
                ActionRow { text: I18n.s.resetDefaults; onClicked: Settings.resetToDefaults() }
                ActionRow { text: I18n.s.quit; onClicked: Qt.quit() }
            }
        }
    }

    NoticeDialog { id: notice }
    DiagDialog { id: diag }
}
