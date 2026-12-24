class_name LibImportPanel
extends VBoxContainer
## wave 10 (KEY assets): the IMPORT PREVIEW (user decision D7) — a list of the pictures about to be imported with a
## thumbnail (decoded on a worker thread), the size detected from the file name / picture ("2 × 2 cells · from the file
## name"), a layer per file and include / exclude, plus SHARED DEFAULTS for all of them (layer, visible, lock, size
## mode, label, Token / Picture for Characters). Used for folder drops and multi-file Finder drops onto the Play and
## map editor canvases, and for the library's own "Import files / folder".
##
##   LibImportPanel.open_dialog(owner, paths, {place: bool, view_key: "play" | "editor" | "library"}, func(res): …)
##   res = {paths (the original paths: folders keep their subfolder tags), opts (for Library.import_paths: defaults,
##          per_path, exclude, only), rows: [{path, frame}] (included pictures), char_mode, place}
## The caller imports and, when place is set, places Library's result path_ids on their layers.
## assets-fix: WHAT IS LISTED IS WHAT IS IMPORTED — opts.only names every ticked file; other importable files of a
## folder (sounds, archives, packs, UVTT maps) are listed too (no layer; ticked by default only in the library, a canvas
## drop places pictures), files past LibDrop.FOLDER_MAX are imported only with "Also import the N files …" ticked.
## The folder walk runs once, on a worker (LibDrop.collect_async), and the result is passed in as opts.collected.
## Videos: "As video map" (the Maps layer, today's behaviour) or "As animated picture (token / effect)" (any other
## layer) – one choice for all videos in the shared defaults, or per video through its layer. -> per_path video_as.

signal changed

const THUMB := 48
const COL_FILE := 0
const COL_SIZE := 1
const COL_LAYER := 2

var paths := PackedStringArray()
var files := PackedStringArray()      # listed pictures / videos
var others := PackedStringArray()     # assets-fix: listed sounds, archives, packs, UVTT maps
var extra := PackedStringArray()      # assets-fix: importable files past the listed ones
var view_key := "library"
var place := false

var tree: Tree
var _rows: Array = []                 # [{path, item: TreeItem, frame, detected, kind}]
var _layer_all: OptionButton
var _visible: CheckBox
var _lock: OptionButton
var _mode: OptionButton
var _mode_val: SpinBox
var _label: OptionButton
var _label_text: LineEdit
var _char: OptionButton
var _count: Label
var _head: Label
var _place_check: CheckBox
var _extra_check: CheckBox
var _videos: OptionButton             # "map" | "anim" for every listed video (null when there is none)
var _job := {"cancel": false}
var _scans: Array = []                # one {done} per batch of files a worker reads (more can be dropped onto the preview)
## wave 11 (fitlibrary): alignment records made in the preview, per file (ORIGINAL picture px) → opts.per_path[path].align
var aligns: Dictionary = {}
const ALIGN_BUTTON := 7


## Build for these dropped / picked paths. opts.collected = LibDrop.collect_files() of them (walked on a worker by the
## caller); without it the paths are walked here (synchronously: tests, single files).
func setup(p_paths: PackedStringArray, opts: Dictionary = {}) -> void:
	paths = p_paths
	view_key = str(opts.get("view_key", "library"))
	place = bool(opts.get("place", false))
	var col: Dictionary = opts["collected"] if opts.get("collected") is Dictionary else LibDrop.collect_files(p_paths)
	files = col.get("files", PackedStringArray())
	others = col.get("others", PackedStringArray())
	extra = col.get("extra", PackedStringArray())
	_build(not extra.is_empty())
	_start_scan(files)


## Are non-picture files ticked by default? In the library yes; a canvas drop is about pictures to place.
func _others_default() -> bool:
	return view_key == "library" or not place


