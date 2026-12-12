// thinOS's shell: the Wayland compositor and the desktop in one (docs/roadmap.md, M2). Run full screen on the
// GPU (Qt's eglfs platform) by the thinos-shell service. App windows (xdg-shell) appear above the wallpaper;
// the dock along the bottom lists the apps, the running windows, the network and the clock.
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
                    { icon: "connect", label: "Remote desktop" },
                    { icon: "vpn", label: "VPN" },
                    { icon: "network", label: "Network" },
                    { icon: "settings", label: "Settings" }
                ]
                delegate: DockButton { icon: modelData.icon; label: modelData.label }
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

            DockButton { icon: "power"; label: "Power" }
        }
    }

    component DockButton: Item {
        property string icon
        property string label
        width: 56; height: 56
        Rectangle {
            anchors.fill: parent
            radius: 16
            color: hover.hovered ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.06)
        }
        Image {
            anchors.centerIn: parent
            width: 28; height: 28
            sourceSize: Qt.size(56, 56)
            source: "icons/" + parent.icon + ".svg"
        }
        HoverHandler { id: hover }
        Accessible.role: Accessible.Button
        Accessible.name: label
    }
}
