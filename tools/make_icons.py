#!/usr/bin/env python3
"""Draws the dashboard's line-style weather icons as grayscale PNGs (stdlib only).

Run: python3 tools/make_icons.py   ->  extensions/dashboard/icons/<name>-<size>.png
Shapes are defined in unit coordinates (0..1, y down) and supersampled for smooth edges.
"""
import math
import struct
import sys
import zlib
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "extensions" / "dashboard" / "icons"
SIZES = {288: 11, 216: 9, 86: 5}  # icon px -> stroke width px (Paperwhite 4 panel; ~1.8x the KT2 sizes)
SS = 4  # supersampling factor


def circle(cx, cy, r):
    return lambda x, y: (x - cx) ** 2 + (y - cy) ** 2 <= r * r


def capsule(x1, y1, x2, y2, w):
    def inside(x, y):
        dx, dy = x2 - x1, y2 - y1
        t = max(0.0, min(1.0, ((x - x1) * dx + (y - y1) * dy) / (dx * dx + dy * dy)))
        return (x - x1 - t * dx) ** 2 + (y - y1 - t * dy) ** 2 <= (w / 2) ** 2
    return inside


def polygon(points):
    def inside(x, y):
        hit = False
        for (ax, ay), (bx, by) in zip(points, points[1:] + points[:1]):
            if (ay > y) != (by > y) and x < ax + (y - ay) * (bx - ax) / (by - ay):
                hit = not hit
        return hit
    return inside


def cloud(d, dx=0.0, dy=0.0):
    """Cloud silhouette shrunk by d (so cloud(0) minus cloud(stroke) is its outline)."""
    parts = [circle(0.34 + dx, 0.58 + dy, 0.17 - d), circle(0.55 + dx, 0.46 + dy, 0.23 - d),
             circle(0.76 + dx, 0.60 + dy, 0.15 - d)]
    bottom = 0.75 + dy - d

    def inside(x, y):
        if y > bottom:
            return False
        if 0.34 + dx <= x <= 0.76 + dx and y >= 0.58 + dy:
            return True
        return any(p(x, y) for p in parts)
    return inside


def outline(shape, s):
    return [("ink", shape(0)), ("erase", shape(s))]


def sun(cx, cy, r, s):
    ops = [("ink", circle(cx, cy, r)), ("erase", circle(cx, cy, r - s))]
    for i in range(8):
        a = i * math.pi / 4
        ops.append(("ink", capsule(cx + (r + 0.07) * math.cos(a), cy + (r + 0.07) * math.sin(a),
                                   cx + (r + 0.15) * math.cos(a), cy + (r + 0.15) * math.sin(a), s)))
    return ops


def moon(cx, cy, r, s):
    ox, oy, k = 0.13 * r / 0.22, -0.09 * r / 0.22, 0.82
    outer = lambda x, y: circle(cx, cy, r)(x, y) and not circle(cx + ox, cy + oy, r * k)(x, y)
    inner = lambda x, y: circle(cx, cy, r - s)(x, y) and not circle(cx + ox, cy + oy, r * k + s)(x, y)
    return [("ink", outer), ("erase", inner)]


def with_cloud(back, s, dx=0.06, dy=0.08):
    return back + outline(lambda d: cloud(d, dx, dy), s)


def moonphase(idx, s):
    """Moon phase tile icon, idx 0..7 (0 = new moon, 4 = full moon).

    Dark disc with the lit part erased; the terminator is the ellipse
    x = cos(theta) * sqrt(r^2 - y^2). Waxing phases (idx <= 4) are lit on the
    right, waning phases on the left. The ring is drawn last so the outline
    stays visible on every phase.
    """
    cx, cy, r = 0.5, 0.5, 0.30
    c = math.cos(idx * math.pi / 4)
    disc = circle(cx, cy, r)
    disc_in = circle(cx, cy, r - s)

    def lit(x, y):
        dx, dy = x - cx, y - cy
        if dx * dx + dy * dy > (r - s) ** 2:
            return False
        t = math.sqrt(max(0.0, (r - s) ** 2 - dy * dy))
        return dx > c * t if idx <= 4 else dx < -c * t

    ring = lambda x, y: disc(x, y) and not disc_in(x, y)
    return [("ink", disc), ("erase", lit), ("ink", ring)]