func _build(more: bool) -> void:
	add_theme_constant_override("separation", UI.s(10))
	_head = UI.label(tr("%d pictures") % files.size() if files.size() != 1 else tr("1 picture"), "H3")
	var sub := UI.muted(tr("Choose a layer per picture or one for all. The defaults below become the library defaults of the new pictures."), true)
	sub.theme_type_variation = "Small"
	add_child(UI.vbox([_head, sub], 2))
	if not others.is_empty():
		var oth := UI.muted(tr("Also listed: %d other files (sounds, archives …) – they go into the library only, without a layer.") % others.size(), true)
		oth.theme_type_variation = "Small"
		add_child(oth)
	if more:
		# one line: the cap warning IS the checkbox for the files past it
		_extra_check = UI.check(tr("Only the first %d files are listed – also import the other %d (into the library, not placed)") % [LibDrop.FOLDER_MAX, extra.size()], view_key == "library")
		_extra_check.add_theme_color_override("font_color", AppTheme.WARNING)
		_extra_check.add_theme_color_override("font_hover_color", AppTheme.WARNING)
		_extra_check.add_theme_color_override("font_pressed_color", AppTheme.WARNING)
		_extra_check.toggled.connect(func(_on: bool) -> void: _update_count())
		add_child(_extra_check)
	# ---- shared defaults
	var layer_items: Array = [[tr("Detected per picture"), ""]]
	for f: String in LibDefaults.FRAMES:
		layer_items.append([MapLayers.label(f), f])
	_layer_all = UI.option(layer_items, "", func(v: Variant) -> void: _set_all_frames(str(v)))
	for i in range(1, _layer_all.item_count):
		_layer_all.set_item_icon(i, UI.icon(MapLayers.icon(LibDefaults.FRAMES[i - 1]), 14))
	_visible = UI.check(tr("Visible to the players"), true)
	_lock = UI.option([[tr("Automatic (Maps locked)"), "auto"], [tr("Locked"), "on"], [tr("Unlocked"), "off"]], "auto")
	var mode_items: Array = []
	for m: String in LibDefaults.SCALE_MODES:
		mode_items.append([tr(str(LibDefaults.SCALE_LABELS[m])) if m != "auto" else tr("Automatic (file name / picture)"), m])
	_mode = UI.option(mode_items, "auto", func(_v: Variant) -> void: _sync_mode())
	_mode_val = UI.spin(1.0, 4000.0, 1.0, 1.0)
	_mode_val.custom_minimum_size.x = UI.s(90)
	var label_items: Array = []
	for m: String in LibDefaults.LABEL_MODES:
		label_items.append([tr(str(LibDefaults.LABEL_LABELS[m])), m])
	_label = UI.option(label_items, "none", func(_v: Variant) -> void: _sync_mode())
	_label_text = UI.line_edit(tr("Label text"))
	_label_text.custom_minimum_size.x = UI.s(140)
	_char = UI.option([[tr("Tokens (initiative, HP, vision)"), LibDrop.CHAR_TOKEN], [tr("Pictures"), LibDrop.CHAR_PICTURE]], LibDrop.remembered_char(view_key if view_key != "library" else "play"))
	var g := GridContainer.new()
	g.columns = 4
	g.add_theme_constant_override("h_separation", UI.s(10))
	g.add_theme_constant_override("v_separation", UI.s(6))
	g.add_child(UI.label(tr("Layer for all"), "Small"))
	g.add_child(_layer_all)
	g.add_child(UI.label(tr("Lock"), "Small"))
	g.add_child(_lock)
	g.add_child(UI.label(tr("Size on the map"), "Small"))
	g.add_child(UI.hbox([_mode, _mode_val], 4))
	g.add_child(UI.label(tr("Label"), "Small"))
	g.add_child(UI.hbox([_label, _label_text], 4))
	g.add_child(UI.label(tr("On Characters"), "Small"))
	g.add_child(_char)
	g.add_child(UI.spacer())
	g.add_child(_visible)
	var has_video := false
	for p in files:
		has_video = has_video or VideoTools.is_video(p)
	if has_video:
		_videos = UI.option([[tr("As video map"), "map"], [tr("As animated picture (token / effect)"), "anim"]], "map", func(v: Variant) -> void: set_videos_as(str(v)))
		g.add_child(UI.label(tr("Videos"), "Small"))
		g.add_child(_videos)
	var shared := UI.fold(tr("Defaults for all"), UI.margin(g, 4), true)
	add_child(shared)
	# ---- the list
	tree = Tree.new()
	tree.columns = 3
	tree.hide_root = true
	tree.select_mode = Tree.SELECT_ROW
	tree.column_titles_visible = true
	tree.set_column_title(COL_FILE, tr("Picture"))
	tree.set_column_title(COL_SIZE, tr("Detected size"))
	tree.set_column_title(COL_LAYER, tr("Layer"))
	tree.set_column_expand(COL_FILE, true)
	tree.set_column_expand_ratio(COL_FILE, 3)
	tree.set_column_expand(COL_SIZE, true)
	tree.set_column_expand_ratio(COL_SIZE, 2)
	tree.set_column_expand(COL_LAYER, false)
	tree.set_column_custom_minimum_width(COL_LAYER, UI.s(150))
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.custom_minimum_size = UI.sv(560, 220)
	tree.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	tree.item_edited.connect(_on_edited)
	tree.button_clicked.connect(_on_button)
	tree.create_item()
	_list_files(files, others)
	add_child(tree)
	# ---- bottom row
	_count = UI.label("", "Small")
	_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var all := UI.button(tr("All"), "check-check" if UI.has_icon("check-check") else "check", func() -> void: _check_all(true), "Flat")
	var none := UI.button(I18n.t("None##select"), "x", func() -> void: _check_all(false), "Flat")
	var bottom := UI.hbox([_count, all, none], 6)
	if place:
		_place_check = UI.check(tr("Place on the map"), true)
		bottom.add_child(_place_check)
	add_child(bottom)
	_sync_mode()
	_update_count()


