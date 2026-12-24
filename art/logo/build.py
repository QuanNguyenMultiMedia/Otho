"""Draws the Tonal mark, icon, wordmark and overview sheet. Usage: python3 art/logo/build.py

Everything sits on a 40-unit grid and uses only straight lines and circle arcs. The earbud is a hole, so it takes the
colour of whatever is behind the mark.
"""

from pathlib import Path

OUT = Path(__file__).parent
ORANGE, INK, PAPER = "#FF5C1C", "#1B1A18", "#F2EFE6"

HEAD = "M0 240A240 240 0 0 1 480 240V280A80 80 0 0 1 560 360H480A40 40 0 0 1 480 440A120 120 0 0 1 360 560H240V640H0Z"
HAIR = "M0 240A240 240 0 0 1 480 240H200V400H0Z"
# The face starts under the hair instead of behind it, so no skin colour shows around the hair.
FACE = "M200 240H480V280A80 80 0 0 1 560 360H480A40 40 0 0 1 480 440A120 120 0 0 1 360 560H240V640H0V400H200Z"
BUD = "M160 280A80 80 0 1 1 240 360H224V448A32 32 0 0 1 160 448Z"
EYE = "M352 312A40 40 0 0 0 432 312"
SIZE = (560, 640)


def mask(name: str) -> str:
    return f'<mask id="{name}" maskUnits="userSpaceOnUse" x="-10" y="-10" width="600" height="670"><path d="M-10 -10H590V660H-10Z" fill="#fff"/><path d="{BUD}" fill="#000"/></mask>'


def mark(skin: str, hair: str, name: str = "bud") -> str:
    eye = f'<path d="{EYE}" fill="none" stroke="{hair}" stroke-width="22"/>'
    return f'{mask(name)}<g mask="url(#{name})"><path d="{FACE}" fill="{skin}"/><path d="{HAIR}" fill="{hair}"/></g>{eye}'


def solo(color: str, name: str = "solo") -> str:
    """One colour, no eye: menu bar and other tiny sizes."""
    return f'{mask(name)}<path mask="url(#{name})" d="{HEAD}" fill="{color}"/>'


def word(color: str) -> str:
    """t o n a l from the same circle and bar as the earbud: x-height 160, stroke 56. 736 wide, baseline at 240."""
    ring = lambda x: f"M{x} 160a80 80 0 1 1 160 0a80 80 0 1 1 -160 0ZM{x + 54} 160a26 26 0 1 0 52 0a26 26 0 1 0 -52 0Z"
    d = [
        "M24 24H80V80H128V132H80V240H24V132H0V80H24Z",
        ring(144),
        "M328 240V160A80 80 0 0 1 488 160V240H434V160A26 26 0 0 0 382 160V240Z",
        "M592 80H672V240H592A80 80 0 0 1 592 80ZM566 160a26 26 0 1 0 52 0a26 26 0 1 0 -52 0Z",
        "M698 0H752V240H698Z",
    ]
    return "".join(f'<path d="{p}" fill="{color}"/>' for p in d)


def svg(w: int, h: int, body: str, bg: str | None = None) -> str:
    ground = f'<rect width="{w}" height="{h}" fill="{bg}"/>' if bg else ""
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" role="img" aria-label="Tonal">{ground}{body}</svg>\n'


def at(x: float, y: float, s: float, body: str) -> str:
    return f'<g transform="translate({x} {y}) scale({s})">{body}</g>'


def icon(name: str = "icon") -> str:
    """1024 square. The neck runs off the bottom edge, so the head stands in the icon."""
    s, x, y = 1.125, 232, 214  # 1.125 keeps the neck on whole pixels
    neck = f'<rect y="630" width="240" height="{(1024 - y) / s - 630}" fill="{PAPER}"/>'
    return f'<rect width="1024" height="1024" fill="{ORANGE}"/>' + at(x, y, s, neck + mark(PAPER, INK, name))


def main() -> None:
    files = {
        "mark.svg": svg(*SIZE, mark(ORANGE, INK)),
        "mark-mono.svg": svg(*SIZE, solo(INK)),
        "icon.svg": svg(1024, 1024, icon()),
        "wordmark.svg": svg(752, 240, word(INK)),
        "lockup.svg": svg(1472, 640, mark(ORANGE, INK) + at(720, 400, 1, word(INK))),
    }
    round_icon = lambda x, y, s, n: at(x, y, s, f'<clipPath id="c{n}"><rect width="1024" height="1024" rx="230"/></clipPath><g clip-path="url(#c{n})">{icon(n)}</g>')
    files["sheet.svg"] = svg(2400, 1500, "".join([
        at(0, 0, 1500 / 1024, icon("a")),
        f'<rect x="1500" width="900" height="750" fill="{PAPER}"/>',
        at(1640, 215, 0.5, mark(ORANGE, INK, "b")), at(1970, 415, 0.4, word(INK)),
        f'<rect x="1500" y="750" width="900" height="750" fill="{INK}"/>',
        round_icon(1640, 1000, 0.25, "d"), round_icon(1964, 1128, 0.125, "e"), at(2160, 1192, 0.1, solo(PAPER, "f")),
    ]))
    for name, text in files.items():
        (OUT / name).write_text(text)


if __name__ == "__main__":
    main()
