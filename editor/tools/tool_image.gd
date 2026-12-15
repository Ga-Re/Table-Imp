extends EdTool
## Kartenbild (I): big background images AND animated video maps (library kinds image + video).
## Add from the library or import a file (videos are converted by the library on import), then
## position / scale / fade / lock; I18n.t("Fit map to image") resizes the map to the image.

const IMAGE_EXT := "*.png,*.jpg,*.jpeg,*.webp,*.bmp,*.tga,*.svg"
const VIDEO_EXT := "*.mp4,*.m4v,*.mov,*.webm,*.mkv,*.avi,*.ogv"


## File dialog filters with translated descriptions.
static func image_filters() -> Array:
	return [IMAGE_EXT + ";" + I18n.t("Images"), VIDEO_EXT + ";" + I18n.t("Videos (animated maps)")]

var _asset := ""
var _moving := false
var _list: ItemList
var _form: EdForm
var _box: VBoxContainer
var _sel_box: VBoxContainer
var _last_sel := ""


func hint() -> String:
	if ed.arr("image").is_empty():
		return I18n.t("No map image yet: “From library …” or “Import file …” (image or video) – or drag a file from Finder onto the map")
	return I18n.t("Click selects a map image · unlocked images can be dragged · position, scale and opacity in the options")


func is_video(asset_id: String) -> bool:
	return MapAssets.kind(asset_id) == "video" or str(Library.get_item(asset_id).get("kind", "")) == "video"


func image_size(image_id: String) -> Vector2:
	var n := view.get_item_node("image", image_id)
	if n != null:
		return n.call("get_size")
	var it := ed.find("image", image_id)
	return MapAssets.image_size(str(it.get("asset_id", "")))


func accept_asset(item: Dictionary) -> bool:
	if not str(item.get("kind", "")) in ["image", "video"]:
		return false
	_asset = str(item.get("id", ""))
	return true


## Add the accepted asset as a map image with its top-left corner at p. The first image of an
## otherwise empty map also sets the map size (and the grid, if the file name told us).
func place_at(p: Vector2) -> String:
	if _asset.is_empty():
		return ""
	var item := Library.get_item(_asset)
	# overlay-fix (N3): a scene never takes its size from a picture (like EdAssets / EdMapPanel)
	var first := ed.arr("image").is_empty() and ed.arr("wall").is_empty() and ed.arr("object").is_empty() and not ed.scene.active()
	var img := Model.map_image(_asset)
	# wave 10 (assets): the asset's defaults (visible, rotation, label; map images stay locked unless it says otherwise)
	LibDefaults.apply_to(img, item, "image")
	if not LibDefaults.raw(item).has("locked"):
		img["locked"] = true
	img["pos"] = Store.arr(Vector2.ZERO if first else p.round())
	if not first:
		# assets-fix (D3, one resolver): sized like Play sizes the asset on the Maps layer, and live from now on; the
		# middle of the picture stays where the caller put the middle of the unscaled picture
		ed.assets.size_from_asset(img, item)
		var nat := image_size_of_item(item)
		if nat.x > 0.0 and nat.y > 0.0:
			img["pos"] = Store.arr((p + nat * 0.5 - nat * Store.f(img["scale"], 1.0) * 0.5).round())
	if is_video(_asset):
		img["video_audio"] = false
	ed.hist.begin(I18n.t("Add map image"))
	ed.add_items(I18n.t("Add map image"), [{"kind": "image", "item": img}])
	# background images belong below everything else on their layer
	var a := ed.arr("image")
	a.erase(img)
	a.append(img)
	if first:
		var meta: Dictionary = item.get("meta", {})
		var size := Vector2(Store.f(meta.get("w", 0)), Store.f(meta.get("h", 0)))
		if size.x > 0.0 and size.y > 0.0:
			ed.hist.touch_section("size")
			doc()["size"] = [size.x, size.y]
			ed.notify_section("size")
			var gp := Store.f(meta.get("grid_px", 0))
			if gp >= 8.0:
				ed.hist.touch_section("grid")
				doc()["grid"]["px"] = gp
				ed.notify_section("grid")
	ed.hist.commit()
	if first:
		view.fit()
	_asset = ""
	_rebuild_list()
	return str(img["id"])


func add_from_library() -> void:
	AssetPicker.pick(ed, {"kind": ["image", "video"]}, func(item: Dictionary) -> void:
		if accept_asset(item):
			place_at(view.get_center() - image_size_of_item(item) * 0.5), I18n.t("Choose a map image or video map"))


func image_size_of_item(item: Dictionary) -> Vector2:
	var meta: Dictionary = item.get("meta", {})
	return Vector2(Store.f(meta.get("w", 0)), Store.f(meta.get("h", 0)))


func import_file(replace_id: String = "") -> void:
	UI.pick_file(ed, func(path: String) -> void: import_path(path, replace_id), "open", image_filters(), I18n.t("Import map image or video"))


