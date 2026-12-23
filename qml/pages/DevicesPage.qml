import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// Its own screen for Wi-Fi networks or Bluetooth devices, opened from the
// settings. kind = "wifi" or "bt". ↑/↓ move, OK acts, ▶ forgets, Back returns.
FocusScope {
    id: page
    property string kind: "wifi"
    readonly property bool wifi: kind === "wifi"

    function onOff() { return [{ value: true, label: I18n.s.on }, { value: false, label: I18n.s.off }] }

    // Rows are found each time: the lists change while the page is open.
    function rows() {
        var r = []
        for (var i = 0; i < col.children.length; ++i)
            if (col.children[i].objectName === "row" && col.children[i].visible) r.push({ item: col.children[i], i: i })
        // By position on screen (list items are added at the end of children);
        // before the first layout every y is 0, so fall back to the order.
        r.sort(function(a, b) { return (a.item.y - b.item.y) || (a.i - b.i) })
        return r.map(function(x) { return x.item })
    }
    function focusFirst() { var r = rows(); if (r.length) r[0].forceActiveFocus() }
    Component.onCompleted: {
        focusFirst()
        // Opening the page looks for networks/devices straight away.
        if (wifi) { if (System.wifiEnabled) System.refreshWifi(true) }
        else if (System.btPowered) System.scanBluetooth()
    }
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
    // Keep the focus on the same network/device when its list is refreshed.
    property string focusKey: ""
    function restoreFocus() {
        var r = rows()
        for (var i = 0; i < r.length; ++i) if (r[i].activeFocus) return
        for (var j = 0; j < r.length; ++j)
            if (focusKey !== "" && r[j].key === focusKey) { r[j].forceActiveFocus(); return }
        if (page.activeFocus || page.focus) focusFirst()
    }
    Connections {
        target: System
        function onWifiChanged() { Qt.callLater(page.restoreFocus) }
        function onBtChanged() { Qt.callLater(page.restoreFocus) }
    }

    Keys.onUpPressed: (event) => { event.accepted = move(-1) }
    Keys.onDownPressed: (event) => { event.accepted = move(1) }

    component Info: Text {
        textFormat: Text.PlainText
        width: col.width
        topPadding: Theme.px(14)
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
        TvButton { id: btn; x: Theme.px(16); anchors.verticalCenter: parent.verticalCenter; focus: true; onClicked: parent.clicked() }
    }

    // A Wi-Fi network or Bluetooth device. OK = main action, ▶ = forget.
    component ListRow: FocusScope {
        id: lr
        objectName: "row"
        property string key: ""
        property string icon: ""
        property string title: ""
        property string status: ""
        property bool canForget: false
        property bool asking: false        // typing a Wi-Fi password
        signal activated()
        signal forget()
        signal password(string text)
        width: col.width
        height: asking ? Theme.px(150) : Theme.px(76)
        onActiveFocusChanged: if (activeFocus) page.focusKey = key
        Rectangle {
            anchors.fill: parent
            radius: Theme.px(14)
            color: lr.activeFocus ? Theme.panel2 : "transparent"
            border.color: lr.activeFocus && !pw.activeFocus ? Theme.focus : "transparent"
            border.width: Theme.px(3)
        }
        Text {
            textFormat: Text.PlainText
            x: Theme.px(24); y: Theme.px(20)
            text: lr.icon + "   " + lr.title
            color: Theme.text
            font.pixelSize: Theme.fontNormal
            width: parent.width - stateText.width - Theme.px(80)
            elide: Text.ElideRight
        }
        Text {
            textFormat: Text.PlainText
            id: stateText
            anchors { right: parent.right; rightMargin: Theme.px(24) }
            y: Theme.px(22)
            text: lr.status
            color: Theme.accent2
            font.pixelSize: Theme.fontSmall
        }
        TextField {
            id: pw
            visible: lr.asking
            x: Theme.px(24); y: Theme.px(76)
            width: parent.width - Theme.px(48)
            echoMode: TextInput.Password
            placeholderText: I18n.s.wifiPassword
            placeholderTextColor: Theme.dim
            color: Theme.text
            font.pixelSize: Theme.fontSmall
            background: Rectangle { radius: Theme.px(10); color: Theme.bg; border.color: Theme.accent; border.width: Theme.px(2) }
            Keys.onReturnPressed: { lr.asking = false; lr.forceActiveFocus(); lr.password(text); text = "" }
            Keys.onEnterPressed: { lr.asking = false; lr.forceActiveFocus(); lr.password(text); text = "" }
            Keys.onEscapePressed: { lr.asking = false; lr.forceActiveFocus() }
        }
        function ask() { asking = true; pw.text = ""; pw.forceActiveFocus() }
        Keys.onReturnPressed: lr.activated()
        Keys.onEnterPressed: lr.activated()
        Keys.onRightPressed: if (lr.canForget) lr.forget()
        MouseArea {
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: Theme.px(76)
            cursorShape: Qt.PointingHandCursor
            onClicked: { lr.forceActiveFocus(); lr.activated() }
        }
    }
    function bars(s) { return s > 75 ? "▂▄▆█" : s > 50 ? "▂▄▆" : s > 25 ? "▂▄" : "▂" }
    function btIcon(i) {
        if (i.indexOf("keyboard") >= 0) return "⌨"
        if (i.indexOf("mouse") >= 0) return "🖱"
        if (i.indexOf("audio") >= 0 || i.indexOf("headset") >= 0 || i.indexOf("headphone") >= 0) return "🎧"
        if (i.indexOf("gaming") >= 0 || i.indexOf("joystick") >= 0) return "🎮"
        if (i.indexOf("phone") >= 0) return "📱"
        return "ᛒ"
    }

    Text {
        textFormat: Text.PlainText
        id: heading
        x: Theme.px(60); y: Theme.px(50)
        text: I18n.s.settings + "  ›  " + (page.wifi ? I18n.s.wifi : I18n.s.bluetooth)
        color: Theme.text
        font.pixelSize: Theme.fontTitle
        font.bold: true
    }

    Flickable {
        id: flick
        anchors { top: heading.bottom; topMargin: Theme.px(20); left: parent.left; leftMargin: Theme.px(50); right: parent.right; rightMargin: Theme.px(80); bottom: parent.bottom }
        contentHeight: col.height + Theme.px(80)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Behavior on contentY { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }

        Column {
            id: col
            width: Math.min(flick.width, Theme.px(1300))
            spacing: Theme.px(6)

            // ---------------------------------------------- Wi-Fi
            Info { visible: page.wifi && !System.wifiAvailable; text: I18n.s.wifiMissing }
            OptionRow {
                objectName: "row"; width: col.width
                visible: page.wifi && System.wifiAvailable
                label: I18n.s.wifi
                hint: I18n.s.wifiCurrent + ": " + (System.wifiStatus === "cable" ? I18n.s.wifiStatusCable
                                                   : System.wifiStatus || I18n.s.wifiStatusNone)
                options: page.onOff()
                value: System.wifiEnabled
                onChosen: (v) => System.setWifiEnabled(v)
            }
            ActionRow {
                visible: page.wifi && System.wifiAvailable && System.wifiEnabled
                text: System.wifiBusy ? I18n.s.scanning : I18n.s.wifiScan
                onClicked: System.refreshWifi(true)
            }
            Repeater {
                model: page.wifi && System.wifiEnabled ? System.networks : []
                delegate: ListRow {
                    required property var modelData
                    key: "wifi:" + modelData.ssid
                    icon: page.bars(modelData.signal)
                    title: modelData.ssid + (modelData.secure ? "  🔒" : "")
                    status: modelData.active ? I18n.s.connectedLabel : modelData.known ? I18n.s.savedLabel : ""
                    canForget: modelData.known
                    onActivated: {
                        if (modelData.active) System.disconnectWifi()
                        else if (modelData.secure && !modelData.known) ask()
                        else System.connectWifi(modelData.ssid, "")
                    }
                    onPassword: (t) => System.connectWifi(modelData.ssid, t)
                    onForget: System.forgetWifi(modelData.ssid)
                }
            }
            Info { visible: page.wifi && System.wifiAvailable && System.wifiEnabled && System.networks.length > 0; text: I18n.s.wifiHelp }

            // ---------------------------------------------- Bluetooth
            Info { visible: !page.wifi && !System.btAvailable; text: I18n.s.btMissing }
            OptionRow {
                objectName: "row"; width: col.width
                visible: !page.wifi && System.btAvailable
                label: I18n.s.bluetooth
                options: page.onOff()
                value: System.btPowered
                onChosen: (v) => System.setBtPowered(v)
            }
            ActionRow {
                visible: !page.wifi && System.btAvailable && System.btPowered
                text: System.btScanning ? I18n.s.btScanning : I18n.s.btScan
                onClicked: System.scanBluetooth()
            }
            Repeater {
                model: !page.wifi && System.btAvailable && System.btPowered ? System.btDevices : []
                delegate: ListRow {
                    required property var modelData
                    key: "bt:" + modelData.mac
                    icon: page.btIcon(modelData.icon || "")
                    title: modelData.name
                    status: modelData.connected ? I18n.s.btConnectedLabel : modelData.paired ? I18n.s.btPairedLabel : ""
                    canForget: modelData.paired
                    onActivated: System.toggleBtDevice(modelData.mac)
                    onForget: System.forgetBtDevice(modelData.mac)
                }
            }
            Info {
                visible: !page.wifi && System.btAvailable && System.btPowered
                text: System.btDevices.length ? I18n.s.btHelp : I18n.s.btNone
            }
        }
    }
}
