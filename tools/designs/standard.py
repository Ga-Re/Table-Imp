"""Standard: thin silver lines with knots in the corners (the user's sheet)."""
from .draw import *


def design():
    P = {}
    states = {"normal": {"line": ["line", 0.72]}, "hover": {"line": "line_hi", "fill": "surface3", "fill_hi": "surface3+"}, "pressed": {"line": "accent", "fill": "bg", "fill_hi": "bg"},
              "disabled": {"line": ["line", 0.3], "fill": "surface2", "fill_hi": "surface2"}, "_on": {"line": "line_hi", "fill": "accent_dim-", "fill_hi": "accent_dim"}}
    common(P, rect, 0, lambda d, w: stroke(d, 3, "dark") + stroke(d, w, "line"), states, corner=stroke("M5 12V5H12", 1, "line", 0.75))
    # card: a square woven with a quarter circle in every corner
    f = rect(4.8, 4.8, 91.2, 91.2)
    knot = wire("M7 7H17.4A10.4 10.4 0 0 1 7 17.4Z", 1.3) + wire(rect(1.8, 1.8, 11.6, 11.6), 1.4) + wire("M7 13.6V7H13.6", 1.3)
    P["card"] = part(shaded(f) + wire(f, 1.5) + four(knot, 96, 96), 96, 96, 26, (20, 17, 20, 18), line=4.8, edge=7)
    f2 = rect(2.6, 2.6, 45.4, 45.4)
    P["card.light"] = part(fill(f2, "fill") + wire(f2, 1.2) + four(stroke("M6 13V6H13", 1, "line", 0.7), 48, 48), 48, 48, 15, (14, 12, 14, 12), line=2.6, edge=5)
    f3 = rect(1.4, 1.4, 22.6, 22.6)
    P["inset"] = part(fill(f3, "bg", 0.72) + stroke(f3, 1, "line", 0.34), 24, 24, 6)
    P["popup"] = part(fill(rect(1, 1, 39, 39), "surface2") + wire(rect(2, 2, 38, 38), 1.2) + stroke(rect(5, 5, 35, 35), 0.8, "line", 0.25), 40, 40, 10, (11, 10, 11, 10))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M38.2 0V40", 3.4, "dark") + stroke("M38.2 0V40", 1.3, "line", 0.7), 40, 40, (4, 4, 8, 4))
    body = "M30 2H110L122 15L110 28H30L18 15Z"
    ends = wire("M23 5.5L10 15L23 24.5", 1.4) + wire("M15.5 8L24 15L15.5 22L7 15Z", 1.2) + wire("M11.5 5L2.5 15L11.5 25", 1.3)
    P["plate"] = part(both(ends, 140) + shaded(body) + wire(body, 1.5), 140, 30, (36, 0, 36, 0), (40, 4, 40, 4))
    pb = "M1.8 1.8H48L61 15L48 28.2H1.8Z"
    P["primary"] = part(shaded(pb) + stroke(pb, 3.2, "dark") + stroke(pb, 1.5, "line") + wire("M59 5.5L68 15L59 24.5L50 15Z", 1.3), 70, 30, (8, 0, 26, 0), (14, 6, 31, 6),
                        states={"normal": {"fill": "accent_dim-", "fill_hi": "accent_dim", "line": "line_hi"}, "hover": {"fill": "accent_dim", "fill_hi": "accent_dim+", "line": "text"}, "pressed": {"fill": "bg", "fill_hi": "accent_dim-", "line": "accent"},
                                "disabled": {"fill": "surface2", "fill_hi": "surface2", "line": ["line", 0.3]}})
    b = rect(5.6, 2, 58.4, 32)
    P["nav"] = part(shaded(b) + stroke(b, 3, "dark") + stroke(b, 1.2, "line") + fill(diamond(5.8, 17, 5), "line") + stroke(diamond(5.8, 17, 5), 1.4, "dark"), 60, 34, (13, 0, 6, 0),
                    states={"pressed": {"fill": "accent_dim-", "fill_hi": "accent_dim", "line": "line_hi"}})
    c = "M9 1.5H31L38.5 10L31 18.5H9L1.5 10Z"
    P["chip"] = part(fill(c, "fill") + stroke(c, 1.1, "line"), 40, 20, (11, 0, 11, 0), (14, 2, 14, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.4]}, "hover": {"fill": "surface3", "line": ["line", 0.7]}, "pressed": {"fill": "accent_dim-", "line": "accent"}, "disabled": {"fill": "surface", "line": ["line", 0.2]}})
    P["tab"] = part(vgrad("g", "accent", "accent", 0.0, 0.16) + '<path d="M0 0H40V28H0Z" fill="url(#g)"/>' + stroke("M0 28H40", 3.4, "dark") + stroke("M0 28H40", 1.5, "line_hi")
                    + fill(diamond(20, 28, 3.4), "line_hi") + stroke(diamond(20, 28, 3.4), 1, "dark"), 40, 32, (2, 0, 2, 0))
    bars(P, stroke("M14 2L7 8L14 14", 3.4, "dark") + stroke("M8.5 2.6L2 8L8.5 13.4", 3, "dark") + stroke("M14 2L7 8L14 14", 1.3, "line") + stroke("M8.5 2.6L2 8L8.5 13.4", 1.2, "line"))
    slider(P, stroke("M11 2.4L5 6L11 9.6", 2.6, "dark") + stroke("M11 2.4L5 6L11 9.6", 1, "line"),
           fill(diamond(10, 10, 9), "dark") + fill(diamond(10, 10, 7.4), "line") + fill("M10 5.2V14.8L5.2 10Z", "line_hi") + stroke(diamond(10, 10, 4.8), 0.9, "dark", 0.6))
    scrolls(P, lambda x0, y0, x1, y1, c: f"M{x0} {y0+6}L{(x0+x1)/2} {y0}L{x1} {y0+6}V{y1-6}L{(x0+x1)/2} {y1}L{x0} {y1-6}Z" if y1 > x1 else f"M{x0+6} {y0}L{x0} {(y0+y1)/2}L{x0+6} {y1}H{x1-6}L{x1} {(y0+y1)/2}L{x1-6} {y0}Z", 0, rect)
    radios(P, diamond(9, 9, 7.4), diamond(9, 9, 4))
    gem = "M20 1L27 8L20 15L13 8Z"
    P["sep_gem"] = icon(wire("M11 3L6 8L11 13", 1.2) + wire("M29 3L34 8L29 13", 1.2) + fill(gem, "line") + stroke(gem, 1.4, "dark") + fill("M20 4.4L23.6 8H16.4Z", "line_hi"), 40, 16)
    P["trail"] = trail(fill(diamond(5, 6, 4), "line", 0.9) + stroke("M11 2.5L14.5 6L11 9.5", 1, "line", 0.7), 14.5)
    # frame around a view
    w = wire(rect(4.6, 4.6, 175.4, 175.4), 1.4)
    cor = wire("M4.6 78L10.4 68V10.4H68L78 4.6", 1.2) + wire(rect(1.9, 1.9, 11, 11), 1.3) + wire(rect(7.2, 7.2, 13, 13), 1.1)
    P["window"] = window(w + four(cor, 180, 180), 180, 84, 15)
    P["window_mid"] = icon(wire("M6 4.6L12 10.4H52L58 4.6", 1.2) + wire("M22 1.6L18.6 4.6L22 7.6M42 1.6L45.4 4.6L42 7.6", 1.1) + fill(diamond(32, 5, 4.6), "line") + stroke(diamond(32, 5, 4.6), 1.3, "dark") + fill("M32 2.4L34.6 5H29.4Z", "line_hi"), 64, 13)
    P["backdrop"] = icon(stroke("M0 .5H96M.5 0V96", 1, "line", 0.035), 96)
    return {
        "dmc_theme": 1, "id": "standard", "name": "Standard", "author": "Table Imp",
        "colors": {"bg": "#25323e", "surface": "#1c2731", "surface2": "#19222a", "surface3": "#2b3843", "border": "#52606b", "text": "#e3e7e9", "muted": "#a9b3ba", "faint": "#7d8992",
                   "accent": "#c6d3db", "accent_dim": "#5b6d7a", "on_accent": "#10181e", "danger": "#d8494a", "success": "#5cb26b", "warning": "#e8a53a", "info": "#6ea6e6"},
        "inks": {"line": "#a2abb1", "line_hi": "#dfe5e8", "dark": "#0d1318", "fill": "#161e25", "fill_hi": "#1e2932", "title": "#e9edef"},
        "tv": {"paper": "#dfe3e5", "paper_border": "#7d8992", "ink": "#1a2229", "ink_accent": "#33495a", "backdrop": "#10171c"},
        "radius": 1.5, "tint": True,
        "heading": {"uppercase": True, "fonts": ["Avenir Next Condensed", "Roboto Condensed", "Arial Narrow"], "weight": 700, "small": True},
        "parts": P,
    }
