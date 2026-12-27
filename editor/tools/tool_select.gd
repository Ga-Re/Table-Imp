extends EdTool
## Auswahl (V): click / shift-click / box selection across kinds (filter chips), move with snapping,
## rotate + scale handles (single objects / images use their own frame, groups the bounding box),
## arrow nudge, delete, duplicate, copy / paste and z-order live in the editor (work in every tool).
## Box selection works like AutoCAD (see EdSelectBox): drag left → right = window (only items
## completely inside), right → left = crossing (everything the box touches); the items that would be
## selected are highlighted live while dragging and releasing commits exactly that set.
## ⇧ adds, ⌘/Ctrl toggles, ⇧⌘ removes, ⌥ includes locked items, ESC cancels.
## wave 10 (linking): ⌥drag on an item DUPLICATES (D11; the copies move, one undo step); moving a squad member moves its
## squad (D14); putting a character onto a mount / an attachment onto a character links it, away from its parent
## unlinks it (D15, feedback while dragging).
## wave 10 (interact): clicks — double-click and ⌘click select LOCKED items too (D10, the same in Play; unlock them in the
## menu / inspector / outliner), ⌥click (without dragging) selects a single part of a group (was ⌘click). A corner handle
## dragged past the centre mirrors the selection (D4: a single picture flips in place, several are mirrored around the
## frame's centre). interact-fix: a single selected token has corner handles too (EdTokenSize: size in half cells, past
## the centre = flip, one undo step — as in Play).
## wave 11 (fiteditor): "Align map …" (the 3-step tool, EdFit — it replaced the wave-10 "Align image" gesture) runs as a
## mode of this tool (begin_align): while it runs, the session takes the map input first (MapFitHost), this tool's own
## clicks, keys, handles and selection outline are off, ⌘Z steps back inside the session and Esc cancels it.
## A press on a floor area that is not selected yet (room region, floor shape, path, water, roof,
## map image, trace image) starts a box as well; releasing without dragging selects that area.
## Dragging an area that is already selected moves it.

const FILTER_KINDS: Array[String] = ["object", "image", "wall", "light", "sound", "token", "region", "drawing", "note", "path", "shape", "water", "roof", "label", "trace", "stair"]
## Large floor-level kinds: pressing on one of them that is not selected starts a box selection
## (a click without dragging still selects it), so a box can start anywhere inside a room.
const AREA_KINDS: Array[String] = ["region", "shape", "water", "path", "roof", "image", "trace"]

var filter: Dictionary = {}
var _mode := ""                  # "" | move | marquee | rotate | scale
var _start := Vector2.ZERO
var _cur := Vector2.ZERO
## Drags shorter than this (logical screen px) are clicks.
const CLICK_PX := 4.0
## Live highlight: full outlines up to this many items, bounding boxes up to BOX_HILITE_MAX.
const HILITE_MAX := 400
const BOX_HILITE_MAX := 5000
var WINDOW_COLOR: Color = AppTheme.INFO
var CROSSING_COLOR: Color = AppTheme.SUCCESS

var sel_box := EdSelectBox.new()
var _box_live := false            # the marquee drag passed the click threshold
var _box_dirty := true            # geometry snapshot must be rebuilt
## The index is kept between drags while nothing changed (_gen counts document / view changes);
## on big maps it is rebuilt shortly after an edit while the user is idle (warm-up), so a box drag
## does not pay for the build in its first frame.
var _gen := 0
var _built_gen := -1
var _built_doc: Dictionary = {}
var _built_sig := ""
var _build_ms := 0.0              # duration of the last build
var _warm_gen := 0
const WARM_MS := 4.0              # warm the index up in idle time once a build takes this long
const WARM_ITEMS := 3000          # … or before the first build on a map with this many items
const WARM_DELAY := 0.35
## Number of index builds (tests).
var builds := 0
var _box_mods: Dictionary = {}
var _box_key := ""                # rect + modifiers of the last query (skip identical updates)
var _box_rect := Rect2()
var _box_cross := false
var _box_mode := EdSelectBox.MODE_REPLACE
var _box_hits := PackedInt32Array()
var _box_drop: Dictionary = {}    # entry index -> true: hit that leaves the selection (toggle / remove)
var _box_area: Dictionary = {}    # area under the press point: a release without dragging selects it
var _pending_single: Dictionary = {}
var _xf: Dictionary = {}         # transform drag: {pivot, items: [{kind, id, orig, size}], a0, d0}
var _chips: Dictionary = {}
var _hover := {}
var _glow: Sprite2D
var _rot: EdTokenRotate
var _tsize: EdTokenSize           # interact-fix (D4): corner handles of the single selected token (size + flip)


func _init_tool() -> void:
	view.mouse_exited.connect(_clear_hover)
	view.visibility_changed.connect(_clear_hover)
	ed.selection_changed.connect(_clear_hover)
	_rot = EdTokenRotate.new(ed)
	_tsize = EdTokenSize.new(ed)
	for k in FILTER_KINDS:
		filter[k] = k != "trace"      # trace images are only picked on request
	# anything that can change selectable geometry invalidates the cached box index
	ed.hist.changed.connect(_invalidate_index)
	view.rebuilt.connect(_invalidate_index)
	view.item_bounds_changed.connect(func(_k: String, _i: String) -> void: _invalidate_index())
	view.token_moved.connect(func(_i: String, _a: Vector2, _b: Vector2) -> void: _invalidate_index())