## Rows for pictures / videos and the other importable files.
func _list_files(pics: PackedStringArray, rest: PackedStringArray) -> void:
	var root := tree.get_root()
	var layer_names := PackedStringArray()
	for f: String in LibDefaults.FRAMES:
		layer_names.append(MapLayers.label(f))
	var placeholder := UI.icon("image", THUMB * 0.6, AppTheme.FAINT)
	for p in pics:
		var it := tree.create_item(root)
		it.set_cell_mode(COL_FILE, TreeItem.CELL_MODE_CHECK)
		it.set_checked(COL_FILE, true)
		it.set_editable(COL_FILE, true)
		it.set_text(COL_FILE, p.get_file())
		it.set_tooltip_text(COL_FILE, p)
		it.set_icon(COL_FILE, placeholder)
		it.set_icon_max_width(COL_FILE, UI.s(THUMB))
		it.set_text(COL_SIZE, tr("reading …"))
		it.set_custom_color(COL_SIZE, AppTheme.MUTED)
		it.set_cell_mode(COL_LAYER, TreeItem.CELL_MODE_RANGE)
		it.set_text(COL_LAYER, ",".join(layer_names))
		it.set_editable(COL_LAYER, true)
		var fr := "map" if VideoTools.is_video(p) else "prop"
		it.set_range(COL_LAYER, LibDefaults.FRAMES.find(fr))
		_rows.append({"path": p, "item": it, "frame": fr, "detected": fr, "kind": "video" if VideoTools.is_video(p) else "image"})
	# assets-fix: the other importable files, listed so nothing unseen is imported (no thumbnail, no layer)
	var on := _others_default()
	for p in rest:
		var it2 := tree.create_item(root)
		it2.set_cell_mode(COL_FILE, TreeItem.CELL_MODE_CHECK)
		it2.set_checked(COL_FILE, on)
		it2.set_editable(COL_FILE, true)
		it2.set_text(COL_FILE, p.get_file())
		it2.set_tooltip_text(COL_FILE, p)
		it2.set_icon(COL_FILE, UI.icon("music" if LibImport.AUDIO_EXTS.has(p.get_extension().to_lower()) else "package", THUMB * 0.6, AppTheme.FAINT))
		it2.set_icon_max_width(COL_FILE, UI.s(THUMB))
		it2.set_text(COL_SIZE, tr(LibDrop.other_label(p)))
		it2.set_custom_color(COL_SIZE, AppTheme.MUTED)
		it2.set_text(COL_LAYER, tr("Library only"))
		it2.set_custom_color(COL_LAYER, AppTheme.MUTED)
		it2.set_editable(COL_LAYER, false)
		_rows.append({"path": p, "item": it2, "frame": "", "detected": "", "kind": "other"})


