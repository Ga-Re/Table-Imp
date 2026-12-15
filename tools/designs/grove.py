"""Druid's grove: oak and moss – frames of wood bound with a vine, oak leaves and acorns, spirals carved into the corners."""
import math

from .draw import *


def wood(d, w=2.4):
    """A wooden rod: dark rim, wood, a light grain line."""
    return stroke(d, w + 2.4, "dark", 1, "round", "round") + stroke(d, w, "line", 1, "round", "round") + stroke(d, w * 0.28, "line_hi", 0.55, "round", "round")


def oak(x, y, length, rot, col="leaf"):
    """An oak leaf with three lobes on each side, growing from x, y."""
    L, W = length, length * 0.3
    top, bot = [], []
    for i in range(25):
        t = i / 24
        w = W * math.sin(math.pi * t) ** 0.8 * (0.62 + 0.38 * abs(math.sin(3.2 * math.pi * t)))
        top.append(f"{n(L * t)} {n(-w)}")
        bot.append(f"{n(L * t)} {n(w)}")
    body = "M" + "L".join(top) + "L" + "L".join(reversed(bot)) + "Z"
    return at(x, y, stroke(body, 1.5, "dark") + fill(body, col) + stroke(f"M0 0H{n(L * 0.86)}", 0.6, "dark", 0.55), rot)


def acorn(x, y, r, rot=0):
    nut = f"M{n(-r * 0.72)} 0C{n(-r * 0.72)} {n(r * 1.1)} {n(r * 0.72)} {n(r * 1.1)} {n(r * 0.72)} 0Z"
    cup = f"M{n(-r)} 0C{n(-r)} {n(-r * 0.75)} {n(r)} {n(-r * 0.75)} {n(r)} 0Z"
    return at(x, y, stroke(nut, 1.4, "dark") + fill(nut, "line_hi") + stroke(cup, 1.4, "dark") + fill(cup, "line") + stroke(f"M0 {n(-r * 0.55)}V{n(-r * 1.15)}", 1, "line"), rot)


def spiral(x, y, r, turns=2.2):
    p = []
    for i in range(int(turns * 24) + 1):
        a = i / 24 * 2 * math.pi
        q = r * i / (turns * 24)
        p.append(f"{n(x + math.cos(a) * q)} {n(y + math.sin(a) * q)}")
    return "M" + "L".join(p)


def knot(x, y, r):
    """A round wooden disc with a carved spiral."""
    return fill(circle(x, y, r + 1.4), "dark") + fill(circle(x, y, r), "line") + stroke(circle(x, y, r - 1.4), 0.7, "line_hi", 0.5) + stroke(spiral(x, y, r - 2), 1, "dark", 0.85)


