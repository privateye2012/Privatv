import QtQuick

// A small outline icon, drawn (phones may not have the symbol fonts the
// box has): home, search, heart, plus, gear, back, play.
Canvas {
    id: ic
    property string name: "home"
    property color color: "white"
    property real line: Math.max(1.5, width / 13)
    width: 24; height: 24
    onColorChanged: requestPaint()
    onNameChanged: requestPaint()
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
        } else if (name === "play") {
            c.moveTo(w * 0.3, h * 0.18); c.lineTo(w * 0.82, h * 0.5); c.lineTo(w * 0.3, h * 0.82); c.closePath()
        }
        if (name === "play") c.fill()
        else c.stroke()
    }
}
