extends Control
## A panel on its way (EdWorkspace): finds the place under the pointer and shows it. Every place says in words what
## happens there: on the card at the pointer, and in the five fields of a panel.
##
## find(p) returns
##   {target, zone, index}      a group: as a tab ("center"), or beside it ("left", "right", "top", "bottom")
##   {rail …}                   the same, between two icons of a folded side, which stays folded
##   {column, inner}            a column of its own at that edge of the workspace, inner: next to the canvas
##   {edge, index}              a strip at that edge
##   {home}                     a place of its own over the canvas
##   {window}                   a floating window at `rect`
##   {stay} / {no}              nothing changes / not possible
## each with rect (where it will be) and text.

const DOCK := ["left", "right", "top", "bottom"]
const OUTER := 18.0                     # at the edge of the workspace
const INNER := Vector2(56, 40)          # at the edge of the canvas
const SNAP := 10.0
const GAP := 6.0
const HEAD := 36.0

var ws: Control                         # EdWorkspace
var guides: Array = []                  # lines a window has snapped to: [from, to]
var waiting := {}                       # {rect, part}: something is held over this tab, it opens in a moment
var pointer := Vector2.ZERO


func _init(workspace: Control) -> void:
	ws = workspace
	mouse_filter = MOUSE_FILTER_IGNORE


func names(keys: Array) -> String:
	var first := str(ws._panels[keys[0]].title)
	return first if keys.size() == 1 else tr("%s and %d more") % [first, keys.size() - 1]


## Does the whole window move? By its header, or by its only tab.
func moves_window() -> bool:
	var root: String = ws._drag.get("root", "")
	if not ws.layout.windows.has(root):
		return false
	if ws._drag.get("window", false):
		return true
	var node: Dictionary = ws.layout.roots[root]
	return node.has("tabs") and _all_in(node.tabs, ws._drag.keys)


static func _all_in(tabs: Array, keys: Array) -> bool:
	return tabs.all(func(key: String) -> bool: return keys.has(key))


## The fields of a panel: above and below over the full width, left and right between them, the rest is the middle.
static func zones(r: Rect2) -> Dictionary:
	var y := minf(clampf(r.size.y * 0.2, UI.s(20), UI.s(76)), r.size.y / 3.0)
	var x := minf(clampf(r.size.x * 0.22, UI.s(14), UI.s(110)), r.size.x / 3.0)
	var mid := r.grow_individual(0, -y, 0, -y)
	return {"top": Rect2(r.position, Vector2(r.size.x, y)), "bottom": Rect2(Vector2(r.position.x, r.end.y - y), Vector2(r.size.x, y)),
		"left": Rect2(mid.position, Vector2(x, mid.size.y)), "right": Rect2(Vector2(mid.end.x - x, mid.position.y), Vector2(x, mid.size.y)),
		"center": mid.grow_individual(-x, 0, -x, 0)}

# ================================================================ the place

func find(p: Vector2) -> Dictionary:
	pointer = p
	guides.clear()
	if not Rect2(Vector2.ZERO, ws.size).has_point(p):
		return {"no": true, "text": tr("Not possible here")}
	var out := _on_rail(p)
	if out.is_empty():
		out = _at_border(p)
	if out.is_empty():
		out = _on_strip(p)
	if out.is_empty():
		out = _on_panel(p)
	if out.is_empty():
		out = _over_canvas(p)
	return out


func _stay() -> Dictionary:
	return {"stay": true, "text": tr("Stays here")}


## Between two icons of a folded side.
func _on_rail(p: Vector2) -> Dictionary:
	for edge: String in ws._rails:
		var rail: Rect2 = ws._rails[edge].get_rect()
		if not ws._rails[edge].visible or not rail.grow(UI.s(8)).has_point(p):
			continue
		if ws._drag.root == edge and _all_in(_tabs_of(edge), ws._drag.keys):
			return _stay()
		var axis := 1 if edge in ["left", "right"] else 0
		var before := ""
		var after := ""
		var mark := 0.0
		for key: String in _tabs_of(edge):
			if ws._gone(key) or ws._drag.keys.has(key):
				continue
			var r: Rect2 = ws._local_rect(ws._rail_buttons[key])
			if p[axis] < r.get_center()[axis]:
				after = key
				if before.is_empty():
					mark = r.position[axis] - UI.s(1)
				break
			before = key
			mark = r.end[axis] + UI.s(1)
		if before.is_empty() and after.is_empty():
			return _stay()
		var line := rail
		line.position[axis] = mark - UI.s(1.5)
		line.size[axis] = UI.s(3)
		var near := before if not before.is_empty() else after
		var tabs: Array = ws.layout.leaf_for(near).tabs
		var text := tr("Between “%s” and “%s”") % [_title(before), _title(after)]
		if before.is_empty():
			text = tr("Before “%s”") % _title(after)
		elif after.is_empty():
			text = tr("After “%s”") % _title(before)
		return {"target": near, "zone": "center", "rail": edge, "index": tabs.find(near) + (0 if before.is_empty() else 1),
			"rect": line, "text": text}
	return {}


