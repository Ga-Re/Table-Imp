"""Parchment: a light design – brown ink on parchment, double rules, curled flourishes in the corners, red sealing wax."""
from .draw import *


def ink(d, w=1.2, col="line", op=1.0):
    return stroke(d, w, col, op, "round", "round")


def seal(x, y, r):
    """A drop of red sealing wax with a pressed star."""
    return fill(poly(x, y, r, 11, 8), "accent-") + fill(circle(x, y, r * 0.78), "accent") + stroke(circle(x, y, r * 0.5), 0.7, "accent+", 0.8) + fill(star(x, y, r * 0.36, 0.42, 4), "accent+")


def curl(s=1.0):
    """Flourish for an upper left corner: an arc that ends in two small spirals."""
    k = lambda v: n(v * s)
    return (ink(f"M{k(4)} {k(30)}C{k(4)} {k(14)} {k(14)} {k(4)} {k(30)} {k(4)}", 1.3)
            + ink(f"M{k(30)} {k(4)}C{k(36)} {k(4)} {k(38)} {k(9)} {k(34.5)} {k(10.5)}C{k(32)} {k(11.5)} {k(30.4)} {k(9)} {k(32.4)} {k(8)}", 1)
            + ink(f"M{k(4)} {k(30)}C{k(4)} {k(36)} {k(9)} {k(38)} {k(10.5)} {k(34.5)}C{k(11.5)} {k(32)} {k(9)} {k(30.4)} {k(8)} {k(32.4)}", 1)
            + ink(f"M{k(9)} {k(20)}C{k(10)} {k(14)} {k(14)} {k(10)} {k(20)} {k(9)}", 0.8, "line", 0.7))


