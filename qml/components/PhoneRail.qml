import QtQuick
import PrivaTV
import PrivaTV.Core

// A phone held upright: the main sections in a narrow rail on the left.
// The logo on top, then each section as a symbol and a word; the one open
// sits in a soft accent square.
Rectangle {
    id: rail
    property string current: "home"
    signal selected(string section)

    readonly property var sections: [
        { key: "home", icon: "home" },
        { key: "search", icon: "search" },
        { key: "calendar", icon: "calendar" },
        { key: "profile", icon: "bookmark", label: "library" },
        { key: "addons", icon: "grid" },
        { key: "settings", icon: "gear" }
    ]
    // Filmes, Séries, TV and Jogos open from Início: the rail stays there.
    readonly property string lit: ["movies", "series", "tv", "arcade"].indexOf(current) >= 0 ? "home" : current

    width: 76
    color: "#0a0b10"
    Rectangle { anchors { top: parent.top; bottom: parent.bottom; right: parent.right } width: 1; color: "#1affffff" }

    Image {
        id: logo
        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 18 }
        width: 46; height: 46
        source: "qrc:/PrivaTV/assets/jimmy-logo.png"
        sourceSize.width: 128; sourceSize.height: 128
        mipmap: true
        MouseArea { anchors.fill: parent; onClicked: rail.selected("home") }
    }

    Column {
        anchors { top: logo.bottom; topMargin: 26; horizontalCenter: parent.horizontalCenter }
        spacing: 10
        Repeater {
            model: rail.sections
            Item {
                id: entry
                required property var modelData
                readonly property bool on: rail.lit === modelData.key
                width: 64; height: 62
                Rectangle {
                    anchors.fill: parent
                    radius: 16
                    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22)
                    border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                    border.width: 1
                    opacity: entry.on ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Theme.fast } }
                }
                LineIcon {
                    id: icon
                    anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 9 }
                    width: 24; height: 24
                    name: entry.modelData.icon
                    color: entry.on ? Theme.accent2 : "#9a9aad"
                }
                Text {
                    anchors { horizontalCenter: parent.horizontalCenter; top: icon.bottom; topMargin: 4 }
                    width: parent.width - 2
                    horizontalAlignment: Text.AlignHCenter
                    text: I18n.s[entry.modelData.label || entry.modelData.key]
                    color: entry.on ? Theme.text : "#9a9aad"
                    font.pixelSize: 11
                    font.bold: entry.on
                    elide: Text.ElideRight
                }
                MouseArea { anchors.fill: parent; onClicked: rail.selected(entry.modelData.key) }
            }
        }
    }
}
