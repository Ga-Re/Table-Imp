"""Crypt: cold stone and old bone – frames of stone blocks, cobwebs in the corners, small skulls, a ghostly green glow."""
import math

from .draw import *


def stone(d, w=3.0):
    return stroke(d, w + 2.4, "dark") + stroke(d, w, "line") + stroke(d, w * 0.25, "line_hi", 0.3)


def web(s=1.0):
    """A cobweb for an upper left corner."""
    k = lambda v: v * s
    d = ""
    for a in (8, 30, 52, 74):
        q = math.radians(a)
        d += f"M{n(k(3))} {n(k(3))}L{n(k(3) + math.cos(q) * k(30))} {n(k(3) + math.sin(q) * k(30))}"
    for r in (9, 17, 25):
        pts = [(k(3) + math.cos(math.radians(a)) * k(r), k(3) + math.sin(math.radians(a)) * k(r)) for a in (8, 30, 52, 74)]
        d += f"M{n(pts[0][0])} {n(pts[0][1])}" + "".join(f"Q{n((pts[i][0] + pts[i + 1][0]) / 2 - k(1.4))} {n((pts[i][1] + pts[i + 1][1]) / 2 - k(1.4))} {n(pts[i + 1][0])} {n(pts[i + 1][1])}" for i in range(3))
    return stroke(d, 0.7 * s, "line_hi", 0.55)


def skull(x, y, r):
    head = f"M{n(x - r)} {n(y)}C{n(x - r)} {n(y - r * 1.3)} {n(x + r)} {n(y - r * 1.3)} {n(x + r)} {n(y)}C{n(x + r)} {n(y + r * .5)} {n(x + r * .55)} {n(y + r * .6)} {n(x + r * .55)} {n(y + r)}H{n(x - r * .55)}C{n(x - r * .55)} {n(y + r * .6)} {n(x - r)} {n(y + r * .5)} {n(x - r)} {n(y)}Z"
    return (stroke(head, 1.4, "dark") + fill(head, "line_hi") + fill(circle(x - r * .4, y, r * .28), "dark") + fill(circle(x + r * .4, y, r * .28), "dark")
            + fill(f"M{n(x)} {n(y + r * .22)}L{n(x + r * .14)} {n(y + r * .5)}H{n(x - r * .14)}Z", "dark") + stroke(f"M{n(x - r * .3)} {n(y + r * .7)}V{n(y + r)}M{n(x)} {n(y + r * .7)}V{n(y + r)}M{n(x + r * .3)} {n(y + r * .7)}V{n(y + r)}", 0.6, "dark"))


def blocks(x0, x1, y0, y1, step=24):
    """Joints of stone blocks along a band."""
    return "".join(f"M{x} {n(y0)}V{n(y1)}" for x in range(int(x0), int(x1), step))