def design():
    P = {}
    states = {"normal": {"line": ["line", 0.75]}, "hover": {"line": "line_hi", "fill": "surface3", "fill_hi": "surface3+"}, "pressed": {"line": "accent", "fill": "bg", "fill_hi": "bg"},
              "disabled": {"line": ["line", 0.3], "fill": "surface2", "fill_hi": "surface2"}, "_on": {"line": "accent", "fill": "accent_dim--", "fill_hi": "accent_dim-"}}
    common(P, rounded, 4, lambda d, w: stroke(d, 3.2, "dark") + stroke(d, w + 0.3, "line"), states, corner=stroke("M4.5 12C4.5 7.5 7.5 4.5 12 4.5", 1.1, "line", 0.75))
    # card: a wooden frame, a carved knot with oak leaves and an acorn in each corner
    f = rounded(5, 5, 107, 107, 9)
    cor = oak(14, 7, 17, -8) + oak(7, 14, 17, 98) + knot(8.4, 8.4, 6.2) + acorn(25, 12.5, 3.2, -40)
    P["card"] = part(shaded(f) + wood(f, 2.2) + stroke(rounded(9.6, 9.6, 102.4, 102.4, 7), 0.6, "line", 0.35) + four(cor, 112, 112), 112, 112, 42, (20, 18, 20, 18), line=5, edge=9)
    f2 = rounded(2.6, 2.6, 49.4, 49.4, 6)
    P["card.light"] = part(fill(f2, "fill") + wood(f2, 1.2) + four(oak(5, 5, 9, 45), 52, 52), 52, 52, 16, (14, 12, 14, 12), line=2.6, edge=6)
    f3 = rounded(1.4, 1.4, 26.6, 26.6, 4)
    P["inset"] = part(fill(f3, "bg-", 0.75) + stroke(f3, 1, "line", 0.4), 28, 28, 7)
    fr = rounded(2, 2, 44, 44, 6)
    P["popup"] = part(fill(fr, "surface2") + wood(fr, 1.4) + stroke(rounded(5.6, 5.6, 40.4, 40.4, 5), 0.6, "line", 0.3), 46, 46, 14, (13, 11, 13, 11))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M38 0V40", 4, "dark") + stroke("M38 0V40", 2, "line") + stroke("M38.4 0V40", 0.6, "line_hi", 0.5), 40, 40, (4, 4, 8, 4))
    # title plate: a wooden plank with oak leaves at both ends
    body = "M28 3H132C138 3 142 9 142 16C142 23 138 29 132 29H28C22 29 18 23 18 16C18 9 22 3 28 3Z"
    ends = oak(19, 16, 17, 200) + oak(19, 16, 17, 160) + acorn(12, 16, 3.6, 90)
    P["plate"] = part(both(ends, 160) + shaded(body) + wood(body, 1.8) + stroke("M30 7.2H130", 0.6, "line_hi", 0.35), 160, 32, (44, 0, 44, 0), (46, 4, 46, 4))
    pb = rounded(1.8, 1.8, 68.2, 28.2, 13)
    P["primary"] = part(shaded(pb) + stroke(pb, 3.4, "dark") + stroke(pb, 1.6, "line") + both(fill(circle(9, 15, 2), "on_accent", 0.35), 70), 70, 30, (16, 0, 16, 0), (18, 6, 18, 6),
                        states={"normal": {"fill": "accent_dim", "fill_hi": "accent", "line": "line_hi"}, "hover": {"fill": "accent", "fill_hi": "accent+", "line": "text"},
                                "pressed": {"fill": "accent_dim-", "fill_hi": "accent_dim", "line": "accent"}, "disabled": {"fill": "surface2", "fill_hi": "surface2", "line": ["line", 0.3]}})
    b = rounded(4, 2, 58, 34, 7)
    P["nav"] = part(shaded(b) + stroke(b, 3, "dark") + stroke(b, 1.2, "line") + oak(2, 18, 9, 0), 60, 36, (13, 0, 10, 0),
                    states={"normal": {"line": ["line", 0.0], "fill": ["fill", 0.0], "fill_hi": ["fill_hi", 0.0], "dark": ["dark", 0.0], "leaf": ["leaf", 0.0]}, "hover": {"line": ["line", 0.55], "fill": "surface3", "fill_hi": "surface3+"},
                            "pressed": {"fill": "accent_dim--", "fill_hi": "accent_dim-", "line": "accent"}})
    c = rounded(1.5, 1.5, 38.5, 18.5, 8.5)
    P["chip"] = part(fill(c, "fill") + stroke(c, 1.1, "line"), 40, 20, (10, 0, 10, 0), (12, 2, 12, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.45]}, "hover": {"fill": "surface3", "line": ["line", 0.8]}, "pressed": {"fill": "accent_dim--", "line": "accent"}, "disabled": {"fill": "surface", "line": ["line", 0.2]}})
    vine = "M0 28C8 25.4 14 25.4 22 28S36 30.6 44 28"
    P["tab"] = part(vgrad("g", "accent", "accent", 0.0, 0.16) + '<path d="M0 0H44V28H0Z" fill="url(#g)"/>' + stroke(vine, 3.4, "dark") + stroke(vine, 1.5, "accent") + oak(22, 28, 9, -20, "accent"), 44, 32, (4, 0, 4, 0))
    bars(P, wood("M15 2.6C9 3 6 5 3.6 8C6 11 9 13 15 13.4", 1.2), fill_d="M13 2H47C52 3 54 6 56 8C54 10 52 13 47 14H13C8 13 6 10 4 8C6 6 8 3 13 2Z", start=8, tip=6)
    slider(P, stroke("M11 2.4C8 3 6.4 4.6 5 6C6.4 7.4 8 9 11 9.6", 2.6, "dark") + stroke("M11 2.4C8 3 6.4 4.6 5 6C6.4 7.4 8 9 11 9.6", 1.1, "line"), knot(10, 10, 7.2))
    P["slider_fill"]["svg"] = P["slider_fill"]["svg"].replace("{line_hi}", "{accent}")
    scrolls(P, rounded, 4, rounded)
    radios(P, circle(9, 9, 7.2), circle(9, 9, 3.8))
    P["sep_gem"] = icon(oak(21, 8, 15, 180) + oak(27, 8, 15, 0) + stroke("M2 8C6 6 9 6 12 8M46 8C42 6 39 6 36 8", 1.1, "line") + acorn(24, 6.8, 3.6), 48, 16)
    P["trail"] = trail(acorn(5, 5.2, 3.2) + stroke("M9 6H11", 1, "line", 0.6), 11)
    # frame around a view: a wooden rail bound with a vine, oak leaves on it, a carved knot in each corner
    s = 192
    wave = "M28 9" + "".join(f"C{x + 6} {4.4 if i % 2 == 0 else 13.6} {x + 12} {4.4 if i % 2 == 0 else 13.6} {x + 18} 9" for i, x in enumerate(range(28, 154, 18)))
    edge = stroke(wave, 3, "dark") + stroke(wave, 1.3, "accent_dim") + "".join(oak(x, 9, 10, -30 if i % 2 == 0 else 210) for i, x in enumerate(range(46, 154, 36)))
    rail = stroke(rect(4.5, 4.5, s - 4.5, s - 4.5), 4.6, "dark") + stroke(rect(4.5, 4.5, s - 4.5, s - 4.5), 2.4, "line") + stroke(rect(4.5, 4.5, s - 4.5, s - 4.5), 0.7, "line_hi", 0.5) \
        + stroke(rect(16.6, 16.6, s - 16.6, s - 16.6), 0.7, "line", 0.4)
    cor = oak(18, 6, 20, -6) + oak(6, 18, 20, 96) + knot(9.6, 9.6, 8) + acorn(30, 14, 3.6, -45)
    P["window"] = window(rail + sides(edge, s) + four(cor, s, s), s, 72, 18)
    P["window_mid"] = icon(oak(38, 7, 16, 190) + oak(50, 7, 16, -10) + acorn(40, 8, 3.4, 20) + acorn(48, 8, 3.4, -20) + knot(44, 7.6, 5), 88, 16)
    leaves = "".join(f'<g opacity="0.06">{oak(x, y, l, r, "line_hi")}</g>' for x, y, r, l in ((40, 60, 30, 46), (210, 40, 110, 38), (330, 120, 200, 52), (120, 210, -35, 40), (260, 260, 60, 48), (60, 340, 10, 44), (350, 350, 150, 40)))
    rings = stroke(circle(300, 320, 70), 1, "line", 0.035) + stroke(circle(300, 320, 56), 1, "line", 0.03) + stroke(circle(300, 320, 40), 1, "line", 0.03)
    P["backdrop"] = icon(leaves + rings, 420)
    for k in P:
        P[k]["svg"] = P[k]["svg"].replace("{leaf}", "{accent_dim+}")
        for st in P[k].get("states", {}).values():
            if "leaf" in st:
                st["accent_dim+"] = st.pop("leaf")
    return {
        "dmc_theme": 1, "id": "grove", "name": {"en": "Druid's grove", "de": "Druidenhain"}, "author": "Table Imp", "version": "1.0",
        "colors": {"bg": "#161d17", "surface": "#19221b", "surface2": "#151c16", "surface3": "#243127", "border": "#4b5a40", "text": "#e7ecda", "muted": "#a9b59b", "faint": "#78866a",
                   "accent": "#a3cc6f", "accent_dim": "#577d35", "on_accent": "#0f1a08", "danger": "#d0583f", "success": "#7cbf5c", "warning": "#e0b04a", "info": "#6fa7b5"},
        "inks": {"line": "#8b6a42", "line_hi": "#d6b47c", "dark": "#090b08", "fill": "#18211a", "fill_hi": "#222d24", "title": "#dcebb8"},
        "tv": {"paper": "#e6e2cf", "paper_border": "#6f7f4a", "ink": "#1f2618", "ink_accent": "#4d5f2c", "backdrop": "#0a0e09"},
        "radius": 4,
        "heading": {"uppercase": False, "fonts": ["Optima", "Palatino"], "weight": 700},
        "icons": {"stroke": 1.8, "cap": "round", "join": "round"},
        "font": ("almendra", "Almendra-Bold.ttf"),
        "parts": P,
    }
