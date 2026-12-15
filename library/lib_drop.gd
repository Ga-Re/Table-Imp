class_name LibDrop
extends RefCounted
## wave 10 (KEY assets): what happens when pictures are dropped onto a map canvas (Play and the map editor) — user
## decisions D1, D5, D7:
##   * every drop of pictures (library drag, ONE Finder file) opens the layer wheel (LayerWheel) at the drop point with
##     the last chosen layer preselected; holding ⇧ (Shift) skips the wheel and uses the remembered layer (and the
##     remembered Token / Picture choice);
##   * choosing Characters for an image asks each time "Token (initiative, HP, vision)" or "Picture" (follow-up buttons
##     in the same wheel);
##   * a FOLDER, or several Finder files at once, open the import preview (LibImportDialog) instead — every file gets
##     its own layer there (decided for multi-file drops: one wheel cannot ask per file, the preview can).
## Remembered choices per view: settings "<view>_drop_frame" (play_drop_frame already existed in wave 9) and
## "<view>_drop_char" ("token" | "picture").
##
## SHIFT DURING A FINDER DROP (macOS): while Finder drags, Table Imp is not the key window and gets no key events, so
## Input.is_key_pressed(KEY_SHIFT) is stale. shift_state() therefore asks the system for the CURRENT modifier keys
## (NSEvent.modifierFlags through /usr/bin/osascript -l JavaScript, ~0.1 s, on a worker thread; no permission
## needed) and falls back to Godot's key state elsewhere. Library drags inside the app read Godot's state directly.

const VIEWS: Array[String] = ["play", "editor"]
const SHIFT_FLAG := 0x20000          # NSEventModifierFlagShift
const CHAR_TOKEN := "token"
const CHAR_PICTURE := "picture"
## Folder drops: more files than this ask before the preview fills.
const FOLDER_ASK := 150
## … and never more than this many files in one preview.
const FOLDER_MAX := 600


static func frame_setting(view_key: String) -> String:
	return "%s_drop_frame" % view_key


static func remembered_frame(view_key: String) -> String:
	var f := str(App.get_setting(frame_setting(view_key), "prop"))
	return f if LibDefaults.FRAMES.has(f) else "prop"


static func remember_frame(view_key: String, frame: String) -> void:
	if LibDefaults.FRAMES.has(frame) and frame != remembered_frame(view_key):
		App.set_setting(frame_setting(view_key), frame)


static func remembered_char(view_key: String) -> String:
	var c := str(App.get_setting("%s_drop_char" % view_key, CHAR_TOKEN))
	return c if c in [CHAR_TOKEN, CHAR_PICTURE] else CHAR_TOKEN


static func remember_char(view_key: String, mode: String) -> void:
	if mode in [CHAR_TOKEN, CHAR_PICTURE]:
		App.set_setting("%s_drop_char" % view_key, mode)


## Wheel entries of the six picture layers (back to front).
static func layer_entries(frames: Array = []) -> Array:
	var out: Array = []
	for f: String in LibDefaults.FRAMES:
		if frames.is_empty() or frames.has(f):
			out.append({"id": f, "label": MapLayers.label(f), "icon": MapLayers.icon(f)})
	return out


## Follow-up entries for an image dropped on Characters (D1).
static func char_entries() -> Array:
	return [
		{"id": CHAR_TOKEN, "label": I18n.t("Token (initiative, HP, vision)"), "icon": "swords" if UI.has_icon("swords") else "user"},
		{"id": CHAR_PICTURE, "label": I18n.t("Picture"), "icon": "image"},
	]


## Ask where a drop goes. cb.call(frame: String, char_mode: String) — char_mode is "token" / "picture" when frame is
## "character" and ask_char is set, else "". Nothing is called when the GM cancels.
## opts: shift (bool: ⇧ was held → no wheel), ask_char (bool: the drop holds an image), frames (allowed layers).
static func choose(owner: Node, window_pos: Vector2, view_key: String, opts: Dictionary, cb: Callable) -> LayerWheel:
	var ask_char := bool(opts.get("ask_char", false))
	if bool(opts.get("shift", false)):
		var f := remembered_frame(view_key)
		cb.call(f, remembered_char(view_key) if (ask_char and f == "character") else "")
		return null
	var holder := {"frame": ""}
	var wheel := LayerWheel.open(owner, window_pos, layer_entries(opts.get("frames", [])), Callable(), {"preselect": remembered_frame(view_key)})
	wheel.on_pick = func(id: String) -> void:
		remember_frame(view_key, id)
		if id == "character" and ask_char:
			holder["frame"] = id
			wheel.morph(char_entries(), remembered_char(view_key), func(mode: String) -> void:
				remember_char(view_key, mode)
				cb.call("character", mode))
			return
		cb.call(id, "")
	return wheel


