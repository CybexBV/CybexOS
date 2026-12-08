#!/usr/bin/env python3
"""Export Cybex OS artwork from the supplied outlined SVG.

Requires rsvg-convert and Pillow (available from the locked Nixpkgs).
The source is kept byte-for-byte; deployment variants change paint only.
The compact X uses the two X paths from the same wordmark.
"""
import hashlib
import io
import json
import random
from pathlib import Path
import shutil
import subprocess
import xml.etree.ElementTree as ET

from PIL import Image, ImageChops, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'assets/brand/source/cybex_white.svg'
LOGO_ACCENT = '#DC1E37'  # Original .cls-1 paint in cybex_white.svg.
UI_ACCENT = '#60A5FA'
INK = '#F3F2EC'
CHARCOAL = '#1A1B1E'
SVG = '{http://www.w3.org/2000/svg}'
PATHS = ET.parse(SOURCE).getroot().findall(SVG + 'path')
RENDERER = shutil.which('rsvg-convert')
if not RENDERER:
    raise SystemExit('rsvg-convert is required; use the locked Nixpkgs librsvg package')
files = {}


def write(name, data):
    path = ROOT / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data.encode() if isinstance(data, str) else data)
    files[name] = {'source': str(SOURCE.relative_to(ROOT)),
                   'sha256': hashlib.sha256(path.read_bytes()).hexdigest()}


def svg(*, symbol=False, ink=INK, accent=LOGO_ACCENT, tile=False):
    paths = PATHS[4:6] if symbol else PATHS
    viewbox = '147 3 44 44' if symbol else '0 0 198 46.6'
    content = ''.join(f'<path fill="{accent if p.attrib["class"] == "cls-1" else ink}" '
                      f'fill-rule="evenodd" d="{p.attrib["d"]}"/>' for p in paths)
    if tile:
        # One flat SVG: Qt's renderer (SVG Tiny 1.2) skips a nested <svg>, which
        # left only the charcoal square in the shell's icons and notifications.
        # The symbol's 44-unit box scales into the tile's 52-unit inset.
        x, y, width, height = (float(value) for value in viewbox.split())
        scale = 52 / width
        content = (f'<rect width="64" height="64" rx="12" fill="{CHARCOAL}"/>'
                   f'<g transform="translate(6 6) scale({scale:.6f}) translate({-x:g} {-y:g})">{content}</g>')
        viewbox = '0 0 64 64'
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{viewbox}">{content}</svg>\n'


def raster(source, width, height=None):
    args = [RENDERER, '--width', str(width)]
    if height:
        args.extend(['--height', str(height)])
    return subprocess.run(args, input=source.encode(), check=True, capture_output=True).stdout


def png(image):
    output = io.BytesIO()
    image.save(output, format='PNG')
    return output.getvalue()


wordmark = svg()
symbol = svg(symbol=True)
white = svg(symbol=True, ink='#FFFFFF', accent='#FFFFFF')
highlight = svg(symbol=True, ink='#FFFFFF')
tile = svg(symbol=True, tile=True)
write('assets/brand/source/cybex_white.svg', SOURCE.read_bytes())
for name, data in {
    'logo/svg/cybexos-logo-on-dark.svg': wordmark,
    'logo/svg/cybexos-logo-on-light.svg': svg(ink=CHARCOAL),
    'logo/svg/cybexos-logo-mono-white.svg': svg(ink='#FFFFFF', accent='#FFFFFF'),
    'symbol/svg/cybexos-symbol-on-dark.svg': symbol,
    'symbol/svg/cybexos-symbol-mono-white.svg': white,
    'app-icon/svg/cybexos-app-icon-dark.svg': tile,
}.items():
    write('assets/brand/' + name, data)
for name in ('desktop/quickshell/assets/cybexos.svg', 'installer/kiosk/assets/symbol.svg'):
    write(name, symbol)
write('desktop/quickshell/assets/cybexos-white.svg', highlight)
write('installer/kiosk/assets/logo.svg', wordmark)
write('desktop/icons/hicolor/scalable/apps/cybexos.svg', tile)
for size in (16, 32, 48, 64, 128, 256, 512):
    write(f'desktop/icons/hicolor/{size}x{size}/apps/cybexos.png', raster(tile, size, size))