def design():
    P = {}
    states = {"normal": {"line": ["line", 0.8]}, "hover": {"line": "line_hi", "fill": "surface3", "fill_hi": "surface3+"}, "pressed": {"line": "accent", "fill": "bg", "fill_hi": "bg"},
              "disabled": {"line": ["line", 0.3], "fill": "surface2", "fill_hi": "surface2"}, "_on": {"line": "accent", "fill": "accent_dim--", "fill_hi": "accent_dim-"}}
    common(P, step, 3, lambda d, w: stroke(d, 3, "dark") + stroke(d, w + 0.2, "line"), states, corner=stroke("M4 11V4H11", 1, "line_hi", 0.6))
    # card: a stone frame with block joints, a cobweb and a small skull in the corners
    f = step(5, 5, 107, 107, 7)
    joints = stroke(blocks(36, 80, 2.6, 7.4), 1, "dark", 0.8)
    cor = web() + skull(9.6, 10.6, 5)
    P["card"] = part(shaded(f) + stone(f, 3) + sides(joints, 112) + stroke(step(10, 10, 102, 102, 5), 0.6, "accent", 0.18) + four(cor, 112, 112), 112, 112, 40, (21, 19, 21, 19), line=5, edge=10)
    f2 = step(2.6, 2.6, 49.4, 49.4, 5)
    P["card.light"] = part(fill(f2, "fill") + stone(f2, 1.4) + four(web(0.4), 52, 52), 52, 52, 16, (14, 12, 14, 12), line=2.6, edge=6)
    f3 = step(1.4, 1.4, 26.6, 26.6, 3)
    P["inset"] = part(fill(f3, "bg-", 0.8) + stroke(f3, 1, "line", 0.45), 28, 28, 7)
    fr = step(2, 2, 44, 44, 5)
    P["popup"] = part(fill(fr, "surface2") + stone(fr, 1.6) + stroke(step(5.6, 5.6, 40.4, 40.4, 4), 0.6, "line", 0.3), 46, 46, 14, (13, 11, 13, 11))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M37.4 0V40", 5.4, "dark") + stroke("M37.4 0V40", 3, "line") + stroke("M36 10H39M36 30H39", 1, "dark", 0.8), 40, 40, (4, 4, 8, 4))
    # title plate: a stone slab with a skull at each end
    body = "M26 3H134L140 9V23L134 29H26L20 23V9Z"
    P["plate"] = part(both(skull(10, 16, 6.4), 160) + shaded(body) + stone(body, 1.8) + stroke("M28 6.6H132", 0.6, "line_hi", 0.25), 160, 32, (44, 0, 44, 0), (46, 4, 46, 4))
    pb = step(1.8, 1.8, 66.2, 28.2, 4)
    P["primary"] = part(shaded(pb) + stroke(pb, 3.4, "dark") + stroke(pb, 1.5, "line_hi"), 68, 30, (10, 0, 10, 0), (16, 6, 16, 6),
                        states={"normal": {"fill": "accent_dim", "fill_hi": "accent", "line_hi": "accent+"}, "hover": {"fill": "accent", "fill_hi": "accent+", "line_hi": "text"},
                                "pressed": {"fill": "accent_dim-", "fill_hi": "accent_dim", "line_hi": "accent"}, "disabled": {"fill": "surface2", "fill_hi": "surface2", "line_hi": ["line", 0.4]}})
    b = step(4, 2, 58, 34, 4)
    P["nav"] = part(shaded(b) + stroke(b, 3, "dark") + stroke(b, 1.2, "line") + fill(circle(4.6, 18, 2.4), "accent"), 60, 36, (12, 0, 9, 0),
                    states={"normal": {"line": ["line", 0.0], "fill": ["fill", 0.0], "fill_hi": ["fill_hi", 0.0], "dark": ["dark", 0.0], "accent": ["accent", 0.0]}, "hover": {"line": ["line", 0.6], "fill": "surface3", "fill_hi": "surface3+", "accent": ["accent", 0.4]},
                            "pressed": {"fill": "accent_dim--", "fill_hi": "accent_dim-", "line": "accent"}})
    c = step(1.5, 1.5, 38.5, 18.5, 3)
    P["chip"] = part(fill(c, "fill") + stroke(c, 1.1, "line"), 40, 20, (8, 0, 8, 0), (12, 2, 12, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.55]}, "hover": {"fill": "surface3", "line": "line"}, "pressed": {"fill": "accent_dim--", "line": "accent"}, "disabled": {"fill": "surface", "line": ["line", 0.2]}})
    P["tab"] = part(vgrad("g", "accent", "accent", 0.0, 0.16) + '<path d="M0 0H44V28H0Z" fill="url(#g)"/>' + stroke("M0 29H44", 3.6, "dark") + stroke("M0 29H44", 1.6, "accent"), 44, 32, (4, 0, 4, 0))
    bars(P, stone("M15 2H6V14H15", 1.3), fill_d="M12 2H48V14H12Z", start=8, tip=0)
    slider(P, stroke("M11 2.4H5V9.6H11", 2.6, "dark") + stroke("M11 2.4H5V9.6H11", 1.1, "line"), fill(step(1.4, 1.4, 18.6, 18.6, 3), "dark") + fill(step(3, 3, 17, 17, 2.4), "line") + skull(10, 10.4, 4.4))
    P["slider_fill"]["svg"] = P["slider_fill"]["svg"].replace("{line_hi}", "{accent}")
    scrolls(P, step, 2, step)
    radios(P, step(1.8, 1.8, 16.2, 16.2, 3), rect(5.6, 5.6, 12.4, 12.4))
    bone = "M2 6.6C2 4.6 5 4.6 5.4 6.4H14.6C15 4.6 18 4.6 18 6.6C18 8.6 15 8.6 14.6 7.4H5.4C5 8.6 2 8.6 2 6.6Z"
    P["sep_gem"] = icon(at(0, 1.4, stroke(bone, 1.2, "dark") + fill(bone, "line_hi")) + at(28, 1.4, stroke(bone, 1.2, "dark") + fill(bone, "line_hi")) + skull(24, 7.6, 5.4), 48, 16)
    P["trail"] = trail(skull(5, 5.6, 3.6), 10)
    # frame around a view: a wall of stone blocks, a cobweb and a skull in each corner
    s = 192
    wall = stroke(rect(5, 5, s - 5, s - 5), 9, "dark") + stroke(rect(5, 5, s - 5, s - 5), 6.6, "line") + stroke(rect(5, 5, s - 5, s - 5), 1, "line_hi", 0.2) \
        + stroke(rect(13.6, 13.6, s - 13.6, s - 13.6), 0.6, "accent", 0.2)
    edge = stroke(blocks(40, 160, 1.6, 8.4, 20), 1.2, "dark", 0.9)
    P["window"] = window(wall + sides(edge, s) + four(web(0.75) + skull(10, 11, 6), s, s), s, 72, 20)
    P["window_mid"] = icon(fill("M16 1H64V13H16Z", "dark") + stone("M18 2.6H62V11.4H18Z", 1.4) + skull(40, 7.6, 5.2), 80, 15)
    crack = "M0 60L30 70L52 56L90 74L110 62M90 74L96 110L80 140M420 0L404 30L416 58L388 84M30 420L54 380L44 350L76 324M240 420L254 392L290 382L306 350"
    bricks = "".join(f"M0 {y}H420" for y in range(70, 420, 70)) + "".join(f"M{x + (35 if (y // 70) % 2 else 0)} {y}V{y + 70}" for y in range(0, 420, 70) for x in range(0, 420, 70))
    P["backdrop"] = icon(stroke(bricks, 1, "dark", 0.25) + stroke(crack, 1.2, "dark", 0.45) + stroke(crack, 0.6, "accent", 0.06), 420)
    return {
        "dmc_theme": 1, "id": "crypt", "name": {"en": "Crypt", "de": "Gruft"}, "author": "Table Imp", "version": "1.0",
        "colors": {"bg": "#16171a", "surface": "#1a1b1f", "surface2": "#17181b", "surface3": "#27292e", "border": "#4a4c50", "text": "#e5e3dd", "muted": "#aaa79d", "faint": "#7b7870",
                   "accent": "#9fd08a", "accent_dim": "#4f7444", "on_accent": "#0d170a", "danger": "#d4524b", "success": "#86b86a", "warning": "#d8b25a", "info": "#7fa6c8"},
        "inks": {"line": "#7e7b72", "line_hi": "#d9d4c2", "dark": "#060607", "fill": "#191a1d", "fill_hi": "#232428", "title": "#e6e0cc"},
        "tv": {"paper": "#e2ded3", "paper_border": "#6f6c64", "ink": "#1c1c1e", "ink_accent": "#3d5a33", "backdrop": "#08080a"},
        "radius": 1,
        "heading": {"uppercase": False, "fonts": ["Palatino", "Georgia"], "weight": 400},
        "icons": {"stroke": 1.8, "cap": "butt", "join": "bevel"},
        "font": ("metamorphous", "Metamorphous-Regular.ttf"),
        "parts": P,
    }
