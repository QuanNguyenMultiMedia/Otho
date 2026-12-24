"""Draws every Tonal logo file from one set of numbers: a round head that is also the "o" of the name, wearing one earbud.

Usage: python3 build.py. TonalPhone/Sources/App/Face.swift draws the same numbers; change both together.
"""
from math import acos, cos, degrees, hypot, radians, sin
from pathlib import Path

RED, INK, WHITE = "#E8272B", "#111111", "#FFFFFF"
HEAD, NOSE, NOSE_AT, NOSE_ANGLE, SOFT = 200, 21, 203, 9, 9   # radius, radius, distance, degrees below level, join
BULB, STEM, STEM_END, FILLET = 33, 36, 122, 12
BUD_AT, BUD_TILT = (-20, -14), -18


def head() -> str:
    """The outline: head and nose, joined by two small hollows."""
    # Angle at the head's centre between the nose and each hollow's centre.
    a, b, c = HEAD + SOFT, NOSE_AT, NOSE + SOFT
    off = degrees(acos((a * a + b * b - c * c) / (2 * a * b)))
    nose = (NOSE_AT * cos(radians(NOSE_ANGLE)), NOSE_AT * sin(radians(NOSE_ANGLE)))
    p = []
    for angle in (NOSE_ANGLE + off, NOSE_ANGLE - off):
        u = (cos(radians(angle)), sin(radians(angle)))
        hollow = (a * u[0], a * u[1])
        k = NOSE / c
        p.append(((HEAD * u[0], HEAD * u[1]), (nose[0] + (hollow[0] - nose[0]) * k, nose[1] + (hollow[1] - nose[1]) * k)))
    (low_head, low_nose), (high_head, high_nose) = p
    xy = lambda q: f"{q[0]:.2f} {q[1]:.2f}"
    return (f"M{xy(low_head)}A{HEAD} {HEAD} 0 1 1 {xy(high_head)}A{SOFT} {SOFT} 0 0 0 {xy(high_nose)}"
            f"A{NOSE} {NOSE} 0 0 1 {xy(low_nose)}A{SOFT} {SOFT} 0 0 0 {xy(low_head)}Z")


def bud() -> str:
    inner = STEM - BULB
    y = ((BULB + FILLET) ** 2 - (inner + FILLET) ** 2) ** 0.5
    k = BULB / hypot(inner + FILLET, y)
    r = STEM / 2
    return (f"M{-BULB} 0A{BULB} {BULB} 0 1 1 {(inner + FILLET) * k:.2f} {y * k:.2f}A{FILLET} {FILLET} 0 0 0 {inner} {y:.2f}"
            f"V{STEM_END}A{r} {r} 0 0 1 {-BULB} {STEM_END}Z")


def face(skin: str, hole: str, eye: bool = True) -> str:
    lid = f'<path d="M108 -14a21 21 0 0 0 42 0" fill="none" stroke="{hole}" stroke-width="11" stroke-linecap="round"/>' if eye else ""
    x, y = BUD_AT
    return (f'<path d="{head()}" fill="{skin}"/><g transform="translate({x} {y}) rotate({BUD_TILT})">'
            f'<path d="{bud()}" fill="{hole}"/></g>{lid}')


def at(x: float, y: float, s: float, body: str) -> str:
    return f'<g transform="translate({x} {y}) scale({s})">{body}</g>'


def word(ink: str, skin: str, hole: str) -> str:
    """tonal, x-height 0 to 200. Round letters go 3 past the lines so they look the same height."""
    s = f'fill="none" stroke="{ink}" stroke-width="17"'
    return (f'<path {s} d="M48 -62V143Q48 191.500 96 191.500H116M0 8.500H108"/>' + at(262, 100, 0.53, face(skin, hole))
            + f'<path {s} d="M446 200V0M446 82A76 76 0 0 1 598 82V200"/>'
              f'<path {s} d="M858 0V200M858 100A94.500 94.500 0 1 1 669 100A94.500 94.500 0 1 1 858 100"/>'
              f'<path {s} d="M930 -92V200"/>')


def svg(name: str, box: str, body: str) -> None:
    Path(__file__).with_name(name).write_text(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{box}">{body}</svg>\n')


def ground(w: int, h: int, fill: str) -> str:
    return f'<rect width="{w}" height="{h}" fill="{fill}"/>'


svg("mark.svg", "-210 -210 445 420", face(RED, WHITE))
svg("mark-mono.svg", "-210 -210 445 420", face(INK, WHITE))
svg("mark-small.svg", "-210 -210 445 420", face(RED, WHITE, eye=False))
svg("icon.svg", "0 0 1024 1024", ground(1024, 1024, RED) + at(500, 512, 1.6, face(WHITE, RED)))
svg("wordmark.svg", "-10 -110 960 330", word(INK, RED, WHITE))
tile = f'<rect width="300" height="300" rx="68" fill="{RED}"/>' + at(147, 150, 0.47, face(WHITE, RED))
svg("sheet.svg", "0 0 2400 1500", ground(2400, 1500, WHITE) + at(500, 470, 1.25, face(RED, WHITE)) + at(1160, 400, 1, word(INK, RED, WHITE))
    + at(250, 1000, 1, tile) + at(760, 1150, 0.4, face(RED, WHITE)) + at(960, 1150, 0.2, face(RED, WHITE)) + at(1070, 1150, 0.08, face(RED, WHITE, False))
    + at(1290, 1150, 0.4, face(INK, WHITE)) + f'<rect x="1560" y="1000" width="590" height="300" fill="{INK}"/>' + at(1660, 1125, 0.4, word(WHITE, WHITE, INK)))