## More files or folders (dropped onto the open preview): listed below the others, ticked like them.
func add_paths(more: PackedStringArray) -> void:
	LibDrop.collect_async(more, func(col: Dictionary) -> void:
		var fresh := func(f: String) -> bool: return not _rows.any(func(r: Dictionary) -> bool: return str(r["path"]) == f)
		var room := maxi(0, LibDrop.FOLDER_MAX - _rows.size())
		var pics := PackedStringArray(Array(col["files"]).filter(fresh).slice(0, room))
		var rest := PackedStringArray(Array(col["others"]).filter(fresh).slice(0, maxi(0, room - pics.size())))
		if pics.is_empty() and rest.is_empty():
			App.toast(tr("Nothing new to import in what you dropped."), "info")
			return
		if bool(col["more"]):
			App.toast(tr("Only the first %d files are listed.") % LibDrop.FOLDER_MAX, "warning")
		paths.append_array(more)
		files.append_array(pics)
		others.append_array(rest)
		_list_files(pics, rest)
		_head.text = tr("%d pictures") % files.size() if files.size() != 1 else tr("1 picture")
		_start_scan(pics)
		_update_count())


func _sync_mode() -> void:
	var m := str(UI.option_value(_mode))
	_mode_val.visible = m != "auto"
	_mode_val.suffix = tr(" px") if m == "dpi" else tr(" cells")
	_mode_val.step = 1.0 if m == "dpi" else 0.5
	_mode_val.min_value = 8.0 if m == "dpi" else 0.5
	if m == "dpi" and _mode_val.value < 8.0:
		_mode_val.value = 140.0
	elif m != "dpi" and _mode_val.value > 250.0:
		_mode_val.value = 1.0
	_label_text.visible = str(UI.option_value(_label)) == "custom"
	_refresh_sizes()


func _set_all_frames(f: String) -> void:
	for r: Dictionary in _rows:
		if str(r["kind"]) == "other":
			continue
		r["frame"] = f if not f.is_empty() else str(r["detected"])
		(r["item"] as TreeItem).set_range(COL_LAYER, LibDefaults.FRAMES.find(str(r["frame"])))
	_refresh_sizes()
	_sync_videos_choice()
	changed.emit()


## The shared "Videos" choice follows the rows: all listed videos video maps -> "map", all animated pictures ->
## "anim" (mixed: left as it is).
func _sync_videos_choice() -> void:
	if _videos == null:
		return
	var seen := {}
	for r: Dictionary in _rows:
		if str(r["kind"]) == "video":
			seen[video_as(r)] = true
	if seen.size() == 1 and str(UI.option_value(_videos)) != str(seen.keys()[0]):
		UI.option_select(_videos, str(seen.keys()[0]))


func _check_all(on: bool) -> void:
	for r: Dictionary in _rows:
		(r["item"] as TreeItem).set_checked(COL_FILE, on)
	_update_count()


