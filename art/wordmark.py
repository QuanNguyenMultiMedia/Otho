"""Draws the README wordmark: "Tonal" stretched by the app's own EQ curve, moving through the six built-in presets.

Usage: python3 art/wordmark.py path/to/Gabarito[wght].ttf   (needs fonttools; Gabarito is OFL, on Google Fonts)
Writes wordmark-{dark,light}.svg and wordmark-still-{dark,light}.svg (for reduced motion) next to this file.
"""

import math
import sys
from pathlib import Path

from fontTools.pens.basePen import decomposeQuadraticSegment
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

# Same bands and gains as Preset.builtIn in Sources/Tonal/EQ.swift.
FREQS = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
PRESETS = {
    "Flat": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    "Bass": [6, 5, 3.5, 1.5, 0, 0, 0, 0, 0, 0],
    "Voice": [-4, -3, -1, 0, 1.5, 3, 3.5, 2.5, 0, -1],
    "Treble": [0, 0, 0, 0, 0, 0.5, 2, 3.5, 4.5, 5],
    "Loudness": [5, 3.5, 1, 0, -1, 0, 0, 1, 3, 4],
    "Night": [-6, -4, -2, 0, 1, 2, 2, 0, -2, -4],
}
STILL = "Loudness"
THEMES = {"dark": ("#f0f6fc", "#8b949e", "#2f8fff"), "light": ("#1f2328", "#59636e", "#007aff")}

RATE = 48000
WIDTH = 1600
MARGIN = 40  # room for the end dots and the round cap of the line
WORD_WIDTH = 1360
STRETCH = 0.075  # letter height gained per dB
GAP = 44  # between the tallest letter and the curve
DOT = 13
LINE = 9
HOLD, MOVE, SETTLE, OVERSHOOT = 1.5, 0.4, 0.3, 1.1


def biquad(kind: str, freq: float, gain: float) -> tuple[float, ...]:
    """RBJ cookbook filter with Q = 1, as in Biquad.init."""
    a, w = 10 ** (gain / 40), 2 * math.pi * freq / RATE
    c, alpha = math.cos(w), math.sin(w) / 2
    if kind == "peak":
        return 1 + alpha * a, -2 * c, 1 - alpha * a, 1 + alpha / a, -2 * c, 1 - alpha / a
    s, d = 2 * math.sqrt(a) * alpha, 1 if kind == "low" else -1
    return (
        a * ((a + 1) - d * (a - 1) * c + s), d * 2 * a * ((a - 1) - d * (a + 1) * c),
        a * ((a + 1) - d * (a - 1) * c - s), (a + 1) + d * (a - 1) * c + s,
        -d * 2 * ((a - 1) + d * (a + 1) * c), (a + 1) + d * (a - 1) * c - s,
    )


def response(gains: list[float], freq: float) -> float:
    """Gain in dB of the whole preset at one frequency."""
    z = complex(math.cos(w := 2 * math.pi * freq / RATE), -math.sin(w))
    total = 0.0
    for i, (f, g) in enumerate(zip(FREQS, gains)):
        b0, b1, b2, a0, a1, a2 = biquad("low" if i == 0 else "high" if i == 9 else "peak", f, g)
        total += 20 * math.log10(abs((b0 + b1 * z + b2 * z * z) / (a0 + a1 * z + a2 * z * z)))
    return total


def freq_at(x: float) -> float:
    return 20 * 1000 ** ((x - MARGIN) / (WIDTH - 2 * MARGIN))


def x_at(freq: float) -> float:
    return MARGIN + (WIDTH - 2 * MARGIN) * math.log(freq / 20) / math.log(1000)


def outline(font: TTFont, text: str) -> tuple[list, float]:
    """Text as a flat list of (command, points) in font units, and its advance width."""
    glyphs, cmap, segments, x = font.getGlyphSet(), font.getBestCmap(), [], 0.0
    for ch in text:
        pen = DecomposingRecordingPen(glyphs)
        glyphs[cmap[ord(ch)]].draw(pen)
        for op, pts in pen.value:
            pts = [(px + x, py) for px, py in pts]
            if op == "qCurveTo":
                segments += [("Q", list(s)) for s in decomposeQuadraticSegment(pts)]
            elif op in ("moveTo", "lineTo"):
                segments.append((op[0].upper(), pts))
            else:
                segments.append(("Z", []))
        x += glyphs[cmap[ord(ch)]].width
    return segments, x


