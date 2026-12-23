import QtQuick
import QtQuick.Window
import PrivaTV
import PrivaTV.Core

// The Trailer button on Android: there is no yt-dlp there, so YouTube's own
// player fills the screen inside the app (the YouTube app is never opened).
// OK pauses, \u2190 \u2192 jump 10 s, Back leaves; on a phone, its own controls.
FocusScope {
    id: page
    readonly property bool fullScreen: true
    property var keys: []            // YouTube ids, best first
    property string title: ""
    property string subtitles: ""    // languages as in the settings ("" = none)
    property string key: ""
    property bool started: false
    property bool failed: false

    focus: true
    Component.onCompleted: { Playback.sideways = true; begin.start() }
    Component.onDestruction: { Playback.sideways = false; WebTrailer.release() }
    // Once the screen has turned and the page has its final size.
    Timer { id: begin; interval: 300; onTriggered: { page.place(); page.next() } }
    onWidthChanged: if (key !== "") place()
    onHeightChanged: if (key !== "") place()

    function place() {
        var p = page.mapToItem(null, 0, 0), d = Screen.devicePixelRatio
        WebTrailer.prepare(Math.round(p.x * d), Math.round(p.y * d), Math.round(width * d), Math.round(height * d),
                           true, System.touchScreen)
    }
    function next() {
        if (!keys.length) { key = ""; failed = true; return }
        key = keys[0]
        keys = keys.slice(1)
        place()
        WebTrailer.load(key, 100, subtitles)
        WebTrailer.reveal()
    }
    Connections {
        target: WebTrailer
        function onStarted(key) { if (key === page.key) page.started = true }
        function onEnded(key) { if (key === page.key) Theme.nav.goBack() }
        function onFailed(key) { if (key === page.key) { page.started = false; page.next() } }
    }
    // Left the app: the trailer stops.
    Connections {
        target: Qt.application
        function onStateChanged() { if (Qt.application.state === Qt.ApplicationSuspended) Theme.nav.goBack() }
    }

    Rectangle { anchors.fill: parent; color: "black" }
    Column {
        anchors.centerIn: parent
        width: parent.width * 0.8
        spacing: Theme.px(16)
        Text {
            textFormat: Text.PlainText
            width: parent.width
            text: page.title
            color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true
            horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
        }
        Text {
            textFormat: Text.PlainText
            width: parent.width
            text: page.failed ? I18n.s.trailerFailed : I18n.s.loading
            color: Theme.dim; font.pixelSize: Theme.fontNormal
            horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WordWrap
        }
    }
    // Phone: a tap leaves once there is nothing to play.
    MouseArea { anchors.fill: parent; enabled: page.failed; onClicked: Theme.nav.goBack() }

    Keys.onPressed: (event) => {
        var k = event.key
        if (k === Qt.Key_Escape || k === Qt.Key_Back || k === Qt.Key_Backspace) Theme.nav.goBack()
        else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Select || k === Qt.Key_Space
                 || k === Qt.Key_MediaPlay || k === Qt.Key_MediaPause || k === Qt.Key_MediaTogglePlayPause) {
            if (page.failed) Theme.nav.goBack(); else WebTrailer.command("toggle")
        }
        else if (k === Qt.Key_Left) WebTrailer.command("back")
        else if (k === Qt.Key_Right) WebTrailer.command("forward")
        event.accepted = true
    }
}
