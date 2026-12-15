"""Celestial: the night sky – thin gold lines on deep indigo, rays and four-pointed stars in the corners, a crescent moon,
constellations in the background."""
import math

from .draw import *


def sparkle(x, y, r, col="line_hi"):
    return fill(star(x, y, r + 1.2, 0.22), "dark", 0.6) + fill(star(x, y, r, 0.2), col)


def rays(x, y, r0, r1, a0, a1, count, w=0.8):
    d = ""
    for i in range(count):
        a = math.radians(a0 + (a1 - a0) * i / max(1, count - 1))
        d += f"M{n(x + math.cos(a) * r0)} {n(y + math.sin(a) * r0)}L{n(x + math.cos(a) * r1)} {n(y + math.sin(a) * r1)}"
    return stroke(d, w, "line", 0.75, "round", "round")


def moon(x, y, r):
    """A crescent opening to the right."""
    d = f"M{n(x + r * .2)} {n(y - r)}A{n(r)} {n(r)} 0 1 0 {n(x + r * .2)} {n(y + r)}A{n(r * .8)} {n(r * .8)} 0 1 1 {n(x + r * .2)} {n(y - r)}Z"
    return stroke(d, 1.4, "dark") + fill(d, "line_hi")


def corner(s=1.0):
    """Rays from the corner, a quarter circle and a star."""
    k = lambda v: v * s
    return (rays(k(4), k(4), k(9), k(30), 8, 82, 6, 0.8 * s) + stroke(f"M{n(k(4))} {n(k(22))}A{n(k(18))} {n(k(18))} 0 0 1 {n(k(22))} {n(k(4))}", 1.1 * s, "line")
            + sparkle(k(7), k(7), k(6.4)) + fill(circle(k(25), k(13), k(1.1)), "line_hi") + fill(circle(k(13), k(25), k(1.1)), "line_hi"))


