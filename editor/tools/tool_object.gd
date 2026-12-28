extends EdTool
## Objekt (O): stamp image or composite assets. Pick an asset in the "Assets" tab (or drag it
## onto the map); a ghost follows the cursor. Click stamps, holding the button scatters with
## random rotation / scale. ⌥+wheel rotates, ⇧+wheel scales, H flips. Without an armed asset the
## tool selects and moves existing objects.

var mixed := false
var encounter := {}
var _choices: VBoxContainer
var asset_id := ""
var template: Dictionary = {}
var rand_rot := 0.0               # ± degrees
var rand_scale := 0.0             # ± fraction (0.2 = 80 % … 120 %)
var scatter := false
var spacing := 1.0                # cells between scattered stamps
var _ghost: MapObject
var _ghost_data: Dictionary = {}
var _down := false
var _press := Vector2.ZERO
var _moving := false
var _last := Vector2.ZERO
var _pos := Vector2.ZERO
var _next_rot := 0.0
var _next_scale := 1.0
var _form: EdForm
var _head: Label
var _thumb: TextureRect
var _name: Label
var _rng := RandomNumberGenerator.new()


func _init_tool() -> void:
	template = {"layer": "", "rotation": 0.0, "scale": 1.0, "flip_h": false, "flip_v": false, "tint": "#ffffff", "opacity": 1.0, "blocks_light": false, "gm_only": false}
	_rng.randomize()


func hint() -> String:
	if asset_id.is_empty():
		return I18n.t("Choose an asset in the Assets tab or drag one onto the map · without an asset: click selects / moves objects")
	if scatter:
		return I18n.t("Click to stamp · hold to scatter · ⌥wheel rotates · ⇧wheel scales · H flips · ⇧ without snapping · ESC puts the stamp away")
	return I18n.t("Click to stamp · drag to rotate · ⌥wheel rotates · ⇧wheel scales · H flips · ⇧ without snapping · ESC puts the stamp away")


func activate() -> void:
	ed.fix_layer(template, "object")
	_roll()
	_update_ghost()


func deactivate() -> void:
	cancel_gesture()
	_free_ghost()


func accept_asset(item: Dictionary) -> bool:
	if not str(item.get("kind", "")) in ["image", "composite"]:
		return false
	_free_ghost()
	encounter = {}
	mixed = false
	asset_id = str(item.get("id", ""))
	ed.clear_selection()
	_roll()
	_update_ghost()
	_update_asset_ui()
	return true


func choose_variant(id: String, randomize_form: bool) -> void:
	_free_ghost()
	encounter = {}
	mixed = randomize_form
	asset_id = Library.organizer.next_variant(id) if mixed else id
	_roll()
	_update_ghost()
	_update_asset_ui()


func arm_set(data: Dictionary) -> void:
	scatter = false
	choose_variant(data.items.front().id, false)
	encounter = data.duplicate(true)
	_update_asset_ui()
	_update_ghost()


func _roll() -> void:
	if mixed:
		_next_rot = _rng.randf_range(-180, 180)
		_next_scale = _rng.randf_range(0.85, 1.15)
		return
	_next_rot = _rng.randf_range(-rand_rot, rand_rot) if rand_rot > 0.0 else 0.0
	_next_scale = 1.0 + _rng.randf_range(-rand_scale, rand_scale) if rand_scale > 0.0 else 1.0


func _make(p: Vector2) -> Dictionary:
	var o := Model.map_object(asset_id)
	for k: String in template:
		o[k] = template[k]
	ed.fix_layer(o, "object")
	# wave 10 (assets): the asset's defaults (visible, locked, rotation, label) are copied in; the tool's own settings
	# (rotation, GM only) come on top for this session
	var item := Library.get_item(asset_id)
	var base_rot := 0.0
	if not item.is_empty():
		var d := LibDefaults.of(item)
		base_rot = float(d["rotation"])
		o["gm_only"] = bool(template.get("gm_only", false)) or not bool(d["visible"])
		o["locked"] = bool(d["locked"]) if LibDefaults.raw(item).has("locked") else false
		o["label"] = LibDefaults.label_text(item, d)
		o["size_v"] = LibDefaults.SIZE_V
	o["rotation"] = wrapf(base_rot + Store.f(template["rotation"]) + _next_rot, -180.0, 180.0)
	o["scale"] = maxf(0.05, Store.f(template["scale"], 1.0) * _next_scale)
	o["pos"] = Store.arr(p)
	return o


