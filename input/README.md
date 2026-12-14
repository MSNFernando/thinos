# Input: touchpads and scrolling

`thinos-input.c` and `thinos-wayland.c` build one small library, `/usr/lib/thinos/libthinos-input.so`, that the shell
loads first (`LD_PRELOAD`, build/thinos-shell). It fixes three things Qt and QtWayland don't do for a compositor on
eglfs:

- **Touchpad scrolling reached nothing.** Qt's libinput handler takes only mouse-wheel scrolling
  (`LIBINPUT_EVENT_POINTER_SCROLL_WHEEL`); two-finger scrolling (`SCROLL_FINGER`) and a trackpoint's
  (`SCROLL_CONTINUOUS`) are shown to it as wheel events, a finger's pixel a page's pixel.
- **Touchpad settings** (Settings › Touchpad, `/data/thinos/touchpad.conf`, the agent's `touchpad` handler): tap to
  click (on), natural scrolling (off), pointer speed (medium). libinput leaves tapping off and Qt never configures
  devices; the shim does when a touchpad appears and whenever the file changes.
- **No app scrolled** (not even with a mouse wheel in the browser). QtWayland offers `wl_seat` at version 4 and never
  sends `wl_pointer.frame`; Chromium acts on scrolling only at a frame. The shim offers `wl_seat` at version 5 and
  follows every pointer event to a version 5 pointer with a frame. (QtWayland carries its own copies of the protocol
  interfaces: they're matched by name.)

`test-touchpad.c` (debug images only, with `uinput`): a virtual laptop touchpad for QEMU tests; `test-touchpad
scroll-down|scroll-up|tap|move` does one gesture.
