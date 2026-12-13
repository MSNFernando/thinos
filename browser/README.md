# The web browser (thinOS Connect)

Chromium, for a quick search or a website without signing in to a remote desktop (owner, 2026-12-14).
Nothing is kept: when the browser closes, everything it saw is gone.

- **`policy.json`** is installed as `/etc/chromium/policies/managed/thinos.json` (in the read-only system,
  so nobody at the device can change it). `ForceEphemeralProfiles`; no browser sign-in, sync, other people or
  guests; no incognito (everything is already forgotten); no saved passwords or autofill; downloads blocked
  (there's nowhere to keep a file); no printing (no printers yet); no developer tools or extensions; no
  camera, microphone, screen sharing, notifications or location.
- **`browser-session`** (run as root by the agent, `agent/cgi-bin/browser`) gives Chromium a fresh home in memory
  (`/run/browser`), runs it as the user `browser` on the shell's Wayland display, and deletes the home when it
  exits. The shell's display socket is in `/run/thinos-display`, shared with the group `wayland` that the
  `browser` user is in; the shell's own runtime folder (`/run/thinos`, with the agent's token) stays private to it.
- **On or off** in Settings (`/data/thinos/browser.conf`, `enabled=1` or `0`; on by default). Off hides the dock
  button, refuses to start the browser, and closes one that's open. Later set from fleet control.
- **Windows:** each Chromium window is maximized above the dock; a dialog that belongs to one opens at its own
  size, centred. The dock's Browser button lists the open windows to bring one forward, and opens another
  (`browser-session new`: Chromium hands it to the running browser).
