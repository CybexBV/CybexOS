"""The terminal palette every terminal target renders.

kitty, Ghostty, Alacritty and foot show the same colours: the shell's base and
text, its selected fill with the ink drawn on it, a silver prompt cursor and links
that stay readable on the base, and the sixteen ANSI colours. Each target only
writes them in its own file format.

kitty and Ghostty also reload on a signal, which reload() sends.
"""
import os
from pathlib import Path
import re
import signal
import subprocess
import time

import theme_tokens

# The vendor fragments' size, in points, which every terminal keeps at the
# shell's default text size (theme_tokens.text_scale).
FONT_SIZE = 12.0
# The face the vendor fragments name; foot's theme file repeats it because
# foot sets the family and size in one key.
FONT_FAMILY = 'JetBrainsMono Nerd Font'
# How long finding the terminals may take, and how long one that is starting
# gets to become ready for the signal, in seconds.
FIND_TIMEOUT = 5
READY_TIMEOUT = 3


def colors(tokens):
    palette = tokens['colors']
    background = palette['background']
    # accentText already clears 4.5:1 on the shell's panels; the terminal base
    # can differ slightly from them in wallpaper mode.
    accent_text = theme_tokens.ensure_contrast(palette['accentText'], background, 4.5)
    # The shell's own selected fill and the ink it draws on it
    # (Theme.accentContainerFg).
    selection = palette['accentContainer']
    return {
        'foreground': palette['text'],
        'background': background,
        'selection_foreground': theme_tokens.foreground_for(selection),
        'selection_background': selection,
        'cursor': theme_tokens.ensure_contrast('#d4d7e1', background, 4.5),
        'cursor_text': background,
        'url': accent_text,
        'ansi': theme_tokens.ansi_palette(tokens),
    }


def font_size(tokens):
    """The terminal's font size: its 12 pt default, scaled like the shell's text."""
    return f'{FONT_SIZE * theme_tokens.text_scale(tokens):.1f}'


def reload(pattern, number):
    """Send signal `number` to this user's terminals: `pattern` is their whole command line.

    A terminal takes the signal from early in its start on. Before that the
    signal's default action ends it, so one that is not ready yet gets a
    moment: a window opened while the theme was applied used to vanish.
    """
    try:
        result = subprocess.run(['pgrep', '--uid', str(os.getuid()), '--full', '--exact', pattern],
                                stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=FIND_TIMEOUT)
    except FileNotFoundError:
        # procps-ng ships pgrep on every Cybex OS install, so a PATH without it
        # is a bare environment (the driver tests run with an empty one), not
        # a desktop. New windows read the file regardless.
        return
    except subprocess.TimeoutExpired:
        raise RuntimeError('pgrep did not finish') from None
    # 1 means none is running: nothing to reload.
    if result.returncode not in (0, 1):
        detail = result.stderr.strip().splitlines()
        raise RuntimeError(f'pgrep failed with status {result.returncode}'
                           + (f': {detail[-1]}' if detail else ''))
    waiting = [int(pid) for pid in result.stdout.split()]
    deadline = time.monotonic() + READY_TIMEOUT
    while True:
        waiting = [pid for pid in waiting if not _settled(pid, pattern, number)]
        if not waiting or time.monotonic() >= deadline:
            return
        time.sleep(0.05)


def _settled(pid, pattern, number):
    """Whether this process needs nothing more: signalled, gone, or another program by now."""
    try:
        process = os.pidfd_open(pid)
    except OSError:
        return True
    try:
        command = Path(f'/proc/{pid}/cmdline').read_bytes().rstrip(b'\0').replace(b'\0', b' ')
        if not re.fullmatch(pattern, command.decode(errors='replace'), re.DOTALL):
            return True
        # kitty blocks the signal and reads it from a signalfd; Ghostty
        # catches it. A signal that is neither ends the process.
        masks = re.findall(r'^Sig(?:Blk|Ign|Cgt):\s*([0-9a-f]+)$', Path(f'/proc/{pid}/status').read_text(), re.MULTILINE)
        if not any(int(mask, 16) >> (number - 1) & 1 for mask in masks):
            return False
        signal.pidfd_send_signal(process, number)
        return True
    except OSError:
        return True
    finally:
        os.close(process)
