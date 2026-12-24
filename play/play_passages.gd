class_name PlayPassages
extends Control
## The stairs, ladders, trapdoors and portals of the shown level as pills on the GM's map (walk tool, December 2026): a disc
## with the arrow exactly on the spot, the label (name, else target level) beside it, a softly pulsing halo. When a figure
## comes near, the pill glides aside above it (below when there is no room) and a thin line keeps it tied to the exact spot.
##
## GM only by construction: this is a Control on the GM's MapView, in screen pixels – not a node of the map's world. The
## player display, the TV's level view, the loupe, the player preview and exports never have it. PlayTools creates it and
## switches MapView's own stair badges (gizmo "stairs") off; the map editor keeps those.
##
##   touch()            something moved: lay out again (next frame; nothing happens on a level without passages)
##   hit(screen) -> id  the pill under a point (at its moved place too)     hover_at(screen) -> id  … and highlight it
##   pill(id) -> {rect, disc, spot, away, label, muted} (screen px of the MapView; tests)     pills() -> [ids shown]

## The pills have (or will have, after their glide) other places than before.
signal arranged

const R := 14.0             # disc radius
const NEAR := 8.0           # a figure nearer than this to the disc sends the pill aside …
const LET_GO := 16.0        # … and has to be this much farther away before it comes back
const GAP := 14.0           # between a figure and the pill above it
const HALO := 9.0           # how far the halo reaches beyond the disc at most
const LABEL_MAX := 200.0
const GLIDE := 0.045        # time constant of the glide (about 0.15 s until it stands)
const PULSE_FPS := 12.0

var view: MapView
var hovered := ""
## The walk tool is on: the tooltip says that a click walks there.
var walk_tool := false
## A panel that lies on the map (the hint line): no pill under it.
var avoid: Control:
	set(c):
		avoid = c
		if c != null:
			c.item_rect_changed.connect(touch)
			c.visibility_changed.connect(touch)
			touch()
## Layout passes / pulse redraws so far (tests: nothing runs without passages).
var layouts := 0
var pulses := 0

var _p: Dictionary = {}     # stair id -> pill state, see _layout()
var _dirty := true
var _clock := 0.0
var _places: Array = []     # rings (map px) drawn above the pills, see set_places()
var _pulse: Timer
var _box: StyleBox
var _box_hot: StyleBox
var _box_off: StyleBox


func setup(p_view: MapView) -> void:
	view = p_view
	name = "Passages"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	view.add_child(self)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.set_gizmo_visible("stairs", false)
	view.view_changed.connect(touch)
	view.rebuilt.connect(touch)
	view.level_changed.connect(_on_level)
	view.token_moved.connect(_on_moved)
	resized.connect(touch)
	visibility_changed.connect(touch)
	_pulse = Timer.new()
	_pulse.wait_time = 1.0 / PULSE_FPS
	_pulse.timeout.connect(_on_pulse)
	add_child(_pulse)
	_look()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		_look()


func _on_level(_lid: String) -> void:
	_p.clear()
	touch()


func _on_moved(_id: String, _from: Vector2, _to: Vector2) -> void:
	touch()


# boxes and colours of the design in use
func _look() -> void:
	_box = AppTheme.pill(Color(AppTheme.SURFACE, 0.95), R, AppTheme.BORDER, 1.0, 0.0, 0.0)
	_box_hot = AppTheme.pill(AppTheme.SURFACE3, R, AppTheme.ACCENT, 1.5, 0.0, 0.0)
	_box_off = AppTheme.pill(Color(AppTheme.SURFACE, 0.85), R, AppTheme.BORDER, 1.0, 0.0, 0.0)
	touch()


func touch() -> void:
	_dirty = true
	set_process(true)


## Where the others of a group would stand: rings (closed or open polygons in map px) that stay visible on top of the pills.
func set_places(rings: Array) -> void:
	if rings.is_empty() and _places.is_empty():
		return
	_places = rings
	queue_redraw()


## The part of the view (screen px) that is free for pills and texts: without the edge and the quick bar's strip.
func free_area() -> Rect2:
	var out := Rect2(Vector2.ZERO, size).grow(-UI.s(6))
	var host := view.get_parent_control()
	if host != null:
		out.size.y -= Store.f(host.get_meta(LibActionBanner.RESERVE_META, 0.0))
	return out


## What a text on the map must not cover (screen px): the pills with their halo, the hint line.
func blocks() -> Array[Rect2]:
	var out: Array[Rect2] = []
	for id: String in _p:
		var e: Dictionary = _p[id]           # where it is going to stand
		out.append(_box_at((e["p"] as Vector2) + (e["to"] as Vector2), e["to_side"], e["w"]).grow(UI.s(HALO)))
	var a := _avoided()
	if a.has_area():
		out.append(a)
	return out