## wave 11 (fitlibrary): the "Align …" button of a map row → the 3-step tool on the file (before the import).
func _on_button(it: TreeItem, _column: int, id: int, mouse_button: int) -> void:
	if id != ALIGN_BUTTON or mouse_button != MOUSE_BUTTON_LEFT:
		return
	for r: Dictionary in _rows:
		if r["item"] == it:
			open_align(str(r["path"]))
			return


## Open the alignment tool for one listed file (also tests / drivers: returns the dialog content).
func open_align(path: String) -> LibAlignDialog:
	var r := _row(path)
	if r.is_empty():
		return null
	var start: Dictionary = aligns.get(path, {})
	if start.is_empty() and r.has("fake"):
		var meta: Dictionary = (r["fake"] as Dictionary).get("meta", {})
		var gp := Store.f(meta.get("grid_px", 0.0))
		if gp >= 8.0:
			start = MapFit.make("square", Vector2(gp, gp), Vector2.ZERO)
	return LibAlignDialog.open(self, {"path": path, "record": start,
		"note": "Done keeps the alignment for this import (saved on the picture when it is imported)."},
		func(rec: Dictionary) -> void: set_align(path, rec))


## Use an alignment record for one file (the dialog's Done; tests / drivers). {} removes it.
func set_align(path: String, rec: Dictionary) -> void:
	if rec.is_empty():
		aligns.erase(path)
	else:
		aligns[path] = MapFit.normalized(rec)
	var r := _row(path)
	if not r.is_empty():
		_refresh_row(r)
	changed.emit()


func _row(path: String) -> Dictionary:
	for r: Dictionary in _rows:
		if str(r["path"]) == path and str(r["kind"]) != "other":
			return r
	return {}


## Map rows (Maps layer, video maps) can be aligned before the import.
static func _alignable(r: Dictionary) -> bool:
	return str(r.get("frame", "")) == "map"


## How a listed video is imported: "map" (video map, on the Maps layer) or "anim" (animated picture, any other layer).
static func video_as(r: Dictionary) -> String:
	return "map" if str(r.get("frame", "")) == "map" else "anim"


## Every listed video as video maps ("map") or animated pictures ("anim": on the Characters layer, a token).
func set_videos_as(how: String) -> void:
	for r: Dictionary in _rows:
		if str(r["kind"]) != "video":
			continue
		r["frame"] = "map" if how == "map" else "character"
		(r["item"] as TreeItem).set_range(COL_LAYER, LibDefaults.FRAMES.find(str(r["frame"])))
		_refresh_row(r)
	if _videos != null and str(UI.option_value(_videos)) != how:
		UI.option_select(_videos, how)
	_update_count()
	changed.emit()


func _sync_align_button(r: Dictionary) -> void:
	var it: TreeItem = r["item"]
	var want := _alignable(r)
	var has := it.get_button_count(COL_SIZE) > 0
	if want and not has:
		it.add_button(COL_SIZE, UI.icon("crosshair", 16, AppTheme.ACCENT), ALIGN_BUTTON, false, tr("Align … – fit the picture's own grid (offset, size, refine) before the import"))
	elif not want and has:
		it.erase_button(COL_SIZE, 0)


func _on_edited() -> void:
	var it := tree.get_edited()
	for r: Dictionary in _rows:
		if r["item"] == it and str(r["kind"]) != "other":
			r["frame"] = LibDefaults.FRAMES[clampi(int(it.get_range(COL_LAYER)), 0, LibDefaults.FRAMES.size() - 1)]
			_refresh_row(r)
	_sync_videos_choice()
	_update_count()
	changed.emit()


func _update_count() -> void:
	var n := 0
	for r: Dictionary in _rows:
		if (r["item"] as TreeItem).is_checked(COL_FILE):
			n += 1
	_count.text = tr("%d of %d selected") % [n, _rows.size()]
	if _extra_check != null and _extra_check.button_pressed:
		_count.text += "  ·  " + tr("+ %d not listed") % extra.size()


