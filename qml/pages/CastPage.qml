import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

// The remote of a film that is on a TV (TvSender does the sending): where it
// is, pause, jumps, subtitles, the next episode, and back to this screen.
FocusScope {
    id: page
    objectName: "castPage"
    readonly property var tv: Theme.nav.tv
    property string sheet: ""            // "subs" or "sources", over the page
    property real dragged: -1            // the finger on the bar: 0…1

    // It ended (or was stopped on the TV): nothing more to do here.
    Connections {
        target: page.tv
        function onActiveChanged() { if (!page.tv.active) Theme.nav.leaveCast() }
    }
    StackView.onActivated: if (!tv.active) Theme.nav.leaveCast()
    property real shown: 0
    Timer {
        interval: 500; repeat: true; triggeredOnStart: true
        running: page.visible && page.tv.active
        onTriggered: page.shown = page.tv.at()
    }
    function fmt(t) {
        t = Math.max(0, Math.floor(t || 0))
        var h = Math.floor(t / 3600), m = Math.floor(t / 60) % 60, s = t % 60
        return (h > 0 ? h + ":" + (m < 10 ? "0" : "") : "") + m + ":" + (s < 10 ? "0" : "") + s
    }
    readonly property var names: ({ por: "Português (PT)", pt: "Português (PT)", pob: "Português (BR)", pb: "Português (BR)", eng: "English", spa: "Español", fre: "Français" })
    function subName(s, i) { return (names[s.lang] || s.lang || "?") + " · " + (i + 1) }

    Rectangle { anchors.fill: parent; color: Theme.bg }
    Image {
        id: back
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: parent.height * 0.6
        source: Theme.seen(page, Theme.backdropOf(page.tv.meta))
        sourceSize.width: Math.min(1280, page.width * 1.5)
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        opacity: status === Image.Ready ? 0.35 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.slow } }
    }
    Rectangle {
        anchors.fill: back
        gradient: Gradient {
            GradientStop { position: 0; color: "#800c0d13" }
            GradientStop { position: 1; color: Theme.bg }
        }
    }

    // Upright: one above the other. Sideways (a tablet): side by side.
    readonly property bool wide: width > height
    Image {
        id: poster
        visible: status === Image.Ready && height > Theme.px(120)
        source: Theme.seen(page, page.tv.meta.poster || "")
        asynchronous: true
        fillMode: Image.PreserveAspectFit
        sourceSize.height: Math.min(900, page.height)
        x: page.wide ? Theme.px(90) : (parent.width - width) / 2
        y: page.wide ? (parent.height - height) / 2 : Theme.px(40)
        height: page.wide ? parent.height * 0.7 : Math.max(0, parent.height - controls.height - Theme.px(110))
        width: Math.min(height * 2 / 3, page.width * (page.wide ? 0.3 : 0.62))
    }

    Column {
        id: controls
        width: page.wide ? Math.min(page.width - poster.x - poster.width - Theme.px(180), Theme.px(1000)) : page.width - Theme.px(72)
        x: page.wide ? poster.x + poster.width + Theme.px(90) : Theme.px(36)
        y: page.wide ? (page.height - height) / 2 : page.height - height - Theme.px(36)
        spacing: Theme.px(16)

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.px(12)
            LineIcon { width: Theme.px(34); height: width; name: "tv"; color: Theme.accent2; anchors.verticalCenter: parent.verticalCenter }
            Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, controls.width - Theme.px(60))
                text: page.tv.targetName
                color: Theme.accent2; font.pixelSize: Theme.fontNormal
                elide: Text.ElideRight
            }
        }
        Text {
            textFormat: Text.PlainText
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: page.tv.meta.name || ""
            color: Theme.text
            font.pixelSize: Theme.fontLarge * 1.15; font.bold: true
            wrapMode: Text.WordWrap; maximumLineCount: 2; elide: Text.ElideRight
        }
        Text {
            textFormat: Text.PlainText
            visible: text !== ""
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: page.tv.episode
            color: Theme.dim; font.pixelSize: Theme.fontNormal
            elide: Text.ElideRight
        }
        // What is happening, while it is not playing yet; then, that the
        // phone may be put away.
        Text {
            textFormat: Text.PlainText
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: page.tv.phase === "sources" ? I18n.s.tvFinding
                : page.tv.needsOk ? I18n.s.tvPressOk
                : page.tv.phase === "loading" ? (page.tv.notice ? page.tv.notice : I18n.s.tvOpening) + (page.tv.current && !page.tv.notice && page.tv.current.q.res ? "  ·  " + page.tv.current.q.res : "")
                                                + (page.tv.web || !page.tv.sentAt ? "" : "\n" + I18n.s.tvAllow)
                : page.tv.phase === "error" ? page.tv.error : page.tv.wanted ? I18n.s.tvSwapping : page.tv.notice || I18n.s.tvKeep
            color: page.tv.phase === "error" ? Theme.danger : page.tv.busy || page.tv.wanted || page.tv.notice ? Theme.text : Theme.dim
            font.pixelSize: Theme.fontSmall
            wrapMode: Text.WordWrap
            SequentialAnimation on opacity {
                running: page.visible && (page.tv.busy || !!page.tv.wanted) && Theme.animate
                loops: Animation.Infinite
                alwaysRunToEnd: true
                NumberAnimation { to: 0.35; duration: 700 }
                NumberAnimation { to: 1; duration: 700 }
            }
        }

        // What the TV was given: with a photo of this, a problem is easy to
        // find. When it opened none, the way that does not depend on it.
        Text {
            textFormat: Text.PlainText
            visible: text !== ""
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: page.tv.phase === "error" ? (page.tv.web || !page.tv.candidates.length ? "" : I18n.s.tvTryBrowser.replace("%1", Remote.tvAddress)) : page.tv.detail
            color: page.tv.phase === "error" ? Theme.text : Theme.dim
            font.pixelSize: Theme.fontSmall
            wrapMode: Text.WordWrap
        }

        // Where the film is. (Its ends are kept away from the screen's edge,
        // where a slide is Android's own "back".)
        Item {
            width: parent.width
            height: Theme.px(100)
            opacity: page.tv.started ? 1 : 0.35
            readonly property real frac: page.dragged >= 0 ? page.dragged : page.tv.duration > 0 ? Math.min(1, page.shown / page.tv.duration) : 0
            Rectangle {
                id: bar
                x: Theme.phone ? Theme.px(56) : 0; y: Theme.px(34)
                width: parent.width - 2 * x; height: Theme.px(8); radius: height / 2
                color: "#40ffffff"
                Rectangle { width: bar.width * bar.parent.frac; height: parent.height; radius: height / 2; color: Theme.accent }
                Rectangle {
                    x: bar.width * bar.parent.frac - width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.px(page.dragged >= 0 ? 40 : 28); height: width; radius: width / 2
                    color: "white"
                }
            }
            Text {
                textFormat: Text.PlainText
                anchors { left: bar.left; bottom: parent.bottom }
                text: page.fmt(page.dragged >= 0 ? page.dragged * page.tv.duration : page.shown)
                color: Theme.text; font.pixelSize: Theme.fontSmall
            }
            Text {
                textFormat: Text.PlainText
                anchors { right: bar.right; bottom: parent.bottom }
                text: page.tv.duration > 0 ? page.fmt(page.tv.duration) : ""
                color: Theme.dim; font.pixelSize: Theme.fontSmall
            }
            MouseArea {
                anchors.fill: parent
                preventStealing: true
                enabled: page.tv.started && page.tv.duration > 0
                function to(x) { page.dragged = Math.max(0, Math.min(1, (x - bar.x) / bar.width)) }
                onPressed: (m) => to(m.x)
                onPositionChanged: (m) => to(m.x)
                onReleased: { page.tv.seek(page.dragged * page.tv.duration); page.shown = page.tv.at(); page.dragged = -1 }
                onCanceled: page.dragged = -1
            }
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.px(56)
            Jump { label: "−10"; onClicked: page.jump(-10) }
            Rectangle {
                id: pp
                width: Theme.px(116); height: width; radius: width / 2
                color: Theme.accent
                focus: true
                border.width: activeFocus && !System.touchScreen ? Theme.px(4) : 0; border.color: "white"
                opacity: page.tv.started ? 1 : 0.35
                scale: ppTap.pressed ? 0.94 : 1
                Behavior on scale { NumberAnimation { duration: Theme.fast } }
                Row {
                    visible: page.tv.phase !== "paused"
                    anchors.centerIn: parent
                    spacing: Theme.px(13)
                    Rectangle { width: Theme.px(13); height: Theme.px(44); radius: Theme.px(3); color: "white" }
                    Rectangle { width: Theme.px(13); height: Theme.px(44); radius: Theme.px(3); color: "white" }
                }
                LineIcon { visible: page.tv.phase === "paused"; anchors.centerIn: parent; width: Theme.px(60); height: width; name: "play"; color: "white" }
                MouseArea { id: ppTap; anchors.fill: parent; onClicked: page.tv.toggle() }
                Keys.onReturnPressed: page.tv.toggle()
                Keys.onEnterPressed: page.tv.toggle()
                Keys.onSpacePressed: page.tv.toggle()
                Keys.onLeftPressed: page.jump(-10)
                Keys.onRightPressed: page.jump(10)
            }
            Jump { label: "+10"; onClicked: page.jump(10) }
        }

        Row {
            id: acts
            anchors.horizontalCenter: parent.horizontalCenter
            topPadding: Theme.px(10)
            readonly property int cell: controls.width / Math.max(4, visibleChildren.length)
            Act { symbol: "subs"; caption: I18n.s.subtitles; enabled: page.tv.active; onClicked: page.sheet = "subs" }
            Act { visible: !!page.tv.nextEpisode; symbol: "chevron"; caption: I18n.s.tvNext; onClicked: page.tv.goNext() }
            Act { visible: page.tv.candidates.length > 1; symbol: "grid"; caption: I18n.s.streams; onClicked: page.sheet = "sources" }
            Act { visible: page.tv.heldBack; symbol: "check"; caption: I18n.s.torrentsYes; onClicked: page.tv.askTorrents() }
            Act { symbol: "phone"; caption: I18n.s.tvHere; onClicked: Theme.nav.castToHere() }
            Act { symbol: "close"; caption: I18n.s.tvStop; onClicked: page.tv.finish(true) }
        }
    }
    function jump(by) { tv.seek(tv.at() + by); shown = tv.at() }

    // The subtitles or the sources, over the page.
    function sourceName(s) {
        return [s.q.res || "?", s.q.rip, s.q.size, s.q.seeds ? "👤 " + s.q.seeds : ""].filter(function(x) { return x }).join("  ·  ")
    }
    function sourceMore(s) { return (s.addonName ? s.addonName + "  ·  " : "") + (s.title || s.name || "").split("\n")[0] }
    Item {
        anchors.fill: parent
        visible: page.sheet !== ""
        Rectangle { anchors.fill: parent; color: "#000000"; opacity: 0.7 }
        MouseArea { anchors.fill: parent; onClicked: page.sheet = "" }
        Rectangle {
            anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
            width: Math.min(parent.width, Theme.px(1000))
            height: Math.min(parent.height * 0.8, sheet.height + Theme.px(60))
            radius: Theme.px(26)
            color: Theme.panel
            MouseArea { anchors.fill: parent }
            Column {
                id: sheet
                x: Theme.px(30); y: Theme.px(26)
                width: parent.width - Theme.px(60)
                spacing: Theme.px(14)
                Text { textFormat: Text.PlainText; text: page.sheet === "sources" ? I18n.s.streams : I18n.s.subtitles; color: Theme.text; font.pixelSize: Theme.fontLarge; font.bold: true }
                Text {
                    textFormat: Text.PlainText
                    visible: page.sheet === "sources"
                    width: parent.width
                    text: I18n.s.tvSourcesHint
                    color: Theme.dim; font.pixelSize: Theme.fontSmall
                    wrapMode: Text.WordWrap
                }
                Row {
                    visible: page.sheet === "subs" && page.tv.subIndex >= 0
                    spacing: Theme.px(20)
                    TvButton { text: "−0,5 s"; onClicked: page.tv.nudgeSub(-0.5) }
                    Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.px(150); horizontalAlignment: Text.AlignHCenter
                        text: (page.tv.subDelay > 0 ? "+" : "") + page.tv.subDelay.toFixed(1).replace(".", ",") + " s"
                        color: Theme.accent2; font.pixelSize: Theme.fontNormal; font.bold: true
                    }
                    TvButton { text: "+0,5 s"; onClicked: page.tv.nudgeSub(0.5) }
                }
                // A TV's own player may have the subtitles and not show them.
                Column {
                    id: subHelp
                    visible: page.sheet === "subs" && !page.tv.web && page.tv.subs.length > 0
                    width: parent.width
                    spacing: Theme.px(12)
                    Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        text: I18n.s.tvSubsHelp.replace("%1", Remote.tvAddress)
                        color: Theme.dim; font.pixelSize: Theme.fontSmall
                        wrapMode: Text.WordWrap
                    }
                    TvButton { visible: page.tv.started; text: I18n.s.tvOtherWay; onClicked: { page.tv.otherWay(); page.sheet = "" } }
                }
                ListView {
                    id: sourceList
                    visible: page.sheet === "sources"
                    width: parent.width
                    height: visible ? Math.min(contentHeight, page.height * 0.5) : 0
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: visible ? page.tv.candidates : []
                    delegate: Item {
                        id: src
                        required property var modelData
                        readonly property bool on: !!page.tv.current && page.tv.current.url === modelData.url
                        readonly property bool refused: !!page.tv.refusals[modelData.key || modelData.url]
                        width: sourceList.width; height: Theme.px(118)
                        LineIcon { visible: src.on; anchors.verticalCenter: parent.verticalCenter; width: Theme.px(32); height: width; name: "check"; color: Theme.accent2 }
                        Column {
                            anchors { left: parent.left; leftMargin: Theme.px(50); right: parent.right; verticalCenter: parent.verticalCenter }
                            spacing: Theme.px(4)
                            Text {
                                textFormat: Text.PlainText
                                width: parent.width
                                text: page.sourceName(src.modelData)
                                color: src.refused ? Theme.danger : src.on ? Theme.text : Theme.dim
                                font.pixelSize: Theme.fontNormal; font.bold: true
                                elide: Text.ElideRight
                            }
                            Text {
                                textFormat: Text.PlainText
                                width: parent.width
                                text: (src.refused ? I18n.s.tvNotHere + "  ·  " : "") + page.sourceMore(src.modelData)
                                color: Theme.dim; font.pixelSize: Theme.fontSmall
                                elide: Text.ElideRight
                            }
                        }
                        MouseArea { anchors.fill: parent; onClicked: { page.tv.change(src.modelData); page.sheet = "" } }
                    }
                }
                ListView {
                    id: subList
                    visible: page.sheet === "subs"
                    width: parent.width
                    height: visible ? Math.min(contentHeight, Math.max(Theme.px(164), page.height * 0.5 - (subHelp.visible ? subHelp.height * 0.7 : 0))) : 0
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: [I18n.s.off].concat(page.tv.subs.map(page.subName))
                    delegate: Item {
                        id: opt
                        required property var modelData
                        required property int index
                        readonly property bool on: page.tv.subIndex === index - 1
                        width: subList.width; height: Theme.px(82)
                        LineIcon { visible: opt.on; anchors.verticalCenter: parent.verticalCenter; width: Theme.px(32); height: width; name: "check"; color: Theme.accent2 }
                        Text {
                            textFormat: Text.PlainText
                            anchors { left: parent.left; leftMargin: Theme.px(50); right: parent.right; verticalCenter: parent.verticalCenter }
                            text: opt.modelData
                            color: opt.on ? Theme.text : Theme.dim
                            font.pixelSize: Theme.fontNormal; font.bold: opt.on
                            elide: Text.ElideRight
                        }
                        MouseArea { anchors.fill: parent; onClicked: { page.tv.pickSub(opt.index - 1); page.sheet = "" } }
                    }
                }
            }
        }
    }
    Keys.onEscapePressed: (e) => { if (page.sheet) page.sheet = ""; else e.accepted = false }
    Keys.onBackPressed: (e) => { if (page.sheet) page.sheet = ""; else e.accepted = false }

    component Jump: Item {
        id: jmp
        property string label: ""
        signal clicked()
        width: Theme.px(110); height: Theme.px(116)
        opacity: page.tv.started ? 1 : 0.35
        Text {
            textFormat: Text.PlainText
            anchors.centerIn: parent
            text: jmp.label
            color: jmpTap.pressed ? Theme.accent2 : Theme.text
            font.pixelSize: Theme.fontLarge; font.bold: true
        }
        MouseArea { id: jmpTap; anchors.fill: parent; onClicked: jmp.clicked() }
    }
    component Act: Item {
        id: act
        property string symbol: ""
        property string caption: ""
        signal clicked()
        width: acts.cell
        height: actIcon.height + actText.height + Theme.px(26)
        LineIcon {
            id: actIcon
            anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: Theme.px(8) }
            width: Theme.px(44); height: width
            name: act.symbol
            color: actTap.pressed ? Theme.accent2 : Theme.text
        }
        Text {
            textFormat: Text.PlainText
            id: actText
            anchors { top: actIcon.bottom; topMargin: Theme.px(8); horizontalCenter: parent.horizontalCenter }
            width: parent.width - Theme.px(8)
            horizontalAlignment: Text.AlignHCenter
            text: act.caption
            color: Theme.dim; font.pixelSize: Theme.fontSmall
            fontSizeMode: Text.HorizontalFit; minimumPixelSize: 9
            elide: Text.ElideRight
        }
        MouseArea { id: actTap; anchors.fill: parent; onClicked: act.clicked() }
    }
}
