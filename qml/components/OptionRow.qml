import QtQuick
import PrivaTV

// Settings row with a list of choices. ← → (or OK, or a click) changes it.
FocusScope {
    id: opt
    property string label: ""
    property string hint: ""
    property var options: []      // [{value, label}]
    property var value
    signal chosen(var value)

    // Name on the left, the choice on the right (on a phone too: a card per row).
    height: Theme.phone ? Math.max(Theme.px(100), col.implicitHeight + Theme.px(36))
                        : Math.max(Theme.px(84), col.implicitHeight + Theme.px(28))

    readonly property int index: {
        for (var i = 0; i < options.length; ++i)
            if (String(options[i].value) === String(value)) return i
        return -1
    }
    function step(d) {
        if (!options.length) return
        var i = (index + d + options.length) % options.length
        chosen(options[i].value)
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.px(14)
        color: opt.activeFocus ? Theme.panel2 : (mouse.containsMouse || Theme.phone ? Theme.panel : "transparent")
        border.color: opt.activeFocus ? Theme.focus : "transparent"
        border.width: Theme.px(3)
        Behavior on color { ColorAnimation { duration: Theme.fast } }
    }

    Column {
        id: col
        x: Theme.px(Theme.phone ? 26 : 24)
        y: (opt.height - implicitHeight) / 2
        width: valueBox.x - x - Theme.px(20)
        spacing: Theme.px(4)
        Text { text: opt.label; color: Theme.text; font.pixelSize: Theme.fontNormal; width: parent.width; elide: Text.ElideRight }
        Text { visible: opt.hint !== ""; text: opt.hint; color: Theme.dim; font.pixelSize: Theme.px(18); width: parent.width; wrapMode: Text.WordWrap }
    }

    Row {
        id: valueBox
        x: opt.width - width - Theme.px(Theme.phone ? 18 : 20)
        y: (opt.height - height) / 2
        spacing: Theme.px(Theme.phone ? 8 : 14)
        Text {
            text: "‹"; color: opt.activeFocus ? Theme.text : Theme.dim; font.pixelSize: Theme.px(Theme.phone ? 34 : 40)
            anchors.verticalCenter: parent.verticalCenter
            MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(10); onClicked: { opt.forceActiveFocus(); opt.step(-1) } }
        }
        Text {
            width: Theme.phone ? Math.min(implicitWidth, opt.width * 0.4) : Theme.px(300)
            horizontalAlignment: Text.AlignHCenter
            anchors.verticalCenter: parent.verticalCenter
            text: opt.index >= 0 ? opt.options[opt.index].label : String(opt.value)
            color: opt.activeFocus ? Theme.accent2 : Theme.text
            font.pixelSize: Theme.phone ? Theme.fontSmall * 1.1 : Theme.fontNormal
            font.bold: true
            elide: Text.ElideRight
        }
        Text {
            text: "›"; color: opt.activeFocus ? Theme.text : Theme.dim; font.pixelSize: Theme.px(Theme.phone ? 34 : 40)
            anchors.verticalCenter: parent.verticalCenter
            MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(10); onClicked: { opt.forceActiveFocus(); opt.step(1) } }
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        z: -1
        hoverEnabled: true
        onClicked: { opt.forceActiveFocus(); opt.step(1) }
    }

    Keys.onLeftPressed: step(-1)
    Keys.onRightPressed: step(1)
    Keys.onReturnPressed: step(1)
    Keys.onEnterPressed: step(1)
}
