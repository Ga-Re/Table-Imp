"""Gnomish: copper pipes, cog wheels, plates with screws."""
from .draw import *


def screw(x, y, r=2.4, a=35):
    import math
    dx, dy = math.cos(math.radians(a)) * r * 0.7, math.sin(math.radians(a)) * r * 0.7
    return fill(circle(x, y, r + 0.8), "dark") + fill(circle(x, y, r), "line_hi") + stroke(f"M{n(x-dx)} {n(y-dy)}L{n(x+dx)} {n(y+dy)}", max(0.7, r * 0.34), "dark")


def cog(x, y, r, teeth=10, col="line", hub=True, op=1.0):
    g = gear(x, y, r, teeth, 0.24)
    out = stroke(g, 2, "dark") + fill(g, col) + stroke(circle(x, y, r * 0.52), 1, "dark", 0.7)
    if hub:
        out += fill(circle(x, y, r * 0.3), "dark") + fill(circle(x, y, r * 0.16), "line_hi")
    return out if op >= 1 else f'<g opacity="{op}">{out}</g>'


def pipe(d, w=6.4):
    """A round pipe: dark rim, copper, a light stripe."""
    return stroke(d, w + 2, "dark") + stroke(d, w, "line-") + stroke(d, w * 0.62, "line") + stroke(d, w * 0.2, "line_hi", 0.9)


