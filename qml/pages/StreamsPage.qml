import QtQuick
import PrivaTV
import PrivaTV.Core

// Streams for a movie or episode, grouped by add-on, as in Stremio.
FocusScope {
    id: page
    property var meta: ({})
    property string videoId: ""
    property string videoTitle: ""

    Component.onCompleted: sources.forceActiveFocus()

    Image {
        anchors.fill: parent
        anchors.leftMargin: -Theme.px(100)
        source: Theme.seen(page, meta.background || "")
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
        Text { textFormat: Text.PlainText; text: page.meta.name || ""; color: Theme.text; font.pixelSize: Theme.fontTitle; font.bold: true }
        Text {
            textFormat: Text.PlainText
            text: (page.videoTitle !== page.meta.name ? page.videoTitle + "   ·   " : "") + I18n.s.streams
            color: Theme.accent2
            font.pixelSize: Theme.fontNormal
        }
    }

    // Same sorted cards as on a movie's page: quality, seeders and size.
    SourceRow {
        id: sources
        anchors { left: parent.left; leftMargin: Theme.px(70); right: parent.right; top: header.bottom; topMargin: Theme.px(60) }
        height: Theme.px(300)
        meta: page.meta
        videoId: page.videoId
        videoTitle: page.videoTitle
    }
}
