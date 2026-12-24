"""Helpers for the drawings of the designs. All sizes are logical px; {name} in an SVG is a colour (see assets/designs/README.md).

Rule for every part: it stays inside its own size (no "out"). Neighbours stand close, and scroll areas cut off what hangs over.
"""
import math


def n(v):
    return f"{v:.2f}".rstrip("0").rstrip(".")


def stroke(d, w, col, op=1.0, join="miter", cap="butt"):
    o = f' stroke-opacity="{op}"' if op < 1 else ""
    return f'<path d="{d}" fill="none" stroke="{{{col}}}" stroke-width="{n(w)}" stroke-linejoin="{join}" stroke-linecap="{cap}"{o}/>'


def fill(d, col, op=1.0):
    o = f' fill-opacity="{op}"' if op < 1 else ""
    return f'<path d="{d}" fill="{{{col}}}"{o}/>'


def ring(outer, inner, col, op=1.0):
    return f'<path d="{outer}{inner}" fill="{{{col}}}" fill-rule="evenodd" fill-opacity="{op}"/>'


def vgrad(gid, a, b, oa=1.0, ob=1.0):
    return (f'<defs><linearGradient id="{gid}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{{{a}}}" stop-opacity="{oa}"/>'
            f'<stop offset="1" stop-color="{{{b}}}" stop-opacity="{ob}"/></linearGradient></defs>')


def shaded(d, a="fill_hi", b="fill", gid="g"):
    """Filled with a gradient from top to bottom."""
    return vgrad(gid, a, b) + f'<path d="{d}" fill="url(#{gid})"/>'


def at(x, y, body, rot=0.0, sx=1, sy=1):
    r = f" rotate({n(rot)})" if rot else ""
    sc = f" scale({sx} {sy})" if sx != 1 or sy != 1 else ""
    return f'<g transform="translate({n(x)} {n(y)}){r}{sc}">{body}</g>'


def four(body, w, h):
    """The same drawing in all four corners."""
    return body + at(w, 0, body, 0, -1, 1) + at(0, h, body, 0, 1, -1) + at(w, h, body, 0, -1, -1)


def both(body, w):
    return body + at(w, 0, body, 0, -1, 1)


def sides(body, s):
    """A drawing for the upper edge on all four edges of a square of side s."""
    return body + at(s, 0, body, 90) + at(s, s, body, 180) + at(0, s, body, 270)


# ---- outlines: f(x0, y0, x1, y1, c) with c = size of the corner

def rect(x0, y0, x1, y1, c=0):
    return f"M{n(x0)} {n(y0)}H{n(x1)}V{n(y1)}H{n(x0)}Z"


def cut(x0, y0, x1, y1, c):
    """Cut corners."""
    return f"M{n(x0+c)} {n(y0)}H{n(x1-c)}L{n(x1)} {n(y0+c)}V{n(y1-c)}L{n(x1-c)} {n(y1)}H{n(x0+c)}L{n(x0)} {n(y1-c)}V{n(y0+c)}Z"


def _arcs(x0, y0, x1, y1, c, sweep):
    a = f"A{n(c)} {n(c)} 0 0 {sweep} "
    return (f"M{n(x0+c)} {n(y0)}H{n(x1-c)}{a}{n(x1)} {n(y0+c)}V{n(y1-c)}{a}{n(x1-c)} {n(y1)}H{n(x0+c)}{a}{n(x0)} {n(y1-c)}V{n(y0+c)}{a}{n(x0+c)} {n(y0)}Z")


def rounded(x0, y0, x1, y1, c):
    return _arcs(x0, y0, x1, y1, c, 1)


def scoop(x0, y0, x1, y1, c):
    """Corners curved inwards."""
    return _arcs(x0, y0, x1, y1, c, 0)


def step(x0, y0, x1, y1, c):
    """Square notches in the corners."""
    return (f"M{n(x0+c)} {n(y0)}H{n(x1-c)}V{n(y0+c)}H{n(x1)}V{n(y1-c)}H{n(x1-c)}V{n(y1)}H{n(x0+c)}V{n(y1-c)}H{n(x0)}V{n(y0+c)}H{n(x0+c)}Z")


# ---- small shapes

def circle(x, y, r):
    return f"M{n(x-r)} {n(y)}A{n(r)} {n(r)} 0 1 1 {n(x+r)} {n(y)}A{n(r)} {n(r)} 0 1 1 {n(x-r)} {n(y)}Z"


def star(x, y, r, inner=0.28, points=4, rot=0.0):
    p = []
    for i in range(points * 2):
        a = math.radians(rot - 90 + i * 180 / points)
        q = r if i % 2 == 0 else r * inner
        p.append(f"{n(x + math.cos(a) * q)} {n(y + math.sin(a) * q)}")
    return "M" + "L".join(p) + "Z"