## Included PICTURE rows [{path, frame}] — what gets placed (tests too).
func included() -> Array:
	var out: Array = []
	for r: Dictionary in _rows:
		if str(r["kind"]) != "other" and (r["item"] as TreeItem).is_checked(COL_FILE):
			out.append({"path": str(r["path"]), "frame": str(r["frame"])})
	return out


## Check / uncheck one file (tests / drivers).
func set_included(path: String, on: bool) -> void:
	for r: Dictionary in _rows:
		if str(r["path"]) == path:
			(r["item"] as TreeItem).set_checked(COL_FILE, on)
	_update_count()


## Tick "Also import the N files that are not listed" (tests / drivers).
func set_extra(on: bool) -> void:
	if _extra_check != null:
		_extra_check.button_pressed = on
	_update_count()


## Every file that will be imported (ticked rows + the unlisted ones when ticked) — opts.only.
func import_set() -> Dictionary:
	var out := {}
	for r: Dictionary in _rows:
		if (r["item"] as TreeItem).is_checked(COL_FILE):
			out[str(r["path"])] = true
	if _extra_check != null and _extra_check.button_pressed:
		for p in extra:
			out[p] = true
	return out


## Set the layer of one file (tests / drivers).
func set_frame(path: String, frame: String) -> void:
	for r: Dictionary in _rows:
		if str(r["path"]) == path and LibDefaults.FRAMES.has(frame) and str(r["kind"]) != "other":
			r["frame"] = frame
			(r["item"] as TreeItem).set_range(COL_LAYER, LibDefaults.FRAMES.find(frame))
			_refresh_row(r)
	_sync_videos_choice()


func row_info(path: String) -> Dictionary:
	for r: Dictionary in _rows:
		if str(r["path"]) == path:
			return {"frame": r["frame"], "detected": r["detected"], "size": (r["item"] as TreeItem).get_text(COL_SIZE), "included": (r["item"] as TreeItem).is_checked(COL_FILE), "has_thumb": r.has("thumb"), "video_as": video_as(r) if str(r["kind"]) == "video" else "",
				"align_button": (r["item"] as TreeItem).get_button_count(COL_SIZE) > 0, "aligned": aligns.has(path)}
	return {}


## The shared defaults record (without the layer — that is per file).
func shared_defaults() -> Dictionary:
	var d := {"visible": _visible.button_pressed}
	match str(UI.option_value(_lock)):
		"on":
			d["locked"] = true
		"off":
			d["locked"] = false
	var m := str(UI.option_value(_mode))
	if m != "auto":
		d["scale_mode"] = m
		d[m] = _mode_val.value
	var lm := str(UI.option_value(_label))
	if lm != "none":
		d["label_mode"] = lm
		if lm == "custom":
			d["custom_label"] = _label_text.text.strip_edges()
	return d


## What to import: {paths, opts, rows, char_mode, place}.
func result() -> Dictionary:
	var per := {}
	var exclude := {}
	var rows := included()
	for r: Dictionary in _rows:
		if (r["item"] as TreeItem).is_checked(COL_FILE):
			if str(r["kind"]) != "other":
				per[str(r["path"])] = {"defaults": {"frame": str(r["frame"])}}
				if str(r["frame"]) != str(r["detected"]) or not str(UI.option_value(_layer_all)).is_empty():
					per[str(r["path"])]["chosen"] = true      # by the user: counts more than the open own folder
				if str(r["kind"]) == "video":
					per[str(r["path"])]["video_as"] = video_as(r)
				if aligns.has(str(r["path"])) and _alignable(r):
					per[str(r["path"])]["align"] = (aligns[str(r["path"])] as Dictionary).duplicate()   # wave 11 (fitlibrary)
		else:
			exclude[str(r["path"])] = true
	var opts := {"defaults": shared_defaults(), "per_path": per, "only": import_set()}
	if not exclude.is_empty():
		opts["exclude"] = exclude
	return {"paths": paths, "opts": opts, "rows": rows, "char_mode": str(UI.option_value(_char)),
		"place": place and (_place_check == null or _place_check.button_pressed)}