func activate() -> void:
	_schedule_warm()


## A hit plus everything grouped with it (buildings, stamped prefabs). ⌥ picks the single part (D10; was ⌘).
func _expand(hit: Dictionary, m: Dictionary) -> Array:
	if mod(m, "alt"):
		return [hit]
	var g := ed.group_members(str(hit["kind"]), str(hit["id"]))
	return g if not g.is_empty() else [hit]


func pick_kinds(with_door: bool = true) -> Array:
	var out: Array = []
	for k in FILTER_KINDS:
		if bool(filter.get(k, true)):
			out.append(k)
	if with_door and out.has("wall"):
		out.push_front("door")
	return ed.pickable_kinds(out)   # scene-editor package P1: a subclass of the editor may narrow what can be picked


func hint() -> String:
	if aligning():
		return ed.fit.session.hint()
	match _mode:
		"rotate":
			return I18n.t("Rotate – snaps in 15° steps (Shift: free) · ESC cancels")
		"scale":
			return I18n.t("Scale around the centre · drag past the middle to mirror · ESC cancels")
		"move":
			var lp := ed.links.plan_text()
			return lp if not lp.is_empty() else I18n.t("Move – Shift bypasses snapping · onto a mount: ride · onto a character: attach · ESC cancels")
		"token_rot":
			return I18n.t("Turn the token – snaps in 15° steps (⇧: free) · ESC cancels")
		"token_size":
			return I18n.t("Resize the token – half-cell steps (⇧: free) · drag past the centre to flip · ESC cancels")
		"marquee":
			if _box_live:
				return I18n.t("→ window: only what is completely inside · ← crossing: everything touched · ⇧ add · ⌘ toggle · ⇧⌘ remove · ⌥ locked too · ESC cancels")
	if not ed.selected_tokens().is_empty():
		return I18n.t("Token: drag the round handle to turn it · corners: size (past the centre flips) · ⇧ + wheel: 15° · R / ⇧R: 90° · right click: actions")
	return I18n.t("Click selects · ⇧click adds · drag moves · ⌥drag duplicates · drag a box: → window, ← crossing · double-click / ⌘click selects locked items · ⌥click: one part of a group · arrows nudge · ⌘D duplicates · [ ] order")

# ---------------------------------------------------------------- transform frame

## Frame of the selection: {corners: PackedVector2Array(4), center, rot_handle} or {}.
func frame() -> Dictionary:
	if ed.sel.is_empty() or ed.sel.size() > ed.SEL_DRAW_MAX:
		return {}
	var corners := PackedVector2Array()
	if ed.sel.size() == 1 and ed.sel[0]["kind"] in ["object", "image"]:
		var it := ed.find(str(ed.sel[0]["kind"]), str(ed.sel[0]["id"]))
		if it.is_empty() or ed.is_locked(str(ed.sel[0]["kind"]), it):
			return {}
		corners = view.item_outline(str(ed.sel[0]["kind"]), str(ed.sel[0]["id"]))
		if corners.size() != 4:
			return {}
	else:
		var r := Rect2()
		var first := true
		for s in ed.sel:
			var kind := str(s["kind"])
			var it2 := ed.find(kind, str(s["id"]))
			if it2.is_empty() or ed.is_locked(kind, it2):
				continue
			var b := view.item_bounds(kind, str(s["id"]))
			if kind in ["light", "sound", "note", "stair"]:
				b = Rect2(Store.v2(it2.get("pos", [0, 0])), Vector2.ZERO)
			r = b if first else r.merge(b)
			first = false
		if first or r.size.x < 2.0 or r.size.y < 2.0:
			return {}
		if ed.sel.size() == 1 and ed.sel[0]["kind"] == "token":
			return {}
		r = r.grow(6.0 * px())
		corners = PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])
	var center := (corners[0] + corners[2]) * 0.5
	var top := (corners[0] + corners[1]) * 0.5
	var up := (top - center).normalized() if top.distance_to(center) > 0.001 else Vector2.UP
	return {"corners": corners, "center": center, "rot_handle": top + up * 24.0 * px()}


func _handle_at(p: Vector2) -> String:
	var f := frame()
	if f.is_empty():
		return ""
	var tol := 8.0 * px()
	if (f["rot_handle"] as Vector2).distance_to(p) <= tol:
		return "rotate"
	for c: Vector2 in f["corners"]:
		if c.distance_to(p) <= tol:
			return "scale"
	return ""


