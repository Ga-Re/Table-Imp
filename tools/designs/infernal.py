"""Infernal: black iron with embers – spiked frames, curved horns in the corners, flames, a glowing crack in the ground."""
from .draw import *


def iron(d, w=2.2):
    """Dark iron with a glowing seam."""
    return stroke(d, w + 2.6, "dark") + stroke(d, w, "line") + stroke(d, w * 0.3, "line_hi", 0.7)


def flame(x, y, h, rot=0.0):
    """A tongue of fire standing on x, y."""
    o = f"M0 0C{n(-h*.42)} {n(-h*.2)} {n(-h*.34)} {n(-h*.62)} {n(-h*.06)} {n(-h)}C{n(-h*.02)} {n(-h*.7)} {n(h*.16)} {n(-h*.66)} {n(h*.2)} {n(-h*.48)}C{n(h*.3)} {n(-h*.58)} {n(h*.36)} {n(-h*.4)} {n(h*.32)} {n(-h*.28)}C{n(h*.42)} {n(-h*.16)} {n(h*.3)} 0 0 0Z"
    i = f"M0 {n(-h*.05)}C{n(-h*.2)} {n(-h*.2)} {n(-h*.16)} {n(-h*.42)} {n(-h*.02)} {n(-h*.6)}C{n(h*.04)} {n(-h*.4)} {n(h*.2)} {n(-h*.3)} {n(h*.14)} {n(-h*.14)}C{n(h*.1)} {n(-h*.06)} {n(h*.04)} {n(-h*.05)} 0 {n(-h*.05)}Z"
    return at(x, y, stroke(o, 1.4, "dark") + fill(o, "accent_dim") + fill(i, "line_hi", 0.9), rot)


def horn(s=1.0):
    """A curved horn growing out of an upper left corner."""
    k = lambda v: n(v * s)
    body = f"M{k(3)} {k(34)}C{k(3)} {k(18)} {k(10)} {k(7)} {k(32)} {k(3)}C{k(18)} {k(10)} {k(13)} {k(18)} {k(12)} {k(34)}Z"
    return stroke(body, 1.6 * s, "dark") + fill(body, "line") + stroke(f"M{k(6)} {k(30)}C{k(7)} {k(19)} {k(12)} {k(10)} {k(26)} {k(5)}", 0.8 * s, "line_hi", 0.6)


def spikes(x0, x1, y, every=12, h=3.4):
    """Small spikes pointing up along an edge."""
    return "".join(f"M{n(x - 2.4)} {n(y)}L{n(x)} {n(y - h)}L{n(x + 2.4)} {n(y)}Z" for x in range(int(x0), int(x1) + 1, every))