def uv_sun(level, s):
    """UV index tile icon, level 0..3 (0-2 low, 3-5 moderate, 6-7 high, 8+ very high):
    more and longer rays per level, the highest level additionally filled."""
    cx, cy, r = 0.5, 0.47, 0.19
    rays, ray_len, filled = ((4, 0.07, False), (8, 0.07, False), (8, 0.13, False), (8, 0.13, True))[level]
    ops = []
    if filled:
        ops.append(("ink", circle(cx, cy, r)))
    else:
        ops += [("ink", circle(cx, cy, r)), ("erase", circle(cx, cy, r - s))]
    for i in range(rays):
        a = 2 * math.pi * i / rays - math.pi / 2
        ops.append(("ink", capsule(cx + (r + 0.05) * math.cos(a), cy + (r + 0.05) * math.sin(a),
                                   cx + (r + 0.05 + ray_len) * math.cos(a), cy + (r + 0.05 + ray_len) * math.sin(a), s)))
    return ops


def sunshine(s):
    """Sunshine duration tile icon: sun above a horizon line."""
    ops = sun(0.5, 0.40, 0.15, s)
    ops.append(("ink", capsule(0.14, 0.80, 0.86, 0.80, s)))
    return ops


def tile_icons(s):
    """Icons for the three small info tiles on today; generated at 86 px only."""
    d = {"sunshine": sunshine(s)}
    for level in range(4):
        d[f"uv-{level}"] = uv_sun(level, s)
    for idx in range(8):
        d[f"moonphase-{idx}"] = moonphase(idx, s)
    return d


def wastebin(s):
    """Waste calendar icon: a wheelie bin (body outline, lid, handle, two wheels).
    Generated small (48 px) for the title row of the waste tile on home."""
    outer = polygon([(0.30, 0.34), (0.70, 0.34), (0.64, 0.84), (0.36, 0.84)])
    inner = polygon([(0.30 + s, 0.34 + s), (0.70 - s, 0.34 + s),
                     (0.64 - s, 0.84 - s), (0.36 + s, 0.84 - s)])
    ops = [("ink", outer), ("erase", inner)]
    ops.append(("ink", capsule(0.24, 0.26, 0.76, 0.26, s * 1.2)))  # lid
    ops.append(("ink", capsule(0.42, 0.17, 0.58, 0.17, s)))        # handle
    ops.append(("ink", circle(0.40, 0.90, s * 0.9)))               # wheel left
    ops.append(("ink", circle(0.60, 0.90, s * 0.9)))               # wheel right
    return ops