func _begin_transform(mode: String, p: Vector2) -> void:
	var f := frame()
	var items: Array = []
	for s in ed.sel:
		var kind := str(s["kind"])
		var it := ed.find(kind, str(s["id"]))
		if it.is_empty() or ed.is_locked(kind, it):
			continue
		var size := Vector2.ZERO
		if kind == "image":
			var n := view.get_item_node("image", str(s["id"]))
			if n != null:
				size = n.call("get_size")
		items.append({"kind": kind, "id": s["id"], "orig": it.duplicate(true), "size": size})
	if items.is_empty():
		return
	var pivot: Vector2 = f["center"]
	var corners: PackedVector2Array = f["corners"]
	var single := ed.sel.size() == 1 and str(ed.sel[0]["kind"]) in ["object", "image"]
	var frot := (corners[1] - corners[0]).angle() if single else 0.0
	var best := corners[0]
	for c: Vector2 in corners:
		if c.distance_to(p) < best.distance_to(p):
			best = c
	_xf = {"pivot": pivot, "items": items, "a0": (p - pivot).angle(), "d0": maxf(1.0, p.distance_to(pivot)),
		"corner": (best - pivot).rotated(-frot), "frot": frot, "single": single}
	_mode = mode
	ed.hist.begin(I18n.t("Rotate") if mode == "rotate" else I18n.t("Scale##verb"))
	for e: Dictionary in items:
		ed.hist.touch(str(e["kind"]), str(e["id"]))
	# performance package 2: sight waits like in a move (EdMoveFollow) — turning three player characters worked their
	# real sight out at every step (15 to 25 ms) and explored the fog along the way
	ed.follow.begin()
	ed.refresh_hint()


## Apply the running transform: value = degrees (rotate) or factor (scale). Public for tests.
## interact (D4): flip = (-1 | 1) per frame axis while scaling — a single picture flips in place (flip_h / flip_v),
## several items are mirrored around the frame's centre (EdOps.mirror_item).
func apply_transform(value: float, flip: Vector2i = Vector2i.ONE) -> void:
	if _xf.is_empty():
		return
	var pivot: Vector2 = _xf["pivot"]
	for e: Dictionary in _xf["items"]:
		var kind := str(e["kind"])
		var it := ed.find(kind, str(e["id"]))
		if it.is_empty():
			continue
		var orig: Dictionary = e["orig"]
		for key: String in orig:
			var v: Variant = orig[key]
			it[key] = v.duplicate(true) if (v is Array or v is Dictionary) else v
		if _mode == "rotate":
			EdOps.rotate_item(kind, it, pivot, value, e["size"])
			# mapgap (wave 8): a background turned by hand is placed freely ("Grid follows image" / "Image follows
			# grid" / "Stretch" would undo the turn; the Map tab offers them again at right angles)
			if kind == "image" and str(it.get("fit", "free")) != "free" and not is_zero_approx(fposmod(value, 360.0)):
				it["fit"] = "free"
		else:
			EdOps.scale_item(kind, it, pivot, value, e["size"])
			if flip != Vector2i.ONE:
				if bool(_xf.get("single", false)):
					if flip.x < 0:
						it["flip_h"] = not bool(orig.get("flip_h", false))
					if flip.y < 0:
						it["flip_v"] = not bool(orig.get("flip_v", false))
				else:
					EdOps.mirror_item(kind, it, pivot, flip, e["size"])
	if flip == _xf.get("flip", Vector2i.ONE):
		ed.notify_moved(_xf["items"])
	else:
		_xf["flip"] = flip
		ed.notify_items(_xf["items"])


## apply_transform() for mouse steps: steps that alone are dearer than a frame (EdMoveFollow.DEAR_MS) are spaced out
## (MapEditorView.live_ready); the last one is applied at the latest on release. Performance package 2: cheaper steps
## are all shown — the frame and its handles stand on the items, so a step left out is a frame that does not follow.
## Sight is not part of the step: it is held from the start of the gesture (_begin_transform) and follows as a look
## ahead with its own pacing (EdMoveFollow.look: shown, nothing explored); the real sight comes with the end.
func _live_transform(value: float, flip: Vector2i = Vector2i.ONE) -> void:
	if not ed.live_ready():
		_xf["pending"] = [value, flip]
		return
	_xf.erase("pending")
	ed.follow.hold()
	var t := Time.get_ticks_usec()
	apply_transform(value, flip)
	view.flush_updates()
	ed._pace_live(t, EdMoveFollow.DEAR_MS)
	ed.follow.look()


## interact (D4): uniform factor + flip of a scale-handle drag at `p` against the grabbed corner (frame axes).
func scale_of(p: Vector2) -> Dictionary:
	var l := (p - (_xf["pivot"] as Vector2)).rotated(-float(_xf.get("frot", 0.0)))
	var c: Vector2 = _xf.get("corner", Vector2.ONE)
	var den := maxf(0.0001, c.x * c.x + c.y * c.y)
	var f := (absf(l.x) * absf(c.x) + absf(l.y) * absf(c.y)) / den
	var fx := -1 if (l.x * c.x < 0.0 and absf(c.x) > 0.001) else 1
	var fy := -1 if (l.y * c.y < 0.0 and absf(c.y) > 0.001) else 1
	return {"f": clampf(f, 0.02, 50.0), "flip": Vector2i(fx, fy)}


## Start a rotate / scale gesture programmatically (tests): pivot = selection frame center.
func begin_transform(mode: String, p: Vector2) -> bool:
	if frame().is_empty():
		return false
	_begin_transform(mode, p)
	return not _xf.is_empty()


