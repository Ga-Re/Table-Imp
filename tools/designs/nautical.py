"""Nautical: a ship's cabin – brass and rope on deep blue, portholes with rivets in the corners, a compass rose, waves."""
import math

from .draw import *


def rope(d, w=2.4):
    """A twisted rope: dark rim, the rope, short light strands across it."""
    return (stroke(d, w + 2.4, "dark", 1, "round", "round") + stroke(d, w, "line", 1, "round", "round")
            + f'<path d="{d}" fill="none" stroke="{{line_hi}}" stroke-width="{n(w * 0.7)}" stroke-dasharray="1.2 2" stroke-opacity="0.75"/>')


def brass(d, w=2.0):
    return stroke(d, w + 2.4, "dark") + stroke(d, w, "line") + stroke(d, w * 0.34, "line_hi", 0.8)


def porthole(x, y, r):
    """A round window in a brass ring with four rivets."""
    out = fill(circle(x, y, r + 1.4), "dark") + fill(circle(x, y, r), "line") + fill(circle(x, y, r * 0.62), "surface3") + stroke(circle(x, y, r * 0.62), 0.8, "dark")
    out += fill(f"M{n(x - r * .4)} {n(y - r * .1)}A{n(r * .45)} {n(r * .45)} 0 0 1 {n(x + r * .1)} {n(y - r * .42)}", "line_hi", 0.35)
    for a in (45, 135, 225, 315):
        q = math.radians(a)
        out += fill(circle(x + math.cos(q) * r * 0.82, y + math.sin(q) * r * 0.82, r * 0.11), "line_hi")
    return out


def rose(x, y, r):
    """A compass rose."""
    big = star(x, y, r, 0.26, 4)
    small = star(x, y, r * 0.62, 0.3, 4, 45)
    return stroke(big, 1.6, "dark") + fill(small, "line") + fill(big, "line_hi") + fill(f"M{n(x)} {n(y - r)}L{n(x + r * .26 * .7)} {n(y - r * .26 * .7)}L{n(x)} {n(y)}Z", "accent") + fill(circle(x, y, r * 0.16), "dark")


def waves(x0, x1, y, a=2.2, step=12):
    d = f"M{x0} {y}"
    for i, x in enumerate(range(x0, x1, step)):
        d += f"Q{n(x + step / 2)} {n(y - a if i % 2 == 0 else y + a)} {n(x + step)} {n(y)}"
    return d


