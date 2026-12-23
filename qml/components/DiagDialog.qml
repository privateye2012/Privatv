import QtQuick
import PrivaTV
import PrivaTV.Core

// Settings → About → Diagnostics: what the app sees when something fails
// on a device we cannot reach. Tests a few pictures the way the posters are
// loaded (QML) and the plain way (C++), and shows the last messages.
FocusScope {
    id: dlg
    anchors.fill: parent
    visible: false
    z: 100

    readonly property var urls: [
        "https://images.metahub.space/poster/medium/tt1375666/img",
        "https://image.tmdb.org/t/p/w185/oYuLEt3zVCKq57qu2F8dT7NIa6f.jpg",
        "https://raw.githubusercontent.com/privateye2012/Privatv/claude/zealous-meitner-0g8ohq/android/res/drawable/icon.png"
    ]
    property var results: ({})
    property int run: 0
    property Item returnFocus: null

    function show() {
        returnFocus = Window.activeFocusItem
        results = ({})
        run++
        visible = true
        for (var i = 0; i < urls.length; ++i) Diag.test(urls[i] + "?t=" + run)
        Qt.callLater(function() { closeBtn.forceActiveFocus() })
    }
    function close() {
        visible = false
        Theme.nav.restoreFocus(returnFocus)
    }
    Connections {
        target: Diag
        function onTested(url, text) {
            var r = Object.assign({}, dlg.results)
            r[url.replace(/\?t=\d+$/, "")] = text
            dlg.results = r
        }
    }
    function statusName(s) {
        return s === Image.Ready ? "pronta" : s === Image.Loading ? "a carregar" : s === Image.Error ? "ERRO" : "vazia"
    }
    function host(u) { return u.split("/")[2] }

    Keys.onEscapePressed: close()
    Keys.onBackPressed: close()
    Keys.onPressed: (event) => { if (event.key === Qt.Key_Backspace) { close(); event.accepted = true } }
    Keys.onUpPressed: flick.contentY = Math.max(0, flick.contentY - Theme.px(200))
    Keys.onDownPressed: flick.contentY = Math.max(0, Math.min(flick.contentHeight - flick.height, flick.contentY + Theme.px(200)))

    Rectangle { anchors.fill: parent; color: Theme.bg }
    MouseArea { anchors.fill: parent }

    Flickable {
        id: flick
        anchors { fill: parent; margins: Theme.phone ? 16 : Theme.px(60) }
        contentHeight: col.implicitHeight
        clip: true
        Column {
            id: col
            width: flick.width
            spacing: Theme.phone ? 10 : Theme.px(16)
            readonly property int fs: Theme.phone ? 13 : Theme.px(20)

            Text { textFormat: Text.PlainText; text: I18n.s.diagTitle; color: Theme.text; font.pixelSize: col.fs * 1.6; font.bold: true }
            Text { textFormat: Text.PlainText; width: parent.width; text: I18n.s.diagHint; color: Theme.dim; font.pixelSize: col.fs; wrapMode: Text.WordWrap }
            TvButton { id: closeBtn; text: I18n.s.close; onClicked: dlg.close() }
            Text { textFormat: Text.PlainText; width: parent.width; text: Diag.environment(); color: Theme.text; font.pixelSize: col.fs; wrapMode: Text.WrapAnywhere }

            Repeater {
                model: dlg.urls
                Row {
                    required property string modelData
                    spacing: Theme.phone ? 10 : Theme.px(16)
                    width: col.width
                    Rectangle {
                        width: Theme.phone ? 54 : Theme.px(90); height: width * 1.5
                        color: Theme.panel2
                        Image {
                            id: img
                            anchors.fill: parent
                            source: dlg.visible ? modelData + "?q=" + dlg.run : ""
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            sourceSize.width: 120
                        }
                    }
                    Text {
                        width: parent.width - (Theme.phone ? 64 : Theme.px(106))
                        text: "<b>" + dlg.host(modelData) + "</b><br>QML: " + dlg.statusName(img.status)
                              + (img.status === Image.Loading ? " " + Math.round(img.progress * 100) + "%" : "")
                              + "<br>C++: " + (dlg.results[modelData] || "…")
                        textFormat: Text.StyledText
                        color: Theme.text; font.pixelSize: col.fs
                        wrapMode: Text.WrapAnywhere
                    }
                }
            }
            Text { textFormat: Text.PlainText; text: I18n.s.diagLog; color: Theme.accent2; font.pixelSize: col.fs; font.bold: true }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: dlg.visible ? Diag.log.split("\n").slice(-60).reverse().join("\n") : ""
                color: Theme.dim; font.pixelSize: col.fs * 0.85
                font.family: "monospace"
                wrapMode: Text.WrapAnywhere
            }
        }
    }
}