func end_transform() -> void:
	if _mode in ["rotate", "scale"]:
		if _xf.has("pending"):
			apply_transform(float(_xf["pending"][0]), _xf["pending"][1])
		_mode = ""
		_xf = {}
		ed.hist.commit()
		ed.follow.end()   # sight is real again, once, where the items stand now
		ed.refresh_hint()

# ---------------------------------------------------------------- wave 11 (fiteditor): "Align map …"

## Start "Align map …" (the 3-step tool, EdFit) on a map object or map image. Refusals / the pre-start question are
## EdFit's (begin). True = started or asking.
func begin_align(kind: String, id: String) -> bool:
	return ed.fit.begin(kind, id)


## Cancel a running alignment (everything comes back).
func end_align() -> void:
	ed.fit.cancel()


## An alignment session runs (its input goes first; this tool stays quiet).
func aligning() -> bool:
	return ed.fit != null and ed.fit.running()


func _build_align_options(box: VBoxContainer) -> void:
	opt_title(box, I18n.t("Align map"))
	opt_note(box, I18n.t("1 Offset: drag the picture until one of its grid crossings sits under the crosshair. 2 Size: drag until the picture's cell matches the highlighted map cell (or use “Two crossings”). 3 Refine: pull a handle far from the crosshair onto the picture's own crossing – X and Y are corrected separately."))
	opt_note(box, I18n.t("⌘ held: fine · arrow keys: 1 px (⇧ 10 px) · ⌥ + wheel: loupe zoom · Enter: next / done · ⌘Z: one step back · Esc: cancel. The whole alignment is ONE undo step."))
	box.add_child(UI.flow([
		UI.primary(I18n.t("Done"), "check", func() -> void: ed.fit.done()),
		UI.button(I18n.t("Cancel"), "x", func() -> void: ed.fit.cancel(), "", "Esc"),
	], 6))

# ---------------------------------------------------------------- input

func on_press(p: Vector2, m: Dictionary) -> void:
	_clear_hover()
	_start = p
	_cur = p
	_pending_single = {}
	if aligning():   # wave 11: the alignment session has the map input (MapFitHost); nothing else happens here
		return
	end_transform()   # a rotate / scale whose release was lost ends where it stands (undo step closed, sight let go)
	if _rot.press(p):
		_mode = "token_rot"
		ed.refresh_hint()
		return
	if _tsize.press(p):   # interact-fix (D4): token corner = size, past the centre = flip (as in Play)
		_mode = "token_size"
		ed.refresh_hint()
		return
	var handle := _handle_at(p)
	if not handle.is_empty():
		_begin_transform(handle, p)
		return
	# interact (D10): double-click / ⌘click reach locked items (the box keeps ⌥ = include locked)
	var hits := _hits_at(p, m)
	if hits.is_empty() or is_background(hits):
		# box selection; the selection only changes on release (ESC keeps it as it was)
		_mode = "marquee"
		_box_live = false
		_box_dirty = not index_fresh()
		_box_mods = m
		_box_key = ""
		_box_area = hits[0] if not hits.is_empty() else {}
		return
	var top: Dictionary = hits[0]
	if mod(m, "shift"):
		_shift_click(top, m)
		return
	var selected_hit := {}
	for h in hits:
		if ed.is_selected(str(h["kind"]), str(h["id"])):
			selected_hit = h
			break
	var alt := mod(m, "alt")
	if alt and not selected_hit.is_empty():
		# wave 10 (linking, D11): ⌥ on the selection — a drag duplicates it, a click (no drag) selects the single part
		_pending_single = top
	elif selected_hit.is_empty() or mod(m, "cmd"):
		ed.select(_expand(top, m))
	elif (ed.sel.size() > 1 or selected_hit != top) and ed.group_members(str(top["kind"]), str(top["id"])).is_empty():
		_pending_single = top
	if mod(m, "double"):
		ed.focus_inspector()
		return
	if ed.begin_move(p, alt):   # ⌥drag = duplicate (D11)
		_mode = "move"


