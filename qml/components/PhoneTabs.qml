import QtQuick
import PrivaTV
import PrivaTV.Core

// A phone held upright: the main sections as tabs along the bottom. Each
// is a symbol and a word; the one open is lit and underlined (no buttons).
Rectangle {
    id: bar
    property string current: "home"
    signal selected(string section)

    readonly property var sections: [
        { key: "search", icon: "search" },
        { key: "home", icon: "home" },
        { key: "calendar", icon: "calendar" },
        { key: "profile", icon: "bookmark", label: "library" },
        { key: "addons", icon: "grid" },
        { key: "settings", icon: "gear" }
    ]
    // Filmes, Séries, TV and Jogos open from Início: the tab stays there.
    readonly property string lit: ["movies", "series", "tv", "arcade"].indexOf(current) >= 0 ? "home" : current

    height: 62
    color: "#f20c0d13"
    Rectangle { anchors { left: parent.left; right: parent.right; top: parent.top } height: 1; color: "#22ffffff" }

    Row {
        anchors.fill: parent
        Repeater {
            model: bar.sections
            Item {
                required property var modelData
                readonly property bool on: bar.lit === modelData.key
                width: bar.width / bar.sections.length
                height: bar.height
                LineIcon {
                    id: icon
                    anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 8 }
                    width: 22; height: 22
                    name: modelData.icon
                    color: parent.on ? Theme.accent2 : Theme.dim
                }
                Text {
                    textFormat: Text.PlainText
                    id: label
                    anchors { horizontalCenter: parent.horizontalCenter; top: icon.bottom; topMargin: 1 }
                    width: parent.width - 2
                    horizontalAlignment: Text.AlignHCenter
                    text: I18n.s[modelData.label || modelData.key]
                    color: parent.on ? Theme.text : Theme.dim
                    font.pixelSize: 11
                    font.bold: parent.on
                    // A long name on a narrow phone: a little smaller, whole.
                    fontSizeMode: Text.HorizontalFit; minimumPixelSize: 8
                    elide: Text.ElideRight
                }
                Rectangle {
                    anchors { horizontalCenter: parent.horizontalCenter; top: label.bottom; topMargin: 3 }
                    width: parent.on ? Math.min(label.contentWidth, label.width) : 0
                    height: 2; radius: 1
                    color: Theme.accent
                    Behavior on width { NumberAnimation { duration: Theme.normal; easing.type: Easing.OutCubic } }
                }
                MouseArea { anchors.fill: parent; onClicked: bar.selected(modelData.key) }
            }
        }
    }
}
