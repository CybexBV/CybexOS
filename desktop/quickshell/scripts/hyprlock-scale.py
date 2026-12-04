"""Scales a Cybex OS lock screen layout to the displays' scale.

hyprlock draws each lock surface in the display's own pixels and takes every
size in its configuration as such pixels: it never multiplies them by the
display's scale. On a display Hyprland scales by 2 the clock, the date and
the password field came out half as large as the rest of the desktop.

cybexos-runtime runs this when the session locks, with the layout file and
`hyprctl -j monitors all` on standard input. It prints the layout with the
widgets' sizes, positions, text sizes, outlines and corners multiplied by the
scale, and exits 0; with nothing to change (every display at scale 1, no
displays, an unreadable list) it prints nothing and exits 1, so the layout is
used as it is.

When every display has the same scale, the widgets stay on every display
(`monitor =` empty), so one plugged in while the lock is up shows them too.
With different scales each widget is written once per display, with that
display's scale; a display Hyprland did not list when the lock started then
shows the background without them. The background is drawn to fill each
display and is left as it is.

Only Cybex OS's own layouts are scaled: a person's own lock file keeps the
sizes it sets.
"""
import json
import re
import sys

WIDGETS = ('label', 'input-field', 'shape', 'image')
# Keys holding pixel lengths (or a font size); everything else is left alone.
# dots_size and dots_spacing are fractions of the field and need no change.
LENGTHS = ('font_size', 'size', 'position', 'outline_thickness', 'rounding',
           'border_size', 'shadow_size')
# Output names as hyprlock matches them; anything else cannot be written
# safely into a hyprlang value.
OUTPUT_NAME = re.compile(r'[A-Za-z0-9_.-]+')
NUMBER = re.compile(r'-?\d+(?:\.\d+)?')


def display_scales(text):
    """[(name, scale)] from `hyprctl -j monitors all`, or [] when unreadable."""
    try:
        monitors = json.loads(text)
    except ValueError:
        return []
    if not isinstance(monitors, list):
        return []
    scales = []
    for monitor in monitors:
        if not isinstance(monitor, dict):
            continue
        name, scale = monitor.get('name'), monitor.get('scale')
        if (not isinstance(name, str) or isinstance(scale, bool)
                or not isinstance(scale, (int, float)) or not 0.25 <= scale <= 10):
            continue
        if name not in (known for known, _ in scales):
            scales.append((name, round(float(scale), 6)))
    return scales


def _scale_number(text, scale, key):
    value = float(text) * scale
    if key == 'rounding' and float(text) < 0:
        return text  # -1 is hyprlock's "fully round", not a length
    result = int(abs(value) + 0.5) * (-1 if value < 0 else 1)
    if key == 'font_size' or (key in ('size', 'outline_thickness') and float(text) > 0):
        result = max(result, 1)
    return str(result)


def _scale_value(value, scale, key):
    """`value` with each plain number multiplied; percentages stay as they are."""
    parts = [part.strip() for part in value.split(',')]
    if not all(NUMBER.fullmatch(part) for part in parts):
        # A percentage, or a mix such as "50%-20": relative to the display
        # already, or not worth guessing at.
        return value
    return ', '.join(_scale_number(part, scale, key) for part in parts)


def _scale_line(line, scale):
    match = re.match(r'^(\s*)([A-Za-z_-]+)(\s*=\s*)(.*?)(\s*)$', line)
    if not match or match.group(2) not in LENGTHS:
        return line
    indent, key, equals, value, _ = match.groups()
    return f'{indent}{key}{equals}{_scale_value(value, scale, key)}'


def _blocks(lines):
    """Splits the layout into top-level items: plain lines and whole blocks."""
    items, block, depth = [], None, 0
    for line in lines:
        stripped = line.split('#', 1)[0].strip() if not line.lstrip().startswith('#') else ''
        if block is None:
            match = re.match(r'^([A-Za-z_-]+)\s*\{$', stripped)
            if match:
                block, depth = [line], 1
                kind = match.group(1)
            else:
                items.append(line)
            continue
        block.append(line)
        depth += stripped.count('{') - stripped.count('}')
        if depth <= 0:
            items.append((kind, block))
            block = None
    if block is not None:
        return None  # an unclosed block: leave the file to hyprlock as it is
    return items


def _monitor(block):
    for line in block[1:-1]:
        match = re.match(r'^\s*monitor\s*=\s*(.*?)\s*$', line)
        if match:
            return match.group(1)
    return ''


def _for_display(block, scale, name=None):
    out = [block[0]]
    for line in block[1:-1]:
        if name is not None and re.match(r'^\s*monitor\s*=', line):
            out.append(re.sub(r'=.*$', f'= {name}', line))
        else:
            out.append(_scale_line(line, scale))
    out.append(block[-1])
    return out


def scale_layout(text, scales):
    """The layout scaled for `scales` ([(name, scale)]), or None when unchanged."""
    if not scales or all(scale == 1 for _, scale in scales):
        return None
    items = _blocks(text.split('\n'))
    if items is None:
        return None
    distinct = {scale for _, scale in scales}
    mixed = len(distinct) > 1 and all(OUTPUT_NAME.fullmatch(name) for name, _ in scales)
    # Mixed scales with a name that cannot be written: the first display's.
    uniform = scales[0][1]
    out = []
    for item in items:
        if isinstance(item, str):
            out.append(item)
            continue
        kind, block = item
        if kind not in WIDGETS or _monitor(block):
            # The background fills each display; a widget pinned to one
            # display by name is someone's own choice.
            out.extend(block)
        elif mixed:
            for index, (name, scale) in enumerate(scales):
                if index:
                    out.append('')
                out.extend(_for_display(block, scale, name))
        else:
            out.extend(_for_display(block, uniform))
    note = ', '.join(f'{name} {scale:g}' for name, scale in scales)
    body = '\n'.join(out)
    if not body.endswith('\n'):
        body += '\n'
    return f'{body}\n# Scaled by cybexos-runtime at lock time for: {note}\n'


def main(argv):
    if len(argv) != 2:
        print('usage: hyprlock-scale.py LAYOUT < monitors.json', file=sys.stderr)
        return 2
    with open(argv[1], encoding='utf-8') as handle:
        text = handle.read()
    scaled = scale_layout(text, display_scales(sys.stdin.read()))
    if scaled is None:
        return 1
    sys.stdout.write(scaled)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