func _tabs_of(root: String) -> Array:
	var out := []
	for leaf: Dictionary in ws.layout.leaves(ws.layout.roots.get(root, {})):
		out.append_array(leaf.tabs)
	return out


func _title(key: String) -> String:
	return "" if key.is_empty() else str(ws._panels[key].title)


func _lone() -> String:
	return ws._drag.keys[0] if ws._drag.keys.size() == 1 else ""


## At the outer edge of the workspace: always a way onto that side, also when it is empty.
func _at_border(p: Vector2) -> Dictionary:
	var at_header: bool = ws._hosts.values().any(func(host: Control) -> bool:
		return host.visible and host.get_rect().has_point(p) and p.y - host.position.y < UI.s(HEAD))
	for edge: String in DOCK:
		var axis := 0 if edge in ["left", "right"] else 1
		var dist: float = p[axis] if edge in ["left", "top"] else ws.size[axis] - p[axis]
		if ws._rails.has(edge) or dist >= UI.s(5 if at_header else OUTER):
			continue
		if not _lone().is_empty() and ws.layout.can_strip(_lone(), edge):
			var r := _side_rect(edge, Rect2(Vector2.ZERO, ws.size), UI.s(44))
			return {"edge": edge, "index": 0, "rect": r, "text": tr("As a bar at this edge")}
		return _column(edge, false)
	return {}


static func _side_rect(edge: String, area: Rect2, wide: float) -> Rect2:
	var axis := 0 if edge in ["left", "right"] else 1
	var r := area
	r.size[axis] = minf(wide, area.size[axis])
	if edge in ["right", "bottom"]:
		r.position[axis] = area.end[axis] - r.size[axis]
	return r


## The width (height) of a new column, unscaled.
func column_size(edge: String, keys: Array) -> float:
	var sideways := edge in ["left", "right"]
	if keys == ["tools"] and sideways:
		return 120.0
	var most: float = ws.size[0 if sideways else 1] * 0.4 / UI.scale
	return minf(320.0 if sideways else 240.0, most)


func _column(edge: String, inner: bool) -> Dictionary:
	if ws._drag.root == edge and _all_in(_tabs_of(edge), ws._drag.keys):
		return _stay()
	var texts := {"left": tr("Column of its own on the left"), "right": tr("Column of its own on the right"),
		"top": tr("Row of its own at the top"), "bottom": tr("Row of its own at the bottom")}
	var area: Rect2 = ws._center.get_rect() if inner else Rect2(Vector2.ZERO, ws.size)
	return {"column": edge, "inner": inner, "rect": _side_rect(edge, area, UI.s(column_size(edge, ws._drag.keys))), "text": texts[edge]}


## On a strip: another one goes beside it, a panel to that edge.
func _on_strip(p: Vector2) -> Dictionary:
	for edge: String in ws._bands:
		var band: Control = ws._bands[edge]
		if not band.visible or not band.get_rect().has_point(p):
			continue
		var r := band.get_rect()
		if _lone().is_empty() or not ws.layout.can_strip(_lone(), edge):
			return {} if ws._rails.has(edge) else _column(edge, false)
		var axis := 0 if edge in ["left", "right"] else 1
		var outer := edge in ["left", "top"]
		var index := 0
		var mark := r.position[axis] if outer else r.end[axis]
		for other: String in ws.layout.strips[edge]:
			var f: Rect2 = ws._local_rect(ws._frames[other])
			if p[axis] < f.get_center()[axis] if outer else p[axis] > f.get_center()[axis]:
				break
			index += 1
			mark = f.end[axis] if outer else f.position[axis]
		r.position[axis] = mark - UI.s(2)
		r.size[axis] = UI.s(4)
		return {"edge": edge, "rect": r, "index": index, "text": tr("As a bar at this edge")}
	return {}


