/*
 * thinOS's input shim (input/README.md), loaded into the shell (LD_PRELOAD) between Qt and libinput:
 *
 * - Touchpad scrolling: Qt's eglfs input handler (built with libinput's high-resolution wheel support) takes only
 *   LIBINPUT_EVENT_POINTER_SCROLL_WHEEL, so two-finger scrolling on a touchpad (SCROLL_FINGER) and continuous
 *   scrolling (SCROLL_CONTINUOUS, a trackpoint's middle button) never reached anything. Those events are shown to Qt
 *   as wheel events, with their distance given in the wheel's units (v120: 120 to a 15-degree notch).
 * - Touchpad settings (Settings › Touchpad; /data/thinos/touchpad.conf, written by the agent): tap to click (on
 *   unless set off), natural scrolling (off unless set on), pointer speed (slow, medium or fast). libinput leaves
 *   tapping off and Qt never changes a device's configuration. Read when a touchpad appears and again whenever the
 *   file changes (checked at most once a second).
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <libinput.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

#define CONF "/data/thinos/touchpad.conf"
#define MAX_PADS 8

static struct libinput_event *(*real_get_event)(struct libinput *);
static enum libinput_event_type (*real_get_type)(struct libinput_event *);
static double (*real_v120)(struct libinput_event_pointer *, enum libinput_pointer_axis);

static struct libinput_device *pads[MAX_PADS];
static int npads;
static int tap = 1, natural = 0;
static double speed = 0;
static time_t conf_mtime = -1, last_check;

static void load(void)
{
    if (!real_get_event) {
        real_get_event = dlsym(RTLD_NEXT, "libinput_get_event");
        real_get_type = dlsym(RTLD_NEXT, "libinput_event_get_type");
        real_v120 = dlsym(RTLD_NEXT, "libinput_event_pointer_get_scroll_value_v120");
    }
}

/* The settings file: tap=on|off, natural=on|off, speed=slow|medium|fast. Returns 1 when it changed. */
static int read_conf(void)
{
    struct stat st;
    time_t m = stat(CONF, &st) == 0 ? st.st_mtime : 0;
    if (m == conf_mtime)
        return 0;
    conf_mtime = m;
    tap = 1; natural = 0; speed = 0;
    FILE *f = fopen(CONF, "r");
    if (!f)
        return 1;
    char line[64];
    while (fgets(line, sizeof line, f)) {
        line[strcspn(line, "\n")] = 0;
        if (!strcmp(line, "tap=off")) tap = 0;
        else if (!strcmp(line, "tap=on")) tap = 1;
        else if (!strcmp(line, "natural=on")) natural = 1;
        else if (!strcmp(line, "natural=off")) natural = 0;
        else if (!strcmp(line, "speed=slow")) speed = -0.5;
        else if (!strcmp(line, "speed=fast")) speed = 0.5;
        else if (!strcmp(line, "speed=medium")) speed = 0;
    }
    fclose(f);
    return 1;
}

static void configure(struct libinput_device *d)
{
    if (libinput_device_config_tap_get_finger_count(d) > 0) {
        libinput_device_config_tap_set_enabled(d, tap ? LIBINPUT_CONFIG_TAP_ENABLED : LIBINPUT_CONFIG_TAP_DISABLED);
        libinput_device_config_tap_set_drag_enabled(d, LIBINPUT_CONFIG_DRAG_ENABLED);
    }
    if (libinput_device_config_scroll_get_methods(d) & LIBINPUT_CONFIG_SCROLL_2FG)
        libinput_device_config_scroll_set_method(d, LIBINPUT_CONFIG_SCROLL_2FG);
    if (libinput_device_config_scroll_has_natural_scroll(d))
        libinput_device_config_scroll_set_natural_scroll_enabled(d, natural);
    if (libinput_device_config_accel_is_available(d))
        libinput_device_config_accel_set_speed(d, speed);
    if (libinput_device_config_dwt_is_available(d))
        libinput_device_config_dwt_set_enabled(d, LIBINPUT_CONFIG_DWT_ENABLED);
}

static int is_touchpad(struct libinput_device *d)
{
    return libinput_device_config_tap_get_finger_count(d) > 0;
}

struct libinput_event *libinput_get_event(struct libinput *li)
{
    load();
    struct libinput_event *ev = real_get_event(li);
    time_t now = time(NULL);
    if (now != last_check) {
        last_check = now;
        if (read_conf())
            for (int i = 0; i < npads; i++)
                configure(pads[i]);
    }
    if (!ev)
        return ev;
    enum libinput_event_type t = real_get_type(ev);
    struct libinput_device *d = libinput_event_get_device(ev);
    if (t == LIBINPUT_EVENT_DEVICE_ADDED && is_touchpad(d) && npads < MAX_PADS) {
        pads[npads++] = libinput_device_ref(d);
        configure(d);
    } else if (t == LIBINPUT_EVENT_DEVICE_REMOVED) {
        for (int i = 0; i < npads; i++)
            if (pads[i] == d) {
                libinput_device_unref(pads[i]);
                pads[i] = pads[--npads];
                break;
            }
    }
    return ev;
}

enum libinput_event_type libinput_event_get_type(struct libinput_event *ev)
{
    load();
    enum libinput_event_type t = real_get_type(ev);
    if (t == LIBINPUT_EVENT_POINTER_SCROLL_FINGER || t == LIBINPUT_EVENT_POINTER_SCROLL_CONTINUOUS)
        return LIBINPUT_EVENT_POINTER_SCROLL_WHEEL;
    return t;
}

double libinput_event_pointer_get_scroll_value_v120(struct libinput_event_pointer *e, enum libinput_pointer_axis axis)
{
    load();
    enum libinput_event_type t = real_get_type(libinput_event_pointer_get_base_event(e));
    if (t == LIBINPUT_EVENT_POINTER_SCROLL_FINGER || t == LIBINPUT_EVENT_POINTER_SCROLL_CONTINUOUS)
        /* Finger and continuous scrolling come in about the pointer's units (pixels). Qt passes v120 on as an angle
           and QtWayland sends apps an angle / 12 as pixels: 12 keeps a finger's pixel a page's pixel */
        return libinput_event_pointer_get_scroll_value(e, axis) * 12;
    return real_v120(e, axis);
}