def design():
    P = {}
    states = {"normal": {"line": ["line", 0.75]}, "hover": {"line": "line_hi", "fill": "surface3", "fill_hi": "surface3+"}, "pressed": {"line": "accent", "fill": "bg", "fill_hi": "bg"},
              "disabled": {"line": ["line", 0.3], "fill": "surface2", "fill_hi": "surface2"}, "_on": {"line": "accent", "fill": "accent_dim--", "fill_hi": "accent_dim-"}}
    common(P, rounded, 4, lambda d, w: stroke(d, 3, "dark") + stroke(d, w, "line"), states, corner=fill(circle(6.5, 6.5, 1.8), "line_hi"))
    # card: a rope frame, a porthole in every corner
    f = rounded(6, 6, 106, 106, 8)
    P["card"] = part(shaded(f) + rope(f, 2.4) + stroke(rounded(10.6, 10.6, 101.4, 101.4, 6), 0.7, "line", 0.4) + four(porthole(10, 10, 8), 112, 112), 112, 112, 40, (21, 19, 21, 19), line=6, edge=10)
    f2 = rounded(2.6, 2.6, 49.4, 49.4, 6)
    P["card.light"] = part(fill(f2, "fill") + brass(f2, 1.2) + four(fill(circle(6.4, 6.4, 1.7), "line_hi"), 52, 52), 52, 52, 16, (14, 12, 14, 12), line=2.6, edge=6)
    f3 = rounded(1.4, 1.4, 26.6, 26.6, 4)
    P["inset"] = part(fill(f3, "bg-", 0.8) + stroke(f3, 1, "line", 0.42), 28, 28, 7)
    fr = rounded(2, 2, 44, 44, 6)
    P["popup"] = part(fill(fr, "surface2") + brass(fr, 1.4) + stroke(rounded(5.4, 5.4, 40.6, 40.6, 5), 0.6, "line", 0.3), 46, 46, 14, (13, 11, 13, 11))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M37.6 0V40", 4.6, "dark") + rope("M37.6 0V40", 2.2), 40, 40, (4, 4, 8, 4))
    # title plate: a brass name plate with rivets, rope tails on both sides
    body = "M24 3H136C140 3 142 5 142 9V23C142 27 140 29 136 29H24C20 29 18 27 18 23V9C18 5 20 3 24 3Z"
    ends = rope("M18 16C12 16 10 10 5 12C1 14 3 20 7 19", 1.6) + fill(circle(23.4, 8.4, 1.5), "line_hi") + fill(circle(23.4, 23.6, 1.5), "line_hi")
    P["plate"] = part(both(ends, 160) + shaded(body) + brass(body, 1.6), 160, 32, (44, 0, 44, 0), (46, 4, 46, 4))
    pb = rounded(1.8, 1.8, 66.2, 28.2, 6)
    P["primary"] = part(shaded(pb) + stroke(pb, 3.4, "dark") + stroke(pb, 1.5, "line_hi") + both(fill(circle(7, 15, 1.6), "on_accent", 0.5), 68), 68, 30, (12, 0, 12, 0), (16, 6, 16, 6),
                        states={"normal": {"fill": "accent_dim", "fill_hi": "accent", "line_hi": "accent+"}, "hover": {"fill": "accent", "fill_hi": "accent+", "line_hi": "text"},
                                "pressed": {"fill": "accent_dim-", "fill_hi": "accent_dim", "line_hi": "accent"}, "disabled": {"fill": "surface2", "fill_hi": "surface2", "line_hi": ["line", 0.4]}})
    b = rounded(4, 2, 58, 34, 6)
    P["nav"] = part(shaded(b) + stroke(b, 3, "dark") + stroke(b, 1.2, "line") + fill(circle(4.6, 18, 2.6), "line_hi"), 60, 36, (12, 0, 9, 0),
                    states={"normal": {"line": ["line", 0.0], "fill": ["fill", 0.0], "fill_hi": ["fill_hi", 0.0], "dark": ["dark", 0.0], "line_hi": ["line_hi", 0.0]}, "hover": {"line": ["line", 0.6], "fill": "surface3", "fill_hi": "surface3+", "line_hi": ["line_hi", 0.4]},
                            "pressed": {"fill": "accent_dim--", "fill_hi": "accent_dim-", "line": "accent"}})
    c = rounded(1.5, 1.5, 38.5, 18.5, 8.5)
    P["chip"] = part(fill(c, "fill") + stroke(c, 1.1, "line"), 40, 20, (10, 0, 10, 0), (12, 2, 12, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.5]}, "hover": {"fill": "surface3", "line": "line"}, "pressed": {"fill": "accent_dim--", "line": "accent"}, "disabled": {"fill": "surface", "line": ["line", 0.2]}})
    P["tab"] = part(vgrad("g", "accent", "accent", 0.0, 0.18) + '<path d="M0 0H48V28H0Z" fill="url(#g)"/>' + stroke(waves(0, 48, 28.5, 1.8), 3.2, "dark") + stroke(waves(0, 48, 28.5, 1.8), 1.4, "accent"), 48, 32, (4, 0, 4, 0))
    bars(P, rope("M15 3C9 3 6 5 4 8C6 11 9 13 15 13", 1.3), fill_d="M13 2H47C52 3 54 6 56 8C54 10 52 13 47 14H13C8 13 6 10 4 8C6 6 8 3 13 2Z", start=8, tip=6)
    slider(P, stroke("M11 2.4C8 3 6.4 4.6 5 6C6.4 7.4 8 9 11 9.6", 2.6, "dark") + stroke("M11 2.4C8 3 6.4 4.6 5 6C6.4 7.4 8 9 11 9.6", 1.1, "line"), porthole(10, 10, 7.4))
    P["slider_fill"]["svg"] = P["slider_fill"]["svg"].replace("{line_hi}", "{accent}")
    scrolls(P, rounded, 4, rounded)
    radios(P, circle(9, 9, 7.2), circle(9, 9, 3.8))
    P["sep_gem"] = icon(stroke(waves(2, 18, 8, 2, 8), 1.1, "line") + stroke(waves(30, 46, 8, 2, 8), 1.1, "line") + rose(24, 8, 7.4), 48, 16)
    P["trail"] = trail(rose(5.6, 6, 5), 11)
    # frame around a view: a rope along a brass rail, a porthole in each corner
    s = 180
    rail = stroke(rect(3, 3, s - 3, s - 3), 4.4, "dark") + stroke(rect(3, 3, s - 3, s - 3), 2.2, "line") + stroke(rect(3, 3, s - 3, s - 3), 0.7, "line_hi", 0.7)
    edge = rope("M30 10.4H150", 2.2)
    P["window"] = window(rail + sides(edge, s) + four(porthole(11, 11, 9), s, s), s, 72, 23)
    P["window_mid"] = icon(fill("M14 2H66L58 13H22Z", "dark") + brass("M14 2H66L58 13H22Z", 1.2) + rose(40, 7.4, 5.6), 80, 15)
    sea = "".join(stroke(waves(x, x + 96, y, 3, 16), 1.2, "line_hi", 0.05) for x, y in ((20, 60), (220, 110), (90, 200), (260, 280), (30, 340), (200, 390)))
    P["backdrop"] = icon(sea, 420)
    return {
        "dmc_theme": 1, "id": "nautical", "name": {"en": "Nautical", "de": "Nautisch"}, "author": "Table Imp", "version": "1.0",
        "colors": {"bg": "#0f1c26", "surface": "#12212c", "surface2": "#0f1d27", "surface3": "#1d3242", "border": "#45606f", "text": "#e9eff1", "muted": "#a7b9c1", "faint": "#76899a",
                   "accent": "#d8a94e", "accent_dim": "#8a6a2c", "on_accent": "#1a1205", "danger": "#e25b50", "success": "#5fb38a", "warning": "#e8b44a", "info": "#6fb6d9"},
        "inks": {"line": "#b88a45", "line_hi": "#f2d08f", "dark": "#060c11", "fill": "#10202b", "fill_hi": "#182c39", "title": "#f4dfae"},
        "tv": {"paper": "#e8e0cc", "paper_border": "#8a6a2c", "ink": "#162430", "ink_accent": "#1f4a66", "backdrop": "#071016"},
        "radius": 4,
        "heading": {"uppercase": False, "fonts": ["Baskerville", "Palatino"], "weight": 700, "small": True},
        "icons": {"stroke": 1.8, "cap": "round", "join": "round"},
        "font": ("alegreyasc", "AlegreyaSC-Bold.ttf"),
        "parts": P,
    }
