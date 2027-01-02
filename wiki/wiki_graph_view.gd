class_name WikiGraphView
extends Control
## Draws a WikiGraphData graph: connected pages pull together, others push apart (force layout, runs until it settles).
## Drag a page to place it (it stays there: node_moved), drag the background or use the trackpad to pan, wheel / pinch to
## zoom. Hover shows a page's neighbours; click selects (node_clicked), double click opens (node_activated).
## Rumours (campaign view) are drawn dashed. Fixed nodes: positions given by set_data(…, saved).

signal node_clicked(id: String)
signal node_activated(id: String)
signal node_moved(id: String, pos: Vector2)

const SPRING := 130.0
const REPULSE := 9000.0
const GRAVITY := 0.012
const DAMP := 0.82
const MAX_TICKS := 420
const WORKER_FROM := 60                  # from this many pages the forces are computed on a worker thread
## Looks follow the design (user, December 2026): a page is the design's choice mark ("radio_off", "radio_on" when chosen –
## a diamond, a circle, an octagon … as the design draws it) with the symbol of its kind in the accent colour; lines and
## labels in the design's text colours and font, the ground is the design's "inset". Without a design: plain rings.

var nodes: Dictionary = {}               # id -> {title, kind, icon, state, pos, vel, fixed, deg}
var edges: Array = []
var selected := ""
var show_labels := true
var compact := false                     # small neighbour graph: smaller nodes, fits by itself
var _zoom := 1.0
var _off := Vector2.ZERO
var _hover := ""
var _drag := ""
var _drag_moved := false
var _panning := false
var _ticks := 0
var _fitted := false
var _src: Array = []                     # nodes and edges as set_data() got them
var _job: Dictionary = {}                # {ids, task, out}: the step a worker computes now


func _init() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_CLICK
	set_process(false)


## data: WikiGraphData.build(); saved: {id: Vector2} kept positions (fixed). Pages shown before keep their place.
func set_data(data: Dictionary, saved: Dictionary = {}) -> void:
	if _fitted and not compact and _same(data, saved):
		if not nodes.has(selected):
			selected = ""
		queue_redraw()
		return
	_src = [data.get("nodes", []), data.get("edges", [])]
	_drop_job()
	var old := nodes
	nodes = {}
	edges = data.get("edges", [])
	var i := 0
	for n: Dictionary in data.get("nodes", []):
		var id := str(n["id"])
		var e := {"title": str(n["title"]), "kind": str(n["kind"]), "icon": str(n["icon"]), "state": str(n.get("state", "known")),
			"vel": Vector2.ZERO, "fixed": saved.has(id), "deg": 0}
		if saved.has(id):
			e["pos"] = saved[id]
		elif old.has(id):
			e["pos"] = old[id]["pos"]
			e["fixed"] = bool(old[id]["fixed"])
		else:
			var a := float(hash(id) % 6283) / 1000.0
			e["pos"] = Vector2.from_angle(a) * (60.0 + 14.0 * sqrt(float(i)))
		nodes[id] = e
		i += 1
	for ed: Dictionary in edges:
		for k: String in ["a", "b"]:
			if nodes.has(str(ed[k])):
				nodes[str(ed[k])]["deg"] = int(nodes[str(ed[k])]["deg"]) + 1
	if not nodes.has(selected):
		selected = ""
	_ticks = 0
	set_process(not nodes.is_empty())
	if not _fitted or compact:
		_fitted = false
	queue_redraw()


## The pages and connections shown already, each kept position in its place: the layout goes on (or rests) as it is.
func _same(data: Dictionary, saved: Dictionary) -> bool:
	if nodes.is_empty() or _src != [data.get("nodes", []), data.get("edges", [])]:
		return false
	for id: Variant in saved:
		if nodes.has(id) and (not bool(nodes[id]["fixed"]) or not (nodes[id]["pos"] as Vector2).is_equal_approx(saved[id])):
			return false
	return true


## Run the layout `steps` times at once (tests, first view).
func settle(steps: int = MAX_TICKS) -> void:
	for s in steps:
		if not _step():
			break


func positions() -> Dictionary:
	var out := {}
	for id: String in nodes:
		out[id] = nodes[id]["pos"]
	return out