## Import a file through the library (videos get converted) and place / replace with the result.
func import_path(path: String, replace_id: String = "") -> void:
	var opts := {} if VideoTools.is_video(path) else {"category": "map_image"}
	ed.import_files(PackedStringArray([path]), func(ids: Array) -> void:
		for id: Variant in ids:
			var it := Library.get_item(str(id))
			if str(it.get("kind", "")) in ["image", "video"]:
				if replace_id.is_empty():
					if accept_asset(it):
						place_at(view.get_center() - image_size_of_item(it) * 0.5)
						App.toast(I18n.t("Video map added.") if str(it.get("kind", "")) == "video" else I18n.t("Map image added."), "success")
				else:
					replace_asset(replace_id, str(it["id"]))
				return
		App.toast(I18n.t("The file did not contain an image or video."), "warning"), opts)


func replace_asset(image_id: String, asset_id: String) -> void:
	ed.edit(I18n.t("Replace map image"), [{"kind": "image", "id": image_id}], func(d: Dictionary) -> void:
		d["asset_id"] = asset_id
		if is_video(asset_id) and not d.has("video_audio"):
			d["video_audio"] = false)
	_rebuild_list()


## Resize the map to the image (image moves to the origin, rotation is reset).
func fit_map_to_image(image_id: String) -> void:
	if not ed.scene.allow("size"):
		return   # overlay-fix (N3): the map size belongs to the map file
	var it := ed.find("image", image_id)
	if it.is_empty():
		return
	var size := image_size(image_id) * Store.f(it.get("scale", 1.0), 1.0)
	if size.x < 8.0 or size.y < 8.0:
		App.toast(I18n.t("The image size is not known yet."), "warning")
		return
	var old_pos := Store.v2(it.get("pos", [0, 0]))
	ed.hist.begin(I18n.t("Fit map to image"))
	ed.hist.touch_section("size")
	ed.hist.touch_section("grid")
	if old_pos != Vector2.ZERO:
		# keep everything else aligned with the picture
		for kind: String in MapView.ARRAYS:
			for o: Variant in ed.arr(kind):
				if o is Dictionary:
					ed.hist.touch(kind, str(o.get("id", "")))
					EdOps.translate_item(kind, o, -old_pos)
		var px_cell := maxf(1.0, Store.f(doc()["grid"].get("px", 100.0), 100.0))
		var off := MapProps.wrap_offset(Store.v2(doc()["grid"].get("offset", [0, 0])) - old_pos, px_cell, MapGeo.grid_type(doc()["grid"]))   # wave 11 (iso)
		doc()["grid"]["offset"] = [off.x, off.y]
	else:
		ed.hist.touch("image", image_id)
	it["pos"] = [0.0, 0.0]
	it["rotation"] = 0.0
	doc()["size"] = [roundf(size.x), roundf(size.y)]
	ed.hist.commit()
	view.rebuild()
	view.fit()
	App.toast(I18n.t("The map is now %d × %d px.") % [roundi(size.x), roundi(size.y)], "success")


func use_image_grid(image_id: String) -> void:
	var it := ed.find("image", image_id)
	var meta: Dictionary = Library.get_item(str(it.get("asset_id", ""))).get("meta", {})
	var gp := Store.f(meta.get("grid_px", 0))
	if gp < 8.0 and Store.f(meta.get("cols", 0)) >= 1.0:
		gp = Store.f(meta.get("w", 0)) / Store.f(meta.get("cols", 1))
	if gp < 8.0:
		# fiteditor-fix (M11): the grid tool has no picture calibration any more — "Align map …" fits the picture
		App.toast(I18n.t("No grid size is known for this image – fit it onto the map grid with “Align map …”."))
		ed.begin_align("image", image_id)
		return
	gp *= Store.f(it.get("scale", 1.0), 1.0)
	ed.edit_section(I18n.t("Use grid from image"), "grid", func() -> void: doc()["grid"]["px"] = gp)
	App.toast(I18n.t("Grid: %s px per cell.") % EdOps.num(gp, 0.1), "success")

# ---------------------------------------------------------------- input

func on_press(p: Vector2, m: Dictionary) -> void:
	var hit := view.pick_first(p, ["image"], {"include_locked": true})
	if hit.is_empty():
		ed.clear_selection()
		return
	ed.select([hit])
	_moving = ed.begin_move(p)
	if mod(m, "double"):
		ed.focus_inspector()


func on_move(p: Vector2, m: Dictionary) -> void:
	if _moving:
		ed.update_move(p, m)


func on_release(_p: Vector2, _m: Dictionary) -> void:
	if _moving:
		_moving = false
		ed.end_move(true)


func cancel() -> bool:
	if _moving:
		_moving = false
		ed.end_move(false)
		return true
	return false

# ---------------------------------------------------------------- options