func _avoided() -> Rect2:
	if avoid == null or not is_instance_valid(avoid) or not avoid.is_visible_in_tree() or avoid.modulate.a < 0.05:
		return Rect2()
	return get_global_transform().affine_inverse() * avoid.get_global_rect()


func hit(screen: Vector2) -> String:
	if not is_visible_in_tree():
		return ""
	for id: String in _p:
		if _rect(_p[id]).has_point(screen):
			return id
	return ""


func hover_at(screen: Vector2) -> String:
	var id := hit(screen)
	if id != hovered:
		hovered = id
		view.tooltip_text = _tip(id)
		queue_redraw()
	return id


func pills() -> PackedStringArray:
	return PackedStringArray(_p.keys())


func pill(id: String) -> Dictionary:
	if not _p.has(id):
		return {}
	var e: Dictionary = _p[id]
	return {"rect": _rect(e), "disc": (e["p"] as Vector2) + (e["disc"] as Vector2), "spot": e["p"], "away": e["away"], "side": e["side"],
		"label": e["label"], "muted": e["muted"], "still": (e["disc"] as Vector2).is_equal_approx(e["to"]) and is_equal_approx(e["side"], e["to_side"])}


func _tip(id: String) -> String:
	if id.is_empty() or not _p.has(id):
		return ""
	var e: Dictionary = _p[id]
	var s: Dictionary = view.find_item("stair", id)
	var head := str(s.get("name", ""))
	if head.is_empty():
		head = MapLevels.stair_kind_label(str(s.get("kind", "stairs")))
	if bool(e["muted"]):
		return head + "\n" + I18n.t("Leads nowhere yet: no target level is set.")
	var out := head + "\n" + I18n.t("Leads to “%s”") % str(e["target"])
	if walk_tool:
		out += "\n" + I18n.t("Click: the selected figures walk there. If they stand there already, they change the level at once.")
	return out

# ================================================================ layout

func _process(delta: float) -> void:
	if _dirty:
		_dirty = false
		_layout()
		arranged.emit()
	var moving := false
	var k := 1.0 - exp(-delta / GLIDE)
	for id: String in _p:
		var e: Dictionary = _p[id]
		var d: Vector2 = e["disc"]
		var to: Vector2 = e["to"]
		if d != to:
			e["disc"] = to if d.distance_to(to) < 0.5 else d.lerp(to, k)
			moving = true
		if e["side"] != e["to_side"]:
			e["side"] = e["to_side"] if absf(e["side"] - e["to_side"]) < 0.02 else lerpf(e["side"], e["to_side"], k)
			moving = true
	queue_redraw()
	if moving:
		App.keep_smooth(0.1)
	else:
		set_process(false)
	var beat := not _p.is_empty() and view.animations_enabled and is_visible_in_tree()
	if beat == _pulse.is_stopped():
		if beat:
			_pulse.start()
		else:
			_pulse.stop()


func _on_pulse() -> void:
	if not view.animations_enabled or not is_visible_in_tree():
		_pulse.stop()
		return
	_clock += _pulse.wait_time
	pulses += 1
	queue_redraw()


func _shown() -> bool:
	return Play.has_map() and is_visible_in_tree() and not view.is_player_preview()


