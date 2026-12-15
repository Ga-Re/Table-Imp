"""Arcane: fine double lines like on an astrolabe, circles with stars, moons and tick marks, violet glow."""
from .draw import *


def seal(x, y, r):
    """Magic circle: ring, eight-pointed star of two squares, point in the middle."""
    return (fill(circle(x, y, r + 1.1), "dark") + fill(circle(x, y, r), "fill") + stroke(circle(x, y, r), 1.3, "line") + stroke(poly(x, y, r * 0.84, 4), 0.9, "line", 0.9) + stroke(poly(x, y, r * 0.84, 4, 45), 0.9, "line", 0.9)
            + fill(circle(x, y, r * 0.22), "line_hi"))


def moon(x, y, r, left=True):
    k = 1 if left else -1
    d = f"M{n(x)} {n(y-r)}A{r} {r} 0 1 {0 if left else 1} {n(x)} {n(y+r)}A{n(r*1.25)} {n(r*1.25)} 0 0 {1 if left else 0} {n(x)} {n(y-r)}Z"
    return stroke(d, 1.6, "dark") + fill(d, "line")


def design():
    P = {}
    glow = lambda d: stroke(d, 4.4, "accent", 0.16) + stroke(d, 2.8, "dark")
    states = {"normal": {"line": ["line", 0.7]}, "hover": {"line": "line_hi", "fill": "surface3", "fill_hi": "surface3+"}, "pressed": {"line": "accent", "fill": "bg", "fill_hi": "bg"},
              "disabled": {"line": ["line", 0.3], "fill": "surface2", "fill_hi": "surface2"}, "_on": {"line": "line_hi", "fill": "accent_dim-", "fill_hi": "accent_dim"}}
    common(P, step, 3, lambda d, w: stroke(d, 2.8, "dark") + stroke(d, w, "line"), states, corner=fill(circle(7.4, 7.4, 1.3), "line", 0.8))
    f = step(5, 5, 107, 107, 9)
    inner = step(8.4, 8.4, 103.6, 103.6, 9)
    # an orbit from edge to edge with a small planet, a seal in the corner
    cor = stroke("M5 34C5 26 6.4 19.6 11 15.4", 2.6, "dark") + stroke("M34 5C26 5 19.6 6.4 15.4 11", 2.6, "dark") + seal(9.4, 9.4, 7.6) + "".join(stroke(circle(x, y, 2.1), 2.4, "dark") + fill(circle(x, y, 2.1), "line_hi") for x, y in ((25, 5), (5, 25))) \
        + stroke("M30 2.6V7.4M34 3.4V6.6M38 3.4V6.6M2.6 30H7.4M3.4 34H6.6M3.4 38H6.6", 1, "line", 0.8)
    P["card"] = part(shaded(f) + glow(f) + stroke(f, 1.3, "line") + stroke(inner, 0.8, "line", 0.4) + four(cor, 112, 112), 112, 112, 42, (20, 18, 20, 18), line=5, edge=9)
    f2 = step(2.8, 2.8, 49.2, 49.2, 5)
    P["card.light"] = part(fill(f2, "fill") + wire(f2, 1.1) + four(fill(circle(4.4, 4.4, 1.7), "line_hi"), 52, 52), 52, 52, 14, (14, 12, 14, 12), line=2.8, edge=6)
    f3 = step(1.4, 1.4, 28.6, 28.6, 3)
    P["inset"] = part(fill(f3, "bg-", 0.8) + stroke(f3, 1, "line", 0.36), 30, 30, 8)
    fr = step(2.4, 2.4, 45.6, 45.6, 5)
    P["popup"] = part(fill(fr, "surface2") + wire(fr, 1.2) + stroke(step(5.4, 5.4, 42.6, 42.6, 5), 0.8, "line", 0.3) + four(fill(circle(4, 4, 1.4), "line"), 48, 48), 48, 48, 13, (12, 11, 12, 11))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M38 0V40", 3.4, "dark") + stroke("M38 0V40", 1.2, "line", 0.8), 40, 40, (4, 4, 8, 4))
    body = "M32 2.6H128L143 16L128 29.4H32L17 16Z"
    ends = stroke("M24 2.6C14 4 9 9 9 16S14 28 24 29.4", 3.4, "dark") + stroke("M24 2.6C14 4 9 9 9 16S14 28 24 29.4", 1.2, "line") + moon(6.4, 16, 5.2) + fill(star(14.6, 16, 5, 0.26), "line_hi")
    P["plate"] = part(both(ends, 160) + shaded(body) + glow(body) + stroke(body, 1.4, "line") + stroke("M34 5.6H126L138 16L126 26.4H34L22 16Z", 0.7, "line", 0.5), 160, 32, (42, 0, 42, 0), (44, 4, 44, 4))
    pb = "M14 1.8H62L72 15L62 28.2H14L4 15Z"
    P["primary"] = part(shaded(pb) + glow(pb) + stroke(pb, 1.5, "line") + stroke("M16 4.6H60L68 15L60 25.4H16L8 15Z", 0.7, "line_hi", 0.4) + both(stroke(circle(5, 15, 3), 2.6, "dark") + fill(circle(5, 15, 3), "line_hi") + fill(circle(5, 15, 1.3), "dark"), 76), 76, 30, (18, 0, 18, 0), (22, 6, 22, 6),
                        states={"normal": {"fill": "accent_dim-", "fill_hi": "accent_dim", "line": "line_hi"}, "hover": {"fill": "accent_dim", "fill_hi": "accent_dim+", "line": "text"}, "pressed": {"fill": "bg", "fill_hi": "accent_dim-", "line": "accent"},
                                "disabled": {"fill": "surface2", "fill_hi": "surface2", "line": ["line", 0.3], "line_hi": ["line", 0.3]}})
    b = step(5, 2, 58, 34, 4)
    P["nav"] = part(shaded(b) + glow(b) + stroke(b, 1.2, "line") + stroke(star(5.8, 18, 5.4, 0.3), 1.8, "dark") + fill(star(5.8, 18, 5.4, 0.3), "line_hi"), 60, 36, (13, 0, 9, 0), states={"pressed": {"fill": "accent_dim--", "fill_hi": "accent_dim-", "line": "accent"}})
    c = rounded(1.5, 1.5, 38.5, 18.5, 8.5)
    P["chip"] = part(fill(c, "fill") + stroke(c, 1.1, "line"), 40, 20, (11, 0, 11, 0), (13, 2, 13, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.4]}, "hover": {"fill": "surface3", "line": ["line", 0.75]}, "pressed": {"fill": "accent_dim--", "line": "accent"}, "disabled": {"fill": "surface", "line": ["line", 0.2]}})
    P["tab"] = part(vgrad("g", "accent", "accent", 0.0, 0.2) + '<path d="M0 0H48V28H0Z" fill="url(#g)"/>' + stroke("M0 28H48", 3.2, "dark") + stroke("M0 28H48", 1.3, "line_hi") + stroke(star(24, 27.6, 5, 0.34), 1.8, "dark") + fill(star(24, 27.6, 5, 0.34), "line_hi"), 48, 33, (2, 0, 2, 0))
    bars(P, stroke(circle(8.4, 8, 5.4), 3.2, "dark") + fill(circle(8.4, 8, 5.4), "fill") + stroke(circle(8.4, 8, 5.4), 1.2, "line") + fill(star(8.4, 8, 4.2, 0.32), "line_hi"), fill_d="M12 2H48V14H12Z", start=14, tip=0)
    slider(P, stroke(circle(8, 6, 3.6), 2.6, "dark") + stroke(circle(8, 6, 3.6), 1, "line"),
           fill(circle(10, 10, 8.6), "dark") + fill(circle(10, 10, 7.2), "fill") + stroke(circle(10, 10, 6.8), 1.4, "line") + fill(star(10, 10, 6, 0.36), "line_hi"))
    P["slider_fill"]["svg"] = P["slider_fill"]["svg"].replace("{line_hi}", "{accent}")
    scrolls(P, rounded, 4.2, rounded)
    radios(P, circle(9, 9, 7.2), circle(9, 9, 3.6))
    P["sep_gem"] = icon(moon(15, 8, 5) + moon(41, 8, 5, False) + stroke(circle(28, 8, 6.2), 3, "dark") + fill(circle(28, 8, 6.2), "fill") + stroke(circle(28, 8, 6.2), 1.2, "line") + fill(star(28, 8, 5.6, 0.3), "line_hi") + fill(circle(4, 8, 1.2), "line", 0.7) + fill(circle(52, 8, 1.2), "line", 0.7), 56, 16)
    P["trail"] = trail(fill(star(6, 6, 5, 0.28), "line_hi") + stroke(circle(15.4, 6, 2.2), 1, "line", 0.8), 17.6)
    # frame around a view: scale with tick marks between two lines, seals in the corners, the phases of the moon in the middle
    s = 192
    ticks = stroke("".join(f"M{x} {3.2}V{n(6.2 if (x // 6) % 4 else 9)}" for x in range(24, 169, 6)), 0.9, "line", 0.6) + "".join(stroke(circle(x, 9.2, 2.2), 0.9, "line", 0.7) for x in range(36, 168, 24))
    band = ring(rect(2, 2, s - 2, s - 2), rect(15, 15, s - 15, s - 15), "dark", 0.5)
    rails = wire(rect(2.6, 2.6, s - 2.6, s - 2.6), 1.2) + wire(rect(14.6, 14.6, s - 14.6, s - 14.6), 0.9)
    cor = stroke("M17 8.8C30 8.8 38 5 46 2.6M8.8 17C8.8 30 5 38 2.6 46", 1, "line", 0.8) + fill(circle(8.8, 8.8, 8.8), "dark") + seal(8.8, 8.8, 7.5) + fill(circle(28, 8, 1.8), "line_hi") + fill(circle(8, 28, 1.8), "line_hi")
    P["window"] = window(band + sides(ticks, s) + rails + four(cor, s, s), s, 72, 18)
    mid = (fill(rect(10, 1.2, 98, 16.4), "dark", 0.75) + moon(20, 8.6, 4.6) + moon(34, 8.6, 5.6) + moon(88, 8.6, 4.6, False) + moon(74, 8.6, 5.6, False) + fill(circle(54, 8.6, 8.6), "dark") + fill(circle(54, 8.6, 7.4), "fill_hi") + stroke(circle(54, 8.6, 7.4), 1.2, "line_hi")
           + fill(star(54, 8.6, 6.8, 0.26, 8), "line_hi") + stroke("M10 2.6V14.6M98 2.6V14.6", 1.2, "line"))
    P["window_mid"] = icon(mid, 108, 17.4)
    pts = [(50, 70), (96, 44), (150, 88), (128, 140), (210, 120), (300, 60), (350, 110), (330, 180), (70, 260), (120, 300), (60, 350), (240, 290), (300, 340), (370, 300), (250, 390), (190, 210)]
    con = "M50 70L96 44L150 88L128 140M150 88L210 120M300 60L350 110L330 180M70 260L120 300L60 350M240 290L300 340L370 300M300 340L250 390"
    P["backdrop"] = icon(stroke(con, 0.8, "line", 0.1) + "".join(fill(star(x, y, 4 if i % 3 else 6.5, 0.3), "line_hi", 0.2) for i, (x, y) in enumerate(pts)) + "".join(fill(circle(x, y, 0.9), "line_hi", 0.22) for x, y in ((20, 180), (180, 20), (250, 190), (400, 30), (390, 230), (160, 360), (30, 400), (280, 240))), 420)
    return {
        "dmc_theme": 1, "id": "arcane", "name": {"en": "Arcane", "de": "Arkan"}, "author": "Table Imp",
        "colors": {"bg": "#17122a", "surface": "#15102a", "surface2": "#1a1430", "surface3": "#31275a", "border": "#544a80", "text": "#eeeafb", "muted": "#b5add2", "faint": "#857ca8",
                   "accent": "#b79bff", "accent_dim": "#6346b8", "on_accent": "#140a30", "danger": "#e0546e", "success": "#5fc99a", "warning": "#f0c060", "info": "#6cc4f5"},
        "inks": {"line": "#9c8ad0", "line_hi": "#e4d9ff", "dark": "#090616", "fill": "#140f28", "fill_hi": "#211a40", "title": "#e8dcff"},
        "tv": {"paper": "#e9e2f3", "paper_border": "#8d77c0", "ink": "#221a35", "ink_accent": "#533c86", "backdrop": "#0c0818"},
        "radius": 2,
        "heading": {"uppercase": True, "fonts": ["Baskerville", "Palatino Linotype", "Georgia"], "weight": 700},
        "parts": P,
    }