def waste_symbols(s):
    """Fraction symbols for the waste month grid (muell view), 40 px cells.
    Line style like the weather icons; wbaum is a filled silhouette because
    it reads best at small sizes. Names carry a leading w (waste)."""
    d = {}

    # Restmüll: simplified wheelie bin (body, lid, handle; no wheels at 40 px)
    outer = polygon([(0.32, 0.36), (0.68, 0.36), (0.62, 0.86), (0.38, 0.86)])
    inner = polygon([(0.32 + s, 0.36 + s), (0.68 - s, 0.36 + s),
                     (0.62 - s, 0.86 - s), (0.38 + s, 0.86 - s)])
    ops = [("ink", outer), ("erase", inner)]
    ops.append(("ink", capsule(0.26, 0.28, 0.74, 0.28, s * 1.2)))   # lid
    ops.append(("ink", capsule(0.44, 0.20, 0.56, 0.20, s)))         # handle
    d["wrest"] = ops

    # Bioabfall: leaf (lens of two circles) with midrib and stem
    outer = lambda x, y: circle(0.38, 0.50, 0.32)(x, y) and circle(0.62, 0.50, 0.32)(x, y)
    inner = lambda x, y: circle(0.38, 0.50, 0.32 - s)(x, y) and circle(0.62, 0.50, 0.32 - s)(x, y)
    ops = [("ink", outer), ("erase", inner)]
    ops.append(("ink", capsule(0.50, 0.28, 0.50, 0.72, s * 0.8)))   # midrib
    ops.append(("ink", capsule(0.50, 0.78, 0.50, 0.94, s)))         # stem
    d["wbio"] = ops

    # Papier: sheet with a filled dog-ear at the top right + three text lines
    outer = polygon([(0.26, 0.14), (0.60, 0.14), (0.74, 0.28), (0.74, 0.86), (0.26, 0.86)])
    inner = polygon([(0.26 + s, 0.14 + s), (0.60 - s, 0.14 + s), (0.74 - s, 0.28 + s),
                     (0.74 - s, 0.86 - s), (0.26 + s, 0.86 - s)])
    ops = [("ink", outer), ("erase", inner)]
    ops.append(("ink", polygon([(0.60, 0.14), (0.74, 0.28), (0.60, 0.28)])))  # dog-ear
    ops.append(("ink", capsule(0.34, 0.44, 0.66, 0.44, s * 0.7)))    # text lines
    ops.append(("ink", capsule(0.34, 0.58, 0.66, 0.58, s * 0.7)))
    ops.append(("ink", capsule(0.34, 0.72, 0.54, 0.72, s * 0.7)))
    d["wpap"] = ops

    # Gelber Sack: octagon bag bulging at the middle with rounded bottom,
    # gathered neck and two outward tie ears (variant C)
    outer = polygon([(0.34, 0.40), (0.66, 0.40), (0.74, 0.58), (0.72, 0.78), (0.60, 0.90),
                     (0.40, 0.90), (0.28, 0.78), (0.26, 0.58)])
    inner = polygon([(0.34 + s, 0.40 + s), (0.66 - s, 0.40 + s), (0.74 - s, 0.58),
                     (0.72 - s, 0.78 - s), (0.60 - s, 0.90 - s), (0.40 + s, 0.90 - s),
                     (0.28 + s, 0.78 - s), (0.26 + s, 0.58)])
    ops = [("ink", outer), ("erase", inner)]
    ops.append(("ink", capsule(0.36, 0.36, 0.64, 0.36, s * 1.1)))          # gathered neck
    ops.append(("ink", polygon([(0.40, 0.34), (0.30, 0.18), (0.48, 0.28)])))  # ear left
    ops.append(("ink", polygon([(0.60, 0.34), (0.70, 0.18), (0.52, 0.28)])))  # ear right
    d["wgelb"] = ops

    # Wertstoffmobil: van (box body, cab divider, two ring wheels)
    body = polygon([(0.14, 0.34), (0.60, 0.34), (0.74, 0.48), (0.74, 0.68), (0.14, 0.68)])
    inner = polygon([(0.14 + s, 0.34 + s), (0.60 - s, 0.34 + s), (0.74 - s, 0.48 + s),
                     (0.74 - s, 0.68 - s), (0.14 + s, 0.68 - s)])
    ops = [("ink", body), ("erase", inner)]
    ops.append(("ink", capsule(0.50, 0.36, 0.50, 0.66, s * 0.8)))   # cab divider
    ops.append(("ink", circle(0.30, 0.74, 0.07)))                   # wheels
    ops.append(("ink", circle(0.60, 0.74, 0.07)))
    ops.append(("erase", circle(0.30, 0.74, 0.07 - s)))
    ops.append(("erase", circle(0.60, 0.74, 0.07 - s)))
    d["wwert"] = ops

    # Christbaum: fir silhouette (three stacked triangles) with trunk
    ops = [("ink", polygon([(0.50, 0.08), (0.32, 0.34), (0.68, 0.34)])),
           ("ink", polygon([(0.50, 0.26), (0.26, 0.56), (0.74, 0.56)])),
           ("ink", polygon([(0.50, 0.46), (0.20, 0.78), (0.80, 0.78)]))]
    ops.append(("ink", capsule(0.50, 0.78, 0.50, 0.94, s * 1.2)))   # trunk
    d["wbaum"] = ops

    return d


