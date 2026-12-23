import QtQuick
import PrivaTV
import PrivaTV.Core

// A small badge for where a title is (Netflix, Prime Video, HBO Max...) or
// comes out (the cinema): the platform's name in its colours, so it reads
// at a glance. Unknown platforms get a plain one with their name.
Rectangle {
    id: badge
    property string name: ""
    property real size: Theme.px(30)          // height

    readonly property var look: {
        var n = name.toLowerCase()
        function L(label, bg, fg, bold) { return { label: label, bg: bg, fg: fg, bold: bold !== false } }
        if (n === "cinema") return L("🎬 " + (I18n.s.platformCinema || "Cinema"), "#f5c518", "#111")
        if (n.indexOf("netflix") >= 0) return L("NETFLIX", "#000000", "#e50914")
        if (n.indexOf("prime") >= 0 || n.indexOf("amazon") >= 0) return L("prime video", "#00a8e1", "#ffffff")
        if (n.indexOf("disney") >= 0) return L("Disney+", "#0b1e5b", "#ffffff")
        if (n.indexOf("hbo") >= 0) return L("HBO Max", "#002be7", "#ffffff")
        if (n === "max" || n.indexOf("max ") === 0) return L("max", "#002be7", "#ffffff")
        if (n.indexOf("apple tv") >= 0) return L(" tv+", "#000000", "#ffffff")
        if (n.indexOf("itunes") >= 0 || n.indexOf("apple") >= 0) return L(" Apple", "#000000", "#ffffff")
        if (n.indexOf("skyshowtime") >= 0) return L("SkyShowtime", "#14146e", "#ffffff")
        if (n.indexOf("paramount") >= 0) return L("Paramount+", "#0064ff", "#ffffff")
        if (n.indexOf("hulu") >= 0) return L("hulu", "#1ce783", "#0b0c0f")
        if (n.indexOf("peacock") >= 0) return L("peacock", "#000000", "#ffffff")
        if (n.indexOf("crunchyroll") >= 0) return L("crunchyroll", "#f47521", "#ffffff")
        if (n.indexOf("rakuten") >= 0) return L("Rakuten TV", "#bf0000", "#ffffff")
        if (n.indexOf("filmin") >= 0) return L("filmin", "#ffffff", "#e6007e")
        if (n.indexOf("rtp") >= 0) return L("RTP Play", "#1d1d1b", "#e1e1e1")
        if (n.indexOf("opto") >= 0) return L("OPTO", "#ff2d55", "#ffffff")
        if (n.indexOf("tvi") >= 0) return L("TVI Player", "#ffcc00", "#111111")
        if (n.indexOf("movistar") >= 0) return L("Movistar+", "#019df4", "#ffffff")
        if (n.indexOf("google") >= 0) return L("Google Play", "#ffffff", "#3c4043")
        if (n.indexOf("youtube") >= 0) return L("YouTube", "#ff0000", "#ffffff")
        if (n.indexOf("mubi") >= 0) return L("MUBI", "#001489", "#ffffff")
        if (n.indexOf("pluto") >= 0) return L("Pluto TV", "#2a2a2a", "#fff200")
        if (n.indexOf("tubi") >= 0) return L("tubi", "#fa382f", "#ffffff")
        return L(name, "#2a2d40", "#f2f2f5", false)
    }

    height: size
    width: label.implicitWidth + size * 0.7
    radius: size * 0.22
    color: look.bg
    border.width: look.bg === "#000000" || look.bg === "#ffffff" ? 1 : 0
    border.color: look.bg === "#000000" ? "#40ffffff" : "#30000000"
    Text {
        textFormat: Text.PlainText
        id: label
        anchors.centerIn: parent
        text: badge.look.label
        color: badge.look.fg
        font.pixelSize: badge.size * 0.52
        font.bold: badge.look.bold
        font.letterSpacing: badge.look.label === "NETFLIX" ? badge.size * 0.04 : 0
    }
}