def subdivide(segments: list, longest: float) -> list:
    """Cuts long edges so they can bend with the curve."""
    out, cur, start = [], (0, 0), (0, 0)
    for op, pts in segments:
        if op == "M":
            start = pts[0]
        if op == "Z":
            op, pts = ("L", [start]) if cur != start else ("Z", [])
            if op == "L":
                out += subdivide([("M", [cur]), ("L", pts)], longest)[1:]
            out.append(("Z", []))
            cur = start
            continue
        if op in "LQ":
            ctrl = pts[0] if op == "Q" else ((cur[0] + pts[0][0]) / 2, (cur[1] + pts[0][1]) / 2)
            n = max(1, math.ceil(math.dist(cur, pts[-1]) / longest))
            p0, p2 = cur, pts[-1]

            def at(t: float, u: float) -> tuple[float, float]:
                """Blossom of the quadratic: endpoint when t == u, control point otherwise."""
                k0, k1, k2 = (1 - t) * (1 - u), t * (1 - u) + u * (1 - t), t * u
                return tuple(k0 * a + k1 * b + k2 * c for a, b, c in zip(p0, ctrl, p2))

            out += [("Q", [at(i / n, (i + 1) / n), at((i + 1) / n, (i + 1) / n)]) for i in range(n)]
        else:
            out.append((op, pts))
        cur = pts[-1]
    return out


def fmt(segments: list) -> str:
    return "".join(op + " ".join(f"{x:.1f} {y:.1f}".replace(".0", "") for x, y in pts) for op, pts in segments)