func _on_panel(p: Vector2) -> Dictionary:
	var moving := moves_window()
	for i in range(ws._chrome.get_child_count() - 1, -1, -1):
		var host := ws._chrome.get_child(i) as Control
		if not host.visible or not host.get_rect().has_point(p):
			continue
		var root: Variant = ws._hosts.find_key(host)
		if root == null or root == ws._drag.root and moving:
			continue
		for leaf: Dictionary in ws.layout.leaves(ws.layout.roots[root]):
			if ws._empty(leaf):
				continue
			var pages: AppTabPages = ws.pages_for(leaf.active)
			var r: Rect2 = ws._local_rect(pages.get_parent())
			if r.has_point(p):
				return _on_group(p, leaf, pages, r)
	return {}


func _on_group(p: Vector2, leaf: Dictionary, pages: AppTabPages, r: Rect2) -> Dictionary:
	var own := _all_in(leaf.tabs, ws._drag.keys)
	var bar := pages.tabs.bar
	if bar.is_visible_in_tree() and p.y < r.position.y + maxf(bar.size.y, UI.s(HEAD)):
		if own:
			return _stay()
		var br: Rect2 = ws._local_rect(bar)
		var index := 0
		var mark := br.position.x
		var before := ""
		var after := ""
		for j in bar.tab_count:
			if bar.is_tab_hidden(j):
				continue
			var t := bar.get_tab_rect(j)
			if p.x < br.position.x + t.get_center().x:
				after = pages.keys()[j]
				break
			before = pages.keys()[j]
			index = j + 1
			mark = br.position.x + t.end.x
		var text := tr("Between “%s” and “%s”") % [_title(before), _title(after)]
		if before.is_empty():
			text = tr("Before “%s”") % _title(after)
		elif after.is_empty():
			text = tr("After “%s”") % _title(before)
		return {"target": leaf.active, "zone": "center", "index": index, "text": text,
			"rect": Rect2(mark - UI.s(2), br.position.y, UI.s(4), br.size.y)}
	if own:
		return _stay()
	if bar.is_visible_in_tree():
		r = r.grow_individual(0, -maxf(bar.size.y, UI.s(HEAD)), 0, 0)
	var fields := zones(r)
	var zone := "center"
	for side: String in ["top", "bottom", "left", "right"]:
		if fields[side].has_point(p):
			zone = side
			break
	var title := _title(leaf.active)
	if ws._drag.keys.has(leaf.active):              # out of its own group: the others are what it stands next to
		title = _title(leaf.tabs.filter(func(key: String) -> bool: return not ws._drag.keys.has(key))[0])
	var texts := {"center": tr("As a tab with “%s”"), "left": tr("Left of “%s”"), "right": tr("Right of “%s”"),
		"top": tr("Above “%s”"), "bottom": tr("Below “%s”")}
	var out := {"target": leaf.active, "zone": zone, "fields": fields, "rect": fields[zone], "text": texts[zone] % title}
	if zone == "center" and ws._drag.keys.any(func(key: String) -> bool: return leaf.tabs.has(key)):
		out.stay = true
		out.text = tr("Stays here")
	return out


func _over_canvas(p: Vector2) -> Dictionary:
	var canvas: Rect2 = ws._center.get_rect()
	var info: Dictionary = ws._panels.get(_lone(), {})
	if info.has("home") and info.has("places"):
		var at: String = info.places[0 if p.y < canvas.get_center().y else -1][0]
		var wide := Vector2(minf(canvas.size.x * 0.7, UI.s(640)), UI.s(56))
		return {"home": at, "text": tr("Over the map"), "rect": Rect2(Vector2(canvas.get_center().x - wide.x * 0.5,
			canvas.position.y + UI.s(10) if at == info.places[0][0] else canvas.end.y - UI.s(70) - wide.y), wide)}
	var moving := moves_window()
	var best := ""
	var nearest := INF
	for edge: String in DOCK:
		var axis := 0 if edge in ["left", "right"] else 1
		var dist: float = p[axis] - canvas.position[axis] if edge in ["left", "top"] else canvas.end[axis] - p[axis]
		if not ws._rails.has(edge) and dist < minf(UI.s(8 if moving else INNER[axis]), canvas.size[axis] * 0.2) and dist < nearest:
			best = edge
			nearest = dist
	if not best.is_empty() and canvas.has_point(p):
		return _column(best, true)
	var extent: Vector2 = ws._hosts[ws._drag.root].size if moving else UI.sv(210 if _lone() == "tools" else 360, 420).min(ws.size)
	var pos := p - Vector2(ws._drag.offset if moving else UI.sv(64, 18))
	pos = pos.clamp(Vector2.ZERO, ws.size - extent)
	if moving and not Input.is_key_pressed(KEY_SHIFT):
		pos = snap_rect(Rect2(pos, extent), Vector2i.ZERO, ws._drag.root).position.clamp(Vector2.ZERO, ws.size - extent)
	return {"window": true, "rect": Rect2(pos, extent), "text": "" if moving else tr("As a floating window")}