func _layout() -> void:
	var list: Array = view.get_map().get("stairs", []) if _shown() else []
	if list.is_empty():
		_p.clear()
		return
	layouts += 1
	var area := Rect2(Vector2.ZERO, size)
	var inner := free_area()
	var under := _avoided()
	var zoom := view.get_zoom()
	var name_h := view.get_cell_px() * 0.36 * zoom     # the token's name under it, its bar above it
	var bar_h := view.get_cell_px() * 0.2 * zoom
	var figures: Array[Dictionary] = []
	for tid in view.token_ids():
		var tn := view.get_token_node(tid)
		if tn == null or tn.is_queued_for_deletion() or not tn.is_visible_in_tree():
			continue
		var r := tn.get_radius_px() * zoom
		var c := view.map_to_screen(tn.global_position)
		if area.grow(r + UI.s(200)).has_point(c):
			figures.append({"c": c, "r": r, "box": Rect2(c.x - r, c.y - r - bar_h, r * 2.0, r * 2.0 + bar_h + name_h)})
	var doc := view.get_map()
	var cur := MapLevels.active_id(doc)
	var font := _font()
	var fs := UI.s(13)
	var keep := {}
	var order: Array = []
	var spots: Array[Vector2] = []
	for s: Variant in list:
		if not (s is Dictionary):
			continue
		var p := view.map_to_screen(Store.v2((s as Dictionary).get("pos")))
		if not area.has_point(p):
			continue
		var id := str((s as Dictionary).get("id", ""))
		var tgt := MapLevels.stair_target(doc, s)
		var dir := MapLevels.direction(doc, cur, str(tgt["level"])) if not tgt.is_empty() else 0
		var target := MapLevels.level_name(doc, str(tgt["level"])) if not tgt.is_empty() else ""
		var label := str((s as Dictionary).get("name", "")).strip_edges()
		if label.is_empty():
			label = target if not target.is_empty() else I18n.t("No target level")
		label = _short(label, font, fs)
		var e: Dictionary = _p.get(id, {"near": false, "pick": "", "disc": Vector2.INF})
		e["p"] = p
		e["label"] = label
		e["target"] = target
		e["muted"] = tgt.is_empty()
		e["icon"] = "arrow-up" if dir > 0 else ("arrow-down" if dir < 0 else MapLevels.stair_kind_icon(str((s as Dictionary).get("kind", "stairs"))))
		e["w"] = UI.s(R) * 2.0 + UI.s(6) + font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + UI.s(11)
		keep[id] = e
		order.append(id)
		spots.append(p)
	_p = keep
	order.sort_custom(func(a: String, b: String) -> bool:
		var pa: Vector2 = keep[a]["p"]
		var pb: Vector2 = keep[b]["p"]
		return pa.y < pb.y if not is_equal_approx(pa.y, pb.y) else (pa.x < pb.x if not is_equal_approx(pa.x, pb.x) else a < b))
	var placed: Array[Rect2] = []
	for id: String in order:
		_place(keep[id], figures, spots, placed, inner, under)
	if not hovered.is_empty() and not _p.has(hovered):
		hovered = ""
		view.tooltip_text = ""


# Where the pill goes: the first place without an overlap (its own place, the other side, above the figure, below it), else
# the one with the least. The place it has now needs no margin, so it does not flicker between two.
func _place(e: Dictionary, figures: Array[Dictionary], spots: Array[Vector2], placed: Array[Rect2], inner: Rect2, under: Rect2) -> void:
	var p: Vector2 = e["p"]
	var w: float = e["w"]
	var r := float(UI.s(R))
	var around: Array[Dictionary] = []
	var top := INF
	var bottom := -INF
	var near := false
	var limit := r + UI.s(LET_GO if bool(e["near"]) else NEAR)
	for f in figures:
		var c: Vector2 = f["c"]
		if (f["box"] as Rect2).grow(w + UI.s(60)).has_point(p):
			around.append(f)
		if c.distance_to(p) < float(f["r"]) + limit:
			near = true
			top = minf(top, (f["box"] as Rect2).position.y)
			bottom = maxf(bottom, (f["box"] as Rect2).end.y)
	e["near"] = near
	if not near:
		top = p.y - r
		bottom = p.y + r
	var tries: Array = []       # [key, disc offset, side, cost]
	if not near:
		tries.append(["home1", Vector2.ZERO, 1.0, 0.0])
		tries.append(["home-1", Vector2.ZERO, -1.0, 1.0])
	for k in 14:
		for up: bool in [true, false]:
			var y := (top - UI.s(GAP) - r - k * r) if up else (bottom + UI.s(GAP) + r + k * r)
			for side: float in [1.0, -1.0]:
				tries.append(["%s%d%d" % ["up" if up else "down", int(side), k], Vector2(0, y - p.y), side,
					10.0 + k * 3.0 + (0.0 if up else 5.0) + (0.0 if side > 0.0 else 1.0)])
	tries.sort_custom(func(a: Array, b: Array) -> bool: return float(a[3]) < float(b[3]))
	var best: Array = []
	var best_cost := INF
	for t: Array in tries:
		var mine := str(t[0]) == str(e["pick"])
		var cost := float(t[3]) - (0.5 if mine else 0.0)
		if cost >= best_cost:
			break
		var m := 0.0 if mine else float(UI.s(5))
		var box := _box_at(p + (t[1] as Vector2), t[2], w)
		var hits := 0.0
		if not inner.encloses(box):
			hits += 400.0
		if under.has_area() and under.intersects(box.grow(UI.s(4))):
			hits += 300.0
		for q in placed:
			if q.intersects(box.grow(m + UI.s(2))):
				hits += 200.0
		for f in around:
			if (f["box"] as Rect2).intersects(box.grow(m)):
				hits += 100.0
		for q in spots:
			if q != p and _dist(box, q) < r * 0.7:
				hits += 60.0
		cost += hits
		if cost < best_cost:
			best_cost = cost
			best = t
	e["pick"] = best[0]
	e["to"] = best[1]
	e["to_side"] = best[2]
	e["away"] = (best[1] as Vector2) != Vector2.ZERO
	placed.append(_box_at(p + (best[1] as Vector2), best[2], w))
	if e["disc"] == Vector2.INF:        # new on the screen: it stands at once
		e["disc"] = e["to"]
		e["side"] = e["to_side"]


