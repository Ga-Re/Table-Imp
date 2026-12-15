class_name LibAlignDialog
extends Control
## wave 11 (KEY fitlibrary): "Align map …" in the LIBRARY — the 3-step alignment tool (MapFitSession + MapFitHost:
## offset · size · refine, loupe, step bar) on its OWN MapView, for ONE picture. The result is the picture's alignment
## record (MapFit, ORIGINAL picture px — the meta.w × meta.h space), independent of any scene.
##
## Sources (opts):
##   item_id   a library picture / video map (videos: the poster frame, Library.request_texture)
##   path      a file that is not imported yet (import preview): decoded on a worker; a video file gets one frame
##             through ffmpeg (no ffmpeg → an honest message: align it after the import)
## The picture is shown through a registered TEMPORARY texture (MapAssets.register_texture), downscaled to
## Library.MAX_TEXTURE_PX; the session works in texture px and the record is converted back to original px (per axis).
##
## The dialog does NOT write anything itself: on_done(record) gets the record ({} never — Cancel / Esc / closing the
## window call nothing). Callers: LibAlignDialog.align_item() (saves on the library item, no undo, then the M6 question),
## the import preview (per-file import option), the "New map from image" dialog (kept until the map is created).
##
##   LibAlignDialog.open(owner, {item_id | path, record?, grid_type?, note?, title?}, func(rec: Dictionary): …)
##   LibAlignDialog.align_item(owner, item_id)     # the library entry points (detail, context menu, banner, defaults)

signal done(record: Dictionary)
signal closed

const TEX_PREFIX := "lib-align-"
## Map px per cell of the dialog's own scene grid (the record does not depend on it).
const CELL := MapFit.REF_PX
## Cells of free map around the picture.
const MARGIN_CELLS := 3.0
## Dialog size (logical px) — fits the minimum window (1100 × 680).
const DIALOG_W := 1000.0
const DIALOG_H := 600.0
## Why "Free rotation" is off in the library (English source, translated at display).
const FREE_ROTATION_WHY := "A picture's alignment keeps 90° steps only. Free rotation is available when you align a placed map in the map editor or in Play."

var view: MapView
var session: MapFitSession
var host: MapFitHost
var doc: Dictionary = {}
var img: Dictionary = {}
## Texture px of the shown picture (= the session's natural size).
var natural := Vector2.ZERO
## Original picture px (the record space).
var orig := Vector2.ZERO
## Original px per texture px, per axis.
var tex_scale := Vector2.ONE
var grid_type := "square"
var start_record: Dictionary = {}
var item_id := ""
var path := ""
var dialog: AcceptDialog
var result_record: Dictionary = {}

var _opts: Dictionary = {}
var _tex_id := ""
var _status: Label
var _note: Label
var _note_box: Control
var _ended := false
var _task := -1
var _guess_px := 0.0


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS
	clip_contents = true
	custom_minimum_size = UI.sv(640, 420)


## Open as a dialog (native window). Returns the dialog content (tests / drivers drive it like the GM).
static func open(owner: Node, opts: Dictionary, on_done: Callable = Callable()) -> LibAlignDialog:
	var dlg := LibAlignDialog.new()
	if on_done.is_valid():
		dlg.done.connect(on_done)
	var title := str(opts.get("title", ""))
	if title.is_empty():
		title = I18n.t("Align map")
		var nm := dlg._source_name(opts)
		if not nm.is_empty():
			title = I18n.t("Align map – %s") % nm
	var d := UI.dialog(owner, title, dlg, Callable(), I18n.t("Close"), DIALOG_W, DIALOG_H)
	d.dialog_close_on_escape = false   # Esc belongs to the session (two-crossings mode, drags); it cancels from there
	d.get_ok_button().visible = false   # the step bar has Done / Cancel
	d.close_requested.connect(dlg._on_window_closed)
	dlg.dialog = d
	dlg.setup(opts)
	return dlg


