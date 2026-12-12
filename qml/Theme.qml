pragma Singleton
import QtQuick
import PrivaTV.Core

// Colours, sizes and animation timings shared by every screen.
QtObject {
    // Scale factor: 1.0 means a 1920x1080 screen at 100% interface size.
    property real u: 1
    // Main window, used by pages to navigate (open details, play, go back).
    property var nav: null

    readonly property color bg: "#0c0d13"
    readonly property color bgTop: "#1a1430"
    readonly property color panel: "#161824"
    readonly property color panel2: "#212436"
    readonly property color accent: "#7b5bf5"
    readonly property color accent2: "#a68bff"
    readonly property color text: "#f2f2f5"
    readonly property color dim: "#9a9cb0"
    readonly property color focus: "#ffffff"
    readonly property color danger: "#ff5c70"

    // Animations are short and only move opacity/scale/position, which the
    // GPU does almost for free. They can be turned off in Settings.
    readonly property bool animate: Settings.values.animations === true
    readonly property int fast: animate ? 120 : 0
    readonly property int normal: animate ? 220 : 0
    readonly property int slow: animate ? 450 : 0

    function px(v) { return Math.round(v * u) }

    readonly property int fontSmall: px(20)
    readonly property int fontNormal: px(24)
    readonly property int fontLarge: px(32)
    readonly property int fontTitle: px(54)
}
