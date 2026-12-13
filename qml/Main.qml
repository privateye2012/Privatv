import QtQuick
import QtQuick.Controls.Basic
import PrivaTV
import PrivaTV.Core

ApplicationWindow {
    id: win
    width: 1280
    height: 720
    visible: true
    visibility: startWindowed ? Window.Windowed : Window.FullScreen
    title: "JIMMY"
    color: Theme.bg

    property string section: "home"
    readonly property bool playing: stack.currentItem !== null && stack.currentItem.isPlayer === true

    Binding {
        target: Theme
        property: "u"
        value: Math.min(win.width / 1920, win.height / 1080) * (Settings.values.uiScale || 1)
    }
    Component.onCompleted: Theme.nav = win
    // Menu sounds stay quiet while a film or channel is on.
    Binding { target: NavSound; property: "suppressed"; value: win.playing }
    // While a film is on, background network work waits (Playback.active).
    Binding { target: Playback; property: "active"; value: win.playing }

    // ------------------------------------------------------------ navigation

    function pageFor(s) {
        switch (s) {
        case "movies": return moviesPage
        case "series": return seriesPage
        case "tv": return tvPage
        case "search": return searchPage
        case "addons": return addonsPage
        case "profile": return profilePage
        case "settings": return settingsPage
        default: return homePage
        }
    }
    function selectSection(s, giveFocus) {
        section = s
        stack.clear(StackView.Immediate)
        stack.push(pageFor(s), {}, StackView.Immediate)
        if (giveFocus) focusContent()
    }
    function focusContent() {
        if (stack.currentItem) stack.currentItem.forceActiveFocus()
    }
    function focusSidebar() {
        if (!playing) sidebar.forceActiveFocus()
    }
    function openItem(item) {
        stack.push(detailPage, { preview: item })
    }
    function openStreams(meta, videoId, videoTitle) {
        stack.push(streamsPage, { meta: meta, videoId: videoId, videoTitle: videoTitle })
    }
    function openDevices(kind) {
        stack.push(devicesPage, { kind: kind })
    }
    // A film or episode straight away: the player finds the best source
    // (and the next one if it does not start).
    function autoPlay(meta, videoId, videoTitle) {
        stack.push(playerPage, { auto: true, meta: meta, videoId: videoId, videoTitle: videoTitle,
                                 title: meta.name || "", subtitle: videoTitle && videoTitle !== meta.name ? videoTitle : "" })
    }
    function play(params) {
        stack.push(playerPage, params)
    }
    // Give the focus back after a dialog; if the item it came from is gone
    // (the page rebuilt itself), to the page itself.
    function restoreFocus(item) {
        if (item && item.visible && item.parent) item.forceActiveFocus()
        if (!item || !item.activeFocus) toPage()
        // The page may still rebuild itself (and drop that item) right after.
        Qt.callLater(function() { if (!win.activeFocusItem || !win.activeFocusItem.visible) toPage() })
    }
    function toPage() { if (stack.currentItem) stack.currentItem.forceActiveFocus() }

    function goBack() {
        if (sidebar.activeFocus) {
            if (section !== "home") selectSection("home", false)
            sidebar.forceActiveFocus()
        } else if (stack.depth > 1) {
            stack.pop()
        } else {
            focusSidebar()
        }
    }
    function toast(message) { toastBox.show(message) }

    // ------------------------------------------------------------ layout

    FocusScope {
        id: root
        anchors.fill: parent
        focus: true

        StackView {
            id: stack
            anchors.fill: parent
            anchors.leftMargin: win.playing ? 0 : Theme.px(100)
            focus: true
            initialItem: homePage

            pushEnter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.normal } }
            pushExit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: Theme.normal } }
            popEnter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.normal } }
            popExit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: Theme.normal } }
            replaceEnter: pushEnter
            replaceExit: pushExit

            onCurrentItemChanged: if (currentItem && !sidebar.activeFocus) currentItem.forceActiveFocus()

            // Left that no page used opens the menu.
            Keys.onLeftPressed: win.focusSidebar()
        }

        SideBar {
            id: sidebar
            anchors { top: parent.top; bottom: parent.bottom; left: parent.left }
            visible: !win.playing
            current: win.section
            z: 10
            onSelected: (s) => win.selectSection(s, true)
            Keys.onRightPressed: win.focusContent()
        }

        Keys.onEscapePressed: win.goBack()
        Keys.onBackPressed: win.goBack()
        Keys.onPressed: (event) => {
            const typing = win.activeFocusItem && win.activeFocusItem.hasOwnProperty("cursorPosition")
            if (event.key === Qt.Key_Backspace && !typing) {
                win.goBack(); event.accepted = true
            } else if (event.key === Qt.Key_HomePage) {
                win.selectSection("home", true); event.accepted = true
            } else if (event.key === Qt.Key_Search) {
                win.selectSection("search", true); event.accepted = true
            } else if (event.key === Qt.Key_F11) {
                win.visibility = win.visibility === Window.FullScreen ? Window.Windowed : Window.FullScreen
                event.accepted = true
            }
        }
    }

    Toast { id: toastBox }

    // ------------------------------------------------------------ screensaver
    // A few minutes in the menus with no key: a dark, slowly moving picture
    // of what you watch, with the clock (protects the TV's screen). Any key
    // brings back the menu exactly where it was, and does nothing else.
    property Item saverFrom: null
    Timer {
        interval: 20000; repeat: true
        running: !win.playing && !saver.visible && (Settings.values.screensaver === undefined ? 5 : Settings.values.screensaver) > 0
        onTriggered: if (Playback.idleSeconds() >= (Settings.values.screensaver === undefined ? 5 : Settings.values.screensaver) * 60) {
            win.saverFrom = win.activeFocusItem
            saver.pictures = Library.continueWatching.concat(Library.favorites).map(function(x) { return x.background || "" })
                                    .filter(function(u, i, a) { return u && a.indexOf(u) === i }).slice(0, 12)
            saver.visible = true
            saver.forceActiveFocus()
        }
    }
    Rectangle {
        id: saver
        anchors.fill: parent
        visible: false
        z: 100
        color: "black"
        property var pictures: []
        property int index: 0
        function close() { visible = false; win.restoreFocus(win.saverFrom) }
        Keys.onPressed: (event) => { event.accepted = true; saver.close() }
        Connections { target: Playback; function onActiveChanged() { if (Playback.active) saver.visible = false } }
        Image {
            id: saverPic
            anchors.centerIn: parent
            width: parent.width * 1.12; height: parent.height * 1.12
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: 960
            source: saver.visible && saver.pictures.length ? saver.pictures[saver.index % saver.pictures.length] : ""
            opacity: status === Image.Ready ? 0.45 : 0
            Behavior on opacity { NumberAnimation { duration: 2500 } }
            // A slow drift, so nothing stays in one place on the screen.
            NumberAnimation on anchors.horizontalCenterOffset { running: saver.visible; from: -40; to: 40; duration: 30000; loops: Animation.Infinite; easing.type: Easing.InOutSine }
        }
        Timer {
            interval: 30000; repeat: true; running: saver.visible && saver.pictures.length > 1
            onTriggered: saver.index++
        }
        Column {
            id: saverClock
            x: Theme.px(90); y: parent.height - height - Theme.px(90)
            spacing: Theme.px(4)
            Text { id: saverTime; color: "white"; font.pixelSize: Theme.px(110); font.weight: Font.Light }
            Text { id: saverDate; color: "#c0c0cc"; font.pixelSize: Theme.fontLarge }
            Timer {
                interval: 10000; repeat: true; triggeredOnStart: true; running: saver.visible
                onTriggered: {
                    var d = new Date()
                    saverTime.text = Qt.formatTime(d, "hh:mm")
                    saverDate.text = d.toLocaleDateString(Qt.locale(Settings.values.language || "pt-PT"), "dddd, d MMMM")
                    // Moves a little every minute too.
                    saverClock.x = Theme.px(90) + (d.getMinutes() % 5) * Theme.px(30)
                }
            }
        }
        Text {
            anchors { right: parent.right; bottom: parent.bottom; margins: Theme.px(60) }
            text: "JIMMY"; color: "#55ffffff"; font.pixelSize: Theme.fontNormal; font.bold: true; font.letterSpacing: Theme.px(4)
        }
    }

    // ------------------------------------------------------------ account

    AccountDialog { id: accountDialog }
    function showAccount() { accountDialog.open(false) }
    // First start: sign in, create an account or carry on as a guest.
    Timer {
        interval: 600; running: true
        onTriggered: if (Accounts.welcome && Accounts.loginAvailable) accountDialog.open(true)
    }
    Connections {
        target: Accounts
        // Signed in from the phone while the screen was open.
        function closeIfSignedIn() {
            if (Accounts.current.signedIn && accountDialog.visible && !Accounts.busy) accountDialog.close()
        }
        function onCurrentChanged() { closeIfSignedIn() }
        function onBusyChanged() { closeIfSignedIn() }
    }

    // ------------------------------------------------------------ updates

    UpdateDialog { id: updateDialog }
    property bool updatePending: false
    function showUpdate() {
        if (win.playing) updatePending = true   // never on top of a film
        else updateDialog.open()
    }
    onPlayingChanged: {
        if (!playing && updatePending) { updatePending = false; updateDialog.open() }
        if (!playing && Share.offerPending) offerDialog.open()
    }

    // Another JIMMY shares its add-ons with this one: ask (after the film).
    OfferDialog { id: offerDialog }
    Connections {
        target: Share
        function onOfferChanged() { if (Share.offerPending && !win.playing) offerDialog.open() }
        function onInstalled(count) { win.toast(count > 0 ? I18n.s.offerDone.arg(count) : I18n.s.offerDoneAll) }
    }
    Connections {
        target: Updater
        function onOffer() { if (Updater.canUpdate) win.showUpdate() }
        function onFinished() { win.toast(I18n.s.updateDone) }
        function onChanged() {
            // A failure while the popup was hidden: say so.
            if (Updater.state === "failed" && !updateDialog.visible) win.showUpdate()
        }
    }

    Connections {
        target: System
        function onMessage(key, detail, ok) {
            win.toast((ok ? "" : "⚠ ") + (I18n.s[key] || key) + (detail ? " " + detail : ""))
        }
    }

    Connections {
        target: Remote
        function onConnected() { win.toast("📱 " + I18n.s.remote) }
        // Sent from the phone: play here (replacing a video already playing).
        function onPlayRequested(params) {
            var cur = stack.currentItem
            if (cur && cur.hasOwnProperty("isTrailer"))
                stack.replace(playerPage, params)
            else
                win.play(params)
        }
    }

    // ------------------------------------------------------------ pages

    Component { id: homePage; HomePage { filterType: "" } }
    Component { id: moviesPage; HomePage { filterType: "movie" } }
    Component { id: seriesPage; HomePage { filterType: "series" } }
    Component { id: tvPage; TvPage {} }
    Component { id: searchPage; SearchPage {} }
    Component { id: addonsPage; AddonsPage {} }
    Component { id: profilePage; ProfilePage {} }
    Component { id: settingsPage; SettingsPage {} }
    Component { id: devicesPage; DevicesPage {} }
    Component { id: detailPage; DetailPage {} }
    Component { id: streamsPage; StreamsPage {} }
    Component { id: playerPage; PlayerPage {} }
}