## Is ⇧ held right now? cb.call(bool). from_finder: ask the system (the app is not key during an OS drag), see the
## header; otherwise (and headless / off macOS) Godot's key state, answered at once.
static func shift_state(from_finder: bool, cb: Callable) -> void:
	if Input.is_key_pressed(KEY_SHIFT) or not from_finder or App.is_headless() or OS.get_name() != "macOS" or not FileAccess.file_exists("/usr/bin/osascript"):
		cb.call(Input.is_key_pressed(KEY_SHIFT))
		return
	var box := {"out": []}
	var task := WorkerThreadPool.add_task(func() -> void:
		var out: Array = []
		OS.execute("/usr/bin/osascript", ["-l", "JavaScript", "-e", "ObjC.import('AppKit'); $.NSEvent.modifierFlags"], out, true)
		box["out"] = out, false, "Modifier probe")
	_wait_task(task, box, cb, 0)


static func _wait_task(task: int, box: Dictionary, cb: Callable, tries: int) -> void:
	if WorkerThreadPool.is_task_completed(task) or tries > 60:
		if WorkerThreadPool.is_task_completed(task):
			WorkerThreadPool.wait_for_task_completion(task)
		var txt := ""
		for o: Variant in box.get("out", []):
			txt += str(o)
		var flags := txt.strip_edges().to_int() if txt.strip_edges().is_valid_int() else 0
		cb.call((flags & SHIFT_FLAG) != 0)
		return
	(Engine.get_main_loop() as SceneTree).create_timer(0.02).timeout.connect(func() -> void: _wait_task(task, box, cb, tries + 1))


## The importable files of a Finder drop / picked paths (folders walked, sorted). Returns
##   files   picture / video files (listed in the import preview)
##   others  other importable files: sounds, archives, Dungeondraft packs, Universal VTT maps (listed too)
##   extra   importable files past the FOLDER_MAX listed ones (assets-fix: the preview shows how many and imports them
##           only when the GM ticks "Also import …")
##   folders how many of the paths are folders; more = the limit cut the list.
## assets-fix: the preview imports EXACTLY the files it lists and the GM keeps ticked (opts.only), nothing unseen.
## Walks the disk: call collect_async() from the main thread when a path may be a folder.
static func collect_files(paths: PackedStringArray) -> Dictionary:
	var out := PackedStringArray()
	var others := PackedStringArray()
	var extra := PackedStringArray()
	var folders := 0
	var cands := PackedStringArray()
	for p in paths:
		if DirAccess.dir_exists_absolute(p):
			folders += 1
			var walked := Store.walk(p)
			walked.sort()
			cands.append_array(walked)
		else:
			cands.append(p)
	for f in cands:
		var pic := is_picture_file(f)
		if not pic and not is_other_importable(f):
			continue
		if out.size() + others.size() >= FOLDER_MAX:
			extra.append(f)
		elif pic:
			out.append(f)
		else:
			others.append(f)
	return {"files": out, "others": others, "extra": extra, "folders": folders, "more": not extra.is_empty()}


## collect_files() off the main thread when a path is a folder (ARCHITECTURE §3); cb.call(result) on the main thread.
## Without folders it answers at once (synchronously).
static func collect_async(paths: PackedStringArray, cb: Callable) -> void:
	var has_dir := false
	for p in paths:
		if DirAccess.dir_exists_absolute(p):
			has_dir = true
			break
	if not has_dir:
		cb.call(collect_files(paths))
		return
	var box := {"res": {}}
	var list := paths.duplicate()
	var task := WorkerThreadPool.add_task(func() -> void: box["res"] = collect_files(list), false, "Folder walk")
	_wait_walk(task, box, cb)


static func _wait_walk(task: int, box: Dictionary, cb: Callable) -> void:
	if WorkerThreadPool.is_task_completed(task):
		WorkerThreadPool.wait_for_task_completion(task)
		if cb.is_valid():
			cb.call(box["res"])
		return
	(Engine.get_main_loop() as SceneTree).create_timer(0.02).timeout.connect(func() -> void: _wait_walk(task, box, cb))


## A non-picture file the library imports (sound, zip, Dungeondraft pack, Universal VTT map).
static func is_other_importable(path: String) -> bool:
	if path.get_file().begins_with("."):
		return false
	var ext := path.get_extension().to_lower()
	return LibImport.AUDIO_EXTS.has(ext) or LibImport.UVTT_EXTS.has(ext) or LibArchive.EXTS.has(ext) or ext == "dungeondraft_pack"


## English kind label of a listed non-picture file (translate at display).
static func other_label(path: String) -> String:
	var ext := path.get_extension().to_lower()
	if LibImport.AUDIO_EXTS.has(ext):
		return "Sound"
	if LibImport.UVTT_EXTS.has(ext):
		return "Universal VTT map"
	if ext == "dungeondraft_pack":
		return "Dungeondraft pack"
	return str({"7z": "7z archive", "rar": "RAR archive"}.get(ext, "ZIP archive"))


static func is_picture_file(path: String) -> bool:
	var ext := path.get_extension().to_lower()
	if path.get_file().begins_with("."):
		return false
	return LibImport.IMAGE_EXTS.has(ext) or VideoTools.is_video(path)


## Does a drop of library ids hold anything the wheel places (image / composite / video)?
static func has_pictures(ids: Array) -> bool:
	for id: Variant in ids:
		if MapAssets.kind(str(id)) in ["image", "composite", "video"]:
			return true
	return false


static func has_images(ids: Array) -> bool:
	for id: Variant in ids:
		if MapAssets.kind(str(id)) == "image":
			return true
	return false
