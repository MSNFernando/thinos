// thinOS's shell: the Wayland compositor and the desktop in one (docs/roadmap.md, M2). Run full screen on the
// GPU (Qt's eglfs platform) by the thinos-shell service. App windows (xdg-shell) appear above the wallpaper;
// the dock (bottom, left or right; it can hide itself) opens panels for remote desktop, VPN (Tailscale), the network, settings and power. What the shell
// can't do as an unprivileged user (device details, shutting down) it asks the thinOS agent for (agent/).
import QtQuick
import QtQuick.Window
import QtWayland.Compositor
import QtWayland.Compositor.XdgShell
import ThinOS.Power

Window {
    id: screen
    visible: true
    visibility: Window.FullScreen
    color: "#101014"
    title: "thinOS"

    // ── the agent (127.0.0.1:8173; the token is readable only by this user) ──
    property string agentToken: ""

    function agent(path, done, body) {
        if (!agentToken) { done(null, "The thinOS agent isn't ready yet"); return }
        var x = new XMLHttpRequest()
        x.onreadystatechange = function() {
            if (x.readyState !== XMLHttpRequest.DONE) return
            var body = null
            try { body = JSON.parse(x.responseText) } catch (e) {}
            if (x.status >= 200 && x.status < 300) done(body, "")
            else done(null, body && body.error ? body.error : "The thinOS agent didn't answer (" + x.status + ")")
        }
        x.open(body ? "POST" : "GET", "http://127.0.0.1:8173/cgi-bin/" + path + (path.indexOf("?") < 0 ? "?" : "&") + "token=" + agentToken)
        if (body) { x.setRequestHeader("Content-Type", "application/json"); x.send(JSON.stringify(body)) }
        else x.send()
    }

    property int tokenAttempts: 0
    function readToken() {
        var x = new XMLHttpRequest()
        x.onreadystatechange = function() {
            if (x.readyState !== XMLHttpRequest.DONE) return
            var t = (x.responseText || "").trim()
            if (t) agentToken = t
            else if (++tokenAttempts < 20) tokenRetry.start()
        }
        x.open("GET", "file:///run/thinos/agent-token")
        x.send()
    }
    Timer { id: tokenRetry; interval: 500; onTriggered: screen.readToken() }
    Component.onCompleted: readToken()

    // ── the compositor ───────────────────────────────────────────────────────
    WaylandCompositor {
        id: compositor
        // Outside the shell's own runtime folder, so the web browser (group "wayland") can reach it
        socketName: "/run/thinos-display/wayland-0"

        WaylandOutput {
            sizeFollowsWindow: true
            window: screen
            // Where windows go: what the dock leaves (QtWayland's xdg-shell code sizes maximized windows to it)
            availableGeometry: Qt.rect(screen.windowArea.x, screen.windowArea.y, screen.windowArea.width, screen.windowArea.height)
        }

        XdgShell {
            onToplevelCreated: (toplevel, xdgSurface) => {
                console.info("window opened:", toplevel.appId || "(no app id)")
                windows.append({ shellSurface: xdgSurface, title: toplevel.title, appId: toplevel.appId,
                                 pid: xdgSurface.surface.client.processId })
                windowsChanged++
            }
        }
        // Apps draw their own title bars (the browser's has its close button); the shell draws none
        XdgDecorationManagerV1 { preferredMode: XdgToplevel.ClientSideDecoration }
        // Apps can ask that the screen stay on (a video playing): power management waits while one does
        IdleInhibitManagerV1 {}
    }
    // A click in a window gives it the keyboard (QtWayland's focus on click): it comes to the front too
    Connections {
        target: compositor.defaultSeat
        function onKeyboardFocusChanged(newFocus, oldFocus) {
            var remote = false
            for (var i = 0; i < windows.count; i++) {
                var it = windowItems.itemAt(i)
                if (it && newFocus && it.surface === newFocus) {
                    if (it.z !== screen.topZ) it.z = ++screen.topZ
                    remote = screen.remoteId(windows.get(i).pid) !== ""
                }
            }
            screen.remoteFocused = remote
        }
    }

    ListModel { id: windows }

    // ── keyboard shortcuts ──────────────────────────────────────────────────
    // A remote desktop gets its own Windows shortcuts (Alt+Tab, Alt+F4…) while it has the keyboard; the shell keeps
    // only Ctrl+Alt+Del (the task manager: Windows' own is Ctrl+Alt+End in a remote desktop) and the volume keys.
    property bool remoteFocused: false
    // The window in front, and the one used before it
    function windowsByZ() {
        var r = []
        for (var i = 0; i < windows.count; i++) { var it = windowItems.itemAt(i); if (it) r.push({ i: i, z: it.z }) }
        return r.sort(function(a, b) { return b.z - a.z })
    }
    Shortcut {
        sequence: "Ctrl+Alt+Del"; context: Qt.ApplicationShortcut
        onActivated: screen.toggle("tasks")
    }
    // Alt+Tab: the window used before this one (again: back)
    Shortcut {
        sequence: "Alt+Tab"; context: Qt.ApplicationShortcut; enabled: !screen.remoteFocused
        onActivated: { var w = screen.windowsByZ(); if (w.length > 1) { screen.panel = ""; screen.raiseWindow(w[1].i) } }
    }
    // Alt+F4: closes the window in front (the app may ask first)
    Shortcut {
        sequence: "Alt+F4"; context: Qt.ApplicationShortcut; enabled: !screen.remoteFocused
        onActivated: { var w = screen.windowsByZ(); if (w.length) { var it = windowItems.itemAt(w[0].i); if (it) it.shellSurface.toplevel.sendClose() } }
    }
    // The room for windows: all of the screen but the top bar's and the dock's (nothing for the dock when it hides
    // itself)
    property rect windowArea: Qt.rect(dockSide === "left" ? dockRoom : 0, barHeight,
                                      width - (dockVertical ? dockRoom : 0), height - barHeight - (dockVertical ? 0 : dockRoom))
    // Counted again whenever a window opens, closes or names its app
    property int windowsChanged: 0
    // A remote desktop's windows are its client's (the agent names each session's client process: remote-session);
    // any other window is the browser's
    function remoteId(pid) {
        var list = remoteInfo ? remoteInfo.connections : []
        for (var i = 0; i < list.length; i++) if (list[i].connected && list[i].pid > 0 && list[i].pid === pid) return list[i].id
        return ""
    }
    function windowsOf(kind, changed) {  // the indexes of the browser's windows ("browser") or a connection's (its id)
        var r = []
        for (var i = 0; i < windows.count; i++) {
            var id = remoteId(windows.get(i).pid)
            if (kind === "browser" ? id === "" : id === kind) r.push(i)
        }
        return r
    }
    function remoteWindowCount(changed) {
        var n = 0
        for (var i = 0; i < windows.count; i++) if (remoteId(windows.get(i).pid) !== "") n++
        return n
    }

    // The window in front is the one with the highest z; raising one (a minimized one too) also gives it the keyboard
    property int topZ: 0
    function raiseWindow(i) {
        var it = windowItems.itemAt(i)
        if (!it) return
        it.minimized = false
        it.z = ++topZ
        it.takeFocus()
    }
    // After a window closes or is minimized: the one that was behind it comes forward
    function raiseTopmost() {
        var best = -1, bestZ = -1
        for (var i = 0; i < windows.count; i++) {
            var it = windowItems.itemAt(i)
            if (it && !it.minimized && it.z > bestZ) { best = i; bestZ = it.z }
        }
        if (best >= 0) raiseWindow(best)
    }

    // ── the desktop ─────────────────────────────────────────────────────────
    Image {
        id: wallpaper
        anchors.fill: parent
        source: "file:///usr/share/thinos/wallpapers/ember-light.webp"
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
    }

    // App windows, full screen above the dock's area (thin clients run one thing at a time)
    // In a layer of their own: raising a window orders it among the windows, never above the panels or the dock
    Item {
        id: windowLayer
        anchors.fill: parent
        Repeater {
            id: windowItems
            model: windows
            delegate: ShellSurfaceItem {
                id: win
                shellSurface: model.shellSurface
                // A dialog or pop-up that belongs to another window (a file picker, a sign-in window) keeps its own size,
                // centred over the desktop; other windows are maximized above the dock
                // So is one that can't be resized (an app's message box, with no parent window to belong to)
                property var tl: shellSurface.toplevel
                property bool child: !!tl.parentToplevel
                                     || (tl.maxSize.width > 0 && tl.maxSize.width === tl.minSize.width && tl.maxSize.height === tl.minSize.height)
                property real areaW: screen.windowArea.width
                property real areaH: screen.windowArea.height
                // Windows start maximized. The app's own buttons restore one (it floats: moved by dragging its title
                // bar, resized by its edges), maximize it again, or minimize it (hidden until it's chosen in the dock
                // or the window list).
                property bool floating: false
                property bool minimized: false
                property real floatX: 0
                property real floatY: 0
                visible: !minimized
                // QtWayland moves the item it's given: a floating window itself when its title bar is dragged; for a
                // maximized window (which the shell places) a stand-in, or it would move the window to the output's
                // corner (under a left dock). A window just restored keeps the stand-in until the app has taken the
                // change: QtWayland then moves it "back" to where it was before it was maximized (the corner).
                property Item standIn: Item { visible: false }
                property bool movable: false
                moveItem: movable ? win : standIn
                // Where it goes: maximized windows (and dialogs, centred) follow the room the dock leaves; a floating
                // one is the app's size, wherever it was put
                function place() {
                    if (floating) {
                        width = Qt.binding(function() { return win.implicitWidth })
                        height = Qt.binding(function() { return win.implicitHeight })
                        x = floatX; y = floatY
                        return
                    }
                    width = Qt.binding(function() { return win.child ? win.implicitWidth : win.areaW })
                    height = Qt.binding(function() { return win.child ? win.implicitHeight : win.areaH })
                    x = Qt.binding(function() { return screen.windowArea.x + (win.child ? Math.max(0, (win.areaW - win.width) / 2) : 0) })
                    y = Qt.binding(function() { return screen.windowArea.y + (win.child ? Math.max(0, (win.areaH - win.height) / 2) : 0) })
                }
                // Maximized, not full screen: full screen hides the browser's tabs and address bar. Sent again while the
                // window has drawn nothing: a configure sent before the app's first commit can be missed (at start-up the
                // timing makes that likely), and an app may not draw until it has one.
                function configure() {
                    if (child) tl.sendConfigure(Qt.size(0, 0), [])
                    else if (floating) tl.sendUnmaximized(Qt.size(Math.round(areaW * 0.7), Math.round(areaH * 0.8)))
                    else tl.sendMaximized(Qt.size(areaW, areaH))
                }
                Component.onCompleted: { place(); configure(); z = ++screen.topZ; takeFocus() }
                onAreaWChanged: if (!child && !floating) configure()
                onAreaHChanged: if (!child && !floating) configure()
                onSurfaceDestroyed: {
                    console.info("window closed")
                    windows.remove(index)
                    screen.windowsChanged++
                    screen.raiseTopmost()
                }
                Connections {
                    target: win.shellSurface.surface
                    function onRedraw() { if (!win.shellSurface.surface.hasContent) win.configure() }
                    function onHasContentChanged() { console.info("window content:", win.shellSurface.surface.hasContent, win.shellSurface.surface.bufferSize) }
                }
                // The app's title bar buttons (QtWayland's own handling of these runs first; this has the last word)
                Connections {
                    target: win.tl
                    function onSetMaximized() { win.movable = false; win.floating = false; win.place(); win.configure() }
                    function onUnsetMaximized() {
                        if (win.child) return
                        win.floatX = screen.windowArea.x + Math.round(win.areaW * 0.15)
                        win.floatY = screen.windowArea.y + Math.round(win.areaH * 0.08)
                        win.movable = false
                        win.floating = true
                        win.place(); win.configure()
                    }
                    // The app has taken the change (and QtWayland has moved the stand-in): the window can be dragged
                    function onMaximizedChanged() {
                        if (win.floating && !win.tl.maximized)
                            Qt.callLater(function() { win.x = win.floatX; win.y = win.floatY; win.movable = true })
                    }
                    function onSetMinimized() { win.minimized = true; screen.raiseTopmost() }
                    // Full screen (a video): maximized, as every window starts
                    function onSetFullscreen() { win.movable = false; win.floating = false; win.place(); win.configure() }
                }
                Connections {
                    target: win.shellSurface.toplevel
                    function onTitleChanged() { windows.setProperty(index, "title", win.shellSurface.toplevel.title) }
                    function onAppIdChanged() {
                        console.info("window's app:", win.shellSurface.toplevel.appId)
                        windows.setProperty(index, "appId", win.shellSurface.toplevel.appId)
                        screen.windowsChanged++
                    }
                }
            }
        }
    }

    // ── panels ──────────────────────────────────────────────────────────────
    // The open panel's name ("" when none): one at a time, above the dock
    property string panel: ""
    function toggle(name) { panel = (panel === name) ? "" : name }
    onPanelChanged: {
        if (panel === "network") { refreshNetwork(); wifiChosen = ""; wifiError = ""; wifi("scan") }
        if (panel === "settings") { refreshAbout(); refreshUpdate(); browser(""); refreshPower(); refreshDock(); refreshTime(); refreshTouchpad(); refreshSound(); bluetooth(""); zonePicking = false }
        if (panel === "") dockHold.restart()
        if (panel === "vpn") { vpnError = ""; refreshVpn() }
        if (panel === "sound") refreshSound()
        if (panel === "connect") { remoteError = ""; remoteChosen = ""; remoteEditing = null; remote("status") }
        if (panel === "power") { powerPanel.doing = ""; powerPanel.error = "" }
        if (panel === "tasks") refreshTasks()
    }

    // A click outside the open panel closes it, and so does Esc
    MouseArea {
        anchors.fill: parent
        visible: screen.panel !== ""
        onClicked: screen.panel = ""
    }
    Item {
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: screen.panel = ""
    }

    property var networkInfo: null
    property string networkError: ""

    // Wi-Fi (iwd through the agent): polled while the Network panel is open
    property var wifiInfo: null
    property string wifiError: ""
    property bool wifiBusy: false
    property string wifiChosen: ""     // the secured network whose password is being typed
    function wifi(action, body) {
        wifiBusy = action !== "status"; wifiError = ""
        agent("wifi?action=" + action, function(b, e) {
            wifiBusy = false
            if (b) wifiInfo = b
            wifiError = e
            if (action === "connect" && !e) { wifiChosen = ""; refreshNetwork() }
        }, body)
    }
    function wifiTap(n) {
        if (n.ssid === (wifiInfo ? wifiInfo.connected : "")) return
        if (n.saved || n.security === "open") wifi("connect", { ssid: n.ssid })
        else { wifiChosen = n.ssid; wifiError = "" }
    }
    Timer { interval: 5000; repeat: true; running: screen.panel === "network" && !screen.wifiBusy; onTriggered: screen.wifi("status") }
    function refreshNetwork() { agent("network", function(b, e) { networkInfo = b; networkError = e }) }

    // Remote desktops (RDP through the agent): polled while the panel is open, and for a while after connecting (if
    // the attempt fails, the panel opens again to say why)
    property var remoteInfo: null
    property string remoteError: ""
    property string remoteChosen: ""      // the computer whose password is being typed
    property var remoteEditing: null      // the computer being added ({}) or changed
    // The computer just connected to, watched for a minute: a failure shows in a small window of FreeRDP's first, so
    // a window opening doesn't mean the connection worked
    property string remotePending: ""
    function remote(action, body, done) {
        agent("remote?action=" + action, function(b, e) {
            if (b) remoteInfo = b
            remoteError = e
            if (!e && done) done()
            if (b && remotePending !== "") {
                for (var i = 0; i < b.connections.length; i++) {
                    var c = b.connections[i]
                    if (c.id === remotePending && !c.connected) { remotePending = ""; if (c.error) panel = "connect" }
                }
            }
        }, body)
    }
    function remoteConnect(id, password) {
        remoteChosen = ""
        remotePending = id
        remote("connect", { id: id, password: password }, function() { panel = "" })
    }
    Timer {
        interval: 2000; repeat: true
        // Not while a password or a computer's details are being typed: the list is made again at each answer
        running: (screen.panel === "connect" && screen.remoteChosen === "" && screen.remoteEditing === null) || screen.remotePending !== ""
        onTriggered: screen.remote("status")
    }
    // Given up on after a minute (a sign-in screen on the remote desktop can take that long to show)
    Timer { interval: 60000; running: screen.remotePending !== ""; onTriggered: screen.remotePending = "" }

    // Tailscale (the VPN panel): polled while the panel is open, so signing in and connecting show as they happen
    property var vpnInfo: null
    property string vpnError: ""
    property bool vpnBusy: false
    function refreshVpn() { agent("tailscale", function(b, e) { if (b) vpnInfo = b; vpnError = e }) }
    function vpnAction(action) {
        vpnBusy = true; vpnError = ""
        agent("tailscale?action=" + action, function(b, e) { vpnBusy = false; if (b) vpnInfo = b; vpnError = e })
    }
    Timer { interval: 2500; repeat: true; running: screen.panel === "vpn"; onTriggered: screen.refreshVpn() }

    // Updates (thinos-update through the agent): checked now and then for the dock's dot, and often while Settings
    // is open or a download runs
    property var updateInfo: null
    property string updateError: ""
    function refreshUpdate() { agent("update", function(b, e) { if (b) updateInfo = b; updateError = e }) }
    function updateAction(q) { updateError = ""; agent("update?action=" + q, function(b, e) { if (b) updateInfo = b; updateError = e }) }
    property bool updateBusy: !!updateInfo && (updateInfo.state === "checking" || updateInfo.state === "downloading")
    Timer {
        interval: (screen.panel === "settings" || screen.updateBusy) ? 2000 : 600000
        repeat: true; running: screen.agentToken !== ""; triggeredOnStart: true
        onTriggered: screen.refreshUpdate()
    }

    // The web browser (browser/README.md): on or off in Settings; the agent starts and stops it
    property var browserInfo: null
    property string browserError: ""
    function browser(action) {
        agent("browser" + (action ? "?action=" + action : ""), function(b, e) { if (b) browserInfo = b; browserError = e })
    }
    Timer { interval: 1500; running: screen.agentToken !== ""; onTriggered: screen.browser("") }

    // ── the dock: bottom, left or right; always there, or hidden while a window is open until the pointer reaches its
    // edge of the screen (a tap on that edge on a touch screen) (Settings › Dock) ──
    property var dockInfo: null
    property string dockSide: dockInfo ? dockInfo.position : "bottom"
    property bool dockVertical: dockSide !== "bottom"
    property bool dockAutoHide: !!dockInfo && dockInfo.autohide
    // Small, medium (the usual) or large: everything in the dock scales
    property real dockScale: ({ small: 0.8, medium: 1, large: 1.25 })[dockInfo ? dockInfo.size : "medium"] || 1
    // Hidden only when there's something to hide it for: a window open, no panel open, the pointer away from it
    property bool dockShown: !dockAutoHide || windows.count === 0 || panel !== "" || dockHover.hovered || edgeHover.hovered
                             || dockHold.running
    // The room windows leave for the dock: none when it hides itself
    property real dockRoom: dockAutoHide ? 0 : (dockVertical ? dock.width : dock.height) + 24
    // Slides only once the settings are in (not from the bottom to the side at start-up)
    property bool dockSettled: false
    function refreshDock() { agent("dock", function(b, e) { if (b) dockInfo = b }) }
    function setDock(q) { agent("dock?action=set&" + q, function(b, e) { if (b) dockInfo = b }) }
    Timer { interval: 2000; running: screen.agentToken !== "" && !screen.dockInfo; repeat: true; triggeredOnStart: true; onTriggered: screen.refreshDock() }
    onDockInfoChanged: if (!dockSettled) settle.start()
    Timer { id: settle; interval: 300; onTriggered: screen.dockSettled = true }
    // A moment's grace after the pointer leaves (or a panel closes), and longer after a tap on the edge
    Timer { id: dockHold; interval: 700 }

    // ── sound (agent: sound): the volume keys (with a moment's level on screen) and Settings › Sound ──
    property var soundInfo: null
    property bool soundShown: false
    function refreshSound() { agent("sound", function(b, e) { if (b) soundInfo = b }) }
    function sound(q, show) {
        agent("sound?action=" + q, function(b, e) {
            if (!b) return
            soundInfo = b
            if (show) { soundShown = true; soundHide.restart() }
        })
    }
    Timer { id: soundHide; interval: 1500; onTriggered: screen.soundShown = false }
    // The top bar's speaker shows muted at a glance: known from the start
    Timer { interval: 2000; repeat: true; running: screen.agentToken !== "" && !screen.soundInfo; onTriggered: screen.refreshSound() }
    // A laptop's volume keys (and a keyboard's media keys), whatever has the keyboard
    Shortcut { sequence: "Volume Up"; context: Qt.ApplicationShortcut; onActivated: screen.sound("up", true) }
    Shortcut { sequence: "Volume Down"; context: Qt.ApplicationShortcut; onActivated: screen.sound("down", true) }
    Shortcut { sequence: "Volume Mute"; context: Qt.ApplicationShortcut; onActivated: screen.sound("set&mute=toggle", true) }

    // ── Bluetooth (Settings › Bluetooth; agent: bluetooth): polled while it's looking for devices or pairing ──
    property var btInfo: null
    property string btError: ""
    function bluetooth(q) {
        agent("bluetooth" + (q ? "?action=" + q : ""), function(b, e) { if (b) btInfo = b; btError = e })
    }
    function btKind(icon) {
        return ({ "input-keyboard": "Keyboard", "input-mouse": "Mouse", "input-tablet": "Tablet", "input-gaming": "Game controller",
                  "audio-headset": "Headset", "audio-headphones": "Headphones", "audio-card": "Speaker", "phone": "Phone",
                  "computer": "Computer" })[icon] || ""
    }
    Timer {
        interval: 2500; repeat: true
        running: screen.panel === "settings" && !!screen.btInfo
                 && (screen.btInfo.discovering || (!!screen.btInfo.pairing && screen.btInfo.pairing.state === "pairing"))
        onTriggered: screen.bluetooth("")
    }

    // ── the task manager (Ctrl+Alt+Del, or Power › Task manager): what's running, force quit ──
    property var tasksInfo: null
    function refreshTasks() { agent("tasks", function(b, e) { if (b) tasksInfo = b }) }
    function quitTask(app, id) { agent("tasks?action=quit&app=" + app + (id ? "&id=" + id : ""), function(b, e) { if (b) tasksInfo = b }) }
    Timer { interval: 3000; repeat: true; running: screen.panel === "tasks"; onTriggered: screen.refreshTasks() }

    // ── the touchpad (Settings › Touchpad, when there's one): read by the shell's input shim (input/) ──
    property var touchpadInfo: null
    function refreshTouchpad() { agent("touchpad", function(b, e) { if (b) touchpadInfo = b }) }
    function setTouchpad(q) { agent("touchpad?action=set&" + q, function(b, e) { if (b) touchpadInfo = b }) }

    // ── time: the clock in the zone chosen in Settings › Time (agent: time; the clock itself is set from the
    // internet). The shell runs in UTC and adds the zone's offset, asked for again every minute (summer time) ──
    property var timeInfo: null
    property var zoneList: []
    property bool zonePicking: false
    property date now: new Date()
    function refreshTime() { agent("time", function(b, e) { if (b) timeInfo = b }) }
    function setZone(z) { agent("time?action=set", function(b, e) { if (b) { timeInfo = b; zonePicking = false } }, { zone: z }) }
    function pickZone() {
        zonePicking = true
        if (zoneList.length === 0) agent("time?action=zones", function(b, e) { if (b) zoneList = b.zones })
    }
    function tick() { now = new Date(Date.now() + (timeInfo ? timeInfo.offset : 0) * 1000) }
    onTimeInfoChanged: tick()
    Timer { interval: 5000; running: true; repeat: true; triggeredOnStart: true; onTriggered: screen.tick() }
    Timer { interval: 60000; running: screen.agentToken !== ""; repeat: true; triggeredOnStart: true; onTriggered: screen.refreshTime() }

    // ── power: dim, then the screen off, then (laptops) sleep, after so long without input (Settings › Power) ──
    property var powerInfo: null
    function refreshPower() { agent("display", function(b, e) { if (b) powerInfo = b }) }
    function setPower(q) { agent("display?action=set&" + q, function(b, e) { if (b) powerInfo = b }) }
    property bool dimmed: false
    property bool screenOff: false
    IdleMonitor {
        id: idle
        onIdleSecondsChanged: screen.checkIdle(idleSeconds)
        onActivity: screen.wake()
    }
    ScreenPower { id: screenPower }
    // An app asked that the screen stay on (a video playing)
    function inhibited() {
        for (var i = 0; i < windows.count; i++) {
            var it = windowItems.itemAt(i)
            if (it && it.surface && it.surface.inhibitsIdle) return true
        }
        return false
    }
    function checkIdle(s) {
        if (!powerInfo || s === 0) return
        if (inhibited()) { idle.reset(); return }
        if (powerInfo.dim > 0 && s >= powerInfo.dim && !dimmed) { dimmed = true; agent("display?action=dim", function() {}) }
        if (powerInfo.off > 0 && s >= powerInfo.off && !screenOff) { screenOff = true; screenPower.on = false }
        if (powerInfo.sleep > 0 && s >= powerInfo.sleep) { idle.reset(); agent("power?action=suspend", function() {}) }
    }
    function wake() {
        if (screenOff) { screenPower.on = true; screenOff = false }
        if (dimmed) { dimmed = false; agent("display?action=restore", function() {}) }
    }
    Timer { interval: 2000; running: screen.agentToken !== "" && !screen.powerInfo; repeat: true; onTriggered: screen.refreshPower() }

    property var aboutInfo: null
    property string aboutError: ""
    function refreshAbout() { agent("info", function(b, e) { aboutInfo = b; aboutError = e }) }

    function speed(mbps) { return mbps >= 1000 ? (mbps / 1000) + " Gb/s" : mbps + " Mb/s" }
    function duration(s) {
        var d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60)
        return (d ? d + " d " : "") + (d || h ? h + " h " : "") + m + " min"
    }

    Rectangle {
        id: panelBox
        visible: screen.panel !== ""
        // The top bar's panels (VPN, network, power) hang below it at the right; the dock's beside the dock: above it,
        // or next to it on the left or right
        property bool fromBar: screen.topBar && (screen.panel === "sound" || screen.panel === "vpn" || screen.panel === "network" || screen.panel === "power")
        property real dockBelow: screen.dockSide === "bottom" && !screen.dockAutoHide ? dock.height + 24 : 0
        x: fromBar ? screen.width - width - 8 - (screen.dockSide === "right" && !screen.dockAutoHide ? dock.width + 24 : 0)
           : screen.dockSide === "left" ? dock.width + 28 : screen.dockSide === "right" ? screen.width - dock.width - 28 - width
           : (screen.width - width) / 2
        y: fromBar ? screen.barHeight + 6
           : screen.dockVertical ? Math.max(screen.barHeight + 8, screen.barHeight + (screen.height - screen.barHeight - height) / 2)
           : screen.height - dock.height - 28 - height
        width: Math.min(460, screen.width - (screen.dockVertical ? dock.width + 60 : 32))
        // Taller than the room it has: it scrolls
        height: Math.min(content.implicitHeight + 40,
                         fromBar ? screen.height - screen.barHeight - 20 - dockBelow
                         : screen.dockVertical ? screen.height - screen.barHeight - 32 : screen.height - screen.barHeight - dock.height - 52)
        radius: 18
        color: Qt.rgba(0.08, 0.08, 0.10, 0.88)
        border.color: Qt.rgba(1, 1, 1, 0.12)
        border.width: 1
        // Clicks inside stay inside
        MouseArea { anchors.fill: parent }

        Flickable {
            id: panelFlick
            anchors.fill: parent
            anchors.margins: 20
            contentHeight: content.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
        Column {
            id: content
            width: panelFlick.width
            spacing: 12

            Text {
                text: ({ windows: "Browser windows", sound: "Sound", connect: "Remote desktop", vpn: "VPN", network: "Network", settings: "Settings", power: "Power", tasks: "Task manager" })[screen.panel] || ""
                color: "white"
                font.pixelSize: 18
                font.weight: Font.DemiBold
            }

            // The browser's windows: choose one to bring forward, or open another
            Column {
                visible: screen.panel === "windows"
                width: parent.width
                spacing: 6
                Repeater {
                    model: windows
                    Rectangle {
                        visible: screen.remoteId(model.pid) === ""
                        width: parent.width; height: 40; radius: 10
                        // (asked again as windows come and go: this list's row can be made before the window's item)
                        property var item: { screen.windowsChanged; return windowItems.itemAt(index) }
                        property bool front: !!item && !item.minimized && item.z === screen.topZ
                        color: rowHover.hovered ? Qt.rgba(1, 1, 1, 0.16) : (front ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(1, 1, 1, 0.04))
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left; anchors.right: parent.right; anchors.margins: 12
                            text: (model.title || "Untitled window") + (parent.item && parent.item.minimized ? " · minimized" : "")
                            elide: Text.ElideRight; color: "white"; font.pixelSize: 14
                        }
                        HoverHandler { id: rowHover }
                        TapHandler { onTapped: { screen.raiseWindow(index); screen.panel = "" } }
                    }
                }
                PanelButton { text: "New window"; onClicked: { screen.panel = ""; screen.browser("new") } }
            }

            // Remote desktop (RDP): the saved computers; connect (the password is asked each time), show, disconnect;
            // add, change or remove one
            Column {
                id: remotePanel
                visible: screen.panel === "connect"
                width: parent.width
                spacing: 10
                property var list: screen.remoteInfo ? screen.remoteInfo.connections : []
                Text {
                    visible: screen.remoteError !== ""
                    text: screen.remoteError; color: "#fca5a5"; font.pixelSize: 14; width: parent.width; wrapMode: Text.Wrap
                }
                Text {
                    visible: !!screen.remoteInfo && remotePanel.list.length === 0 && screen.remoteEditing === null
                    width: parent.width; wrapMode: Text.Wrap; color: Qt.rgba(1, 1, 1, 0.7); font.pixelSize: 14
                    text: "Add the computers you connect to: Windows Remote Desktop and other RDP servers, or SPICE (virtual machine consoles)."
                }
                Repeater {
                    model: screen.remoteEditing === null ? remotePanel.list : []
                    Rectangle {
                        id: remoteRow
                        width: remotePanel.width
                        height: remoteCol.implicitHeight + 20
                        radius: 12
                        color: Qt.rgba(1, 1, 1, screen.remoteChosen === modelData.id ? 0.10 : 0.05)
                        property bool connected: modelData.connected
                        property int windowIndex: { var w = screen.windowsOf(modelData.id, screen.windowsChanged); return w.length ? w[0] : -1 }
                        Column {
                            id: remoteCol
                            x: 12; y: 10
                            width: parent.width - 24
                            spacing: 8
                            Row {
                                width: parent.width
                                spacing: 8
                                Column {
                                    width: parent.width - remoteButtons.width - 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    Text { width: parent.width; text: modelData.name; color: "white"; font.pixelSize: 15; font.weight: Font.DemiBold; elide: Text.ElideRight }
                                    Text {
                                        width: parent.width; elide: Text.ElideRight; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 13
                                        text: (modelData.protocol === "spice" ? "SPICE · " + modelData.host + ":" + modelData.port
                                                   + (modelData.secure ? "" : " · not encrypted")
                                               : (modelData.username ? (modelData.domain ? modelData.domain + "\\" : "") + modelData.username + " on " : "")
                                                   + modelData.host + (modelData.port !== 3389 ? ":" + modelData.port : ""))
                                              + (remoteRow.connected ? (remoteRow.windowIndex >= 0 ? " · connected" : " · connecting…") : "")
                                    }
                                }
                                Row {
                                    id: remoteButtons
                                    spacing: 6
                                    anchors.verticalCenter: parent.verticalCenter
                                    PanelButton {
                                        visible: remoteRow.connected && remoteRow.windowIndex >= 0; text: "Show"
                                        onClicked: { screen.panel = ""; screen.raiseWindow(remoteRow.windowIndex) }
                                    }
                                    PanelButton { visible: remoteRow.connected; text: "Disconnect"; onClicked: screen.remote("disconnect&id=" + modelData.id) }
                                    PanelButton {
                                        visible: !remoteRow.connected && screen.remoteChosen !== modelData.id; text: "Connect"
                                        onClicked: { screen.remoteChosen = modelData.id; screen.remoteError = "" }
                                    }
                                }
                            }
                            Text {
                                visible: !remoteRow.connected && !!modelData.error
                                width: parent.width; wrapMode: Text.Wrap; color: "#fca5a5"; font.pixelSize: 13
                                text: (modelData.error || "").replace(/^CERT:/, "")
                            }
                            PanelButton {
                                visible: !remoteRow.connected && (modelData.error || "").indexOf("CERT:") === 0
                                text: "Trust its new certificate"
                                onClicked: screen.remote("forget-certificate&id=" + modelData.id)
                            }
                            // The password, asked at each connection (not kept)
                            Row {
                                visible: screen.remoteChosen === modelData.id && !remoteRow.connected
                                spacing: 8
                                TextBox {
                                    id: remotePass
                                    width: remoteCol.width - 190
                                    placeholder: modelData.protocol === "spice" ? "Password (if it has one)" : "Password"; password: true
                                    onVisibleChanged: if (visible) { text = ""; focusInput() }
                                    onAccepted: screen.remoteConnect(modelData.id, text)
                                }
                                PanelButton { text: "Connect"; onClicked: screen.remoteConnect(modelData.id, remotePass.text) }
                                PanelButton { text: "Cancel"; onClicked: screen.remoteChosen = "" }
                            }
                            Row {
                                visible: screen.remoteChosen === modelData.id && !remoteRow.connected
                                spacing: 8
                                PanelButton { text: "Change"; onClicked: screen.remoteEditing = modelData }
                                PanelButton { text: "Remove"; danger: true; onClicked: screen.remote("delete", { id: modelData.id }) }
                            }
                        }
                    }
                }
                PanelButton {
                    visible: screen.remoteEditing === null
                    text: "Add a computer"
                    onClicked: { screen.remoteChosen = ""; screen.remoteEditing = ({}) }
                }
                // Adding or changing a computer
                Column {
                    visible: screen.remoteEditing !== null
                    width: parent.width
                    spacing: 8
                    id: remoteForm
                    property var c: screen.remoteEditing || ({})
                    property string protocol: "rdp"
                    property bool secure: false
                    function defaultPort(p) { return p === "spice" ? 5900 : 3389 }
                    onCChanged: {
                        protocol = c.protocol || "rdp"; secure = !!c.secure
                        remoteName.text = c.name || ""; remoteHost.text = c.host || ""
                        remotePort.text = String(c.port || defaultPort(protocol))
                        remoteUser.text = c.username || ""; remoteDomain.text = c.domain || ""
                        if (screen.remoteEditing !== null) remoteHost.focusInput()
                    }
                    // The other protocol's usual port follows the choice
                    onProtocolChanged: if (remotePort.text === String(defaultPort(protocol === "spice" ? "rdp" : "spice")) || remotePort.text === "")
                                           remotePort.text = String(defaultPort(protocol))
                    function save() {
                        var b = { id: c.id || "", protocol: protocol, name: remoteName.text.trim(), host: remoteHost.text.trim(),
                                  port: parseInt(remotePort.text) || defaultPort(protocol) }
                        if (protocol === "spice") b.secure = secure
                        else { b.username = remoteUser.text.trim(); b.domain = remoteDomain.text.trim() }
                        screen.remote("save", b, function() { screen.remoteEditing = null })
                    }
                    Text { text: parent.c.id ? "Change " + (parent.c.name || "") : "Add a computer"; color: "white"; font.pixelSize: 15; font.weight: Font.DemiBold }
                    LabelledBox {
                        label: "Connect with"
                        Repeater {
                            model: [["rdp", "RDP"], ["spice", "SPICE"]]
                            Choice { text: modelData[1]; selected: remoteForm.protocol === modelData[0]; onClicked: remoteForm.protocol = modelData[0] }
                        }
                    }
                    LabelledBox { label: "Computer"; TextBox { id: remoteHost; width: parent.width - 132; placeholder: "Name or address" } }
                    LabelledBox { label: "Port"; TextBox { id: remotePort; width: 90; placeholder: String(remoteForm.defaultPort(remoteForm.protocol)) } }
                    LabelledBox { visible: remoteForm.protocol === "rdp"; label: "User name"; TextBox { id: remoteUser; width: parent.width - 132; placeholder: "Optional" } }
                    LabelledBox { visible: remoteForm.protocol === "rdp"; label: "Domain"; TextBox { id: remoteDomain; width: parent.width - 132; placeholder: "Optional" } }
                    LabelledBox {
                        visible: remoteForm.protocol === "spice"
                        label: "Encrypted (TLS)"
                        Choice { text: "On"; selected: remoteForm.secure; onClicked: remoteForm.secure = true }
                        Choice { text: "Off"; selected: !remoteForm.secure; onClicked: remoteForm.secure = false }
                    }
                    Text {
                        visible: remoteForm.protocol === "spice"
                        width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 13; color: Qt.rgba(1, 1, 1, 0.6)
                        text: remoteForm.secure ? "The port is the server's TLS port, and its certificate must be from an authority this device trusts."
                                                : "Not encrypted: use it only on a private network or over the VPN."
                    }
                    LabelledBox { label: "Shown as"; TextBox { id: remoteName; width: parent.width - 132; placeholder: "The computer's name"; onAccepted: parent.parent.save() } }
                    Row {
                        spacing: 8
                        PanelButton { text: "Save"; onClicked: parent.parent.save() }
                        PanelButton { text: "Cancel"; onClicked: { screen.remoteEditing = null; screen.remoteError = "" } }
                    }
                }
            }

            // The task manager: memory and load, and what's running, with force quit
            Column {
                id: tasksBox
                visible: screen.panel === "tasks"
                width: parent.width
                spacing: 10
                property var t: screen.tasksInfo
                Text {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 14; color: Qt.rgba(1, 1, 1, 0.8)
                    text: !tasksBox.t ? "…" : "Memory: " + ((tasksBox.t.memoryMib - tasksBox.t.availableMib) / 1024).toFixed(1) + " of "
                          + (tasksBox.t.memoryMib / 1024).toFixed(1) + " GiB in use · processor load " + tasksBox.t.load.toFixed(1)
                          + " on " + tasksBox.t.cpus + " threads"
                }
                Text {
                    visible: !!tasksBox.t && tasksBox.t.apps.length === 0
                    text: "Nothing is open."; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14
                }
                Repeater {
                    model: tasksBox.t ? tasksBox.t.apps : []
                    Rectangle {
                        width: tasksBox.width; height: 48; radius: 10; color: Qt.rgba(1, 1, 1, 0.05)
                        Column {
                            anchors.verticalCenter: parent.verticalCenter; x: 12; width: parent.width - quitBtn.width - 36
                            Text { width: parent.width; elide: Text.ElideRight; text: modelData.name; color: "white"; font.pixelSize: 14 }
                            Text {
                                text: (modelData.app === "browser" ? "Web browser" : "Remote desktop") + " · " + modelData.memoryMib + " MiB"
                                color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 12
                            }
                        }
                        PanelButton {
                            id: quitBtn
                            anchors.right: parent.right; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter
                            danger: true
                            text: modelData.app === "browser" ? "Force quit" : "End session"
                            onClicked: screen.quitTask(modelData.app, modelData.id)
                        }
                    }
                }
                Text {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 13; color: Qt.rgba(1, 1, 1, 0.6)
                    text: "Force quit closes it at once: anything unsaved in it is lost. In a remote desktop, press Ctrl+Alt+End for its own Ctrl+Alt+Del."
                }
            }

            // Sound (the top bar's speaker)
            SoundControls { visible: screen.panel === "sound"; width: parent.width }

            // VPN (Tailscale)
            Column {
                id: vpnPanel
                visible: screen.panel === "vpn"
                width: parent.width
                spacing: 10
                property var v: screen.vpnInfo
                property string state: v ? v.state : ""
                property bool signingIn: state === "NeedsLogin" && !!v && v.authUrl !== ""
                function note() {
                    switch (state) {
                    case "": return "Checking Tailscale…"
                    case "NotRunning": return "Tailscale isn't running on this device. Restart the device, and if this stays, the device needs a newer thinOS."
                    case "NoState": case "NeedsLogin":
                        return signingIn ? "Scan the code with your phone, or open the link on another computer, and sign in to approve this device."
                                         : "Sign in to Tailscale to reach your private network (and vBase desktops) from this device."
                    case "NeedsMachineAuth": return "Signed in. An admin needs to approve this device in the Tailscale admin console."
                    case "Starting": return "Connecting…"
                    case "Stopped": return "Disconnected. This device stays signed in."
                    default: return ""
                    }
                }
                Text { visible: screen.vpnError !== ""; text: screen.vpnError; color: "#fca5a5"; font.pixelSize: 14; width: parent.width; wrapMode: Text.Wrap }
                Text { visible: text !== ""; text: vpnPanel.note(); width: parent.width; color: Qt.rgba(1, 1, 1, 0.8); font.pixelSize: 14; wrapMode: Text.Wrap }

                // Signing in: the login link as a QR code, and as text
                Rectangle {
                    visible: vpnPanel.signingIn && !!vpnPanel.v && vpnPanel.v.qr !== ""
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 196; height: 196; radius: 10; color: "white"
                    Image {
                        anchors.centerIn: parent
                        width: 180; height: 180
                        sourceSize: Qt.size(360, 360)
                        smooth: false
                        source: vpnPanel.signingIn && vpnPanel.v.qr ? "file://" + vpnPanel.v.qr : ""
                    }
                }
                TextEdit {
                    visible: vpnPanel.signingIn
                    width: parent.width
                    text: vpnPanel.v && vpnPanel.v.authUrl ? vpnPanel.v.authUrl : ""
                    readOnly: true; selectByMouse: true
                    wrapMode: Text.WrapAnywhere
                    color: "white"; font.pixelSize: 13; font.family: "DejaVu Sans Mono"
                    horizontalAlignment: Text.AlignHCenter
                }

                // Connected
                Field { visible: vpnPanel.state === "Running"; label: "Tailnet"; value: vpnPanel.v && vpnPanel.v.tailnet ? vpnPanel.v.tailnet : "" }
                Field { visible: vpnPanel.state === "Running"; label: "This device"; value: vpnPanel.v ? vpnPanel.v.name : "" }
                Field { visible: vpnPanel.state === "Running"; label: "Address"; value: vpnPanel.v && vpnPanel.v.ips.length ? vpnPanel.v.ips[0] : "" }
                Text {
                    visible: vpnPanel.state === "Running"
                    text: vpnPanel.v && vpnPanel.v.peers.length ? "Devices" : "No other devices on this tailnet yet."
                    color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14
                }
                Repeater {
                    model: vpnPanel.state === "Running" && vpnPanel.v ? vpnPanel.v.peers.slice(0, 8) : []
                    Row {
                        width: vpnPanel.width
                        spacing: 10
                        Rectangle { width: 8; height: 8; radius: 4; anchors.verticalCenter: parent.verticalCenter; color: modelData.online ? "#4ade80" : Qt.rgba(1, 1, 1, 0.3) }
                        Text { width: 180; text: modelData.name; color: "white"; font.pixelSize: 14; elide: Text.ElideRight }
                        Text {
                            width: parent.width - 198
                            text: modelData.ip + (modelData.routes.length ? " · routes " + modelData.routes.join(", ") : "")
                            color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 13; elide: Text.ElideRight
                        }
                    }
                }
                Text {
                    visible: vpnPanel.state === "Running" && !!vpnPanel.v && vpnPanel.v.peers.length > 8
                    text: vpnPanel.v ? "and " + (vpnPanel.v.peers.length - 8) + " more" : ""
                    color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 13
                }

                Row {
                    spacing: 10
                    visible: !screen.vpnBusy && vpnPanel.state !== "" && vpnPanel.state !== "NotRunning" && vpnPanel.state !== "Starting"
                    PanelButton {
                        visible: (vpnPanel.state === "NeedsLogin" || vpnPanel.state === "NoState") && !vpnPanel.signingIn
                        text: "Sign in"; onClicked: screen.vpnAction("up")
                    }
                    PanelButton { visible: vpnPanel.state === "Stopped"; text: "Connect"; onClicked: screen.vpnAction("up") }
                    PanelButton { visible: vpnPanel.state === "Running"; text: "Disconnect"; onClicked: screen.vpnAction("down") }
                    PanelButton {
                        visible: vpnPanel.state === "Running" || vpnPanel.state === "Stopped" || vpnPanel.state === "NeedsMachineAuth" || vpnPanel.signingIn
                        text: vpnPanel.signingIn ? "Cancel" : "Sign out"; danger: !vpnPanel.signingIn
                        onClicked: screen.vpnAction("logout")
                    }
                }
                Text { visible: screen.vpnBusy; text: "One moment…"; color: Qt.rgba(1, 1, 1, 0.8); font.pixelSize: 14 }
            }

            // Network
            Column {
                visible: screen.panel === "network"
                width: parent.width
                spacing: 8
                Text { visible: screen.networkError !== ""; text: screen.networkError; color: "#fca5a5"; font.pixelSize: 14; width: parent.width; wrapMode: Text.Wrap }
                Text {
                    visible: !!screen.networkInfo && screen.networkInfo.interfaces.length === 0
                    text: "No network adapter found."; color: "white"; font.pixelSize: 14
                }
                Repeater {
                    model: screen.networkInfo ? screen.networkInfo.interfaces : []
                    Column {
                        width: parent.width
                        spacing: 4
                        Field {
                            label: modelData.name + (modelData.wireless ? " (Wi-Fi)" : "")
                            value: modelData.state === "up"
                                   ? "Connected" + (modelData.speedMbps > 0 ? ", " + screen.speed(modelData.speedMbps) : "")
                                   : (modelData.state === "down" ? "Not connected (no cable?)" : modelData.state)
                        }
                        Field { label: "IP address"; value: modelData.ipv4.length ? modelData.ipv4.join(", ") : "None yet" }
                        Field { label: "MAC address"; value: modelData.mac }
                    }
                }
                Field { visible: !!screen.networkInfo; label: "Gateway"; value: screen.networkInfo && screen.networkInfo.gateway ? screen.networkInfo.gateway : "None" }
                Field { visible: !!screen.networkInfo; label: "DNS"; value: screen.networkInfo && screen.networkInfo.dns.length ? screen.networkInfo.dns.join(", ") : "None" }
                PanelButton { text: "Refresh"; onClicked: screen.refreshNetwork() }

                // Wi-Fi
                Column {
                    id: wifiBox
                    visible: !!screen.wifiInfo && screen.wifiInfo.adapter
                    width: parent.width
                    spacing: 8
                    property var w: screen.wifiInfo
                    Rectangle { width: parent.width; height: 1; color: Qt.rgba(1, 1, 1, 0.12) }
                    Row {
                        spacing: 8
                        Text { text: "Wi-Fi"; width: 120; color: "white"; font.pixelSize: 15; font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter }
                        Repeater {
                            model: [{ on: true, label: "On" }, { on: false, label: "Off" }]
                            Rectangle {
                                width: wLabel.implicitWidth + 24; height: 30; radius: 10
                                color: wifiBox.w && wifiBox.w.on === modelData.on ? Qt.rgba(1, 1, 1, 0.26) : Qt.rgba(1, 1, 1, 0.08)
                                Text { id: wLabel; anchors.centerIn: parent; text: modelData.label; color: "white"; font.pixelSize: 13 }
                                TapHandler { enabled: !screen.wifiBusy; onTapped: screen.wifi("power&on=" + (modelData.on ? 1 : 0)) }
                            }
                        }
                    }
                    Text { visible: screen.wifiError !== ""; text: screen.wifiError; color: "#fca5a5"; font.pixelSize: 14; width: parent.width; wrapMode: Text.Wrap }
                    Text {
                        visible: !!wifiBox.w && wifiBox.w.on
                        width: parent.width; wrapMode: Text.Wrap; color: Qt.rgba(1, 1, 1, 0.8); font.pixelSize: 14
                        text: screen.wifiBusy ? "One moment…"
                              : (wifiBox.w && wifiBox.w.connected ? "Connected to " + wifiBox.w.connected
                              : (wifiBox.w && wifiBox.w.state === "connecting" ? "Connecting…" : "Not connected. Choose a network."))
                    }
                    // Nearby networks, strongest first (iwd's order)
                    Repeater {
                        model: wifiBox.w && wifiBox.w.on ? wifiBox.w.networks.slice(0, 6) : []
                        Column {
                            width: wifiBox.width
                            spacing: 6
                            property bool current: !!wifiBox.w && modelData.ssid === wifiBox.w.connected
                            Rectangle {
                                width: parent.width; height: 38; radius: 10
                                color: rowHover.hovered ? Qt.rgba(1, 1, 1, 0.16) : (parent.current ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(1, 1, 1, 0.04))
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.leftMargin: 12
                                    width: parent.width - 150
                                    text: modelData.ssid; elide: Text.ElideRight; color: "white"; font.pixelSize: 14
                                    font.weight: parent.parent.current ? Font.DemiBold : Font.Normal
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter; anchors.right: parent.right; anchors.rightMargin: 12
                                    color: Qt.rgba(1, 1, 1, 0.65); font.pixelSize: 12
                                    // saved, open or secured, and the signal: iwd's 0 to 4 stars as bars
                                    text: (modelData.saved ? "Saved · " : "") + (modelData.security === "open" ? "Open · " : "Secured · ")
                                          + ["▁", "▂", "▄", "▆", "█"].slice(0, Math.max(1, modelData.signal)).join("")
                                }
                                HoverHandler { id: rowHover }
                                TapHandler { enabled: !screen.wifiBusy; onTapped: screen.wifiTap(modelData) }
                            }
                            // The password, for a new secured network
                            Row {
                                visible: screen.wifiChosen === modelData.ssid
                                spacing: 8
                                Rectangle {
                                    width: wifiBox.width - 190; height: 36; radius: 10; color: Qt.rgba(1, 1, 1, 0.10)
                                    border.color: pass.activeFocus ? "#60a5fa" : Qt.rgba(1, 1, 1, 0.2)
                                    TextInput {
                                        id: pass
                                        anchors.fill: parent; anchors.margins: 10
                                        echoMode: TextInput.Password; color: "white"; font.pixelSize: 14; clip: true
                                        onVisibleChanged: if (visible) { text = ""; forceActiveFocus() }
                                        onAccepted: if (text.length >= 8) screen.wifi("connect", { ssid: modelData.ssid, passphrase: text })
                                        Text { visible: !pass.text; text: "Password"; color: Qt.rgba(1, 1, 1, 0.4); font.pixelSize: 14 }
                                    }
                                }
                                PanelButton { text: "Connect"; onClicked: if (pass.text.length >= 8) screen.wifi("connect", { ssid: modelData.ssid, passphrase: pass.text }) }
                                PanelButton { text: "Cancel"; onClicked: screen.wifiChosen = "" }
                            }
                            PanelButton {
                                visible: parent.current
                                text: "Forget this network"
                                onClicked: screen.wifi("forget", { ssid: modelData.ssid })
                            }
                        }
                    }
                    PanelButton { visible: !!wifiBox.w && wifiBox.w.on; text: "Look for networks"; onClicked: screen.wifi("scan") }
                }
            }

            // About this device (Settings)
            Column {
                visible: screen.panel === "settings"
                width: parent.width
                spacing: 8
                property var i: screen.aboutInfo
                Text { visible: screen.aboutError !== ""; text: screen.aboutError; color: "#fca5a5"; font.pixelSize: 14; width: parent.width; wrapMode: Text.Wrap }
                Field { visible: !!parent.i; label: "Computer"; value: parent.i ? ((parent.i.vendor + " " + parent.i.model).trim() || "Unknown") : "" }
                Field { visible: !!parent.i; label: "Processor"; value: parent.i ? parent.i.cpu + (parent.i.cores ? " (" + parent.i.cores + " threads)" : "") : "" }
                Field { visible: !!parent.i; label: "Memory"; value: parent.i ? (parent.i.memoryMib >= 1024 ? (parent.i.memoryMib / 1024).toFixed(1) + " GiB" : parent.i.memoryMib + " MiB") : "" }
                Field { visible: !!parent.i; label: "Graphics"; value: parent.i ? (parent.i.graphics || "Unknown") : "" }
                Field { label: "Screen"; value: screen.width + " × " + screen.height }
                Field { visible: !!parent.i; label: "thinOS"; value: parent.i ? parent.i.version + ", system " + String(parent.i.slot).toUpperCase() : "" }
                Field { visible: !!parent.i; label: "Settings"; value: parent.i ? (parent.i.settingsKept ? "Kept on this device" : "Not kept (no data partition)") : "" }
                Field { visible: !!parent.i; label: "Running for"; value: parent.i ? screen.duration(parent.i.uptimeSeconds) : "" }

                // Sound
                Rectangle { width: parent.width; height: 1; color: Qt.rgba(1, 1, 1, 0.12) }
                Text { text: "Sound"; color: "white"; font.pixelSize: 15; font.weight: Font.DemiBold }
                SoundControls { width: parent.width }

                // Bluetooth (keyboards, mice, headsets)
                Rectangle { width: parent.width; height: 1; color: Qt.rgba(1, 1, 1, 0.12) }
                Text { text: "Bluetooth"; color: "white"; font.pixelSize: 15; font.weight: Font.DemiBold }
                Column {
                    id: btBox
                    width: parent.width
                    spacing: 8
                    property var b: screen.btInfo
                    property var pairing: b ? b.pairing : null
                    Text {
                        visible: screen.btError !== "" || (!!btBox.b && !btBox.b.adapter)
                        width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 14
                        color: screen.btError ? "#fca5a5" : Qt.rgba(1, 1, 1, 0.6)
                        text: screen.btError || "This device has no Bluetooth."
                    }
                    Row {
                        visible: !!btBox.b && btBox.b.adapter
                        spacing: 6
                        Text { text: "Bluetooth"; width: 120; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
                        Choice { text: "On"; selected: !!btBox.b && btBox.b.powered; onClicked: screen.bluetooth("power&on=1") }
                        Choice { text: "Off"; selected: !!btBox.b && !btBox.b.powered; onClicked: screen.bluetooth("power&on=0") }
                    }
                    // The pairing under way: a keyboard's code to type on it
                    Text {
                        visible: !!btBox.pairing && btBox.pairing.state !== "done"
                        width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 14
                        color: btBox.pairing && btBox.pairing.state === "failed" ? "#fca5a5" : "white"
                        text: !btBox.pairing ? "" : btBox.pairing.state === "failed" ? btBox.pairing.error
                              : btBox.pairing.passkey ? "On the keyboard, type " + btBox.pairing.passkey + " and press Enter."
                              : "Pairing…"
                    }
                    Repeater {
                        model: btBox.b && btBox.b.powered ? btBox.b.devices : []
                        Rectangle {
                            width: btBox.width; height: 44; radius: 10
                            color: Qt.rgba(1, 1, 1, modelData.connected ? 0.10 : 0.04)
                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                x: 12; width: parent.width - btButtons.width - 32
                                Text { width: parent.width; elide: Text.ElideRight; text: modelData.name; color: "white"; font.pixelSize: 14 }
                                Text {
                                    width: parent.width; elide: Text.ElideRight; font.pixelSize: 12; color: Qt.rgba(1, 1, 1, 0.6)
                                    text: [screen.btKind(modelData.icon), modelData.connected ? "Connected" : modelData.paired ? "Paired" : ""]
                                          .filter(function(t) { return t !== "" }).join(" · ")
                                }
                            }
                            Row {
                                id: btButtons
                                anchors.right: parent.right; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter
                                spacing: 6
                                Choice { visible: !modelData.paired; text: "Pair"; onClicked: screen.bluetooth("pair&mac=" + modelData.mac) }
                                Choice { visible: modelData.paired && !modelData.connected; text: "Connect"; onClicked: screen.bluetooth("connect&mac=" + modelData.mac) }
                                Choice { visible: modelData.connected; text: "Disconnect"; onClicked: screen.bluetooth("disconnect&mac=" + modelData.mac) }
                                Choice { visible: modelData.paired; text: "Forget"; onClicked: screen.bluetooth("forget&mac=" + modelData.mac) }
                            }
                        }
                    }
                    PanelButton {
                        visible: !!btBox.b && btBox.b.powered
                        text: btBox.b && btBox.b.discovering ? "Looking for devices…" : "Look for devices"
                        onClicked: screen.bluetooth("scan")
                    }
                }

                // Time
                Rectangle { width: parent.width; height: 1; color: Qt.rgba(1, 1, 1, 0.12) }
                Text { text: "Time"; color: "white"; font.pixelSize: 15; font.weight: Font.DemiBold }
                Row {
                    spacing: 12
                    Text { text: "Time zone"; width: 120; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
                    Text {
                        text: screen.timeInfo ? screen.timeInfo.zone.replace(/_/g, " ") : "…"
                        color: "white"; font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter
                    }
                    Choice { visible: !screen.zonePicking; text: "Change"; onClicked: { screen.pickZone(); zoneSearch.text = ""; zoneSearch.focusInput() } }
                }
                Column {
                    visible: screen.zonePicking
                    width: parent.width
                    spacing: 6
                    Row {
                        spacing: 8
                        TextBox { id: zoneSearch; width: parent.parent.width - 100; placeholder: "A city, such as Auckland or Sydney" }
                        Choice { text: "Cancel"; onClicked: screen.zonePicking = false }
                    }
                    Repeater {
                        // The first few zones whose name has what's typed (spaces for underscores)
                        model: {
                            var q = zoneSearch.text.trim().toLowerCase().replace(/ /g, "_"), r = []
                            if (q.length < 2) return r
                            for (var i = 0; i < screen.zoneList.length && r.length < 8; i++)
                                if (screen.zoneList[i].toLowerCase().indexOf(q) >= 0) r.push(screen.zoneList[i])
                            return r
                        }
                        Rectangle {
                            width: parent.width; height: 32; radius: 8
                            color: zHover.hovered ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.05)
                            Text { anchors.verticalCenter: parent.verticalCenter; x: 10; text: modelData.replace(/_/g, " "); color: "white"; font.pixelSize: 14 }
                            HoverHandler { id: zHover }
                            TapHandler { onTapped: screen.setZone(modelData) }
                        }
                    }
                }
                Text {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 13; color: Qt.rgba(1, 1, 1, 0.6)
                    text: screen.timeInfo && !screen.timeInfo.ntp ? "The clock isn't being set from the internet: restart the device."
                                                                  : "The clock is set automatically from the internet."
                }

                // The dock
                Rectangle { width: parent.width; height: 1; color: Qt.rgba(1, 1, 1, 0.12) }
                Text { text: "Dock"; color: "white"; font.pixelSize: 15; font.weight: Font.DemiBold }
                Repeater {
                    model: [
                        { key: "layout", label: "Layout", choices: [["dock", "Dock"], ["topbar", "Top bar and dock"]] },
                        { key: "position", label: "Position", choices: [["left", "Left"], ["bottom", "Bottom"], ["right", "Right"]] },
                        { key: "autohide", label: "Auto-hide", choices: [[true, "On"], [false, "Off"]] },
                        { key: "size", label: "Size", choices: [["small", "Small"], ["medium", "Medium"], ["large", "Large"]] }
                    ]
                    Row {
                        spacing: 6
                        property var row: modelData
                        Text { text: modelData.label; width: 120; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
                        Repeater {
                            model: modelData.choices
                            Rectangle {
                                width: dLabel.implicitWidth + 18; height: 30; radius: 10
                                color: screen.dockInfo && screen.dockInfo[parent.row.key] === modelData[0] ? Qt.rgba(1, 1, 1, 0.26) : Qt.rgba(1, 1, 1, 0.08)
                                Text { id: dLabel; anchors.centerIn: parent; text: modelData[1]; color: "white"; font.pixelSize: 13 }
                                TapHandler { onTapped: screen.setDock(parent.parent.row.key + "=" + modelData[0]) }
                            }
                        }
                    }
                }
                Text {
                    visible: screen.dockAutoHide
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 13; color: Qt.rgba(1, 1, 1, 0.6)
                    text: "While a window is open, the dock hides. Move the pointer to the " + screen.dockSide + " edge of the screen (or tap it) to bring it back."
                }

                // The touchpad (laptops)
                Rectangle { visible: !!screen.touchpadInfo && screen.touchpadInfo.present; width: parent.width; height: 1; color: Qt.rgba(1, 1, 1, 0.12) }
                Text { visible: !!screen.touchpadInfo && screen.touchpadInfo.present; text: "Touchpad"; color: "white"; font.pixelSize: 15; font.weight: Font.DemiBold }
                Repeater {
                    model: !!screen.touchpadInfo && screen.touchpadInfo.present ? [
                        { key: "tap", label: "Tap to click", choices: [["on", "On"], ["off", "Off"]] },
                        { key: "natural", label: "Natural scrolling", choices: [["on", "On"], ["off", "Off"]] },
                        { key: "speed", label: "Pointer speed", choices: [["slow", "Slow"], ["medium", "Medium"], ["fast", "Fast"]] }
                    ] : []
                    Row {
                        spacing: 6
                        property var row: modelData
                        Text { text: modelData.label; width: 120; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
                        Repeater {
                            model: modelData.choices
                            Choice {
                                text: modelData[1]
                                selected: !!screen.touchpadInfo && screen.touchpadInfo[parent.row.key] === modelData[0]
                                onClicked: screen.setTouchpad(parent.row.key + "=" + modelData[0])
                            }
                        }
                    }
                }

                // Power
                Rectangle { width: parent.width; height: 1; color: Qt.rgba(1, 1, 1, 0.12) }
                Text { text: "Power"; color: "white"; font.pixelSize: 15; font.weight: Font.DemiBold }
                Repeater {
                    model: [
                        { key: "dim", label: "Dim after", choices: [[60, "1 min"], [300, "5 min"], [600, "10 min"], [0, "Never"]] },
                        { key: "off", label: "Screen off after", choices: [[300, "5 min"], [600, "10 min"], [1800, "30 min"], [0, "Never"]] },
                        { key: "sleep", label: "Sleep after", laptop: true, choices: [[900, "15 min"], [1800, "30 min"], [3600, "1 h"], [0, "Never"]] },
                        { key: "lid", label: "Closing the lid", laptop: true, choices: [["sleep", "Sleep"], ["nothing", "Nothing"]] }
                    ]
                    Row {
                        visible: !modelData.laptop || (!!screen.powerInfo && screen.powerInfo.laptop)
                        spacing: 6
                        property var row: modelData
                        Text { text: modelData.label; width: 120; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
                        Repeater {
                            model: modelData.choices
                            Rectangle {
                                width: cLabel.implicitWidth + 18; height: 30; radius: 10
                                color: screen.powerInfo && screen.powerInfo[parent.row.key] === modelData[0] ? Qt.rgba(1, 1, 1, 0.26) : Qt.rgba(1, 1, 1, 0.08)
                                Text { id: cLabel; anchors.centerIn: parent; text: modelData[1]; color: "white"; font.pixelSize: 13 }
                                TapHandler { onTapped: screen.setPower(parent.parent.row.key + "=" + modelData[0]) }
                            }
                        }
                    }
                }

                // The web browser
                Rectangle { width: parent.width; height: 1; color: Qt.rgba(1, 1, 1, 0.12) }
                Row {
                    spacing: 8
                    Text { text: "Web browser"; width: 120; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
                    Repeater {
                        model: [{ on: true, label: "On" }, { on: false, label: "Off" }]
                        Rectangle {
                            width: bLabel.implicitWidth + 24; height: 30; radius: 10
                            color: screen.browserInfo && screen.browserInfo.enabled === modelData.on ? Qt.rgba(1, 1, 1, 0.26) : Qt.rgba(1, 1, 1, 0.08)
                            Text { id: bLabel; anchors.centerIn: parent; text: modelData.label; color: "white"; font.pixelSize: 13 }
                            TapHandler { onTapped: screen.browser(modelData.on ? "enable" : "disable") }
                        }
                    }
                }
                Text {
                    width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 13
                    color: screen.browserError ? "#fca5a5" : Qt.rgba(1, 1, 1, 0.6)
                    text: screen.browserError || "Nothing is kept: history, sign-ins and cookies are cleared when the browser closes. Downloads are blocked."
                }

                // Updates
                Rectangle { width: parent.width; height: 1; color: Qt.rgba(1, 1, 1, 0.12) }
                Text { text: "Updates"; color: "white"; font.pixelSize: 15; font.weight: Font.DemiBold }
                Item {
                    id: upd
                    width: parent.width
                    height: updCol.implicitHeight
                    property var u: screen.updateInfo
                    property string st: u ? u.state : ""
                    Column {
                        id: updCol
                        width: parent.width
                        spacing: 8
                        Text { visible: screen.updateError !== ""; text: screen.updateError; color: "#fca5a5"; font.pixelSize: 14; width: parent.width; wrapMode: Text.Wrap }
                        Text {
                            visible: !!upd.u && upd.u.failedVersion !== "" && upd.st !== "ready"
                            width: parent.width; wrapMode: Text.Wrap; color: "#fcd34d"; font.pixelSize: 14
                            text: upd.u ? "thinOS " + upd.u.failedVersion + " didn't start on this device, so it went back to " + upd.u.current + "." : ""
                        }
                        Text {
                            width: parent.width; wrapMode: Text.Wrap; color: Qt.rgba(1, 1, 1, 0.8); font.pixelSize: 14
                            text: !upd.u ? "Checking…"
                                  : (upd.st === "downloading" && upd.u.progress < 100 ? upd.u.message + " " + upd.u.progress + "%"
                                  : (upd.u.message || "Updates are checked every few hours."))
                        }
                        Rectangle {
                            visible: upd.st === "downloading"
                            width: parent.width; height: 6; radius: 3; color: Qt.rgba(1, 1, 1, 0.12)
                            Rectangle { width: parent.width * Math.min(100, upd.u ? upd.u.progress || 0 : 0) / 100; height: parent.height; radius: 3; color: "#60a5fa" }
                        }
                        // Release builds: stable or beta. Dev builds: dev, or a test channel for an experiment (moving to
                        // one, or back, offers its build even when it isn't newer)
                        Row {
                            spacing: 8
                            property bool devBuild: !!upd.u && (upd.u.channel === "dev" || upd.u.channel === "topbar")
                            Text { text: "Channel"; width: 120; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
                            Repeater {
                                model: parent.devBuild ? [["dev", "Dev"], ["topbar", "Top bar test"]] : [["stable", "Stable"], ["beta", "Beta"]]
                                Choice {
                                    text: modelData[1]
                                    selected: !!upd.u && upd.u.channel === modelData[0]
                                    onClicked: if (!screen.updateBusy) screen.updateAction("channel&channel=" + modelData[0])
                                }
                            }
                        }
                        Row {
                            spacing: 10
                            visible: !screen.updateBusy
                            PanelButton { visible: upd.st !== "ready" && upd.st !== "available"; text: "Check now"; onClicked: screen.updateAction("check") }
                            PanelButton { visible: upd.st === "available"; text: "Download"; onClicked: screen.updateAction("install") }
                            PanelButton { visible: upd.st === "ready"; text: "Restart to update"; onClicked: screen.agent("power?action=reboot", function(b, e) { screen.updateError = e }) }
                        }
                    }
                }
            }

            // Power
            Column {
                id: powerPanel
                visible: screen.panel === "power"
                width: parent.width
                spacing: 12
                property string doing: ""
                property string error: ""
                function act(action) {
                    error = ""
                    screen.agent("power?action=" + action, function(b, e) {
                        if (e) powerPanel.error = e
                        else powerPanel.doing = action === "poweroff" ? "Shutting down…" : "Restarting…"
                    })
                }
                Text {
                    width: parent.width
                    text: powerPanel.doing || "Shut down or restart this device?"
                    color: "white"; font.pixelSize: 14; wrapMode: Text.Wrap
                }
                Text { visible: powerPanel.error !== ""; text: powerPanel.error; color: "#fca5a5"; font.pixelSize: 14; width: parent.width; wrapMode: Text.Wrap }
                // Wraps where the panel is narrow (four buttons)
                Flow {
                    visible: powerPanel.doing === ""
                    width: parent.width
                    spacing: 10
                    PanelButton { text: "Task manager"; onClicked: screen.panel = "tasks" }
                    PanelButton { text: "Shut down"; danger: true; onClicked: powerPanel.act("poweroff") }
                    PanelButton { text: "Restart"; onClicked: powerPanel.act("reboot") }
                    PanelButton { text: "Cancel"; onClicked: screen.panel = "" }
                }
            }
        }
        }
    }

    // The volume, for a moment after a volume key
    Rectangle {
        visible: screen.soundShown && !!screen.soundInfo && screen.soundInfo.control !== undefined
        z: 900
        anchors.horizontalCenter: parent.horizontalCenter
        y: screen.height * 0.72
        width: 260; height: 56; radius: 16
        color: Qt.rgba(0.08, 0.08, 0.10, 0.88)
        border.color: Qt.rgba(1, 1, 1, 0.12)
        Row {
            anchors.centerIn: parent
            spacing: 14
            Image {
                anchors.verticalCenter: parent.verticalCenter
                width: 24; height: 24; sourceSize: Qt.size(48, 48)
                source: "icons/" + (screen.soundInfo && (screen.soundInfo.muted || screen.soundInfo.volume === 0) ? "sound-muted" : "sound") + ".svg"
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 180; height: 6; radius: 3; color: Qt.rgba(1, 1, 1, 0.18)
                Rectangle {
                    height: parent.height; radius: 3; color: "white"
                    width: parent.width * (screen.soundInfo && !screen.soundInfo.muted ? screen.soundInfo.volume : 0) / 100
                }
            }
        }
    }

    // Dimmed: a dark veil over everything (on laptops the backlight goes down too)
    Rectangle {
        anchors.fill: parent
        z: 1000
        color: "black"
        opacity: screen.dimmed ? 0.55 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 600 } }
    }

    // ── the top bar: the front window's title at the left; the VPN, the network, power, and the date and time at
    // the right (their panels hang below it) ──
    // The layout (Settings › Dock › Layout): the dock alone, or a top bar (the time, sound, VPN, network and power)
    // with a smaller dock (remote desktop, the browser and settings)
    property bool topBar: !!dockInfo && dockInfo.layout === "topbar"
    property real barHeight: topBar ? 30 : 0
    function frontTitle(changed, z) {
        for (var i = 0; i < windows.count; i++) {
            var it = windowItems.itemAt(i)
            if (it && it.z === z) return windows.get(i).title || ""
        }
        return ""
    }
    Rectangle {
        id: topBarItem
        visible: screen.topBar
        width: screen.width; height: screen.barHeight
        color: Qt.rgba(0.08, 0.08, 0.10, 0.78)
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Qt.rgba(1, 1, 1, 0.08) }
        Text {
            anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter
            width: parent.width - barRight.width - 40
            elide: Text.ElideRight
            color: "white"; font.pixelSize: 13; font.weight: Font.DemiBold
            text: screen.frontTitle(screen.windowsChanged, screen.topZ) || "thinOS"
        }
        Row {
            id: barRight
            anchors.right: parent.right; anchors.rightMargin: 10; anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            Repeater {
                model: [["sound", "Sound"], ["vpn", "VPN"], ["network", "Network"], ["power", "Power"]]
                Rectangle {
                    width: 34; height: 24; radius: 6
                    anchors.verticalCenter: parent.verticalCenter
                    color: screen.panel === modelData[0] ? Qt.rgba(1, 1, 1, 0.24) : (barHover.hovered ? Qt.rgba(1, 1, 1, 0.12) : "transparent")
                    Image {
                        anchors.centerIn: parent; width: 16; height: 16; sourceSize: Qt.size(32, 32)
                        // The speaker shows when sound is off
                        source: "icons/" + (modelData[0] === "sound" && screen.soundInfo && (screen.soundInfo.muted || screen.soundInfo.volume === 0)
                                            ? "sound-muted" : modelData[0]) + ".svg"
                    }
                    HoverHandler { id: barHover }
                    TapHandler { onTapped: screen.toggle(modelData[0]) }
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData[1]
                    Accessible.onPressAction: screen.toggle(modelData[0])
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                leftPadding: 8
                color: "white"; font.pixelSize: 13; font.weight: Font.DemiBold
                text: Qt.formatDate(screen.now, "ddd d MMM") + "   " + Qt.formatTime(screen.now, "HH:mm")
            }
        }
    }

    // ── the dock ────────────────────────────────────────────────────────────
    // The edge it comes back from when it hides itself: the pointer there (or a tap, on a touch screen)
    Item {
        visible: screen.dockAutoHide
        x: screen.dockSide === "right" ? screen.width - width : 0
        y: screen.dockVertical ? screen.barHeight : screen.height - height
        width: screen.dockVertical ? 3 : screen.width
        height: screen.dockVertical ? screen.height - screen.barHeight : 3
        HoverHandler { id: edgeHover; onHoveredChanged: if (!hovered) dockHold.restart() }
        TapHandler {
            acceptedDevices: PointerDevice.TouchScreen
            onTapped: { dockHold.interval = 4000; dockHold.restart() }
        }
    }
    Rectangle {
        id: dock
        property real shownX: screen.dockSide === "left" ? 16 : screen.dockSide === "right" ? screen.width - width - 16 : (screen.width - width) / 2
        property real shownY: screen.dockVertical ? screen.barHeight + (screen.height - screen.barHeight - height) / 2 : screen.height - height - 16
        x: screen.dockShown || !screen.dockVertical ? shownX : (screen.dockSide === "left" ? -width - 8 : screen.width + 8)
        y: screen.dockShown || screen.dockVertical ? shownY : screen.height + 8
        Behavior on x { enabled: screen.dockSettled; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        Behavior on y { enabled: screen.dockSettled; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        width: screen.dockVertical ? 72 * screen.dockScale : row.width + 32 * screen.dockScale
        height: screen.dockVertical ? row.height + 32 * screen.dockScale : 72 * screen.dockScale
        HoverHandler { id: dockHover; onHoveredChanged: if (!hovered) { dockHold.interval = 700; dockHold.restart() } }
        radius: 22 * screen.dockScale
        color: Qt.rgba(0.08, 0.08, 0.10, 0.72)
        border.color: Qt.rgba(1, 1, 1, 0.12)
        border.width: 1

        // One row, or one column at the side of the screen
        Grid {
            id: row
            anchors.centerIn: parent
            spacing: 10 * screen.dockScale
            columns: screen.dockVertical ? 1 : 100
            horizontalItemAlignment: Grid.AlignHCenter
            verticalItemAlignment: Grid.AlignVCenter

            Repeater {
                model: [
                    { icon: "connect", panel: "connect", label: "Remote desktop" }
                ].concat(screen.browserInfo && screen.browserInfo.enabled ? [{ icon: "browser", panel: "", label: "Web browser" }] : []).concat(
                    // With the top bar, the VPN and network are there
                    screen.topBar ? [] : [{ icon: "vpn", panel: "vpn", label: "VPN" }, { icon: "network", panel: "network", label: "Network" }]
                ).concat([
                    { icon: "settings", panel: "settings", label: "Settings" }
                ])
                delegate: DockButton {
                    icon: modelData.icon; label: modelData.label
                    open: modelData.panel !== "" && screen.panel === modelData.panel
                    badge: modelData.panel === "settings" && !!screen.updateInfo && screen.updateInfo.state === "ready"
                    // The browser's windows: a dot when it's open, and how many when more than one
                    // and the remote desktops'
                    windowCount: modelData.icon === "browser" ? screen.windowsOf("browser", screen.windowsChanged).length
                                 : modelData.icon === "connect" ? screen.remoteWindowCount(screen.windowsChanged) : 0
                    onActivated: {
                        if (modelData.panel !== "") { screen.toggle(modelData.panel); return }
                        // The browser: not open → open it; one window → bring it forward; several → choose one
                        var w = screen.windowsOf("browser", screen.windowsChanged)
                        if (w.length === 0) { screen.panel = ""; screen.browser("open") }
                        else if (w.length === 1) { screen.panel = ""; screen.raiseWindow(w[0]) }
                        else screen.toggle("windows")
                    }
                }
            }

            // Without the top bar: the time and date, and power, in the dock
            Rectangle {
                visible: !screen.topBar
                width: screen.dockVertical ? 40 * screen.dockScale : 1; height: screen.dockVertical ? 1 : 40 * screen.dockScale
                color: Qt.rgba(1, 1, 1, 0.18)
            }

            // The time and date (in the zone from Settings › Time); in a side dock's narrow column they shrink to fit
            Column {
                visible: !screen.topBar
                width: (screen.dockVertical ? 62 : 96) * screen.dockScale
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    fontSizeMode: Text.HorizontalFit; minimumPixelSize: 9
                    color: "white"
                    font.pixelSize: 20 * screen.dockScale
                    font.weight: Font.DemiBold
                    text: Qt.formatTime(screen.now, "HH:mm")
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    fontSizeMode: Text.HorizontalFit; minimumPixelSize: 7
                    color: Qt.rgba(1, 1, 1, 0.7)
                    font.pixelSize: 12 * screen.dockScale
                    text: Qt.formatDate(screen.now, screen.dockVertical ? "d MMM" : "ddd d MMM")
                }
            }

            DockButton {
                visible: !screen.topBar
                icon: "power"; label: "Power"
                open: screen.panel === "power"
                onActivated: screen.toggle("power")
            }
        }
    }

    // ── pieces (self-contained: they reach the rest through signals) ──────────
    component DockButton: Item {
        id: btn
        property string icon
        property string label
        property bool open: false
        property bool badge: false   // a dot: something's waiting (an update ready to install)
        property int windowCount: 0  // an app's open windows: a line under the button, and the number when more than one
        signal activated()
        width: 56 * screen.dockScale; height: 56 * screen.dockScale
        Rectangle {
            anchors.fill: parent
            radius: 16 * screen.dockScale
            color: btn.open ? Qt.rgba(1, 1, 1, 0.26) : (hover.hovered ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.06))
        }
        Image {
            anchors.centerIn: parent
            width: 28 * screen.dockScale; height: 28 * screen.dockScale
            sourceSize: Qt.size(56, 56)
            source: "icons/" + btn.icon + ".svg"
        }
        Rectangle {
            visible: btn.windowCount > 0
            width: btn.windowCount > 1 ? 18 : 6; height: 6; radius: 3
            anchors.horizontalCenter: parent.horizontalCenter; anchors.bottom: parent.bottom; anchors.bottomMargin: 3
            color: Qt.rgba(1, 1, 1, 0.85)
        }
        Text {
            visible: btn.windowCount > 1
            text: btn.windowCount
            anchors.top: parent.top; anchors.right: parent.right; anchors.margins: 4
            color: "white"; font.pixelSize: 11; font.weight: Font.DemiBold
        }
        Rectangle {
            visible: btn.badge
            width: 12; height: 12; radius: 6
            anchors.top: parent.top; anchors.right: parent.right; anchors.margins: 6
            color: "#60a5fa"; border.color: Qt.rgba(0.08, 0.08, 0.10, 1); border.width: 2
        }
        HoverHandler { id: hover }
        TapHandler { onTapped: btn.activated() }
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.onPressAction: btn.activated()
    }

    // The volume, mute and output (Settings › Sound and the top bar's sound panel)
    component SoundControls: Column {
        spacing: 8
        Text {
            visible: !!screen.soundInfo && screen.soundInfo.control === undefined
            text: "No sound device was found."; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14
        }
        Row {
            visible: !!screen.soundInfo && screen.soundInfo.control !== undefined
            spacing: 12
            Text { text: "Volume"; width: 120; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
            // Dragged or tapped; the level is sent when let go
            Item {
                id: volSlider
                width: 140; height: 30
                property real shown: screen.soundInfo && screen.soundInfo.volume !== undefined ? screen.soundInfo.volume : 0
                property bool dragging: false
                property real dragValue: 0
                property real value: dragging ? dragValue : shown
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width; height: 6; radius: 3; color: Qt.rgba(1, 1, 1, 0.18)
                    Rectangle { height: parent.height; radius: 3; color: "#60a5fa"; width: parent.width * volSlider.value / 100 }
                }
                Rectangle {
                    width: 16; height: 16; radius: 8; color: "white"
                    anchors.verticalCenter: parent.verticalCenter
                    x: (volSlider.width - width) * volSlider.value / 100
                }
                MouseArea {
                    anchors.fill: parent
                    preventStealing: true
                    function at(mx) { return Math.round(Math.max(0, Math.min(100, mx / width * 100))) }
                    onPressed: (m) => { volSlider.dragging = true; volSlider.dragValue = at(m.x) }
                    onPositionChanged: (m) => { volSlider.dragValue = at(m.x) }
                    onReleased: { screen.sound("set&volume=" + volSlider.dragValue, false); volSlider.dragging = false }
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Math.round(volSlider.value) + "%"; color: "white"; font.pixelSize: 14; width: 40
            }
            Choice {
                anchors.verticalCenter: parent.verticalCenter
                text: screen.soundInfo && screen.soundInfo.muted ? "Unmute" : "Mute"
                selected: !!screen.soundInfo && screen.soundInfo.muted === true
                onClicked: screen.sound("set&mute=toggle", false)
            }
        }
        Row {
            visible: !!screen.soundInfo && !!screen.soundInfo.cards && screen.soundInfo.cards.length > 1
            spacing: 6
            Text { text: "Output"; width: 120; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
            Repeater {
                model: screen.soundInfo && screen.soundInfo.cards ? screen.soundInfo.cards : []
                Choice {
                    text: modelData.name.replace(/^HDA (Intel|ATI|NVidia) /, "")
                    selected: screen.soundInfo.card === modelData.id
                    onClicked: screen.sound("set&card=" + modelData.id, false)
                }
            }
        }

    }

    // A text box (a placeholder while empty)
    component TextBox: Rectangle {
        id: tb
        property alias text: tbInput.text
        property string placeholder
        property bool password: false
        signal accepted()
        function focusInput() { tbInput.forceActiveFocus() }
        width: 200; height: 36; radius: 10; color: Qt.rgba(1, 1, 1, 0.10)
        border.color: tbInput.activeFocus ? "#60a5fa" : Qt.rgba(1, 1, 1, 0.2)
        TextInput {
            id: tbInput
            anchors.fill: parent; anchors.margins: 10
            echoMode: tb.password ? TextInput.Password : TextInput.Normal
            color: "white"; font.pixelSize: 14; clip: true
            // Tab goes to the next box, and what's there is selected, ready to be typed over
            activeFocusOnTab: true
            onActiveFocusChanged: if (activeFocus) selectAll()
            onAccepted: tb.accepted()
            Text { visible: !tbInput.text; text: tb.placeholder; color: Qt.rgba(1, 1, 1, 0.4); font.pixelSize: 14 }
        }
        TapHandler { onTapped: tbInput.forceActiveFocus() }
    }
    // A label, then what's given (a text box) on the same line
    component LabelledBox: Row {
        id: lb
        property string label
        width: parent ? parent.width : 0
        spacing: 12
        Text { width: 120; text: lb.label; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
    }

    // One of a few choices (Settings rows, the remote desktop form)
    component Choice: Rectangle {
        id: ch
        property string text
        property bool selected: false
        signal clicked()
        width: chLabel.implicitWidth + 18; height: 30; radius: 10
        color: selected ? Qt.rgba(1, 1, 1, 0.26) : Qt.rgba(1, 1, 1, 0.08)
        Text { id: chLabel; anchors.centerIn: parent; text: ch.text; color: "white"; font.pixelSize: 13 }
        TapHandler { onTapped: ch.clicked() }
        Accessible.role: Accessible.Button
        Accessible.name: text
        Accessible.onPressAction: ch.clicked()
    }

    // A label and its value on one line
    component Field: Row {
        id: field
        property string label
        property string value
        width: parent ? parent.width : 0
        spacing: 12
        Text { width: 120; text: field.label; color: Qt.rgba(1, 1, 1, 0.6); font.pixelSize: 14 }
        Text { width: field.width - 132; text: field.value; color: "white"; font.pixelSize: 14; wrapMode: Text.Wrap }
    }

    component PanelButton: Rectangle {
        id: pb
        property string text
        property bool danger: false
        signal clicked()
        width: label.implicitWidth + 32; height: 40
        radius: 12
        color: danger ? (pbHover.hovered ? "#c2410c" : "#9a3412") : (pbHover.hovered ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(1, 1, 1, 0.12))
        Text { id: label; anchors.centerIn: parent; text: pb.text; color: "white"; font.pixelSize: 14; font.weight: Font.DemiBold }
        HoverHandler { id: pbHover }
        TapHandler { onTapped: pb.clicked() }
        Accessible.role: Accessible.Button
        Accessible.name: text
        Accessible.onPressAction: pb.clicked()
    }
}