# ---------------------------------------------------------------- detection + thumbnails (worker)

func _start_scan(which: PackedStringArray) -> void:
	if which.is_empty():
		return
	var mark := {"done": false}
	_scans.append(mark)
	Store.spawn(LibImportPanel._scan_job.bind(which.duplicate(), _job, get_instance_id(), mark), "Import preview")


static func _scan_job(list: PackedStringArray, job: Dictionary, oid: int, mark: Dictionary) -> void:
	_scan(list, job, oid)
	mark["done"] = true


static func _scan(list: PackedStringArray, job: Dictionary, oid: int) -> void:
	var batch: Array = []
	var last := Time.get_ticks_msec()
	for p in list:
		if bool(job.get("cancel", false)) or Store.quitting():
			return
		var info := {"path": p}
		if VideoTools.is_video(p):
			info["kind"] = "video"
			info["category"] = "map_video"
		else:
			var ext := p.get_extension().to_lower()
			var head := LibImport._file_head(p, 262144)
			var size := LibImport.image_size_from_header(head, ext)
			var img: Image = LibImport.load_image(p)
			if img != null and (size.x <= 0 or size.y <= 0):
				size = img.get_size()
			info["w"] = size.x
			info["h"] = size.y
			var guess := LibImport.guess_image(p.get_file(), [], size.x, size.y)
			info["category"] = str(guess["category"])
			info["meta"] = guess["meta"]
			if img != null and not img.is_empty():
				info["thumb"] = LibImport.make_thumb(img, UI.s(THUMB) if UI.scale > 0.0 else THUMB)
		batch.append(info)
		if Time.get_ticks_msec() - last > 120 or batch.size() >= 12:
			_deliver.call_deferred(oid, batch)
			batch = []
			last = Time.get_ticks_msec()
	if not batch.is_empty():
		_deliver.call_deferred(oid, batch)


static func _deliver(oid: int, batch: Array) -> void:
	var o := instance_from_id(oid)
	if o != null and is_instance_valid(o) and o is LibImportPanel:
		(o as LibImportPanel)._apply_scan(batch)


func _apply_scan(batch: Array) -> void:
	for info: Dictionary in batch:
		for r: Dictionary in _rows:
			if str(r["path"]) != str(info["path"]) or str(r["kind"]) == "other":
				continue
			var meta: Dictionary = (info.get("meta", {}) as Dictionary).duplicate()
			meta["w"] = info.get("w", 0)
			meta["h"] = info.get("h", 0)
			r["fake"] = {"kind": str(info.get("kind", "image")), "category": str(info.get("category", "")), "meta": meta, "name": str(info["path"]).get_file().get_basename()}
			var det := LibDefaults.frame_for(r["fake"])
			if det.is_empty():
				det = "prop"
			var follows := str(r["frame"]) == str(r["detected"]) and str(UI.option_value(_layer_all)).is_empty()
			r["detected"] = det
			if follows:
				r["frame"] = det
				(r["item"] as TreeItem).set_range(COL_LAYER, LibDefaults.FRAMES.find(det))
			if info.get("thumb") is Image:
				r["thumb"] = true
				(r["item"] as TreeItem).set_icon(COL_FILE, ImageTexture.create_from_image(info["thumb"]))
			_refresh_row(r)
	changed.emit()