def design():
    P = {}
    states = {"normal": {"line": ["line", 0.75], "line_hi": ["line_hi", 0.4]}, "hover": {"fill": "surface3", "fill_hi": "surface3+", "line": "line"}, "pressed": {"fill": "bg", "fill_hi": "bg", "line": "line_hi"},
              "disabled": {"fill": "surface2", "fill_hi": "surface2", "line": ["line", 0.3], "line_hi": ["line", 0.1]}, "_on": {"fill": "accent_dim--", "fill_hi": "accent_dim-"}}
    common(P, rounded, 4.5, lambda d, w: stroke(d, 3.2, "dark") + stroke(d, 1.8, "line") + stroke(d, 0.6, "line_hi"), states, width=44, height=32,
           corner=fill("M2.4 11V6Q2.4 2.4 6 2.4H11L9 6.4Q6.4 6.4 6.4 9Z", "line", 0.8) + fill(circle(4.9, 4.9, 1), "dark"))
    P["input"]["states"]["focus"] = {"line": "line_hi"}
    # card: rod frame, screwed plates over the corners, a cog wheel behind the plate
    f = rounded(6, 6, 110, 110, 6)
    plate = "M2 38V8Q2 2 8 2H38L34.6 10.6H16Q10.6 10.6 10.6 16V34.6Z"
    cor = cog(15, 15, 6.4, 9, "line-", False) + shaded(plate, "line", "line-", "c") + stroke(plate, 1.4, "dark") + stroke("M4 35V8.6Q4 4 8.6 4H35", 0.9, "line_hi", 0.75) + screw(7.4, 7.4, 2.5) + screw(28.6, 6.5, 1.6, 80) + screw(6.5, 28.6, 1.6, 10)
    P["card"] = part(shaded(f) + metal(f, 2.6) + stroke(rounded(10, 10, 106, 106, 4), 0.9, "line", 0.4) + four(cor, 116, 116), 116, 116, 42, (22, 19, 22, 19), line=6, edge=11)
    f2 = rounded(2.6, 2.6, 49.4, 49.4, 5)
    P["card.light"] = part(fill(f2, "fill") + metal(f2, 1.8) + four(screw(7.4, 7.4, 1.6), 52, 52), 52, 52, 15, (14, 12, 14, 12), line=2.6, edge=6)
    f3 = rounded(1.4, 1.4, 28.6, 28.6, 4)
    P["inset"] = part(fill(f3, "bg-", 0.75) + stroke(f3, 1.1, "line", 0.45), 30, 30, 8)
    fr = rounded(2.4, 2.4, 45.6, 45.6, 6)
    P["popup"] = part(fill(fr, "surface2") + metal(fr, 1.9) + four(screw(7.6, 7.6, 1.5), 48, 48), 48, 48, 14, (13, 12, 13, 12))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M37.6 0V40", 4.6, "dark") + stroke("M37.6 0V40", 2.4, "line", 0.9) + stroke("M37.2 0V40", 0.8, "line_hi", 0.8), 40, 40, (4, 4, 8, 4))
    body = rounded(24, 2.4, 136, 29.6, 7)
    ends = cog(20, 16, 13, 12) + stroke("M2 16H8", 5.6, "dark") + stroke("M2 16H8", 3.4, "line") + stroke("M2 15.4H8", 0.9, "line_hi")
    P["plate"] = part(both(ends, 160) + shaded(body) + metal(body, 2.2) + four(screw(30.4, 8.2, 1.5), 160, 32), 160, 32, (40, 0, 40, 0), (42, 4, 42, 4))
    pb = rounded(6, 2.6, 70, 29.4, 6)
    P["primary"] = part(both(fill(rounded(1, 9, 12, 23, 2), "dark") + fill(rounded(2, 10, 12, 22, 1.4), "line") + stroke("M3 12.6H10", 0.9, "line_hi"), 76) + shaded(pb) + stroke(pb, 4.2, "dark") + stroke(pb, 2.2, "line") + stroke(pb, 0.8, "line_hi") + four(screw(12.2, 8.4, 1.5), 76, 32), 76, 32, (19, 0, 19, 0), (22, 6, 22, 6),
                        states={"normal": {"fill": "accent_dim", "fill_hi": "accent"}, "hover": {"fill": "accent", "fill_hi": "accent+", "line_hi": "text"}, "pressed": {"fill": "accent_dim-", "fill_hi": "accent_dim"},
                                "disabled": {"fill": "surface2", "fill_hi": "surface2", "line": ["line", 0.35], "line_hi": ["line", 0.15]}})
    b = rounded(7.5, 2, 58, 34, 5)
    P["nav"] = part(cog(7.5, 18, 6.6, 8, "line", False) + shaded(b) + stroke(b, 3.6, "dark") + stroke(b, 1.8, "line") + stroke(b, 0.6, "line_hi"), 60, 36, (16, 0, 12, 0), states={"pressed": {"fill": "accent_dim--", "fill_hi": "accent_dim-"}})
    c = rounded(1.5, 1.5, 38.5, 18.5, 5)
    P["chip"] = part(fill(c, "fill") + stroke(c, 1.2, "line"), 40, 20, (9, 0, 9, 0), (12, 2, 12, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.45]}, "hover": {"fill": "surface3", "line": ["line", 0.8]}, "pressed": {"fill": "accent_dim--", "line": "line_hi"}, "disabled": {"fill": "surface", "line": ["line", 0.2]}})
    P["tab"] = part(vgrad("g", "accent", "accent", 0.02, 0.2) + '<path d="M0 28V6Q0 0 6 0H42Q48 0 48 6V28Z" fill="url(#g)"/>' + stroke("M0 28.6H48", 5, "dark") + stroke("M0 28.6H48", 3, "line") + stroke("M0 28H48", 0.8, "line_hi") + four(screw(5, 28.6, 1.3), 48, 57.2).split("<g", 1)[0] + at(48, 0, screw(5, 28.6, 1.3), 0, -1, 1), 48, 32, (9, 0, 9, 0))
    cap = fill(rounded(3, 0.6, 15, 15.4, 2), "dark") + fill(rounded(4, 1.6, 14, 14.4, 1.4), "line") + stroke("M5 4H13", 1, "line_hi") + stroke("M7.4 2V14M10.6 2V14", 0.9, "dark", 0.5)
    bars(P, cap, fill_d="M10 2H50V14H10Z", line_w=1.7, start=14, tip=0)
    slider(P, fill(rounded(5, 1, 12, 11, 1.4), "dark") + fill(rounded(6, 2, 11, 10, 1), "line"),
           fill(poly(10, 10, 9.4, 6, 30), "dark") + fill(poly(10, 10, 8, 6, 30), "line") + stroke(poly(10, 10, 6.2, 6, 30), 0.8, "line_hi", 0.8) + fill(circle(10, 10, 3.6), "dark") + fill(circle(10, 10, 1.5), "line_hi"))
    P["slider_fill"]["svg"] = P["slider_fill"]["svg"].replace("{line_hi}", "{accent}")
    scrolls(P, rounded, 3.4, rounded)
    radios(P, circle(9, 9, 7.2), gear(9, 9, 5, 8, 0.28))
    P["sep_gem"] = icon(cog(18, 9, 5, 8, "line-") + cog(38, 9, 5, 8, "line-") + cog(28, 8, 7.6, 10), 56, 16)
    P["trail"] = trail(cog(6, 6, 5.2, 8), 11.6)
    # frame around a view: a pipe with couplings, a screwed plate with a cog wheel in each corner, a gauge in the middle
    s = 216
    joint = lambda x: fill(rounded(x - 7, 1.6, x + 7, 15.2, 1.6), "dark") + fill(rounded(x - 6, 2.6, x + 6, 14.2, 1.2), "line") + stroke(f"M{x-5} 4.6H{x+5}", 1, "line_hi", 0.9) + stroke(f"M{x-2.4} 2.6V14.2M{x+2.4} 2.6V14.2", 0.9, "dark", 0.55)
    plate = "M1.6 46V7Q1.6 1.6 7 1.6H46L41 16H21Q16 16 16 21V41Z"
    cor = shaded(plate, "line", "line-", "c") + stroke(plate, 1.5, "dark") + stroke("M3.6 42V7.6Q3.6 3.6 7.6 3.6H42", 0.9, "line_hi", 0.7) + cog(9.4, 9.4, 7.4, 10, "line_hi") + screw(34, 8.4, 2) + screw(8.4, 34, 2)
    P["window"] = window(pipe(rect(8.4, 8.4, s - 8.4, s - 8.4), 7) + sides(joint(108), s) + four(cor, s, s), s, 72, 18)
    dial = (fill(circle(50, 8.8, 8.8), "dark") + fill(circle(50, 8.8, 7.8), "line") + fill(circle(50, 8.8, 6), "text") + stroke("M45.6 8.8H47M50 4.4V5.8M54.4 8.8H53M46.9 5.7L47.9 6.7M53.1 5.7L52.1 6.7", 0.8, "dark") + stroke("M50 9.6L53 5.8", 1.2, "danger") + fill(circle(50, 9.4, 1.2), "dark"))
    P["window_mid"] = icon(cog(34, 8.8, 7.6, 11) + cog(66, 8.8, 7.6, 11) + dial, 100, 18)
    ghost = lambda x, y, r, t: f'<g opacity="0.06">{stroke(gear(x, y, r, t, 0.2), 1.6, "line_hi")}{stroke(circle(x, y, r * 0.55), 1.4, "line_hi")}{stroke(circle(x, y, r * 0.16), 1.4, "line_hi")}</g>'
    P["backdrop"] = icon(ghost(90, 100, 62, 16) + ghost(183, 152, 40, 11) + ghost(330, 300, 74, 18) + ghost(224, 344, 36, 10) + ghost(350, 80, 30, 9), 420)
    return {
        "dmc_theme": 1, "id": "gnome", "name": {"en": "Gnomish", "de": "Gnomisch"}, "author": "Table Imp",
        "colors": {"bg": "#16282d", "surface": "#122226", "surface2": "#15272b", "surface3": "#27434a", "border": "#5f5a48", "text": "#f2ead9", "muted": "#b9b29c", "faint": "#88856f",
                   "accent": "#f0a648", "accent_dim": "#a8662a", "on_accent": "#1f0f02", "danger": "#d8533b", "success": "#7fb05c", "warning": "#f3c548", "info": "#5fb4dc"},
        "inks": {"line": "#b8723e", "line_hi": "#f3bd84", "dark": "#080f11", "fill": "#11211f", "fill_hi": "#1c3438", "title": "#ecc98c"},
        "tv": {"paper": "#ecdcbd", "paper_border": "#a06234", "ink": "#2b1d10", "ink_accent": "#7a4013", "backdrop": "#0b1517"},
        "radius": 5,
        "heading": {"uppercase": True, "fonts": ["DIN Alternate", "Bahnschrift", "Avenir Next Condensed"], "weight": 700, "small": True},
        "parts": P,
    }
