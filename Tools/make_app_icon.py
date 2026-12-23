#!/usr/bin/env python3
"""Generate Notes app-icon artwork from the opening-screen logo.

Wordmark: "Notes" glyph outlines (Noto Sans Medium, close to SF) with
letterspacing. Underline + "by JQ" signature: stroke definitions copied
from Notes/Features/Opening/OpeningTimeline.swift, rendered as filled
ribbons with the same width swell/taper, so icon == animation logo.
Outputs the SVG layers (transparent bg) in Notes/AppIcon.icon/Assets.
Requires fontTools and Noto Sans Medium (close to SF, which the opening
screen uses); adjust FONT if needed. Preview PNGs are not written.
"""
import math, os
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen

FONT = "/usr/share/fonts/truetype/noto/NotoSans-Medium.ttf"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Notes", "AppIcon.icon", "Assets")
os.makedirs(OUT, exist_ok=True)

# --- design space 560x272 (OpeningTimeline) -> 1024 canvas, logo 840 wide
SCALE = 1.75  # content (396 design pts wide) -> ~693px, safe margins
OX = (1024 - 560 * SCALE) / 2
OY = (1024 - 272 * SCALE) / 2
def T(x, y): return (OX + x * SCALE, OY + y * SCALE)

# --- signature placement (signaturePoint in OpeningTimeline)
def sig_pt(x, y):
    ox, oy, cx, cy = 308, 158, 97.5, 42
    a = math.radians(-2.5); dx, dy = x - cx, y - cy
    return (ox + cx + dx * math.cos(a) - dy * math.sin(a),
            oy + cy + dx * math.sin(a) + dy * math.cos(a))

def seg(p0, c1, c2, p1): return (p0, c1, c2, p1)
def sseg(x0,y0,cx1,cy1,cx2,cy2,x1,y1):
    return seg(sig_pt(x0,y0), sig_pt(cx1,cy1), sig_pt(cx2,cy2), sig_pt(x1,y1))

STROKES = [  # (segments, baseWidth) — verbatim from OpeningTimeline
    ([seg((82,144),(210,138),(360,147),(478,140))], 3.0),
    ([sseg(8,52,10,34,13,20,17,12), sseg(17,12,20,20,15,36,12,52),
      sseg(12,52,18,40,30,36,31,44), sseg(31,44,32,52,22,56,13,52)], 2.6),
    ([sseg(35,33,38,42,41,48,44,52), sseg(44,52,47,45,51,39,55,33),
      sseg(55,33,52,48,46,64,38,73), sseg(38,73,33,78,30,72,36,66)], 2.6),
    ([sseg(68,24,78,12,90,10,92,18), sseg(92,18,92,34,90,48,84,60),
      sseg(84,60,78,72,64,74,61,64)], 3.4),
    ([sseg(136,9,152,8,164,20,165,34), sseg(165,34,166,48,154,57,140,57),
      sseg(140,57,124,57,113,47,114,32), sseg(114,32,115,18,124,10,136,9)], 3.4),
    ([sseg(148,48,156,54,164,60,174,62)], 2.6),
]

def cubic(p, t):
    u = 1 - t
    return tuple(u**3*p[0][i] + 3*u*u*t*p[1][i] + 3*u*t*t*p[2][i] + t**3*p[3][i]
                 for i in (0, 1))

def smoothstep(e0, e1, x):
    t = min(max((x - e0) / (e1 - e0), 0), 1); return t * t * (3 - 2 * t)

def ribbon(segments, base_width, samples=48):
    pts = []
    for s in segments:
        start = 0 if not pts else 1
        for i in range(start, samples + 1):
            pts.append(cubic(s, i / samples))
    lengths, dirs = [], []
    for i in range(1, len(pts)):
        dx, dy = pts[i][0]-pts[i-1][0], pts[i][1]-pts[i-1][1]
        L = max(math.hypot(dx, dy), 1e-4); lengths.append(L); dirs.append((dx/L, dy/L))
    total = sum(lengths); arc = [0]; run = 0
    for L in lengths: run += L; arc.append(run / total)
    widths = []
    for i in range(len(pts)):
        if i == 0: d = dirs[0]
        elif i >= len(dirs): d = dirs[-1]
        else:
            a, b = dirs[i-1], dirs[i]; L = max(math.hypot(a[0]+b[0], a[1]+b[1]), 1e-4)
            d = ((a[0]+b[0])/L, (a[1]+b[1])/L)
        down = max(0, d[1]); f = arc[i]
        taper = 0.45 + 0.55 * smoothstep(0, 0.07, f) * smoothstep(0, 0.07, 1 - f)
        widths.append(base_width * (0.74 + 0.48 * down) * taper)
    left, right = [], []
    for i, p in enumerate(pts):
        prev, nxt = pts[max(i-1,0)], pts[min(i+1, len(pts)-1)]
        dx, dy = nxt[0]-prev[0], nxt[1]-prev[1]
        L = max(math.hypot(dx, dy), 1e-4); dx, dy = dx/L, dy/L
        h = widths[i] / 2
        left.append(T(p[0] - dy*h, p[1] + dx*h))
        right.append(T(p[0] + dy*h, p[1] - dx*h))
    poly = left + right[::-1]
    return "M" + "L".join(f"{x:.1f},{y:.1f}" for x, y in poly) + "Z"

# --- wordmark glyph outlines
font = TTFont(FONT)
upem = font["head"].unitsPerEm
cmap = font.getBestCmap(); glyphs = font.getGlyphSet(); hmtx = font["hmtx"]
FONT_SIZE, TRACKING = 112, 20  # design points, as in OpeningTimeline
word = "Notes"
advances = [hmtx[cmap[ord(c)]][0] / upem * FONT_SIZE for c in word]
total_w = sum(advances) + TRACKING * (len(word) - 1)
# baseline: wordmark rect y8 h124, text vertically centred (cap ~0.71em)
baseline = 8 + 124/2 + FONT_SIZE * 0.71 / 2
x = (560 - total_w) / 2
word_paths = []
for c, adv in zip(word, advances):
    pen = SVGPathPen(glyphs)
    glyphs[cmap[ord(c)]].draw(pen)
    d = pen.getCommands()
    s = FONT_SIZE / upem * SCALE
    tx, ty = T(x, baseline)
    word_paths.append(f'<path transform="translate({tx:.1f},{ty:.1f}) scale({s:.5f},{-s:.5f})" d="{d}"/>')
    x += adv + TRACKING

ink_paths = [f'<path d="{ribbon(segs, w)}"/>' for segs, w in STROKES]

def svg(color, bg=None):
    bgrect = f'<rect width="1024" height="1024" fill="{bg}"/>' if bg else ""
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" '
            f'viewBox="0 0 1024 1024">{bgrect}'
            f'<g fill="{color}">{"".join(word_paths)}{"".join(ink_paths)}</g></svg>')

files = {
    "logo-light.svg": svg("#000000"),          # .icon layer, transparent
    "logo-dark.svg": svg("#ffffff"),
}
for name, content in files.items():
    open(os.path.join(OUT, name), "w").write(content)
    print(name, len(content))
print(f"wordmark width design={total_w:.0f} baseline={baseline:.0f} scale={SCALE}")