def design():
    P = {}
    states = {"normal": {"line": ["line", 0.85]}, "hover": {"line": "line_hi", "fill": "surface3", "fill_hi": "surface3+"}, "pressed": {"line": "accent", "fill": "bg", "fill_hi": "bg"},
              "disabled": {"line": ["line", 0.3], "fill": "surface2", "fill_hi": "surface2", "line_hi": ["line", 0.1]}, "_on": {"line": "accent", "fill": "accent_dim--", "fill_hi": "accent_dim-"}}
    common(P, cut, 4, lambda d, w: stroke(d, 3, "dark") + stroke(d, w + 0.2, "line"), states, corner=fill("M4 14L4 4L14 4L8 6L6 8Z", "line"))
    P["input"]["states"]["focus"] = {"line": "accent"}
    # card: an iron frame with spikes, a horn in every corner
    f = cut(5, 5, 107, 107, 10)
    edge = fill(spikes(36, 76, 5), "line")
    P["card"] = part(shaded(f) + sides(edge, 112) + iron(f, 2) + stroke(cut(9.4, 9.4, 102.6, 102.6, 8), 0.6, "accent", 0.25)
                     + four(horn(), 112, 112), 112, 112, 40, (20, 18, 20, 18), line=5, edge=9)
    f2 = cut(2.4, 2.4, 49.6, 49.6, 6)
    P["card.light"] = part(fill(f2, "fill") + iron(f2, 1.2) + four(fill("M4 13L4 4L13 4L8 6L6 8Z", "line"), 52, 52), 52, 52, 16, (14, 12, 14, 12), line=2.4, edge=6)
    f3 = cut(1.4, 1.4, 26.6, 26.6, 4)
    P["inset"] = part(fill(f3, "bg-", 0.8) + stroke(f3, 1, "line", 0.5), 28, 28, 7)
    fr = cut(2, 2, 44, 44, 6)
    P["popup"] = part(fill(fr, "surface2") + iron(fr, 1.4) + stroke(cut(5.4, 5.4, 40.6, 40.6, 5), 0.6, "accent", 0.2), 46, 46, 14, (13, 11, 13, 11))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M38 0V40", 4.2, "dark") + stroke("M38 0V40", 2, "line") + stroke("M38.4 0V40", 0.6, "line_hi", 0.6), 40, 40, (4, 4, 8, 4))
    # title plate: a blade-shaped iron plate with a flame at each end
    body = "M30 3H130L146 16L130 29H30L14 16Z"
    ends = flame(10, 27, 18, -20)
    P["plate"] = part(both(ends, 160) + shaded(body) + iron(body, 1.8) + stroke("M32 6.6H128", 0.6, "accent", 0.35), 160, 32, (46, 0, 46, 0), (46, 4, 46, 4))
    pb = cut(1.8, 1.8, 66.2, 28.2, 6)
    P["primary"] = part(shaded(pb) + stroke(pb, 3.4, "dark") + stroke(pb, 1.5, "line_hi"), 68, 30, (10, 0, 10, 0), (16, 6, 16, 6),
                        states={"normal": {"fill": "accent", "fill_hi": "accent+", "line_hi": "accent+"}, "hover": {"fill": "accent+", "fill_hi": "accent+", "line_hi": "text"},
                                "pressed": {"fill": "accent_dim-", "fill_hi": "accent_dim", "line_hi": "accent"}, "disabled": {"fill": "surface2", "fill_hi": "surface2", "line_hi": ["line", 0.4]}})
    b = cut(4, 2, 58, 34, 5)
    P["nav"] = part(shaded(b) + stroke(b, 3, "dark") + stroke(b, 1.2, "line") + fill("M4 10L9 18L4 26Z", "accent"), 60, 36, (12, 0, 8, 0),
                    states={"normal": {"line": ["line", 0.0], "fill": ["fill", 0.0], "fill_hi": ["fill_hi", 0.0], "dark": ["dark", 0.0], "accent": ["accent", 0.0]}, "hover": {"line": ["line", 0.6], "fill": "surface3", "fill_hi": "surface3+", "accent": ["accent", 0.4]},
                            "pressed": {"fill": "accent_dim--", "fill_hi": "accent_dim-", "line": "accent"}})
    c = cut(1.5, 1.5, 38.5, 18.5, 5)
    P["chip"] = part(fill(c, "fill") + stroke(c, 1.1, "line"), 40, 20, (9, 0, 9, 0), (12, 2, 12, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.6]}, "hover": {"fill": "surface3", "line": "line"}, "pressed": {"fill": "accent_dim--", "line": "accent"}, "disabled": {"fill": "surface", "line": ["line", 0.2]}})
    P["tab"] = part(vgrad("g", "accent", "accent", 0.0, 0.22) + '<path d="M0 0H44V28H0Z" fill="url(#g)"/>' + stroke("M0 29H44", 3.6, "dark") + stroke("M0 29H44", 1.6, "accent") + fill(spikes(10, 34, 28, 12, 3), "accent"), 44, 32, (4, 0, 4, 0))
    bars(P, iron("M15 2L4 8L15 14", 1.4), fill_d="M12 2H48L55 8L48 14H12L5 8Z", start=8, tip=6)
    slider(P, stroke("M11 2.4L5 6L11 9.6", 2.6, "dark") + stroke("M11 2.4L5 6L11 9.6", 1.1, "line"),
           fill(diamond(10, 10, 9), "dark") + fill(diamond(10, 10, 7.4), "line") + fill(diamond(10, 10, 4), "accent") + fill(diamond(10, 9, 1.8, 2.4), "line_hi"))
    P["slider_fill"]["svg"] = P["slider_fill"]["svg"].replace("{line_hi}", "{accent+}")
    scrolls(P, cut, 2.5, cut)
    radios(P, diamond(9, 9, 7.6), diamond(9, 9, 4))
    P["sep_gem"] = icon(stroke("M2 9H16M32 9H46", 1, "line", 0.7) + fill(spikes(8, 14, 9, 6, 2.6) + spikes(34, 40, 9, 6, 2.6), "line") + flame(24, 15, 13), 48, 16)
    P["trail"] = trail(flame(5, 11, 10), 10)
    # frame around a view: iron rails with spikes, a horn in each corner
    s = 176
    rails = stroke(rect(3.4, 3.4, s - 3.4, s - 3.4), 5, "dark") + stroke(rect(3.4, 3.4, s - 3.4, s - 3.4), 2.4, "line") + stroke(rect(3.4, 3.4, s - 3.4, s - 3.4), 0.7, "line_hi", 0.6) \
        + stroke(rect(13.2, 13.2, s - 13.2, s - 13.2), 0.7, "accent", 0.3)
    edge = fill(spikes(46, 130, 11.2, 14, 4.4), "line")
    P["window"] = window(rails + sides(edge, s) + four(horn(1.3), s, s), s, 72, 24)
    P["window_mid"] = icon(fill("M16 2H64L56 12H24Z", "dark") + iron("M16 2H64L56 12H24Z", 1.2) + flame(40, 13, 12) + flame(32, 12, 8, -15) + flame(48, 12, 8, 15), 80, 14)
    crack = "M0 80L40 92L70 70L110 88L130 74L180 104M110 88L118 130L100 170M420 20L400 60L414 92L380 130M40 420L70 370L56 330L94 300M230 420L250 380L300 370L320 330M300 370L350 390"
    embers = "".join(fill(circle(x, y, r), "line_hi", 0.12) for x, y, r in ((60, 40, 1.4), (180, 120, 1), (300, 60, 1.6), (380, 200, 1.1), (120, 260, 1.3), (250, 330, 1), (360, 380, 1.5), (30, 380, 1.1)))
    P["backdrop"] = icon(stroke(crack, 4, "accent", 0.04) + stroke(crack, 1.2, "dark", 0.5) + stroke(crack, 0.6, "accent", 0.12) + embers, 420)
    return {
        "dmc_theme": 1, "id": "infernal", "name": {"en": "Infernal", "de": "Höllisch"}, "author": "Table Imp", "version": "1.0",
        "colors": {"bg": "#1a0f0e", "surface": "#1f1211", "surface2": "#1b100f", "surface3": "#301b18", "border": "#5e2f25", "text": "#f3e4d9", "muted": "#c29c8a", "faint": "#8c6b5d",
                   "accent": "#ff6a2b", "accent_dim": "#9e3417", "on_accent": "#1c0804", "danger": "#ff4747", "success": "#8fbf4f", "warning": "#ffb23e", "info": "#7aa6d8"},
        "inks": {"line": "#8f3d24", "line_hi": "#ffae5c", "dark": "#070303", "fill": "#1d1110", "fill_hi": "#2b1714", "title": "#ffd3a8"},
        "tv": {"paper": "#e9dccb", "paper_border": "#7a2e1a", "ink": "#24120c", "ink_accent": "#7a2410", "backdrop": "#0a0505"},
        "radius": 2,
        "heading": {"uppercase": False, "fonts": ["Luminari", "Palatino"], "weight": 400},
        "icons": {"stroke": 2, "cap": "square", "join": "miter", "glow": 0.35},
        "font": ("pirataone", "PirataOne-Regular.ttf"),
        "parts": P,
    }
