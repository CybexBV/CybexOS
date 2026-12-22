"""Fingers on a touchpad moving sideways, for a VM test: libinput sees a real one.

    fingers.py COUNT STEP...
        left MM MS / right MM MS   they move that far in that time
        rest MS                    they stay where they are
        lift                       they let go
        wait MS                    nothing touches it

It needs /dev/uinput, and the device goes when the script ends. touchpad.py
has the three fingers that open the overview.
"""
import sys
import time

from evdev import AbsInfo, UInput, ecodes as e

PER_MM = 40
WIDTH, HEIGHT = 130 * PER_MM, 80 * PER_MM
FRAME = 0.008
COUNT = int(sys.argv[1])
TOOL = {2: e.BTN_TOOL_DOUBLETAP, 3: e.BTN_TOOL_TRIPLETAP, 4: e.BTN_TOOL_QUADTAP}[COUNT]


def axis(high, resolution=0):
    return AbsInfo(value=0, min=0, max=high, fuzz=0, flat=0, resolution=resolution)


pad = UInput({
    e.EV_KEY: [e.BTN_LEFT, e.BTN_TOUCH, e.BTN_TOOL_FINGER, e.BTN_TOOL_DOUBLETAP, e.BTN_TOOL_TRIPLETAP, e.BTN_TOOL_QUADTAP],
    e.EV_ABS: [(e.ABS_X, axis(WIDTH, PER_MM)), (e.ABS_Y, axis(HEIGHT, PER_MM)), (e.ABS_MT_SLOT, axis(4)),
               (e.ABS_MT_TRACKING_ID, axis(65535)), (e.ABS_MT_POSITION_X, axis(WIDTH, PER_MM)),
               (e.ABS_MT_POSITION_Y, axis(HEIGHT, PER_MM))],
}, name="cybexos-test-fingers", input_props=[e.INPUT_PROP_POINTER, e.INPUT_PROP_BUTTONPAD])
time.sleep(1.5)

offset = None
serial = 0


def place(down=False):
    global serial
    for slot in range(COUNT):
        pad.write(e.EV_ABS, e.ABS_MT_SLOT, slot)
        if down:
            serial += 1
            pad.write(e.EV_ABS, e.ABS_MT_TRACKING_ID, serial)
        pad.write(e.EV_ABS, e.ABS_MT_POSITION_X, round(WIDTH / 2 + (slot - (COUNT - 1) / 2) * 17 * PER_MM + offset))
        pad.write(e.EV_ABS, e.ABS_MT_POSITION_Y, HEIGHT // 2 + (slot % 2) * 2 * PER_MM)
    if down:
        pad.write(e.EV_KEY, e.BTN_TOUCH, 1)
        pad.write(e.EV_KEY, TOOL, 1)
    pad.write(e.EV_ABS, e.ABS_X, round(WIDTH / 2 + offset))
    pad.write(e.EV_ABS, e.ABS_Y, HEIGHT // 2)
    pad.syn()


def lift():
    for slot in range(COUNT):
        pad.write(e.EV_ABS, e.ABS_MT_SLOT, slot)
        pad.write(e.EV_ABS, e.ABS_MT_TRACKING_ID, -1)
    pad.write(e.EV_KEY, e.BTN_TOUCH, 0)
    pad.write(e.EV_KEY, TOOL, 0)
    pad.syn()


steps = iter(sys.argv[2:])
for step in steps:
    if step in ("left", "right"):
        length, ms = float(next(steps)) * PER_MM, float(next(steps))
        if offset is None:
            offset = 15 * PER_MM * (1 if step == "left" else -1)
            place(down=True)
            time.sleep(0.05)
        frames = max(1, round(ms / 1000 / FRAME))
        for _ in range(frames):
            offset += (-length if step == "left" else length) / frames
            place()
            time.sleep(FRAME)
    elif step == "lift":
        lift()
        offset = None
    elif step in ("rest", "wait"):
        time.sleep(float(next(steps)) / 1000)
    else:
        sys.exit(f"fingers.py: unknown step {step}")
time.sleep(0.3)
pad.close()