## Stamp one object at p (inside the open transaction, if any). Returns its id.
func stamp(p: Vector2, angle: float = INF) -> String:
	if asset_id.is_empty():
		return ""
	if not encounter.is_empty():
		var placed := LibEncounter.stamp(ed, encounter, p, angle)
		_update_ghost()
		return placed
	var o := _make(p)
	if is_finite(angle):
		o.rotation = angle
	ed.add_items(I18n.t("Place object"), [{"kind": "object", "item": o}], false)
	if mixed:
		asset_id = Library.organizer.next_variant(asset_id)
		_update_asset_ui()
	_roll()
	_update_ghost()
	return str(o["id"])


func place_at(p: Vector2) -> String:
	var id := stamp(ed.snap(p))
	if not id.is_empty():
		ed.select([{"kind": "object", "id": id}])
	return id

# ---------------------------------------------------------------- ghost

func _free_ghost() -> void:
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.queue_free()
	_ghost = null


func _update_ghost() -> void:
	if asset_id.is_empty() or ed.tool != self:
		_free_ghost()
		return
	if not encounter.is_empty():
		_free_ghost()
		_ghost = LibEncounter.ghost(ed, encounter, _pos)
		return
	_ghost_data = _make(_pos)
	_ghost_data["opacity"] = Store.f(_ghost_data.get("opacity", 1.0), 1.0) * 0.6
	_ghost_data["blocks_light"] = false
	_ghost_data["gm_only"] = false
	if _ghost == null or not is_instance_valid(_ghost):
		_ghost = MapObject.new()
		view.overlay.add_child(_ghost)
		view.overlay.move_child(_ghost, 0)
	_ghost.setup(_ghost_data, cell())
	if _ghost.composite != null:
		for l in _ghost.composite.lights:
			l.set_forced_off(true)

# ---------------------------------------------------------------- input

func on_press(p: Vector2, m: Dictionary) -> void:
	if asset_id.is_empty():
		var hit := view.pick_first(p, ["object"])
		if hit.is_empty():
			ed.clear_selection()
		else:
			if mod(m, "shift"):
				ed.select([hit], true)
			elif not ed.is_selected("object", str(hit["id"])):
				ed.select([hit])
			_moving = ed.begin_move(p)
			if mod(m, "double"):
				ed.focus_inspector()
		return
	_down = true
	_pos = ed.snap(p, m)
	ed.hist.begin(I18n.t("Scatter objects") if scatter else I18n.t("Place object"))
	_press = p
	if scatter:
		stamp(_pos)
	else:
		_update_ghost()
	_last = _pos


func on_move(p: Vector2, m: Dictionary) -> void:
	if _moving:
		ed.update_move(p, m)
		return
	if asset_id.is_empty():
		return
	if _down and not scatter:
		if p.distance_to(_press) > 5.0 * px() and is_instance_valid(_ghost):
			_ghost.rotation_degrees = rad_to_deg((p - _press).angle())
			redraw()
		return
	_pos = ed.snap(p, m) if not (scatter and _down) else p
	if _down and scatter and p.distance_to(_last) >= maxf(0.1, spacing) * cell():
		var jitter := Vector2(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0)) * spacing * cell() * 0.2
		stamp(p + jitter)
		_last = p
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.position = _pos
	else:
		_update_ghost()
	redraw()


func on_release(p: Vector2, _m: Dictionary) -> void:
	if _moving:
		_moving = false
		ed.end_move(true)
	elif _down:
		_down = false
		if not scatter:
			var angle := rad_to_deg((p - _press).angle()) if p.distance_to(_press) > 5.0 * px() else INF
			stamp(_last, angle)
		ed.hist.commit()


func on_wheel(dir: int, m: Dictionary) -> bool:
	if asset_id.is_empty():
		return false
	if mod(m, "alt"):
		template["rotation"] = wrapf(snappedf(Store.f(template["rotation"]) + dir * 15.0, 15.0), -180.0, 180.0)
	else:
		template["scale"] = clampf(snappedf(Store.f(template["scale"], 1.0) * (1.1 if dir > 0 else 1.0 / 1.1), 0.01), 0.05, 50.0)
	_update_ghost()
	_refresh()
	return true


func on_key(e: InputEventKey, m: Dictionary) -> bool:
	if asset_id.is_empty() or mod(m, "cmd"):
		return false
	match e.keycode:
		KEY_H:
			template["flip_h"] = not bool(template["flip_h"])
		KEY_Q:
			template["rotation"] = wrapf(Store.f(template["rotation"]) - 15.0, -180.0, 180.0)
		KEY_E:
			template["rotation"] = wrapf(Store.f(template["rotation"]) + 15.0, -180.0, 180.0)
		_:
			return false
	_update_ghost()
	_refresh()
	return true


