"""Elvish: silver branches that wind around each other, leaves, star crystals; title plates in pale gold."""
from .draw import *


def crystal(x, y, r, col="line_hi"):
    return stroke(star(x, y, r, 0.36), 2, "dark") + fill(star(x, y, r, 0.36), "line") + fill(star(x, y, r * 0.8, 0.22), col)


def vines(x, k, y=8.6, a=4.2):
    """Two branches winding around each other; one turn = 48 px."""
    out = ""
    for s in (1, -1):
        d = f"M{x} {n(y)}"
        for i in range(k * 2):
            t = s if i % 2 == 0 else -s
            x0 = x + i * 24
            d += f"C{x0+7} {n(y - a*1.35*t)} {x0+17} {n(y - a*1.35*t)} {x0+24} {n(y)}"
        out += wire(d, 1.5 if s == 1 else 1.2, "line" if s == 1 else "line_lo")
    return out.replace("{line_lo}", "{line-}")


def design():
    P = {}
    states = {"normal": {"line": ["line", 0.7]}, "hover": {"line": "line_hi", "fill": "surface3", "fill_hi": "surface3+"}, "pressed": {"line": "accent", "fill": "bg", "fill_hi": "bg"},
              "disabled": {"line": ["line", 0.3], "fill": "surface2", "fill_hi": "surface2"}, "_on": {"line": "accent", "fill": "accent_dim--", "fill_hi": "accent_dim-"}}
    common(P, scoop, 5, lambda d, w: stroke(d, 3, "dark") + stroke(d, w, "line"), states, corner=stroke("M4.2 13C4.2 8.5 8.5 4.2 13 4.2", 0.9, "line", 0.7))
    box = rounded(1.8, 1.8, 16.2, 16.2, 4)
    P["check_off"] = icon(fill(box, "bg-") + stroke(box, 3, "dark", 0.5) + stroke(box, 1.4, "muted"), 18)
    P["check_on"] = icon(fill(box, "accent") + stroke(box, 1.4, "line_hi") + stroke("M5 9.2L8 12.2L13.4 6", 2.2, "on_accent", 1, "round", "round"), 18)
    P["check_mixed"] = icon(fill(box, "accent") + stroke(box, 1.4, "line_hi") + stroke("M5.5 9H12.5", 2.2, "on_accent", 1, "round", "round"), 18)
    # card: corners curved inwards, a star crystal in each, a twig along both edges
    f = scoop(5, 5, 103, 103, 13)
    inner = scoop(8.6, 8.6, 99.4, 99.4, 12)
    cor = (wire("M5 46C5 34 2.6 30 3.4 23C4 18.6 9 18.4 12.4 12.4C18.4 9 18.6 4 23 3.4C30 2.6 34 5 46 5", 1.4)
           + leaf(26, 4.4, 11, -10, "leaf") + leaf(4.4, 26, 11, 100, "leaf") + leaf(21, 5.6, 8, 38, "leaf") + leaf(5.6, 21, 8, 52, "leaf") + crystal(7.6, 7.6, 6.6))
    P["card"] = part(shaded(f) + wire(f, 1.5) + stroke(inner, 0.9, "line", 0.35) + four(cor, 108, 108), 108, 108, 48, (20, 18, 20, 18), line=5, edge=9)
    f2 = scoop(2.6, 2.6, 49.4, 49.4, 8)
    P["card.light"] = part(fill(f2, "fill") + wire(f2, 1.2) + four(fill(star(4.6, 4.6, 3.6, 0.35), "line"), 52, 52), 52, 52, 16, (14, 12, 14, 12), line=2.6, edge=6)
    f3 = scoop(1.4, 1.4, 28.6, 28.6, 5)
    P["inset"] = part(fill(f3, "bg-", 0.72) + stroke(f3, 1, "line", 0.36), 30, 30, 9)
    fr = scoop(2, 2, 44, 44, 7)
    P["popup"] = part(fill(fr, "surface2") + wire(fr, 1.3) + stroke(scoop(5.2, 5.2, 40.8, 40.8, 6.6), 0.8, "line", 0.3), 46, 46, 14, (13, 11, 13, 11))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M38 0V40", 3.6, "dark") + stroke("M38 0V40", 1.4, "line", 0.75), 40, 40, (4, 4, 8, 4))
    body = "M30 3H130C136 3 139 8 147 16C139 24 136 29 130 29H30C24 29 21 24 13 16C21 8 24 3 30 3Z"
    ends = leaf(20, 9, 15, 205, "leaf") + leaf(20, 23, 15, 155, "leaf") + wire("M27 3C18 5 14 10 8 16C14 22 18 27 27 29", 1.3) + crystal(9, 16, 7.4)
    P["plate"] = part(both(ends, 160) + shaded(body) + wire(body, 1.6, "title-") + stroke("M32 6H128C133 6 136 11 142 16C136 21 133 26 128 26H32C27 26 24 21 18 16C24 11 27 6 32 6Z", 0.7, "title", 0.45), 160, 32, (44, 0, 44, 0), (46, 4, 46, 4))
    pb = "M16 1.8H62C66 1.8 68 6 72.4 15C68 24 66 28.2 62 28.2H16C12 28.2 10 24 5.6 15C10 6 12 1.8 16 1.8Z"
    P["primary"] = part(shaded(pb) + stroke(pb, 3.4, "dark") + stroke(pb, 1.5, "line") + both(stroke(star(7, 15, 5.6, 0.36), 1.6, "dark") + fill(star(7, 15, 5.6, 0.36), "line_hi"), 78), 78, 30, (20, 0, 20, 0), (23, 6, 23, 6),
                        states={"normal": {"fill": "accent_dim-", "fill_hi": "accent_dim", "line": "title"}, "hover": {"fill": "accent_dim", "fill_hi": "accent_dim+", "line": "title+"}, "pressed": {"fill": "bg", "fill_hi": "accent_dim-", "line": "accent"},
                                "disabled": {"fill": "surface2", "fill_hi": "surface2", "line": ["line", 0.3], "line_hi": ["line", 0.3]}})
    b = scoop(5, 2, 58, 34, 6)
    P["nav"] = part(shaded(b) + stroke(b, 3.2, "dark") + stroke(b, 1.3, "line") + stroke(star(5.8, 18, 5.6, 0.34), 1.8, "dark") + fill(star(5.8, 18, 5.6, 0.34), "line_hi"), 60, 36, (14, 0, 12, 0), states={"pressed": {"fill": "accent_dim--", "fill_hi": "accent_dim-", "line": "accent"}})
    c = "M10 1.5H30C34 1.5 35 6 38.4 10C35 14 34 18.5 30 18.5H10C6 18.5 5 14 1.6 10C5 6 6 1.5 10 1.5Z"
    P["chip"] = part(fill(c, "fill") + stroke(c, 1.1, "line"), 40, 20, (11, 0, 11, 0), (14, 2, 14, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.4]}, "hover": {"fill": "surface3", "line": ["line", 0.75]}, "pressed": {"fill": "accent_dim--", "line": "accent"}, "disabled": {"fill": "surface", "line": ["line", 0.2]}})
    P["tab"] = part(vgrad("g", "accent", "accent", 0.0, 0.16) + '<path d="M0 0H48V28H0Z" fill="url(#g)"/>' + wire("M0 28C8 25.6 14 25.8 24 28C34 30.2 40 30.4 48 28", 1.4, "line_hi") + leaf(24, 28, 10, -14, "accent") + leaf(24, 28, 10, 194, "accent"), 48, 32, (4, 0, 4, 0))
    bars(P, wire("M16 2C10 3 8 6 3 8C8 10 10 13 16 14", 1.3) + fill(star(4.6, 8, 3.8, 0.4), "line_hi"), fill_d="M14 2H46C51 3 53 6 56 8C53 10 51 13 46 14H14C9 13 7 10 4 8C7 6 9 3 14 2Z", start=8, tip=6)
    slider(P, stroke("M11 2.4C8 3 7 5 5 6C7 7 8 9 11 9.6", 2.6, "dark") + stroke("M11 2.4C8 3 7 5 5 6C7 7 8 9 11 9.6", 1, "line"),
           fill(circle(10, 10, 8.4), "dark") + fill(circle(10, 10, 6.9), "line") + fill(star(10, 10, 6.4, 0.34), "line_hi") + stroke(circle(10, 10, 4), 0.7, "dark", 0.35))
    P["slider_fill"]["svg"] = P["slider_fill"]["svg"].replace("{line_hi}", "{accent}")
    scrolls(P, rounded, 4.2, rounded)
    radios(P, circle(9, 9, 7.2), star(9, 9, 5.6, 0.42))
    P["sep_gem"] = icon(leaf(25, 8, 13, 180, "leaf") + leaf(31, 8, 13, 0, "leaf") + wire("M3 8C8 4 12 4 18 8M53 8C48 4 44 4 38 8", 1.1) + crystal(28, 8, 7), 56, 16)
    P["trail"] = trail(wire("M1 6C4 1.6 8 1.6 11 6S18 10.4 21 6", 1) + fill(star(11, 6, 3.8, 0.4), "line_hi"), 21)
    # frame around a view: winding branches with leaves, a large crystal in each corner
    s = 192
    edge = vines(24, 3) + "".join(leaf(x, 8.6 - 3.4, 9, r, "leaf", 0.36) for x, r in ((84, -22), (36, -22), (132, -22))) + "".join(leaf(x, 8.6 + 3.2, 8, r, "leaf", 0.36) for x, r in ((108, 160), (60, 160), (156, 160)))
    cor = wire("M25 8.6C20 4 15 3 10 3.4C4 4 4 4 3.4 10C3 15 4 20 8.6 25", 1.6) + leaf(24, 8.6, 13, -14, "leaf", 0.36) + leaf(8.6, 24, 13, 104, "leaf", 0.36) + stroke(circle(9.6, 9.6, 6.6), 1, "line", 0.7) + crystal(9.6, 9.6, 8.4)
    P["window"] = window(stroke(rect(1, 1, s - 1, s - 1), 1.2, "line", 0.35) + sides(edge, s) + four(cor, s, s), s, 72, 18)
    P["window_mid"] = icon(leaf(40, 8, 15, 188, "leaf") + leaf(56, 8, 15, -8, "leaf") + leaf(40, 9.4, 12, 168, "leaf") + leaf(56, 9.4, 12, 12, "leaf") + fill(diamond(48, 8.8, 9.4, 8), "dark") + fill(diamond(48, 8.8, 7.6, 6.6), "line") + fill("M48 2.2L55.6 8.8H40.4Z", "line_hi") + fill(diamond(48, 8.8, 3, 4), "accent"), 96, 18)
    leaves = "".join(f'<g opacity="0.07" transform="translate({x} {y}) rotate({r})">' + stroke(f"M0 0C{l*.25} {-l*.4} {l*.65} {-l*.4} {l} 0C{l*.65} {l*.3} {l*.25} {l*.3} 0 0ZM0 0H{l}", 1.1, "line_hi") + "</g>"
                     for x, y, r, l in ((40, 60, 30, 46), (210, 40, 110, 38), (330, 120, 200, 52), (120, 210, -35, 40), (260, 260, 60, 48), (60, 340, 10, 44), (350, 350, 150, 40), (190, 360, -80, 34)))
    P["backdrop"] = icon(leaves, 420)
    for k in P:
        P[k]["svg"] = P[k]["svg"].replace("{leaf}", "{success-}")
    return {
        "dmc_theme": 1, "id": "elf", "name": {"en": "Elvish", "de": "Elfisch"}, "author": "Table Imp",
        "colors": {"bg": "#172a2a", "surface": "#132323", "surface2": "#142626", "surface3": "#234040", "border": "#4c6560", "text": "#ecefe4", "muted": "#b0beb0", "faint": "#7f9088",
                   "accent": "#9fdcc8", "accent_dim": "#3f7a6a", "on_accent": "#0a1c18", "danger": "#d65a55", "success": "#8fb562", "warning": "#e4bd62", "info": "#7cbfe0"},
        "inks": {"line": "#a9ad9c", "line_hi": "#eef1e2", "dark": "#081312", "fill": "#112121", "fill_hi": "#1b3231", "title": "#e0cd96"},
        "tv": {"paper": "#e7ebdc", "paper_border": "#7d9470", "ink": "#1c2a22", "ink_accent": "#3d5f3c", "backdrop": "#0b1716"},
        "radius": 5,
        "heading": {"uppercase": True, "fonts": ["Optima", "Candara", "Gill Sans"], "weight": 700},
        "parts": P,
    }
