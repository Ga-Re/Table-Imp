"""Dwarvish: stone plates in bronze frames, braided bands."""
from .draw import *


def design():
    P = {}
    states = {"normal": {"line": ["line", 0.75], "line_hi": ["line_hi", 0.45]}, "hover": {"fill": "surface3", "fill_hi": "surface3+", "line": "line"}, "pressed": {"fill": "bg", "fill_hi": "bg", "line": "line_hi"},
              "disabled": {"fill": "surface2", "fill_hi": "surface2", "line": ["line", 0.3], "line_hi": ["line", 0.1]}, "_on": {"fill": "accent_dim--", "fill_hi": "accent_dim-"}}
    common(P, cut, 5, lambda d, w: stroke(d, 3.2, "dark") + stroke(d, 1.7, "line") + stroke(d, 0.6, "line_hi"), states, width=44, height=32, corner=stroke("M5.5 14V10L10 5.5H14", 1, "line", 0.8))
    P["input"]["states"]["focus"] = {"line": "line_hi"}
    f = cut(6, 6, 110, 110, 8)
    bracket = metal("M3 36V14L14 3H36", 3.4) + metal("M10.4 30V17.4L17.4 10.4H30", 1.7) + stroke("M3.6 32.6H10M32.6 3.6V10", 1.6, "line_hi", 0.75) + fill(diamond(10.6, 10.6, 3.6), "line") + stroke(diamond(10.6, 10.6, 3.6), 1, "dark")
    P["card"] = part(shaded(f) + metal(f, 2.6) + stroke(cut(11, 11, 105, 105, 7), 1, "line", 0.45) + four(bracket, 116, 116), 116, 116, 38, (22, 19, 22, 19), line=6, edge=12)
    f2 = cut(2.6, 2.6, 49.4, 49.4, 6)
    P["card.light"] = part(fill(f2, "fill") + metal(f2, 1.8) + four(stroke("M6.5 16V10.5L10.5 6.5H16", 1.1, "line", 0.8), 52, 52), 52, 52, 18, (14, 12, 14, 12), line=2.6, edge=6)
    f3 = cut(1.4, 1.4, 28.6, 28.6, 4)
    P["inset"] = part(fill(f3, "bg", 0.8) + stroke(f3, 1.1, "line", 0.42), 30, 30, 8)
    fr = cut(2.4, 2.4, 45.6, 45.6, 6)
    P["popup"] = part(fill(fr, "surface2") + metal(fr, 1.9) + stroke(cut(6.4, 6.4, 41.6, 41.6, 5), 0.8, "line", 0.3), 48, 48, 14, (13, 12, 13, 12))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M38 0V40", 4, "dark") + stroke("M38 0V40", 1.8, "line", 0.8), 40, 40, (4, 4, 8, 4))
    body = "M34 2H126L140 16L126 30H34L20 16Z"
    rune = metal("M26 5L10 16L26 27", 2.2) + wire("M19 10L25 16L19 22L13 16Z", 1.3) + wire("M9 7L2.5 16L9 25", 1.5)
    P["plate"] = part(both(rune, 160) + shaded(body) + metal(body, 2.2), 160, 32, (44, 0, 44, 0), (48, 4, 48, 4))
    pb = "M12 2.6H62L71 16L62 29.4H12L3 16Z"
    P["primary"] = part(shaded(pb) + stroke(pb, 4.2, "dark") + stroke(pb, 2.2, "line") + stroke(pb, 0.8, "line_hi") + both(stroke("M15 7.5L9 16L15 24.5", 1.1, "dark", 0.55), 74), 74, 32, (18, 0, 18, 0), (22, 6, 22, 6),
                        states={"normal": {"fill": "accent_dim", "fill_hi": "accent"}, "hover": {"fill": "accent", "fill_hi": "accent+", "line_hi": "text"}, "pressed": {"fill": "accent_dim-", "fill_hi": "accent_dim"},
                                "disabled": {"fill": "surface2", "fill_hi": "surface2", "line": ["line", 0.35], "line_hi": ["line", 0.1]}})
    b = cut(2, 2, 58, 34, 6)
    P["nav"] = part(shaded(b) + stroke(b, 3.8, "dark") + stroke(b, 1.8, "line") + stroke(b, 0.6, "line_hi"), 60, 36, (12, 0, 12, 0), states={"pressed": {"fill": "accent_dim--", "fill_hi": "accent_dim-"}})
    c = cut(1.5, 1.5, 38.5, 18.5, 5)
    P["chip"] = part(fill(c, "fill") + stroke(c, 1.2, "line"), 40, 20, (9, 0, 9, 0), (12, 2, 12, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.45]}, "hover": {"fill": "surface3", "line": ["line", 0.8]}, "pressed": {"fill": "accent_dim--", "line": "line_hi"}, "disabled": {"fill": "surface", "line": ["line", 0.2]}})
    P["tab"] = part(vgrad("g", "accent", "accent", 0.02, 0.2) + '<path d="M0 28V7L7 0H37L44 7V28Z" fill="url(#g)"/>' + stroke("M0 29H44", 4, "dark") + stroke("M0 29H44", 2.2, "line") + stroke("M0 29H44", 0.8, "line_hi"), 44, 32, (10, 0, 10, 0))
    bars(P, metal("M15 2L4 8L15 14", 1.6), line_w=1.7, start=8, tip=7)
    k = cut(2.5, 2.5, 17.5, 17.5, 4.5)
    slider(P, stroke("M11 2.4L5 6L11 9.6", 2.8, "dark") + stroke("M11 2.4L5 6L11 9.6", 1.2, "line"), fill(k, "line") + stroke(k, 2, "dark") + stroke(cut(5, 5, 15, 15, 3), 1, "line_hi") + fill(diamond(10, 10, 3.2), "dark", 0.7))
    P["slider_fill"]["svg"] = P["slider_fill"]["svg"].replace("{line_hi}", "{accent}")
    scrolls(P, cut, 3, cut)
    radios(P, diamond(9, 9, 7.4), diamond(9, 9, 4.2))
    g = "M24 1L31 8L24 15L17 8Z"
    P["sep_gem"] = icon(wire("M14 2.5L8.5 8L14 13.5M8 2.5L2.5 8L8 13.5", 1.3) + wire("M34 2.5L39.5 8L34 13.5M40 2.5L45.5 8L40 13.5", 1.3) + fill(g, "line") + stroke(g, 1.5, "dark") + fill("M24 4L28 8H20Z", "line_hi"), 48, 16)
    P["trail"] = trail(stroke(diamond(5.5, 6, 4), 1.4, "line", 0.9), 9.5)
    # frame around a view: braid between two rods, an angled plate in each corner
    s = 168
    braid = lambda x, k: "".join(wire(f"M{x} {a}" + "".join(f"L{x+12*(i+1)} {b if i % 2 == 0 else a}" for i in range(k)), 1.2) for a, b in ((5.2, 12.2), (12.2, 5.2)))
    ring_bg = ring(rect(2.2, 2.2, s - 2.2, s - 2.2), rect(15.2, 15.2, s - 15.2, s - 15.2), "dark", 0.7)
    rods = metal(rect(2.4, 2.4, s - 2.4, s - 2.4), 1.8) + metal(rect(15.4, 15.4, s - 15.4, s - 15.4), 1.5)
    plate = "M2.2 2.2H50L40 16.8H16.8V40L2.2 50Z"
    cor = shaded(plate, "surface3+", "fill", "c") + metal(plate, 1.8) + stroke("M20 9.4H36M9.4 20V36", 1.2, "line", 0.8) + fill(diamond(9.4, 9.4, 4.2), "line") + stroke(diamond(9.4, 9.4, 4.2), 1, "dark") + fill("M9.4 6.4L12.4 9.4H6.4Z", "line_hi")
    P["window"] = window(ring_bg + sides(braid(36, 8), s) + rods + four(cor, s, s), s, 72, 19)
    mid = "M16 2.2H84L74 16.8H26Z"
    P["window_mid"] = icon(shaded(mid, "surface3+", "fill") + metal(mid, 1.8) + fill(diamond(50, 9.4, 6, 5), "line") + stroke(diamond(50, 9.4, 6, 5), 1, "dark") + fill("M50 5.6L54 9.4H46Z", "line_hi") + stroke("M38 5.4L34 9.4L38 13.4M62 5.4L66 9.4L62 13.4", 1.3, "line"), 100, 19)
    crack = ("M0 60L34 72L66 48L104 66L128 52L170 84M104 66L112 108L96 146L118 190M420 0L404 38L420 70L408 108L366 130L352 176M408 108L420 118"
             "M36 420L62 372L48 336L84 306L92 262M84 306L130 318L158 296M230 420L246 388L292 376L310 334M292 376L338 392L366 420M210 190L244 206L252 244L292 258")
    P["backdrop"] = icon(stroke(crack, 1.5, "dark", 0.34) + at(0.8, 1, stroke(crack, 0.7, "line_hi", 0.045)), 420)
    return {
        "dmc_theme": 1, "id": "dwarf", "name": {"en": "Dwarvish", "de": "Zwergisch"}, "author": "Table Imp",
        "colors": {"bg": "#1b1f23", "surface": "#202529", "surface2": "#23282d", "surface3": "#333a40", "border": "#5d5345", "text": "#efe8da", "muted": "#b3aa99", "faint": "#857c6d",
                   "accent": "#d9a052", "accent_dim": "#96682f", "on_accent": "#1b1004", "danger": "#d04f3c", "success": "#6fa85a", "warning": "#efb23e", "info": "#6ba3cf"},
        "inks": {"line": "#b07c40", "line_hi": "#f0c684", "dark": "#0a0c0e", "fill": "#1e2327", "fill_hi": "#2b3136", "title": "#ecd3a4"},
        "tv": {"paper": "#e6dac2", "paper_border": "#96682f", "ink": "#2a2016", "ink_accent": "#6e4519", "backdrop": "#0e1012"},
        "radius": 3,
        "heading": {"uppercase": True, "fonts": ["Copperplate", "Trajan Pro", "Cinzel"], "weight": 700},
        "parts": P,
    }
