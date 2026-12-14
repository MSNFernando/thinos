/*
 * The shim's Wayland half (input/README.md), between QtWayland's compositor and libwayland-server:
 *
 * QtWayland 6 offers wl_seat at version 4 and never sends wl_pointer.frame (version 5). Chromium gathers scrolling
 * into a frame and acts on it only when the frame event comes, so no mouse wheel or touchpad scrolled anything in
 * the browser. Here wl_seat is offered at version 5, and every pointer event QtWayland sends (enter, leave, motion,
 * button, axis) to a version 5 pointer is followed by a frame, as the protocol asks.
 *
 * QtWayland sends events with the variadic wl_resource_post_event, which can't pass its arguments on: they're read
 * here by the event's signature (as libwayland itself does) and sent with wl_resource_post_event_array.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdarg.h>
#include <string.h>
#include <wayland-server-core.h>
#include <wayland-server-protocol.h>

/* libwayland's own limit on an event's arguments (WL_CLOSURE_MAX_ARGS, private to it) */
#define MAX_ARGS 20

/* The start of libwayland's struct wl_resource (its wl_object, unchanged since 1.0): the interface sent on */
struct object_head {
    const struct wl_interface *interface;
    const void *implementation;
    uint32_t id;
};

static void (*real_post_array)(struct wl_resource *, uint32_t, union wl_argument *);
static struct wl_global *(*real_global_create)(struct wl_display *, const struct wl_interface *, int, void *,
                                               wl_global_bind_func_t);

static void load(void)
{
    if (!real_post_array) {
        real_post_array = dlsym(RTLD_NEXT, "wl_resource_post_event_array");
        real_global_create = dlsym(RTLD_NEXT, "wl_global_create");
    }
}

struct wl_global *wl_global_create(struct wl_display *display, const struct wl_interface *interface, int version,
                                   void *data, wl_global_bind_func_t bind)
{
    load();
    /* By name: QtWayland carries its own copies of the interfaces, so their addresses aren't libwayland's */
    if (interface && !strcmp(interface->name, "wl_seat") && version < 5)
        version = 5;
    return real_global_create(display, interface, version, data, bind);
}

void wl_resource_post_event(struct wl_resource *resource, uint32_t opcode, ...)
{
    load();
    const struct wl_interface *iface = ((struct object_head *)resource)->interface;
    union wl_argument args[MAX_ARGS];
    int n = 0;
    va_list ap;
    va_start(ap, opcode);
    if (iface && (int)opcode < iface->event_count) {
        for (const char *s = iface->events[opcode].signature; *s && n < MAX_ARGS; s++) {
            switch (*s) {
            case 'i': args[n++].i = va_arg(ap, int32_t); break;
            case 'u': args[n++].u = va_arg(ap, uint32_t); break;
            case 'f': args[n++].f = va_arg(ap, wl_fixed_t); break;
            case 's': args[n++].s = va_arg(ap, const char *); break;
            case 'o': args[n++].o = va_arg(ap, struct wl_object *); break;
            case 'n': args[n++].o = va_arg(ap, struct wl_object *); break;
            case 'a': args[n++].a = va_arg(ap, struct wl_array *); break;
            case 'h': args[n++].h = va_arg(ap, int32_t); break;
            default: break;   /* '?' (nullable) and the version number before the types */
            }
        }
    }
    va_end(ap);
    real_post_array(resource, opcode, args);

    if (iface && !strcmp(iface->name, "wl_pointer") && opcode <= WL_POINTER_AXIS
        && wl_resource_get_version(resource) >= WL_POINTER_FRAME_SINCE_VERSION)
        real_post_array(resource, WL_POINTER_FRAME, NULL);
}
