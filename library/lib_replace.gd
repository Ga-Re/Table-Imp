class_name LibReplace
extends RefCounted
## wave 10 (KEY interact): "Replace image" — swap the picture of a placed instance (editor objects / map images / tokens,
## Play scene items / tokens / map objects of the scene) and keep everything else: position, rotation, flip, layer,
## label, attachments, squad. The GM is asked EVERY time (user decision D16) whether the new picture keeps
##   FOOTPRINT    the size it covers on the map (its longer side in cells stays the same), or
##   KEEP_SCALE   the scale factor (the new picture appears at its own natural size × the same factor).
## The asset (library item) is never changed. Static helpers; the views do the edit (one undo step each).

const FOOTPRINT := "footprint"
const KEEP_SCALE := "scale"
## Remembered choice of the last dialog (only the preselection — the question is asked every time).
const SETTING := "replace_mode"


## The question + where the new picture comes from. info: {name, cells: Vector2 (current footprint in cells, ZERO =
## unknown), scale: float, filter: Dictionary (Library.query keys, default pictures + composites)}.
## cb.call(asset_id: String, mode: String) once a picture was chosen (library or an imported file).
static func choose(owner: Node, info: Dictionary, cb: Callable) -> AcceptDialog:
	var holder := {"dlg": null}
	var content := build_content(info, func(source: String, mode: String) -> void:
		App.set_setting(SETTING, mode)
		var d: AcceptDialog = holder["dlg"]
		if d != null and is_instance_valid(d):
			d.hide()
			d.queue_free()
		if source == "file":
			pick_file(owner, func(id: String) -> void: cb.call(id, mode))
		else:
			var filter: Dictionary = info.get("filter", {"kind": ["image", "composite"]})
			AssetPicker.pick(owner, filter, func(item: Dictionary) -> void: cb.call(str(item.get("id", "")), mode), I18n.t("Choose the new picture")))
	var dlg := UI.dialog(owner, I18n.t("Replace image – “%s”") % str(info.get("name", "")), content, Callable(), I18n.t("Cancel"), 460, 0)
	holder["dlg"] = dlg
	return dlg


## The dialog's content (tests / screenshot drivers show it without a native window). on_pick.call(source "library" |
## "file", mode).
static func build_content(info: Dictionary, on_pick: Callable) -> Control:
	var box := UI.vbox([], 8)
	var hint := UI.label(I18n.t("The new picture takes the place, rotation, flip, layer, label and attachments of the old one. The library picture itself stays as it is."), "Small")
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", AppTheme.MUTED)
	box.add_child(hint)
	box.add_child(UI.label(I18n.t("Size of the new picture"), "H3"))
	var group := ButtonGroup.new()
	var cells: Vector2 = info.get("cells", Vector2.ZERO)
	var foot_txt := I18n.t("Keep the footprint on the map")
	if cells.x > 0.0:
		foot_txt += "  (" + I18n.t("%s × %s cells") % [_num(cells.x), _num(cells.y)] + ")"
	var foot := CheckBox.new()
	foot.text = foot_txt
	foot.button_group = group
	foot.tooltip_text = I18n.t("The new picture covers as many cells as the old one (its longer side).")
	var keep := CheckBox.new()
	keep.text = I18n.t("Keep the scale factor") + "  (×%s)" % _num(Store.f(info.get("scale", 1.0), 1.0))
	keep.button_group = group
	keep.tooltip_text = I18n.t("The new picture appears at its own size on the map, times the same factor.")
	var last := str(App.get_setting(SETTING, FOOTPRINT))
	foot.button_pressed = last != KEEP_SCALE
	keep.button_pressed = last == KEEP_SCALE
	for c: CheckBox in [foot, keep]:
		# no autowrap on a CheckBox: in a width-constrained dialog it can loop the container layout (seen at 1100 × 680)
		c.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		c.clip_text = true
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(c)
	var mode_of := func() -> String: return KEEP_SCALE if keep.button_pressed else FOOTPRINT
	var lib := UI.button(I18n.t("From the library …"), "library", func() -> void: on_pick.call("library", mode_of.call()))
	var file := UI.button(I18n.t("From a file …"), "file-image" if UI.has_icon("file-image") else "folder-open", func() -> void: on_pick.call("file", mode_of.call()))
	lib.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	file.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(UI.hbox([lib, file], 8))
	box.set_meta("foot", foot)
	box.set_meta("keep", keep)
	return box