## The library entry points: align a library picture / video and SAVE the record on it (library write, no undo), then
## ask whether the maps / scenes that use it are updated too (M6, LibAlignUpdate).
static func align_item(owner: Node, id: String) -> LibAlignDialog:
	var it := Library.get_item(id)
	if it.is_empty():
		App.toast(I18n.t("The library entry is gone."), "warning")
		return null
	if str(it.get("kind", "")) == "map":
		open_map_editor(id)
		return null
	if not str(it.get("kind", "")) in ["image", "video"]:
		return null
	return open(owner, {"item_id": id, "note": "Done saves the alignment on the library picture. This cannot be undone."},
		func(rec: Dictionary) -> void: LibAlignUpdate.save_and_ask(owner, id, rec))


## Library items of kind "map": the map editor opens the alignment tool on the map's background (M1).
static func open_map_editor(map_id: String) -> void:
	App.navigate("map_editor", {"map_id": map_id, "align": true})


## Build for opts (see the header). Starts loading the picture.
func setup(opts: Dictionary) -> void:
	_opts = opts
	item_id = str(opts.get("item_id", ""))
	path = str(opts.get("path", ""))
	if opts.get("record") is Dictionary and MapFit.has_align({"meta": {"align": opts["record"]}}):
		start_record = MapFit.normalized(opts["record"])
	elif not item_id.is_empty():
		start_record = MapFit.record(Library.get_item(item_id))
		start_record.erase("state")
	grid_type = str(opts.get("grid_type", MapFit.type_of(start_record) if not start_record.is_empty() else "square"))
	if not MapFit.GRID_TYPES.has(grid_type):
		grid_type = "square"
	view = MapView.new()
	view.name = "AlignView"
	view.set_anchors_preset(Control.PRESET_FULL_RECT)
	view.zoom_max = 12.0
	add_child(view)
	_status = UI.label(I18n.t("Loading the picture …"), "Muted")
	_status.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_status.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_status.grow_vertical = Control.GROW_DIRECTION_BOTH
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size.x = UI.s(420)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_status)
	var note := str(opts.get("note", ""))
	_note = UI.label(I18n.t(note) if not note.is_empty() else "", "Small")
	_note.name = "AlignNote"
	_note.add_theme_color_override("font_color", AppTheme.MUTED)
	_note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# on a small overlay panel: readable over any picture / the helper grid
	_note_box = UI.panel(_note, "Overlay")
	_note_box.name = "AlignNoteBox"
	_note_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_note_box.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_note_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_note_box.offset_left = UI.s(12)
	_note_box.offset_bottom = -UI.s(10)
	_note_box.visible = not note.is_empty()
	add_child(_note_box)
	_load()


func _source_name(opts: Dictionary) -> String:
	var id := str(opts.get("item_id", ""))
	if not id.is_empty():
		return str(Library.get_item(id).get("name", ""))
	var p := str(opts.get("path", ""))
	return p.get_file().get_basename() if not p.is_empty() else ""

# ---------------------------------------------------------------- loading (worker)

func _load() -> void:
	if not item_id.is_empty():
		var it := Library.get_item(item_id)
		if it.is_empty():
			_fail(I18n.t("The library entry is gone."))
			return
		var meta: Dictionary = it.get("meta", {}) if it.get("meta") is Dictionary else {}
		orig = Vector2(Store.f(meta.get("w", 0)), Store.f(meta.get("h", 0)))
		_guess_px = MapProps.item_ppc_estimate(it)
		var oid := get_instance_id()
		Library.request_texture(item_id, func(tex: Texture2D) -> void:
			var o := instance_from_id(oid)
			if o != null and is_instance_valid(o):
				(o as LibAlignDialog)._on_texture(tex))
		return
	if path.is_empty() or not FileAccess.file_exists(path):
		_fail(I18n.t("The file cannot be read."))
		return
	var oid2 := get_instance_id()
	var p := path
	_task = WorkerThreadPool.add_task(func() -> void: LibAlignDialog._decode(p, oid2), false, "Align map picture")


