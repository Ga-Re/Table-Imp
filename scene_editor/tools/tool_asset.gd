extends SeTool
## Assets (O) — objects, lights and sound sources of THIS scene (scene assets; user decision 2: a scene adds its own
## assets, the map's stay fixed). Pick an object / composite (campfire, cart …), a light preset or a sound from the
## asset library — or quickly "Set a light" / "Set a sound source" — then click on the map: each click places one
## (snapped; ⌥ without snapping), Esc puts it away. Placed assets are the scene's own (overlay add.objects / lights /
## sounds) and fully editable with Select (SePropsAsset). Library items dropped on the map land here, too
## (SceneEditorView.place_assets).
##
## Public (tests): mode ("" | "object" | "light" | "sound"), asset_id, light_tpl, sound_tpl, obj_tpl, arm_object(id),
## arm_light(preset_id := ""), arm_sound(id), disarm(), place(p, m := {}) -> id, place_item(item, p) -> {kind, id},
## filter ("objects" | "lights" | "sounds"), search, library_items() -> Array.

const LIST_MAX := 40

var mode := ""
var asset_id := ""
var mixed := false
var encounter := {}
var roll_angle := 0.0
var roll_scale := 1.0
var light_tpl: Dictionary = {}
var sound_tpl: Dictionary = {}
var obj_tpl: Dictionary = {"rotation": 0.0, "scale": 1.0, "gm_only": false}
var filter := "objects"
var search := ""
var _cur := Vector2.ZERO
var _turning := false
var _press := Vector2.ZERO
var _ghost: MapObject
var _list_box: VBoxContainer
var _assets_box: VBoxContainer


func _init_tool() -> void:
	light_tpl = Model.light()
	light_tpl.erase("id")
	light_tpl.erase("pos")
	sound_tpl = Model.sound()
	sound_tpl.erase("id")
	sound_tpl.erase("pos")


func panel_info() -> String:
	return I18n.t("Objects, lights and sound sources only of this scene – from your asset library.")


func hint() -> String:
	match mode:
		"object":
			return I18n.tf("Click to place “%s” · drag to rotate · ⌥ without snapping · Esc to finish", [MapAssets.item_name(asset_id)])
		"light":
			return I18n.t("Assets – click: place a light · ⌥ without snapping · Esc: done")
		"sound":
			return I18n.t("Assets – click: place the sound source · ⌥ without snapping · Esc: done")
	return I18n.t("Assets – choose an asset on the right, then click on the map · Esc: done")


func chip() -> Dictionary:
	var what := ""
	match mode:
		"object":
			what = I18n.tf("Click to place “%s” · drag to rotate", [MapAssets.item_name(asset_id)])
		"light":
			what = I18n.t("Click: place a light · Esc: done")
		"sound":
			what = I18n.tf("Click: place “%s” · Esc: done", [MapAssets.item_name(str(sound_tpl.get("asset_id", "")))]) if not str(sound_tpl.get("asset_id", "")).is_empty() else I18n.t("Choose a sound first")
	return {"title": I18n.t("Assets##tool"), "text": what if not what.is_empty() else I18n.t("Scene assets exist only in this scene"), "color": AppTheme.ACCENT}


func deactivate() -> void:
	_turning = false
	_free_ghost()


func activate() -> void:
	_update_ghost()


## Doc edits (an asset placed / removed): only the "Scene assets" list is refilled (the library list keeps its place).
func refresh_panel() -> void:
	if _assets_box != null and is_instance_valid(_assets_box):
		_fill_assets()
	else:
		se().rebuild_options.call_deferred()

# ================================================================ arming

func arm_object(id: String) -> bool:
	var it := Library.get_item(id)
	if not str(it.get("kind", "")) in ["image", "composite"]:
		return false
	mode = "object"
	choose_variant(id, false)
	return true


func choose_variant(id: String, randomize_form: bool) -> void:
	mode = "object"
	_free_ghost()
	encounter = {}
	mixed = randomize_form
	asset_id = Library.organizer.next_variant(id) if mixed else id
	roll_angle = randf_range(-180, 180) if mixed else 0.0
	roll_scale = randf_range(0.85, 1.15) if mixed else 1.0
	_armed_changed()


func arm_set(data: Dictionary) -> void:
	if not LibEncounter.ready_set(data):
		return
	mode = "object"
	mixed = false
	asset_id = data.items.front().id
	encounter = data.duplicate(true)
	_armed_changed()


