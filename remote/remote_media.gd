class_name RemoteMedia
extends Node
## Images for the remote devices, made on demand and cached (a few entries, LRU):
##   portrait / handout image  – library image decoded + shrunk on a WorkerThreadPool task, WebP
##   map preview (GM only)     – the live map rendered ONCE into a temporary SubViewport (layer 1 = what
##                               everyone may see, without fog) at ≤ 1024 px, WebP; freed right after
##   fog mask (GM only)        – MapFog's explored mask (R = seen, G = revealed by the GM), shrunk, PNG
## Everything is asynchronous: get_*(…, cb) calls cb.call(bytes: PackedByteArray, mime: String) later
## (empty bytes = not available, e.g. headless or no map). Encoding runs on a worker (Store.spawn); of the library and
## note pictures at most DECODES are decoded at once, whatever number of phones asks.

const CACHE_BYTES := 48 * 1024 * 1024
const DECODES := 2
const PREVIEW_PX := 1024
const FOG_PX := 512

var _cache: Dictionary = {}      # key -> [bytes, mime, tick]
var _wait: Dictionary = {}       # key -> [callables]
var _tick := 0
var _gen := 0
var _cached := 0                 # bytes in _cache
var _jobs: Array[Callable] = []  # decodes waiting for their turn
var _decoding := 0


func clear() -> void:
	_gen += 1
	_cache.clear()
	_cached = 0
	_jobs.clear()
	for k in _wait:
		for cb: Callable in _wait[k]:
			if cb.is_valid():
				cb.call(PackedByteArray(), "")
	_wait.clear()


func _hit(key: String, cb: Callable) -> bool:
	if _cache.has(key):
		_tick += 1
		_cache[key][2] = _tick
		cb.call(_cache[key][0], _cache[key][1])
		return true
	if _wait.has(key):
		(_wait[key] as Array).append(cb)
		return true
	_wait[key] = [cb]
	return false


func _done(key: String, bytes: PackedByteArray, mime: String, gen: int) -> void:
	if gen != _gen:
		return
	if not bytes.is_empty():
		_tick += 1
		_drop(key)
		_cache[key] = [bytes, mime, _tick]
		_cached += bytes.size()
		while _cached > CACHE_BYTES and _cache.size() > 1:
			var oldest := ""
			var t := 1 << 62
			for k in _cache:
				if int(_cache[k][2]) < t:
					t = int(_cache[k][2])
					oldest = k
			_drop(oldest)
	var cbs: Array = _wait.get(key, [])
	_wait.erase(key)
	for cb: Callable in cbs:
		if cb.is_valid():
			cb.call(bytes, mime)


func _drop(key: String) -> void:
	if _cache.has(key):
		_cached -= (_cache[key][0] as PackedByteArray).size()
		_cache.erase(key)


func _decode(job: Callable) -> void:
	_jobs.append(job)
	_next_decode()


func _next_decode() -> void:
	while _decoding < DECODES and not _jobs.is_empty():
		_decoding += 1
		Store.spawn(_jobs.pop_front(), "Remote picture")


func _decoded(key: String, bytes: PackedByteArray, gen: int) -> void:
	_decoding -= 1
	_next_decode()
	_done(key, bytes, "image/webp", gen)


## Worker: `img` belongs to this task alone.
func _encode_webp(key: String, img: Image, quality: float, gen: int) -> void:
	img.convert(Image.FORMAT_RGB8)
	_done.call_deferred(key, img.save_webp_to_buffer(true, quality), "image/webp", gen)


## Library image (portrait, token, handout) shrunk to max_px.
func get_image(asset_id: String, max_px: int, cb: Callable) -> void:
	var path := Library.file_path(asset_id) if Library.has_item(asset_id) else ""
	var it := Library.get_item(asset_id)
	if path.is_empty() or it.is_empty() or not LibImport.IMAGE_EXTS.has(path.get_extension().to_lower()):
		cb.call(PackedByteArray(), "")
		return
	# The picture's blend (Remove background …) is baked here too, so phones show what the map and TV show.
	var blend := Library.blend_of(asset_id)
	var key := "img:%s:%d:%s:%s" % [asset_id, max_px, str(it.get("updated", "")), ImageBlend.hash_of(blend)]
	if _hit(key, cb):
		return
	_decode(_image_task.bind(key, path, max_px, _gen, blend))


func _image_task(key: String, path: String, max_px: int, gen: int, blend: Dictionary = {}) -> void:
	var out := PackedByteArray()
	var img := LibImport.load_image(path)
	if img != null and not img.is_empty():
		if img.is_compressed():
			img.decompress()
		if img.get_format() != Image.FORMAT_RGBA8:
			img.convert(Image.FORMAT_RGBA8)
		LibImport.fit_image(img, max_px)
		ImageBlend.apply(img, blend)   # after the shrink: cheaper; lossy WebP keeps the alpha
		out = img.save_webp_to_buffer(true, 0.85)
	_decoded.call_deferred(key, out, gen)


