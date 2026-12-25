import QtQuick

// A small outline icon, drawn (phones may not have the symbol fonts the
// box has): home, search, heart, plus, gear, back, play.
Canvas {
    id: ic
    property string name: "home"
    property color color: "white"
    property real line: Math.max(1.5, width / 13)
    property bool filled: false        // the heart, when on
    width: 24; height: 24
    onColorChanged: requestPaint()
    onNameChanged: requestPaint()
    onFilledChanged: requestPaint()
    onWidthChanged: requestPaint()
    onLineChanged: requestPaint()
    onPaint: {
        var c = getContext("2d"), w = width, h = height
        c.reset()
        c.strokeStyle = color; c.fillStyle = color
        c.lineWidth = line; c.lineJoin = "round"; c.lineCap = "round"
        c.beginPath()
        if (name === "home") {
            c.moveTo(w * 0.12, h * 0.48); c.lineTo(w * 0.5, h * 0.14); c.lineTo(w * 0.88, h * 0.48)
            c.moveTo(w * 0.22, h * 0.4); c.lineTo(w * 0.22, h * 0.86); c.lineTo(w * 0.78, h * 0.86); c.lineTo(w * 0.78, h * 0.4)
            c.moveTo(w * 0.42, h * 0.86); c.lineTo(w * 0.42, h * 0.62); c.lineTo(w * 0.58, h * 0.62); c.lineTo(w * 0.58, h * 0.86)
        } else if (name === "search") {
            c.arc(w * 0.43, h * 0.43, w * 0.27, 0, Math.PI * 2)
            c.moveTo(w * 0.63, h * 0.63); c.lineTo(w * 0.86, h * 0.86)
        } else if (name === "heart") {
            c.moveTo(w * 0.5, h * 0.84)
            c.bezierCurveTo(w * 0.1, h * 0.58, w * 0.06, h * 0.3, w * 0.28, h * 0.2)
            c.bezierCurveTo(w * 0.4, h * 0.15, w * 0.48, h * 0.24, w * 0.5, h * 0.3)
            c.bezierCurveTo(w * 0.52, h * 0.24, w * 0.6, h * 0.15, w * 0.72, h * 0.2)
            c.bezierCurveTo(w * 0.94, h * 0.3, w * 0.9, h * 0.58, w * 0.5, h * 0.84)
        } else if (name === "plus") {
            c.moveTo(w * 0.5, h * 0.16); c.lineTo(w * 0.5, h * 0.84)
            c.moveTo(w * 0.16, h * 0.5); c.lineTo(w * 0.84, h * 0.5)
        } else if (name === "gear") {
            for (let i = 0; i < 8; ++i) {
                const a = i * Math.PI / 4
                c.moveTo(w * 0.5 + Math.cos(a) * w * 0.3, h * 0.5 + Math.sin(a) * h * 0.3)
                c.lineTo(w * 0.5 + Math.cos(a) * w * 0.42, h * 0.5 + Math.sin(a) * h * 0.42)
            }
            c.moveTo(w * 0.8, h * 0.5)
            c.arc(w * 0.5, h * 0.5, w * 0.3, 0, Math.PI * 2)
            c.moveTo(w * 0.62, h * 0.5)
            c.arc(w * 0.5, h * 0.5, w * 0.12, 0, Math.PI * 2)
        } else if (name === "back") {
            c.moveTo(w * 0.62, h * 0.18); c.lineTo(w * 0.3, h * 0.5); c.lineTo(w * 0.62, h * 0.82)
        } else if (name === "chevron") {
            c.moveTo(w * 0.38, h * 0.18); c.lineTo(w * 0.7, h * 0.5); c.lineTo(w * 0.38, h * 0.82)
        } else if (name === "subs") {
            // A screen with two lines of text.
            c.moveTo(w * 0.12, h * 0.22); c.lineTo(w * 0.88, h * 0.22); c.lineTo(w * 0.88, h * 0.78)
            c.lineTo(w * 0.12, h * 0.78); c.closePath()
            c.moveTo(w * 0.26, h * 0.5); c.lineTo(w * 0.46, h * 0.5)
            c.moveTo(w * 0.56, h * 0.5); c.lineTo(w * 0.74, h * 0.5)
            c.moveTo(w * 0.26, h * 0.64); c.lineTo(w * 0.62, h * 0.64)
        } else if (name === "audio") {
            // A sound wave: bars of different heights.
            var bars = [0.18, 0.34, 0.52, 0.3, 0.44, 0.22]
            for (var b = 0; b < bars.length; ++b) {
                var x = w * (0.17 + b * 0.132)
                c.moveTo(x, h * (0.5 - bars[b] / 1.4)); c.lineTo(x, h * (0.5 + bars[b] / 1.4))
            }
        } else if (name === "moon") {
            c.arc(w * 0.5, h * 0.5, w * 0.32, Math.PI * 0.35, Math.PI * 1.65)
            c.bezierCurveTo(w * 0.42, h * 0.3, w * 0.42, h * 0.7, w * 0.6, h * 0.8)
        } else if (name === "film") {
            // A strip of film with a play mark: the trailer.
            c.moveTo(w * 0.14, h * 0.2); c.lineTo(w * 0.86, h * 0.2); c.lineTo(w * 0.86, h * 0.8)
            c.lineTo(w * 0.14, h * 0.8); c.closePath()
            c.moveTo(w * 0.3, h * 0.2); c.lineTo(w * 0.3, h * 0.8)
            c.moveTo(w * 0.7, h * 0.2); c.lineTo(w * 0.7, h * 0.8)
            for (var f = 0; f < 3; ++f) {
                var fy = h * (0.32 + f * 0.18)
                c.moveTo(w * 0.19, fy); c.lineTo(w * 0.25, fy)
                c.moveTo(w * 0.75, fy); c.lineTo(w * 0.81, fy)
            }
            c.moveTo(w * 0.44, h * 0.38); c.lineTo(w * 0.58, h * 0.5); c.lineTo(w * 0.44, h * 0.62); c.closePath()
        } else if (name === "calendar") {
            c.rect(w * 0.14, h * 0.22, w * 0.72, h * 0.64)
            c.moveTo(w * 0.14, h * 0.42); c.lineTo(w * 0.86, h * 0.42)
            c.moveTo(w * 0.34, h * 0.12); c.lineTo(w * 0.34, h * 0.3)
            c.moveTo(w * 0.66, h * 0.12); c.lineTo(w * 0.66, h * 0.3)
            c.moveTo(w * 0.32, h * 0.6); c.lineTo(w * 0.42, h * 0.6)
            c.moveTo(w * 0.58, h * 0.6); c.lineTo(w * 0.68, h * 0.6)
            c.moveTo(w * 0.32, h * 0.74); c.lineTo(w * 0.42, h * 0.74)
        } else if (name === "clock") {
            c.arc(w * 0.5, h * 0.5, w * 0.36, 0, Math.PI * 2)
            c.moveTo(w * 0.5, h * 0.28); c.lineTo(w * 0.5, h * 0.5); c.lineTo(w * 0.66, h * 0.6)
        } else if (name === "flag") {
            c.moveTo(w * 0.24, h * 0.88); c.lineTo(w * 0.24, h * 0.14)
            c.lineTo(w * 0.8, h * 0.14); c.lineTo(w * 0.68, h * 0.32); c.lineTo(w * 0.8, h * 0.5); c.lineTo(w * 0.24, h * 0.5)
        } else if (name === "check") {
            c.moveTo(w * 0.16, h * 0.52); c.lineTo(w * 0.4, h * 0.76); c.lineTo(w * 0.86, h * 0.26)
        } else if (name === "close") {
            c.moveTo(w * 0.24, h * 0.24); c.lineTo(w * 0.76, h * 0.76)
            c.moveTo(w * 0.76, h * 0.24); c.lineTo(w * 0.24, h * 0.76)
        } else if (name === "grid") {
            var q = [[0.16, 0.16], [0.56, 0.16], [0.16, 0.56], [0.56, 0.56]]
            for (var g = 0; g < 4; ++g) {
                c.moveTo(w * q[g][0], h * q[g][1]); c.lineTo(w * (q[g][0] + 0.28), h * q[g][1])
                c.lineTo(w * (q[g][0] + 0.28), h * (q[g][1] + 0.28)); c.lineTo(w * q[g][0], h * (q[g][1] + 0.28)); c.closePath()
            }
        } else if (name === "stack") {
            // Series: cards one behind the other.
            c.moveTo(w * 0.14, h * 0.36); c.lineTo(w * 0.86, h * 0.36); c.lineTo(w * 0.86, h * 0.84)
            c.lineTo(w * 0.14, h * 0.84); c.closePath()
            c.moveTo(w * 0.22, h * 0.25); c.lineTo(w * 0.78, h * 0.25)
            c.moveTo(w * 0.3, h * 0.14); c.lineTo(w * 0.7, h * 0.14)
        } else if (name === "tv") {
            c.moveTo(w * 0.1, h * 0.22); c.lineTo(w * 0.9, h * 0.22); c.lineTo(w * 0.9, h * 0.72)
            c.lineTo(w * 0.1, h * 0.72); c.closePath()
            c.moveTo(w * 0.34, h * 0.86); c.lineTo(w * 0.66, h * 0.86)
        } else if (name === "picture") {
            // The four corners of a screen, and the picture in it.
            var k = [[0.1, 0.2, 1, 1], [0.9, 0.2, -1, 1], [0.1, 0.8, 1, -1], [0.9, 0.8, -1, -1]]
            for (var e = 0; e < 4; ++e) {
                c.moveTo(w * k[e][0], h * (k[e][1] + 0.16 * k[e][3])); c.lineTo(w * k[e][0], h * k[e][1])
                c.lineTo(w * (k[e][0] + 0.2 * k[e][2]), h * k[e][1])
            }
            c.rect(w * 0.3, h * 0.38, w * 0.4, h * 0.24)
        } else if (name === "phone") {
            c.moveTo(w * 0.3, h * 0.1); c.lineTo(w * 0.7, h * 0.1); c.lineTo(w * 0.7, h * 0.9)
            c.lineTo(w * 0.3, h * 0.9); c.closePath()
            c.moveTo(w * 0.45, h * 0.77); c.lineTo(w * 0.55, h * 0.77)
        } else if (name === "game") {
            c.moveTo(w * 0.3, h * 0.3); c.lineTo(w * 0.7, h * 0.3)
            c.bezierCurveTo(w * 0.95, h * 0.3, w * 0.98, h * 0.78, w * 0.82, h * 0.78)
            c.bezierCurveTo(w * 0.72, h * 0.78, w * 0.68, h * 0.62, w * 0.6, h * 0.62)
            c.lineTo(w * 0.4, h * 0.62)
            c.bezierCurveTo(w * 0.32, h * 0.62, w * 0.28, h * 0.78, w * 0.18, h * 0.78)
            c.bezierCurveTo(w * 0.02, h * 0.78, w * 0.05, h * 0.3, w * 0.3, h * 0.3)
            c.moveTo(w * 0.3, h * 0.4); c.lineTo(w * 0.3, h * 0.54)
            c.moveTo(w * 0.23, h * 0.47); c.lineTo(w * 0.37, h * 0.47)
        } else if (name === "bookmark") {
            c.moveTo(w * 0.26, h * 0.12); c.lineTo(w * 0.74, h * 0.12); c.lineTo(w * 0.74, h * 0.88)
            c.lineTo(w * 0.5, h * 0.68); c.lineTo(w * 0.26, h * 0.88); c.closePath()
        } else if (name === "user") {
            c.arc(w * 0.5, h * 0.34, w * 0.17, 0, Math.PI * 2)
            c.moveTo(w * 0.16, h * 0.88)
            c.bezierCurveTo(w * 0.18, h * 0.6, w * 0.82, h * 0.6, w * 0.84, h * 0.88)
        } else if (name === "chat") {
            // A speech bubble.
            c.moveTo(w * 0.2, h * 0.18); c.lineTo(w * 0.8, h * 0.18)
            c.quadraticCurveTo(w * 0.9, h * 0.18, w * 0.9, h * 0.28)
            c.lineTo(w * 0.9, h * 0.6); c.quadraticCurveTo(w * 0.9, h * 0.7, w * 0.8, h * 0.7)
            c.lineTo(w * 0.44, h * 0.7); c.lineTo(w * 0.24, h * 0.86); c.lineTo(w * 0.26, h * 0.7)
            c.lineTo(w * 0.2, h * 0.7); c.quadraticCurveTo(w * 0.1, h * 0.7, w * 0.1, h * 0.6)
            c.lineTo(w * 0.1, h * 0.28); c.quadraticCurveTo(w * 0.1, h * 0.18, w * 0.2, h * 0.18)
        } else if (name === "users") {
            // Two people.
            c.arc(w * 0.38, h * 0.36, w * 0.14, 0, Math.PI * 2)
            c.moveTo(w * 0.1, h * 0.84)
            c.bezierCurveTo(w * 0.12, h * 0.6, w * 0.64, h * 0.6, w * 0.66, h * 0.84)
            c.moveTo(w * 0.74, h * 0.3)
            c.arc(w * 0.66, h * 0.3, w * 0.11, 0, Math.PI * 2)
            c.moveTo(w * 0.7, h * 0.54)
            c.bezierCurveTo(w * 0.82, h * 0.56, w * 0.9, h * 0.64, w * 0.9, h * 0.78)
        } else if (name === "qr") {
            // Three corner squares and a few dots.
            c.rect(w * 0.14, h * 0.14, w * 0.26, h * 0.26)
            c.rect(w * 0.6, h * 0.14, w * 0.26, h * 0.26)
            c.rect(w * 0.14, h * 0.6, w * 0.26, h * 0.26)
            c.moveTo(w * 0.62, h * 0.62); c.lineTo(w * 0.62, h * 0.64)
            c.moveTo(w * 0.84, h * 0.62); c.lineTo(w * 0.84, h * 0.64)
            c.moveTo(w * 0.73, h * 0.73); c.lineTo(w * 0.73, h * 0.75)
            c.moveTo(w * 0.62, h * 0.84); c.lineTo(w * 0.62, h * 0.86)
            c.moveTo(w * 0.84, h * 0.84); c.lineTo(w * 0.84, h * 0.86)
        } else if (name === "send") {
            // A paper plane.
            c.moveTo(w * 0.12, h * 0.46); c.lineTo(w * 0.88, h * 0.14); c.lineTo(w * 0.6, h * 0.88)
            c.lineTo(w * 0.46, h * 0.56); c.closePath()
            c.moveTo(w * 0.46, h * 0.56); c.lineTo(w * 0.88, h * 0.14)
        } else if (name === "play") {
            c.moveTo(w * 0.3, h * 0.18); c.lineTo(w * 0.82, h * 0.5); c.lineTo(w * 0.3, h * 0.82); c.closePath()
        }
        if (name === "play" || filled) c.fill()
        else c.stroke()
    }
}
