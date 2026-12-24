"""Draws every Nikomimi logo file from one set of numbers: a hand-cut smiling head, also the "o" of the name, wearing one earbud.

Usage: python3 build.py. It also writes the app's copy, TonalPhone/Sources/App/FaceShape.swift.
"""
from math import cos, exp, hypot, radians, sin
from pathlib import Path

RED, INK, WHITE = "#E8272B", "#111111", "#FFFFFF"
HEAD, WOBBLE, NOSE, NOSE_WIDTH, NOSE_AT = 200, ((2, 3, 250), (3, 2.5, 200)), 23, 9.5, 8   # radius; (waves, height, phase); height, width and place in degrees
BULB, STEM, STEM_END, FILLET = 33, 36, 122, 12
BUD_AT, BUD_TILT = (-34, -16), -18
LINE = 15
EYE = ((92, -24), (96, 6), (142, 8), (148, -20))      # one curve each
SMILE = ((226, 62), (182, 122), (112, 132), (68, 92))   # starts outside the head, so it opens the outline


def head() -> list[tuple]:
    """The outline as curves: a circle that wanders a little, as if cut with scissors, and swells into a nose."""
    points = []
    for degree in [*range(NOSE_AT - 24, NOSE_AT + 25, 2), *range(NOSE_AT + 36, NOSE_AT + 330, 14)]:
        t = radians(degree)
        r = HEAD + sum(h * cos(n * t + radians(p)) for n, h, p in WOBBLE) + NOSE * exp(-abs((degree - NOSE_AT) / NOSE_WIDTH) ** 2.4)
        points.append((r * cos(t), r * sin(t)))
    n = len(points)
    gap = lambda p, q: hypot(q[0] - p[0], q[1] - p[1])

    def lean(i: int) -> list[float]:
        p, q, r = points[i - 1], points[i], points[(i + 1) % n]
        back, on = gap(p, q), gap(q, r)
        return [((q[k] - p[k]) / back * on + (r[k] - q[k]) / on * back) / (back + on) for k in (0, 1)]

    curves = []
    for i, p in enumerate(points):
        j = (i + 1) % n
        q, third, u, v = points[j], gap(p, points[j]) / 3, lean(i), lean(j)
        curves.append((p, (p[0] + u[0] * third, p[1] + u[1] * third), (q[0] - v[0] * third, q[1] - v[1] * third), q))
    return curves


def path(*curves: tuple) -> str:
    xy = lambda q: f"{q[0]:.1f} {q[1]:.1f}"
    return f"M{xy(curves[0][0])}" + "".join(f"C{xy(a)} {xy(b)} {xy(q)}" for _, a, b, q in curves)


def bud() -> str:
    inner = STEM - BULB
    y = ((BULB + FILLET) ** 2 - (inner + FILLET) ** 2) ** 0.5
    k = BULB / hypot(inner + FILLET, y)
    r = STEM / 2
    return (f"M{-BULB} 0A{BULB} {BULB} 0 1 1 {(inner + FILLET) * k:.2f} {y * k:.2f}A{FILLET} {FILLET} 0 0 0 {inner} {y:.2f}"
            f"V{STEM_END}A{r} {r} 0 0 1 {-BULB} {STEM_END}Z")


def face(skin: str, hole: str, line: float = LINE) -> str:
    x, y = BUD_AT
    lines = "".join(f'<path d="{path(c)}" fill="none" stroke="{hole}" stroke-width="{line}" stroke-linecap="round"/>' for c in (EYE, SMILE))
    return (f'<path d="{path(*head())}Z" fill="{skin}"/><g transform="translate({x} {y}) rotate({BUD_TILT})">'
            f'<path d="{bud()}" fill="{hole}"/></g>{lines}')


def at(x: float, y: float, s: float, body: str) -> str:
    return f'<g transform="translate({x} {y}) scale({s})">{body}</g>'


def strokes(ink: str, *lines: str) -> str:
    return f'<g fill="none" stroke="{ink}" stroke-width="34" stroke-linecap="round" stroke-linejoin="round">' + "".join(f'<path d="{d}"/>' for d in lines) + "</g>"


def word(ink: str, skin: str, hole: str) -> str:
    """nikomimi, x-height -11 to 217."""
    i = lambda x: f"M{x} 200V8M{x} -62V-61"
    m = lambda x: "".join([f"M{x} 200V6"] + [f"M{a} 80C{a} 30 {a + 28} 4 {a + 60} 4S{a + 116} 30 {a + 116} 80V200" for a in (x, x + 116)])
    return (strokes(ink, "M0 200V6M0 84C0 30 32 4 70 4S138 30 138 84V200", i(212), "M286 200V-90M286 128L392 6M326 84L400 200",
                    m(728), i(1034), m(1108), i(1414)) + at(556, 102, 0.55, face(skin, hole)))


def kana(ink: str) -> str:
    """\u30cb\u30b3\u30df\u30df"""
    mi = lambda x: f"M{x + 12} 22L{x + 142} 48M{x + 6} 92L{x + 136} 118M{x} 162L{x + 152} 194"
    return strokes(ink, "M20 40H150M0 170H172", "M250 40H400V170M244 170H400", mi(484), mi(714))


def svg(name: str, box: str, body: str) -> None:
    Path(__file__).with_name(name).write_text(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{box}">{body}</svg>\n')


def ground(w: int, h: int, fill: str) -> str:
    return f'<rect width="{w}" height="{h}" fill="{fill}"/>'


def swift() -> str:
    """The same curves for the app, as x and y of each start, handle, handle and end."""
    row = lambda c: "        [" + ", ".join(f"{v:.1f}" for q in c for v in q) + "],\n"
    return ("// Written by Tonal/art/logo/build.py; change the numbers there.\nenum FaceShape {\n"
            f"    static let line = {LINE:.1f}\n    static let eye = [{', '.join(f'{v:.1f}' for q in EYE for v in q)}]\n"
            f"    static let smile = [{', '.join(f'{v:.1f}' for q in SMILE for v in q)}]\n    static let head: [[Double]] = [\n"
            + "".join(map(row, head())) + "    ]\n}\n")


svg("mark.svg", "-215 -215 460 430", face(RED, WHITE))
svg("mark-mono.svg", "-215 -215 460 430", face(INK, WHITE))
svg("mark-small.svg", "-215 -215 460 430", face(RED, WHITE, line=22))
svg("icon.svg", "0 0 1024 1024", ground(1024, 1024, RED) + at(492, 512, 1.6, face(WHITE, RED)))
svg("wordmark.svg", "-30 -120 1475 350", word(INK, RED, WHITE))
svg("kana.svg", "-20 0 910 220", kana(INK))
tile = f'<rect width="300" height="300" rx="68" fill="{RED}"/>' + at(145, 150, 0.47, face(WHITE, RED))
svg("sheet.svg", "0 0 2400 1500", ground(2400, 1500, WHITE) + at(430, 450, 1.25, face(RED, WHITE)) + at(960, 360, 0.86, word(INK, RED, WHITE)) + at(952, 640, 0.4, kana(INK))
    + at(180, 1000, 1, tile) + at(690, 1150, 0.4, face(RED, WHITE)) + at(890, 1150, 0.2, face(RED, WHITE)) + at(1000, 1150, 0.08, face(RED, WHITE, 22))
    + at(1220, 1150, 0.4, face(INK, WHITE)) + f'<rect x="1480" y="1000" width="730" height="300" fill="{INK}"/>' + at(1580, 1125, 0.37, word(WHITE, WHITE, INK)))
Path(__file__).parents[3].joinpath("TonalPhone/Sources/App/FaceShape.swift").write_text(swift())