static func _dist(box: Rect2, p: Vector2) -> float:
	return p.distance_to(p.clamp(box.position, box.end))


# The pill around a disc: the label right (side 1) or left (-1) of it, between while it turns over.
static func _box_at(disc: Vector2, side: float, w: float) -> Rect2:
	var r := float(UI.s(R))
	var long := w - r * 2.0
	return Rect2(disc.x - r - long * (1.0 - side) * 0.5, disc.y - r, w, r * 2.0)


func _rect(e: Dictionary) -> Rect2:
	return _box_at((e["p"] as Vector2) + (e["disc"] as Vector2), e["side"], e["w"])


func _font() -> Font:
	var f := get_theme_default_font()
	return f if f != null else ThemeDB.fallback_font


static func _short(text: String, font: Font, fs: int) -> String:
	var limit := float(UI.s(LABEL_MAX))
	if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= limit:
		return text
	while text.length() > 1 and font.get_string_size(text + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > limit:
		text = text.left(text.length() - 1)
	return text.strip_edges() + "…"

# ================================================================ drawing

func _draw() -> void:
	if _p.is_empty() or not _shown():
		return
	var r := float(UI.s(R))
	var font := _font()
	var fs := UI.s(13)
	var beat := sin(_clock * 2.7) if view.animations_enabled else 0.0
	for id: String in _p:               # lines first: never across a pill
		var e: Dictionary = _p[id]
		var d: Vector2 = e["disc"]
		if d.length() > r * 0.6:
			var p: Vector2 = e["p"]
			var col := AppTheme.MUTED if bool(e["muted"]) else AppTheme.ACCENT
			draw_line(p, p + d, Color(0, 0, 0, 0.55), UI.s(4), true)
			draw_line(p, p + d, col, UI.s(2), true)
			draw_circle(p, UI.s(5), Color(0, 0, 0, 0.6), true, -1.0, true)
			draw_circle(p, UI.s(3.5), col, true, -1.0, true)
	for id: String in _p:
		var e: Dictionary = _p[id]
		var c: Vector2 = (e["p"] as Vector2) + (e["disc"] as Vector2)
		var box := _rect(e)
		var off := bool(e["muted"])
		var hot := id == hovered
		if not off:
			draw_circle(c, r + UI.s(HALO - 3.0) + UI.s(3) * beat, Color(AppTheme.ACCENT, 0.26), true, -1.0, true)
		var right: float = (float(e["side"]) + 1.0) * 0.5
		var plate := Rect2(box.position.x + r * right, box.position.y, box.size.x - r, box.size.y)   # from the disc's middle: designs with square corners
		draw_style_box(_box_off if off else (_box_hot if hot else _box), plate)
		var disc := AppTheme.SURFACE3 if off else (AppTheme.ACCENT.lightened(0.18) if hot else AppTheme.ACCENT)
		draw_circle(c, r, disc, true, -1.0, true)
		draw_arc(c, r, 0.0, TAU, 40, Color(0, 0, 0, 0.35), UI.s(1), true)
		var ink := AppTheme.MUTED if off else AppTheme.readable_on(disc)
		var tex := UI.icon(str(e["icon"]), 17.0, ink)
		if tex != null:
			var s := Vector2.ONE * UI.s(17)
			draw_texture_rect(tex, Rect2((c - s * 0.5).round(), s), false)
		var x := box.position.x + lerpf(UI.s(11), r * 2.0 + UI.s(6), right)
		var y := c.y - (font.get_ascent(fs) + font.get_descent(fs)) * 0.5 + font.get_ascent(fs)
		draw_string(font, Vector2(x, y).round(), str(e["label"]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AppTheme.MUTED if off else AppTheme.readable_on(AppTheme.SURFACE3 if hot else AppTheme.SURFACE))
	for ring: PackedVector2Array in _places:        # only where a pill covers it: the walk tool draws them on the map
		var pts := PackedVector2Array()
		for q in ring:
			pts.append(view.map_to_screen(q))
		var bounds := MapGeo.polygon_bounds(pts)
		if not _p.values().any(func(e: Dictionary) -> bool: return _rect(e).intersects(bounds)):
			continue
		pts.append(pts[0])
		draw_polyline(pts, Color(0, 0, 0, 0.5), UI.s(4), true)
		draw_polyline(pts, Color(1, 1, 1, 0.75), UI.s(2), true)