## A light: from a library light preset (its radii, colour, animation) or the last used settings.
func arm_light(preset_id: String = "") -> void:
	if not preset_id.is_empty():
		var d := Library.load_doc(preset_id)
		for k: String in ["bright", "dim", "color", "intensity", "angle", "shadows", "anim"]:
			if d.has(k):
				var v: Variant = d[k]
				light_tpl[k] = v.duplicate(true) if (v is Dictionary or v is Array) else v
		light_tpl["preset_id"] = preset_id
	mode = "light"
	asset_id = ""
	_armed_changed()


## A sound source: a library sound (id "" = keep the last one; none yet → the picker opens).
func arm_sound(id: String = "") -> void:
	if not id.is_empty():
		sound_tpl["asset_id"] = id
		sound_tpl["name"] = ""
	mode = "sound"
	asset_id = ""
	_armed_changed()
	if str(sound_tpl.get("asset_id", "")).is_empty() and not App.is_headless():
		AssetPicker.pick(ed, {"kind": "sound"}, func(item: Dictionary) -> void: arm_sound(str(item.get("id", ""))), I18n.t("Choose a sound"))


func disarm() -> void:
	mode = ""
	asset_id = ""
	_armed_changed()


func _armed_changed() -> void:
	_turning = false
	_update_ghost()
	if ed.tool == self:
		se().rebuild_options()
	ed.refresh_hint()
	redraw()

# ================================================================ placing

## Place the armed asset at p (snapped unless ⌥). Returns the new item's id ("" = nothing armed).
func place(p: Vector2, m: Dictionary = {}, angle: float = INF) -> String:
	var q := p if mod(m, "alt") else ed.snap(p)
	match mode:
		"object":
			if not encounter.is_empty():
				return LibEncounter.stamp(ed, encounter, q, angle)
			var it := Library.get_item(asset_id)
			if it.is_empty():
				return ""
			var o := ed.assets.new_object(it, q, "prop")
			o["pos"] = Store.arr(q)
			o["rotation"] = wrapf(Store.f(o.get("rotation", 0.0)) + roll_angle + Store.f(obj_tpl.get("rotation", 0.0)), -180.0, 180.0)
			if is_finite(angle):
				o.rotation = angle
			o["scale"] = maxf(0.05, Store.f(o.get("scale", 1.0), 1.0) * roll_scale * Store.f(obj_tpl.get("scale", 1.0), 1.0))
			if bool(obj_tpl.get("gm_only", false)):
				o["gm_only"] = true
			ed.add_items(I18n.t("Place scene asset"), [{"kind": "object", "item": o}])
			if mixed:
				choose_variant(asset_id, true)
			return str(o["id"])
		"light":
			var l := Model.light()
			for k: String in light_tpl:
				var v: Variant = light_tpl[k]
				l[k] = v.duplicate(true) if (v is Dictionary or v is Array) else v
			l["pos"] = Store.arr(q)
			if str(l.get("name", "")).strip_edges().is_empty():
				l["name"] = EdOps.next_name(ed.arr("light"), I18n.t("Light##noun"))
			ed.add_items(I18n.t("Place scene asset"), [{"kind": "light", "item": l}])
			return str(l["id"])
		"sound":
			if str(sound_tpl.get("asset_id", "")).is_empty():
				App.toast(I18n.t("Choose a sound first."), "info")
				return ""
			var s := Model.sound()
			for k: String in sound_tpl:
				var v: Variant = sound_tpl[k]
				s[k] = v.duplicate(true) if (v is Dictionary or v is Array) else v
			s["pos"] = Store.arr(q)
			if str(s.get("name", "")).strip_edges().is_empty():
				s["name"] = MapAssets.item_name(str(s.get("asset_id", "")))
			ed.add_items(I18n.t("Place scene asset"), [{"kind": "sound", "item": s}])
			return str(s["id"])
	return ""


