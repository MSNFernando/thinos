/*
 * A virtual touchpad for testing (debug images only; input/README.md): made through uinput, so libinput sees a
 * multitouch touchpad as it would a laptop's, then does one gesture and goes away.
 *   test-touchpad scroll-down|scroll-up   two fingers moving down or up 45 mm
 *   test-touchpad tap                     one finger tapping
 *   test-touchpad move                    one finger moving right (the pointer follows)
 */
#include <fcntl.h>
#include <linux/uinput.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

static int fd;

static void emit(int type, int code, int value)
{
    struct input_event e = { .type = type, .code = code, .value = value };
    if (write(fd, &e, sizeof e) != sizeof e)
        perror("write");
}
static void sync_(void) { emit(EV_SYN, SYN_REPORT, 0); usleep(12000); }

static void absinfo(int code, int max, int res)
{
    struct uinput_abs_setup a = { .code = code, .absinfo = { .minimum = 0, .maximum = max, .resolution = res } };
    ioctl(fd, UI_ABS_SETUP, &a);
}

static void finger(int slot, int id, int x, int y)
{
    emit(EV_ABS, ABS_MT_SLOT, slot);
    emit(EV_ABS, ABS_MT_TRACKING_ID, id);
    if (id >= 0) {
        emit(EV_ABS, ABS_MT_POSITION_X, x);
        emit(EV_ABS, ABS_MT_POSITION_Y, y);
    }
}

int main(int argc, char **argv)
{
    const char *what = argc > 1 ? argv[1] : "scroll-down";
    fd = open("/dev/uinput", O_WRONLY | O_NONBLOCK);
    if (fd < 0) { perror("/dev/uinput"); return 1; }
    ioctl(fd, UI_SET_EVBIT, EV_KEY);
    ioctl(fd, UI_SET_EVBIT, EV_ABS);
    ioctl(fd, UI_SET_EVBIT, EV_SYN);
    int keys[] = { BTN_LEFT, BTN_TOUCH, BTN_TOOL_FINGER, BTN_TOOL_DOUBLETAP, BTN_TOOL_TRIPLETAP };
    for (unsigned i = 0; i < sizeof keys / sizeof *keys; i++)
        ioctl(fd, UI_SET_KEYBIT, keys[i]);
    int abs[] = { ABS_X, ABS_Y, ABS_MT_SLOT, ABS_MT_TRACKING_ID, ABS_MT_POSITION_X, ABS_MT_POSITION_Y };
    for (unsigned i = 0; i < sizeof abs / sizeof *abs; i++)
        ioctl(fd, UI_SET_ABSBIT, abs[i]);
    ioctl(fd, UI_SET_PROPBIT, INPUT_PROP_POINTER);
    ioctl(fd, UI_SET_PROPBIT, INPUT_PROP_BUTTONPAD);
    /* About a laptop's: 100 mm x 60 mm at 40 units/mm */
    absinfo(ABS_X, 4000, 40); absinfo(ABS_Y, 2400, 40);
    absinfo(ABS_MT_POSITION_X, 4000, 40); absinfo(ABS_MT_POSITION_Y, 2400, 40);
    struct uinput_abs_setup slot = { .code = ABS_MT_SLOT, .absinfo = { .maximum = 4 } };
    ioctl(fd, UI_ABS_SETUP, &slot);
    struct uinput_abs_setup tid = { .code = ABS_MT_TRACKING_ID, .absinfo = { .maximum = 65535 } };
    ioctl(fd, UI_ABS_SETUP, &tid);
    struct uinput_setup s = { .id = { .bustype = BUS_I8042, .vendor = 0x2, .product = 0x7 } };
    strcpy(s.name, "thinOS test touchpad");
    ioctl(fd, UI_DEV_SETUP, &s);
    if (ioctl(fd, UI_DEV_CREATE) < 0) { perror("UI_DEV_CREATE"); return 1; }
    sleep(3);   /* udev and the shell's libinput find it */

    if (!strcmp(what, "tap")) {
        finger(0, 1, 2000, 1200); emit(EV_KEY, BTN_TOUCH, 1); emit(EV_KEY, BTN_TOOL_FINGER, 1);
        emit(EV_ABS, ABS_X, 2000); emit(EV_ABS, ABS_Y, 1200); sync_();
        usleep(60000);
        finger(0, -1, 0, 0); emit(EV_KEY, BTN_TOUCH, 0); emit(EV_KEY, BTN_TOOL_FINGER, 0); sync_();
    } else if (!strcmp(what, "move")) {
        finger(0, 1, 1000, 1200); emit(EV_KEY, BTN_TOUCH, 1); emit(EV_KEY, BTN_TOOL_FINGER, 1);
        emit(EV_ABS, ABS_X, 1000); emit(EV_ABS, ABS_Y, 1200); sync_();
        for (int i = 1; i <= 30; i++) {
            emit(EV_ABS, ABS_MT_SLOT, 0); emit(EV_ABS, ABS_MT_POSITION_X, 1000 + i * 30);
            emit(EV_ABS, ABS_X, 1000 + i * 30); sync_();
        }
        finger(0, -1, 0, 0); emit(EV_KEY, BTN_TOUCH, 0); emit(EV_KEY, BTN_TOOL_FINGER, 0); sync_();
    } else {
        int dir = !strcmp(what, "scroll-up") ? -1 : 1;
        int y0 = dir > 0 ? 300 : 2100;
        finger(0, 1, 1700, y0); finger(1, 2, 2300, y0);
        emit(EV_KEY, BTN_TOUCH, 1); emit(EV_KEY, BTN_TOOL_DOUBLETAP, 1);
        emit(EV_ABS, ABS_X, 1700); emit(EV_ABS, ABS_Y, y0); sync_();
        for (int i = 1; i <= 60; i++) {
            /* 1,800 units (45 mm); scroll-down: fingers move down (the page scrolls down unless natural) */
            int y = y0 + dir * i * 30;
            emit(EV_ABS, ABS_MT_SLOT, 0); emit(EV_ABS, ABS_MT_POSITION_Y, y);
            emit(EV_ABS, ABS_MT_SLOT, 1); emit(EV_ABS, ABS_MT_POSITION_Y, y);
            emit(EV_ABS, ABS_Y, y); sync_();
        }
        finger(0, -1, 0, 0); finger(1, -1, 0, 0);
        emit(EV_KEY, BTN_TOUCH, 0); emit(EV_KEY, BTN_TOOL_DOUBLETAP, 0); sync_();
    }
    sleep(1);
    ioctl(fd, UI_DEV_DESTROY);
    close(fd);
    return 0;
}