## integrate (wave 9): a picture file (note attachment) shrunk to max_px — decoded on a worker (GIF first frame too).
func get_file_image(path: String, max_px: int, cb: Callable) -> void:
	if path.is_empty() or not FileAccess.file_exists(path):
		cb.call(PackedByteArray(), "")
		return
	var key := "file:%s:%d:%d" % [path, max_px, FileAccess.get_modified_time(path)]
	if _hit(key, cb):
		return
	_decode(_file_task.bind(key, path, max_px, _gen))


func _file_task(key: String, path: String, max_px: int, gen: int) -> void:
	var out := PackedByteArray()
	var img := RichImage.decode(path)
	if img != null and not img.is_empty():
		if img.is_compressed():
			img.decompress()
		if img.get_format() != Image.FORMAT_RGBA8:
			img.convert(Image.FORMAT_RGBA8)
		LibImport.fit_image(img, max_px)
		out = img.save_webp_to_buffer(true, 0.85)
	_decoded.call_deferred(key, out, gen)


## World map as the players may see it: veil, regions and routes are drawn into the picture (RemoteAtlas).
func get_atlas(cid: String, m: Dictionary, cb: Callable) -> void:
	var key := "atlas:%s:%s" % [m["id"], RemoteAtlas.revision(cid, m)]
	if _hit(key, cb):
		return
	var gen := _gen
	var img: Image = await RemoteAtlas.picture(self, cid, m)
	if img == null or img.is_empty():
		_done(key, PackedByteArray(), "", gen)
	else:
		Store.spawn(_encode_webp.bind(key, img, 0.86, gen), "Remote world map")


## Rendered preview of the live map (GM only). rev: Remote's map revision (scene / level changes).
func get_map_preview(rev: int, cb: Callable) -> void:
	var view := Play.get_view() if Play.has_map() else null
	if view == null or App.is_headless() or DisplayServer.get_name() == "headless":
		cb.call(PackedByteArray(), "")
		return
	var key := "map:%d:%s" % [rev, PlayLevels.active()]
	if _hit(key, cb):
		return
	_render_preview(view, key, _gen)


func _render_preview(view: MapView, key: String, gen: int) -> void:
	var r := view.get_map_rect()
	var s := minf(1.0, float(PREVIEW_PX) / maxf(1.0, maxf(r.size.x, r.size.y)))
	var vp := SubViewport.new()
	vp.size = Vector2i(maxi(1, int(r.size.x * s)), maxi(1, int(r.size.y * s)))
	vp.disable_3d = true
	vp.transparent_bg = false
	vp.world_2d = view.get_map_world()
	vp.canvas_cull_mask = 1                         # shared layer only: no GM gizmos, no player fog
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var cam := Camera2D.new()
	cam.position = r.get_center()
	cam.zoom = Vector2(s, s)
	vp.add_child(cam)
	add_child(vp)
	cam.make_current()
	App.set_continuous("remote_preview", true)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image() if is_instance_valid(vp) else null
	if is_instance_valid(vp):
		vp.queue_free()
	App.set_continuous("remote_preview", false)
	if img == null or img.is_empty():
		_done(key, PackedByteArray(), "", gen)
	else:
		Store.spawn(_encode_webp.bind(key, img, 0.8, gen), "Remote map preview")


## Fog mask (GM only): RGB PNG covering Rect2(0, 0, fog map size); R = explored by vision, G = revealed.
func get_fog(rev: int, cb: Callable) -> void:
	var view := Play.get_view() if Play.has_map() else null
	if view == null or view.fog == null or App.is_headless() or DisplayServer.get_name() == "headless":
		cb.call(PackedByteArray(), "")
		return
	var key := "fog:%d" % rev
	if _hit(key, cb):
		return
	var gen := _gen
	if view.fog.is_pending():
		await view.fog.flushed
	var img: Image = view.fog.get_explored_image() if is_instance_valid(view) else null   # read back: an own copy
	if img == null or img.is_empty():
		_done(key, PackedByteArray(), "", gen)
	else:
		Store.spawn(_fog_task.bind(key, img, gen), "Remote fog")


func _fog_task(key: String, img: Image, gen: int) -> void:
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGB8)
	var w := img.get_width()
	var h := img.get_height()
	var sc := minf(1.0, float(FOG_PX) / float(maxi(w, h)))
	if sc < 1.0:
		img.resize(maxi(1, int(w * sc)), maxi(1, int(h * sc)), Image.INTERPOLATE_BILINEAR)
	_done.call_deferred(key, img.save_png_to_buffer(), "image/png", gen)