## A library item at p (drops on the map): objects / composites, light presets, sounds. Returns {kind, id} ({} = not a
## scene asset).
func place_item(item: Dictionary, p: Vector2) -> Dictionary:
	var keep := [mode, asset_id, encounter, mixed, roll_angle, roll_scale]
	var out := {}
	match str(item.get("kind", "")):
		"image", "composite":
			if arm_object(str(item.get("id", ""))):
				out = {"kind": "object", "id": place(p)}
		"light":
			arm_light(str(item.get("id", "")))
			out = {"kind": "light", "id": place(p)}
		"sound":
			arm_sound(str(item.get("id", "")))
			out = {"kind": "sound", "id": place(p)}
	if out.is_empty() or str(out["id"]).is_empty():
		mode = str(keep[0])
		asset_id = str(keep[1])
		encounter = keep[2]
		mixed = keep[3]
		roll_angle = keep[4]
		roll_scale = keep[5]
		_armed_changed()
		return {}
	return out


func on_press(p: Vector2, m: Dictionary) -> void:
	if mode.is_empty():
		# nothing armed: a click picks a scene asset (Select shows its properties)
		var hit := view.pick_first(p, ["object", "light", "sound"])
		if hit.is_empty():
			ed.clear_selection()
		else:
			ed.select([hit])
			if mod(m, "double"):
				ed.focus_inspector()
		return
	if mode == "object":
		_turning = true
		_press = p
		_cur = p if mod(m, "alt") else ed.snap(p)
		_update_ghost()
	else:
		place(p, m)


func on_release(p: Vector2, _m: Dictionary) -> void:
	if _turning:
		_turning = false
		var angle := rad_to_deg((p - _press).angle()) if p.distance_to(_press) > 5.0 * px() else INF
		place(_cur, {"alt": true}, angle)
		_update_ghost()


func on_move(p: Vector2, m: Dictionary) -> void:
	if _turning:
		if p.distance_to(_press) > 5.0 * px() and is_instance_valid(_ghost):
			_ghost.rotation_degrees = rad_to_deg((p - _press).angle())
			redraw()
		return
	_cur = p if mod(m, "alt") else ed.snap(p)
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.position = _cur
	if not mode.is_empty():
		redraw()


## ⌘Z keeps the armed asset (the last placement is undone).
func cancel_gesture() -> bool:
	if not _turning:
		return false
	_turning = false
	_update_ghost()
	return true


func cancel() -> bool:
	if not mode.is_empty():
		disarm()
		return true
	return false


func _free_ghost() -> void:
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.queue_free()
	_ghost = null


func _update_ghost() -> void:
	if mode != "object" or asset_id.is_empty() or ed.tool != self:
		_free_ghost()
		return
	var it := Library.get_item(asset_id)
	if it.is_empty():
		_free_ghost()
		return
	if not encounter.is_empty():
		_free_ghost()
		_ghost = LibEncounter.ghost(ed, encounter, _cur)
		return
	var g := ed.assets.new_object(it, _cur, "prop")
	g["opacity"] = Store.f(g.get("opacity", 1.0), 1.0) * 0.6
	g["blocks_light"] = false
	g["gm_only"] = false
	g["rotation"] = Store.f(g.get("rotation", 0.0)) + roll_angle + Store.f(obj_tpl.get("rotation", 0.0))
	g["scale"] = Store.f(g.get("scale", 1.0), 1.0) * roll_scale * Store.f(obj_tpl.get("scale", 1.0), 1.0)
	if _ghost == null or not is_instance_valid(_ghost):
		_ghost = MapObject.new()
		view.overlay.add_child(_ghost)
		view.overlay.move_child(_ghost, 0)
	_ghost.setup(g, cell())
	_ghost.position = _cur
	if _ghost.composite != null:
		for l in _ghost.composite.lights:
			l.set_forced_off(true)


func draw(ci: MapDrawNode) -> void:
	match mode:
		"light":
			var ring := MapGeo.ground_circle(_cur, maxf(0.5, Store.f(light_tpl.get("dim", 8.0))) * cell(), view.get_grid(), 64)
			ring.append(ring[0])
			ci.draw_polyline(ring, Color(Store.color(light_tpl.get("color", "#ffb561")), 0.9), 1.5 * px(), true)
			draw_handle(ci, _cur, AppTheme.ACCENT)
		"sound":
			var ring := MapGeo.ground_circle(_cur, maxf(0.5, Store.f(sound_tpl.get("radius", 6.0))) * cell(), view.get_grid(), 64)
			ring.append(ring[0])
			for i in range(0, ring.size() - 1, 2):
				ci.draw_line(ring[i], ring[i + 1], Color(AppTheme.INFO, 0.85), 1.5 * px(), true)
			draw_handle(ci, _cur, AppTheme.INFO)
		"object":
			if encounter.is_empty() and _ghost != null and is_instance_valid(_ghost):
				var c := _ghost.get_corners()
				if c.size() == 4:
					for i in 4:
						draw_dashed(ci, c[i], c[(i + 1) % 4], Color(AppTheme.ACCENT, 0.85), 1.2, 4.0)

