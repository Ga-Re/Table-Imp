class_name AtlasImage
extends RefCounted
## The picture behind an atlas map: a library picture as it is, or a map file rendered once into a cached picture
## (<workspace>/cache/atlas/<id>-<file time>.webp; a changed map file is rendered again).

const MAX_SIDE := 4096

static var _shown: Dictionary = {}      # cache_path() -> WeakRef(texture): every view of a map file shares one texture
static var _waiting: Dictionary = {}    # cache_path() -> callbacks while the picture is read or rendered


## cb(texture: Texture2D or null), possibly at once. A map file that was never rendered calls twice: thumbnail, then picture.
static func request(asset_id: String, cb: Callable) -> void:
	var it := Library.get_item(asset_id)
	if it.is_empty():
		cb.call(null)
	elif str(it["kind"]) == "map":
		_map(asset_id, cb)
	else:
		Library.request_texture(asset_id, cb)


static func cache_path(asset_id: String) -> String:
	return App.cache_dir("atlas").path_join("%s-%d.webp" % [asset_id, FileAccess.get_modified_time(Library.doc_path(asset_id))])


## Tells two states of the picture behind an asset apart: a map file that was changed is another picture.
static func stamp(asset_id: String) -> String:
	return cache_path(asset_id) if str(Library.get_item(asset_id).get("kind", "")) == "map" else ""


static func _map(id: String, cb: Callable) -> void:
	var file := cache_path(id)
	var ref: WeakRef = _shown.get(file)
	var tex: Texture2D = ref.get_ref() if ref != null else null
	if tex != null:
		_give(cb, tex)
		return
	if not FileAccess.file_exists(file):
		_thumbnail(id, cb)                   # the small thumbnail first, the sharp picture when it is ready
	if _waiting.has(file):
		(_waiting[file] as Array).append(cb)
		return
	_waiting[file] = [cb]
	tex = await _load(id, file)
	var all: Array = _waiting[file]
	_waiting.erase(file)
	for old: String in _shown.keys():
		if (_shown[old] as WeakRef).get_ref() == null:
			_shown.erase(old)
	if tex != null:
		_shown[file] = weakref(tex)
	for c: Callable in all:
		_give(c, tex)


static func _thumbnail(id: String, cb: Callable) -> void:
	Library.request_thumbnail(id, func(tex: Variant) -> void:
		if tex is Texture2D and (tex as Texture2D).get_width() > 64:      # smaller = only the symbol of the kind
			_give(cb, tex), 512)


## The picture of a map file from the cache, else rendered. null = it cannot be drawn.
static func _load(id: String, file: String) -> Texture2D:
	if FileAccess.file_exists(file):
		var got := {"img": null}
		await _in_background(func() -> void:
			var read := Image.load_from_file(file)
			if read != null and not read.is_empty():
				read.generate_mipmaps()
				got["img"] = read)
		if got["img"] != null:
			return ImageTexture.create_from_image(got["img"])
	var img := await render(Library.load_doc(id))
	if img == null:
		return null
	for old in DirAccess.get_files_at(App.cache_dir("atlas")):
		if old.begins_with(id + "-"):
			DirAccess.remove_absolute(App.cache_dir("atlas").path_join(old))
	var out := {}
	await _in_background(func() -> void:
		var shown: Image = img.duplicate()
		shown.generate_mipmaps()
		out["img"] = shown)
	Store.spawn(_save.bind(img, file), "AtlasImage save")
	return ImageTexture.create_from_image(out["img"])


## Worker: under another name first, so that nobody reads half a file.
static func _save(img: Image, file: String) -> void:
	var tmp := "%s.%d.tmp" % [file, OS.get_thread_caller_id()]
	if img.save_webp(tmp, true, 0.9) == OK:
		DirAccess.rename_absolute(tmp, file)
	else:
		DirAccess.remove_absolute(tmp)


## Runs `job` on a worker thread and waits for it without holding up the window (a 4096 px picture takes ~0.1 s to read
## and longer to write).
static func _in_background(job: Callable) -> void:
	var state := {"done": false}
	Store.spawn(func() -> void:
		job.call()
		(func() -> void: state["done"] = true).call_deferred(), "AtlasImage")
	var tree := Engine.get_main_loop() as SceneTree
	while not bool(state["done"]):
		await tree.process_frame


static func _give(cb: Callable, tex: Variant) -> void:
	if cb.is_valid():
		cb.call(tex)


## Draws a map document without fog, grid lines, tokens, regions, darkness and GM layers.
static func render(doc: Dictionary) -> Image:
	if doc.is_empty() or App.is_headless():
		return null
	doc = doc.duplicate(true)
	if doc.get("fog") is Dictionary:
		doc["fog"]["enabled"] = false
	if doc.get("grid") is Dictionary:
		doc["grid"]["visible"] = false
	if doc.get("environment") is Dictionary:
		doc["environment"]["darkness"] = 0.0
		doc["environment"]["ambient"] = "#ffffff"
	for key: String in ["tokens", "regions", "lights", "sounds", "notes"]:      # the bare map, evenly lit
		if doc.get(key) is Array:
			doc[key] = []
	var tree := Engine.get_main_loop() as SceneTree
	var host := SubViewport.new()          # keeps the map view off the screen
	host.size = Vector2i(64, 64)
	host.render_target_update_mode = SubViewport.UPDATE_DISABLED
	tree.root.add_child(host)
	var view := MapView.new()
	view.size = Vector2(64, 64)
	host.add_child(view)
	view.set_map(doc)
	var guard := 0
	while (MapTextures.is_pending() or guard < 10) and guard < 600:
		guard += 1
		App.keep_smooth()
		await tree.process_frame
	view.flush_updates()
	var size := view.get_map_size()
	var f := minf(1.0, float(MAX_SIDE) / maxf(1.0, maxf(size.x, size.y)))
	var vp := SubViewport.new()
	vp.size = Vector2i((size * f).round()).max(Vector2i.ONE)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	host.add_child(vp)
	var cam := view.attach_player_viewport(vp)
	cam.set_view(view.get_map_rect().get_center(), f)
	App.set_continuous("atlas_render", true)
	for i in 4:
		await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	App.set_continuous("atlas_render", false)
	view.detach_player_viewport(vp)
	host.queue_free()
	return img