# ================================================================ windows snap

## The rect with its edges on what lies near: the border, the canvas, other windows. `side` (-1 | 0 | 1 on each axis):
## only that edge moves (resizing), (0, 0): the whole window.
func snap_rect(r: Rect2, side: Vector2i, root: String) -> Rect2:
	guides.clear()
	var canvas: Rect2 = ws._center.get_rect().grow(-UI.s(GAP))
	var others: Array[Rect2] = []
	for other: String in ws.layout.windows:
		if other != root and ws._hosts.has(other) and ws._hosts[other].visible:
			others.append(ws._hosts[other].get_rect())
	for axis in 2:
		var low: Array[float] = [0.0, canvas.position[axis]]           # for the left (upper) edge
		var high: Array[float] = [ws.size[axis], canvas.end[axis]]      # for the right (lower) edge
		for o in others:
			low.append_array([o.position[axis], o.end[axis] + UI.s(GAP)])
			high.append_array([o.end[axis], o.position[axis] - UI.s(GAP)])
		var best := UI.s(SNAP)
		var by := 0.0
		var line := INF
		for first in [true, false]:
			if side != Vector2i.ZERO and side[axis] != (-1 if first else 1):
				continue
			var now: float = r.position[axis] if first else r.end[axis]
			for v: float in (low if first else high):
				if absf(v - now) < absf(best):
					best = absf(v - now)
					by = v - now
					line = v
		if line == INF:
			continue
		if side == Vector2i.ZERO:
			r.position[axis] += by
		elif side[axis] < 0:
			r.position[axis] += by
			r.size[axis] -= by
		else:
			r.size[axis] += by
		var from := Vector2.ZERO
		var to: Vector2 = ws.size
		from[axis] = line
		to[axis] = line
		guides.append([from, to])
	return r

# ================================================================ what is seen

func _draw() -> void:
	if not waiting.is_empty():
		var w: Rect2 = waiting.rect
		draw_rect(w, Color(AppTheme.ACCENT, 0.14))
		draw_rect(Rect2(Vector2(w.position.x, w.end.y - UI.s(3)), Vector2(w.size.x * float(waiting.part), UI.s(3))), AppTheme.ACCENT)
	for g: Array in guides:
		draw_line(g[0], g[1], Color(AppTheme.ACCENT, 0.7), maxf(1.0, UI.s(1)))
	var drag: Dictionary = ws._drag
	if not drag.has("keys") or not drag.moving:
		return
	var drop: Dictionary = ws._drop
	for edge: String in DOCK:
		if not ws._rails.has(edge):
			_edge_mark(edge, drop.get("column", "") == edge)
	if drop.has("fields"):
		for zone: String in drop.fields:
			_field(drop.fields[zone].grow(-UI.s(3)), zone, zone == drop.zone and not drop.has("stay"))
	elif drop.has("rect") and (drop.has("window") and moves_window()):
		pass                                           # the window itself follows the pointer
	elif drop.has("rect"):
		var r: Rect2 = drop.rect
		var thin := minf(r.size.x, r.size.y) < UI.s(8)
		if thin:
			draw_rect(r, AppTheme.ACCENT)
		else:
			draw_style_box(AppTheme.sb(Color(AppTheme.SURFACE2, 0.86), 4, AppTheme.ACCENT, 2, 0, 0), r)
			if not drop.has("window"):
				_words(r, str(drop.get("text", "")), AppTheme.TEXT)
	if not drop.has("window") or not moves_window():
		_card(drop)


## A mark in the middle of each edge: here is a side, too.
func _edge_mark(edge: String, on: bool) -> void:
	var flat := edge in ["top", "bottom"]
	var extent := UI.sv(82, 5) if flat else UI.sv(5, 82)
	var pos := (size - extent) * 0.5
	var axis := 1 if flat else 0
	pos[axis] = UI.s(3) if edge in ["top", "left"] else size[axis] - extent[axis] - UI.s(3)
	draw_style_box(AppTheme.sb(AppTheme.ACCENT if on else Color(AppTheme.ACCENT, 0.55), 3, Color.TRANSPARENT, 0, 0, 0), Rect2(pos, extent))


const FIELD_WORDS := {"center": "As a tab", "top": "Above##dock", "bottom": "Below##dock", "left": "Left##dock", "right": "Right##dock"}
const FIELD_ICONS := {"center": "layers", "top": "chevron-up", "bottom": "chevron-down", "left": "chevron-left", "right": "chevron-right"}