def poly(x, y, r, count, rot=0.0):
    p = [f"{n(x + math.cos(math.radians(rot - 90 + i * 360 / count)) * r)} {n(y + math.sin(math.radians(rot - 90 + i * 360 / count)) * r)}" for i in range(count)]
    return "M" + "L".join(p) + "Z"


def diamond(x, y, rx, ry=None):
    ry = rx if ry is None else ry
    return f"M{n(x)} {n(y-ry)}L{n(x+rx)} {n(y)}L{n(x)} {n(y+ry)}L{n(x-rx)} {n(y)}Z"


def gear(x, y, r, teeth=8, depth=0.22, hole=0.0):
    """Outline of a cog wheel; with a hole use fill-rule evenodd (gear_fill)."""
    p = []
    step_a = 360 / teeth
    for i in range(teeth):
        b = i * step_a
        for da, q in ((-0.30, 1 - depth), (-0.19, 1), (0.19, 1), (0.30, 1 - depth)):
            a = math.radians(b + da * step_a)
            p.append(f"{n(x + math.cos(a) * r * q)} {n(y + math.sin(a) * r * q)}")
    return "M" + "L".join(p) + "Z" + (circle(x, y, r * hole) if hole else "")


def leaf(x, y, length, rot, col="line", width=0.42, rib="dark"):
    """A leaf that starts at x, y."""
    L, w = length, length * width
    body = f"M0 0C{n(L*.25)} {n(-w)} {n(L*.65)} {n(-w)} {n(L)} 0C{n(L*.65)} {n(w*.7)} {n(L*.25)} {n(w*.7)} 0 0Z"
    return at(x, y, stroke(body, 1.6, "dark") + fill(body, col) + stroke(f"M{n(L*.12)} 0H{n(L*.8)}", 0.6, rib, 0.6), rot)


def wire(d, w=1.5, col="line", cap="butt"):
    """A light line with a dark rim on both sides; drawn one after the other such wires look woven."""
    return stroke(d, w + 2.2, "dark", 1, "miter", cap) + stroke(d, w, col, 1, "miter", cap)


def metal(d, w=3.0):
    """A rod with a highlight."""
    return stroke(d, w + 2.4, "dark") + stroke(d, w, "line") + stroke(d, w * 0.36, "line_hi")


def part(svg, w, h, sl, pad=None, **kw):
    if isinstance(sl, (int, float)):
        sl = (sl,) * 4
    p = {"svg": svg, "size": [w, h], "slice": list(sl)}
    if pad is not None:
        p["pad"] = list(pad)
    p.update(kw)
    return p


def icon(svg, w, h=None):
    return {"svg": svg, "size": [w, h or w]}


# ====================================================================== parts every design has, in its own outline

def common(P, shape, c, line, states, lw=1.2, width=40, height=30, corner=""):
    """Buttons, inputs, tiles, badges, marks. shape = outline function, c = its corner on a button, line(d, w) = strokes."""
    W, H = width, height
    b = shape(1.6, 1.6, W - 1.6, H - 1.6, c)
    sl = max(7, c + 4)
    P["button"] = part(shaded(b) + line(b, lw), W, H, sl, states=states)
    P["tool"] = dict(P["button"], states={"pressed": states["_on"]})
    P["danger"] = dict(P["button"], states={
        "normal": {"fill": "danger--", "fill_hi": "danger-", "line": ["danger", 0.9], "line_hi": "danger+"}, "hover": {"fill": "danger-", "fill_hi": "danger-", "line": "danger+", "line_hi": "danger+"},
        "pressed": {"fill": "danger--", "fill_hi": "danger--", "line": "danger", "line_hi": "danger"}, "disabled": {"fill": "surface2", "fill_hi": "surface2", "line": ["danger", 0.3], "line_hi": ["danger", 0.3]}})
    P["input"] = part(fill(b, "bg-") + stroke(b, 3, "dark", 0.6) + stroke(b, 1.1, "line"), W, H, sl,
                      states={"normal": {"line": ["line", 0.55]}, "focus": {"line": "accent"}, "read_only": {"line": ["line", 0.25], "bg-": "surface"}})
    t = shape(1.6, 1.6, 42.4, 42.4, c + 1)
    P["tile"] = part(shaded(t) + stroke(t, 3, "dark", 0.8) + stroke(t, 1.1, "line") + four(corner, 44, 44), 44, 44, 15)
    P["cell"] = part(shaded(t) + stroke(t, 3, "dark", 0.8) + stroke(t, 1.1, "line"), 44, 44, 12)
    P["outline"] = part(stroke(t, 3, "dark", 0.8) + stroke(t, 1.1, "line") + four(corner, 44, 44), 44, 44, 15)
    g = shape(0.8, 0.8, 23.2, 17.2, min(c, 4))
    P["badge"] = part(fill(g, "fill") + stroke(g, 1, "line"), 24, 18, 6)
    P["button"]["states"] = {k: v for k, v in states.items() if not k.startswith("_")}
    # marks
    box = shape(1.8, 1.8, 16.2, 16.2, min(c, 3.5))
    P["check_off"] = icon(fill(box, "bg-") + stroke(box, 3, "dark", 0.5) + stroke(box, 1.4, "muted"), 18)
    P["check_on"] = icon(fill(box, "accent") + stroke(box, 1.4, "line_hi") + stroke("M5 9.2L8 12.2L13.4 6", 2.2, "on_accent", 1, "miter", "square"), 18)
    P["check_mixed"] = icon(fill(box, "accent") + stroke(box, 1.4, "line_hi") + stroke("M5.5 9H12.5", 2.2, "on_accent"), 18)
    P["arrow"] = icon(stroke("M2 1V15", 1.1, "line", 0.6) + fill("M8 5.5H18L13 11.5Z", "line"), 20, 16)
    P["slider_fill"] = part(vgrad("g", "line_hi", "accent_dim") + '<path d="M0 3H20V9H0Z" fill="url(#g)"/>', 20, 12, 0, (0, 2, 0, 2), out=[0, 3, 0, 3])
    P["sep"] = part(stroke("M0 4H60", 2.8, "dark", 0.7) + stroke("M0 4H60", 1, "line", 0.5), 60, 8, 0, (0, 4, 0, 4))