def design():
    P = {}
    states = {"normal": {"line": ["line", 0.75]}, "hover": {"line": "line_hi", "fill": "surface3", "fill_hi": "surface"}, "pressed": {"line": "accent", "fill": "surface3-", "fill_hi": "surface3"},
              "disabled": {"line": ["line", 0.3], "fill": "surface2", "fill_hi": "surface2"}, "_on": {"line": "accent", "fill": "surface3-", "fill_hi": "surface3"}}
    common(P, rounded, 2.5, lambda d, w: stroke(d, w, "line"), states, corner=ink("M4.5 12C4.5 8 8 4.5 12 4.5", 0.9, "line", 0.75))
    P["danger"]["states"] = {"normal": {"fill": "surface", "fill_hi": "surface", "line": "danger"}, "hover": {"fill": "surface3", "fill_hi": "surface", "line": "danger-"},
                             "pressed": {"fill": "surface3-", "fill_hi": "surface3", "line": "danger-"}, "disabled": {"fill": "surface2", "fill_hi": "surface2", "line": ["danger", 0.3]}}
    P["input"]["states"]["read_only"] = {"line": ["line", 0.25], "bg-": "surface2"}
    # card: a double rule, a flourish in every corner
    f = rect(4.6, 4.6, 99.4, 99.4)
    P["card"] = part(shaded(f) + stroke(f, 1.5, "line") + stroke(rect(8.4, 8.4, 95.6, 95.6), 0.7, "line", 0.6) + four(curl(), 104, 104), 104, 104, 40, (20, 18, 20, 18), line=4.6, edge=8)
    f2 = rect(2.4, 2.4, 45.6, 45.6)
    P["card.light"] = part(fill(f2, "fill") + stroke(f2, 1.1, "line") + four(ink("M6 13C6 9 9 6 13 6", 0.8, "line", 0.7), 48, 48), 48, 48, 15, (14, 12, 14, 12), line=2.4, edge=5)
    f3 = rect(1.4, 1.4, 22.6, 22.6)
    P["inset"] = part(fill(f3, "surface", 0.85) + stroke(f3, 0.9, "line", 0.45), 24, 24, 6)
    fr = rect(1.6, 1.6, 42.4, 42.4)
    P["popup"] = part(fill(fr, "surface2") + stroke(fr, 1.3, "line") + stroke(rect(4.8, 4.8, 39.2, 39.2), 0.6, "line", 0.5), 44, 44, 11, (12, 11, 12, 11))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M37.6 0V40", 1.2, "line") + stroke("M35 0V40", 0.6, "line", 0.6), 40, 40, (4, 4, 8, 4))
    # title plate: a ribbon with swallow tails folded behind
    tail = "M30 8H6L13 16L6 24H30Z"
    ends = fill(tail, "surface3") + ink(tail, 1.1) + fill("M30 24L22 29V24Z", "line", 0.55) + ink("M30 24L22 29V24", 0.9)
    body = "M22 3H138V29H22Z"
    P["plate"] = part(both(ends, 160) + shaded(body) + stroke(body, 1.3, "line") + stroke("M24 6.2H136M24 25.8H136", 0.6, "line", 0.5), 160, 32, (40, 0, 40, 0), (44, 4, 44, 4))
    pb = rounded(1.8, 1.8, 66.2, 28.2, 4)
    P["primary"] = part(shaded(pb) + stroke(pb, 1.4, "line") + both(fill(circle(7.5, 15, 2.2), "on_accent", 0.6), 68), 68, 30, (12, 0, 12, 0), (16, 6, 16, 6),
                        states={"normal": {"fill": "accent", "fill_hi": "accent+", "line": "accent-"}, "hover": {"fill": "accent+", "fill_hi": "accent+", "line": "line_hi"},
                                "pressed": {"fill": "accent-", "fill_hi": "accent", "line": "line_hi"}, "disabled": {"fill": "surface2", "fill_hi": "surface2", "line": ["line", 0.3], "on_accent": "faint"}})
    b = rounded(4, 2, 58, 32, 3)
    P["nav"] = part(shaded(b) + stroke(b, 1.1, "line") + fill(diamond(4.4, 17, 3.4), "line"), 60, 34, (12, 0, 8, 0),
                    states={"normal": {"line": ["line", 0.0], "fill": ["fill", 0.0], "fill_hi": ["fill_hi", 0.0]}, "hover": {"line": ["line", 0.45], "fill": "surface3", "fill_hi": "surface"},
                            "pressed": {"fill": "surface3-", "fill_hi": "surface3", "line": "accent"}})
    c = rounded(1.5, 1.5, 38.5, 18.5, 8.5)
    P["chip"] = part(fill(c, "fill") + stroke(c, 1, "line"), 40, 20, (10, 0, 10, 0), (12, 2, 12, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.5]}, "hover": {"fill": "surface3", "line": "line"}, "pressed": {"fill": "surface3-", "line": "accent"}, "disabled": {"fill": "surface", "line": ["line", 0.2]}})
    P["tab"] = part(vgrad("g", "accent", "accent", 0.0, 0.1) + '<path d="M0 0H40V28H0Z" fill="url(#g)"/>' + stroke("M0 28.5H40", 1.6, "accent") + stroke("M0 31H40", 0.6, "accent", 0.6), 40, 32, (2, 0, 2, 0))
    bars(P, ink("M14 2C8 2 5 5 4 8C5 11 8 14 14 14", 1.1) + ink("M9 6C7 6.6 7 9.4 9 10", 0.9), fill_d="M12 2H48C53 3 55 6 56 8C55 10 53 13 48 14H12C7 13 5 10 4 8C5 6 7 3 12 2Z", start=8, tip=6)
    slider(P, ink("M11 2.4C8 3 6.4 4.6 5 6C6.4 7.4 8 9 11 9.6", 1), fill(circle(10, 10, 8.6), "accent-") + fill(circle(10, 10, 7.2), "accent") + fill(star(10, 10, 3.4, 0.42, 4), "accent+"))
    P["slider_fill"]["svg"] = P["slider_fill"]["svg"].replace("{line_hi}", "{accent+}").replace("{accent_dim}", "{accent}")
    scrolls(P, rounded, 3.5, rounded)
    radios(P, circle(9, 9, 7.2), circle(9, 9, 3.8))
    P["sep_gem"] = icon(ink("M2 8C8 3.6 14 3.6 18 8M46 8C40 3.6 34 3.6 30 8", 1) + ink("M6 8C10 11 14 11 17 9M42 8C38 11 34 11 31 9", 0.7, "line", 0.7) + seal(24, 8, 6.6), 48, 16)
    P["trail"] = trail(ink("M1 6C3 2 7 2 8.5 6C7 10 3 10 1 6Z", 0.9) + fill(circle(4.8, 6, 1.5), "accent"), 10)
    # frame around a view: a double rule, a large flourish in each corner
    s = 176
    rules = stroke(rect(3.2, 3.2, s - 3.2, s - 3.2), 1.3, "line") + stroke(rect(7.4, 7.4, s - 7.4, s - 7.4), 0.6, "line", 0.65)
    cor = curl(1.45) + seal(7.4, 7.4, 4.4)
    P["window"] = window(rules + four(cor, s, s), s, 72, 20)
    P["window_mid"] = icon(ink("M6 4C14 4 18 10 26 10H38C46 10 50 4 58 4", 1) + ink("M18 2.2C22 2.2 23 5 21.6 6.2", 0.8) + ink("M46 2.2C42 2.2 41 5 42.4 6.2", 0.8) + seal(32, 7.6, 5.8), 64, 14)
    stains = "".join(fill(circle(x, y, r), "line", 0.012) for x, y, r in ((80, 90, 60), (320, 60, 44), (260, 300, 70), (60, 330, 36), (190, 190, 28)))
    fibres = "".join(stroke(f"M{x} {y}c{dx*0.4} {dy*0.6} {dx*0.7} {dy*0.2} {dx} {dy}", 0.8, "line", 0.05) for x, y, dx, dy in
                     ((30, 40, 60, 8), (200, 20, 40, -6), (120, 140, 70, 10), (300, 180, 50, 12), (40, 250, 80, -10), (230, 380, 60, 6), (350, 300, 40, -8), (150, 300, 30, 5)))
    P["backdrop"] = icon(stains + fibres, 420)
    for k in P:      # wells and tracks: lighter paper, not a darker shade (that would be grey on a light design)
        P[k]["svg"] = P[k]["svg"].replace("{bg-}", "{surface+}").replace("{dark}", "{surface+}")
    return {
        "dmc_theme": 1, "id": "parchment", "name": {"en": "Parchment", "de": "Pergament"}, "author": "Table Imp", "version": "1.0",
        "colors": {"bg": "#e8dec5", "surface": "#f1e9d5", "surface2": "#ede3cb", "surface3": "#ddd0b0", "border": "#b29b70", "text": "#2c2216", "muted": "#5c4e38", "faint": "#857558",
                   "accent": "#8b2e1e", "accent_dim": "#b0634f", "on_accent": "#fbf3e2", "danger": "#a3261c", "success": "#3e7638", "warning": "#9a6514", "info": "#2d5b8a"},
        "inks": {"line": "#7a5a35", "line_hi": "#3e2a14", "dark": "#f6efdd", "fill": "#eee4ca", "fill_hi": "#f7f0de", "title": "#5a1e12"},
        "tv": {"paper": "#efe3c8", "paper_border": "#8a6a3a", "ink": "#2a2117", "ink_accent": "#7a2a1a", "backdrop": "#1a140c"},
        "radius": 2,
        "light": True,
        "heading": {"uppercase": False, "fonts": ["Baskerville", "Hoefler Text", "Georgia"], "weight": 400, "small": True},
        "icons": {"stroke": 1.7, "cap": "round", "join": "round"},
        "font": ("imfellenglishsc", "IMFeENsc28P.ttf"),
        "parts": P,
    }
