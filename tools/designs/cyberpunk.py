"""Cyberpunk: neon in the dark – lopsided cut corners, cyan lines with a magenta shadow beside them, hazard stripes,
scan lines."""
from .draw import *


def neon(d, w=1.1, col="line", op=0.22):
    return stroke(d, w + 3.4, col, op) + stroke(d, w, col)


def glitch(d, w=1.0):
    """The line twice: magenta a little beside the cyan one."""
    return at(1.2, 1.2, stroke(d, w, "accent", 0.7)) + neon(d, w)


def lop(x0, y0, x1, y1, c):
    """A big cut in the upper left and lower right corner, square elsewhere."""
    return f"M{n(x0 + c)} {n(y0)}H{n(x1)}V{n(y1 - c)}L{n(x1 - c)} {n(y1)}H{n(x0)}V{n(y0 + c)}Z"


def design():
    P = {}
    states = {"normal": {"line": ["line", 0.75]}, "hover": {"line": "line_hi", "fill": "surface3", "fill_hi": "surface3+"}, "pressed": {"line": "accent", "fill": "bg", "fill_hi": "bg"},
              "disabled": {"line": ["line", 0.3], "fill": "surface2", "fill_hi": "surface2"}, "_on": {"line": "accent", "fill": "accent_dim--", "fill_hi": "accent_dim-"}}
    common(P, cut, 4, lambda d, w: stroke(d, 3, "dark") + stroke(d, w, "line"), states, corner=stroke("M4 10L10 4", 1.4, "accent"))
    P["input"]["states"]["focus"] = {"line": "accent"}
    box = cut(1.8, 1.8, 16.2, 16.2, 3.5)
    P["check_on"] = icon(fill(box, "accent") + stroke(box, 1.4, "line_hi") + stroke("M5 9.2L8 12.2L13.4 6", 2.2, "on_accent", 1, "miter", "square"), 18)
    # card: lopsided cut corners, a glitching neon line, a data strip on top
    f = lop(5, 5, 107, 107, 16)
    cor = stroke("M5 26V21L21 5H26", 2.6, "dark") + glitch("M5 26V21L21 5H26", 1.4) + fill("M30 2.4H44V5H30Z", "accent") + fill("M47 2.4H51V5H47Z", "line_hi")
    P["card"] = part(shaded(f) + stroke(f, 3, "dark") + neon(f, 1, "line", 0.14) + stroke(lop(9, 9, 103, 103, 13), 0.6, "accent", 0.35) + cor + at(112, 112, cor, 180),
                     112, 112, 46, (20, 18, 20, 18), line=5, edge=9)
    f2 = lop(2.4, 2.4, 49.6, 49.6, 8)
    P["card.light"] = part(fill(f2, "fill") + stroke(f2, 1.1, "line") + fill("M14 1H22V3H14Z", "accent"), 52, 52, 16, (14, 12, 14, 12), line=2.4, edge=6)
    f3 = cut(1.4, 1.4, 26.6, 26.6, 4)
    P["inset"] = part(fill(f3, "bg-", 0.8) + stroke(f3, 1, "line", 0.4), 28, 28, 7)
    fr = lop(2, 2, 44, 44, 8)
    P["popup"] = part(fill(fr, "surface2") + stroke(fr, 3, "dark") + neon(fr, 1, "line", 0.14) + stroke(lop(5.4, 5.4, 40.6, 40.6, 6), 0.6, "accent", 0.3), 46, 46, 14, (13, 11, 13, 11))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M38 0V40", 3.6, "dark") + glitch("M37.4 0V40", 1), 40, 40, (4, 4, 8, 4))
    # title plate: a slanted tag with hazard stripes at the ends
    body = "M30 3H138L130 29H22Z"
    ends = fill("M6 6H20L15 26H1Z", "warning", 0.85) + fill("M8 6H11L6 26H3ZM14 6H17L12 26H9Z", "dark", 0.85)
    P["plate"] = part(both(ends, 160) + shaded(body) + stroke(body, 3, "dark") + glitch(body, 1.1), 160, 32, (40, 0, 40, 0), (44, 4, 44, 4))
    pb = lop(1.8, 1.8, 66.2, 28.2, 8)
    P["primary"] = part(shaded(pb) + stroke(pb, 3.4, "dark") + stroke(pb, 1.4, "line_hi"), 68, 30, (12, 0, 12, 0), (16, 6, 16, 6),
                        states={"normal": {"fill": "accent", "fill_hi": "accent+", "line_hi": "accent+"}, "hover": {"fill": "accent+", "fill_hi": "accent+", "line_hi": "text"},
                                "pressed": {"fill": "accent_dim-", "fill_hi": "accent_dim", "line_hi": "line"}, "disabled": {"fill": "surface2", "fill_hi": "surface2", "line_hi": ["line", 0.4]}})
    b = lop(4, 2, 58, 34, 7)
    P["nav"] = part(shaded(b) + stroke(b, 3, "dark") + stroke(b, 1.1, "line") + fill("M4 9H6.6V27H4Z", "accent"), 60, 36, (12, 0, 9, 0),
                    states={"normal": {"line": ["line", 0.0], "fill": ["fill", 0.0], "fill_hi": ["fill_hi", 0.0], "dark": ["dark", 0.0], "accent": ["accent", 0.0]}, "hover": {"line": ["line", 0.5], "fill": "surface3", "fill_hi": "surface3+", "accent": ["accent", 0.5]},
                            "pressed": {"fill": "accent_dim--", "fill_hi": "accent_dim-", "line": "accent"}})
    c = lop(1.5, 1.5, 38.5, 18.5, 5)
    P["chip"] = part(fill(c, "fill") + stroke(c, 1.1, "line"), 40, 20, (9, 0, 9, 0), (12, 2, 12, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.5]}, "hover": {"fill": "surface3", "line": "line"}, "pressed": {"fill": "accent_dim--", "line": "accent"}, "disabled": {"fill": "surface", "line": ["line", 0.2]}})
    P["tab"] = part(vgrad("g", "accent", "accent", 0.0, 0.24) + '<path d="M0 0H44V28H0Z" fill="url(#g)"/>' + stroke("M0 29H44", 3.2, "dark") + neon("M0 29H44", 1.4, "accent", 0.35), 44, 32, (4, 0, 4, 0))
    bars(P, stroke("M15 2H8L2 8L8 14H15", 3, "dark") + glitch("M15 2H8L2 8L8 14H15", 1), fill_d="M12 2H48L54 8L48 14H12L6 8Z", start=8, tip=0)
    slider(P, stroke("M11 2.4H7L5 6L7 9.6H11", 2.4, "dark") + stroke("M11 2.4H7L5 6L7 9.6H11", 1, "line"),
           fill(lop(1, 1, 19, 19, 6), "dark") + fill(lop(2.6, 2.6, 17.4, 17.4, 5), "accent") + fill(lop(6.4, 6.4, 13.6, 13.6, 2.6), "on_accent"))
    P["slider_fill"]["svg"] = P["slider_fill"]["svg"].replace("{line_hi}", "{accent}")
    scrolls(P, cut, 2.5, cut)
    radios(P, cut(1.8, 1.8, 16.2, 16.2, 4), cut(5.2, 5.2, 12.8, 12.8, 2))
    P["sep_gem"] = icon(stroke("M2 8H17M31 8H46", 1, "line", 0.7) + fill("M19 4H29L27 12H17Z", "dark") + fill("M20 5H28L26.6 11H18.6Z", "accent") + fill("M33 6H36V10H33ZM38 6H40V10H38Z", "line_hi", 0.8), 48, 16)
    P["trail"] = trail(fill("M2 3H9L7 9H0Z", "accent") + fill("M10.6 3H12.6L10.6 9H8.6Z", "line_hi"), 13)
    # frame around a view: a neon rail, lopsided corners with hazard stripes
    s = 180
    rail = stroke(rect(3, 3, s - 3, s - 3), 3.6, "dark") + neon(rect(3, 3, s - 3, s - 3), 1, "line", 0.16) + stroke(rect(12.4, 12.4, s - 12.4, s - 12.4), 0.6, "accent", 0.35)
    cor = (fill("M2 2H44L34 12H12V34L2 44Z", "surface3") + stroke("M2 2H44L34 12H12V34L2 44Z", 2, "dark") + glitch("M2 2H44L34 12H12V34L2 44Z", 1)
           + fill("M16 4.4H22L20 9.6H14ZM24 4.4H30L28 9.6H22Z", "warning", 0.85))
    edge = fill("".join(f"M{x} 7.4H{x + 6}V9H{x}Z" for x in range(60, 120, 10)), "line_hi", 0.5)
    P["window"] = window(rail + sides(edge, s) + four(cor, s, s), s, 72, 15)
    P["window_mid"] = icon(fill("M16 2H64L58 12H22Z", "dark") + glitch("M16 2H64L58 12H22Z", 1) + fill("M30 5H38L37 9H29ZM41 5H51L50 9H40Z", "accent"), 80, 14)
    scan = "".join(f"M0 {y}H96" for y in range(2, 96, 4))
    P["backdrop"] = icon(stroke(scan, 1, "line", 0.025) + stroke("M0 .5H96M.5 0V96", 1, "accent", 0.04), 96)
    return {
        "dmc_theme": 1, "id": "cyberpunk", "name": {"en": "Cyberpunk", "de": "Cyberpunk"}, "author": "Table Imp", "version": "1.0",
        "colors": {"bg": "#0d0a14", "surface": "#120e1c", "surface2": "#0f0b18", "surface3": "#1f1830", "border": "#3d2f5c", "text": "#f1ebff", "muted": "#b5a8d6", "faint": "#8074a2",
                   "accent": "#ff2bd6", "accent_dim": "#8a1677", "on_accent": "#1a0316", "danger": "#ff3b5c", "success": "#3cffb0", "warning": "#ffe14a", "info": "#2bd9ff"},
        "inks": {"line": "#2bd9ff", "line_hi": "#b8f6ff", "dark": "#05030a", "fill": "#120e1e", "fill_hi": "#1b1531", "title": "#ff9cec"},
        "tv": {"paper": "#ece8f4", "paper_border": "#8a1677", "ink": "#140f20", "ink_accent": "#6a0f5c", "backdrop": "#06040a"},
        "radius": 1,
        "heading": {"uppercase": True, "fonts": ["Avenir Next Condensed", "DIN Condensed"], "weight": 700, "small": True},
        "icons": {"stroke": 1.6, "cap": "square", "join": "miter", "glow": 0.7},
        "font": ("orbitron", "Orbitron[wght].ttf", "Orbitron.ttf"),
        "parts": P,
    }
