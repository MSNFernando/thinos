# Remote desktops (RDP and SPICE)

thinOS Connect's reason for being: the Remote desktop panel (the dock's first button) lists the computers this
device connects to, and opens each in a window of its own.

- **Clients**, run on the shell's Wayland display as the unprivileged user `remote` (groups `wayland`, `video`,
  `audio`), one session per saved computer; several can be open at once and are switched between in the panel or
  the dock:
  - **RDP** (Windows Remote Desktop, xrdp): FreeRDP 3's SDL client (`sdl-freerdp3`, Alpine's `freerdp`).
  - **SPICE** (virtual machine consoles: QEMU/KVM, Proxmox, oVirt): virt-viewer's `remote-viewer` (GTK, spice-gtk).
- **The window** fills the room the shell gives windows (all of the screen when the dock hides itself), and the
  remote desktop follows its size (FreeRDP's `/dynamic-resolution`; remote-viewer's `--auto-resize=always`, which
  needs the SPICE agent in the virtual machine). Sound plays through ALSA (GStreamer's `alsasink` for SPICE); RDP
  shares the clipboard.
- **The shell knows a session's windows** by its client's process ID: `remote-session` records it
  (`/run/thinos-remote/ID.client`), the agent's status passes it on, and the shell compares it with each Wayland
  client's own.
- **Saved computers** (`/data/thinos/connections.json`, through the agent's `remote` handler): the protocol, a name,
  the computer's name or address and port (3389 for RDP, 5900 for SPICE); for RDP the user name and domain, for
  SPICE whether it's encrypted (TLS). **Passwords are never saved**: one is typed at each connection. FreeRDP gets it
  on standard input (`/args-from:stdin`); remote-viewer reads it from a connection file only the user `remote` can
  read, which it deletes once read (`delete-this-file`). Neither puts it on a command line.
- **Certificates:** RDP: a computer's certificate is accepted the first time (`/cert:tofu`) and kept in
  `/data/remote`. If it changes, the connection is refused and the panel says so; "Trust its new certificate" forgets
  the old one. SPICE with TLS: the server's certificate must be from an authority in the system's store. SPICE
  without TLS is not encrypted, and the panel says so.
- **Errors** (a wrong password, a computer that can't be reached, a certificate) come from the client's output
  (`/run/thinos-remote/ID.log`, root only) and show under the computer in the panel, which opens again when a
  connection fails.
- `remote-session start ID` / `stop ID` (run by the agent) start and end a session; `stop` ends its process group.
- 0.2.7 called all of this `rdp` (user, handler, `/data/rdp`): saved computers without a protocol are RDP, and
  FreeRDP's certificates move from `/data/rdp` to `/data/remote` at the first session.

Later: SPICE connection files from a broker (`.vv`: Proxmox, oVirt, vBase Workspaces) with their own CA, USB
redirection, several monitors, and starting straight into a computer at boot (kiosk mode).
