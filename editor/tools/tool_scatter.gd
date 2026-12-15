extends EdBrushTool
## Scatter brush (X): paints many objects at once — trees, rocks, rubble — from a set of library
## assets with random position, rotation, scale and flip.
## Clicking assets in the Assets tab adds them to the set. ⌥drag removes scattered objects again.
## One stroke = one undo step.

const SET_SETTING := "editor_scatter_set"

var assets: Array = []           # library item ids (the set)
var density := 0.6               # objects per cell²
var spacing := 0.6               # min. distance in cells
var scale_min := 0.8
var scale_max := 1.2
var rotation_jitter := 360.0     # degrees of random rotation
var flip := true
var erase_all := false           # ⌥drag removes every object, not only those of the set
var _taken := PackedVector2Array()
var _erasing := false
var _count := 0
var _list: ItemList
var _seed := 0


func _init_tool() -> void:
	size = 2.0
	var v: Variant = App.get_setting(SET_SETTING, [])
	if v is Array:
		for a: Variant in v:
			if Library.has_item(str(a)):
				assets.append(str(a))


func hint() -> String:
	if assets.is_empty():
		return I18n.t("Add assets to the set first: click objects in the Assets tab or use “Add …”")
	return I18n.t("Drag to scatter objects · ⌥drag removes them · [ ] brush size · ESC discards the stroke")


## Add / remove an asset of the set.
func add_asset(asset_id: String) -> void:
	if asset_id.is_empty() or assets.has(asset_id):
		return
	assets.append(asset_id)
	_save_set()


func remove_asset(asset_id: String) -> void:
	assets.erase(asset_id)
	_save_set()


func _save_set() -> void:
	App.set_setting(SET_SETTING, assets.duplicate())
	_fill_list()
	ed.refresh_hint()


func accept_asset(item: Dictionary) -> bool:
	var k := str(item.get("kind", ""))
	if k != "composite" and not (k == "image" and str(item.get("category", "")) in ["object", "other", "texture", "portal", ""]):
		return false
	add_asset(str(item.get("id", "")))
	return true


func _layer() -> String:
	return ed.layer_for("object")


## One dab of the brush inside the running undo transaction. Returns the number of new objects.
func dab(p: Vector2) -> int:
	if assets.is_empty():
		return 0
	var opts := {
		"density": density, "spacing": spacing, "avoid": _taken,
		"rotation_min": -rotation_jitter * 0.5, "rotation_max": rotation_jitter * 0.5,
		"scale_min": minf(scale_min, scale_max), "scale_max": maxf(scale_min, scale_max),
		"flip": flip, "layer": _layer(),
	}
	if _seed != 0:
		_seed += 1
		opts["seed"] = _seed
	var objs := MapBuild.scatter(p, size, assets, cell(), opts)
	var list: Array = []
	for o in objs:
		list.append({"kind": "object", "item": o})
		_taken.append(Store.v2(o["pos"]))
	if not list.is_empty():
		ed.add_items(I18n.t("Scatter objects"), list, false)
	return list.size()


## Remove objects under the brush (of the set, or all with erase_all). Inside the transaction.
func erase_at(p: Vector2) -> int:
	var r := radius_px()
	var gone: Array = []
	for o: Variant in ed.arr("object"):
		if o is Dictionary and Store.v2(o.get("pos", [0, 0])).distance_to(p) <= r and (erase_all or assets.has(str(o.get("asset_id", "")))) and not ed.is_locked("object", o):
			gone.append({"kind": "object", "id": str(o.get("id", ""))})
	if not gone.is_empty():
		ed.remove_items(I18n.t("Remove scattered objects"), gone)
	return gone.size()


## A complete stroke through `points` (one undo step). Returns the number of objects created
## (or removed with erase = true). `rng_seed` != 0 makes it reproducible (tests).
func stroke(points: PackedVector2Array, erase: bool = false, rng_seed: int = 0) -> int:
	if points.is_empty():
		return 0
	_begin(erase, rng_seed)
	var n := 0
	var last := points[0]
	n += erase_at(last) if erase else dab(last)
	for i in range(1, points.size()):
		var a := points[i - 1]
		var b := points[i]
		var steps := maxi(1, int(ceil(a.distance_to(b) / maxf(1.0, radius_px() * 0.8))))
		for s in range(1, steps + 1):
			var q := a.lerp(b, float(s) / float(steps))
			n += erase_at(q) if erase else dab(q)
	ed.hist.commit()
	_seed = 0
	return n


func _begin(erase: bool, rng_seed: int = 0) -> void:
	_erasing = erase
	_taken = PackedVector2Array()
	_seed = rng_seed
	_count = 0
	if not erase:
		# keep the spacing to what is already there
		for o: Variant in ed.arr("object"):
			if o is Dictionary and assets.has(str(o.get("asset_id", ""))):
				_taken.append(Store.v2(o.get("pos", [0, 0])))
	ed.hist.begin(I18n.t("Remove scattered objects") if erase else I18n.t("Scatter objects"))
	if erase:
		# snapshot every candidate up front: removals in several dabs would otherwise record
		# array positions that already shifted (unchanged ones are dropped again on commit)
		for o: Variant in ed.arr("object"):
			if o is Dictionary and (erase_all or assets.has(str(o.get("asset_id", "")))):
				ed.hist.touch("object", str(o.get("id", "")))