## Fit all pages into the view.
func fit() -> void:
	if nodes.is_empty() or size.x < 10:
		return
	var r := Rect2(nodes.values()[0]["pos"], Vector2.ZERO)
	for n: Dictionary in nodes.values():
		r = r.expand(n["pos"])
	r = r.grow(60.0)
	_zoom = clampf(minf(size.x / maxf(r.size.x, 1.0), size.y / maxf(r.size.y, 1.0)), 0.25, 1.6)
	_off = -r.get_center() * _zoom
	_fitted = true
	queue_redraw()


func _process(_d: float) -> void:
	if not is_visible_in_tree():
		return
	var moving := true
	if nodes.size() < WORKER_FROM:
		moving = _step()
	elif _job.is_empty():
		_start_job()
		return
	elif not WorkerThreadPool.is_task_completed(int(_job["task"])):
		return
	else:
		moving = _finish_job()
	if not _fitted and (_ticks > 40 or not moving):
		fit()
	queue_redraw()
	if not moving and _drag.is_empty():
		set_process(false)
	elif nodes.size() >= WORKER_FROM and _job.is_empty():
		_start_job()


func _exit_tree() -> void:
	_drop_job()


## One step of the force layout at once. -> false when it has settled.
func _step() -> bool:
	if nodes.is_empty():
		return false
	var s := _snapshot()
	return _move(s["ids"], forces(s["pos"], s["a"], s["b"], s["want"]))

# ---------------------------------------------------------------- the forces of a large graph on a worker thread

## The state the forces are computed from, in packed arrays (a worker never touches `nodes`).
func _snapshot() -> Dictionary:
	var ids := nodes.keys()
	var pos := PackedVector2Array()
	pos.resize(ids.size())
	var index := {}
	for i in ids.size():
		pos[i] = nodes[ids[i]]["pos"]
		index[ids[i]] = i
	var a := PackedInt32Array()
	var b := PackedInt32Array()
	var want := PackedFloat32Array()
	for e: Dictionary in edges:
		var ia := int(index.get(str(e["a"]), -1))
		var ib := int(index.get(str(e["b"]), -1))
		if ia >= 0 and ib >= 0:
			a.append(ia)
			b.append(ib)
			want.append(SPRING * (1.4 if bool(e.get("link", false)) else 1.0))
	return {"ids": ids, "pos": pos, "a": a, "b": b, "want": want}


## Force on every page: a pull to the middle, all push each other apart, connections pull together. Pure (worker-safe).
static func forces(pos: PackedVector2Array, ea: PackedInt32Array, eb: PackedInt32Array, want: PackedFloat32Array) -> PackedVector2Array:
	var n := pos.size()
	var out := PackedVector2Array()
	out.resize(n)
	for i in n:
		var p := pos[i]
		var sum := out[i] - p * GRAVITY
		for j in range(i + 1, n):
			var d := p - pos[j]
			var l2 := maxf(d.length_squared(), 25.0)
			var f := d * (REPULSE / (l2 * sqrt(l2)))
			sum += f
			out[j] -= f
		out[i] = sum
	for k in ea.size():
		var d := pos[eb[k]] - pos[ea[k]]
		var len := maxf(d.length(), 0.01)
		var f := d / len * (len - want[k]) * 0.04
		out[ea[k]] += f
		out[eb[k]] -= f
	return out


## Moves the pages by the forces. -> false when the layout has settled.
func _move(ids: Array, force: PackedVector2Array) -> bool:
	_ticks += 1
	var energy := 0.0
	for i in ids.size():
		var n: Dictionary = nodes[ids[i]]
		if bool(n["fixed"]) or ids[i] == _drag:
			n["vel"] = Vector2.ZERO
			continue
		var v := ((n["vel"] as Vector2) + force[i]) * DAMP
		v = v.limit_length(40.0)
		n["vel"] = v
		n["pos"] = (n["pos"] as Vector2) + v
		energy += v.length_squared()
	return energy > 0.02 * ids.size() and _ticks < MAX_TICKS


func _start_job() -> void:
	var s := _snapshot()
	var out := {}                            # written by the worker only, read after is_task_completed()
	var pos: PackedVector2Array = s["pos"]
	var a: PackedInt32Array = s["a"]
	var b: PackedInt32Array = s["b"]
	var want: PackedFloat32Array = s["want"]
	_job = {"ids": s["ids"], "out": out, "task": WorkerThreadPool.add_task(func() -> void:
		out["force"] = WikiGraphView.forces(pos, a, b, want), false, "Wiki graph layout")}