## Worker: decode (or, for a video file, grab one frame with ffmpeg), keep the original size, downscale.
static func _decode(p: String, oid: int) -> void:
	var out := {"ok": false}
	var im: Image = null
	if VideoTools.is_video(p):
		im = _video_frame(p)
		if im == null:
			out["error"] = "no_frame"
	else:
		im = LibImport.load_image(p)
	if im != null and not im.is_empty():
		var size := im.get_size()
		var guess := LibImport.guess_image(p.get_file(), [], size.x, size.y)
		LibImport.fit_image(im, Library.MAX_TEXTURE_PX)
		if not im.is_compressed():
			im.generate_mipmaps()
		out = {"ok": true, "image": im, "orig": Vector2(size), "guess": Store.f((guess.get("meta", {}) as Dictionary).get("grid_px", 0.0))}
	(func() -> void:
		var o := instance_from_id(oid)
		if o != null and is_instance_valid(o):
			(o as LibAlignDialog)._on_decoded(out)).call_deferred()


## One frame of a video file that is not imported yet (ffmpeg; null without it). Blocking — worker only.
static func _video_frame(p: String) -> Image:
	var ff := VideoTools.ffmpeg_path()
	if ff.is_empty():
		return null
	var tmp := App.cache_dir("import_tmp").path_join("align-frame-%d.png" % (Time.get_ticks_usec() % 100000000))
	var output: Array = []
	OS.execute(ff, PackedStringArray(["-v", "error", "-y", "-i", p, "-frames:v", "1", tmp]), output, true)
	if not FileAccess.file_exists(tmp):
		return null
	var im := Image.load_from_file(tmp)
	DirAccess.remove_absolute(tmp)
	return im if im != null and not im.is_empty() else null


func _on_decoded(out: Dictionary) -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)   # every pool task is collected (it is done by now)
		_task = -1
	if not bool(out.get("ok", false)):
		if str(out.get("error", "")) == "no_frame":
			_fail(I18n.t("A frame of this video can only be shown with ffmpeg – align it after the import (Library → Align map …)."))
		else:
			_fail(I18n.t("The file cannot be read."))
		return
	orig = out["orig"]
	_guess_px = float(out.get("guess", 0.0))
	_on_texture(ImageTexture.create_from_image(out["image"]))


func _fail(text: String) -> void:
	if _status != null:
		_status.text = text
		_status.add_theme_color_override("font_color", AppTheme.WARNING)
		_status.visible = true

# ---------------------------------------------------------------- the map + the session

func _on_texture(tex: Texture2D) -> void:
	if _ended:
		return
	if tex == null:
		_fail(I18n.t("No poster frame to align yet – try again in a moment.") if str(Library.get_item(item_id).get("kind", "")) == "video" else I18n.t("The file cannot be read."))
		return
	natural = Vector2(tex.get_width(), tex.get_height())
	if orig.x <= 0.0 or orig.y <= 0.0:
		orig = natural
	tex_scale = Vector2(orig.x / natural.x, orig.y / natural.y)
	_tex_id = TEX_PREFIX + str(get_instance_id())
	MapAssets.register_texture(_tex_id, tex)
	_status.visible = false
	_build_map()
	if is_inside_tree():
		_start.call_deferred()
	else:
		ready.connect(_start, CONNECT_ONE_SHOT | CONNECT_DEFERRED)


func _build_map() -> void:
	var rec_t := _to_texture(start_record)
	var f := Vector2.ONE
	if not rec_t.is_empty():
		f = MapFit.factor_for(rec_t, CELL)
	else:
		var px_o := _guess_px if _guess_px >= 8.0 else maxf(orig.x, orig.y) / 24.0
		f = Vector2.ONE * CELL / maxf(1.0, px_o / tex_scale.x)
	var shown := natural * f
	var m := MARGIN_CELLS * CELL
	doc = Model.map("Align", int(ceilf(shown.x + 2.0 * m)), int(ceilf(shown.y + 2.0 * m)))
	doc["grid"]["type"] = grid_type
	doc["grid"]["px"] = CELL
	doc["grid"]["offset"] = [0.0, 0.0]
	doc["grid"]["visible"] = false   # the session's helper grid shows the lattice
	doc["fog"]["enabled"] = false
	doc["environment"]["darkness"] = 0.0
	img = Model.map_image(_tex_id)
	img["id"] = "align-picture"
	img["background"] = true
	img["locked"] = false
	MapFit.set_factor(img, f)
	img["pos"] = [m, m]
	if not rec_t.is_empty() and MapFit.supported(doc["grid"], rec_t, img):
		MapFit.place(img, natural, rec_t, doc["grid"])
	doc["images"] = [img]
	view.set_map(doc)
	img = view.find_item("image", "align-picture")