## Import one picture file into the library, then cb.call(asset_id).
static func pick_file(owner: Node, cb: Callable) -> void:
	var exts := PackedStringArray()
	for e: String in LibImport.IMAGE_EXTS:
		exts.append("*." + e)
	UI.pick_file(owner, func(path: String) -> void: import_file(path, cb), "open", [",".join(exts) + ";" + I18n.t("Images")], I18n.t("Choose the new picture"))


## Import `path` (request id, so only this import is used) and hand the new item's id over.
static func import_file(path: String, cb: Callable) -> void:
	var rid := "replace-" + Store.new_id()
	var holder := {}
	holder["fn"] = func(result: Dictionary) -> void:
		if str(result.get("request_id", "")) != rid:
			return
		Library.import_finished.disconnect(holder["fn"])
		var ids: Dictionary = result.get("path_ids", {})
		var id := str(ids.get(path, ""))
		if id.is_empty():
			var items: Array = result.get("item_ids", [])
			id = str(items[0]) if not items.is_empty() else ""
		if id.is_empty():
			App.toast(I18n.t("The picture could not be imported."), "warning")
			return
		cb.call(id)
	Library.import_finished.connect(holder["fn"])
	Library.import_paths(PackedStringArray([path]), {"request_id": rid, "errors_only": true})

# ================================================================ size maths

## Natural size on the map (map px at scale 1) of a picture / composite at a grid of `cell_px` (ZERO = unknown).
static func natural_px(asset_id: String, cell_px: float) -> Vector2:
	match MapAssets.kind(asset_id):
		"image", "video":
			var px := MapAssets.image_size(asset_id)
			if px.x <= 0.0:
				px = LibDefaults.pixel_size(Library.get_item(asset_id))
			return px * cell_px / maxf(0.001, MapAssets.ppc(asset_id)) if px.x > 0.0 else Vector2.ZERO
		"composite":
			var c := MapComposite.new()
			c.setup(MapAssets.composite_doc(asset_id), cell_px)
			var s := c.get_bounds().size
			c.free()
			return s
	return Vector2.ZERO


## Scale factor of a map object / scene item after the swap (scale = factor on the natural size).
static func object_scale(old_scale: float, old_nat: Vector2, new_nat: Vector2, mode: String) -> float:
	if mode == KEEP_SCALE or old_nat.x <= 0.0 or new_nat.x <= 0.0:
		return old_scale
	return clampf(old_scale * maxf(old_nat.x, old_nat.y) / maxf(new_nat.x, new_nat.y), 0.01, 100.0)


## Token size in cells after the swap (footprint: the same cells; scale factor: the size follows the pictures' natural
## sizes).
static func token_size(old_size: float, old_nat: Vector2, new_nat: Vector2, mode: String) -> float:
	if mode == FOOTPRINT or old_nat.x <= 0.0 or new_nat.x <= 0.0:
		return old_size
	return clampf(snappedf(old_size * maxf(new_nat.x, new_nat.y) / maxf(old_nat.x, old_nat.y), 0.25), 0.25, 12.0)


