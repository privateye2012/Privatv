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

    // On a phone (upright) the name goes on its own line, the choice under it.
    height: Theme.phone ? col.implicitHeight + valueBox.height + Theme.px(34)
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
        color: opt.activeFocus ? Theme.panel2 : (mouse.containsMouse ? Theme.panel : "transparent")
        border.color: opt.activeFocus ? Theme.focus : "transparent"
        border.width: Theme.px(3)
        Behavior on color { ColorAnimation { duration: Theme.fast } }
    }

    Column {
        id: col
        x: Theme.px(Theme.phone ? 18 : 24)
        y: Theme.phone ? Theme.px(14) : (opt.height - implicitHeight) / 2
        width: (Theme.phone ? opt.width : valueBox.x) - x - Theme.px(20)
        spacing: Theme.px(4)
        Text { text: opt.label; color: Theme.text; font.pixelSize: Theme.fontNormal; width: parent.width; elide: Text.ElideRight }
        Text { visible: opt.hint !== ""; text: opt.hint; color: Theme.dim; font.pixelSize: Theme.px(18); width: parent.width; wrapMode: Text.WordWrap }
    }

    Row {
        id: valueBox
        x: opt.width - width - Theme.px(Theme.phone ? 12 : 20)
        y: Theme.phone ? col.y + col.implicitHeight + Theme.px(6) : (opt.height - height) / 2
        spacing: Theme.px(14)
        Text {
            text: "‹"; color: opt.activeFocus ? Theme.text : Theme.dim; font.pixelSize: Theme.px(40)
            anchors.verticalCenter: parent.verticalCenter
            MouseArea { anchors.fill: parent; anchors.margins: -Theme.px(10); onClicked: { opt.forceActiveFocus(); opt.step(-1) } }
        }
        Text {
            width: Theme.px(Theme.phone ? 330 : 300)
            horizontalAlignment: Text.AlignHCenter
            anchors.verticalCenter: parent.verticalCenter
            text: opt.index >= 0 ? opt.options[opt.index].label : String(opt.value)
            color: opt.activeFocus ? Theme.accent2 : Theme.text
            font.pixelSize: Theme.fontNormal
            font.bold: true
            elide: Text.ElideRight
        }
        Text {
            text: "›"; color: opt.activeFocus ? Theme.text : Theme.dim; font.pixelSize: Theme.px(40)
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
