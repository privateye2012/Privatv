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
    // Android TV: a film is on a layer under the app's (MpvObject), seen
    // through the player's page; for that the app's layer goes on top.
    flags: Qt.Window | (System.filmLayer ? Qt.WindowStaysOnTopHint : 0)
    color: stack.currentItem && stack.currentItem.seeThrough === true ? "transparent" : Theme.bg

    property string section: "home"
    // Always opens on the home page (and "back" ends there).
    readonly property string startSection: "home"
    property var calendarCache: null
    readonly property bool playing: stack.currentItem !== null && stack.currentItem.isPlayer === true
    // The whole screen: a film, or a game of the arcade.
    readonly property bool fullScreen: playing || (stack.currentItem !== null && stack.currentItem.fullScreen === true)

    // A phone held upright gets its own layout; turned sideways (or a TV)
    // the TV one. Upright, the screen is laid out 720 units wide (smaller than at first:
    // 650 made everything too big on phones); a tablet or an open folding
    // phone fits more in, instead of everything larger.
    Binding { target: Theme; property: "phone"; value: win.height > win.width }
    Binding {
        target: Theme
        property: "u"
        value: (Theme.phone ? win.width / (720 + Math.max(0, win.width - 450) * 0.8) : Math.min(win.width / 1920, win.height / 1080)) * (Settings.values.uiScale || 1)
    }
    Component.onCompleted: Theme.nav = win
    // Menu sounds stay quiet while a film or channel is on.
    Binding { target: NavSound; property: "suppressed"; value: win.fullScreen }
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
        case "arcade": return arcadePage
        case "calendar": return calendarPage
        case "friends": return friendsPage
        default: return homePage
        }
    }
    // Screenshot tool (PRIVATV_SHOTS, see main.cpp): one step.
    //   section:NAME · open:TYPE:ID · call:FUNCTION[:ARG...] ·
    //   set:PROPERTY:VALUE (on the page shown)
    function devStep(step) {
        var p = String(step).split(":")
        if (p[0] === "section") selectSection(p[1], true)
        else if (p[0] === "open") openItem({ type: p[1], id: p.slice(2).join(":") })
        else if (p[0] === "call" && stack.currentItem && typeof stack.currentItem[p[1]] === "function")
            stack.currentItem[p[1]].apply(stack.currentItem, p.slice(2))
        else if (p[0] === "catalog") openCatalog({ kind: "preset", items: Library.favorites }, I18n.s.favorites)
        else if (p[0] === "win") win[p[1]].apply(win, p.slice(2))
        else if (p[0] === "dialog") ({ account: accountDialog, update: updateDialog, offer: offerDialog })[p[1]].open(false)
        else if (p[0] === "set" && stack.currentItem) stack.currentItem[p[1]] = p[2]
    }
    function selectSection(s, giveFocus, props) {
        section = s
        stack.clear(StackView.Immediate)
        stack.push(pageFor(s), props || {}, StackView.Immediate)
        if (giveFocus) focusContent()
    }
    function focusContent() {
        if (stack.currentItem) stack.currentItem.forceActiveFocus()
    }
    function focusSidebar() {
        if (!fullScreen) sidebar.forceActiveFocus()
    }
    function openItem(item) {
        if (item && item.live) { playChannel(item); return }
        stack.push(detailPage, { preview: item })
    }
    // Live TV: a channel of the user's list, among its group's (to zap).
    function channelsOf(group) {
        if (group !== "\u2605") return Iptv.channels(group)
        var f = Settings.values.tvFavorites || []
        return Iptv.channels("").filter(function(c) { return f.indexOf(c.name) >= 0 })
    }
    function playChannel(item) {
        var list = channelsOf(item.group)
        for (var i = 0; i < list.length; ++i)
            if (list[i].name === item.name && (!item.url || list[i].url === item.url)) { play({ channels: list, channelIndex: i }); return }
    }
    // The channels as a list with the guide.
    function openChannels(group, guide) {
        stack.push(channelsPage, { group: group || "", startGrid: !!guide })
    }
    // Phone: "Ver tudo" on a row.
    function openCatalog(descriptor, title) {
        stack.push(catalogPage, { descriptor: descriptor, title: title })
    }
    function openStreams(meta, videoId, videoTitle) {
        stack.push(streamsPage, { meta: meta, videoId: videoId, videoTitle: videoTitle })
    }
    // A game of the arcade (or someone's game, watched again).
    function playGame(game, replay) {
        stack.push(gamePage, { game: game, replay: replay || null })
    }
    // Amigos: a section on the TV; on a phone it opens over the page shown
    // (and a swipe comes back).
    function openFriends() {
        if (Theme.phone) stack.push(friendsPage)
        else selectSection("friends", true)
    }
    function openChat(id) {
        stack.push(chatPage, { chatId: id })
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
    // Android: a YouTube trailer inside the app.
    function playWebTrailer(keys, title, subtitles) {
        stack.push(trailerPage, { keys: keys, title: title, subtitles: subtitles })
    }
    function play(params) {
        stack.push(playerPage, params)
    }
    // ------------------------------------------------ films on a TV without JIMMY
    readonly property alias tv: tvSend
    TvSender { id: tvSend }
    readonly property bool castShown: stack.currentItem !== null && stack.currentItem.objectName === "castPage"
    // {meta, videoId, videoTitle} and, from the player, {source, position, sub}
    function sendToTv(what) {
        if (tvSend.active && tvSend.phase !== "error") sendTo(tvSend.target, tvSend.targetName, what)
        else tvDialog.open(what)
    }
    function sendTo(id, name, what) {
        var from = playing ? stack.currentItem : null       // the player: the film goes from it to the TV
        if (from) stack.replace(from, castPage, {}, StackView.Immediate)
        tvSend.begin(id, name, what)
        if (!from) showCast()
    }
    function showCast() { if (!castShown) stack.push(castPage) }
    function leaveCast() { if (castShown) { if (stack.depth > 1) stack.pop(); else selectSection(startSection, true) } }
    // From the TV back to this screen, where it was.
    function castToHere() {
        var name = tvSend.episode
        var p = { auto: true, meta: tvSend.meta, videoId: tvSend.videoId, videoTitle: tvSend.videoTitle || tvSend.meta.name || "",
                  title: tvSend.meta.name || "", subtitle: name, resumeAt: tvSend.at() > 5 ? tvSend.at() : -1 }
        if (castShown) stack.replace(stack.currentItem, playerPage, p, StackView.Immediate)
        else play(p)
        tvSend.finish(true)
        focusContent()
    }

    // Android: the next episode, in a new player in the place of this one.
    // (After the tap or the key that asked for it is over: it came from the
    // page that goes.)
    function replacePlayer(params) {
        Qt.callLater(function() {
            if (!stack.currentItem || !stack.currentItem.isPlayer) return       // left meanwhile
            stack.replace(stack.currentItem, playerPage, params, StackView.Immediate)
            win.focusContent()
        })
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

    // canLeave: on the first screen there is nowhere to go back to, and the
    // remote's (or the phone's) Back closes the app, the second time. (Not
    // the Escape of a keyboard or of the page that is a remote: from there it
    // could not be opened again.)
    function goBack(canLeave) {
        var atStart = section === startSection && stack.depth < 2
        if (sidebar.activeFocus) {
            if (section !== startSection) selectSection(startSection, false)
            sidebar.forceActiveFocus()
        } else if (stack.depth > 1) {
            stack.pop()
        } else if (Theme.phone) {
            if (section !== startSection) selectSection(startSection, true)
        } else {
            focusSidebar()
        }
        if (atStart && canLeave && System.canLeave) askToLeave()
    }
    // Pressed once more, and not just held down: it was let go before. (Its
    // repeats do not always say so, when the app was busy with a page.)
    property bool backDown: false
    property real backPressed: 0
    property real backLetGo: 0
    function pressedBack(event) {
        var now = Date.now()
        var held = event.isAutoRepeat || (backDown && now - backPressed < 1000) || now - backLetGo < 30
        backDown = true
        backPressed = now
        return !held
    }
    property real leaveAsked: 0
    function askToLeave() {
        var now = Date.now()
        if (now - leaveAsked < 3000) { leave(); return }
        leaveAsked = now
        toast(I18n.s.backToLeave)
    }
    // (A film being sent to a TV goes from here: the app only hides.)
    function leave() {
        leaveAsked = 0
        System.leave(tvSend.active)
    }
    function toast(message) { toastBox.show(message) }
    // Is there a list under (x, y) that would scroll that way (dir 1: the
    // finger to the right), or a bar? Then the slide is theirs, not "back".
    function scrollsSideways(x, y, dir) {
        var it = win.contentItem
        for (var depth = 0; it && depth < 60; ++depth) {
            var p = it.mapFromItem(null, x, y)
            var c = it.childAt(p.x, p.y)
            if (!c) break
            if (c.preventStealing === true && c.enabled) return true    // (a bar being dragged)
            if (c.contentWidth !== undefined && c.flickableDirection !== undefined && c.contentWidth > c.width + 2
                && c.interactive !== false && (dir > 0 ? !c.atXBeginning : !c.atXEnd))
                return true
            it = c
        }
        return false
    }

    // ------------------------------------------------------------ layout

    FocusScope {
        id: root
        anchors.fill: parent
        focus: true

        StackView {
            id: stack
            anchors.fill: parent
            anchors.leftMargin: win.fullScreen || Theme.phone ? 0 : Theme.px(100)
            anchors.bottomMargin: (Theme.phone && !win.fullScreen ? tabs.height : 0) + (castBar.visible ? castBar.height : 0)
            focus: true
            initialItem: homePage

            pushEnter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.normal } }
            pushExit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: Theme.normal } }
            popEnter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.normal } }
            popExit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: Theme.normal } }
            replaceEnter: pushEnter
            replaceExit: pushExit

            onCurrentItemChanged: {
                if (currentItem && !sidebar.activeFocus) currentItem.forceActiveFocus()
                torrentDialog.finish(false)     // (what was asked for is gone)
            }


            // Left that no page used opens the menu.
            Keys.onLeftPressed: win.focusSidebar()
        }

        // Phone: slide a page (a film, a series, a list) sideways with the
        // finger and let go: back to where you were (SwipeBack watches the
        // touches; here, whether this page may go back from that spot).
        Connections {
            target: SwipeBack
            function onWants(x, y, dir) {
                if (Theme.phone && stack.depth > 1 && !win.fullScreen && !win.scrollsSideways(x, y, dir))
                    SwipeBack.accept()
            }
            function onMoved(dx) {
                slideHome.stop()
                if (stack.currentItem) stack.currentItem.x = dx
            }
            function onFinished(dx) {
                var it = stack.currentItem
                if (!it) return
                if (Math.abs(dx) > stack.width * 0.25) {
                    slideAway.target = it
                    slideAway.to = dx > 0 ? stack.width : -stack.width
                    slideAway.start()
                } else {
                    slideHome.target = it
                    slideHome.start()
                }
            }
        }
        NumberAnimation {
            id: slideAway
            property: "x"; duration: 160; easing.type: Easing.OutCubic
            onFinished: { var it = target; win.goBack(); if (it) it.x = 0 }
        }
        NumberAnimation { id: slideHome; property: "x"; to: 0; duration: 180; easing.type: Easing.OutCubic }

        SideBar {
            id: sidebar
            anchors { top: parent.top; bottom: parent.bottom; left: parent.left }
            visible: !win.fullScreen && !Theme.phone
            current: win.section
            z: 10
            onSelected: (s) => win.selectSection(s, true)
            Keys.onRightPressed: win.focusContent()
        }

        CastBar {
            id: castBar
            visible: tvSend.active && !win.castShown && !win.fullScreen
            anchors { left: stack.left; right: parent.right; bottom: parent.bottom; bottomMargin: tabs.visible ? tabs.height : 0 }
            z: 10
            tv: tvSend
            onOpened: win.showCast()
        }

        PhoneTabs {
            id: tabs
            visible: Theme.phone && !win.fullScreen
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            current: win.section
            z: 10
            onSelected: (s) => win.selectSection(s, true)
        }

        Keys.onEscapePressed: win.goBack()
        Keys.onBackPressed: (event) => win.goBack(win.pressedBack(event))
        Keys.onReleased: (event) => {
            if (event.key !== Qt.Key_Back || event.isAutoRepeat) return
            win.backDown = false
            win.backLetGo = Date.now()
        }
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

    TvDialog { id: tvDialog; onChosen: (id, name, what) => win.sendTo(id, name, what) }

    Toast { id: toastBox; high: win.playing; above: (tabs.visible ? tabs.height : 0) + (castBar.visible ? castBar.height : 0) }
    AlertCard { id: alertCard; held: win.fullScreen }
    Connections {
        target: Alerts
        function onNewAlert(a) { if (Settings.values.alertPopup !== false) alertCard.add(a) }
    }

    // ------------------------------------------------------------ account

    AccountDialog { id: accountDialog }
    // A friend's invite (jimmytv://amigo/<code>, from their QR): the
    // Friends page adds them.
    Connections {
        target: Social
        function onPendingCodeChanged() {
            if (Social.pendingCode && !(stack.currentItem && stack.currentItem.objectName === "friendsPage"))
                win.openFriends()
        }
    }
    // Someone asks to be my friend: "Aceitar?" (not during a film, nor on
    // the Friends page, where the request is in the list).
    FriendRequestNotice {
        id: requestNotice
        held: win.playing || (!!stack.currentItem && stack.currentItem.objectName === "friendsPage")
              || accountDialog.visible || offerDialog.visible || updateDialog.visible || torrentDialog.visible
    }
    // A friend wrote or recommended something: a card and a chime, but not
    // during a film (afterwards, one card with what came in).
    FriendMessageCard {
        id: friendCard
        held: win.playing
        anchors.topMargin: alertCard.visible ? alertCard.height : 0
    }
    Connections {
        target: Social
        function onIncoming(what) { friendCard.add(what) }
    }
    // A share code from a friend (typed in Extensões, a jimmytv://partilha
    // link or the camera): the "Receber" question shows if it brings anything.
    // Signed in: the code works from any home. If it is not there (or there
    // is no account): the JIMMY showing it on this same Wi-Fi.
    function redeemShare(code, done) {
        function finish(ok, message) {
            if (!ok) toast(message)
            if (done) done(ok)
        }
        function local(message) {
            Share.receiveCode(Social.codeFrom(code), function(r) {
                finish(r.ok, r.error === "code" ? message : I18n.s["shareErr_" + r.error])
            })
        }
        if (!Social.available) {
            local(I18n.s.shareErr_local + (Social.cloud ? " " + I18n.s.shareErr_signin : ""))
            return
        }
        Social.redeemShare(code, function(r) {
            if (!r.ok && (r.error === "code" || r.error === "network"))
                local(I18n.s["shareErr_" + r.error] || I18n.s.friendErr_network)
            else
                finish(r.ok, I18n.s["shareErr_" + r.error] || I18n.s.friendErr_network)
        })
    }
    Connections {
        target: Social
        function onShareLinked(code) { win.redeemShare(code) }
        // From Google TV's home screen: its page, and straight on from where
        // it was left when it came from "Continue watching".
        function onTitleLinked(type, id, play) {
            var it = Library.continueWatching.filter(function(m) { return m.id === id })[0]
            win.selectSection(win.startSection, true)
            win.openItem(it || { type: type, id: id })
            if (play && it) win.autoPlay(it, it.videoId || it.id, it.videoTitle || "")
        }
    }
    Loader {
        active: TvHome.available
        sourceComponent: TvHomeFeed { held: win.playing }
    }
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

    // Torrents: off until someone says yes here.
    TorrentDialog { id: torrentDialog }
    function askTorrents(onlyThese, done) { torrentDialog.ask(onlyThese, done) }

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
    Component { id: tvPage; HomePage { filterType: "tv" } }
    Component { id: channelsPage; TvPage {} }
    Component { id: searchPage; SearchPage {} }
    Component { id: addonsPage; AddonsPage {} }
    Component { id: profilePage; ProfilePage {} }
    Component { id: settingsPage; SettingsPage {} }
    Component { id: arcadePage; ArcadePage {} }
    Component { id: calendarPage; CalendarPage {} }
    Component { id: friendsPage; FriendsPage {} }
    Component { id: chatPage; ChatPage {} }
    Component { id: gamePage; GamePage {} }
    Component { id: devicesPage; DevicesPage {} }
    Component { id: detailPage; DetailPage {} }
    Component { id: catalogPage; CatalogPage {} }
    Component { id: streamsPage; StreamsPage {} }
    Component { id: playerPage; PlayerPage {} }
    Component { id: trailerPage; TrailerPage {} }
    Component { id: castPage; CastPage {} }
}
