"""Sci-fi ship: a starship console – chamfered panels, thin lines with a cyan glow, brackets, tick marks and status lights."""
from .draw import *


def glow(d, w=1.1, col="line_hi", op=0.2):
    """A thin bright line over a wide faint one."""
    return stroke(d, w + 3.6, col, op) + stroke(d, w, col)


def light(x, y, r=1.6, col="accent"):
    return fill(circle(x, y, r + 1.6), col, 0.25) + fill(circle(x, y, r), col)


def bracket(s=1.0):
    """Corner piece for an upper left corner: a chamfered bracket with ticks and a light."""
    k = lambda v: n(v * s)
    return (stroke(f"M{k(3)} {k(30)}V{k(12)}L{k(12)} {k(3)}H{k(30)}", 2.6 * s, "dark") + glow(f"M{k(3)} {k(30)}V{k(12)}L{k(12)} {k(3)}H{k(30)}", 1.4 * s)
            + stroke(f"M{k(34)} {k(3)}H{k(38)}M{k(41)} {k(3)}H{k(43)}M{k(3)} {k(34)}V{k(38)}M{k(3)} {k(41)}V{k(43)}", 1.2 * s, "line_hi", 0.8) + light(9 * s, 9 * s, 1.3 * s))


def design():
    P = {}
    states = {"normal": {"line": ["line", 0.8]}, "hover": {"line": "line_hi", "fill": "surface3", "fill_hi": "surface3+"}, "pressed": {"line": "accent", "fill": "bg", "fill_hi": "bg"},
              "disabled": {"line": ["line", 0.3], "fill": "surface2", "fill_hi": "surface2"}, "_on": {"line": "accent", "fill": "accent_dim--", "fill_hi": "accent_dim-"}}
    common(P, cut, 4, lambda d, w: stroke(d, 3, "dark") + stroke(d, w, "line"), states, corner=stroke("M4 12V4H12", 1.2, "line_hi", 0.85))
    P["input"]["states"]["focus"] = {"line": "accent"}
    box = cut(1.8, 1.8, 16.2, 16.2, 3.5)
    P["check_on"] = icon(fill(box, "accent") + stroke(box, 1.4, "line_hi") + stroke("M5 9.2L8 12.2L13.4 6", 2.2, "on_accent", 1, "miter", "square"), 18)
    # card: a chamfered panel, a glowing edge, brackets in the corners
    f = cut(5, 5, 107, 107, 12)
    P["card"] = part(shaded(f) + stroke(f, 3, "dark") + stroke(f, 1.1, "line") + stroke(cut(9, 9, 103, 103, 10), 0.6, "line", 0.35) + four(bracket(), 112, 112),
                     112, 112, 44, (20, 18, 20, 18), line=5, edge=9)
    f2 = cut(2.4, 2.4, 49.6, 49.6, 7)
    P["card.light"] = part(fill(f2, "fill") + stroke(f2, 1.1, "line") + four(stroke("M5 13V8L8 5H13", 1, "line_hi", 0.7), 52, 52), 52, 52, 16, (14, 12, 14, 12), line=2.4, edge=6)
    f3 = cut(1.4, 1.4, 26.6, 26.6, 4)
    P["inset"] = part(fill(f3, "bg-", 0.8) + stroke(f3, 1, "line", 0.45), 28, 28, 7)
    fr = cut(2, 2, 44, 44, 7)
    P["popup"] = part(fill(fr, "surface2") + stroke(fr, 3, "dark") + glow(fr, 1, "line", 0.15) + stroke(cut(5.4, 5.4, 40.6, 40.6, 5), 0.6, "line", 0.3), 46, 46, 14, (13, 11, 13, 11))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M38 0V40", 3.6, "dark") + glow("M37.6 0V40", 1, "line", 0.18), 40, 40, (4, 4, 8, 4))
    # title plate: an angled tab with chevrons and two lights
    body = "M28 3H132L144 16L132 29H28L16 16Z"
    ends = stroke("M13 7L5 16L13 25", 2.4, "dark") + glow("M13 7L5 16L13 25", 1.2) + stroke("M8 10L3 16L8 22", 1, "line", 0.7) + light(21, 16, 1.2)
    P["plate"] = part(both(ends, 160) + shaded(body) + stroke(body, 3, "dark") + stroke(body, 1.2, "line") + stroke("M30 6.4H130", 0.7, "line_hi", 0.55), 160, 32, (44, 0, 44, 0), (46, 4, 46, 4))
    pb = cut(1.8, 1.8, 66.2, 28.2, 7)
    P["primary"] = part(shaded(pb) + stroke(pb, 3.4, "dark") + stroke(pb, 1.4, "line") + stroke("M8 25H18", 1.2, "on_accent", 0.5), 68, 30, (12, 0, 12, 0), (16, 6, 16, 6),
                        states={"normal": {"fill": "accent_dim", "fill_hi": "accent", "line": "line_hi"}, "hover": {"fill": "accent", "fill_hi": "accent+", "line": "text"},
                                "pressed": {"fill": "accent_dim-", "fill_hi": "accent_dim", "line": "accent"}, "disabled": {"fill": "surface2", "fill_hi": "surface2", "line": ["line", 0.3]}})
    b = cut(4, 2, 58, 34, 5)
    P["nav"] = part(shaded(b) + stroke(b, 3, "dark") + stroke(b, 1.1, "line") + stroke("M4.6 9V27", 2.4, "line_hi"), 60, 36, (12, 0, 8, 0),
                    states={"normal": {"line": ["line", 0.0], "fill": ["fill", 0.0], "fill_hi": ["fill_hi", 0.0], "line_hi": ["line_hi", 0.0], "dark": ["dark", 0.0]}, "hover": {"line": ["line", 0.5], "fill": "surface3", "fill_hi": "surface3+", "line_hi": ["line_hi", 0.4]},
                            "pressed": {"fill": "accent_dim--", "fill_hi": "accent_dim-", "line": "accent", "line_hi": "accent"}})
    c = cut(1.5, 1.5, 38.5, 18.5, 5)
    P["chip"] = part(fill(c, "fill") + stroke(c, 1.1, "line"), 40, 20, (9, 0, 9, 0), (12, 2, 12, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.45]}, "hover": {"fill": "surface3", "line": ["line", 0.8]}, "pressed": {"fill": "accent_dim--", "line": "accent"}, "disabled": {"fill": "surface", "line": ["line", 0.2]}})
    P["tab"] = part(vgrad("g", "accent", "accent", 0.0, 0.2) + '<path d="M0 0H44V28H0Z" fill="url(#g)"/>' + stroke("M0 29H44", 3.4, "dark") + glow("M0 29H44", 1.4, "accent", 0.3), 44, 32, (4, 0, 4, 0))
    bars(P, stroke("M14 2H7L2 7V9L7 14H14", 3.2, "dark") + glow("M14 2H7L2 7V9L7 14H14", 1.1, "line", 0.15), fill_d="M12 2H48L54 8L48 14H12L6 8Z", start=8, tip=0)
    slider(P, stroke("M11 2.4H7L5 4.4V7.6L7 9.6H11", 2.4, "dark") + stroke("M11 2.4H7L5 4.4V7.6L7 9.6H11", 1, "line"),
           fill(poly(10, 10, 9, 6, 30), "dark") + fill(poly(10, 10, 7.4, 6, 30), "line") + fill(poly(10, 10, 4.2, 6, 30), "accent") + fill(circle(10, 10, 1.6), "line_hi"))
    P["slider_fill"]["svg"] = P["slider_fill"]["svg"].replace("{line_hi}", "{accent}")
    scrolls(P, cut, 2.5, cut)
    radios(P, poly(9, 9, 7.8, 6, 30), poly(9, 9, 4, 6, 30))
    P["sep_gem"] = icon(stroke("M2 8H14M34 8H46", 1, "line", 0.6) + stroke("M16 5L19 8L16 11M32 5L29 8L32 11", 1.2, "line_hi") + fill(diamond(24, 8, 4.4), "dark") + light(24, 8, 2.2), 48, 16)
    P["trail"] = trail(stroke("M1 2L5 6L1 10", 1.2, "line_hi") + light(9, 6, 1.4), 12)
    # frame around a view: two rails with tick marks, a heavy bracket in each corner
    s = 180
    ticks = "".join(f"M{x} 9V12" for x in range(48, 136, 8))
    edge = stroke(ticks, 1, "line", 0.55) + stroke("M60 4.4H120", 2.2, "dark") + stroke("M60 4.4H120", 1, "line_hi", 0.6)
    rails = stroke(rect(3.2, 3.2, s - 3.2, s - 3.2), 2.4, "dark") + glow(rect(3.2, 3.2, s - 3.2, s - 3.2), 0.9, "line", 0.14) + stroke(rect(13.2, 13.2, s - 13.2, s - 13.2), 0.7, "line", 0.45)
    cor = (fill("M2 2H40L30 12H12V30L2 40Z", "surface3") + stroke("M2 2H40L30 12H12V30L2 40Z", 2.2, "dark") + stroke("M2 2H40L30 12H12V30L2 40Z", 1.1, "line")
           + glow("M16 7H26M7 16V26", 1.1) + light(7, 7, 1.8))
    P["window"] = window(rails + sides(edge, s) + four(cor, s, s), s, 72, 16)
    mid = "M14 2H66L58 12H22Z"
    P["window_mid"] = icon(fill(mid, "surface3") + stroke(mid, 2.2, "dark") + stroke(mid, 1.1, "line") + light(32, 6.6, 1.5) + light(40, 6.6, 1.5, "line_hi") + light(48, 6.6, 1.5), 80, 14)
    grid = stroke("M0 .5H96M.5 0V96", 1, "line", 0.05) + stroke("M44 48H52M48 44V52", 1, "line_hi", 0.07)
    P["backdrop"] = icon(grid, 96)
    return {
        "dmc_theme": 1, "id": "scifi", "name": {"en": "Starship", "de": "Raumschiff"}, "author": "Table Imp", "version": "1.0",
        "colors": {"bg": "#0e151c", "surface": "#111a22", "surface2": "#0f171e", "surface3": "#1b2833", "border": "#2e4658", "text": "#d9e7ef", "muted": "#90a8b7", "faint": "#617787",
                   "accent": "#4fd1e8", "accent_dim": "#1f6f80", "on_accent": "#03151a", "danger": "#ff5a5f", "success": "#45d483", "warning": "#ffb547", "info": "#5aa9ff"},
        "inks": {"line": "#3f8ea5", "line_hi": "#9ce8f7", "dark": "#04080c", "fill": "#101920", "fill_hi": "#17232d", "title": "#c2f4ff"},
        "tv": {"paper": "#dfe8ec", "paper_border": "#3f8ea5", "ink": "#101a22", "ink_accent": "#155566", "backdrop": "#05090d"},
        "radius": 2,
        "heading": {"uppercase": True, "fonts": ["Avenir Next Condensed", "DIN Condensed"], "weight": 600, "small": True},
        "icons": {"stroke": 1.6, "cap": "square", "join": "miter", "glow": 0.5},
        "font": ("rajdhani", "Rajdhani-SemiBold.ttf"),
        "parts": P,
    }