func cancel_gesture() -> bool:
	if _moving:
		_moving = false
		ed.end_move(false)
		return true
	if _down:
		_down = false
		ed.hist.rollback()
		return true
	return false


func cancel() -> bool:
	if cancel_gesture():
		return true
	if not asset_id.is_empty():
		asset_id = ""
		_free_ghost()
		_update_asset_ui()
		ed.refresh_hint()
		return true
	return false


func draw(ci: MapDrawNode) -> void:
	# footprint of the stamp: keeps the ghost findable in dark parts of the map
	if asset_id.is_empty() or _ghost == null or not is_instance_valid(_ghost) or _moving:
		return
	if not encounter.is_empty():
		return
	var c := _ghost.get_corners()
	if c.size() == 4:
		for i in 4:
			draw_dashed(ci, c[i], c[(i + 1) % 4], Color(AppTheme.ACCENT, 0.85), 1.2, 4.0)
	ci.draw_line(_pos - Vector2(5, 0) * px(), _pos + Vector2(5, 0) * px(), AppTheme.ACCENT, 1.2 * px())
	ci.draw_line(_pos - Vector2(0, 5) * px(), _pos + Vector2(0, 5) * px(), AppTheme.ACCENT, 1.2 * px())


func on_selection_changed() -> void:
	_refresh()


func on_doc_changed() -> void:
	_refresh()


func _refresh() -> void:
	if _form != null and is_instance_valid(_form):
		_form.refresh()
		_head.text = (I18n.t("Selected object") if not ed.single("object").is_empty() else I18n.t("Stamp")).to_upper()


func _update_asset_ui() -> void:
	if _name == null or not is_instance_valid(_name):
		return
	UI.clear(_choices)
	if asset_id.is_empty():
		_name.text = I18n.t("No asset chosen")
		_thumb.texture = UI.icon("box", 40, AppTheme.FAINT)
		return
	var it := Library.get_item(asset_id)
	_name.text = str(encounter.get("name", it.get("name", asset_id)))
	if encounter.is_empty():
		_choices.add_child(LibVariants.picker(asset_id, mixed, choose_variant))
	_thumb.tooltip_text = _name.text
	_thumb.set_meta("thumb_tag", asset_id)
	Library.request_thumbnail(asset_id, EdTexturePalette.icon_to.bind(_thumb, asset_id), 128)


func build_options(box: VBoxContainer) -> void:
	_thumb = TextureRect.new()
	_thumb.custom_minimum_size = UI.sv(56, 56)
	_thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	LibHover.attach(_thumb, func(_at: Vector2) -> Variant: return asset_id)
	_name = UI.label("")
	_name.clip_text = true
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pick := UI.button(I18n.t("Choose asset …"), "library", func() -> void: ed.show_dock_tab("assets"))
	box.add_child(UI.panel(UI.hbox([_thumb, UI.vbox([_name, pick], 4)], 10), "Inset"))
	_choices = UI.vbox()
	box.add_child(_choices)
	box.add_child(UI.button(I18n.t("Encounter sets"), "layers", func() -> void: LibEncounter.browse(ed, arm_set), "Flat"))
	_update_asset_ui()
	_form = bound_form("object", template, I18n.t("Change object"), func(_p: String) -> void: _update_ghost())
	_head = _form.title(I18n.t("Stamp"))
	EdForms.object(_form, ed.layer_items(["object"]), false)
	box.add_child(_form)
	var sf := EdForm.new()
	sf.getter = func(path: String) -> Variant: return get(path)
	sf.setter = func(path: String, v: Variant) -> void:
		set(path, v)
		_roll()
		_update_ghost()
		ed.refresh_hint()
	sf.title(I18n.t("Scatter"))
	sf.check(I18n.t("Scatter while the mouse button is held"), "scatter")
	sf.spin(I18n.t("Spacing"), "spacing", 0.1, 20.0, 0.1, I18n.t(" cells"))
	sf.slider(I18n.t("Random rotation ±"), "rand_rot", 0.0, 180.0, 5.0)
	sf.slider(I18n.t("Random size ±"), "rand_scale", 0.0, 0.9, 0.05, true)
	box.add_child(sf)
	opt_note(box, I18n.t("Image files can be dragged from Finder straight onto the map – they are added to the library and placed."))
	_refresh()