func on_selection_changed() -> void:
	var cur := str(ed.single("image").get("id", ""))
	if cur != _last_sel:
		_last_sel = cur
		_sync_list()
		_build_selected.call_deferred()


func on_doc_changed() -> void:
	_rebuild_list()
	if _form != null and is_instance_valid(_form):
		_form.refresh()


func _rebuild_list() -> void:
	if _list == null or not is_instance_valid(_list):
		return
	_list.clear()
	for it: Variant in ed.arr("image"):
		if not (it is Dictionary):
			continue
		var aid := str(it.get("asset_id", ""))
		var nm := MapAssets.item_name(aid)
		var i := _list.add_item(nm if not nm.is_empty() else I18n.t("(missing image)"), UI.icon("film" if is_video(aid) else "image", 16))
		_list.set_item_metadata(i, str(it.get("id", "")))
		_list.set_item_tooltip(i, I18n.t("Video map (animated)") if is_video(aid) else I18n.t("Map image"))
	_sync_list()


func _sync_list() -> void:
	if _list == null or not is_instance_valid(_list):
		return
	_list.deselect_all()
	for i in _list.item_count:
		if str(_list.get_item_metadata(i)) == _last_sel:
			_list.select(i)


func build_options(box: VBoxContainer) -> void:
	_box = box
	box.add_child(UI.flow([
		UI.primary(I18n.t("From library …"), "library", add_from_library),
		UI.button(I18n.t("Import file …"), "image-plus", func() -> void: import_file(), "", I18n.t("Image (PNG, JPG, WebP) or video (MP4, WebM, MOV …)")),
	], 6))
	if VideoTools.ffmpeg_path().is_empty():
		opt_note(box, I18n.t("Note: importing video maps (MP4, WebM …) needs ffmpeg, e.g. “brew install ffmpeg”. Videos from the library that are already converted work without it."))
	opt_title(box, I18n.t("Images of this map"))
	_list = ItemList.new()
	_list.custom_minimum_size.y = UI.s(96)
	_list.auto_height = true
	_list.max_columns = 1
	LibHover.attach(_list, func(at: Vector2) -> Variant:
		var i := _list.get_item_at_position(at, true)
		return str(ed.find("image", str(_list.get_item_metadata(i))).get("asset_id", "")) if i >= 0 else "")
	_list.item_selected.connect(func(i: int) -> void:
		ed.select([{"kind": "image", "id": str(_list.get_item_metadata(i))}]))
	box.add_child(_list)
	_sel_box = UI.vbox([], 8)
	box.add_child(_sel_box)
	_last_sel = str(ed.single("image").get("id", ""))
	_rebuild_list()
	_build_selected()


func _build_selected() -> void:
	if _sel_box == null or not is_instance_valid(_sel_box):
		return
	UI.clear(_sel_box)
	_form = null
	var it := ed.single("image")
	if it.is_empty():
		opt_note(_sel_box, I18n.t("Click a map image in the list or on the map to edit it. Map images are locked by default so they do not slip while you draw."))
		return
	var id := str(it["id"])
	var video := is_video(str(it.get("asset_id", "")))
	_form = EdForm.new()
	_form.getter = func(path: String) -> Variant: return EdForm.get_value(ed.find("image", id), path)
	_form.setter = func(path: String, value: Variant) -> void:
		ed.edit(I18n.t("Change map image"), [{"kind": "image", "id": id}], func(d: Dictionary) -> void: EdForm.set_value(d, path, value), "image:" + path)
		if path == "layer":
			view.update_layers()
	_form.title(I18n.t("Video map") if video else I18n.t("Map image"))
	EdForms.image(_form, ed.layer_items(["image"]))
	if video:
		_form.check(I18n.t("Play the sound of the video map"), "video_audio", I18n.t("The audio track of the video plays during the game"))
		_form.note(I18n.t("Video maps loop endlessly – in the editor, in play and on the player display."))
	_sel_box.add_child(_form)
	_sel_box.add_child(UI.flow([
		ed.scene.fit_button(func() -> void: fit_map_to_image(id)),
		UI.button(I18n.t("Grid from image"), "grid-3x3", func() -> void: use_image_grid(id), "", I18n.t("Take the grid size from the file name / the metadata of the image")),
		# interact (wave 10, D16): one "Replace image" (library or file) that asks footprint / scale factor every time
		UI.button(I18n.t("Replace image …"), "refresh-cw", func() -> void: ed.replace_image("image", id), "", I18n.t("Pick a new picture from the library or a file")),
		UI.button(I18n.t("Align map …"), "crosshair", func() -> void: ed.begin_align("image", id), "", I18n.t("Fit the picture's own grid exactly onto the map grid: offset, size, refine (3 steps)")),
		UI.button(I18n.t("Remove"), "trash-2", func() -> void: ed.remove_items(I18n.t("Remove map image"), [{"kind": "image", "id": id}])),
	], 6))
