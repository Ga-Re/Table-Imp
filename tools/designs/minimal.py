"""Minimal: nothing but what is needed – soft grey surfaces, one thin line, round corners, no ornaments, no window frame.
Follows the accent colour of the settings."""
from .draw import *


def design():
    P = {}
    states = {"normal": {"line": ["line", 0.9]}, "hover": {"line": "line_hi", "fill": "surface3", "fill_hi": "surface3"}, "pressed": {"line": "accent", "fill": "surface2", "fill_hi": "surface2"},
              "disabled": {"line": ["line", 0.35], "fill": "surface2", "fill_hi": "surface2"}, "_on": {"line": "accent", "fill": "accent_dim--", "fill_hi": "accent_dim--"}}
    common(P, rounded, 5, lambda d, w: stroke(d, 1, "line"), states)
    P["input"] = part(fill(rounded(1, 1, 39, 29, 5), "bg-") + stroke(rounded(1, 1, 39, 29, 5), 1, "line"), 40, 30, 8,
                      states={"normal": {"line": ["line", 0.8]}, "focus": {"line": "accent"}, "read_only": {"line": ["line", 0.3], "bg-": "surface"}})
    f = rounded(1, 1, 63, 63, 8)
    P["card"] = part(fill(f, "fill") + stroke(f, 1, "line", 0.9), 64, 64, 12, (11, 10, 11, 10), line=1, edge=2)
    P["card.light"] = part(fill(f, "fill") + stroke(f, 1, "line", 0.7), 64, 64, 12, (9, 8, 9, 8), line=1, edge=2)
    f3 = rounded(1, 1, 23, 23, 5)
    P["inset"] = part(fill(f3, "bg-", 0.7) + stroke(f3, 1, "line", 0.5), 24, 24, 7)
    P["popup"] = part(fill(rounded(1, 1, 39, 39, 8), "surface2") + stroke(rounded(1, 1, 39, 39, 8), 1, "line"), 40, 40, 11, (12, 10, 12, 10))
    P["sidebar"] = part(fill(rect(0, 0, 40, 40), "surface") + stroke("M39.5 0V40", 1, "line", 0.8), 40, 40, (4, 4, 8, 4))
    body = rounded(1, 3, 59, 27, 12)
    P["plate"] = part(fill(body, "surface3") + stroke(body, 1, "line"), 60, 30, (14, 0, 14, 0), (16, 4, 16, 4))
    pb = rounded(1, 1, 59, 29, 6)
    P["primary"] = part(fill(pb, "fill") + stroke(pb, 1, "line"), 60, 30, (8, 0, 8, 0), (14, 6, 14, 6),
                        states={"normal": {"fill": "accent", "fill_hi": "accent", "line": "accent"}, "hover": {"fill": "accent+", "fill_hi": "accent+", "line": "accent+"},
                                "pressed": {"fill": "accent-", "fill_hi": "accent-", "line": "accent-"}, "disabled": {"fill": "surface3", "fill_hi": "surface3", "line": "surface3"}})
    b = rounded(4, 3, 58, 33, 7)
    P["nav"] = part(fill(b, "fill") + stroke(b, 1, "line"), 60, 36, (10, 0, 10, 0),
                    states={"normal": {"line": ["line", 0.0], "fill": ["fill", 0.0]}, "hover": {"line": ["line", 0.0], "fill": "surface3"}, "pressed": {"fill": "accent_dim--", "line": ["accent", 0.0]}})
    c = rounded(1, 1, 39, 19, 9)
    P["chip"] = part(fill(c, "fill") + stroke(c, 1, "line"), 40, 20, (10, 0, 10, 0), (12, 2, 12, 2),
                     states={"normal": {"fill": "surface", "line": ["line", 0.7]}, "hover": {"fill": "surface3", "line": "line"}, "pressed": {"fill": "accent_dim--", "line": "accent"}, "disabled": {"fill": "surface", "line": ["line", 0.3]}})
    P["tab"] = part(fill("M8 28H32C33 28 34 29 34 30V31H6V30C6 29 7 28 8 28Z", "accent"), 40, 32, (8, 0, 8, 0))
    P["progress"] = part(fill(rounded(1, 4, 59, 12, 4), "bg-") + stroke(rounded(1, 4, 59, 12, 4), 1, "line", 0.6), 60, 16, (6, 0, 6, 0), (4, 4, 4, 4))
    P["progress_fill"] = part(fill(rounded(0, 0, 30, 12, 4), "bar"), 30, 12, (5, 0, 5, 0), (4, 0, 4, 0), out=[-4, -5, -4, -5])
    P["slider"] = part(fill(rounded(6, 4.5, 54, 7.5, 1.5), "surface3"), 60, 12, (8, 0, 8, 0), (0, 2, 0, 2), out=[6, 3, 6, 3])
    P["slider_fill"] = part(fill("M0 4.5H20V7.5H0Z", "accent"), 20, 12, 0, (0, 2, 0, 2), out=[0, 3, 0, 3])
    P["knob"] = icon(fill(circle(10, 10, 7.5), "text") + stroke(circle(10, 10, 7.5), 1, "dark", 0.4), 20)
    scrolls(P, rounded, 4.4, rounded)
    radios(P, circle(9, 9, 7.4), circle(9, 9, 3.6))
    P["sep_gem"] = icon(fill(circle(8, 8, 1.4), "line_hi"), 16, 16)
    P["trail"] = part(stroke("M0 6H40", 1, "line", 0.6), 40, 12, (2, 0, 2, 0))
    return {
        "dmc_theme": 1, "id": "minimal", "name": {"en": "Minimal", "de": "Minimal"}, "author": "Table Imp", "version": "1.0",
        "colors": {"bg": "#18191c", "surface": "#1e1f23", "surface2": "#1b1c20", "surface3": "#2a2c31", "border": "#3a3c42", "text": "#ececee", "muted": "#a4a6ae", "faint": "#73757d",
                   "accent": "#7aa2f7", "accent_dim": "#3d5a99", "on_accent": "#0b1020", "danger": "#f2706b", "success": "#5cc58b", "warning": "#e8b25c", "info": "#6cb6f0"},
        "inks": {"line": "#3d4047", "line_hi": "#8a8e99", "dark": "#0f1012", "fill": "#1e1f23", "fill_hi": "#222327", "title": "#f2f2f4"},
        "tv": {"paper": "#f1f1f3", "paper_border": "#8a8e99", "ink": "#1b1c20", "ink_accent": "#2f4a86", "backdrop": "#0e0f11"},
        "radius": 6, "tint": True, "tight": True,
        "heading": {"uppercase": False, "fonts": ["Helvetica Neue", "Arial"], "weight": 600, "small": True},
        "icons": {"stroke": 1.5, "cap": "round", "join": "round"},
        "font": ("inter", "Inter[opsz,wght].ttf", "Inter.ttf"),
        "parts": P,
    }