## Picks whose overlay is switched off (walls, doors, lights, sounds, notes, regions) are dropped:
## what is invisible on the map cannot be clicked or boxed by accident.
func visible_hits(hits: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for h in hits:
		var kind := str(h["kind"])
		var item := ed.find("wall", str(h["id"])) if kind == "wall" else {}
		if EdSelectBox.gizmo_visible(view, kind, item):
			out.append(h)
	return out


func _hits_at(p: Vector2, m: Dictionary, first := false) -> Array[Dictionary]:
	var kinds := pick_kinds()
	if kinds.is_empty():
		return [] # MapView treats an empty filter as "all".
	var opts := {"include_locked": mod(m, "double") or mod(m, "cmd"), "first_only": first}
	var hits := view.pick(p, kinds, opts)
	var shown := visible_hits(hits)
	if first and not hits.is_empty() and shown.is_empty():
		return _hits_at(p, m) # an invisible gizmo may cover the actual target
	return shown


func _clear_hover() -> void:
	if _hover.is_empty():
		return
	_hover = {}
	if is_instance_valid(_glow):
		_glow.hide()
		_glow.texture = null
	redraw()


func _preview_hit(p: Vector2, m: Dictionary) -> void:
	var hits := _hits_at(p, m, true)
	if hits.is_empty():
		_clear_hover()
		return
	if hits[0] == _hover:
		return
	_clear_hover()
	var kind := str(hits[0].kind)
	var key := str(hits[0].id)
	if kind in AREA_KINDS or ed.is_selected(kind, key):
		return
	_hover = hits[0]
	var obj := view.get_item_node(kind, key) as MapObject
	if obj != null and obj.art_texture() != null:
		if _glow == null:
			_glow = Sprite2D.new()
			_glow.visibility_layer = MapView.LAYER_GM
			var mat := ShaderMaterial.new()
			mat.shader = preload("res://editor/hover.gdshader")
			_glow.material = mat
			_glow.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			view.overlay.add_child(_glow)
		_glow.texture = obj.art_texture()
		_glow.transform = obj.transform.scaled_local(obj.get_local_bounds().size / _glow.texture.get_size())
		_glow.show()
	redraw()


func _draw_hover(ci: MapDrawNode) -> void:
	if _hover.is_empty() or (_glow != null and _glow.visible):
		return
	var kind := str(_hover.kind)
	var key := str(_hover.id)
	var line := view.item_outline(kind, key)
	if kind in ["wall", "door"]:
		var wall := ed.find("wall", key)
		line = EdOps.pts(wall)
		if line.size() > 2 and bool(wall.get("closed", false)):
			line.append(line[0])
	elif kind in ["light", "note", "sound"]:
		line = MapGeo.circle_polygon(Store.v2(ed.find(kind, key).get("pos")), 15.0 * px(), 32)
		line.append(line[0])
	elif line.size() > 2:
		line.append(line[0])
	if line.size() >= 2:
		ci.draw_polyline(line, Color(AppTheme.ACCENT, 0.44), 6.0 * px(), true)
		ci.draw_polyline(line, Color.WHITE, 1.6 * px(), true)


## Only floor areas under the cursor and none of them is selected: the press starts a box.
func is_background(hits: Array) -> bool:
	for h: Dictionary in hits:
		if not str(h["kind"]) in AREA_KINDS or ed.is_selected(str(h["kind"]), str(h["id"])):
			return false
	return true


func _shift_click(top: Dictionary, m: Dictionary) -> void:
	if ed.is_selected(str(top["kind"]), str(top["id"])):
		for g: Dictionary in _expand(top, m):
			ed.deselect(str(g["kind"]), str(g["id"]))
	else:
		ed.select(_expand(top, m), true)


func on_move(p: Vector2, m: Dictionary) -> void:
	_cur = p
	if aligning():
		return
	match _mode:
		"move":
			var was := ed.move_started()
			ed.update_move(p, m)
			if was != ed.move_started():
				ed.refresh_hint()
		"marquee":
			_box_mods = m
			update_box(p)
			redraw()
		"rotate":
			var pivot: Vector2 = _xf["pivot"]
			var deg := rad_to_deg(angle_difference(float(_xf["a0"]), (p - pivot).angle()))
			if ed.snap_on and not mod(m, "shift"):
				deg = snappedf(deg, 15.0)
			_live_transform(deg)
			redraw()
		"scale":
			var sf := scale_of(p)
			_live_transform(float(sf["f"]), sf["flip"])
			redraw()
		"token_rot":
			_rot.drag(p, m)
		"token_size":
			_tsize.drag(p, m)
		_:
			var h := _handle_at(p)
			if _rot.hit(p):
				h = "rotate"
			elif _tsize.hit(p):
				h = "scale"
			if h.is_empty() and not view.is_player_preview() and not view.pan_mode:
				_preview_hit(p, m)
			else:
				_clear_hover()
			view.mouse_default_cursor_shape = Control.CURSOR_CROSS if h == "rotate" else (Control.CURSOR_FDIAGSIZE if h == "scale" else Control.CURSOR_ARROW)


func on_release(p: Vector2, m: Dictionary) -> void:
	if aligning():
		return
	match _mode:
		"move":
			_mode = ""
			var moved := ed.end_move(true)
			if not moved and not _pending_single.is_empty():
				ed.select([_pending_single])
		"marquee":
			_box_mods = m
			update_box(p)
			_mode = ""
			if _box_live:
				ed.select(box_preview())
			elif not _box_area.is_empty():
				# click on a floor area (room, floor shape, map image …): select it like any item
				if mod(m, "shift"):
					_shift_click(_box_area, m)
				else:
					ed.select(_expand(_box_area, m))
			elif EdSelectBox.mode_of(m) == EdSelectBox.MODE_REPLACE:
				ed.clear_selection()       # plain click on empty space
			_reset_box()
		"rotate", "scale":
			end_transform()
		"token_rot":
			_mode = ""
			_rot.release()
		"token_size":
			_mode = ""
			_tsize.release()
	_pending_single = {}
	ed.refresh_hint()


func cancel() -> bool:
	_clear_hover()
	if aligning():
		ed.fit.cancel()
		return true
	match _mode:
		"move":
			_mode = ""
			ed.end_move(false)
			return true
		"marquee":
			_mode = ""
			_reset_box()
			ed.refresh_hint()
			return true
		"rotate", "scale":
			_mode = ""
			_xf = {}
			ed.hist.rollback()
			ed.follow.end()   # taken back: the sight of before, nothing explored
			return true
		"token_rot":
			_mode = ""
			return _rot.cancel()
		"token_size":
			_mode = ""
			ed.refresh_hint()
			return _tsize.cancel()
	return false


## wave 11: ⌘Z inside an alignment = one step back of the session (MapEditorView.undo routes there first, too).
func undo_step() -> bool:
	if aligning():
		ed.fit.step_back()
		return true
	return false


## wave 11: redo / ⌘Z never end a running alignment (it is ONE undo step).
func cancel_gesture() -> bool:
	if aligning():
		return true
	return cancel()


## wave 11: no context menu while aligning.
func on_right_click(_p: Vector2, _m: Dictionary) -> bool:
	return aligning()


func on_key(e: InputEventKey, m: Dictionary) -> bool:
	# wave 11: while aligning, keys the session did not take (letters = tool shortcuts, Delete, ⌘D …) are swallowed
	if aligning():
		return true
	# modifier pressed during a box drag: the preview follows at once
	if _mode == "marquee" and _box_live and e.keycode in [KEY_SHIFT, KEY_META, KEY_CTRL, KEY_ALT]:
		_box_mods = m
		update_box(_cur)
		redraw()
		return true
	if mod(m, "cmd") and e.keycode == KEY_A:
		ed.select_all(pick_kinds(false))
		return true
	if e.keycode == KEY_ENTER or e.keycode == KEY_KP_ENTER:
		if not ed.sel.is_empty():
			ed.focus_inspector()
			return true
	# R / ⇧R turns the selected tokens by 90° (otherwise R is the room tool)
	if e.keycode == KEY_R and not mod(m, "cmd") and not e.echo:
		var toks := ed.selected_tokens()
		if not toks.is_empty():
			ed.rotate_tokens(toks, -90.0 if mod(m, "shift") else 90.0)
			return true
	return false


## ⇧ + wheel over the map turns the selected tokens by 15°.
func on_wheel(dir: int, m: Dictionary) -> bool:
	if aligning():
		return false
	var toks := ed.selected_tokens()
	if toks.is_empty() or not mod(m, "shift"):
		return false
	ed.rotate_tokens(toks, 15.0 * dir, true, "wheel-rotate")
	return true


func on_doc_changed() -> void:
	_invalidate_index()


func _invalidate_index() -> void:
	_clear_hover()
	_gen += 1
	_box_dirty = true
	_schedule_warm()


## The cached box index still matches the document, the view and the tool's filter. Only big
## maps keep it between drags (a build there costs more than WARM_MS); small maps rebuild per drag.
func index_fresh() -> bool:
	return _build_ms >= WARM_MS and _built_gen == _gen and is_same(_built_doc, ed.doc) and _built_sig == _index_sig()


# Cheap fingerprint of everything else the index depends on: kind filter, overlay switches,
# layer visibility / locks and the item counts (a safety net for changes without history).
func _index_sig() -> String:
	var kinds := pick_kinds(false)
	if kinds.has("trace"):
		return str(Time.get_ticks_usec())       # trace visibility is view state: never cache
	var parts: Array = [kinds, view.gizmos]
	for l: Variant in ed.doc.get("layers", []):
		if l is Dictionary:
			parts.append("%s:%s:%s" % [l.get("id", ""), l.get("visible", true), l.get("locked", false)])
	for k: String in kinds:
		parts.append(ed.arr(k).size())
	return str(parts)


func _item_count() -> int:
	var n := 0
	for k: String in pick_kinds(false):
		n += ed.arr(k).size()
	return n


func _build_index(alt: bool) -> void:
	var t0 := Time.get_ticks_usec()
	sel_box.build(ed, pick_kinds(false), alt, UI.s(11) * view.get_px_size())
	_build_ms = (Time.get_ticks_usec() - t0) / 1000.0
	builds += 1
	_built_gen = _gen
	_built_doc = ed.doc
	_built_sig = _index_sig()
	_box_dirty = false
	_box_key = ""


# Big maps: rebuild the index once the user paused after an edit (debounced), not in the first
# frame of the next box drag. Small maps build on demand (cheaper than a frame).
func _schedule_warm() -> void:
	if ed.tool != self or not ed.is_inside_tree() or ed.doc.is_empty():
		return
	if _build_ms < WARM_MS and _item_count() < WARM_ITEMS:
		return
	_warm_gen += 1
	var g := _warm_gen
	ed.get_tree().create_timer(WARM_DELAY).timeout.connect(func() -> void:
		if is_instance_valid(ed) and g == _warm_gen and ed.tool == self and _mode.is_empty() and not ed.doc.is_empty() and not index_fresh():
			_build_index(false))


## The view panned or zoomed (trackpad pan, middle / right drag, wheel, pinch): these gestures
## send no mouse motion, so the running box is re-evaluated for the cursor's new map position.
## Called by the editor's view_changed handler with the cursor in map space.
func on_view_changed(cursor_map: Vector2) -> void:
	_clear_hover()
	if _mode != "marquee":
		return
	update_box(cursor_map)
	redraw()


func deactivate() -> void:
	cancel()
	view.mouse_default_cursor_shape = Control.CURSOR_ARROW

# ---------------------------------------------------------------- drawing / options

func draw(ci: MapDrawNode) -> void:
	if aligning():
		return   # the session draws its own gizmo on the tool layer (never in the loupe, never on the TV)
	_draw_hover(ci)
	_rot.draw(ci)
	if _mode != "token_rot":
		_tsize.draw(ci)
	if _mode == "marquee":
		if _box_live:
			_draw_box(ci)
		return
	var f := frame()
	if f.is_empty():
		return
	var c: PackedVector2Array = f["corners"]
	if ed.sel.size() > 1 or not ed.sel[0]["kind"] in ["object", "image"]:
		for i in 4:
			draw_dashed(ci, c[i], c[(i + 1) % 4], Color(AppTheme.ACCENT, 0.7), 1.2)
	var top := (c[0] + c[1]) * 0.5
	ci.draw_line(top, f["rot_handle"], Color(AppTheme.ACCENT, 0.8), 1.2 * px(), true)
	draw_handle(ci, f["rot_handle"], AppTheme.ACCENT, 5.5)
	for q in c:
		draw_handle(ci, q, Color.WHITE, 4.5, true)


func build_options(box: VBoxContainer) -> void:
	if aligning():
		_build_align_options(box)
		return
	opt_title(box, I18n.t("Selectable kinds"))
	var flow := UI.flow([], 4)
	_chips.clear()
	for k in FILTER_KINDS:
		var kind := k
		var chip := UI.chip(EdOps.kind_plural(k), bool(filter[k]), func(on: bool) -> void: filter[kind] = on)
		_chips[k] = chip
		flow.add_child(chip)
	box.add_child(flow)
	box.add_child(UI.hbox([
		UI.button(I18n.t("All"), "", func() -> void: _set_all(true), "Flat", I18n.t("Make all kinds selectable")),
		UI.button(I18n.t("None"), "", func() -> void: _set_all(false), "Flat"),
		UI.spacer(),
		UI.button(I18n.t("Select all"), "", func() -> void: ed.select_all(pick_kinds(false)), "", "⌘A"),
	], 4))
	opt_title(box, I18n.t("Selection"))
	box.add_child(UI.flow([
		UI.button(I18n.t("Duplicate"), "copy", ed.duplicate_selection, "", "⌘D"),
		UI.button(I18n.t("Delete"), "trash-2", ed.delete_selection, "", I18n.t("Del")),
		UI.button(I18n.t("Bring forward"), "arrow-up", func() -> void: ed.reorder_selection(true), "", "]"),
		UI.button(I18n.t("Send backward"), "arrow-down", func() -> void: ed.reorder_selection(false), "", "["),
		UI.button(I18n.t("Lock"), "lock", func() -> void: ed.set_locked_selection(true)),
		UI.button(I18n.t("Unlock"), "lock-open", func() -> void: ed.set_locked_selection(false)),
		UI.button(I18n.t("Properties"), "sliders-horizontal", ed.focus_inspector, "", I18n.t("Double click / Enter")),
		UI.button(I18n.t("Group"), "group", func() -> void: ed.group_selection(true), "", "⌘G"),
		UI.button(I18n.t("Ungroup"), "ungroup", func() -> void: ed.group_selection(false), "", "⇧⌘G"),
		UI.button(I18n.t("Save as prefab …"), "package", func() -> void: ed.set_tool("prefab")),
	], 6))
	opt_title(box, I18n.t("Move to layer"))
	var lay := UI.option(ed.layer_items(), ed.current_layer)
	lay.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# long "layer › sub-layer" names end in "…" instead of widening the side panel
	lay.fit_to_longest_item = false
	lay.clip_text = true
	lay.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	lay.custom_minimum_size.x = UI.s(120)
	box.add_child(UI.hbox([lay, UI.button(I18n.t("Move"), "layers", func() -> void: ed.move_selection_to_layer(str(UI.option_value(lay))))], 6))
	opt_note(box, I18n.t("Locked items (e.g. map images) can be selected with a double-click or ⌘click; ⌥click selects a single part of a group, ⌥drag duplicates. Walls are edited point by point with the wall tool."))
	opt_note(box, I18n.t("Box selection: drag from left to right to select only what lies completely inside the box (window, blue). Drag from right to left to select everything the box touches (crossing, green). ⇧ adds, ⌘ toggles, ⇧⌘ removes, ⌥ includes locked items."))
	opt_note(box, I18n.t("A box can also start on a floor area that is not selected (room, floor shape, path, water, roof, map image): a click selects the area, dragging draws the box. Drag a selected area to move it."))


func _set_all(on: bool) -> void:
	for k in FILTER_KINDS:
		filter[k] = on
		if _chips.has(k) and is_instance_valid(_chips[k]):
			(_chips[k] as Button).set_pressed_no_signal(on)

# ---------------------------------------------------------------- box selection (AutoCAD window / crossing)

## Update the live box selection for the cursor at `p` (modifiers from the last event). Public for
## tests; the editor calls it once per frame at most (motion is throttled).
func update_box(p: Vector2) -> void:
	_cur = p
	if not _box_live:
		if _start.distance_to(p) <= CLICK_PX * px():
			return
		_box_live = true
		ed.refresh_hint()
	var alt := mod(_box_mods, "alt")
	# icon radius changes with the zoom: applied at query time, no index rebuild
	var icon_r := UI.s(11) * view.get_px_size()
	if _box_dirty or alt != sel_box.include_locked:
		_build_index(alt)
	sel_box.set_icon_radius(icon_r)
	var mode := EdSelectBox.mode_of(_box_mods)
	var r := Rect2(_start, Vector2.ZERO).expand(p)
	var key := "%s|%s|%s|%s" % [r, mode, alt, icon_r]
	if key == _box_key:
		return
	_box_key = key
	_box_rect = r
	_box_cross = EdSelectBox.is_crossing(_start, p)
	_box_mode = mode
	_box_hits = sel_box.query(r, _box_cross)
	# the preview needs only the hit indices (+ which of them leave the selection); the combined
	# selection is built once on release (box_preview)
	_box_drop.clear()
	if mode == EdSelectBox.MODE_REMOVE or mode == EdSelectBox.MODE_TOGGLE:
		for i in _box_hits:
			if ed.is_selected(sel_box.kind_of(i), sel_box.id_of(i)):
				_box_drop[i] = true


## The selection a release would commit now ([] while the drag is still a click).
func box_preview() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not _box_live:
		return out
	var hit_list: Array = []
	hit_list.resize(_box_hits.size())
	for j in _box_hits.size():
		hit_list[j] = sel_box.entry(_box_hits[j])
	return EdSelectBox.combine(ed.sel, hit_list, _box_mode)


## The items the box currently touches / contains (before the modifiers are applied).
func box_hits() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _box_live:
		for i in _box_hits:
			out.append(sel_box.entry(i))
	return out


func box_is_crossing() -> bool:
	return _box_live and _box_cross


## While a replacing box drag runs, the old selection is hidden (the preview shows the new one).
func hides_selection() -> bool:
	if aligning():
		return true   # wave 11: the selection outline would show k× thick in the loupe
	return _mode == "marquee" and _box_live and _box_mode == EdSelectBox.MODE_REPLACE


func _reset_box() -> void:
	_box_live = false
	_box_key = ""
	_box_hits = PackedInt32Array()
	_box_drop.clear()
	_box_area = {}


func _draw_box(ci: MapDrawNode) -> void:
	var k := px()
	var col := CROSSING_COLOR if _box_cross else WINDOW_COLOR
	var n := _box_hits.size()
	if n <= HILITE_MAX:
		for i in _box_hits:
			_draw_hit(ci, i, AppTheme.DANGER if _box_drop.has(i) else col, k)
	elif n <= BOX_HILITE_MAX:
		for i in _box_hits:
			var b: Rect2 = sel_box.entry_shape(i)["bounds"]
			ci.draw_rect(b, Color(AppTheme.DANGER if _box_drop.has(i) else col, 0.85), false, 1.2 * k)
	var r := _box_rect
	ci.draw_rect(r, Color(col, 0.10))
	if _box_cross:
		draw_dashed_rect(ci, r, col, 1.5)
	else:
		ci.draw_rect(r, col, false, 1.5 * k)
	var txt := I18n.t("Crossing##selection") if _box_cross else I18n.t("Window##selection")
	match _box_mode:
		EdSelectBox.MODE_ADD:
			txt = "+ " + txt
		EdSelectBox.MODE_TOGGLE:
			txt = "± " + txt
		EdSelectBox.MODE_REMOVE:
			txt = "− " + txt
	draw_label(ci, _cur, "%s · %d" % [txt, n], col.lightened(0.25), Vector2(14, 10))


# Hover-style highlight of one item the box would select: soft halo + thin line in the box colour
# (the committed selection is drawn in the accent colour instead).
func _draw_hit(ci: MapDrawNode, i: int, col: Color, k: float) -> void:
	var sh := sel_box.entry_shape(i)
	var pts: PackedVector2Array = sh["points"]
	var pad: float = sh["pad"]
	var halo := Color(col, 0.30)
	match int(sh["type"]):
		MapHit.CIRCLE:
			var rr := pad + 3.0 * k
			ci.draw_arc(pts[0], rr, 0.0, TAU, 40, halo, 6.0 * k, true)
			ci.draw_arc(pts[0], rr, 0.0, TAU, 40, col, 1.6 * k, true)
		MapHit.BOX:
			var b: Rect2 = sh["bounds"]
			ci.draw_rect(b.grow(2.0 * k), halo, false, 6.0 * k)
			ci.draw_rect(b.grow(2.0 * k), col, false, 1.6 * k)
		_:
			if pts.size() < 2:
				if pts.size() == 1:
					ci.draw_circle(pts[0], 5.0 * k, col)
				return
			var pl := pts
			if int(sh["type"]) != MapHit.POLYLINE and pts.size() > 2:
				pl = pts.duplicate()
				pl.append(pts[0])
			ci.draw_polyline(pl, halo, maxf(6.0 * k, pad * 2.0) if int(sh["type"]) != MapHit.POLYGON else 6.0 * k, true)
			ci.draw_polyline(pl, col, 1.6 * k, true)