# Use 66% of the password field's width and retain the wordmark's aspect ratio.
entry_width = Image.open(ROOT / 'desktop/plymouth/entry.png').width
logo_width = round(entry_width * 0.66)
wordmark_box = [float(value) for value in ET.parse(SOURCE).getroot().attrib['viewBox'].split()]
logo_height = round(logo_width * wordmark_box[3] / wordmark_box[2])
write('desktop/plymouth/logo.png', raster(wordmark, logo_width, logo_height))
write('desktop/plymouth/logo@2x.png', raster(wordmark, logo_width * 2, logo_height * 2))
splash = Image.new('RGB', (640, 480), '#0d0d0d')
logo = Image.open(io.BytesIO(raster(wordmark, 360, 85))).convert('RGBA')
splash.paste(logo, (140, 58), logo)
write('desktop/boot/splash.png', png(splash))
# Precision hairline progress bar (220x4): dark slate track, warm-white fill
# mirroring the wordmark ink, and a brand-red leading tip echoing the X.
BAR_WIDTH, BAR_HEIGHT, BAR_RADIUS, BAR_TIP_WIDTH = 220, 4, 2, 8
BAR_TRACK = '#1E2025'
BAR_GLITCH_PAD, BAR_GLITCH_VPAD = 24, 4


def pill(width, height, colour, radius=BAR_RADIUS):
    image = Image.new('RGBA', (width * 2, height * 2), (0, 0, 0, 0))
    ImageDraw.Draw(image).rounded_rectangle(
        (0, 0, width * 2 - 1, height * 2 - 1), radius=radius * 2, fill=colour)
    return image.resize((width, height), Image.Resampling.LANCZOS)


def scanline_rgba(image, darken):
    rgb = image.convert('RGB')
    alpha = image.getchannel('A')
    dark = rgb.point(lambda value: int(value * (1 - darken)))
    rows = Image.new('L', image.size, 0)
    rows_draw = ImageDraw.Draw(rows)
    for row in range(1, image.height, 2):
        rows_draw.line((0, row, image.width - 1, row), fill=255)
    shaded = Image.composite(dark, rgb, rows).convert('RGBA')
    shaded.putalpha(alpha)
    return shaded


def png_opt(image):
    output = io.BytesIO()
    image.save(output, format='PNG', optimize=True)
    return output.getvalue()


write('desktop/plymouth/progress_box.png', png_opt(pill(BAR_WIDTH, BAR_HEIGHT, BAR_TRACK)))
bar_fill = pill(BAR_WIDTH, BAR_HEIGHT, INK)
bar_tip = pill(BAR_TIP_WIDTH, BAR_HEIGHT, LOGO_ACCENT)
write('desktop/plymouth/progress_bar.png', png_opt(bar_fill))
write('desktop/plymouth/progress_tip.png', png_opt(bar_tip))
write('desktop/plymouth/progress_bar_red.png',
      png_opt(scanline_rgba(pill(BAR_WIDTH, BAR_HEIGHT, LOGO_ACCENT), 0.35)))
write('desktop/plymouth/progress_bar_blue.png',
      png_opt(scanline_rgba(pill(BAR_WIDTH, BAR_HEIGHT, UI_ACCENT), 0.35)))
bar_fill_scan = scanline_rgba(bar_fill, 0.40)
write('desktop/plymouth/progress_bar_top.png', png_opt(bar_fill_scan.crop((0, 0, BAR_WIDTH, 2))))
write('desktop/plymouth/progress_bar_bot.png', png_opt(bar_fill_scan.crop((0, 2, BAR_WIDTH, BAR_HEIGHT))))
bar_tip_scan = scanline_rgba(bar_tip, 0.40)
write('desktop/plymouth/progress_tip_top.png', png_opt(bar_tip_scan.crop((0, 0, BAR_TIP_WIDTH, 2))))
write('desktop/plymouth/progress_tip_bot.png', png_opt(bar_tip_scan.crop((0, 2, BAR_TIP_WIDTH, BAR_HEIGHT))))


# Now and then the boot splash's logo glitches for a moment, like a corrupted
# video signal (desktop/plymouth/cybexos.script plays these frames): slices
# tear sideways, red and blue ghosts split apart, scanlines show and a few
# blocks flash. Adapted from logo-glitch.py in DanielTallon/nix-packages (MIT,
# desktop/plymouth/THIRD_PARTY_LICENSES.md) in the brand's red and blue, a
# little gentler. Drawn at double size from the same wordmark and reduced to
# the splash logo's size; the frames are as tall as the logo, so nothing is
# ever drawn under it, and wider by GLITCH_PAD on each side so torn slices
# have room. Each frame flattens onto the splash's black.
GLITCH_TEAR = 0.10       # the furthest a slice moves, as a share of the logo's width
GLITCH_SPLIT = 0.02      # the furthest the ghosts split, likewise
GLITCH_SCANLINES = 0.4   # how dark the scanlines get at full strength
# A burst hits hard, stutters and fades (glitch-1 to glitch-5); glitch-6 is a
# lone, weaker flicker.
GLITCH_STRENGTHS = [0.9, 0.4, 0.75, 0.25, 0.1, 0.45]
GLITCH_PAD = round(logo_width * (GLITCH_TEAR + GLITCH_SPLIT)) + 2