func _field(r: Rect2, zone: String, on: bool) -> void:
	draw_style_box(AppTheme.sb(Color(AppTheme.SURFACE, 0.92), 4, AppTheme.ACCENT if on else AppTheme.BORDER, 2 if on else 1, 0, 0), r)
	if on:
		draw_style_box(AppTheme.sb(Color(AppTheme.ACCENT, 0.3), 4, Color.TRANSPARENT, 0, 0, 0), r)
	_words(r, I18n.t(FIELD_WORDS[zone]), AppTheme.TEXT if on else AppTheme.MUTED, FIELD_ICONS[zone])


## Text in the middle of a field, with its icon above it or beside it; without enough room the icon alone.
func _words(r: Rect2, text: String, color: Color, icon := "") -> void:
	var font := get_theme_font("font", "Label")
	var px := get_theme_font_size("font_size", "Small")
	var wide := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var tall := font.get_height(px)
	var fits := wide + UI.s(8) <= r.size.x and tall <= r.size.y
	var c := r.get_center()
	if not icon.is_empty():
		var tex := UI.icon(icon, 16, color)
		var s := tex.get_size()
		if s.x > r.size.x or s.y > r.size.y:
			return
		if not fits:
			draw_texture(tex, (c - s * 0.5).round())
			return
		if r.size.y >= tall + s.y + UI.s(10):
			draw_texture(tex, Vector2(c.x - s.x * 0.5, c.y - (tall + s.y) * 0.5 - UI.s(2)).round())
			c.y += s.y * 0.5 + UI.s(2)
		elif wide + s.x + UI.s(14) <= r.size.x:
			draw_texture(tex, Vector2(c.x - (wide + s.x + UI.s(6)) * 0.5, c.y - s.y * 0.5).round())
			c.x += (s.x + UI.s(6)) * 0.5
	if fits:
		draw_string(font, Vector2(c.x - wide * 0.5, c.y - tall * 0.5 + font.get_ascent(px)).round(), text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, color)


## The panel at the pointer: its icon and name, below it what happens on letting go.
func _card(drop: Dictionary) -> void:
	var keys: Array = ws._drag.keys
	var font := get_theme_font("font", "Label")
	var px := get_theme_font_size("font_size", "Label")
	var small := get_theme_font_size("font_size", "Small")
	var no := drop.has("no")
	var title := names(keys)
	var text := str(drop.get("text", ""))
	var icon := UI.icon(ws._panels[keys[0]].icon, 16, AppTheme.TEXT)
	var pad := UI.sv(10, 7)
	var shift := icon.get_size().x + UI.s(8)
	var wide := maxf(font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x, font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, small).x)
	var tall := font.get_height(px) + (0.0 if text.is_empty() else font.get_height(small) + UI.s(1))
	var r := Rect2(pointer + UI.sv(14, 16), Vector2(shift + wide, tall) + pad * 2.0)
	if r.end.x > size.x - UI.s(4):
		r.position.x = pointer.x - r.size.x - UI.s(8)
	if r.end.y > size.y - UI.s(4):
		r.position.y = pointer.y - r.size.y - UI.s(8)
	r.position = r.position.max(Vector2.ZERO).round()
	var style := AppTheme.sb(AppTheme.SURFACE2, 5, AppTheme.DANGER if no else AppTheme.ACCENT, 1, 0, 0)
	style.shadow_size = UI.s(8)
	style.shadow_color = Color(0, 0, 0, 0.35)
	draw_style_box(style, r)
	if keys.size() > 1:                                # a second edge: there is more than one
		draw_line(Vector2(r.position.x + UI.s(4), r.end.y + UI.s(2)), Vector2(r.end.x - UI.s(4), r.end.y + UI.s(2)), AppTheme.ACCENT, maxf(1.0, UI.s(1)))
	var at := r.position + pad
	draw_texture(icon, (at + Vector2(0, (font.get_height(px) - icon.get_size().y) * 0.5)).round())
	draw_string(font, at + Vector2(shift, font.get_ascent(px)), title, HORIZONTAL_ALIGNMENT_LEFT, -1, px, AppTheme.TEXT)
	if not text.is_empty():
		draw_string(font, at + Vector2(shift, font.get_height(px) + UI.s(1) + font.get_ascent(small)), text, HORIZONTAL_ALIGNMENT_LEFT, -1, small,
			AppTheme.DANGER if no else AppTheme.MUTED)
