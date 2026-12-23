import QtQuick
import PrivaTV
import PrivaTV.Core

// Live TV: groups on the left, channels with what is on now in the middle,
// the schedule of the selected channel on the right. On a phone held
// upright: the groups as a row of chips to slide, the channels as a list
// the width of the screen (a tap watches, the star keeps it), and the
// guide one tap away.
FocusScope {
    id: page
    readonly property string favGroup: "\u2605"     // the "Favoritos" group
    property string group: ""
    property var channels: channelsOf(group)
    property int tick: 0     // refreshes "now playing" every minute
    property bool gridMode: false
    property bool startGrid: false       // straight to the guide

    Timer { interval: 60000; repeat: true; running: true; onTriggered: page.tick++ }

    Connections {
        target: Iptv
        function onChannelsChanged() { page.channels = page.channelsOf(page.group); page.goToLast() }
    }

    // ------------------------------------------------ favourites
    readonly property var favorites: Settings.values.tvFavorites || []
    function isFav(c) { return !!c && favorites.indexOf(c.name) >= 0 }
    function toggleFav(c) {
        if (!c) return
        var f = favorites.slice()
        var i = f.indexOf(c.name)
        if (i >= 0) f.splice(i, 1); else f.push(c.name)
        Settings.set("tvFavorites", f)
        Theme.nav.toast(i >= 0 ? I18n.s.tvFavRemoved : I18n.s.tvFavAdded)
        if (group === favGroup) { channels = channelsOf(group); if (!channels.length) selectGroup("") }
    }
    function channelsOf(name) {
        if (name !== favGroup) return Iptv.channels(name)
        var all = Iptv.channels("")
        return all.filter(function(c) { return page.favorites.indexOf(c.name) >= 0 })
    }

    function selectGroup(name) {
        group = name
        channels = channelsOf(name)
        channelList.currentIndex = 0
    }

    function play(index) {
        Theme.nav.play({ channels: page.channels, channelIndex: index })
    }

    // Opens on the last channel watched (OK goes straight back to it).
    property bool wentToLast: false
    function goToLast() {
        if (wentToLast || !Settings.values.tvLast || !channels.length) return
        for (var i = 0; i < channels.length; ++i)
            if (channels[i].name === Settings.values.tvLast) {
                wentToLast = true
                channelList.currentIndex = i
                channelList.positionViewAtIndex(i, ListView.Center)
                return
            }
    }

    Component.onCompleted: {
        for (var i = 0; i < groupModel.length; ++i)
            if (groupModel[i].name === group) groupList.currentIndex = i
        goToLast()
        if (startGrid && Iptv.channelCount > 0) { openGrid(); return }
        ;(Iptv.channelCount > 0 || Theme.phone ? channelList : groupList).forceActiveFocus()
    }
    // The groups, for both layouts.
    readonly property var groupModel: [{ name: "", count: Iptv.channelCount }]
               .concat(page.favorites.length ? [{ name: page.favGroup, count: page.channelsOf(page.favGroup).length }] : [])
               .concat(Iptv.groups)
    function groupLabel(name) { return name === favGroup ? "★  " + I18n.s.tvFavorites : (name || I18n.s.allChannels) }

    Text {
        textFormat: Text.PlainText
        id: heading
        x: Theme.px(Theme.phone ? 30 : 60); y: Theme.px(Theme.phone ? 34 : 50)
        text: I18n.s.tvSection
        color: Theme.text
        font.pixelSize: Theme.phone ? Theme.fontLarge * 1.3 : Theme.fontTitle
        font.bold: true
    }
    Text {
        textFormat: Text.PlainText
        anchors { left: heading.right; leftMargin: Theme.px(24); baseline: heading.baseline }
        text: Iptv.loading ? I18n.s.loading : Iptv.channelCount + " " + I18n.s.channels
        color: Theme.dim
        font.pixelSize: Theme.phone ? Theme.fontSmall : Theme.fontNormal
    }
    // Phone: the guide, top right.
    Text {
        textFormat: Text.PlainText
        visible: Theme.phone && Iptv.channelCount > 0
        anchors { right: parent.right; rightMargin: Theme.px(30); verticalCenter: heading.verticalCenter }
        text: "▦  " + I18n.s.tvGuide
        color: Theme.accent2
        font.pixelSize: Theme.fontNormal
        font.bold: true
        MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(20); onClicked: page.openGrid() }
    }

    // ------------------------------------------------------------ groups

    // Phone: the groups as chips in a row, slid with the finger.
    ListView {
        id: groupChips
        visible: Theme.phone && Iptv.channelCount > 0
        anchors { top: heading.bottom; topMargin: Theme.px(28); left: parent.left; right: parent.right }
        height: visible ? Theme.px(66) : 0
        leftMargin: Theme.px(30); rightMargin: Theme.px(30)
        orientation: ListView.Horizontal
        boundsBehavior: Flickable.StopAtBounds
        spacing: Theme.px(12)
        clip: true
        model: page.groupModel
        delegate: Rectangle {
            required property var modelData
            required property int index
            readonly property bool on: modelData.name === page.group
            height: groupChips.height
            width: chipText.implicitWidth + chipCount.implicitWidth + Theme.px(56)
            radius: height / 2
            color: on ? Theme.accent : Theme.panel
            border.width: on ? 0 : 1
            border.color: Theme.panel2
            Row {
                anchors.centerIn: parent
                spacing: Theme.px(10)
                Text {
                    textFormat: Text.PlainText
                    id: chipText
                    text: page.groupLabel(modelData.name)
                    color: parent.parent.on ? "white" : Theme.text
                    font.pixelSize: Theme.fontNormal
                    font.bold: parent.parent.on
                }
                Text {
                    textFormat: Text.PlainText
                    id: chipCount
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.count
                    color: parent.parent.on ? "#d8d0ff" : Theme.dim
                    font.pixelSize: Theme.fontSmall
                }
            }
            MouseArea { anchors.fill: parent; onClicked: { page.selectGroup(modelData.name); channelList.positionViewAtBeginning() } }
        }
    }

    ListView {
        id: groupList
        anchors { top: heading.bottom; topMargin: Theme.px(36); left: parent.left; leftMargin: Theme.px(50); bottom: parent.bottom; bottomMargin: Theme.px(30) }
        width: Theme.phone ? 0 : Theme.px(340)
        clip: true
        spacing: Theme.px(4)
        keyNavigationEnabled: true
        highlightMoveDuration: Theme.normal
        model: page.groupModel
        visible: Iptv.channelCount > 0 && !Theme.phone

        delegate: Rectangle {
            width: groupList.width
            height: Theme.px(64)
            radius: Theme.px(12)
            readonly property bool sel: ListView.isCurrentItem && groupList.activeFocus
            readonly property bool chosen: modelData.name === page.group
            color: sel ? Theme.focus : (chosen ? Theme.panel2 : (gm.containsMouse ? Theme.panel : "transparent"))
            Behavior on color { ColorAnimation { duration: Theme.fast } }
            Text {
                textFormat: Text.PlainText
                anchors { left: parent.left; leftMargin: Theme.px(20); right: countText.left; rightMargin: Theme.px(10); verticalCenter: parent.verticalCenter }
                text: page.groupLabel(modelData.name)
                color: parent.sel ? "#111" : Theme.text
                font.pixelSize: Theme.fontSmall
                font.bold: parent.chosen
                elide: Text.ElideRight
            }
            Text {
                textFormat: Text.PlainText
                id: countText
                anchors { right: parent.right; rightMargin: Theme.px(20); verticalCenter: parent.verticalCenter }
                text: modelData.count
                color: parent.sel ? "#555" : Theme.dim
                font.pixelSize: Theme.fs(18)
            }
            MouseArea {
                id: gm
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { groupList.currentIndex = index; page.selectGroup(modelData.name) }
            }
        }
        onCurrentIndexChanged: if (activeFocus && currentIndex >= 0) page.selectGroup(model[currentIndex].name)
        Keys.onRightPressed: channelList.forceActiveFocus()
        Keys.onReturnPressed: channelList.forceActiveFocus()
        Keys.onEnterPressed: channelList.forceActiveFocus()
    }

    // ------------------------------------------------------------ channels

    ListView {
        id: channelList
        anchors { top: Theme.phone ? groupChips.bottom : groupList.top; topMargin: Theme.phone ? Theme.px(22) : 0
                  bottom: groupList.bottom
                  left: Theme.phone ? parent.left : groupList.right; leftMargin: Theme.px(Theme.phone ? 24 : 24)
                  right: Theme.phone ? parent.right : schedulePanel.left; rightMargin: Theme.px(24) }
        clip: true
        spacing: Theme.px(Theme.phone ? 12 : 6)
        keyNavigationEnabled: true
        highlightMoveDuration: Theme.normal
        highlightRangeMode: ListView.ApplyRange
        preferredHighlightBegin: Theme.px(60)
        preferredHighlightEnd: height - Theme.px(160)
        cacheBuffer: Theme.px(800)
        model: page.channels
        visible: Iptv.channelCount > 0

        delegate: Rectangle {
            id: ch
            width: channelList.width
            height: Theme.px(Theme.phone ? 128 : 96)
            radius: Theme.px(Theme.phone ? 20 : 14)
            // Touch: no "selected" row, only the finger.
            readonly property bool sel: !Theme.phone && ListView.isCurrentItem && channelList.activeFocus
            readonly property var nn: { page.tick; return Iptv.epgLoaded ? Iptv.nowNext(modelData.epgKey) : ({}) }
            color: sel ? Theme.focus : (cm.containsMouse ? Theme.panel2 : Theme.panel)
            scale: sel ? 1.02 : 1
            Behavior on scale { NumberAnimation { duration: Theme.fast } }
            Behavior on color { ColorAnimation { duration: Theme.fast } }

            Text {
                textFormat: Text.PlainText
                id: num
                anchors { left: parent.left; leftMargin: Theme.px(16); verticalCenter: parent.verticalCenter }
                width: Theme.phone ? 0 : Theme.px(50)
                visible: !Theme.phone
                text: index + 1
                color: ch.sel ? "#555" : Theme.dim
                font.pixelSize: Theme.fs(20)
                horizontalAlignment: Text.AlignRight
            }
            Rectangle {
                id: logoBox
                anchors { left: num.right; leftMargin: Theme.px(16); verticalCenter: parent.verticalCenter }
                width: Theme.px(Theme.phone ? 150 : 120); height: Theme.px(Theme.phone ? 96 : 68)
                radius: Theme.px(Theme.phone ? 14 : 8)
                color: "#26ffffff"
                Image {
                    id: logoImg
                    anchors.fill: parent
                    anchors.margins: Theme.px(6)
                    source: modelData.logo || ""
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    sourceSize.height: height
                }
                // No logo (or it would not load): the channel's initials.
                Text {
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    visible: logoImg.status !== Image.Ready
                    text: String(modelData.name || "").replace(/\(.*?\)|\[.*?\]/g, "").trim().split(/\s+/).slice(0, 2)
                          .map(function(w) { return w.charAt(0) }).join("").toUpperCase()
                    color: ch.sel ? "#555" : Theme.accent2
                    font.pixelSize: Theme.fontLarge
                    font.bold: true
                }
            }
            Column {
                anchors { left: logoBox.right; leftMargin: Theme.px(20); right: parent.right; rightMargin: Theme.px(Theme.phone ? 96 : 20); verticalCenter: parent.verticalCenter }
                spacing: Theme.px(Theme.phone ? 8 : 6)
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: (page.isFav(modelData) && !Theme.phone ? "★ " : "") + modelData.name
                    color: ch.sel ? "#111" : Theme.text
                    font.pixelSize: Theme.phone ? Theme.fontNormal * 1.1 : Theme.fontNormal
                    font.bold: true
                    elide: Text.ElideRight
                }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    visible: !!ch.nn.now
                    text: ch.nn.now ? ch.nn.now.title : ""
                    color: ch.sel ? "#444" : Theme.dim
                    font.pixelSize: Theme.fs(Theme.phone ? 21 : 19)
                    elide: Text.ElideRight
                }
                Rectangle {
                    visible: !!ch.nn.now
                    width: parent.width; height: Theme.px(4); radius: height / 2
                    color: ch.sel ? "#30000000" : "#30ffffff"
                    Rectangle { width: parent.width * (ch.nn.now ? ch.nn.now.progress : 0); height: parent.height; radius: height / 2; color: Theme.accent }
                }
            }
            MouseArea {
                id: cm
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { channelList.currentIndex = index; channelList.forceActiveFocus(); page.play(index) }
            }
            // Phone: the star keeps the channel in Favoritos.
            Item {
                visible: Theme.phone
                anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
                width: Theme.px(92)
                Text {
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    text: page.isFav(modelData) ? "★" : "☆"
                    color: page.isFav(modelData) ? "#fbbf24" : Theme.dim
                    font.pixelSize: Theme.fontLarge * 1.1
                }
                MouseArea { anchors.fill: parent; onClicked: page.toggleFav(modelData) }
            }
        }
        Keys.onLeftPressed: groupList.forceActiveFocus()
        Keys.onRightPressed: favBtn.forceActiveFocus()
        Keys.onReturnPressed: if (currentIndex >= 0) page.play(currentIndex)
        Keys.onEnterPressed: if (currentIndex >= 0) page.play(currentIndex)
    }

    // ------------------------------------------------------------ schedule

    Rectangle {
        id: schedulePanel
        anchors { top: groupList.top; bottom: groupList.bottom; right: parent.right; rightMargin: Theme.px(40) }
        width: Theme.phone ? 0 : Theme.px(480)
        radius: Theme.px(18)
        color: Theme.panel
        visible: Iptv.channelCount > 0 && !Theme.phone

        readonly property var current: channelList.currentIndex >= 0 && channelList.currentIndex < page.channels.length
                                         ? page.channels[channelList.currentIndex] : null
        readonly property var items: { page.tick; return current && Iptv.epgLoaded ? Iptv.schedule(current.epgKey) : [] }

        Text {
            textFormat: Text.PlainText
            id: schedTitle
            anchors { left: parent.left; top: parent.top; margins: Theme.px(24) }
            width: parent.width - Theme.px(48)
            text: schedulePanel.current ? schedulePanel.current.name : ""
            color: Theme.text
            font.pixelSize: Theme.fontLarge
            font.bold: true
            elide: Text.ElideRight
        }
        Row {
            id: panelActions
            anchors { left: parent.left; top: schedTitle.bottom; leftMargin: Theme.px(10); topMargin: Theme.px(6) }
            spacing: Theme.px(4)
            TvButton {
                id: favBtn
                text: (page.isFav(schedulePanel.current) ? "★ " : "☆ ") + I18n.s.tvFavorite
                selected: page.isFav(schedulePanel.current)
                onClicked: page.toggleFav(schedulePanel.current)
                KeyNavigation.right: gridBtn
                Keys.onLeftPressed: channelList.forceActiveFocus()
            }
            TvButton {
                id: gridBtn
                text: "▦ " + I18n.s.tvGuide
                onClicked: page.openGrid()
                KeyNavigation.left: favBtn
            }
            Keys.onDownPressed: channelList.forceActiveFocus()
        }
        Text {
            textFormat: Text.PlainText
            anchors { left: parent.left; top: panelActions.bottom; leftMargin: Theme.px(24); topMargin: Theme.px(8) }
            text: I18n.s.schedule
            color: Theme.accent2
            font.pixelSize: Theme.fontSmall
        }
        ListView {
            anchors { fill: parent; topMargin: Theme.px(190); margins: Theme.px(24) }
            clip: true
            interactive: true
            spacing: Theme.px(16)
            model: schedulePanel.items
            delegate: Column {
                width: ListView.view.width
                spacing: Theme.px(2)
                Text {
                    textFormat: Text.PlainText
                    text: Qt.formatTime(modelData.start, "hh:mm") + " – " + Qt.formatTime(modelData.stop, "hh:mm")
                    color: index === 0 ? Theme.accent2 : Theme.dim
                    font.pixelSize: Theme.fs(18)
                }
                Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: modelData.title
                    color: Theme.text
                    font.pixelSize: Theme.fontSmall
                    font.bold: index === 0
                    wrapMode: Text.WordWrap
                }
            }
        }
        Text {
            textFormat: Text.PlainText
            anchors.centerIn: parent
            visible: schedulePanel.items.length === 0
            text: Iptv.epgLoaded ? "—" : (Iptv.channelCount > 0 ? I18n.s.loading : "")
            color: Theme.dim
            font.pixelSize: Theme.fontSmall
        }
    }

    // ------------------------------------------------------------ empty

    Column {
        anchors.centerIn: parent
        spacing: Theme.px(24)
        visible: Iptv.channelCount === 0 && !Iptv.loading
        Text { textFormat: Text.PlainText; anchors.horizontalCenter: parent.horizontalCenter; text: I18n.s.noChannels; color: Theme.text; font.pixelSize: Theme.fontLarge }
        Text { textFormat: Text.PlainText; anchors.horizontalCenter: parent.horizontalCenter; text: I18n.s.noChannelsHint; color: Theme.dim; font.pixelSize: Theme.fontNormal }
        Text {
            textFormat: Text.PlainText
            anchors.horizontalCenter: parent.horizontalCenter
            visible: Remote.running && Remote.addresses.length > 0
            text: I18n.s.remote + ":  " + (Remote.addresses[0] || "") + "   ·   " + I18n.s.pin + " " + Settings.values.remotePin
            color: Theme.accent2
            font.pixelSize: Theme.fontNormal
        }
        TvButton {
            id: goSettings
            anchors.horizontalCenter: parent.horizontalCenter
            text: I18n.s.settings
            focus: Iptv.channelCount === 0
            onClicked: Theme.nav.selectSection("settings", true)
        }
    }

    // ------------------------------------------------------------ guide grid
    // Every channel of the group against time: ↑↓ channels, ←→ programmes,
    // OK watches the channel, Back returns to the list.

    property double gridFrom: 0          // left edge (ms), on a half hour
    property double gridAt: 0            // the moment chosen (ms)
    readonly property double gridSpan: (Theme.phone ? 2 : 3) * 3600000
    readonly property double halfHour: 1800000
    function openGrid() {
        var now = Date.now()
        gridFrom = Math.floor(now / halfHour) * halfHour
        gridAt = now
        gridMode = true
        guide.currentIndex = Math.max(0, channelList.currentIndex)
        guide.positionViewAtIndex(guide.currentIndex, ListView.Center)
        guide.forceActiveFocus()
    }
    function closeGrid() {
        var i = guide.currentIndex
        gridMode = false
        channelList.currentIndex = Math.max(0, i)
        channelList.forceActiveFocus()
    }
    function rowItems(c) { return c && Iptv.epgLoaded ? Iptv.schedule(c.epgKey) : [] }
    // The programme at `at` on that channel, or null.
    function programmeAt(items, at) {
        for (var i = 0; i < items.length; ++i)
            if (items[i].start.getTime() <= at && at < items[i].stop.getTime()) return items[i]
        return null
    }
    function gridStep(dir) {
        var items = rowItems(page.channels[guide.currentIndex])
        var cur = programmeAt(items, gridAt)
        var target = gridAt + dir * halfHour
        if (cur) target = dir > 0 ? cur.stop.getTime() + 1 : cur.start.getTime() - 1
        target = Math.max(Date.now(), target)
        if (dir < 0 && cur && cur.start.getTime() <= Date.now()) target = Date.now()
        // Keep it in sight, half an hour at a time.
        while (target >= gridFrom + gridSpan - halfHour / 2) gridFrom += halfHour
        while (target < gridFrom) gridFrom -= halfHour
        gridAt = target
    }
    readonly property var gridChosen: { page.tick; return gridMode ? programmeAt(rowItems(page.channels[guide.currentIndex]), gridAt) : null }

    Rectangle {
        id: gridView
        anchors.fill: parent
        color: Theme.bg
        visible: page.gridMode
        readonly property real side: Theme.px(Theme.phone ? 24 : 60)
        readonly property real labelW: Theme.px(Theme.phone ? 190 : 330)
        readonly property real timeW: width - labelW - side - Theme.px(Theme.phone ? 24 : 40)
        readonly property real msPx: timeW / page.gridSpan
        readonly property real x0: side + labelW

        Text {
            textFormat: Text.PlainText
            id: gridTitle
            x: gridView.side; y: Theme.px(Theme.phone ? 34 : 40)
            width: parent.width - x * 2 - (Theme.phone ? gridNav.width : 0)
            text: (Theme.phone ? "‹  " : "") + I18n.s.tvGuide + (page.group ? "  ·  " + (page.group === page.favGroup ? I18n.s.tvFavorites : page.group) : "")
            color: Theme.text
            font.pixelSize: Theme.phone ? Theme.fontLarge * 1.2 : Theme.fontTitle
            font.bold: true
            elide: Text.ElideRight
            // Phone: the title goes back to the list.
            MouseArea { enabled: Theme.phone; anchors.fill: parent; onClicked: page.closeGrid() }
        }
        // Phone: earlier / later, half an hour at a time.
        Row {
            id: gridNav
            visible: Theme.phone
            anchors { right: parent.right; rightMargin: gridView.side; verticalCenter: gridTitle.verticalCenter }
            spacing: Theme.px(34)
            Repeater {
                model: [-1, 1]
                Text {
                    textFormat: Text.PlainText
                    required property int modelData
                    text: modelData < 0 ? "◀" : "▶"
                    color: Theme.accent2
                    font.pixelSize: Theme.fontLarge
                    MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(18); onClicked: page.gridStep(parent.modelData) }
                }
            }
        }
        // What the chosen programme is.
        Column {
            id: gridInfo
            anchors { left: gridTitle.left; right: parent.right; rightMargin: Theme.px(60); top: gridTitle.bottom; topMargin: Theme.px(14) }
            height: Theme.px(110)
            spacing: Theme.px(4)
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: page.gridChosen ? page.gridChosen.title : (Iptv.epgLoaded ? "—" : I18n.s.loading)
                color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
                elide: Text.ElideRight
            }
            Text {
                textFormat: Text.PlainText
                text: page.gridChosen ? Qt.formatTime(page.gridChosen.start, "hh:mm") + " – " + Qt.formatTime(page.gridChosen.stop, "hh:mm")
                                        + "   ·   " + (page.channels[guide.currentIndex] || {}).name : ""
                color: Theme.accent2; font.pixelSize: Theme.fontSmall
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: page.gridChosen ? (page.gridChosen.desc || "") : ""
                color: Theme.dim; font.pixelSize: Theme.fontSmall
                maximumLineCount: 2; wrapMode: Text.WordWrap; elide: Text.ElideRight
            }
        }
        // Time ruler.
        Item {
            id: ruler
            anchors { top: gridInfo.bottom; topMargin: Theme.px(10) }
            x: gridView.x0
            width: gridView.timeW
            height: Theme.px(40)
            Repeater {
                model: Math.round(page.gridSpan / page.halfHour)
                Text {
                    textFormat: Text.PlainText
                    x: index * page.halfHour * gridView.msPx + Theme.px(8)
                    text: Qt.formatTime(new Date(page.gridFrom + index * page.halfHour), "hh:mm")
                    color: Theme.dim; font.pixelSize: Theme.fs(19)
                }
            }
        }
        ListView {
            id: guide
            anchors { top: ruler.bottom; bottom: parent.bottom; bottomMargin: Theme.px(30); left: parent.left; leftMargin: gridView.side; right: parent.right; rightMargin: Theme.px(Theme.phone ? 24 : 40) }
            clip: true
            spacing: Theme.px(6)
            model: page.gridMode ? page.channels : []
            highlightMoveDuration: Theme.normal
            highlightRangeMode: ListView.ApplyRange
            preferredHighlightBegin: Theme.px(80)
            preferredHighlightEnd: height - Theme.px(80)
            cacheBuffer: Theme.px(400)
            delegate: Item {
                id: gr
                width: guide.width
                height: Theme.px(78)
                readonly property bool cur: ListView.isCurrentItem
                readonly property int idx: index
                readonly property var items: { page.tick; return page.rowItems(modelData) }
                Rectangle {
                    width: gridView.labelW - Theme.px(10); height: parent.height
                    radius: Theme.px(12)
                    color: gr.cur && guide.activeFocus ? Theme.panel2 : Theme.panel
                    Text {
                        textFormat: Text.PlainText
                        anchors { left: parent.left; leftMargin: Theme.px(18); right: parent.right; rightMargin: Theme.px(12); verticalCenter: parent.verticalCenter }
                        text: (Theme.phone ? "" : (index + 1) + "   ") + (page.isFav(modelData) ? "★ " : "") + modelData.name
                        color: gr.cur ? Theme.text : Theme.dim
                        font.pixelSize: Theme.fontSmall; font.bold: gr.cur
                        elide: Text.ElideRight
                    }
                    // A tap on the channel watches it.
                    MouseArea { anchors.fill: parent; onClicked: { guide.currentIndex = index; page.play(index) } }
                }
                Item {
                    x: gridView.labelW
                    width: gridView.timeW; height: parent.height
                    clip: true
                    Repeater {
                        model: gr.items
                        Rectangle {
                            readonly property double s: Math.max(modelData.start.getTime(), page.gridFrom)
                            readonly property double e: Math.min(modelData.stop.getTime(), page.gridFrom + page.gridSpan)
                            readonly property bool chosen: gr.cur && guide.activeFocus && modelData.start.getTime() <= page.gridAt && page.gridAt < modelData.stop.getTime()
                            readonly property bool onNow: modelData.start.getTime() <= Date.now()
                            visible: e > s
                            x: (s - page.gridFrom) * gridView.msPx + Theme.px(2)
                            width: Math.max(0, (e - s) * gridView.msPx - Theme.px(4))
                            height: parent.height
                            radius: Theme.px(10)
                            color: chosen ? Theme.focus : (onNow ? "#2a2c40" : Theme.panel)
                            // A tap shows what it is (above); a second one watches.
                            MouseArea {
                                anchors.fill: parent
                                onClicked: {
                                    if (parent.chosen) { page.play(gr.idx); return }
                                    guide.currentIndex = gr.idx
                                    guide.forceActiveFocus()
                                    page.gridAt = Math.max(Date.now(), modelData.start.getTime())
                                }
                            }
                            Text {
                                textFormat: Text.PlainText
                                anchors { left: parent.left; leftMargin: Theme.px(14); right: parent.right; rightMargin: Theme.px(10); verticalCenter: parent.verticalCenter }
                                text: modelData.title
                                color: parent.chosen ? "#111" : Theme.text
                                font.pixelSize: Theme.fs(20); font.bold: parent.chosen
                                elide: Text.ElideRight
                            }
                        }
                    }
                    Text {
                        textFormat: Text.PlainText
                        visible: gr.items.length === 0
                        anchors { left: parent.left; leftMargin: Theme.px(14); verticalCenter: parent.verticalCenter }
                        text: Iptv.epgLoaded ? I18n.s.tvNoGuide : ""
                        color: Theme.dim; font.pixelSize: Theme.fs(19)
                    }
                }
            }
            Keys.onLeftPressed: page.gridStep(-1)
            Keys.onRightPressed: page.gridStep(1)
            Keys.onReturnPressed: if (currentIndex >= 0) page.play(currentIndex)
            Keys.onEnterPressed: if (currentIndex >= 0) page.play(currentIndex)
            Keys.onEscapePressed: page.closeGrid()
            Keys.onBackPressed: page.closeGrid()
            Keys.onPressed: (event) => { if (event.key === Qt.Key_Backspace) { page.closeGrid(); event.accepted = true } }
        }
        // Now.
        Rectangle {
            readonly property double t: (page.tick, Date.now())
            visible: t >= page.gridFrom && t < page.gridFrom + page.gridSpan
            x: gridView.x0 + (t - page.gridFrom) * gridView.msPx
            y: ruler.y
            width: Theme.px(3)
            height: parent.height - y - Theme.px(30)
            color: Theme.accent
            opacity: 0.8
        }
    }
}