def transit_symbols(s):
    """Mode symbols for the ÖPNV home tile, 48 px. Line style like the waste
    symbols. Names carry a leading t (transit): tram is a boxy railcar with a
    pantograph and a rail line, bus a wider rounded body without rail gear."""
    d = {}

    # Tram: body outline, two windows, pantograph on the roof, rail below
    outer = polygon([(0.26, 0.30), (0.74, 0.30), (0.74, 0.74), (0.26, 0.74)])
    inner = polygon([(0.26 + s, 0.30 + s), (0.74 - s, 0.30 + s),
                     (0.74 - s, 0.74 - s), (0.26 + s, 0.74 - s)])
    ops = [("ink", outer), ("erase", inner)]
    ops.append(("ink", capsule(0.34, 0.40, 0.46, 0.40, s * 0.8)))   # window left
    ops.append(("ink", capsule(0.54, 0.40, 0.66, 0.40, s * 0.8)))   # window right
    ops.append(("ink", capsule(0.34, 0.54, 0.66, 0.54, s * 0.8)))   # lower window band
    ops.append(("ink", capsule(0.50, 0.30, 0.50, 0.16, s)))         # pantograph stem
    ops.append(("ink", capsule(0.36, 0.14, 0.64, 0.14, s)))         # pantograph bar
    ops.append(("ink", capsule(0.50, 0.16, 0.40, 0.26, s * 0.8)))   # pantograph arm
    ops.append(("ink", circle(0.36, 0.80, s * 0.9)))                # wheel left
    ops.append(("ink", circle(0.64, 0.80, s * 0.9)))                # wheel right
    ops.append(("ink", capsule(0.14, 0.92, 0.86, 0.92, s)))         # rail
    d["tram"] = ops

    # Bus: rounded body, destination-sign strip, three single windows, a
    # double-door outline and two wheels — reads clearly next to the tram.
    outer = polygon([(0.12, 0.30), (0.88, 0.30), (0.88, 0.72), (0.82, 0.78),
                     (0.18, 0.78), (0.12, 0.72)])
    inner = polygon([(0.12 + s, 0.30 + s), (0.88 - s, 0.30 + s), (0.88 - s, 0.72 - s),
                     (0.82 - s, 0.78 - s), (0.18 + s, 0.78 - s), (0.12 + s, 0.72 - s)])
    ops = [("ink", outer), ("erase", inner)]
    ops.append(("ink", capsule(0.20, 0.38, 0.80, 0.38, s * 0.8)))   # destination sign
    ops.append(("ink", capsule(0.18, 0.50, 0.32, 0.50, s * 0.8)))   # window 1
    ops.append(("ink", capsule(0.38, 0.50, 0.52, 0.50, s * 0.8)))   # window 2
    ops.append(("ink", capsule(0.58, 0.50, 0.72, 0.50, s * 0.8)))   # window 3
    door = polygon([(0.76, 0.46), (0.84, 0.46), (0.84, 0.72), (0.76, 0.72)])
    door_in = polygon([(0.76 + s * 0.7, 0.46 + s * 0.7), (0.84 - s * 0.7, 0.46 + s * 0.7),
                       (0.84 - s * 0.7, 0.72 - s * 0.7), (0.76 + s * 0.7, 0.72 - s * 0.7)])
    ops.append(("ink", door))                                        # door outline
    ops.append(("erase", door_in))
    ops.append(("ink", capsule(0.80, 0.48, 0.80, 0.70, s * 0.6)))   # door centre split
    ops.append(("ink", circle(0.30, 0.84, s * 0.9)))                # wheel left
    ops.append(("ink", circle(0.70, 0.84, s * 0.9)))                # wheel right
    d["bus"] = ops

    return d


def precip(s, kind):
    ops = outline(lambda d: cloud(d, 0, -0.12), s)
    xs = (0.36, 0.53, 0.70)
    for i, x in enumerate(xs):
        if kind == "rain":
            ops.append(("ink", capsule(x, 0.72, x - 0.05, 0.88, s)))
        elif kind == "drizzle":
            ops.append(("ink", circle(x - 0.02, 0.78 + 0.06 * (i % 2), s * 0.8)))
        elif kind == "snow":
            for y in (0.76, 0.90):
                ops.append(("ink", circle(x + (0.06 if y > 0.8 else 0), y, s * 0.9)))
    if kind == "storm":
        ops.append(("ink", polygon([(0.56, 0.62), (0.40, 0.82), (0.51, 0.82), (0.45, 0.97),
                                    (0.64, 0.75), (0.53, 0.75), (0.60, 0.62)])))
    return ops