## Size text of a row for its CHOSEN layer and the shared size mode (D6: WxH = map grid on Maps, footprint elsewhere).
func _refresh_row(r: Dictionary) -> void:
	var it: TreeItem = r["item"]
	if str(r.get("kind", "")) != "other":
		_sync_align_button(r)
	var al: Dictionary = aligns.get(str(r["path"]), {})
	if not al.is_empty() and _alignable(r):
		var p := MapFit.ppc(al)
		var txt := tr("Aligned · %s · %s × %s px") % [I18n.t(str(MapFit.TYPE_LABELS[MapFit.type_of(al)])), LibDetail._px_text(p.x), LibDetail._px_text(p.y)]
		it.set_text(COL_SIZE, txt)
		it.set_tooltip_text(COL_SIZE, txt)   # a narrow column trims it
		it.set_custom_color(COL_SIZE, AppTheme.SUCCESS)
		return
	if not r.has("fake"):
		return
	var fake: Dictionary = (r["fake"] as Dictionary).duplicate(true)
	if str(fake["kind"]) == "video":
		it.set_text(COL_SIZE, tr("Video map") if str(r["frame"]) == "map" else tr("Animated picture"))
		return
	var meta: Dictionary = fake["meta"]
	var lm := LibDefaults.meta_for_layer(str(r["path"]).get_file().get_basename(), Store.f(meta.get("w", 0)), Store.f(meta.get("h", 0)), str(r["frame"]))
	if not lm.is_empty():
		for k in ["ppc", "size_source", "grid_px", "grid_source", "grid_guess", "cols", "rows"]:
			meta.erase(k)
		meta.merge(lm, true)
	fake["defaults"] = shared_defaults()
	var txt := LibDefaults.size_text(fake)
	if str(r["frame"]) == "map" and not lm.is_empty() and lm.has("cols"):
		txt = tr("Map grid %d × %d · from the file name") % [int(lm["cols"]), int(lm["rows"])]
	it.set_text(COL_SIZE, txt)
	it.set_custom_color(COL_SIZE, AppTheme.TEXT if (not lm.is_empty() or str(fake["defaults"].get("scale_mode", "auto")) != "auto") else AppTheme.MUTED)


func _refresh_sizes() -> void:
	for r: Dictionary in _rows:
		_refresh_row(r)


func scan_done() -> bool:
	return _scans.all(func(m: Dictionary) -> bool: return m["done"])


func _exit_tree() -> void:
	_stop_scan()


## assets-fix: also when the panel is freed without ever entering the tree (the worker stops then).
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_stop_scan()


## Never waits for the picture being decoded: the worker only knows this panel's id, Store joins it later (not MapTasks:
## the editor waits for those when it saves).
func _stop_scan() -> void:
	_job["cancel"] = true

# ---------------------------------------------------------------- dialog

## Show the preview as a dialog. on_import.call(result()) when the GM confirms with at least one picture. Paths
## without any picture / video (e.g. only sounds or archives) skip the preview: on_import gets a plain result.
## opts.collected: the caller's LibDrop.collect_async() result (no second walk).
static func open_dialog(owner: Node, p_paths: PackedStringArray, opts: Dictionary, on_import: Callable) -> LibImportPanel:
	var panel := LibImportPanel.new()
	panel.setup(p_paths, opts)
	if panel.files.is_empty():
		panel.queue_free()
		on_import.call({"paths": p_paths, "opts": {}, "rows": [], "char_mode": LibDrop.CHAR_TOKEN, "place": false})
		return null
	var go := func() -> void:
		var res := panel.result()
		if (res["opts"]["only"] as Dictionary).is_empty():
			App.toast(I18n.t("Nothing selected – nothing was imported."), "info")
			return
		on_import.call(res)
	var ok_text := I18n.t("Import and place") if bool(opts.get("place", false)) else I18n.t("Import")
	var d := UI.dialog(owner, I18n.t("Import pictures"), panel, go, ok_text, 760, 520)
	d.get_ok_button().disabled = false
	FileDrop.on(panel, func(more: PackedStringArray) -> bool:
		panel.add_paths(more)
		return true, {"whole": true})
	return panel
