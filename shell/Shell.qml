// thinOS's shell: the Wayland compositor and the desktop in one (docs/roadmap.md, M2). Run full screen on the
// GPU (Qt's eglfs platform) by the thinos-shell service. App windows (xdg-shell) appear above the wallpaper;
// the dock along the bottom opens panels for remote desktop, VPN, the network, settings and power. What the shell
// can't do as an unprivileged user (device details, shutting down) it asks the thinOS agent for (agent/).
import QtQuick
import QtQuick.Window
import QtWayland.Compositor
import QtWayland.Compositor.XdgShell

Window {
    id: screen
    visible: true
    visibility: Window.FullScreen
    color: "#101014"
    title: "thinOS"

    // ── the agent (127.0.0.1:8173; the token is readable only by this user) ──
    property string agentToken: ""

    function agent(path, done) {
        if (!agentToken) { done(null, "The thinOS agent isn't ready yet"); return }
        var x = new XMLHttpRequest()
        x.onreadystatechange = function() {
            if (x.readyState !== XMLHttpRequest.DONE) return
            var body = null
            try { body = JSON.parse(x.responseText) } catch (e) {}
            if (x.status >= 200 && x.status < 300) done(body, "")
            else done(null, body && body.error ? body.error : "The thinOS agent didn't answer (" + x.status + ")")
        }
        x.open("GET", "http://127.0.0.1:8173/cgi-bin/" + path + (path.indexOf("?") < 0 ? "?" : "&") + "token=" + agentToken)
        x.send()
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
        socketName: "wayland-0"

        WaylandOutput {
            sizeFollowsWindow: true
            window: screen
        }

        XdgShell {
            onToplevelCreated: (toplevel, xdgSurface) => windows.append({ shellSurface: xdgSurface, title: "" })
        }
        XdgDecorationManagerV1 { preferredMode: XdgToplevel.ServerSideDecoration }
    }

    ListModel { id: windows }

    // ── the desktop ─────────────────────────────────────────────────────────
    Image {
        id: wallpaper
        anchors.fill: parent
        source: "file:///usr/share/thinos/wallpapers/ember-light.webp"
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
    }

    // App windows, full screen above the dock's area (thin clients run one thing at a time)
    Repeater {
        model: windows
        delegate: ShellSurfaceItem {
            shellSurface: model.shellSurface
            x: 0; y: 0
            width: screen.width; height: screen.height - dock.height - 24
            onSurfaceDestroyed: windows.remove(index)
            Component.onCompleted: shellSurface.toplevel.sendFullscreen(Qt.size(width, height))
        }
    }

    // ── panels ──────────────────────────────────────────────────────────────
    // The open panel's name ("" when none): one at a time, above the dock
    property string panel: ""
    function toggle(name) { panel = (panel === name) ? "" : name }
    onPanelChanged: {
        if (panel === "network") refreshNetwork()
        if (panel === "settings") refreshAbout()
        if (panel === "power") { powerPanel.doing = ""; powerPanel.error = "" }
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
    function refreshNetwork() { agent("network", function(b, e) { networkInfo = b; networkError = e }) }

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
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: dock.top
        anchors.bottomMargin: 12
        width: Math.min(460, screen.width - 32)
        height: content.implicitHeight + 40
        radius: 18
        color: Qt.rgba(0.08, 0.08, 0.10, 0.88)
        border.color: Qt.rgba(1, 1, 1, 0.12)
        border.width: 1
        // Clicks inside stay inside
        MouseArea { anchors.fill: parent }

        Column {
            id: content
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 20
            spacing: 12

            Text {
                text: ({ connect: "Remote desktop", vpn: "VPN", network: "Network", settings: "About this device", power: "Power" })[screen.panel] || ""
                color: "white"
                font.pixelSize: 18
                font.weight: Font.DemiBold
            }

            // Remote desktop and VPN: the next release (M3)
            Text {
                visible: screen.panel === "connect" || screen.panel === "vpn"
                width: parent.width
                wrapMode: Text.WordWrap
                color: Qt.rgba(1, 1, 1, 0.8)
                font.pixelSize: 14
                text: screen.panel === "connect"
                      ? "Connecting to a remote desktop (RDP and SPICE, full screen, with sound and USB) comes in the next thinOS release."
                      : "Connecting through a VPN (WireGuard) before the remote desktop comes in the next thinOS release."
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
                Row {
                    visible: powerPanel.doing === ""
                    spacing: 10
                    PanelButton { text: "Shut down"; danger: true; onClicked: powerPanel.act("poweroff") }
                    PanelButton { text: "Restart"; onClicked: powerPanel.act("reboot") }
                    PanelButton { text: "Cancel"; onClicked: screen.panel = "" }
                }
            }
        }
    }

    // ── the dock ────────────────────────────────────────────────────────────
    Rectangle {
        id: dock
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 16
        height: 72
        width: row.width + 32
        radius: 22
        color: Qt.rgba(0.08, 0.08, 0.10, 0.72)
        border.color: Qt.rgba(1, 1, 1, 0.12)
        border.width: 1

        Row {
            id: row
            anchors.centerIn: parent
            spacing: 10

            Repeater {
                model: [
                    { icon: "connect", panel: "connect", label: "Remote desktop" },
                    { icon: "vpn", panel: "vpn", label: "VPN" },
                    { icon: "network", panel: "network", label: "Network" },
                    { icon: "settings", panel: "settings", label: "Settings" }
                ]
                delegate: DockButton {
                    icon: modelData.icon; label: modelData.label
                    open: screen.panel === modelData.panel
                    onActivated: screen.toggle(modelData.panel)
                }
            }

            Rectangle { width: 1; height: 40; anchors.verticalCenter: parent.verticalCenter; color: Qt.rgba(1, 1, 1, 0.18) }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: 96
                Text {
                    id: clock
                    anchors.horizontalCenter: parent.horizontalCenter
                    color: "white"
                    font.pixelSize: 20
                    font.weight: Font.DemiBold
                    text: Qt.formatTime(new Date(), "HH:mm")
                }
                Text {
                    id: date
                    anchors.horizontalCenter: parent.horizontalCenter
                    color: Qt.rgba(1, 1, 1, 0.7)
                    font.pixelSize: 12
                    text: Qt.formatDate(new Date(), "ddd d MMM")
                }
                Timer {
                    interval: 10000; running: true; repeat: true
                    onTriggered: { clock.text = Qt.formatTime(new Date(), "HH:mm"); date.text = Qt.formatDate(new Date(), "ddd d MMM") }
                }
            }

            DockButton {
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
        signal activated()
        width: 56; height: 56
        Rectangle {
            anchors.fill: parent
            radius: 16
            color: btn.open ? Qt.rgba(1, 1, 1, 0.26) : (hover.hovered ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.06))
        }
        Image {
            anchors.centerIn: parent
            width: 28; height: 28
            sourceSize: Qt.size(56, 56)
            source: "icons/" + btn.icon + ".svg"
        }
        HoverHandler { id: hover }
        TapHandler { onTapped: btn.activated() }
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.onPressAction: btn.activated()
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