# ================================================================ panel

## Library items of the chosen filter matching the search ([Dictionary], at most LIST_MAX).
func library_items() -> Array:
	var f: Dictionary = {"limit": LIST_MAX, "text": search}
	match filter:
		"lights":
			f["kind"] = "light"
		"sounds":
			f["kind"] = "sound"
		_:
			f["kind"] = ["image", "composite"]
			f["map_picture"] = false
	return Array(Library.query(f))


func build_options(box: VBoxContainer) -> void:
	var grouped := mode == "object" and (not encounter.is_empty() or not Library.organizer.group(asset_id).is_empty())
	if grouped:
		_armed_card(box)
	box.add_child(UI.button(I18n.t("Encounter sets"), "layers", func() -> void: LibEncounter.browse(ed, arm_set), "Flat"))
	var palette := UI.flow()
	for id: Variant in doc().get("quick_assets", []):
		var item := Library.get_item(str(id))
		if not item.is_empty():
			palette.add_child(CampaignUi.click_card(CampaignUi.thumb(str(id), 36, 36), arm_object.bind(str(id)), 0, 0, str(item.name)))
	if palette.get_child_count() > 0:
		box.add_child(palette)
	else:
		palette.free()
	# ---- library
	var lib := section(box, I18n.t("Asset library"))
	lib.name = "Library"
	lib.add_child(segmented([[I18n.t("Objects"), "objects"], [I18n.t("Lights"), "lights"], [I18n.t("Sounds"), "sounds"]], filter, func(v: Variant) -> void:
		filter = str(v)
		_fill_list(), "LibKind"))
	var sb := UI.search_box(I18n.t("Search the asset library …"), func(t: String) -> void:
		search = t
		_fill_list())
	sb.name = "LibSearch"
	sb.text = search
	lib.add_child(sb)
	_list_box = UI.vbox([], 2)
	_list_box.name = "LibList"
	lib.add_child(_list_box)
	_fill_list()
	# ---- quick
	var quick := section(box, I18n.t("Quick"))
	quick.name = "Quick"
	var ql := UI.button(I18n.t("Set a light"), "lightbulb", func() -> void: arm_light(), "", I18n.t("A light only of this scene – click on the map"))
	ql.name = "QuickLight"
	var qs := UI.button(I18n.t("Set a sound source"), "volume-2", func() -> void: arm_sound(), "", I18n.t("A sound source only of this scene – choose a sound, then click on the map"))
	qs.name = "QuickSound"
	quick.add_child(UI.flow([ql, qs], 6))
	# ---- what a click places (the template)
	if not grouped and not mode.is_empty():
		_armed_card(box)
	# ---- scene assets
	_assets_box = section(box, I18n.t("Scene assets"), "0")
	_assets_box.name = "SceneAssets"
	_fill_assets()
	note(box, I18n.t("Scene assets exist only in this scene and can be changed completely with Select (V). The map's own lights and objects only change their state (Doors & lights, T)."))


func _fill_list() -> void:
	if _list_box == null or not is_instance_valid(_list_box):
		return
	UI.clear(_list_box)
	var items := library_items()
	if items.is_empty():
		var l := UI.muted(I18n.t("Nothing found in the asset library.") if not search.is_empty() else I18n.t("The asset library has nothing of this kind yet."), true)
		l.theme_type_variation = "Small"
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_list_box.add_child(l)
		return
	for it: Dictionary in items:
		var iid := str(it.get("id", ""))
		var on := (mode == "object" and asset_id == iid) or (mode == "light" and str(light_tpl.get("preset_id", "")) == iid) \
			or (mode == "sound" and str(sound_tpl.get("asset_id", "")) == iid)
		var b := Button.new()
		b.theme_type_variation = "Tool" if on else "Flat"
		b.toggle_mode = true
		b.button_pressed = on
		b.text = str(it.get("name", iid))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text = true
		b.focus_mode = Control.FOCUS_NONE
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.name = "Lib_" + iid
		b.icon = UI.icon({"objects": "box", "lights": "lightbulb", "sounds": "volume-2"}.get(filter, "box"), 18)
		b.expand_icon = false
		b.set_meta("thumb_tag", iid)
		if filter == "objects" and not App.is_headless():
			Library.request_thumbnail(iid, EdTexturePalette.icon_to.bind(b, iid), 64)
		b.pressed.connect(func() -> void: _pick_library(it))
		_list_box.add_child(b)
	if items.size() >= LIST_MAX:
		var more := UI.muted(I18n.t("Showing the first 40 – search to narrow it down."), true)
		more.theme_type_variation = "Small"
		more.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_list_box.add_child(more)


