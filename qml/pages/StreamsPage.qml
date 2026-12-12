import QtQuick
import PrivaTV
import PrivaTV.Core

// Streams for a movie or episode, grouped by add-on, as in Stremio.
FocusScope {
    id: page
    property var meta: ({})
    property string videoId: ""
    property string videoTitle: ""
    property bool done: false

    ListModel { id: streams }

    Component.onCompleted: {
        Addons.loadStreams(meta.type, videoId, function(group) {
            for (var i = 0; i < group.streams.length; ++i) {
                var s = group.streams[i]
                streams.append({
                    addonName: group.addonName,
                    name: s.name || "",
                    title: s.title || "",
                    url: s.url,
                    kind: s.kind,
                    headers: (s.headers || []).join("\n")
                })
            }
        }, function() { page.done = true })
        list.forceActiveFocus()
    }

    function play(i) {
        var s = streams.get(i)
        Theme.nav.play({
            url: s.url,
            headers: s.headers ? s.headers.split("\n") : [],
            title: meta.name || "",
            subtitle: videoTitle !== meta.name ? videoTitle : "",
            meta: meta,
            videoId: videoId,
            videoTitle: videoTitle
        })
    }

    Image {
        anchors.fill: parent
        anchors.leftMargin: -Theme.px(100)
        source: meta.background || ""
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        sourceSize.width: 1280
        opacity: status === Image.Ready ? 0.25 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }
    }

    Column {
        id: header
        anchors { left: parent.left; leftMargin: Theme.px(70); top: parent.top; topMargin: Theme.px(60) }
        spacing: Theme.px(8)
        Text { text: page.meta.name || ""; color: Theme.text; font.pixelSize: Theme.fontTitle; font.bold: true }
        Text {
            text: (page.videoTitle !== page.meta.name ? page.videoTitle + "   ·   " : "") + I18n.s.streams
            color: Theme.accent2
            font.pixelSize: Theme.fontNormal
        }
    }

    ListView {
        id: list
        anchors { top: header.bottom; topMargin: Theme.px(36); left: parent.left; leftMargin: Theme.px(60); right: parent.right; rightMargin: Theme.px(60); bottom: parent.bottom }
        model: streams
        clip: true
        spacing: Theme.px(10)
        keyNavigationEnabled: true
        highlightMoveDuration: Theme.normal
        highlightRangeMode: ListView.ApplyRange
        preferredHighlightBegin: Theme.px(80)
        preferredHighlightEnd: height - Theme.px(200)
        cacheBuffer: Theme.px(600)

        section.property: "addonName"
        section.delegate: Text {
            width: list.width
            height: Theme.px(64)
            verticalAlignment: Text.AlignBottom
            bottomPadding: Theme.px(10)
            leftPadding: Theme.px(12)
            text: section
            color: Theme.dim
            font.pixelSize: Theme.fontNormal
            font.bold: true
        }

        add: Transition {
            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.normal }
        }

        delegate: Rectangle {
            id: row
            width: list.width
            height: Math.max(Theme.px(96), texts.implicitHeight + Theme.px(30))
            radius: Theme.px(14)
            readonly property bool sel: ListView.isCurrentItem && list.activeFocus
            color: sel ? Theme.focus : (mouse.containsMouse ? Theme.panel2 : Theme.panel)
            Behavior on color { ColorAnimation { duration: Theme.fast } }

            Text {
                id: nameText
                anchors { left: parent.left; leftMargin: Theme.px(24); verticalCenter: parent.verticalCenter }
                width: Theme.px(260)
                text: model.name
                color: row.sel ? "#111" : Theme.text
                font.pixelSize: Theme.fontNormal
                font.bold: true
                wrapMode: Text.WordWrap
                maximumLineCount: 3
            }
            Column {
                id: texts
                anchors { left: nameText.right; leftMargin: Theme.px(24); right: badge.left; rightMargin: Theme.px(16); verticalCenter: parent.verticalCenter }
                Text {
                    width: parent.width
                    text: model.title
                    color: row.sel ? "#333" : Theme.dim
                    font.pixelSize: Theme.px(20)
                    wrapMode: Text.WordWrap
                    maximumLineCount: 4
                    elide: Text.ElideRight
                }
            }
            Rectangle {
                id: badge
                visible: model.kind === "torrent"
                anchors { right: parent.right; rightMargin: Theme.px(20); verticalCenter: parent.verticalCenter }
                width: badgeText.implicitWidth + Theme.px(24); height: Theme.px(36)
                radius: height / 2
                color: row.sel ? "#ddd" : Theme.panel2
                Text { id: badgeText; anchors.centerIn: parent; text: I18n.s.torrent; color: row.sel ? "#111" : Theme.dim; font.pixelSize: Theme.px(16) }
            }
            MouseArea {
                id: mouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { list.currentIndex = index; list.forceActiveFocus(); page.play(index) }
            }
        }

        Keys.onReturnPressed: if (currentIndex >= 0) page.play(currentIndex)
        Keys.onEnterPressed: if (currentIndex >= 0) page.play(currentIndex)
    }

    Text {
        anchors.centerIn: parent
        width: parent.width * 0.6
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        visible: streams.count === 0
        text: page.done ? I18n.s.noStreams : I18n.s.searchingStreams
        color: Theme.dim
        font.pixelSize: Theme.fontLarge
    }
}