func on_press(p: Vector2, m: Dictionary) -> void:
	_cur = p
	if assets.is_empty() and not mod(m, "alt"):
		App.toast(I18n.t("The scatter set is empty — click objects in the Assets tab to add them."), "warning")
		ed.show_dock_tab("assets")
		return
	_begin(mod(m, "alt"))
	_down = true
	_last = p
	_count += erase_at(p) if _erasing else dab(p)


func on_move(p: Vector2, _m: Dictionary) -> void:
	_cur = p
	if _down and p.distance_to(_last) >= radius_px() * (0.35 if _erasing else 0.8):
		_last = p
		_count += erase_at(p) if _erasing else dab(p)
	redraw()


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _down:
		_down = false
		ed.hist.commit()
		if _count > 0:
			ed.set_job_text("")


func cancel() -> bool:
	if _down:
		_down = false
		ed.hist.rollback()
		return true
	return false


func draw(ci: MapDrawNode) -> void:
	draw_cursor(ci, Color(0.75, 1.0, 0.7))

# ---------------------------------------------------------------- options

func _fill_list() -> void:
	if _list == null or not is_instance_valid(_list):
		return
	_list.clear()
	for a: String in assets:
		var it := Library.get_item(a)
		var i := _list.add_item(str(it.get("name", a)), Library.kind_icon(it))
		_list.set_item_metadata(i, a)
		_list.set_item_tooltip(i, str(it.get("name", a)))
		Library.request_thumbnail(a, EdTexturePalette.icon_to_item.bind(_list, i, a), 128)


func build_options(box: VBoxContainer) -> void:
	opt_title(box, I18n.t("Asset set"))
	_list = ItemList.new()
	_list.icon_mode = ItemList.ICON_MODE_TOP
	_list.max_columns = 0
	_list.same_column_width = true
	_list.fixed_column_width = UI.s(66)
	_list.fixed_icon_size = Vector2i(UI.s(46), UI.s(46))
	_list.max_text_lines = 1
	_list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_list.add_theme_font_size_override("font_size", UI.s(11))
	_list.custom_minimum_size.y = UI.s(150)
	_list.focus_mode = Control.FOCUS_NONE
	LibHover.attach(_list, func(at: Vector2) -> Variant:
		var i := _list.get_item_at_position(at, true)
		return str(_list.get_item_metadata(i)) if i >= 0 else "")
	_list.item_activated.connect(func(i: int) -> void: remove_asset(str(_list.get_item_metadata(i))))
	box.add_child(_list)
	_fill_list()
	box.add_child(UI.flow([
		UI.button(I18n.t("Add …"), "plus", func() -> void:
			AssetPicker.pick(ed, {"any": [{"kind": "composite"}, {"kind": "image", "category": ["object", "other", ""]}]}, func(item: Dictionary) -> void:
				if not item.is_empty():
					add_asset(str(item.get("id", ""))), I18n.t("Add an object to the scatter set"))),
		UI.button(I18n.t("Remove"), "minus", func() -> void:
			var s := _list.get_selected_items()
			if not s.is_empty():
				remove_asset(str(_list.get_item_metadata(s[0]))), "", I18n.t("Remove the selected asset from the set (or double click it)")),
		UI.button(I18n.t("Clear"), "trash-2", func() -> void:
			assets.clear()
			_save_set(), "Flat"),
		UI.button(I18n.t("Assets tab"), "library", func() -> void: ed.show_dock_tab("assets"), "Flat", I18n.t("Click objects there to add them to the set")),
	], 6))
	opt_title(box, I18n.t("Brush"))
	opt_size(box, I18n.t("Size"))
	opt_slider(box, I18n.t("Density"), "density", 0.05, 4.0, 0.05, I18n.t(" / cell²"))
	opt_slider(box, I18n.t("Spacing"), "spacing", 0.0, 4.0, 0.05, I18n.t(" cells"))
	opt_title(box, I18n.t("Jitter"))
	opt_slider(box, I18n.t("Rotation"), "rotation_jitter", 0.0, 360.0, 5.0, "°")
	opt_slider(box, I18n.t("Scale min."), "scale_min", 0.1, 3.0, 0.05, " ×")
	opt_slider(box, I18n.t("Scale max."), "scale_max", 0.1, 3.0, 0.05, " ×")
	box.add_child(UI.check(I18n.t("Random mirroring"), flip, func(on: bool) -> void: flip = on))
	box.add_child(UI.check(I18n.t("⌥drag removes every object (not only the set)"), erase_all, func(on: bool) -> void: erase_all = on))
	opt_note(box, I18n.t("Objects land on the active layer. Each stroke is one undo step; the objects are normal objects afterwards."))
