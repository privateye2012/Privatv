import QtQuick
import QtQuick.Controls.Basic
import PrivaTV

// Settings row with a text field. OK starts editing, OK again saves.
FocusScope {
    id: row
    property string label: ""
    property string hint: ""
    property string value: ""
    property string placeholder: ""
    signal saved(string text)

    height: col.implicitHeight + Theme.px(32)

    Rectangle {
        anchors.fill: parent
        radius: Theme.px(14)
        color: row.activeFocus ? Theme.panel2 : (Theme.phone ? Theme.panel : "transparent")
        border.color: row.activeFocus ? Theme.focus : "transparent"
        border.width: Theme.px(3)
    }

    Column {
        id: col
        anchors { left: parent.left; right: parent.right; margins: Theme.px(Theme.phone ? 26 : 24); verticalCenter: parent.verticalCenter }
        spacing: Theme.px(8)
        Text { textFormat: Text.PlainText; text: row.label; color: Theme.text; font.pixelSize: Theme.fontNormal }
        TextField {
            id: field
            width: parent.width
            text: row.value
            placeholderText: row.placeholder
            font.pixelSize: Theme.fontSmall
            color: Theme.text
            placeholderTextColor: Theme.dim
            selectByMouse: true
            focus: true
            background: Rectangle {
                radius: Theme.px(10)
                color: Theme.bg
                border.color: field.activeFocus ? Theme.accent : Theme.panel2
                border.width: Theme.px(2)
            }
            onEditingFinished: if (text !== row.value) row.saved(text)
            onActiveFocusChanged: if (!activeFocus && text !== row.value) row.saved(text)
            Keys.onReturnPressed: { row.saved(text); event.accepted = false }
        }
        Text {
            textFormat: Text.PlainText
            visible: row.hint !== ""
            text: row.hint
            width: parent.width
            wrapMode: Text.WordWrap
            color: Theme.dim
            font.pixelSize: Theme.fs(18)
        }
    }

    // Keep the field in sync when the value changes elsewhere (phone).
    onValueChanged: if (!field.activeFocus) field.text = value
}
