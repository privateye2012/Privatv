pragma Singleton
import QtQuick
import PrivaTV.Core

// Colours, sizes and animation timings shared by every screen.
QtObject {
    // Scale factor: 1.0 means a 1920x1080 screen at 100% interface size.
    property real u: 1
    // Main window, used by pages to navigate (open details, play, go back).
    property var nav: null
    // A phone held upright: its own layout (tabs at the bottom, touch).
    property bool phone: false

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
    // Text: the same, but never too small to read on a screen held in the
    // hand (a TV is only as small as the design makes it).
    readonly property int least: !System.touchScreen ? 0 : Math.round((phone ? 11 : 9) * Math.min(1, Settings.values.uiScale || 1))
    function fs(v) { return Math.max(px(v), least) }

    // A title's pictures. IMDb titles (tt...) have a logo and a wide
    // picture on metahub even when the add-on gives none.
    function imdbOf(item) {
        var m = /^(tt\d+)/.exec(String(item && item.id || ""))
        return m ? m[1] : ""
    }
    function logoOf(item) {
        if (!item) return ""
        if (item.logo) return item.logo
        var tt = imdbOf(item)
        return tt ? "https://images.metahub.space/logo/medium/" + tt + "/img" : ""
    }
    // A big picture of `where`: only while it can be seen, when the memory
    // is wanted for something else (a film is on, or the app is not on the
    // screen). It comes back from the disk with its page.
    function seen(where, url) {
        return Memory.level === 0 || (Memory.level === 1 && where.visible) ? url : ""
    }
    // An episode not seen yet, for who does not want to know what happens in
    // it (Definições › Esconder spoilers). Its picture is then asked for a
    // dozen dots wide, which shows as a blur and costs nothing.
    function spoiler(id, videoId) {
        return Settings.values.hideSpoilers === true && !(Library.revision, Library.isWatched(id, videoId))
    }
    function backdropOf(item) {
        if (!item) return ""
        if (item.background) return item.background
        var tt = imdbOf(item)
        return tt ? "https://images.metahub.space/background/medium/" + tt + "/img" : ""
    }

    // "há 2 h", "ontem", "há 3 dias" for a time in ms.
    function ago(ms) {
        var m = Math.floor((Date.now() - ms) / 60000)
        if (m < 1) return I18n.s.agoNow
        if (m < 60) return I18n.s.agoMin.replace("%1", m)
        var h = Math.floor(m / 60)
        if (h < 24) return I18n.s.agoHours.replace("%1", h)
        var d = Math.floor(h / 24)
        return d === 1 ? I18n.s.agoDay : I18n.s.agoDays.replace("%1", d)
    }
    // What an alert says, in one line: "T2 E8 · O regresso" / "Já há 4K".
    function alertDetail(a) {
        if (!a) return ""
        if (a.kind === "quality") return I18n.s.alertQualityTitle.replace("%1", a.quality)
        var t = a.title && !/^(episode|episódio|episodio|épisode)\s*\d+$/i.test(a.title) ? " · " + a.title : ""
        return "T" + a.season + " E" + a.episode + t
    }
    function alertTint(a) { return a && a.kind === "quality" ? "#4ade80" : "#fbbf24" }

    readonly property int fontSmall: fs(20)
    readonly property int fontNormal: px(24)
    readonly property int fontLarge: px(32)
    readonly property int fontTitle: px(54)
}
