class_name MapAssets
extends RefCounted
## Asset resolver of the map engine. Everything the engine needs from the Library goes through
## here so that tools, tests and the demo can inject in-memory assets (ids that are not in the
## library) with register_*().
##
##   MapAssets.register_texture("demo-floor", tex)        # overrides win over the Library
##   MapAssets.register_composite("demo-torch", Model.composite(...))
##   MapAssets.register_audio("demo-fire", stream)

static var _textures: Dictionary = {}
static var _composites: Dictionary = {}
static var _audio: Dictionary = {}
static var _videos: Dictionary = {}          # asset id -> {path, meta}


static func register_texture(id: String, tex: Texture2D) -> void:
	_textures[id] = tex


static func register_composite(id: String, doc: Dictionary) -> void:
	_composites[id] = doc


static func register_audio(id: String, stream: AudioStream) -> void:
	_audio[id] = stream


## In-memory video asset: `playable_path` = absolute path of a converted video (VideoTools.convert),
## meta = {w, h} display size in map px (default: the size stored in the file).
static func register_video(id: String, playable_path: String, meta: Dictionary = {}) -> void:
	_videos[id] = {"path": playable_path, "meta": meta}


static func unregister(id: String) -> void:
	_videos.erase(id)
	_textures.erase(id)
	_composites.erase(id)
	_audio.erase(id)


## "image" | "video" | "composite" | "sound" | "" (unknown) — other library kinds are returned as is.
static func kind(id: String) -> String:
	if id.is_empty():
		return ""
	if _videos.has(id):
		return "video"
	if _composites.has(id):
		return "composite"
	if _textures.has(id):
		return "image"
	if _audio.has(id):
		return "sound"
	return str(Library.get_item(id).get("kind", ""))


static func exists(id: String) -> bool:
	return not kind(id).is_empty()


static func item_name(id: String) -> String:
	return str(Library.get_item(id).get("name", ""))


## Composite document for an asset id ({} if it is not a composite). Filled with defaults.
static func composite_doc(id: String) -> Dictionary:
	var doc: Dictionary
	if _composites.has(id):
		doc = _composites[id]
	else:
		doc = Library.load_doc(id)
	if doc.is_empty():
		return {}
	return Model.fill(doc, Model.composite())


static func audio(id: String) -> AudioStream:
	if id.is_empty():
		return null
	if _audio.has(id):
		return _audio[id]
	return Library.get_audio(id)


## Asynchronous audio request (decoded on a worker thread by the Library). Calls
## `target.<method>(stream_or_null, id)` on the main thread; dropped if `target` was freed.
static func request_audio(id: String, target: Object, method: StringName) -> void:
	if id.is_empty() or target == null:
		return
	var oid := target.get_instance_id()
	if _audio.has(id):
		_deliver_audio(oid, method, _audio[id], id)
	elif Library.has_method("request_audio"):
		Library.call("request_audio", id, func(stream: Variant) -> void: _deliver_audio(oid, method, stream as AudioStream, id))
	else:
		_deliver_audio(oid, method, Library.get_audio(id), id)


static func _deliver_audio(oid: int, method: StringName, stream: AudioStream, id: String) -> void:
	var o := instance_from_id(oid)
	if o != null and is_instance_valid(o) and o.has_method(method):
		o.call(method, stream, id)


## Art resolution of an image asset in px per cell. wave 10 (assets): the one size resolver LibDefaults.ppc_for —
## the asset's scale mode (dpi / cols / rows), else meta.ppc, else the picture's grid (map pictures), else
## Model.ASSET_PPC. LIVE: changing it in the library resizes every placed copy (Library.item_changed → reload_asset).
static func ppc(id: String) -> float:
	if _textures.has(id) and not Library.has_item(id):
		return Model.ASSET_PPC
	return LibDefaults.ppc_for(Library.get_item(id))


## Original px covered by one texture px (> 1 when the Library downscaled a huge image).
static func texture_scale(id: String) -> float:
	if _textures.has(id) or not Library.has_method("texture_scale"):
		return 1.0
	return maxf(1.0, float(Library.call("texture_scale", id)))


static func is_video(id: String) -> bool:
	return kind(id) == "video"


## Absolute path of the playable file of a video asset ("" if unknown / not converted).
static func video_path(id: String) -> String:
	if _videos.has(id):
		return str(_videos[id]["path"])
	var it := Library.get_item(id)
	if str(it.get("kind", "")) != "video" or str(it.get("file", "")).is_empty():
		return ""
	return Library.file_path(id)


## Pixel size of an image / video asset if known without loading it (Vector2.ZERO otherwise).
static func image_size(id: String) -> Vector2:
	if _videos.has(id):
		var vm: Dictionary = _videos[id]["meta"]
		return Vector2(Store.f(vm.get("w", 0.0)), Store.f(vm.get("h", 0.0)))
	if _textures.has(id):
		return (_textures[id] as Texture2D).get_size()
	var meta: Variant = Library.get_item(id).get("meta", {})
	if meta is Dictionary:
		return Vector2(Store.f((meta as Dictionary).get("w", 0.0)), Store.f((meta as Dictionary).get("h", 0.0)))
	return Vector2.ZERO


## Asynchronous texture request. Calls `target.<method>(texture_or_null, id)` on the main thread
## (possibly immediately); silently dropped if `target` was freed meanwhile.
## `_mipmaps` is kept for API compatibility: Library textures always carry a mip chain (the Library
## generates it on its worker for every uncompressed image), so no second copy is made here.
## (Wave 5: the old per-request mip regeneration read the whole texture back from the GPU, kept a
## second full-size texture and leaked the image through an unwaited pool task — review-perf P3/P4.)
static func request_texture(id: String, target: Object, method: StringName, _mipmaps: bool = false) -> void:
	if id.is_empty() or target == null:
		return
	var oid := target.get_instance_id()
	if _textures.has(id):
		_deliver(oid, method, _textures[id], id)
		return
	Library.request_texture(id, _deliver_library.bind(oid, method, id))


static func _deliver_library(tex: Variant, oid: int, method: StringName, id: String) -> void:
	_deliver(oid, method, tex as Texture2D, id)


static func _deliver(oid: int, method: StringName, tex: Texture2D, id: String) -> void:
	var o := instance_from_id(oid)
	if o != null and is_instance_valid(o) and o.has_method(method):
		o.call(method, tex, id)
