import QtQuick
import PrivaTV
import PrivaTV.Core

// Live TV: groups on the left, channels with what is on now in the middle,
// the schedule of the selected channel on the right.
FocusScope {
    id: page
    property string group: ""
    property var channels: Iptv.channels(group)
    property int tick: 0     // refreshes "now playing" every minute

    Timer { interval: 60000; repeat: true; running: true; onTriggered: page.tick++ }

    Connections {
        target: Iptv
        function onChannelsChanged() { page.channels = Iptv.channels(page.group) }
    }

    function selectGroup(name) {
        group = name
        channels = Iptv.channels(name)
        channelList.currentIndex = 0
    }

    function play(index) {
        Theme.nav.play({ channels: page.channels, channelIndex: index })
    }

    Component.onCompleted: (Iptv.channelCount > 0 ? channelList : groupList).forceActiveFocus()

    Text {
        id: heading
        x: Theme.px(60); y: Theme.px(50)
        text: I18n.s.tvSection
        color: Theme.text
        font.pixelSize: Theme.fontTitle
        font.bold: true
    }
    Text {
        anchors { left: heading.right; leftMargin: Theme.px(24); baseline: heading.baseline }
        text: Iptv.loading ? I18n.s.loading : Iptv.channelCount + " " + I18n.s.channels
        color: Theme.dim
        font.pixelSize: Theme.fontNormal
    }

    // ------------------------------------------------------------ groups

    ListView {
        id: groupList
        anchors { top: heading.bottom; topMargin: Theme.px(36); left: parent.left; leftMargin: Theme.px(50); bottom: parent.bottom; bottomMargin: Theme.px(30) }
        width: Theme.px(340)
        clip: true
        spacing: Theme.px(4)
        keyNavigationEnabled: true
        highlightMoveDuration: Theme.normal
        model: [{ name: "", count: Iptv.channelCount }].concat(Iptv.groups)
        visible: Iptv.channelCount > 0

        delegate: Rectangle {
            width: groupList.width
            height: Theme.px(64)
            radius: Theme.px(12)
            readonly property bool sel: ListView.isCurrentItem && groupList.activeFocus
            readonly property bool chosen: modelData.name === page.group
            color: sel ? Theme.focus : (chosen ? Theme.panel2 : (gm.containsMouse ? Theme.panel : "transparent"))
            Behavior on color { ColorAnimation { duration: Theme.fast } }
            Text {
                anchors { left: parent.left; leftMargin: Theme.px(20); right: countText.left; rightMargin: Theme.px(10); verticalCenter: parent.verticalCenter }
                text: modelData.name || I18n.s.allChannels
                color: parent.sel ? "#111" : Theme.text
                font.pixelSize: Theme.fontSmall
                font.bold: parent.chosen
                elide: Text.ElideRight
            }
            Text {
                id: countText
                anchors { right: parent.right; rightMargin: Theme.px(20); verticalCenter: parent.verticalCenter }
                text: modelData.count
                color: parent.sel ? "#555" : Theme.dim
                font.pixelSize: Theme.px(18)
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
        anchors { top: groupList.top; bottom: groupList.bottom; left: groupList.right; leftMargin: Theme.px(24); right: schedulePanel.left; rightMargin: Theme.px(24) }
        clip: true
        spacing: Theme.px(6)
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
            height: Theme.px(96)
            radius: Theme.px(14)
            readonly property bool sel: ListView.isCurrentItem && channelList.activeFocus
            readonly property var nn: { page.tick; return Iptv.epgLoaded ? Iptv.nowNext(modelData.epgKey) : ({}) }
            color: sel ? Theme.focus : (cm.containsMouse ? Theme.panel2 : Theme.panel)
            scale: sel ? 1.02 : 1
            Behavior on scale { NumberAnimation { duration: Theme.fast } }
            Behavior on color { ColorAnimation { duration: Theme.fast } }

            Text {
                id: num
                anchors { left: parent.left; leftMargin: Theme.px(16); verticalCenter: parent.verticalCenter }
                width: Theme.px(50)
                text: index + 1
                color: ch.sel ? "#555" : Theme.dim
                font.pixelSize: Theme.px(20)
                horizontalAlignment: Text.AlignRight
            }
            Rectangle {
                id: logoBox
                anchors { left: num.right; leftMargin: Theme.px(16); verticalCenter: parent.verticalCenter }
                width: Theme.px(120); height: Theme.px(68)
                radius: Theme.px(8)
                color: "#26ffffff"
                Image {
                    anchors.fill: parent
                    anchors.margins: Theme.px(6)
                    source: modelData.logo || ""
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    sourceSize.height: height
                }
            }
            Column {
                anchors { left: logoBox.right; leftMargin: Theme.px(20); right: parent.right; rightMargin: Theme.px(20); verticalCenter: parent.verticalCenter }
                spacing: Theme.px(6)
                Text {
                    width: parent.width
                    text: modelData.name
                    color: ch.sel ? "#111" : Theme.text
                    font.pixelSize: Theme.fontNormal
                    font.bold: true
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    visible: !!ch.nn.now
                    text: ch.nn.now ? ch.nn.now.title : ""
                    color: ch.sel ? "#444" : Theme.dim
                    font.pixelSize: Theme.px(19)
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
        }
        Keys.onLeftPressed: groupList.forceActiveFocus()
        Keys.onReturnPressed: if (currentIndex >= 0) page.play(currentIndex)
        Keys.onEnterPressed: if (currentIndex >= 0) page.play(currentIndex)
    }

    // ------------------------------------------------------------ schedule

    Rectangle {
        id: schedulePanel
        anchors { top: groupList.top; bottom: groupList.bottom; right: parent.right; rightMargin: Theme.px(40) }
        width: Theme.px(480)
        radius: Theme.px(18)
        color: Theme.panel
        visible: Iptv.channelCount > 0

        readonly property var current: channelList.currentIndex >= 0 && channelList.currentIndex < page.channels.length
                                         ? page.channels[channelList.currentIndex] : null
        readonly property var items: { page.tick; return current && Iptv.epgLoaded ? Iptv.schedule(current.epgKey) : [] }

        Text {
            id: schedTitle
            anchors { left: parent.left; top: parent.top; margins: Theme.px(24) }
            width: parent.width - Theme.px(48)
            text: schedulePanel.current ? schedulePanel.current.name : ""
            color: Theme.text
            font.pixelSize: Theme.fontLarge
            font.bold: true
            elide: Text.ElideRight
        }
        Text {
            anchors { left: parent.left; top: schedTitle.bottom; leftMargin: Theme.px(24); topMargin: Theme.px(4) }
            text: I18n.s.schedule
            color: Theme.accent2
            font.pixelSize: Theme.fontSmall
        }
        ListView {
            anchors { fill: parent; topMargin: Theme.px(110); margins: Theme.px(24) }
            clip: true
            interactive: true
            spacing: Theme.px(16)
            model: schedulePanel.items
            delegate: Column {
                width: ListView.view.width
                spacing: Theme.px(2)
                Text {
                    text: Qt.formatTime(modelData.start, "hh:mm") + " – " + Qt.formatTime(modelData.stop, "hh:mm")
                    color: index === 0 ? Theme.accent2 : Theme.dim
                    font.pixelSize: Theme.px(18)
                }
                Text {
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
        Text { anchors.horizontalCenter: parent.horizontalCenter; text: I18n.s.noChannels; color: Theme.text; font.pixelSize: Theme.fontLarge }
        Text { anchors.horizontalCenter: parent.horizontalCenter; text: I18n.s.noChannelsHint; color: Theme.dim; font.pixelSize: Theme.fontNormal }
        Text {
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
}