def glitch_frame(number, strength):
    rng = random.Random(number)  # the same frames on every export
    logo = Image.open(io.BytesIO(raster(wordmark, logo_width * 2, logo_height * 2))).convert('RGBA')
    pad, logo_w = GLITCH_PAD * 2, logo.width
    width, height = logo_w + 2 * pad, logo.height
    alpha = Image.new('L', (width, height))
    alpha.paste(logo.getchannel('A'), (pad, 0))

    # Ghosts: the logo's shape in red one way and in blue the other, the logo
    # itself on top.
    shift = max(1, round(logo_w * GLITCH_SPLIT * strength))
    frame = Image.new('RGB', (width, height))
    for colour, dx in ((LOGO_ACCENT, shift), (UI_ACCENT, -shift)):
        ghost = Image.new('RGB', (width, height), colour)
        frame = ImageChops.lighter(frame, Image.composite(ghost, Image.new('RGB', (width, height)),
                                                          ImageChops.offset(alpha, dx, 0)))
    frame.paste(logo, (pad, 0), logo)

    # Tearing: uneven horizontal bands, some moved sideways.
    y = 0
    while y < height:
        band = rng.randint(4, 28)
        if rng.random() < 0.45 * strength:
            dx = round((rng.random() * 2 - 1) * logo_w * GLITCH_TEAR * strength)
            slice_ = frame.crop((0, y, width, min(y + band, height)))
            frame.paste(ImageChops.offset(slice_, dx, 0), (0, y))
        y += band

    # Corrupted blocks over the logo.
    draw = ImageDraw.Draw(frame)
    for _ in range(rng.randint(0, round(5 * strength))):
        block_w, block_h = rng.randint(20, 70), rng.randint(6, 16)
        x0 = rng.randint(pad, pad + logo_w - block_w)
        y0 = rng.randint(0, height - block_h)
        draw.rectangle((x0, y0, x0 + block_w, y0 + block_h), fill=rng.choice((LOGO_ACCENT, UI_ACCENT)))

    # Scanlines: two dark rows in every four.
    dark = frame.point(lambda value: int(value * (1 - GLITCH_SCANLINES * strength)))
    rows = Image.new('L', (width, height))
    rows_draw = ImageDraw.Draw(rows)
    for row in range(0, height, 4):
        rows_draw.rectangle((0, row, width, row + 1), fill=255)
    frame = Image.composite(dark, frame, rows)
    return frame.resize((width // 2, height // 2), Image.Resampling.LANCZOS)


for number, strength in enumerate(GLITCH_STRENGTHS, start=1):
    output = io.BytesIO()
    glitch_frame(number, strength).save(output, format='PNG', optimize=True)
    write(f'desktop/plymouth/glitch-{number}.png', output.getvalue())


def bar_glitch_frames(number, strength):
    """Torn track (background) and signal blocks (foreground) for the bar."""
    rng = random.Random(number * 97 + 13)
    width = BAR_WIDTH + 2 * BAR_GLITCH_PAD
    height = BAR_HEIGHT + 2 * BAR_GLITCH_VPAD
    pad, vpad = BAR_GLITCH_PAD, BAR_GLITCH_VPAD

    # Background track: dark pill with subtle red/blue edge ghosts, torn in two
    # 2 px horizontal bands.
    track_base = Image.new('RGBA', (width, height), (0, 0, 0, 0))
    shift = max(2, round(6 * strength))
    ghost_alpha = round(95 * strength)
    for colour, dx in ((LOGO_ACCENT, shift), (UI_ACCENT, -shift)):
        ghost = pill(BAR_WIDTH, BAR_HEIGHT, colour)
        alpha = ghost.getchannel('A').point(lambda v, a=ghost_alpha: v * a // 255)
        ghost.putalpha(alpha)
        track_base.alpha_composite(ghost, (pad + dx, vpad))
    track_base.alpha_composite(pill(BAR_WIDTH, BAR_HEIGHT, BAR_TRACK), (pad, vpad))

    track = Image.new('RGBA', (width, height), (0, 0, 0, 0))
    for band_y in (vpad, vpad + 2):
        dx = round((rng.random() * 2 - 1) * 14 * strength)
        dx = max(-pad + 2, min(pad - 2, dx))
        slice_ = track_base.crop((0, band_y, width, band_y + 2))
        track.paste(ImageChops.offset(slice_, dx, 0), (0, band_y))
    track = scanline_rgba(track, GLITCH_SCANLINES * strength)

    # Foreground signal interference: small corrupted red/blue blocks drawn over
    # the live-width fill, staying inside the 12 px vertical band.
    fg = Image.new('RGBA', (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(fg)
    blocks = max(1, round(3 * strength))
    for index in range(blocks):
        bw = rng.randint(6, 18)
        bh = rng.randint(2, 3)
        if index == 0 and strength >= 0.7:
            # Place one fragment in the side margin on strong bursts so the
            # signal tear visibly breaks past the bar's edges like the logo.
            if number % 2 == 1:
                x0 = rng.randint(4, pad - bw + 4)
            else:
                x0 = rng.randint(pad + BAR_WIDTH - 4, width - bw - 4)
        else:
            x0 = rng.randint(pad - 8, pad + BAR_WIDTH + 8 - bw)
        y0 = rng.randint(2, height - bh - 2)
        draw.rectangle((x0, y0, x0 + bw - 1, y0 + bh - 1),
                       fill=rng.choice((LOGO_ACCENT, UI_ACCENT)))
    fg = scanline_rgba(fg, GLITCH_SCANLINES * strength)
    return track, fg


for number, strength in enumerate(GLITCH_STRENGTHS, start=1):
    track, fg = bar_glitch_frames(number, strength)
    write(f'desktop/plymouth/bar-glitch-{number}.png', png_opt(track))
    write(f'desktop/plymouth/bar-glitch-fg-{number}.png', png_opt(fg))

for name, size in [('favicon-16x16.png', 16), ('favicon-32x32.png', 32), ('favicon-48x48.png', 48),
                   ('apple-touch-icon.png', 180), ('icon-192.png', 192), ('icon-512.png', 512),
                   ('icon-maskable-192.png', 192), ('icon-maskable-512.png', 512)]:
    image = raster(tile, size, size)
    write('assets/brand/favicon/' + name, image)
for prefix in ('assets/brand/favicon/',):
    write(prefix + 'favicon.svg', tile)
    icon = Image.open(io.BytesIO(raster(tile, 256, 256)))
    output = io.BytesIO()
    icon.save(output, format='ICO', sizes=[(16, 16), (32, 32), (48, 48)])
    write(prefix + 'favicon.ico', output.getvalue())
    manifest = {'name': 'Cybex OS', 'short_name': 'Cybex OS', 'description': 'Cybex OS desktop preview',
                'start_url': '/', 'display': 'standalone', 'background_color': CHARCOAL, 'theme_color': CHARCOAL,
                'icons': [{'src': f'/icon{suffix}-{size}.png', 'sizes': f'{size}x{size}', 'type': 'image/png',
                           'purpose': 'maskable' if suffix else 'any'}
                          for suffix in ('', '-maskable') for size in (192, 512)]}
    write(prefix + 'site.webmanifest', json.dumps(manifest, indent=2) + '\n')

# Braille samples preserve the supplied wordmark's geometry in a text terminal.
def ascii_logo(width):
    image = Image.open(io.BytesIO(raster(wordmark, width * 2))).convert('RGBA')
    height = (image.height + 3) // 4 * 4
    padded = Image.new('RGBA', (image.width, height))
    padded.paste(image, (0, 0))
    rows = []
    dots = [(0, 0, 1), (0, 1, 2), (0, 2, 4), (1, 0, 8), (1, 1, 16), (1, 2, 32), (0, 3, 64), (1, 3, 128)]
    for y in range(0, height, 4):
        row = ''
        for x in range(0, padded.width, 2):
            bits = 0
            accented = False
            for dx, dy, bit in dots:
                r, g, b, alpha = padded.getpixel((x + dx, y + dy))
                if alpha > 96:
                    bits |= bit
                    accented |= r > max(g, b) + 40
            row += ('$2' if accented else '$1') + (chr(0x2800 + bits) if bits else ' ')
        rows.append(row.rstrip())
    return '\n'.join(rows) + '\n'


for kind, width in [('compact', 40), ('large', 64), ('banner', 80)]:
    colored = ascii_logo(width)
    plain = '\n'.join(line.rstrip() for line in colored.replace('$1', '').replace('$2', '').splitlines()) + '\n'
    # The desktop package installs these for fastfetch (nix/packages/desktop.nix).
    write(f'assets/brand/ascii/cybexos-{kind}.fastfetch.txt', colored)
    write(f'assets/brand/ascii/cybexos-{kind}.txt', plain)

write('assets/brand/kit-sha256.json', json.dumps({'schema': 1, 'files': files}, indent=2) + '\n')
print(f'Exported {len(files)} Cybex OS assets from {SOURCE.relative_to(ROOT)}')