func _finish_job() -> bool:
	var job := _job
	_drop_job()
	return _move(job["ids"], (job["out"] as Dictionary)["force"])


## Forget the running step (other pages, view closed): waits for it, at most some milliseconds.
func _drop_job() -> void:
	if not _job.is_empty():
		WorkerThreadPool.wait_for_task_completion(int(_job["task"]))
	_job = {}

# ================================================================ drawing

func _to_screen(p: Vector2) -> Vector2:
	return p * _zoom + _off + size / 2.0


func _to_world(s: Vector2) -> Vector2:
	return (s - size / 2.0 - _off) / _zoom


## Colour of a page's symbol: the accent colour of the design (the kind shows through its symbol).
func color_of(_kind: String) -> Color:
	return AppTheme.ACCENT


func _radius(n: Dictionary) -> float:
	return (8.0 if compact else 12.0) + minf(float(n["deg"]), 8.0) * (0.8 if compact else 1.2)


func _draw() -> void:
	if AppDesign.has("inset"):
		draw_style_box(AppDesign.box("inset"), Rect2(Vector2.ZERO, size))
	else:
		draw_rect(Rect2(Vector2.ZERO, size), Color(AppTheme.BG, 0.55))
	var focus := _hover if not _hover.is_empty() else selected
	var near := {}
	if not focus.is_empty():
		near[focus] = true
		for e: Dictionary in edges:
			if str(e["a"]) == focus:
				near[str(e["b"])] = true
			elif str(e["b"]) == focus:
				near[str(e["a"])] = true
	var font := get_theme_font("font", "Label")
	var fs := maxi(9, int(get_theme_font_size("font_size", "Label") * (0.72 if compact else 0.85)))
	var seen := Rect2(Vector2.ZERO, size)
	for e: Dictionary in edges:
		var a: Dictionary = nodes.get(str(e["a"]), {})
		var b: Dictionary = nodes.get(str(e["b"]), {})
		if a.is_empty() or b.is_empty():
			continue
		var on := focus.is_empty() or str(e["a"]) == focus or str(e["b"]) == focus
		var pa := _to_screen(a["pos"])
		var pb := _to_screen(b["pos"])
		var label := str(e.get("label", ""))
		if not seen.intersects(Rect2(pa, pb - pa).abs().grow(maxf(fs * 2.0, label.length() * fs * 0.5 + 4.0))):
			continue                             # outside
		var col := Color(AppTheme.MUTED, 0.75 if on else 0.15)
		var dashed := bool(e.get("link", false)) or str(a["state"]) == "rumour" or str(b["state"]) == "rumour"
		if dashed:
			draw_dashed_line(pa, pb, Color(col, col.a * 0.8), 1.0, 5.0)
		else:
			draw_line(pa, pb, col, 1.6 if on and not focus.is_empty() else 1.2, true)
		if show_labels and not label.is_empty() and not compact and (not focus.is_empty() and on or _zoom >= 0.9 and focus.is_empty()):
			var mid := (pa + pb) / 2.0
			var w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs - 1).x
			draw_rect(Rect2(mid - Vector2(w / 2 + 3, fs * 0.75), Vector2(w + 6, fs * 1.2)), Color(AppTheme.SURFACE, 0.85))
			draw_string(font, mid + Vector2(-w / 2, fs * 0.3), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs - 1, Color(AppTheme.MUTED, 0.95 if on else 0.3))
	for id: String in nodes:
		var n: Dictionary = nodes[id]
		var p := _to_screen(n["pos"])
		var r := _radius(n) * clampf(_zoom, 0.6, 1.4)
		if not seen.intersects(Rect2(p, Vector2.ZERO).grow_individual(maxf(r * 2.0, str(n["title"]).length() * fs * 0.5) + 6.0, r * 2.0 + 6.0,
				maxf(r * 2.0, str(n["title"]).length() * fs * 0.5) + 6.0, r * 2.0 + fs * 2.0 + 6.0)):
			continue
		var dim := not focus.is_empty() and not near.has(id)
		var alpha := 0.28 if dim else (0.55 if str(n["state"]) == "rumour" else 1.0)
		var d := maxf(12.0, snappedf(r * 2.2, 4.0))
		var mark := AppDesign.icon("radio_on" if id == selected else "radio_off", d / maxf(UI.scale, 0.01), d / maxf(UI.scale, 0.01)) if AppDesign.has("radio_off") else null
		if mark != null:
			draw_texture_rect(mark, Rect2(p - Vector2(d, d) / 2.0, Vector2(d, d)), false, Color(1, 1, 1, alpha))
		else:
			draw_circle(p, r, Color(AppTheme.SURFACE2, alpha))
			draw_arc(p, r, 0, TAU, 32, Color(AppTheme.ACCENT if id == selected else AppTheme.MUTED, alpha), 2.0 if id == selected else 1.4, true)
		if str(n["state"]) == "rumour":
			for k in 12:
				draw_arc(p, r + 3, TAU * k / 12.0, TAU * (k + 0.5) / 12.0, 4, Color(AppTheme.MUTED, alpha), 1.2, true)
		var isz := maxf(8.0, snappedf(r * 0.95 / maxf(UI.scale, 0.01), 2.0))
		var ic := UI.icon(str(n["icon"]), isz, AppTheme.ACCENT)
		if ic != null:
			var w := r * 0.95
			draw_texture_rect(ic, Rect2(p - Vector2(w, w) / 2.0, Vector2(w, w)), false, Color(1, 1, 1, alpha))
		if show_labels and (not compact or near.has(id) or nodes.size() <= 12):
			var t := str(n["title"])
			var w := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			draw_string_outline(font, p + Vector2(-w / 2, r + fs + 2), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color(AppTheme.BG, 0.9 if not dim else 0.3))
			draw_string(font, p + Vector2(-w / 2, r + fs + 2), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(AppTheme.TEXT, 0.3 if dim else 1.0))
	if nodes.is_empty():
		var msg := tr("No pages to show. Change the filters or connect pages.")
		var w := font.get_string_size(msg, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, size / 2.0 - Vector2(w / 2, 0), msg, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AppTheme.MUTED)