def radios(P, shape_d, dot_d):
    P["radio_off"] = icon(fill(shape_d, "bg-") + stroke(shape_d, 1.4, "muted"), 18)
    P["radio_on"] = icon(fill(shape_d, "bg-") + stroke(shape_d, 1.4, "line_hi") + fill(dot_d, "accent"), 18)


def bars(P, end, inset=14, fill_d=None, line_w=1.3, start=9, tip=5):
    """Progress bar and slider: end = drawing of the left end for a bar 16 px high."""
    i = inset
    P["progress"] = part(fill(fill_d or f"M{i} 2H{60-i}L{60-i+7} 8L{60-i} 14H{i}L{i-7} 8Z", "bg-") + stroke(f"M{i} 2H{60-i}M{i} 14H{60-i}", line_w + 2.1, "dark") + stroke(f"M{i} 2H{60-i}M{i} 14H{60-i}", line_w, "line") + both(end, 60),
                         60, 16, (i + 1, 0, i + 1, 0), (9, 2, 9, 2))
    # the filling lies inside the frame: it begins start px behind the end, pointed by tip px
    t = tip or 1
    P["progress_fill"] = part(shaded(f"M0 6L{t} 0H{30-t}L30 6L{30-t} 12H{t}Z" if tip else "M0 0H30V12H0Z", "bar_hi", "bar"), 30, 12, (t, 0, t, 0), (start, 0, start, 0), out=[-start, -3, -start, -3])


def slider(P, end, knob):
    P["slider"] = part(fill("M11 3H49V9H11Z", "bg-") + stroke("M11 2.4H49M11 9.6H49", 2.6, "dark") + stroke("M11 2.4H49M11 9.6H49", 1, "line") + both(end, 60), 60, 12, (13, 0, 13, 0), (0, 2, 0, 2), out=[6, 3, 6, 3])
    P["knob"] = icon(knob, 20)


def scrolls(P, shape, c, grab, deco="", col=None):
    sv = shape(1.6, 1.6, 10.4, 58.4, c)
    P["scroll_v"] = part(fill(sv, "bg-", 0.8) + stroke(sv, 1, "line", 0.5), 12, 60, (0, 8, 0, 8), (5, 6, 5, 6))
    sh = shape(1.6, 1.6, 58.4, 10.4, c)
    P["scroll_h"] = part(fill(sh, "bg-", 0.8) + stroke(sh, 1, "line", 0.5), 60, 12, (8, 0, 8, 0), (6, 5, 6, 5))
    gs = {"normal": {"line": ["line", 0.8]}, "hover": {"line": "line_hi"}, "pressed": {"line": "accent"}}
    P["grabber"] = part(fill(grab(3, 1, 9, 19, 2), "line"), 12, 20, (0, 5, 0, 5), (5, 5, 5, 5), states=gs)
    P["grabber_h"] = part(fill(grab(1, 3, 19, 9, 2), "line"), 20, 12, (5, 0, 5, 0), (5, 5, 5, 5), states=gs)


def window(svg, size, corner, gutter):
    """Frame around a view. gutter = its width: nothing of it may reach further inwards."""
    return part(svg, size, size, corner, (gutter,) * 4)


def trail(gem, gem_w, h=12):
    return part(gem + stroke(f"M{gem_w} {n(h/2)}H{gem_w+40}", 1, "line", 0.45), gem_w + 40, h, (gem_w, 0, 2, 0))