func _pick_library(it: Dictionary) -> void:
	match str(it.get("kind", "")):
		"image", "composite":
			arm_object(str(it.get("id", "")))
		"light":
			arm_light(str(it.get("id", "")))
		"sound":
			arm_sound(str(it.get("id", "")))


func _armed_card(box: VBoxContainer) -> void:
	var c := card(box, "Armed")
	var title := ""
	var icon := "box"
	match mode:
		"object":
			title = str(encounter.get("name", MapAssets.item_name(asset_id)))
		"light":
			title = I18n.t("New light")
			icon = "lightbulb"
		"sound":
			title = MapAssets.item_name(str(sound_tpl.get("asset_id", ""))) if not str(sound_tpl.get("asset_id", "")).is_empty() else I18n.t("New sound source")
			icon = "volume-2"
	var done := UI.button(I18n.t("Done"), "check", disarm, "Flat", "Esc")
	done.name = "DoneArmed"
	row(c, icon, title, I18n.t("A click on the map places it"), [done])
	if mode == "object":
		if not encounter.is_empty():
			return
		c.add_child(LibVariants.picker(asset_id, mixed, choose_variant))
	var f := EdForm.new()
	match mode:
		"object":
			f.getter = func(path: String) -> Variant: return obj_tpl.get(path)
			f.setter = func(path: String, v: Variant) -> void:
				obj_tpl[path] = v
				_update_ghost()
			f.slider(I18n.t("Rotation"), "rotation", -180.0, 180.0, 15.0)
			f.slider(I18n.t("Size"), "scale", 0.25, 4.0, 0.05)
			f.check(I18n.t("Hidden from the players (GM only)"), "gm_only")
		"light":
			f.getter = func(path: String) -> Variant: return EdForm.get_value(light_tpl, path)
			f.setter = func(path: String, v: Variant) -> void:
				EdForm.set_value(light_tpl, path, v.duplicate(true) if (v is Array or v is Dictionary) else v)
				redraw()
			EdForms.light(f, false)
		"sound":
			f.getter = func(path: String) -> Variant: return EdForm.get_value(sound_tpl, path)
			f.setter = func(path: String, v: Variant) -> void:
				EdForm.set_value(sound_tpl, path, v.duplicate(true) if (v is Array or v is Dictionary) else v)
				ed.refresh_hint()
				redraw()
			EdForms.sound(f, false)
	c.add_child(f)


func _fill_assets() -> void:
	if _assets_box == null or not is_instance_valid(_assets_box):
		return
	while _assets_box.get_child_count() > 1:
		var ch := _assets_box.get_child(_assets_box.get_child_count() - 1)
		_assets_box.remove_child(ch)
		ch.queue_free()
	var all: Array[Dictionary] = []
	for pair: Array in [["objects", "object", "box"], ["lights", "light", "lightbulb"], ["sounds", "sound", "volume-2"]]:
		for e in scene_items_of(str(pair[0])):
			all.append({"kind": str(pair[1]), "icon": str(pair[2]), "item": e["item"]})
	var head := _assets_box.get_child(0)
	var count := head.get_child(head.get_child_count() - 1) if head.get_child_count() > 1 else null
	if count is Label:
		(count as Label).text = str(all.size())
	if all.is_empty():
		note(_assets_box, I18n.t("No scene assets yet."))
	for e in all:
		var it: Dictionary = e["item"]
		var k := str(e["kind"])
		var iid := str(it.get("id", ""))
		var sel_b := UI.button(I18n.t("Properties"), "", func() -> void:
			ed.set_tool("select")
			ed.select([{"kind": k, "id": iid}]), "Flat")
		var r := row(_assets_box, str(e["icon"]), EdInspector.title_of(k, it), EdOps.kind_label(k),
			[UI.button(I18n.t("Show##map"), "", func() -> void: show_item(k, iid), "Flat"), sel_b])
		r.name = "Asset_" + iid