# ================================================================ input

func node_at(screen: Vector2) -> String:
	var best := ""
	var bd := INF
	for id: String in nodes:
		var d := _to_screen(nodes[id]["pos"]).distance_to(screen)
		if d <= _radius(nodes[id]) * clampf(_zoom, 0.6, 1.4) + 6.0 and d < bd:
			best = id
			bd = d
	return best


func _gui_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb != null:
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			var way := UI.wheel_pan(mb)
			if mb.pressed and way != Vector2.ZERO:
				_off += way
				queue_redraw()
			elif mb.pressed:
				_zoom_at(mb.position, pow(1.12 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.12, UI.wheel_factor(mb)))
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				var id := node_at(mb.position)
				if mb.double_click and not id.is_empty():
					node_activated.emit(id)
					accept_event()
					return
				_drag = id
				_drag_moved = false
				_panning = id.is_empty()
			else:
				if not _drag.is_empty():
					if _drag_moved:
						nodes[_drag]["fixed"] = true
						node_moved.emit(_drag, nodes[_drag]["pos"])
					else:
						selected = _drag
						node_clicked.emit(_drag)
				_drag = ""
				_panning = false
				queue_redraw()
			accept_event()
		return
	var mm := e as InputEventMouseMotion
	if mm != null:
		if not _drag.is_empty() and nodes.has(_drag):
			nodes[_drag]["pos"] = _to_world(mm.position)
			_drag_moved = true
			_ticks = 0
			set_process(true)
			queue_redraw()
		elif _panning:
			_off += mm.relative
			queue_redraw()
		else:
			var h := node_at(mm.position)
			if h != _hover:
				_hover = h
				mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not h.is_empty() else Control.CURSOR_ARROW
				tooltip_text = str(nodes[h]["title"]) if not h.is_empty() else ""
				queue_redraw()
		return
	var mg := e as InputEventMagnifyGesture
	if mg != null:
		_zoom_at(mg.position, mg.factor)
		accept_event()
		return
	var pg := e as InputEventPanGesture
	if pg != null:
		_off -= pg.delta * 18.0
		queue_redraw()
		accept_event()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT and not _hover.is_empty():
		_hover = ""
		queue_redraw()
	elif what == NOTIFICATION_RESIZED and compact:
		fit()


func _zoom_at(at: Vector2, factor: float) -> void:
	var before := _to_world(at)
	_zoom = clampf(_zoom * factor, 0.2, 3.0)
	_off += at - _to_screen(before)
	queue_redraw()
