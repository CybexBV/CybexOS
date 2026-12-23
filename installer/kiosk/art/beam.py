"""assets/beam.png: the light behind a chosen group of apps on the Apps step. ./beam.py ../assets/beam.png"""
import math, struct, sys, zlib
S = 2  # pictures at twice the canvas; the column is 154×490, the picture 274×590 around it
X0, Y0, W, H = -60, -40, 274, 590
def step(x): return .5 * (1 + math.erf(x / math.sqrt(2)))
def glow(v, a, b, s): return step((v - a) / s) - step((v - b) / s)
def mask(x):  # soft at both sides
    u = (x + 14) / 182
    v = min(1, u / .34, (1 - u) / .34)
    return v * v * (3 - 2 * v) if 0 < u < 1 else 0
def fade(y):  # bright at the line, gone at the top
    u = (490 - y) / 530
    return 0 if u < 0 or u > 1 else .4 - .53 * u if u < .4 else .188 * (1 - (u - .4) / .6)
xs = [(i + .5) / S + X0 for i in range(W * S)]; ys = [(j + .5) / S + Y0 for j in range(H * S)]
rows, before = bytearray(), bytes(2 * W * S)
for y in ys:
    end = min(1, (550 - y) / 40); near, far = glow(y, 480, 496, 15), glow(y, 470, 494, 30); line = bytearray()
    for x in xs:
        side = end * min(1, (x + 60) / 30, (214 - x) / 30)
        dark = (1 - mask(x) * fade(y)) * (1 - .53 * glow(x, -2, 156, 15) * near * side) * (1 - .27 * glow(x, -6, 160, 30) * far * side)
        line += bytes((243, round((1 - dark) * 255)))
    rows.append(2); rows += bytes((a - b) & 255 for a, b in zip(line, before)); before = bytes(line)
def chunk(tag, data): return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag + data))
with open(sys.argv[1], 'wb') as out:
    out.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', W * S, H * S, 8, 4, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(bytes(rows), 9)) + chunk(b'IEND', b''))
