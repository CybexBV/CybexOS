"""A touchpad with three fingers on it, for a VM test: libinput sees a real one.

    touchpad.py STEP...
        up MM MS / down MM MS   three fingers move that far in that time
        rest MS                 they stay where they are
        lift                    they let go
        wait MS                 nothing touches it

It needs /dev/uinput, and the device goes when the script ends.
"""
import sys
import time

from evdev import AbsInfo, UInput, ecodes as e

PER_MM = 40
WIDTH, HEIGHT = 110 * PER_MM, 70 * PER_MM
FRAME = 0.008


def axis(high, resolution=0):
    return AbsInfo(value=0, min=0, max=high, fuzz=0, flat=0, resolution=resolution)


pad = UInput({
    e.EV_KEY: [e.BTN_LEFT, e.BTN_TOUCH, e.BTN_TOOL_FINGER, e.BTN_TOOL_DOUBLETAP, e.BTN_TOOL_TRIPLETAP],
    e.EV_ABS: [(e.ABS_X, axis(WIDTH, PER_MM)), (e.ABS_Y, axis(HEIGHT, PER_MM)), (e.ABS_MT_SLOT, axis(4)),
               (e.ABS_MT_TRACKING_ID, axis(65535)), (e.ABS_MT_POSITION_X, axis(WIDTH, PER_MM)),
               (e.ABS_MT_POSITION_Y, axis(HEIGHT, PER_MM))],
}, name="cybexos-test-touchpad", input_props=[e.INPUT_PROP_POINTER, e.INPUT_PROP_BUTTONPAD])
time.sleep(1.5)

columns = [WIDTH * part // 4 for part in (1, 2, 3)]
height = None
serial = 0


def place(y, down=False):
    global serial
    for slot, x in enumerate(columns):
        pad.write(e.EV_ABS, e.ABS_MT_SLOT, slot)
        if down:
            serial += 1
            pad.write(e.EV_ABS, e.ABS_MT_TRACKING_ID, serial)
        pad.write(e.EV_ABS, e.ABS_MT_POSITION_X, x)
        pad.write(e.EV_ABS, e.ABS_MT_POSITION_Y, round(y))
    if down:
        pad.write(e.EV_KEY, e.BTN_TOUCH, 1)
        pad.write(e.EV_KEY, e.BTN_TOOL_TRIPLETAP, 1)
    pad.write(e.EV_ABS, e.ABS_X, columns[0])
    pad.write(e.EV_ABS, e.ABS_Y, round(y))
    pad.syn()


def lift():
    for slot in range(3):
        pad.write(e.EV_ABS, e.ABS_MT_SLOT, slot)
        pad.write(e.EV_ABS, e.ABS_MT_TRACKING_ID, -1)
    pad.write(e.EV_KEY, e.BTN_TOUCH, 0)
    pad.write(e.EV_KEY, e.BTN_TOOL_TRIPLETAP, 0)
    pad.syn()


steps = iter(sys.argv[1:])
for step in steps:
    if step in ("up", "down"):
        length, ms = float(next(steps)) * PER_MM, float(next(steps))
        if height is None:
            height = HEIGHT * (0.7 if step == "up" else 0.25)
            place(height, down=True)
            time.sleep(0.05)
        frames = max(1, round(ms / 1000 / FRAME))
        for _ in range(frames):
            height += (-length if step == "up" else length) / frames
            place(height)
            time.sleep(FRAME)
    elif step == "lift":
        lift()
        height = None
    elif step in ("rest", "wait"):
        time.sleep(float(next(steps)) / 1000)
    else:
        sys.exit(f"touchpad.py: unknown step {step}")
time.sleep(0.3)
pad.close()