func _start() -> void:
	if _ended or img.is_empty() or session != null:
		return
	view.camera.fit_rect(MapFit.xform(img, natural) * Rect2(Vector2.ZERO, natural), UI.s(60))
	session = MapFitSession.new()
	var ok := session.begin({"kind": "image", "id": "align-picture"}, img, natural, view.get_grid(),
		{"view_rect": view.get_view_rect(), "px": view.get_px_size()})
	if not ok:
		_fail(I18n.t(MapFit.WHY_NO_GRID))
		return
	host = MapFitHost.open(view, session, self, {"on_grid_type": _on_grid_type})
	host.finished.connect(_on_finished)
	# fitlibrary-fix: a picture's alignment record keeps 90° steps only — "Free rotation" of the two-crossings quick fit
	# would end in a session Done cannot save, so it is switched off here with the reason (the map editor / Play keep it)
	var fr := host.bar.check_box("free") if host.bar != null else null
	if fr != null:
		session.two_free = false
		fr.set_pressed_no_signal(false)
		fr.disabled = true
		fr.tooltip_text = I18n.t(FREE_ROTATION_WHY)
	move_child(_note_box, get_child_count() - 1)


## The grid type chooser of the bar (also when ⌘Z / Back undo a change): the dialog's scene grid follows.
func _on_grid_type(t: String) -> void:
	if not MapFit.GRID_TYPES.has(t):
		return
	grid_type = t
	doc["grid"]["type"] = t
	view.update_grid()
	if session != null:
		session.set_grid(view.get_grid())


func _on_finished(ok: bool, res: Dictionary) -> void:
	if _ended:
		return
	var rec := {}
	if ok:
		var rec_t: Dictionary = res.get("record", {})
		if rec_t.is_empty():
			App.toast(I18n.t(MapFit.WHY_ROTATED), "warning")
		else:
			result_record = _to_original(rec_t)
			rec = result_record
	# fitlibrary-fix: close (hide → the window's exclusive child is released) BEFORE the caller gets the record — its
	# follow-up (the M6 question) opens a dialog of its own on the same window
	_close()
	if not rec.is_empty():
		done.emit(rec)


func _on_window_closed() -> void:
	if session != null and session.active():
		session.cancel()   # → _on_finished(false) → _close()
	else:
		_close()


func _close() -> void:
	if _ended:
		return
	_ended = true
	closed.emit()
	if host != null and is_instance_valid(host) and host.running():
		host.stop()
	if dialog != null and is_instance_valid(dialog):
		dialog.hide()
		dialog.queue_free()


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	if not _tex_id.is_empty():
		MapAssets.unregister(_tex_id)

# ---------------------------------------------------------------- texture px ↔ original px

## A record in ORIGINAL picture px → the same lattice in texture px ({} stays {}).
func _to_texture(rec: Dictionary) -> Dictionary:
	if rec.is_empty():
		return {}
	var p := MapFit.ppc(rec)
	var o := MapFit.offset(rec)
	return MapFit.make(MapFit.type_of(rec), p / tex_scale, o / tex_scale, bool(rec.get("aspect_lock", true)), "user")


## A record in texture px → original px (what is stored).
func _to_original(rec: Dictionary) -> Dictionary:
	var p := MapFit.ppc(rec)
	var o := MapFit.offset(rec)
	return MapFit.make(MapFit.type_of(rec), p * tex_scale, o * tex_scale, bool(rec.get("aspect_lock", true)), "user")


## Has the picture loaded and the session started (tests / drivers)?
func is_ready_to_align() -> bool:
	return session != null and session.active()