def icons(s):
    return {
        "sun": sun(0.5, 0.5, 0.2, s),
        "moon": moon(0.48, 0.52, 0.28, s),
        "partly": with_cloud(sun(0.36, 0.36, 0.13, s), s),
        "partly-night": with_cloud(moon(0.36, 0.38, 0.17, s), s),
        "cloud": outline(lambda d: cloud(d, 0, 0.02), s),
        "fog": [("ink", capsule(x1, y, x2, y, s)) for x1, x2, y in
                ((0.18, 0.70, 0.34), (0.30, 0.82, 0.48), (0.18, 0.74, 0.62), (0.32, 0.82, 0.76))],
        "drizzle": precip(s, "drizzle"),
        "rain": precip(s, "rain"),
        "snow": precip(s, "snow"),
        "storm": precip(s, "storm"),
    }


def render(ops, size):
    n = size * SS
    rows = []
    for py in range(size):
        row = bytearray()
        for px in range(size):
            ink = 0
            for sy in range(SS):
                for sx in range(SS):
                    x, y = (px * SS + sx + 0.5) / n, (py * SS + sy + 0.5) / n
                    for mode, shape in reversed(ops):
                        if shape(x, y):
                            ink += mode == "ink"
                            break
            row.append(255 - round(255 * ink / (SS * SS)))
        rows.append(bytes(row))
    return rows


def dots(filled, n=5, d=24, gap=43, stroke=4):
    """Rain-chance strip: n circles of diameter d, the first `filled` solid, the rest outlined."""
    w, h = gap * (n - 1) + d + 1, d + 1
    rows = []
    for py in range(h):
        row = bytearray()
        for px in range(w):
            ink = 0
            for sy in range(SS):
                for sx in range(SS):
                    x, y = px + (sx + 0.5) / SS, py + (sy + 0.5) / SS
                    k = min(n - 1, int(x // gap))
                    r = math.hypot(x - (k * gap + h / 2), y - h / 2)
                    ink += r <= d / 2 and (k < filled or r >= d / 2 - stroke)
            row.append(255 - round(255 * ink / (SS * SS)))
        rows.append(bytes(row))
    return rows


def png(rows):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    raw = b"".join(b"\x00" + r for r in rows)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", len(rows[0]), len(rows), 8, 0, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for size, stroke in SIZES.items():
        for name, ops in icons(stroke / size).items():
            rows = render(ops, size)
            assert len(rows) == size and all(len(r) == size for r in rows)
            ink = sum(255 - v for r in rows for v in r)
            assert ink > 0, f"{name} came out blank"
            (OUT / f"{name}-{size}.png").write_bytes(png(rows))
            print(f"{name}-{size}.png")
    for n in range(6):
        (OUT / f"dots-{n}.png").write_bytes(png(dots(n)))
        print(f"dots-{n}.png")
    for name, ops in tile_icons(SIZES[86] / 86).items():
        rows = render(ops, 86)
        ink = sum(255 - v for r in rows for v in r)
        assert ink > 0, f"{name} came out blank"
        (OUT / f"{name}-86.png").write_bytes(png(rows))
        print(f"{name}-86.png")
    wb_size, wb_stroke = 48, 3
    rows = render(wastebin(wb_stroke / wb_size), wb_size)
    ink = sum(255 - v for r in rows for v in r)
    assert ink > 0, "wastebin came out blank"
    (OUT / f"wastebin-{wb_size}.png").write_bytes(png(rows))
    print(f"wastebin-{wb_size}.png")
    for ws_size, ws_stroke in ((32, 2.5), (40, 3)):
        for name, ops in waste_symbols(ws_stroke / ws_size).items():
            rows = render(ops, ws_size)
            ink = sum(255 - v for r in rows for v in r)
            assert ink > 0, f"{name} came out blank"
            (OUT / f"{name}-{ws_size}.png").write_bytes(png(rows))
            print(f"{name}-{ws_size}.png")
    ts_size, ts_stroke = 48, 3
    for name, ops in transit_symbols(ts_stroke / ts_size).items():
        rows = render(ops, ts_size)
        ink = sum(255 - v for r in rows for v in r)
        assert ink > 0, f"{name} came out blank"
        (OUT / f"{name}-{ts_size}.png").write_bytes(png(rows))
        print(f"{name}-{ts_size}.png")


if __name__ == "__main__":
    sys.exit(main())