def design():
    P = {}
    states = {"normal": {"line": ["line", 0.75]}, "hover": {"line": "line_hi", "fill": "surface3", "fill_hi": "surface3+"}, "pressed": {"line": "accent", "fill": "bg", "fill_hi": "bg"},
              "disabled": {"line": ["line", 0.3], "fill": "surface2", "fill_hi": "surface2"}, "_on": {"line": "accent", "fill": "accent_dim--", "fill_hi": "accent_dim-"}}
    common(P, rounded, 3, lambda d, w: stroke(d, 3, "dark") + stroke(d, w * 0.9, "line"), states, corner=fill(star(6, 6, 3.6, 0.22), "line_hi"))
    # card: a double gold line, rays and a star in every corner
    f = rounded(5, 5, 103, 103, 5)
    P["card"] = part(shaded(f) + stroke(f, 3, "dark") + stroke(f, 1.1, "line") + stroke(rounded(8.6, 8.6, 99.4, 99.4, 4), 0.6, "line", 0.5) + four(corner(), 108, 108),
                     108, 108, 38, (20, 18, 20, 18), line=5, edge=9)
    f2 = rounded(2.4, 2.4, 49.6, 49.6, 4)
    P["card.light"] = part(fill(f2, "fill") + stroke(f2, 1, "line") + four(fill(star(5.4, 5.4, 3.4, 0.22), "line_hi"), 52, 52), 52, 52, 16, (14, 12, 14, 12), line=2.4, edge=6)
    f3 = rounded(1.4, 1.4, 26.6, 26.6, 4)
    P["inset"] = part(fill(f3, "bg-", 0.8) + stroke(f3, 0.9, "line", 0.42), 28, 28, 7)
    fr = rounded(2, 2, 44, 44, 5)
    P["popup"] = part(fill(fr, "surface2") + stroke(fr, 3, "dark") + stroke(fr, 1.1, "line") + stroke(rounded(5.2, 5.2, 40.8, 40.8, 4), 0.6, "line", 0.35), 46, 46, 14, (13, 11, 13, 11))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M38 0V40", 3.4, "dark") + stroke("M38 0V40", 1.1, "line") + stroke("M35.6 0V40", 0.5, "line", 0.5), 40, 40, (4, 4, 8, 4))
    # title plate: a pointed band with a moon on the left and a star on the right... and the same mirrored
    body = "M30 4H130L146 16L130 28H30L14 16Z"
    ends = moon(9, 16, 6.4) + fill(circle(19.6, 10, 1), "line_hi") + fill(circle(19.6, 22, 1), "line_hi")
    P["plate"] = part(both(ends, 160) + shaded(body) + stroke(body, 3, "dark") + stroke(body, 1.1, "line") + stroke("M32 7H128M32 25H128", 0.5, "line", 0.5), 160, 32, (44, 0, 44, 0), (46, 4, 46, 4))
    pb = rounded(1.8, 1.8, 68.2, 28.2, 13)
    P["primary"] = part(shaded(pb) + stroke(pb, 3.2, "dark") + stroke(pb, 1.3, "line_hi") + both(fill(star(9, 15, 3.4, 0.24), "on_accent", 0.5), 70), 70, 30, (16, 0, 16, 0), (18, 6, 18, 6),
                        states={"normal": {"fill": "accent_dim", "fill_hi": "accent", "line_hi": "accent+"}, "hover": {"fill": "accent", "fill_hi": "accent+", "line_hi": "text"},
                                "pressed": {"fill": "accent_dim-", "fill_hi": "accent_dim", "line_hi": "accent"}, "disabled": {"fill": "surface2", "fill_hi": "surface2", "line_hi": ["line", 0.4]}})
    b = rounded(4, 2, 58, 34, 5)
    P["nav"] = part(shaded(b) + stroke(b, 3, "dark") + stroke(b, 1, "line") + fill(star(4.6, 18, 4, 0.22), "line_hi"), 60, 36, (12, 0, 9, 0),
                    states={"normal": {"line": ["line", 0.0], "fill": ["fill", 0.0], "fill_hi": ["fill_hi", 0.0], "dark": ["dark", 0.0], "line_hi": ["line_hi", 0.0]}, "hover": {"line": ["line", 0.6], "fill": "surface3", "fill_hi": "surface3+", "line_hi": ["line_hi", 0.5]},
                            "pressed": {"fill": "accent_dim--", "fill_hi": "accent_dim-", "line": "accent"}})
    c = rounded(1.5, 1.5, 38.5, 18.5, 8.5)
    P["chip"] = part(fill(c, "fill") + stroke(c, 1, "line"), 40, 20, (10, 0, 10, 0), (12, 2, 12, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.5]}, "hover": {"fill": "surface3", "line": "line"}, "pressed": {"fill": "accent_dim--", "line": "accent"}, "disabled": {"fill": "surface", "line": ["line", 0.2]}})
    P["tab"] = part(vgrad("g", "accent", "accent", 0.0, 0.16) + '<path d="M0 0H44V28H0Z" fill="url(#g)"/>' + stroke("M0 29H44", 3, "dark") + stroke("M0 29H44", 1.2, "accent") + fill(star(22, 29, 3.6, 0.22), "accent+"), 44, 32, (4, 0, 4, 0))
    bars(P, stroke("M15 3C9 3 6 5 4 8C6 11 9 13 15 13", 2.6, "dark") + stroke("M15 3C9 3 6 5 4 8C6 11 9 13 15 13", 1, "line") + fill(star(5, 8, 2.6, 0.24), "line_hi"),
         fill_d="M13 2H47C52 3 54 6 56 8C54 10 52 13 47 14H13C8 13 6 10 4 8C6 6 8 3 13 2Z", start=8, tip=6)
    slider(P, stroke("M11 2.4C8 3 6.4 4.6 5 6C6.4 7.4 8 9 11 9.6", 2.6, "dark") + stroke("M11 2.4C8 3 6.4 4.6 5 6C6.4 7.4 8 9 11 9.6", 1, "line"),
           fill(circle(10, 10, 8.4), "dark") + fill(circle(10, 10, 7), "surface3") + stroke(circle(10, 10, 7), 1, "line") + fill(star(10, 10, 5.6, 0.24), "accent"))
    P["slider_fill"]["svg"] = P["slider_fill"]["svg"].replace("{line_hi}", "{accent}")
    scrolls(P, rounded, 4, rounded)
    radios(P, circle(9, 9, 7.2), star(9, 9, 5, 0.3))
    P["sep_gem"] = icon(stroke("M2 8H15M33 8H46", 0.9, "line", 0.8) + fill(circle(17, 8, 1), "line_hi") + fill(circle(31, 8, 1), "line_hi") + sparkle(24, 8, 7), 48, 16)
    P["trail"] = trail(sparkle(5, 6, 4.4), 10)
    # frame around a view: a thin double line with dotted stars, rays in the corners
    s = 192
    lines = stroke(rect(3, 3, s - 3, s - 3), 3, "dark") + stroke(rect(3, 3, s - 3, s - 3), 1.1, "line") + stroke(rect(7, 7, s - 7, s - 7), 0.5, "line", 0.55)
    edge = "".join(fill(circle(x, 11.6, 0.9 if i % 3 else 1.4), "line_hi", 0.8) for i, x in enumerate(range(44, 150, 12)))
    P["window"] = window(lines + sides(edge, s) + four(corner(0.8), s, s), s, 72, 22)
    P["window_mid"] = icon(stroke("M6 3C20 3 24 9 34 9M74 3C60 3 56 9 46 9", 0.9, "line") + moon(37, 7.4, 5.4) + sparkle(46, 6, 3.6), 80, 15)
    stars = "".join(fill(star(x, y, r, 0.22), "line_hi", 0.16) if r > 2 else fill(circle(x, y, r), "line_hi", 0.18)
                    for x, y, r in ((40, 50, 3.2), (130, 30, 1), (220, 80, 1.3), (330, 40, 2.6), (380, 150, 1), (60, 200, 1.2), (170, 170, 2.4), (290, 230, 1.1),
                                    (390, 300, 3), (100, 330, 1.3), (230, 370, 1), (40, 390, 2.2), (310, 380, 1.2)))
    lines2 = stroke("M40 50L130 30L220 80L330 40M60 200L170 170L290 230L390 300", 0.7, "line_hi", 0.05)
    P["backdrop"] = icon(lines2 + stars, 420)
    return {
        "dmc_theme": 1, "id": "celestial", "name": {"en": "Celestial", "de": "Himmlisch"}, "author": "Table Imp", "version": "1.0",
        "colors": {"bg": "#121633", "surface": "#151a3a", "surface2": "#121636", "surface3": "#232a56", "border": "#4a4f84", "text": "#eef0ff", "muted": "#b5b9df", "faint": "#8187b5",
                   "accent": "#f3d27a", "accent_dim": "#8f7836", "on_accent": "#1a1505", "danger": "#ef6a7a", "success": "#7fd1a8", "warning": "#f5c25a", "info": "#8ab4ff"},
        "inks": {"line": "#c9b06a", "line_hi": "#fff3c4", "dark": "#070920", "fill": "#141a3c", "fill_hi": "#1f2652", "title": "#fff0c0"},
        "tv": {"paper": "#eceaf4", "paper_border": "#8f7836", "ink": "#151838", "ink_accent": "#4a3f12", "backdrop": "#080a1c"},
        "radius": 4,
        "heading": {"uppercase": True, "fonts": ["Trajan Pro", "Optima"], "weight": 600},
        "icons": {"stroke": 1.4, "cap": "round", "join": "round", "glow": 0.45},
        "font": ("cinzel", "Cinzel[wght].ttf", "Cinzel.ttf"),
        "parts": P,
    }