def main(font_path: str) -> None:
    bold = instantiateVariableFont(TTFont(font_path), {"wght": 900})
    small = instantiateVariableFont(TTFont(font_path), {"wght": 600})

    raw, _ = outline(bold, "Tonal")
    xs = [x for _, pts in raw for x, _ in pts]
    top = max(y for _, pts in raw for _, y in pts)
    k = WORD_WIDTH / (max(xs) - min(xs))
    left = (WIDTH - WORD_WIDTH) / 2 - min(xs) * k
    word = subdivide([(op, [(left + x * k, y * k) for x, y in pts]) for op, pts in raw], 45)
    ascent = top * k

    def stretch(gains: list[float], x: float) -> float:
        return 1 + STRETCH * response(gains, freq_at(x))

    tallest = max(stretch(g, x) for g in PRESETS.values() for x in range(MARGIN, WIDTH - MARGIN, 10))
    baseline = ascent * tallest * 1.04 + GAP + DOT + LINE

    def curve_y(gains: list[float], x: float) -> float:
        return baseline - ascent * stretch(gains, x) - GAP

    def letters(gains: list[float]) -> str:
        def warp(p: tuple[float, float]) -> tuple[float, float]:
            return p[0], baseline - (p[1] * stretch(gains, p[0]) if p[1] > 0 else p[1])

        out, cur = [], (0.0, 0.0)
        for op, pts in word:
            if op == "Q":
                # Warp the middle of the edge, not its handle: moving handles alone leaves visible corners.
                c, end = pts
                a, m, b = warp(cur), warp(tuple((p + 2 * q + r) / 4 for p, q, r in zip(cur, c, end))), warp(end)
                out.append(("Q", [tuple(2 * n - (p + r) / 2 for p, n, r in zip(a, m, b)), b]))
            else:
                out.append((op, [warp(p) for p in pts]))
            cur = pts[-1] if pts else cur
        return fmt(out)

    def line(gains: list[float]) -> str:
        xs = [MARGIN + i * (WIDTH - 2 * MARGIN) / 70 for i in range(71)]
        pts = [(x, curve_y(gains, x)) for x in xs]
        # Samples steer the curve and it passes through their midpoints, so the joints never show.
        mids = [((a[0] + b[0]) / 2, (a[1] + b[1]) / 2) for a, b in zip(pts[1:-1], pts[2:-1])] + [pts[-1]]
        return f"M{pts[0][0]:.0f} {pts[0][1]:.1f}" + "".join(
            f"Q{c[0]:.0f} {c[1]:.1f} {m[0]:.0f} {m[1]:.1f}" for c, m in zip(pts[1:-1], mids))

    label_size = 46
    unit = label_size / small["head"].unitsPerEm
    drawn = {name: outline(small, name) for name in PRESETS}
    label_gap = (WORD_WIDTH - sum(w for _, w in drawn.values()) * unit) / (len(PRESETS) - 1)
    label_y = baseline + 112
    height = round(label_y + 24)

    # One loop: hold a preset, swing past the next one, settle on it.
    names = list(PRESETS)
    step = HOLD + MOVE + SETTLE
    total = step * len(names)
    times, frames = [], []
    for i, name in enumerate(names):
        here, there = PRESETS[name], PRESETS[names[(i + 1) % len(names)]]
        past = [a + (b - a) * OVERSHOOT for a, b in zip(here, there)]
        times += [i * step, i * step + HOLD, i * step + HOLD + MOVE]
        frames += [here, here, past]
    times.append(total)
    frames.append(PRESETS[names[0]])
    key_times = ";".join(f"{t / total:.4f}" for t in times)
    splines = ";".join(["0 0 1 1", ".4 0 .2 1", ".4 0 .4 1"] * len(names))

    def animate(attr: str, values: list[str]) -> str:
        return (f'<animate attributeName="{attr}" dur="{total:g}s" repeatCount="indefinite" calcMode="spline" '
                f'keyTimes="{key_times}" keySplines="{splines}" values="{";".join(values)}"/>')

    for theme, (ink, quiet, accent) in THEMES.items():
        for still in (False, True):
            rest = PRESETS[STILL if still else names[0]]
            move = (lambda *_: "") if still else animate
            parts = [
                f'<path fill="{ink}" d="{letters(rest)}">{move("d", [letters(f) for f in frames])}</path>',
                f'<path fill="none" stroke="{accent}" stroke-width="{LINE}" stroke-linecap="round" stroke-linejoin="round" '
                f'd="{line(rest)}">{move("d", [line(f) for f in frames])}</path>',
            ]
            for f in FREQS:
                x = x_at(f)
                ys = [f"{curve_y(g, x):.1f}" for g in frames]
                parts.append(f'<circle fill="{ink}" cx="{x:.1f}" cy="{curve_y(rest, x):.1f}" r="{DOT}">{move("cy", ys)}</circle>')
            x = (WIDTH - WORD_WIDTH) / 2
            for i, name in enumerate(names):
                segs, w = drawn[name]
                d = "".join(op + " ".join(f"{x + px * unit:.1f} {label_y - py * unit:.1f}" for px, py in pts) for op, pts in segs)
                lit = name == (STILL if still else names[0])
                # Lit from the moment the curve starts moving to it until it starts moving away.
                on = (i * step - MOVE - SETTLE) % total / total
                off = (i * step + HOLD) / total
                marks = [(0, accent), (off, quiet), (on, accent)] if i == 0 else [(0, quiet), (on, accent), (off, quiet)]
                fade = "" if still else (
                    f'<animate attributeName="fill" dur="{total:g}s" repeatCount="indefinite" calcMode="discrete" '
                    f'keyTimes="{";".join(f"{t:.4f}" for t, _ in marks)}" values="{";".join(c for _, c in marks)}"/>')
                parts.append(f'<path fill="{accent if lit else quiet}" d="{d}">{fade}</path>')
                x += w * unit + label_gap
            svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {WIDTH} {height}" role="img" '
                   f'aria-label="Tonal">{"".join(parts)}</svg>\n')
            out = Path(__file__).with_name(f"wordmark-{'still-' if still else ''}{theme}.svg")
            out.write_text(svg)
            print(out.name, len(svg) // 1024, "KB", f"{WIDTH}x{height}")


main(sys.argv[1])