## Swap the picture of a map image dictionary (pos = top-left; scale is px → map px). Keeps the centre. old_size /
## new_size = unscaled picture px of the old / new picture (ZERO = unknown: the scale stays). cell_px = map grid.
## wave 11 (fitlibrary, M12): `grid` (the map grid, optional) — a new picture WITH a stored alignment record is put onto
## that grid with it (MapFit.place, its lattice node nearest the old middle on the nearest map node; the record's cells
## win over footprint / scale factor), and the instance carries the record's own cells / anchor.
static func apply_image(d: Dictionary, new_id: String, mode: String, cell_px: float, old_size: Vector2, new_size: Vector2, grid: Dictionary = {}) -> void:
	var old_id := str(d.get("asset_id", ""))
	var center := MapAlign.image_center(d, old_size) if old_size.x > 0.0 else Vector2.INF
	var sc := Store.f(d.get("scale", 1.0), 1.0)
	var st0 := Store.v2(d.get("stretch", [1.0, 1.0]), Vector2.ONE)
	if st0.x <= 0.0 or st0.y <= 0.0:
		st0 = Vector2.ONE
	var st1 := st0
	# fitcore-fix (wave 11): an instance that FOLLOWS its asset (asset_ppc > 0) is drawn for the old asset's y / x cell
	# aspect (asset_ppc_y / asset_ppc; a missing key = 1, uniform). The new asset has its own aspect, and asset_ppc_y is
	# written for it below, so follow_image would never repair a stale y factor: carry the shown cell ratio over to the
	# new picture's aspect now (an aligned ↔ uniform swap keeps square cells; a deliberate extra stretch stays).
	var follows := Store.f(d.get("asset_ppc", 0.0)) > 0.0 and Library.has_item(new_id)
	if follows:
		var was := Store.f(d.get("asset_ppc", 0.0))
		var asp_old := Store.f(d.get("asset_ppc_y", was), was) / was if d.has("asset_ppc_y") else 1.0
		var asp_new := LibDefaults.aspect_for(Library.get_item(new_id))
		if asp_old > 0.0 and asp_new > 0.0 and not is_equal_approx(asp_old, asp_new):
			var ry := (st0.y / st0.x) * asp_old / asp_new
			st1 = Vector2(1.0, 1.0 if absf(ry - 1.0) < 0.000000001 else ry) * st0.x
	if old_size.x > 0.0 and new_size.x > 0.0:
		if mode == FOOTPRINT:
			if st1 == st0:
				sc = sc * maxf(old_size.x, old_size.y) / maxf(new_size.x, new_size.y)
			else:
				# the y stretch changes with the swap: keep the longer side of the SHOWN footprint
				var o_sh := old_size * st0
				var n_sh := new_size * st1
				sc = sc * maxf(o_sh.x, o_sh.y) / maxf(0.001, maxf(n_sh.x, n_sh.y))
		else:
			# the same factor on each picture's own natural size (picture px per cell of the asset)
			sc = sc * MapAssets.ppc(old_id) / maxf(0.001, MapAssets.ppc(new_id))
	d["asset_id"] = new_id
	d["scale"] = clampf(sc, 0.0005, 1000.0)
	if st1 != st0:
		d["stretch"] = [st1.x, st1.y]
	if follows:
		d["asset_ppc"] = LibDefaults.ppc_for(Library.get_item(new_id))   # keeps following its (new) asset's size
		# fitcore (wave 11): the per-axis follow value of the NEW asset (a missing key = uniform) — it now describes
		# what is drawn (the stretch above), so later record changes are followed from here
		var asp := LibDefaults.aspect_for(Library.get_item(new_id))
		if d.has("asset_ppc_y") or not is_equal_approx(asp, 1.0):
			d["asset_ppc_y"] = float(d["asset_ppc"]) * asp
		LibDefaults.stamp_align(d, Library.get_item(new_id))   # fitcore-fix: the NEW asset's record offset (or none)
	d["ppc"] = 0.0   # the old picture's own grid calibration does not describe the new picture
	d.erase("ppc_y")   # fitcore-fix: … nor does its per-axis one (a missing key = uniform)
	if center != Vector2.INF and new_size.x > 0.0:
		var st := Store.v2(d.get("stretch", [1.0, 1.0]), Vector2.ONE)
		d["pos"] = Store.arr(center - (new_size * st * Store.f(d["scale"], 1.0) * 0.5).rotated(deg_to_rad(Store.f(d.get("rotation", 0.0)))))
	if MapAssets.kind(new_id) == "video" and not d.has("video_audio"):
		d["video_audio"] = false
	apply_record(d, new_id, grid, new_size, center)


## wave 11 (fitlibrary, M12): place a map image whose picture has a STORED alignment record onto `grid` with it (near
## `near` map px; INF = its middle). Returns false (nothing changed) without a record / grid or when the grid does not
## fit (type, a free angle).
static func apply_record(d: Dictionary, asset_id: String, grid: Dictionary, natural: Vector2, near: Vector2 = Vector2.INF) -> bool:
	if grid.is_empty() or natural.x <= 0.0 or natural.y <= 0.0 or not Library.has_item(asset_id):
		return false
	var it := Library.get_item(asset_id)
	if not MapFit.has_align(it):
		return false
	var rec := MapFit.record(it)
	if not MapFit.supported(grid, rec, d):
		return false
	if not MapFit.place(d, natural, rec, grid, near):
		return false
	var p := MapFit.ppc(rec)
	var o := MapFit.offset(rec)
	d["ppc"] = snappedf(p.x, 0.0001)
	d["ppc_y"] = snappedf(p.y, 0.0001)
	d["grid_origin"] = [o.x, o.y]
	return true


static func _num(v: float) -> String:
	return str(snappedf(v, 0.1)).trim_suffix(".0")
