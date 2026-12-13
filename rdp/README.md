# Remote desktops (RDP)

thinOS Connect's reason for being: the Remote desktop panel (the dock's first button) lists the computers this
device connects to, and opens each in a window of its own.

- **Client:** FreeRDP 3's SDL client (`sdl-freerdp3`, Alpine's `freerdp`), on the shell's Wayland display as the
  unprivileged user `rdp` (groups `wayland`, `video`, `audio`). One session per saved computer; several can be open
  at once and are switched between in the panel or the dock.
- **The window** fills the room the shell gives windows (all of the screen when the dock hides itself), and the
  remote desktop follows its size (`/dynamic-resolution`). Sound plays through ALSA; the clipboard is shared.
- **Saved computers** (`/data/thinos/connections.json`, through the agent's `rdp` handler): a name, the computer's
  name or address, the port (3389), and the user name and domain. **Passwords are never saved**: one is typed at
  each connection and goes to FreeRDP on standard input (`/args-from:stdin`), never on a command line.
- **Certificates:** a computer's certificate is accepted the first time (`/cert:tofu`) and kept in `/data/rdp`. If
  it changes, the connection is refused and the panel says so; "Trust its new certificate" forgets the old one.
- **Errors** (a wrong password, a computer that can't be reached, a changed certificate) come from FreeRDP's output
  (`/run/thinos-rdp/ID.log`, root only) and show under the computer in the panel, which opens again when a
  connection fails.
- `rdp-session start ID` / `stop ID` (run by the agent) start and end a session; `stop` ends its process group.

Later: SPICE (vBase's own consoles), USB redirection, several monitors, a broker (vBase Workspaces) that hands out
the connection list, and starting straight into a computer at boot (kiosk mode).
