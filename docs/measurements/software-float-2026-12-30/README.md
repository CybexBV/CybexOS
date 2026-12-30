# Software opens above the workspace

Software and its Updates tab open in a centred floating window, like
Settings. You can move the window by dragging the empty part of its header.

| Before | After |
| --- | --- |
| ![Software takes half the workspace and shrinks the image viewer](before.webp) | ![Software floats above the image viewer, which keeps its full size](after.webp) |

The pictures use the Software test catalogue and a window displaying Alpine
lake on a private 1920 × 1080 Sway desktop. The capture applied the floating
and centring rules from each version of the Hyprland configuration. The
before picture uses `098f0b58`.

[The Island tests](../../../tests/quickshell/island-drop.test.cjs) check
the Hyprland rules and animation. [The Software test](../../../tests/software-app.py)
uses a virtual pointer to drag the window.
