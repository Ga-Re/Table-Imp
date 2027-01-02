class_name LibImport
extends RefCounted
## Import pipeline of the library. Everything in here is written to run on a worker thread:
## it never touches the Library index directly, only the thread-safe entry points
## (`_claim_hash`, `_reserve_file`, `_reserve_collection`) and hands finished items back in batches.
##
## Supported: single images / sounds / videos (animated maps, converted through VideoTools), folders
## (recursive), .zip, .dungeondraft_pack (GDPC v1), Universal VTT (.dd2vtt / .uvtt / .df2vtt).
## Animated pictures (GIF, APNG, animated WebP) are images with item.meta.anim (see Library "blend and animated
## pictures"); a video imported "as animated picture" (opts / per_path video_as "anim", or a token / effect / portrait
## category) becomes such a picture instead of a video map (ingest_video_anim).

const IMAGE_EXTS: Array[String] = ["png", "jpg", "jpeg", "webp", "svg", "bmp", "tga", "gif", "apng"]
const AUDIO_EXTS: Array[String] = ["ogg", "mp3", "wav"]
const UVTT_EXTS: Array[String] = ["dd2vtt", "uvtt", "df2vtt"]
const VIDEO_EXTS: Array[String] = ["mp4", "webm", "mov", "mkv", "avi", "m4v", "ogv"]
## Picture categories a video becomes an animated picture for (not a video map) when the import asks for one.
const ANIM_CATEGORIES: Array[String] = ["token", "effect", "portrait"]
## Silently ignored when they show up inside folders / archives.
const IGNORED_EXTS: Array[String] = ["txt", "md", "pdf", "json", "url", "html", "htm", "ds_store", "ini", "db", "import", "license", "rtf", "docx", ""]

const MAX_ENTRY_BYTES := 512 * 1024 * 1024
const MAX_ARCHIVE_BYTES := 8 * 1024 * 1024 * 1024
const MAX_ARCHIVE_FILES := 60000
const MAX_DEPTH := 3
const PCK_MAGIC := 0x43504447

## Dungeondraft `textures/<folder>` -> [category, extra tag (English, translated at import time)]
const DD_FOLDERS := {
	"objects": ["object", ""],
	"portals": ["portal", "Portal"],
	"walls": ["wall", "Wall"],
	"lights": ["light_texture", "Light"],
	"terrain": ["terrain", "Terrain"],
	"materials": ["pattern", "Material"],
	"patterns": ["pattern", "Pattern"],
	"paths": ["path", "Path"],
	"tilesets": ["pattern", "Tileset"],
	"roofs": ["roof", "Roof"],
	"caves": ["texture", "Cave"],
}
## Dungeondraft art is authored at 256 px per grid cell.
const DD_PPC := 256.0

## Folder / tag names (lower case) that mark tileable surface art in ZIP and folder imports.
const TILE_FOLDER_WORDS := {
	"terrain": ["terrain", "terrains", "ground", "grounds", "floor", "floors", "gelände", "boden", "böden", "untergrund"],
	"path": ["path", "paths", "road", "roads", "river", "rivers", "fence", "fences", "pfad", "pfade", "weg", "wege", "straße", "strassen", "straßen", "fluss", "flüsse", "zaun", "zäune"],
	"pattern": ["pattern", "patterns", "material", "materials", "tileset", "tilesets", "muster", "fliesen"],
	"roof": ["roof", "roofs", "dach", "dächer"],
}
## The same as words inside a file name (weaker signal: ignored for large images, which are maps).
const TILE_NAME_WORDS := {
	"roof": ["roof", "shingle", "thatch", "dach"],
	"path": ["_path", "path_", "path ", " path", "road", "river", "fence", "pfad", "zaun"],
	"pattern": ["pattern", "tileset", "muster", "planks", "bricks", "parquet"],
	"terrain": ["terrain", "ground", "gelände"],
}


## English tag names the importers add themselves, mapped to the active language. Built on the
## main thread (Library._make_ctx) because importers run on workers.
static func localized_names() -> Dictionary:
	var out := {}
	for k: String in DD_FOLDERS:
		var t := str(DD_FOLDERS[k][1])
		if not t.is_empty():
			out[t] = T(t)                 # library catalog only (other modules may translate the same word differently)
	return out


static var _tr_lang := ""
static var _tr_map: Dictionary = {}
static var _tr_mutex := Mutex.new()


## Thread-safe I18n.t() for code that runs on worker threads (importers, starter generator):
## looks the English source string up in the library catalog of the active language without
## touching the TranslationServer. Strips a "##context" suffix like I18n.t().
static func T(text: String) -> String:
	var lang := I18n.language
	_tr_mutex.lock()
	if _tr_lang != lang:
		var map := {}
		var path := "res://library/i18n_%s.gd" % lang
		if lang != I18n.DEFAULT and ResourceLoader.exists(path):
			var script: Variant = load(path)
			if script is GDScript:
				var data: Variant = (script as GDScript).get_script_constant_map().get("DATA")
				if data is Dictionary:
					map = data
		_tr_map = map
		_tr_lang = lang
	var out := str(_tr_map.get(text, text))
	_tr_mutex.unlock()
	if out == text:
		var i := text.find("##")
		if i >= 0:
			return text.substr(0, i)
	return out


## Per-job state shared between the importer functions.
class Ctx extends RefCounted:
	var lib: Node                      # Library autoload (thread-safe entry points only)
	var root: String                   # <workspace>/library/collections
	var tmp: String                    # scratch dir for nested archives
	var opts: Dictionary = {}
	var names: Dictionary = {}         # English -> active language for tags the importer adds
	var gen := 0
	var job_id := 0
	var sync := false                  # true: collect everything, caller registers afterwards
	var batch_items: Array = []
	var batch_cols: Array = []
	var _handed: Array = []            # flushed [items, cols] the library has not entered yet
	var _lock := Mutex.new()           # guards the batch and _handed (take() runs on the main thread)
	var item_ids: Array = []
	var col_ids: Array = []
	var dupe_ids: Array = []
	var path_ids: Dictionary = {}      # wave 10 (assets): source path -> item id (new or the existing duplicate)
	var primary_id := ""
	var packed := 0                    # inside so many archives: opts.folder_category does not count there
	var imported := 0
	var duplicates := 0
	var errors: PackedStringArray = PackedStringArray()
	var unsupported: PackedStringArray = PackedStringArray()
	var total := 0
	var done := 0
	var _last_flush := 0
	var _last_progress := 0

	func emit(item: Dictionary) -> void:
		_lock.lock()
		batch_items.append(item)
		_lock.unlock()
		item_ids.append(item["id"])
		imported += 1
		if not sync and (batch_items.size() >= 60 or Time.get_ticks_msec() - _last_flush > 700):
			flush()

	func add_collection(meta: Dictionary) -> void:
		_lock.lock()
		batch_cols.append(meta)
		_lock.unlock()
		col_ids.append(meta["id"])

	func flush() -> void:
		if sync:
			return
		_lock.lock()
		var any := not batch_items.is_empty() or not batch_cols.is_empty()
		if any:
			_handed.append([batch_items, batch_cols])
			batch_items = []
			batch_cols = []
		_lock.unlock()
		if any:
			_last_flush = Time.get_ticks_msec()
			lib.call_deferred("_job_take", self)

	## Everything copied but not entered in the library yet: [items, cols]. Each item is handed out once.
	func take() -> Array:
		_lock.lock()
		var items: Array = []
		var cols: Array = []
		for b: Array in _handed:
			items.append_array(b[0])
			cols.append_array(b[1])
		items.append_array(batch_items)
		cols.append_array(batch_cols)
		_handed = []
		batch_items = []
		batch_cols = []
		_lock.unlock()
		return [items, cols]

	func step(label: String = "") -> void:
		done += 1
		if sync:
			return
		var now := Time.get_ticks_msec()
		if now - _last_progress > 150:
			_last_progress = now
			lib.call_deferred("_job_progress", gen, done, maxi(total, done), label)

	func cancelled() -> bool:
		return lib.get("_gen") != gen or lib.get("_quitting") == true

	func error(text: String) -> void:
		if errors.size() < 200:
			errors.append(text)

	func result() -> Dictionary:
		return {
			"imported": imported, "duplicates": duplicates, "errors": errors, "unsupported": unsupported,
			"item_ids": item_ids, "collections": col_ids, "primary_id": primary_id, "duplicate_ids": dupe_ids, "path_ids": path_ids,
		}

# ================================================================ dispatch

static func kind_for_ext(ext: String) -> String:
	ext = ext.to_lower()
	if IMAGE_EXTS.has(ext):
		return "image"
	if AUDIO_EXTS.has(ext):
		return "sound"
	if VideoTools.EXTENSIONS.has(ext):
		return "video"
	return ""


static func is_importable(path: String) -> bool:
	var ext := path.get_extension().to_lower()
	return IMAGE_EXTS.has(ext) or AUDIO_EXTS.has(ext) or UVTT_EXTS.has(ext) or VideoTools.is_video(path) or LibArchive.EXTS.has(ext) or ext == "dungeondraft_pack" or DirAccess.dir_exists_absolute(path)


## Import one path of any supported type. `col` = "" lets archives create their own collection.
static func import_path(ctx: Ctx, path: String, tags: Array = [], rel_dir: String = "", depth: int = 0, col: String = "") -> void:
	if ctx.cancelled():
		return
	if col.is_empty():
		col = str(ctx.opts.get("collection", ""))
	if DirAccess.dir_exists_absolute(path):
		_import_folder(ctx, path, tags, depth, col)
		return
	if not FileAccess.file_exists(path):
		ctx.error(T("%s: file not found") % path.get_file())
		return
	if depth == 0 and ctx.opts.get("exclude") is Dictionary and (ctx.opts["exclude"] as Dictionary).has(path):
		return   # wave 10 (assets): left out in the import preview
	if depth == 0 and not _in_only(ctx, path):
		return   # assets-fix: not in the import preview's list (opts.only)
	var ext := path.get_extension().to_lower()
	if LibArchive.EXTS.has(ext):
		if depth > MAX_DEPTH:
			ctx.error(T("%s: nested too deeply") % path.get_file())
			return
		ctx.packed += 1
		_import_zip(ctx, path, tags, depth, col)
		ctx.packed -= 1
	elif ext == "dungeondraft_pack":
		ctx.packed += 1
		import_pack(ctx, path, tags, col)
		ctx.packed -= 1
	elif UVTT_EXTS.has(ext):
		import_uvtt(ctx, path, tags, col)
	else:
		ctx.total += 1 if depth == 0 else 0
		ingest(ctx, {"path": path}, path.get_file(), rel_dir, tags, col if not col.is_empty() else "local", {}, depth == 0)
		ctx.step(path.get_file())


static func _import_folder(ctx: Ctx, dir: String, tags: Array, depth: int, col: String) -> void:
	var files := Store.walk(dir)
	files.sort()
	ctx.total += files.size()
	var base := dir.get_file()
	for f in files:
		if ctx.cancelled():
			return
		var rel := f.substr(dir.length()).trim_prefix("/")
		var parts := rel.split("/", false)
		var ftags: Array = tags.duplicate()
		for i in parts.size() - 1:
			_add_tag(ftags, parts[i])
		var sub := base
		if parts.size() > 1:
			sub = base.path_join("/".join(parts.slice(0, parts.size() - 1)))
		var ext := f.get_extension().to_lower()
		if ctx.opts.get("exclude") is Dictionary and (ctx.opts["exclude"] as Dictionary).has(f):
			ctx.step(f.get_file())   # wave 10 (assets): left out in the import preview
			continue
		if depth == 0 and not _in_only(ctx, f):
			ctx.step(f.get_file())   # assets-fix: only what the import preview listed and the GM kept ticked
			continue
		if LibArchive.EXTS.has(ext) or ext == "dungeondraft_pack" or UVTT_EXTS.has(ext):
			import_path(ctx, f, ftags, sub, depth + 1, col)
		else:
			ingest(ctx, {"path": f}, f.get_file(), sub, ftags, col if not col.is_empty() else "local", {}, false)
		ctx.step(f.get_file())

## assets-fix: opts.only (path -> true, from the import preview) limits a top-level import to exactly these files; no
## "only" key = everything (every other caller).
static func _in_only(ctx: Ctx, path: String) -> bool:
	var only: Variant = ctx.opts.get("only")
	return not (only is Dictionary) or (only as Dictionary).has(path)

# ================================================================ single payload

## Copy / write one payload into a collection and emit its library item.
## src: {path} or {bytes}. over: per-item overrides (name, kind, category, tags, meta, source).
## Returns the new item ({} if skipped).
static func ingest(ctx: Ctx, src: Dictionary, file_name: String, rel_dir: String, tags: Array, col: String, over: Dictionary = {}, report_unsupported: bool = true) -> Dictionary:
	var ext := file_name.get_extension().to_lower()
	var kind := str(over.get("kind", ctx.opts.get("kind", "")))
	var by_ext := kind_for_ext(ext)
	if by_ext == "video":
		if video_as_anim(ctx, str(src.get("path", "")), over):
			return ingest_video_anim(ctx, src, file_name, rel_dir, tags, col, over)
		return ingest_video(ctx, src, file_name, rel_dir, tags, col, over)
	if by_ext.is_empty():
		if report_unsupported or not IGNORED_EXTS.has(ext):
			ctx.unsupported.append(file_name)
			if report_unsupported:
				ctx.error(T("%s: file type .%s is not supported") % [file_name, ext])
		return {}
	if kind.is_empty() or (by_ext == "sound") != (kind == "sound"):
		kind = by_ext
	var has_bytes := src.has("bytes")
	var bytes: PackedByteArray = src.get("bytes", PackedByteArray())
	var src_path := str(src.get("path", ""))
	var hash := sha256_bytes(bytes) if has_bytes else FileAccess.get_sha256(src_path)
	if hash.is_empty():
		ctx.error(T("%s: the file cannot be read") % file_name)
		return {}
	var item := Model.library_item(kind, str(over.get("name", ctx.opts.get("name", pretty_name(file_name.get_basename())))))
	var existing := str(ctx.lib.call("_claim_hash", hash, item["id"]))
	if not existing.is_empty():
		ctx.duplicates += 1
		ctx.dupe_ids.append(existing)
		if not src_path.is_empty():
			ctx.path_ids[src_path] = existing
		return {}
	var rel := "files".path_join(safe_rel(rel_dir)).path_join(Store.safe_filename(file_name.get_basename()) + "." + ext)
	var dest := str(ctx.lib.call("_reserve_file", ctx.root.path_join(col).path_join(rel)))
	var ok := Store.write_bytes(dest, bytes) if has_bytes else Store.copy_file(src_path, dest)
	if not ok:
		ctx.lib.call("_release_hash", hash)
		ctx.error(T("%s: copying failed") % file_name)
		return {}
	item["collection"] = col
	item["file"] = dest.substr(ctx.root.path_join(col).length() + 1)
	var all_tags: Array = []
	for t in ctx.opts.get("tags", []):
		_add_tag(all_tags, str(t))
	for t in tags:
		_add_tag(all_tags, str(t))
	for t in over.get("tags", []):
		_add_tag(all_tags, str(t))
	item["tags"] = all_tags
	var source: Dictionary = (ctx.opts.get("source", {}) as Dictionary).duplicate(true)
	source.merge(over.get("source", {}), true)
	if not source.has("origin"):
		source["origin"] = src_path if not src_path.is_empty() else file_name
	source["imported"] = Store.now_iso()
	item["source"] = source
	var meta: Dictionary = {"hash": hash, "size": bytes.size() if has_bytes else _file_size(dest)}
	var category := str(over.get("category", ctx.opts.get("category", "")))
	var by_folder := false                 # the open own folder decided what this is
	if by_ext == "image":
		var head := bytes if has_bytes else _file_head(dest, 262144)
		var size := image_size_from_header(head, ext)
		# animated pictures: header facts now (cheap), the canonical file below (worker) or later (Library)
		if not AnimDecode.format_of(head).is_empty():
			var facts := AnimDecode.info(bytes if has_bytes else FileAccess.get_file_as_bytes(dest))
			if not facts.is_empty():
				meta["anim"] = anim_meta(facts)
		var img: Image = null
		if size.x <= 0 or size.y <= 0:
			img = load_image(dest)
			if img == null:
				ctx.lib.call("_release_hash", hash)
				DirAccess.remove_absolute(dest)
				ctx.error(T("%s: the image cannot be read") % file_name)
				return {}
			size = img.get_size()
		meta["w"] = size.x
		meta["h"] = size.y
		var guess := guess_image(file_name, all_tags, size.x, size.y)
		if category.is_empty() and str(guess["category"]) == "object" and _maybe_token(size, ext):
			if img == null:
				img = load_image(dest)
			if img != null and looks_like_token(img):
				guess["category"] = "token"
				guess["weak"] = ""
		meta.merge(guess["meta"], true)
		if category.is_empty():
			category = str(guess["category"])
			var want := _folder_category(ctx, src_path)
			if not want.is_empty() and want != category and (ctx.opts.get("folder_onto", false) == true or _gives_way(str(guess["weak"]), want, size)):
				category = want
				by_folder = true
				if want != "map_image" and meta.has("grid_guess"):
					for k in ["grid_px", "grid_guess", "grid_source"]:
						meta.erase(k)
				elif want == "map_image":
					meta.erase("ppc")
		if kind == "image" and guess.get("handout", false) and not over.has("kind") and not ctx.opts.has("kind"):
			item["kind"] = "handout"
	else:
		var stream := load_audio(dest)
		if stream == null:
			ctx.lib.call("_release_hash", hash)
			DirAccess.remove_absolute(dest)
			ctx.error(T("%s: the audio file cannot be read") % file_name)
			return {}
		var dur := stream.get_length()
		meta["duration"] = snappedf(dur, 0.01)
		if category.is_empty():
			category = _folder_category(ctx, src_path)
		if not Model.SOUND_CATEGORIES.has(category):      # none, or one for the pictures of the same import
			category = guess_sound(file_name, all_tags, dur)
	meta.merge(external_meta(ctx.opts.get("meta", {})), true)
	meta.merge(over.get("meta", {}), true)    # over: built by the importers (manifest values are filtered at the source)
	if meta.get("anim") is Dictionary and not ctx.sync:
		_build_canonical(ctx, meta, dest, col)  # on the import worker; synchronous imports leave it to the Library
	if category == "handout" and by_ext == "image":
		# callers may pass the handout kind as a category
		item["kind"] = "handout"
		category = "other"
	item["category"] = category
	item["meta"] = meta
	_apply_import_defaults(ctx, item, src_path, file_name, by_ext == "image" and over.get("category", ctx.opts.get("category", "")) == "", by_folder)
	_apply_import_align(ctx, item, src_path)
	if ctx.primary_id.is_empty():
		ctx.primary_id = item["id"]
	if not src_path.is_empty():
		ctx.path_ids[src_path] = item["id"]
	ctx.emit(item)
	return item


## Own folders (LibFolderOps.import_opts): the category the files of this import are meant to have – opts.folder_category –
## unless a layer was CHOSEN for the file in the import preview. What an archive holds keeps its own categories. "" = none.
static func _folder_category(ctx: Ctx, src_path: String) -> String:
	if ctx.packed > 0:
		return ""
	var per: Variant = ctx.opts.get("per_path", {})
	if per is Dictionary and (per as Dictionary).get(src_path) is Dictionary and per[src_path].get("chosen", false) == true:
		return ""
	return str(ctx.opts.get("folder_category", ""))


## Files imported while a folder is merely open (not dropped onto it): only a detection that was a guess gives way. A name
## that says map, token, portrait …, a grid in it or round token art stay what they are. weak: see guess_image().
static func _gives_way(weak: String, want: String, size: Vector2i) -> bool:
	if weak == "big":                      # taken for a map picture only because it is large
		return want == "handout" or (want == "path" and size.x >= size.y * 2) or (want in ["texture", "terrain", "pattern", "roof"] and size.x == size.y)
	return weak == "object"


## wave 10 (assets): the defaults chosen in the import preview (opts.defaults for every file, opts.per_path[path] for
## one file: {defaults: {...}}) become the item's defaults record; a chosen layer also decides what a "WxH" / "<n>dpi"
## in the file name means (D6: map grid on the Map layer, footprint elsewhere) and, unless the caller fixed the
## category, the functional category (Map layer -> map picture, Characters -> token, else object).
static func _apply_import_defaults(ctx: Ctx, item: Dictionary, src_path: String, file_name: String, may_recategorize: bool, by_folder: bool = false) -> void:
	var dflt: Dictionary = (ctx.opts.get("defaults", {}) as Dictionary).duplicate(true) if ctx.opts.get("defaults") is Dictionary else {}
	var per: Variant = ctx.opts.get("per_path", {})
	if per is Dictionary and (per as Dictionary).get(src_path) is Dictionary:
		var pp: Dictionary = per[src_path]
		if pp.get("defaults") is Dictionary:
			dflt.merge(pp["defaults"], true)
	if by_folder:
		dflt.erase("frame")                # the layer that was detected for something else; the category has its own
	if dflt.is_empty():
		return
	item["defaults"] = LibDefaults.clean(dflt)
	var frame := str(dflt.get("frame", ""))
	if not LibDefaults.FRAMES.has(frame) or str(item.get("kind", "")) != "image":
		return
	var meta: Dictionary = item["meta"]
	var lm := LibDefaults.meta_for_layer(file_name.get_basename(), Store.f(meta.get("w", 0)), Store.f(meta.get("h", 0)), frame)
	if not lm.is_empty():
		for k in ["ppc", "size_source", "grid_px", "grid_source", "grid_guess", "cols", "rows"]:
			meta.erase(k)
		meta.merge(lm, true)
	if not may_recategorize:
		return
	var cat := str(item.get("category", ""))
	if frame == "map" and cat in ["object", "token", "portrait", "other", ""]:
		item["category"] = "map_image"
		meta.erase("ppc")
	elif frame == "character" and cat in ["object", "map_image", "other", ""]:
		item["category"] = "token"
	elif frame != "map" and frame != "character" and cat == "map_image":
		item["category"] = "object"
	if str(item["category"]) in ["object", "token", "portal"] and not meta.has("ppc"):
		meta["ppc"] = Model.ASSET_PPC if not meta.has("grid_px") else Store.f(meta["grid_px"])

## wave 11 (fitlibrary): the picture's alignment record — from the import preview (opts.per_path[path].align, made with
## "Align …" before the import) or from an importer that knows the exact grid (over.meta.align, e.g. UVTT). Runs AFTER
## _apply_import_defaults (whose layer sizing may rewrite meta.grid_px — critic A6): MapFit.store keeps the legacy grid
## keys in sync and marks the size as the user's / the file's own, so the grid detection never replaces it. Pure on
## the item (worker-safe). Existing duplicates get the record after the import (Library._job_done, path_ids).
static func _apply_import_align(ctx: Ctx, item: Dictionary, src_path: String) -> void:
	if not str(item.get("kind", "")) in ["image", "video"]:
		return
	var rec: Dictionary = {}
	var per: Variant = ctx.opts.get("per_path", {})
	if not src_path.is_empty() and per is Dictionary and (per as Dictionary).get(src_path) is Dictionary:
		var pp: Dictionary = per[src_path]
		if pp.get("align") is Dictionary:
			rec = pp["align"]
	var meta: Dictionary = item.get("meta", {}) if item.get("meta") is Dictionary else {}
	if rec.is_empty() and meta.get("align") is Dictionary:
		rec = meta["align"]
	if rec.is_empty() or Store.f(rec.get("scale_x", 0.0)) <= 0.0:
		meta.erase("align")
		return
	MapFit.store(item, rec)

# ================================================================ animated pictures

## item.meta.anim from AnimDecode.info() / AnimBuild facts: {frames, w, h, duration, loops, source}.
static func anim_meta(facts: Dictionary) -> Dictionary:
	return {"frames": int(facts.get("frames", 0)), "w": int(facts.get("w", 0)), "h": int(facts.get("h", 0)),
		"duration": snappedf(float(facts.get("duration", 0.0)), 0.001), "loops": int(facts.get("loops", 0)),
		"source": str(facts.get("source", facts.get("fmt", "")))}


## Write the canonical animated WebP of a just copied animated picture (import worker): meta.anim gets its file and
## the facts of the canonical file. A picture that cannot be converted stays a still (its first frame).
static func _build_canonical(ctx: Ctx, meta: Dictionary, dest: String, col: String) -> void:
	var col_dir := ctx.root.path_join(col)
	var target := str(ctx.lib.call("_reserve_file", dest + ".anim.webp"))
	var built := AnimBuild.build_canonical(dest, target)
	if not bool(built.get("ok", false)):
		meta.erase("anim")
		return
	var canon := dest if bool(built["same"]) else target
	var anim := anim_meta(built["anim"])
	anim["source"] = str((meta["anim"] as Dictionary).get("source", anim["source"]))
	anim["file"] = canon.substr(col_dir.length() + 1)
	meta["anim"] = anim


## Should this video become an animated picture (token / effect) instead of a video map? per_path[path].video_as,
## then over / opts video_as ("anim" | "map"), then a picture category that wants one (ANIM_CATEGORIES).
static func video_as_anim(ctx: Ctx, src_path: String, over: Dictionary) -> bool:
	var per: Variant = ctx.opts.get("per_path", {})
	if not src_path.is_empty() and per is Dictionary and (per as Dictionary).get(src_path) is Dictionary:
		var pp: Dictionary = per[src_path]
		if pp.has("video_as"):
			return str(pp["video_as"]) == "anim"
	var how := str(over.get("video_as", ctx.opts.get("video_as", "")))
	if not how.is_empty():
		return how == "anim"
	var cat := str(over.get("category", ctx.opts.get("category", "")))
	if cat.is_empty() and ctx.opts.get("folder_onto", false) == true:
		cat = _folder_category(ctx, src_path)      # dropped onto a folder of tokens / effects
	return ANIM_CATEGORIES.has(cat)


## Convert one video through VideoTools.convert_anim into an animated picture: a kind "image" item whose file IS the
## canonical animated WebP (lossy frames, alpha kept when ffmpeg can decode it). BLOCKING (ffmpeg) — import worker.
## Dedupe is separate from video maps of the same file (hash "<sha256>:anim"). Without ffmpeg's libvpx a VP8 / VP9
## video loses its transparency: a warning, and the blend starts as "screen" (black vanishes).
static func ingest_video_anim(ctx: Ctx, src: Dictionary, file_name: String, rel_dir: String, tags: Array, col: String, over: Dictionary = {}) -> Dictionary:
	var has_bytes := src.has("bytes")
	var src_path := str(src.get("path", ""))
	var tmp_dir := ""
	if has_bytes:
		tmp_dir = ctx.tmp.path_join(Store.new_id())
		src_path = tmp_dir.path_join(Store.safe_filename(file_name.get_basename()) + "." + file_name.get_extension().to_lower())
		if not Store.write_bytes(src_path, src["bytes"]):
			ctx.error(T("%s: the file cannot be read") % file_name)
			Store.remove_recursive(tmp_dir)
			return {}
	var sha := FileAccess.get_sha256(src_path)
	if sha.is_empty():
		ctx.error(T("%s: the file cannot be read") % file_name)
		if not tmp_dir.is_empty():
			Store.remove_recursive(tmp_dir)
		return {}
	var hash := sha + ":anim"
	var base := file_name.get_basename()
	var item := Model.library_item("image", str(over.get("name", ctx.opts.get("name", pretty_name(base)))))
	var existing := str(ctx.lib.call("_claim_hash", hash, item["id"]))
	if not existing.is_empty():
		ctx.duplicates += 1
		ctx.dupe_ids.append(existing)
		if not has_bytes:
			ctx.path_ids[src_path] = existing
		if not tmp_dir.is_empty():
			Store.remove_recursive(tmp_dir)
		return {}
	var col_dir := ctx.root.path_join(col)
	var rel := "files".path_join(safe_rel(rel_dir)).path_join(Store.safe_filename(base) + ".webp")
	var dest := str(ctx.lib.call("_reserve_file", col_dir.path_join(rel)))
	var label := str(item["name"])
	var progress := func(fraction: float) -> void:
		if not ctx.sync:
			ctx.lib.call_deferred("_video_progress", ctx.gen, label, clampf(fraction, 0.0, 1.0), ctx.opts.get("silent", false) == true)
	progress.call(0.0)
	var vopts: Dictionary = (ctx.opts.get("video", {}) as Dictionary).duplicate() if ctx.opts.get("video") is Dictionary else {}
	if not ctx.sync and not vopts.has("cancel"):
		vopts["cancel"] = ctx.cancelled
	var relax := not ctx.sync and OS.get_thread_caller_id() != OS.get_main_thread_id()
	if relax:
		Thread.set_thread_safety_checks_enabled(false)
	var res: Dictionary = VideoTools.convert_anim(src_path, dest, vopts, progress)
	if relax:
		Thread.set_thread_safety_checks_enabled(true)
	if not tmp_dir.is_empty():
		Store.remove_recursive(tmp_dir)
	if res.get("ok", false) != true or not FileAccess.file_exists(dest):
		ctx.lib.call("_release_hash", hash)
		if FileAccess.file_exists(dest):
			DirAccess.remove_absolute(dest)
		ctx.unsupported.append(file_name)
		ctx.error(video_error_text(file_name, str(res.get("error", ""))))
		if not ctx.sync:
			ctx.lib.call_deferred("_video_progress", ctx.gen, label, -1.0, true)
		return {}
	var facts: Dictionary = res.get("meta", {}) if res.get("meta") is Dictionary else {}
	item["collection"] = col
	item["file"] = dest.substr(col_dir.length() + 1)
	var all_tags: Array = []
	for t in ctx.opts.get("tags", []):
		_add_tag(all_tags, str(t))
	for t in tags:
		_add_tag(all_tags, str(t))
	for t in over.get("tags", []):
		_add_tag(all_tags, str(t))
	item["tags"] = all_tags
	var source: Dictionary = (ctx.opts.get("source", {}) as Dictionary).duplicate(true)
	source.merge(over.get("source", {}), true)
	if not source.has("origin"):
		source["origin"] = file_name if has_bytes else src_path
	source["imported"] = Store.now_iso()
	item["source"] = source
	var anim := anim_meta(facts)
	anim["source"] = "video"
	anim["file"] = item["file"]
	var meta := {"hash": hash, "size": _file_size(dest), "w": int(facts.get("w", 0)), "h": int(facts.get("h", 0)),
		"original_name": file_name, "anim": anim}
	if bool(res.get("alpha_lost", false)):
		meta["blend"] = {"mode": "screen"}
		ctx.error(T("%s: the video's transparency is lost – this ffmpeg cannot decode it (it needs libvpx). The picture starts with “black vanishes”.") % file_name)
	meta.merge(external_meta(ctx.opts.get("meta", {})), true)
	meta.merge(over.get("meta", {}), true)
	item["meta"] = meta
	var category := str(over.get("category", ctx.opts.get("category", "")))
	if category.is_empty():
		category = _folder_category(ctx, src_path)
	if not Model.IMAGE_CATEGORIES.has(category) or category == "map_image":
		category = _anim_category(ctx, src_path if not has_bytes else "")
	item["category"] = category
	if category in ["object", "token"] and not meta.has("ppc"):
		meta["ppc"] = Model.ASSET_PPC
	_apply_import_defaults(ctx, item, "" if has_bytes else src_path, file_name, false)
	if ctx.primary_id.is_empty():
		ctx.primary_id = item["id"]
	if not has_bytes:
		ctx.path_ids[src_path] = item["id"]
	if not ctx.sync:
		ctx.lib.call_deferred("_video_progress", ctx.gen, label, 2.0, true)
	ctx.emit(item)
	return item


## Category of a video made into an animated picture: a token on the Characters layer, else an effect.
static func _anim_category(ctx: Ctx, src_path: String) -> String:
	var frame := ""
	var per: Variant = ctx.opts.get("per_path", {})
	if not src_path.is_empty() and per is Dictionary and (per as Dictionary).get(src_path) is Dictionary:
		var d: Variant = ((per as Dictionary)[src_path] as Dictionary).get("defaults")
		if d is Dictionary:
			frame = str((d as Dictionary).get("frame", ""))
	if frame.is_empty() and ctx.opts.get("defaults") is Dictionary:
		frame = str((ctx.opts["defaults"] as Dictionary).get("frame", ""))
	return "token" if frame == "character" else "effect"

# ================================================================ video (animated maps)

## Message for a failed conversion (VideoTools' own text explains a missing ffmpeg).
static func video_error_text(file_name: String, error: String) -> String:
	var detail := error.strip_edges()
	if detail.length() > 260:
		detail = detail.left(260) + " …"
	if detail.is_empty():
		return T("%s: the video cannot be converted") % file_name
	return T("%s: the video cannot be converted – %s") % [file_name, detail]


## Convert one video through VideoTools into its own folder inside the collection and emit a
## library item of kind "video" (category "map_video"). BLOCKING (ffmpeg) — runs on the import
## worker. src: {path} or {bytes}. Returns the new item ({} if skipped / failed).
static func ingest_video(ctx: Ctx, src: Dictionary, file_name: String, rel_dir: String, tags: Array, col: String, over: Dictionary = {}) -> Dictionary:
	var has_bytes := src.has("bytes")
	var src_path := str(src.get("path", ""))
	var tmp_dir := ""
	if has_bytes:
		# archives hand over bytes: ffmpeg needs a real file
		tmp_dir = ctx.tmp.path_join(Store.new_id())
		src_path = tmp_dir.path_join(Store.safe_filename(file_name.get_basename()) + "." + file_name.get_extension().to_lower())
		if not Store.write_bytes(src_path, src["bytes"]):
			ctx.error(T("%s: the file cannot be read") % file_name)
			Store.remove_recursive(tmp_dir)
			return {}
	var hash := FileAccess.get_sha256(src_path)
	if hash.is_empty():
		ctx.error(T("%s: the file cannot be read") % file_name)
		if not tmp_dir.is_empty():
			Store.remove_recursive(tmp_dir)
		return {}
	var base := file_name.get_basename()
	var item := Model.library_item("video", str(over.get("name", ctx.opts.get("name", pretty_name(base)))))
	var existing := str(ctx.lib.call("_claim_hash", hash, item["id"]))
	if not existing.is_empty():
		ctx.duplicates += 1
		ctx.dupe_ids.append(existing)
		if not has_bytes:
			ctx.path_ids[src_path] = existing
		if not tmp_dir.is_empty():
			Store.remove_recursive(tmp_dir)
		return {}
	# every video gets its own folder: the converter may write several files (video, audio track, poster)
	var col_dir := ctx.root.path_join(col)
	var bundle := str(ctx.lib.call("_reserve_dir", col_dir.path_join("files").path_join(safe_rel(rel_dir)).path_join(Store.safe_filename(base) + "-video")))
	var label := str(item["name"])
	var progress := func(fraction: float) -> void:
		if not ctx.sync:
			ctx.lib.call_deferred("_video_progress", ctx.gen, label, clampf(fraction, 0.0, 1.0), ctx.opts.get("silent", false) == true)
	progress.call(0.0)
	var vopts: Dictionary = (ctx.opts.get("video", {}) as Dictionary).duplicate() if ctx.opts.get("video") is Dictionary else {}
	if not ctx.sync and not vopts.has("cancel"):
		vopts["cancel"] = ctx.cancelled          # quitting / switching the workspace stops ffmpeg
	# VideoTools reads the App settings through the scene tree; on a worker thread that trips
	# Godot's thread guard (and the user's ffmpeg path would be ignored) — relax it for this call.
	var relax := not ctx.sync and OS.get_thread_caller_id() != OS.get_main_thread_id()
	if relax:
		Thread.set_thread_safety_checks_enabled(false)
	var res: Dictionary = VideoTools.convert(src_path, bundle, vopts, progress)
	if relax:
		Thread.set_thread_safety_checks_enabled(true)
	if not tmp_dir.is_empty():
		Store.remove_recursive(tmp_dir)
	var out_name := str(res.get("file", ""))
	if res.get("ok", false) != true or out_name.is_empty() or not FileAccess.file_exists(bundle.path_join(out_name)):
		ctx.lib.call("_release_hash", hash)
		Store.remove_recursive(bundle)
		ctx.unsupported.append(file_name)
		ctx.error(video_error_text(file_name, str(res.get("error", ""))))
		if not ctx.sync:
			ctx.lib.call_deferred("_video_progress", ctx.gen, label, -1.0, true)
		return {}
	var playable := bundle.path_join(out_name)
	var rel_bundle := bundle.substr(col_dir.length() + 1)
	item["collection"] = col
	item["category"] = "map_video"
	item["file"] = rel_bundle.path_join(out_name)
	var all_tags: Array = []
	for t in ctx.opts.get("tags", []):
		_add_tag(all_tags, str(t))
	for t in tags:
		_add_tag(all_tags, str(t))
	for t in over.get("tags", []):
		_add_tag(all_tags, str(t))
	item["tags"] = all_tags
	var source: Dictionary = (ctx.opts.get("source", {}) as Dictionary).duplicate(true)
	source.merge(over.get("source", {}), true)
	if not source.has("origin"):
		source["origin"] = file_name if has_bytes else src_path
	source["imported"] = Store.now_iso()
	item["source"] = source
	var meta: Dictionary = (res.get("meta", {}) as Dictionary).duplicate(true) if res.get("meta") is Dictionary else {}
	if not meta.has("original_name"):
		meta["original_name"] = file_name
	meta["hash"] = hash
	meta["size"] = _file_size(playable)
	meta["bundle"] = rel_bundle
	# still frame for thumbnails / previews
	var poster: Image = VideoTools.poster(playable)
	if poster != null and not poster.is_empty():
		if Store.i(meta.get("w", 0)) <= 0 or Store.i(meta.get("h", 0)) <= 0:
			meta["w"] = poster.get_width()
			meta["h"] = poster.get_height()
		if poster.save_webp(bundle.path_join("poster.webp"), true, 0.85) == OK:
			meta["poster"] = rel_bundle.path_join("poster.webp")
	# grid hints from the file name ("Taverne 30x20.mp4", "… 140ppi")
	var w := Store.i(meta.get("w", 0))
	var h := Store.i(meta.get("h", 0))
	var grid := grid_from_name(base.to_lower())
	if grid.has("cols") and w > 0 and h > 0:
		var gx := float(w) / float(grid["cols"])
		var gy := float(h) / float(grid["rows"])
		if absf(gx - gy) / maxf(gx, gy) < 0.04:
			meta["grid_px"] = snappedf((gx + gy) * 0.5, 0.01)
			meta["cols"] = int(grid["cols"])
			meta["rows"] = int(grid["rows"])
	elif grid.has("px") and w > 0:
		meta["grid_px"] = float(grid["px"])      # meta.w / h are the ORIGINAL size = map space
	meta.merge(external_meta(ctx.opts.get("meta", {})), true)
	meta.merge(over.get("meta", {}), true)    # over: built by the importers (manifest values are filtered at the source)
	item["meta"] = meta
	_apply_import_defaults(ctx, item, "" if has_bytes else src_path, file_name, false)
	_apply_import_align(ctx, item, "" if has_bytes else src_path)
	if ctx.primary_id.is_empty():
		ctx.primary_id = item["id"]
	if not has_bytes:
		ctx.path_ids[src_path] = item["id"]
	if not ctx.sync:
		ctx.lib.call_deferred("_video_progress", ctx.gen, label, 2.0, true)
	ctx.emit(item)
	return item

# ================================================================ guessing

static func pretty_name(base: String) -> String:
	var s := base.replace("_", " ").strip_edges()
	while s.contains("  "):
		s = s.replace("  ", " ")
	return s if not s.is_empty() else T("Untitled")


static func norm_tag(t: String) -> String:
	var s := t.replace("_", " ").strip_edges()
	while s.contains("  "):
		s = s.replace("  ", " ")
	return s.substr(0, 48)


static func _add_tag(tags: Array, t: String) -> void:
	t = norm_tag(t)
	if t.is_empty():
		return
	var low := t.to_lower()
	for e in tags:
		if str(e).to_lower() == low:
			return
	tags.append(t)


## Grid hints in a file name: {"cols","rows"} from "30x40", {"px"} from "140ppi" / "70px".
static func grid_from_name(name: String) -> Dictionary:
	var out := {}
	var low := name.to_lower()
	var re := RegEx.new()
	re.compile("(?<![0-9])([0-9]{1,3})\\s*[x×]\\s*([0-9]{1,3})(?![0-9])")
	var m := re.search(low)
	if m != null:
		var c := m.get_string(1).to_int()
		var r := m.get_string(2).to_int()
		if c >= 2 and r >= 2 and c <= 250 and r <= 250:
			out["cols"] = c
			out["rows"] = r
	re.compile("(?<![0-9])([0-9]{2,3})\\s*(ppi|dpi|px|ppc)(?![a-z])")
	m = re.search(low)
	if m != null:
		var px := m.get_string(1).to_int()
		if px >= 20 and px <= 600:
			out["px"] = px
	return out


static func _has_word(hay: String, words: Array) -> bool:
	for w in words:
		if hay.contains(w):
			return true
	return false


## -> {category, meta: {grid_px?, cols?, rows?, ppc?}, handout?, weak}. weak: nothing spoke for the category – "object" = it is
## one because nothing fitted, "big" = a map picture only because of its size, "" = name, folder or grid decided.
static func guess_image(file_name: String, tags: Array, w: int, h: int) -> Dictionary:
	var low := file_name.get_basename().to_lower()
	var hay := low
	for t in tags:
		hay += " " + str(t).to_lower()
	var meta := {}
	var grid := grid_from_name(low)
	var category := ""
	var big := maxi(w, h) >= 1400 and w * h >= 1500000
	# wave 10 (assets, D6): a small "WxH" ("Ogre_2x2", "token 1x1") on a picture that is not big is a PIECE with a
	# footprint in cells (prop, token …), not a battle map
	var ns := LibDefaults.name_size(low)
	var piece := ns.has("cols") and maxi(int(ns["cols"]), int(ns["rows"])) <= LibDefaults.PIECE_MAX_CELLS and not big
	if grid.has("cols") and not piece:
		var gx := float(w) / float(grid["cols"])
		var gy := float(h) / float(grid["rows"])
		if absf(gx - gy) / maxf(gx, gy) < 0.04 and gx >= 16.0:
			category = "map_image"
			meta["grid_px"] = snappedf((gx + gy) * 0.5, 0.01)
			meta["cols"] = int(grid["cols"])
			meta["rows"] = int(grid["rows"])
		elif big:
			# rotated (rows x cols)?
			gx = float(w) / float(grid["rows"])
			gy = float(h) / float(grid["cols"])
			if absf(gx - gy) / maxf(gx, gy) < 0.04 and gx >= 16.0:
				category = "map_image"
				meta["grid_px"] = snappedf((gx + gy) * 0.5, 0.01)
				meta["cols"] = int(grid["rows"])
				meta["rows"] = int(grid["cols"])
	if grid.has("px") and not piece and (big or category == "map_image" or _has_word(hay, ["map", "karte"])):
		category = "map_image"
		meta["grid_px"] = float(grid["px"])
	var handout := false
	var weak := ""
	if category.is_empty():
		if _has_word(hay, ["handout"]):
			category = "other"
			handout = true
		elif _has_word(hay, ["_token", "token_", "token ", " token", "tokens", "-token", "token-"]) or low == "token":
			category = "token"
		elif _has_word(hay, ["portrait", "porträt", "avatar"]):
			category = "portrait"
		elif _has_word(hay, ["battlemap", "battle map", "battle_map", "karte", "maps", "_map", "map_", " map", "map ", "-map", "map-", "gridless", "gridded"]) and maxi(w, h) >= 700:
			category = "map_image"
		elif not _tile_category(low, tags, w, h).is_empty():
			category = _tile_category(low, tags, w, h)
		elif _has_word(hay, ["texture", "textur", "seamless", "tileable"]):
			category = "texture"
		elif big:
			category = "map_image"
			weak = "big"
		else:
			category = "object"
			weak = "object"
	if meta.has("grid_px"):
		meta["grid_source"] = "file"
	if category == "map_image" and not meta.has("grid_px"):
		# common export sizes dividing both sides; among them the one giving a typical battle-map size (about
		# 24 cells on the long side) wins – wave 8: the old order took the largest cell (a 70 px map often got
		# 140 or 200). Only a start value: the grid detection (Library.request_grid_detection) replaces it.
		var best := 0
		var best_d := INF
		for px in [140, 100, 70, 200, 256, 72, 50, 128]:
			if w % px == 0 and h % px == 0 and w / px >= 4 and h / px >= 4:
				var d := absf(float(maxi(w, h)) / px - 24.0)
				if d < best_d - 0.001:
					best_d = d
					best = px
		if best > 0:
			meta["grid_px"] = float(best)
			meta["grid_guess"] = true
			meta["grid_source"] = "estimated"
	if category in ["object", "token", "portal", "portrait", "other"]:
		# wave 10 (assets, D6): "WxH" = footprint in cells, "<n>dpi" = px per cell for pieces too
		var pm := LibDefaults.meta_for_layer(low, float(w), float(h), "prop")
		if not pm.is_empty():
			meta.merge(pm, true)
	if (category == "object" or category == "token" or category == "portal") and not meta.has("ppc"):
		meta["ppc"] = Model.ASSET_PPC
	return {"category": category, "meta": meta, "handout": handout, "weak": weak}


## "terrain" | "path" | "pattern" | "roof" | "" from folder names (tags) and words in the file name.
## File-name words only count when the image has a tile-like shape (square power of two, or a
## strip at least twice as long as high for paths) — "fence post.png" stays an object.
static func _tile_category(low_name: String, tags: Array, w: int, h: int) -> String:
	for i in range(tags.size() - 1, -1, -1):        # innermost folder wins
		var t := str(tags[i]).to_lower()
		for cat: String in TILE_FOLDER_WORDS:
			if (TILE_FOLDER_WORDS[cat] as Array).has(t):
				return cat
	var square_tile := w == h and w >= 64 and (w & (w - 1)) == 0
	for cat: String in TILE_NAME_WORDS:
		if (w >= h * 2 if cat == "path" else square_tile) and _has_word(low_name, TILE_NAME_WORDS[cat]):
			return cat
	return ""


static func _maybe_token(size: Vector2i, ext: String) -> bool:
	if not ext in ["png", "apng", "webp", "gif"]:
		return false
	var a := float(size.x) / maxf(1.0, float(size.y))
	return a > 0.97 and a < 1.03 and size.x >= 64 and size.x <= 2048


## Round art that fills its frame: transparent corners, opaque edge midpoints and centre.
static func looks_like_token(img: Image) -> bool:
	if img == null or img.is_empty() or img.detect_alpha() == Image.ALPHA_NONE:
		return false
	if img.is_compressed():
		return false
	var w := img.get_width()
	var h := img.get_height()
	# 10 % inset on the diagonals lies outside any inscribed circle (radius 0.57 w from the centre)
	# but inside a square object that merely has a transparent padding / drop shadow margin.
	var c := int(w * 0.10)
	for p: Vector2i in [Vector2i(c, c), Vector2i(w - 1 - c, c), Vector2i(c, h - 1 - c), Vector2i(w - 1 - c, h - 1 - c)]:
		if img.get_pixelv(p).a > 0.15:
			return false
	var e := int(w * 0.07)
	for p: Vector2i in [Vector2i(w / 2, e), Vector2i(w / 2, h - 1 - e), Vector2i(e, h / 2), Vector2i(w - 1 - e, h / 2), Vector2i(w / 2, h / 2)]:
		if img.get_pixelv(p).a < 0.6:
			return false
	return true


static func guess_sound(file_name: String, tags: Array, duration: float) -> String:
	var hay := file_name.get_basename().to_lower()
	for t in tags:
		hay += " " + str(t).to_lower()
	if _has_word(hay, ["sfx", "effect", "effekt", "hit", "impact", "spell", "door", "sword", "oneshot", "one-shot", "stinger"]) and duration < 30.0:
		return "sfx"
	if _has_word(hay, ["music", "musik", "theme", "song", "track", "score", "soundtrack", "bard", "battle"]):
		return "music"
	if _has_word(hay, ["ambien", "atmo", "loop", "wind", "rain", "regen", "tavern", "taverne", "forest", "wald", "cave", "höhle", "fire", "feuer", "water", "wasser", "crowd", "night", "nacht", "storm", "ocean", "river"]):
		return "ambience"
	if duration < 12.0:
		return "sfx"
	if duration > 150.0:
		return "music"
	return "ambience"

# ================================================================ low-level file helpers

static func sha256_bytes(bytes: PackedByteArray) -> String:
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	if not bytes.is_empty():
		hc.update(bytes)
	return hc.finish().hex_encode()


static func md5_bytes(bytes: PackedByteArray) -> PackedByteArray:
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_MD5)
	if not bytes.is_empty():
		hc.update(bytes)
	return hc.finish()


static func _file_size(path: String) -> int:
	var fa := FileAccess.open(path, FileAccess.READ)
	return fa.get_length() if fa != null else 0


static func _file_head(path: String, n: int) -> PackedByteArray:
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return PackedByteArray()
	return fa.get_buffer(mini(n, fa.get_length()))


## Sanitised relative path: no "..", no absolute parts, no hidden / hostile names. "" if unsafe.
static func safe_rel(path: String) -> String:
	var out := PackedStringArray()
	for part in path.replace("\\", "/").split("/", false):
		if part == ".":
			continue
		if part == "..":
			return ""
		var p := Platform.tidy_name(Store.safe_filename(part).lstrip("."))
		if p.is_empty():
			continue
		out.append(p.substr(0, 80))
	return "/".join(out)


static func _be16(b: PackedByteArray, o: int) -> int:
	return (b[o] << 8) | b[o + 1]


static func _be32(b: PackedByteArray, o: int) -> int:
	return (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]


## Image dimensions from the first bytes of a file, without decoding. (0,0) if unknown.
static func image_size_from_header(b: PackedByteArray, ext: String) -> Vector2i:
	var n := b.size()
	if n >= 24 and b[0] == 0x89 and b[1] == 0x50 and b[2] == 0x4e and b[3] == 0x47:
		return Vector2i(_be32(b, 16), _be32(b, 20))
	if n >= 4 and b[0] == 0xff and b[1] == 0xd8:
		var p := 2
		while p + 9 < n:
			if b[p] != 0xff:
				p += 1
				continue
			var m := b[p + 1]
			if m == 0xff:
				p += 1
				continue
			if m >= 0xc0 and m <= 0xcf and m != 0xc4 and m != 0xc8 and m != 0xcc:
				return Vector2i(_be16(b, p + 7), _be16(b, p + 5))
			if m == 0xd8 or (m >= 0xd0 and m <= 0xd7) or m == 0x01:
				p += 2
				continue
			p += 2 + _be16(b, p + 2)
		return Vector2i.ZERO
	if n >= 10 and b[0] == 0x47 and b[1] == 0x49 and b[2] == 0x46 and b[3] == 0x38:
		return Vector2i(b.decode_u16(6), b.decode_u16(8))       # GIF logical screen
	if n >= 30 and b[0] == 0x52 and b[1] == 0x49 and b[2] == 0x46 and b[3] == 0x46 and b[8] == 0x57 and b[9] == 0x45 and b[10] == 0x42 and b[11] == 0x50:
		var fourcc := b.slice(12, 16).get_string_from_ascii()
		if fourcc == "VP8 ":
			return Vector2i(b.decode_u16(26) & 0x3fff, b.decode_u16(28) & 0x3fff)
		if fourcc == "VP8L":
			var w := 1 + (b[21] | ((b[22] & 0x3f) << 8))
			var h := 1 + ((b[22] >> 6) | (b[23] << 2) | ((b[24] & 0x0f) << 10))
			return Vector2i(w, h)
		if fourcc == "VP8X":
			return Vector2i(1 + (b[24] | (b[25] << 8) | (b[26] << 16)), 1 + (b[27] | (b[28] << 8) | (b[29] << 16)))
		return Vector2i.ZERO
	if ext == "bmp" and n >= 26 and b[0] == 0x42 and b[1] == 0x4d:
		return Vector2i(absi(b.decode_s32(18)), absi(b.decode_s32(22)))
	if ext == "tga" and n >= 18:
		return Vector2i(b.decode_u16(12), b.decode_u16(14))
	return Vector2i.ZERO


## File extension for raw image bytes ("" if not a known image).
static func sniff_image_ext(b: PackedByteArray) -> String:
	if b.size() < 12:
		return ""
	if b[0] == 0x89 and b[1] == 0x50:
		return "png"
	if b[0] == 0xff and b[1] == 0xd8:
		return "jpg"
	if b[0] == 0x52 and b[1] == 0x49 and b[8] == 0x57 and b[9] == 0x45:
		return "webp"
	if b[0] == 0x47 and b[1] == 0x49 and b[2] == 0x46 and b[3] == 0x38:
		return "gif"
	return ""


## Largest SVG file the importer hands to the engine rasterizer.
const SVG_MAX_BYTES := 8 * 1024 * 1024
## Largest raster size (per side, px at scale 1) an SVG may declare.
const SVG_MAX_SIDE := 8192


## Sanity check BEFORE Image.load_svg_from_buffer: the engine's SVG loader crashes the whole
## process (SIGSEGV) on SVG text that ends inside a tag (partial download, half-synced file), also
## when "</svg>" follows. XMLParser does not detect these files, so this scans the text itself:
## valid UTF-8, size limit, every "<" closed by ">" before the next "<" (quote-aware; comments,
## CDATA and processing instructions are skipped as a whole), no "<" inside attribute values,
## an <svg> root with a closing "</svg>" (or a self-closing root) and declared width / height
## within SVG_MAX_SIDE. Thread-safe, pure. Used by load_image(); other modules decoding SVG
## bytes (e.g. market thumbnails) should call it too.
static func svg_is_sane(bytes: PackedByteArray) -> bool:
	if bytes.is_empty() or bytes.size() > SVG_MAX_BYTES:
		return false
	var s := bytes.get_string_from_utf8()
	if s.is_empty():
		return false
	var n := s.length()
	var i := 0
	var root_seen := false
	var root_closed := false
	var root_tag := ""
	while i < n:
		var lt := s.find("<", i)
		if lt < 0:
			break
		if s.substr(lt, 4) == "<!--":
			var e := s.find("-->", lt + 4)
			if e < 0:
				return false
			i = e + 3
			continue
		if s.substr(lt, 9) == "<![CDATA[":
			var e2 := s.find("]]>", lt + 9)
			if e2 < 0:
				return false
			i = e2 + 3
			continue
		if s.substr(lt, 2) == "<?":
			var e3 := s.find("?>", lt + 2)
			if e3 < 0:
				return false
			i = e3 + 2
			continue
		if s.substr(lt, 9) == "<!DOCTYPE":
			var gt := s.find(">", lt)
			var br := s.find("[", lt)
			if br >= 0 and (gt < 0 or br < gt):
				var e4 := s.find("]>", br)
				if e4 < 0:
					return false
				i = e4 + 2
				continue
		# quote-aware scan of one tag
		var j := lt + 1
		var closed := false
		while j < n:
			var c := s[j]
			if c == "\"" or c == "'":
				# jump over the attribute value; "<" is not allowed inside
				var qe := s.find(c, j + 1)
				if qe < 0:
					return false
				var lt2 := s.find("<", j + 1)
				if lt2 >= 0 and lt2 < qe:
					return false
				j = qe + 1
				continue
			if c == "<":
				return false
			elif c == ">":
				closed = true
				break
			j += 1
		if not closed:
			return false
		var tag := s.substr(lt, j - lt + 1)
		if not root_seen and not tag.begins_with("<!"):
			if not (tag.begins_with("<svg") or tag.begins_with("<svg:svg")) or (tag.length() > 4 and not " \t\r\n>/:".contains(tag[4])):
				return false
			root_seen = true
			root_tag = tag
			if tag.ends_with("/>"):
				root_closed = true
		elif tag.begins_with("</svg") or tag.begins_with("</svg:svg"):
			root_closed = true
		i = j + 1
	if not root_seen or not root_closed:
		return false
	for attr in ["width", "height"]:
		var v := _svg_attr(root_tag, attr)
		if v.is_empty() or v.ends_with("%"):
			continue
		var num := v.to_float()
		if num > SVG_MAX_SIDE or num < 0.0:
			return false
	var vb := _svg_attr(root_tag, "viewBox").replace(",", " ").split(" ", false)
	if vb.size() == 4 and _svg_attr(root_tag, "width").is_empty() and _svg_attr(root_tag, "height").is_empty():
		if vb[2].to_float() > SVG_MAX_SIDE or vb[3].to_float() > SVG_MAX_SIDE:
			return false
	return true


static func _svg_attr(tag: String, attr: String) -> String:
	var re := RegEx.create_from_string("[\\s:]" + attr + "\\s*=\\s*([\"'])(.*?)\\1")
	var m := re.search(tag)
	return m.get_string(2).strip_edges() if m != null else ""


## True for an absolute http:// or https:// URL without whitespace / control characters — the only
## links the library hands to the OS (pack manifests and synced data must not launch file:// or
## other scheme handlers). Thread-safe.
static func is_web_url(url: String) -> bool:
	var u := url.strip_edges()
	if u != url or u.length() > 2048:
		return false
	var low := u.to_lower()
	var rest := ""
	if low.begins_with("https://"):
		rest = u.substr(8)
	elif low.begins_with("http://"):
		rest = u.substr(7)
	else:
		return false
	if rest.is_empty() or rest.begins_with("/") or rest.begins_with("@"):
		return false
	for i in u.length():
		var c := u.unicode_at(i)
		if c <= 32 or c == 127 or c == 0x5c:    # control chars, space, backslash
			return false
	return true


## item.meta keys that hold file paths or bookkeeping of the library itself. Values supplied from
## outside (pack manifests, import options) never set them — a manifest could otherwise plant e.g.
## `wall_end: "../../x"` and make "delete item" remove a folder outside the library.
const INTERNAL_META_KEYS := ["wall_end", "bundle", "poster", "audio_file", "hash", "shared_file", "thumb_file", "anim", "prep", "prepared"]


## Copy of `meta` without INTERNAL_META_KEYS (non-dictionaries give {}).
static func external_meta(meta: Variant) -> Dictionary:
	if not meta is Dictionary:
		return {}
	var out: Dictionary = (meta as Dictionary).duplicate(true)
	for k in INTERNAL_META_KEYS:
		out.erase(k)
	return out


## Decode an image file (any supported format incl. SVG). null on failure. Thread-safe.
## Animated pictures (GIF, APNG, animated WebP) give their first frame.
static func load_image(path: String) -> Image:
	if not FileAccess.file_exists(path):
		return null
	var img := Image.new()
	var ext := path.get_extension().to_lower()
	var err := OK
	if ext == "svg":
		var svg_bytes := FileAccess.get_file_as_bytes(path)
		if not svg_is_sane(svg_bytes):
			return null
		err = img.load_svg_from_buffer(svg_bytes, 1.0)
	else:
		# decode by content, not by extension (packs often ship mislabelled files)
		var bytes := FileAccess.get_file_as_bytes(path)
		match sniff_image_ext(bytes):
			"png":
				if AnimDecode.is_apng(bytes) and not AnimDecode.apng_default_is_frame0(bytes):
					var f := AnimDecode.first_frame(bytes)  # the default image is not part of the animation
					if f != null and not f.is_empty():
						return f
					# no usable animation frame (e.g. a stray acTL left by an editor): the default image it is
				err = img.load_png_from_buffer(bytes)
			"jpg": err = img.load_jpg_from_buffer(bytes)
			"webp":
				if AnimWebP.is_animated(bytes):             # the engine cannot load these (error spam, no frame)
					img = AnimDecode.first_frame(bytes)
					return img if img != null and not img.is_empty() else null
				err = img.load_webp_from_buffer(bytes)
			"gif":
				img = AnimDecode.first_frame(bytes)
				return img if img != null and not img.is_empty() else null
			_:
				match ext:
					"bmp": err = img.load_bmp_from_buffer(bytes)
					"tga": err = img.load_tga_from_buffer(bytes)
					_: err = ERR_FILE_UNRECOGNIZED
	if err != OK or img.is_empty():
		return null
	return img


## Above this size fit_image() ends with the bilinear filter: LANCZOS needs several times the picture's memory (10200x6600 ->
## 8192: about 940 MB) and three times as long, and the ratio left is below 2.
const LANCZOS_MAX := 2048


## Shrink so that the longer side is <= max_dim (in place). Returns the applied scale divisor.
## best: the sharper filter at every size (a picture that is written to a file for good).
static func fit_image(img: Image, max_dim: int, best: bool = false) -> float:
	var longest := maxi(img.get_width(), img.get_height())
	if longest <= max_dim:
		return 1.0
	if img.is_compressed():
		img.decompress()
	var orig := float(longest)
	while maxi(img.get_width(), img.get_height()) >= max_dim * 2:
		img.shrink_x2()
	longest = maxi(img.get_width(), img.get_height())
	if longest > max_dim:
		var k := float(max_dim) / float(longest)
		img.resize(maxi(1, roundi(img.get_width() * k)), maxi(1, roundi(img.get_height() * k)),
			Image.INTERPOLATE_LANCZOS if best or max_dim <= LANCZOS_MAX else Image.INTERPOLATE_BILINEAR)
	return orig / float(maxi(img.get_width(), img.get_height()))


static func make_thumb(img: Image, bucket: int) -> Image:
	if img.is_compressed():
		img.decompress()
	if img.get_format() != Image.FORMAT_RGBA8 and img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGBA8)
	if img.has_mipmaps():
		img.clear_mipmaps()
	fit_image(img, bucket)
	return img


static func load_audio(path: String) -> AudioStream:
	if not FileAccess.file_exists(path):
		return null
	match path.get_extension().to_lower():
		"ogg": return AudioStreamOggVorbis.load_from_file(path)
		"mp3": return AudioStreamMP3.load_from_file(path)
		"wav": return AudioStreamWAV.load_from_file(path)
	return null


## JSON that may contain // and /* */ comments and trailing commas (pack.json is hand-written).
static func parse_json_lenient(text: String) -> Variant:
	var json := JSON.new()
	if json.parse(text) == OK:
		return json.data
	var out := PackedStringArray()
	var i := 0
	var n := text.length()
	var in_str := false
	while i < n:
		var ch := text[i]
		if in_str:
			out.append(ch)
			if ch == "\\" and i + 1 < n:
				i += 1
				out.append(text[i])
			elif ch == "\"":
				in_str = false
		elif ch == "\"":
			in_str = true
			out.append(ch)
		elif ch == "/" and i + 1 < n and text[i + 1] == "/":
			while i < n and text[i] != "\n":
				i += 1
			continue
		elif ch == "/" and i + 1 < n and text[i + 1] == "*":
			var end := text.find("*/", i + 2)
			i = n if end < 0 else end + 2
			continue
		else:
			out.append(ch)
		i += 1
	var cleaned := "".join(out)
	var re := RegEx.new()
	re.compile(",\\s*([}\\]])")
	cleaned = re.sub(cleaned, "$1", true)
	if json.parse(cleaned) == OK:
		return json.data
	return null

# ================================================================ zip

## name -> uncompressed size from the central directory ({} if it cannot be parsed, e.g. zip64).
static func zip_entry_sizes(path: String) -> Dictionary:
	var out := {}
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return out
	var flen := fa.get_length()
	var tail_len := mini(flen, 65557)
	fa.seek(flen - tail_len)
	var tail := fa.get_buffer(tail_len)
	var pos := -1
	var i := tail.size() - 22
	while i >= 0:
		if tail[i] == 0x50 and tail[i + 1] == 0x4b and tail[i + 2] == 0x05 and tail[i + 3] == 0x06:
			pos = i
			break
		i -= 1
	if pos < 0:
		return out
	var cd_size := tail.decode_u32(pos + 12)
	var cd_ofs := tail.decode_u32(pos + 16)
	if cd_ofs == 0xffffffff or cd_size == 0xffffffff or cd_ofs + cd_size > flen or cd_size > 256 * 1024 * 1024:
		return out
	fa.seek(cd_ofs)
	var cd := fa.get_buffer(cd_size)
	var p := 0
	while p + 46 <= cd.size() and cd.decode_u32(p) == 0x02014b50:
		var usize := cd.decode_u32(p + 24)
		var nlen := cd.decode_u16(p + 28)
		var xlen := cd.decode_u16(p + 30)
		var clen := cd.decode_u16(p + 32)
		out[cd.slice(p + 46, p + 46 + nlen).get_string_from_utf8()] = usize
		p += 46 + nlen + xlen + clen
	return out


static func _import_zip(ctx: Ctx, path: String, tags: Array, depth: int, col: String) -> void:
	var kind := path.get_extension().to_lower()
	if kind != "zip" and not ctx.sync and _file_size(path) > 60 * 1024 * 1024 and not LibArchive.is_ready(path, ctx.tmp):
		ctx.lib.call_deferred("_unpacking_toast", ctx.gen, path.get_file())
	var zr := LibArchive.open(path, ctx.tmp, ctx.cancelled)
	if not zr.error.is_empty():
		ctx.error("%s: %s" % [path.get_file(), zr.error])
		return
	var sizes := zr.sizes()
	var entries: Array = []            # [zip name, safe rel path]
	var total_bytes := 0
	var first_dirs := {}
	var manifest_entry := ""
	for name in zr.get_files():
		if name.ends_with("/") or name.begins_with("__MACOSX/") or name.contains("/__MACOSX/"):
			continue
		var rel := safe_rel(name)
		if rel.is_empty() or name.replace("\\", "/").split("/").has(".."):
			ctx.error(T("%s: unsafe path skipped (%s)") % [path.get_file(), name.left(60)])
			continue
		if name.get_file().begins_with("."):
			continue
		var sz := int(sizes.get(name, 0))
		if sz > MAX_ENTRY_BYTES:
			ctx.error(T("%s: %s is too large (%s)") % [path.get_file(), name.get_file(), Store.human_size(sz)])
			continue
		total_bytes += sz
		entries.append([name, rel])
		var parts := rel.split("/", false)
		first_dirs[parts[0] if parts.size() > 1 else ""] = true
		if name.get_file() == "dmc_package.json" and (manifest_entry.is_empty() or name.length() < manifest_entry.length()):
			manifest_entry = name
	if entries.size() > MAX_ARCHIVE_FILES or total_bytes > MAX_ARCHIVE_BYTES:
		ctx.error(T("%s: the archive is too large (%d files, %s unpacked)") % [path.get_file(), entries.size(), Store.human_size(total_bytes)])
		zr.close(true)
		return
	# strip a single common top-level folder ("Pack/…")
	var strip := ""
	if first_dirs.size() == 1 and not first_dirs.has(""):
		strip = str(first_dirs.keys()[0]) + "/"
	var manifest := {}
	if not manifest_entry.is_empty():
		var parsed: Variant = parse_json_lenient(zr.read_file(manifest_entry).get_string_from_utf8())
		if parsed is Dictionary:
			manifest = parsed
	var importable := 0
	for e in entries:
		var ext := str(e[1]).get_extension().to_lower()
		if IMAGE_EXTS.has(ext) or AUDIO_EXTS.has(ext) or UVTT_EXTS.has(ext) or VideoTools.EXTENSIONS.has(ext) or LibArchive.EXTS.has(ext) or ext == "dungeondraft_pack":
			importable += 1
	if importable == 0:
		ctx.error(T("%s: contains no files that can be imported") % path.get_file())
		zr.close(true)
		return
	var pack_name := str(manifest.get("name", pretty_name(path.get_file().get_basename())))
	var own_col := col.is_empty() and (not manifest.is_empty() or importable > 3)
	var target := col if not col.is_empty() else "local"
	var source := {"via": kind, "origin": path.get_file()}
	for k in ["author", "license", "attribution", "page_url", "version", "source_id"]:
		if manifest.has(k):
			source[k] = str(manifest[k])
	if own_col:
		target = str(ctx.lib.call("_reserve_collection", Store.slugify(str(manifest.get("id", pack_name)))))
		ctx.add_collection({
			"id": target, "name": pack_name, "description": str(manifest.get("description", "")),
			"source": source.duplicate(), "created": Store.now_iso(),
		})
	var base_tags: Array = tags.duplicate()
	for t in manifest.get("tags", []) if manifest.get("tags") is Array else []:
		_add_tag(base_tags, str(t))
	var per_item: Dictionary = manifest.get("items", {}) if manifest.get("items") is Dictionary else {}
	ctx.total += entries.size()
	var read_total := 0
	var unpack: Array = ctx.opts.get("unpack", []) if ctx.opts.get("unpack") is Array else []      # LibUnpack rules of the caller
	for e in entries:
		if ctx.cancelled():
			break
		var rel := str(e[1])
		if not strip.is_empty() and rel.begins_with(strip):
			rel = rel.substr(strip.length())
		var ext := rel.get_extension().to_lower()
		var fname := rel.get_file()
		ctx.step(fname)
		if fname == "dmc_package.json":
			continue
		var nested := LibArchive.EXTS.has(ext) or ext == "dungeondraft_pack" or UVTT_EXTS.has(ext)
		if not nested and kind_for_ext(ext).is_empty():
			continue
		var told := LibUnpack.over_for(unpack, rel) if not unpack.is_empty() else {}
		if told.has("skip"):
			continue
		var bytes := zr.read_file(str(e[0]))
		read_total += bytes.size()
		if bytes.size() > MAX_ENTRY_BYTES or read_total > MAX_ARCHIVE_BYTES:
			ctx.error(T("%s: size limit exceeded, import cancelled") % path.get_file())
			break
		var parts := rel.split("/", false)
		var ftags: Array = base_tags.duplicate()
		for i in parts.size() - 1:
			_add_tag(ftags, parts[i])
		var sub := rel.get_base_dir()
		if not own_col:
			sub = Store.safe_filename(pack_name).path_join(sub)
		if nested:
			var tmp_dir := ctx.tmp.path_join(Store.new_id())
			var tmp := tmp_dir.path_join(Store.safe_filename(fname))
			if Store.write_bytes(tmp, bytes):
				import_path(ctx, tmp, ftags, sub, depth + 1, col if LibArchive.EXTS.has(ext) or ext == "dungeondraft_pack" else target)
			Store.remove_recursive(tmp_dir)
			continue
		var over: Dictionary = {}
		var spec: Variant = per_item.get(rel, per_item.get(strip + rel, null))
		if spec is Dictionary:
			over = (spec as Dictionary).duplicate(true)
			if over.has("meta"):
				over["meta"] = external_meta(over["meta"])     # no wall_end / bundle / … from a manifest
		for k: String in told:                   # the user's / source's rules win over the manifest and the guesses
			over[k] = told[k]
		over["source"] = source
		ingest(ctx, {"bytes": bytes}, fname, sub, ftags, target, over, false)
	zr.close(true)

# ================================================================ Dungeondraft pack (Godot 3 PCK v1)

## Read the file index of a GDPC v1 pack. -> {ok, error, files: [{path, offset, size, md5}]}
static func read_pack_index(path: String) -> Dictionary:
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return {"ok": false, "error": T("the file cannot be opened"), "files": []}
	fa.big_endian = false
	var flen := fa.get_length()
	if flen < 88:
		return {"ok": false, "error": T("not a valid pack file"), "files": []}
	var start := 0
	if fa.get_32() != PCK_MAGIC:
		# embedded variant: [... pck ...][i64 pck size][magic]
		fa.seek(flen - 4)
		if fa.get_32() != PCK_MAGIC:
			return {"ok": false, "error": T("not a valid pack file (GDPC signature missing)"), "files": []}
		fa.seek(flen - 12)
		var ds := fa.get_64()
		start = flen - 12 - ds
		if start < 0 or start + 88 > flen:
			return {"ok": false, "error": T("damaged pack file"), "files": []}
		fa.seek(start)
		if fa.get_32() != PCK_MAGIC:
			return {"ok": false, "error": T("damaged pack file"), "files": []}
	var version := fa.get_32()
	if version != 1:
		return {"ok": false, "error": T("unsupported pack format (version %d)") % version, "files": []}
	fa.seek(start + 8 + 12 + 64)
	var count := fa.get_32()
	if count > 400000:
		return {"ok": false, "error": T("damaged pack file (file count)"), "files": []}
	var files: Array = []
	for n in count:
		if fa.get_position() + 4 > flen:
			return {"ok": false, "error": T("damaged pack index"), "files": []}
		var plen := fa.get_32()
		if plen <= 0 or plen > 4096 or fa.get_position() + plen + 32 > flen:
			return {"ok": false, "error": T("damaged pack index"), "files": []}
		var raw := fa.get_buffer(plen)
		var zero := raw.find(0)
		if zero >= 0:
			raw = raw.slice(0, zero)
		var offset := fa.get_64()
		var size := fa.get_64()
		var md5 := fa.get_buffer(16)
		if offset < 0 or size < 0 or offset + size > flen:
			continue
		files.append({"path": raw.get_string_from_utf8(), "offset": offset, "size": size, "md5": md5})
	return {"ok": true, "error": "", "files": files}


static func import_pack(ctx: Ctx, path: String, tags: Array = [], col: String = "") -> void:
	var fname := path.get_file()
	var index := read_pack_index(path)
	if not index["ok"]:
		ctx.error("%s: %s" % [fname, index["error"]])
		return
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		ctx.error(T("%s: the file cannot be opened") % fname)
		return
	var read := func(entry: Dictionary) -> PackedByteArray:
		if int(entry["size"]) > MAX_ENTRY_BYTES:
			return PackedByteArray()
		fa.seek(int(entry["offset"]))
		return fa.get_buffer(int(entry["size"]))
	# ---- pack.json: res://packs/<id>.json
	var pack := {}
	var by_path := {}
	for e: Dictionary in index["files"]:
		var p := str(e["path"])
		by_path[p] = e
		if p.begins_with("res://packs/") and p.ends_with(".json") and p.count("/") == 3:
			var parsed: Variant = parse_json_lenient(read.call(e).get_string_from_utf8())
			if parsed is Dictionary:
				pack = parsed
				if not pack.has("id"):
					pack["id"] = p.get_file().get_basename()
	if pack.is_empty():
		ctx.error(T("%s: pack.json is missing – not a Dungeondraft pack") % fname)
		return
	if pack.get("allow_3rd_party_mapping_software_to_read", true) == false:
		ctx.error(T("“%s” was licensed by its creator for Dungeondraft only and cannot be imported.") % str(pack.get("name", fname)))
		return
	var pack_id := str(pack["id"])
	var prefix := "res://packs/%s/" % pack_id
	# ---- tags
	var file_tags := {}                # pack-relative path -> Array of tags
	var tag_sets := {}
	var tag_entry: Variant = by_path.get(prefix + "data/default.dungeondraft_tags")
	if tag_entry is Dictionary:
		var td: Variant = parse_json_lenient(read.call(tag_entry).get_string_from_utf8())
		if td is Dictionary:
			var tmap: Variant = (td as Dictionary).get("tags", {})
			if tmap is Dictionary:
				for tag in tmap:
					if tmap[tag] is Array:
						for fp in tmap[tag]:
							var key := str(fp).trim_prefix(prefix)
							if not file_tags.has(key):
								file_tags[key] = []
							(file_tags[key] as Array).append(str(tag))
			if (td as Dictionary).get("sets") is Dictionary:
				tag_sets = td["sets"]
	# ---- wall / tileset data
	var extra_meta := {}               # pack-relative texture path -> meta
	for p: String in by_path:
		if not p.begins_with(prefix + "data/"):
			continue
		var is_wall := p.ends_with(".dungeondraft_wall")
		if not is_wall and not p.ends_with(".dungeondraft_tileset"):
			continue
		var d: Variant = parse_json_lenient(read.call(by_path[p]).get_string_from_utf8())
		if d is Dictionary and (d as Dictionary).has("path"):
			var m := {}
			if (d as Dictionary).has("color"):
				m["color"] = "#" + str(d["color"]).trim_prefix("#")
			if not is_wall:
				m["tileset_type"] = str((d as Dictionary).get("type", "normal"))
				if (d as Dictionary).has("name"):
					m["tileset_name"] = str(d["name"])
			extra_meta[str(d["path"]).trim_prefix(prefix)] = m
	# ---- textures
	var textures: Array = []
	var wall_ends := {}
	for e: Dictionary in index["files"]:
		var p := str(e["path"])
		if not p.begins_with(prefix + "textures/"):
			continue
		if not IMAGE_EXTS.has(p.get_extension().to_lower()):
			continue
		var rel := p.substr(prefix.length())
		if safe_rel(rel).is_empty() or rel.split("/").has(".."):
			continue
		if rel.begins_with("textures/walls/") and rel.get_basename().ends_with("_end"):
			wall_ends[rel] = e
			continue
		textures.append([rel, e])
	if textures.is_empty():
		ctx.error(T("%s: contains no textures") % fname)
		return
	var target := col
	var source := {
		"via": "dungeondraft_pack", "origin": fname, "author": str(pack.get("author", "")),
		"version": str(pack.get("version", "")), "pack_id": pack_id,
	}
	if target.is_empty():
		target = str(ctx.lib.call("_reserve_collection", "dd-" + Store.slugify(str(pack.get("name", pack_id)))))
		ctx.add_collection({
			"id": target, "name": str(pack.get("name", pack_id)), "description": str(pack.get("keywords", "")),
			"source": source.duplicate(), "created": Store.now_iso(), "tag_sets": tag_sets,
		})
	ctx.total += textures.size()
	var base_tags: Array = tags.duplicate()
	for t: Array in textures:
		if ctx.cancelled():
			break
		var rel := str(t[0])
		var entry: Dictionary = t[1]
		ctx.step(rel.get_file())
		var bytes: PackedByteArray = read.call(entry)
		if bytes.is_empty():
			ctx.error(T("%s: %s is empty or too large") % [fname, rel.get_file()])
			continue
		var md5: PackedByteArray = entry["md5"]
		if md5.count(0) != 16 and md5 != md5_bytes(bytes):
			ctx.error(T("%s: checksum of %s does not match – skipped") % [fname, rel.get_file()])
			continue
		var parts := rel.split("/", false)          # textures/<folder>/<sub...>/<file>
		var folder := parts[1] if parts.size() > 2 else ""
		var map: Array = DD_FOLDERS.get(folder, ["other", ""])
		var ftags: Array = base_tags.duplicate()
		_add_tag(ftags, str(ctx.names.get(map[1], map[1])))
		for i in range(2, parts.size() - 1):
			_add_tag(ftags, parts[i])
		for tg in file_tags.get(rel, []):
			_add_tag(ftags, str(tg))
		var meta: Dictionary = (extra_meta.get(rel, {}) as Dictionary).duplicate()
		meta["dd_path"] = rel
		if str(map[0]) in ["object", "portal"]:
			meta["ppc"] = Model.ASSET_PPC
		# tiling facts for the map editor (terrain brush, path tool, pattern fill, roofs)
		if str(map[0]) in ["terrain", "pattern", "path", "roof"]:
			var px := image_size_from_header(bytes, rel.get_extension().to_lower())
			meta["ppc"] = DD_PPC
			if px.x > 0 and px.y > 0:
				meta["tile_cells"] = snappedf(px.x / DD_PPC, 0.001)
				if folder == "paths":
					meta["tileable"] = "x"
					meta["path_width_cells"] = snappedf(px.y / DD_PPC, 0.001)
				elif folder == "tilesets":
					meta["dd_tileset"] = parts[2] if parts.size() > 3 else "simple"
				elif folder == "roofs":
					meta["roof_part"] = rel.get_file().get_basename().to_lower()
					if parts.size() > 3:
						meta["roof_set"] = parts[2]
				else:
					meta["tileable"] = "xy"
					meta["seamless"] = true
		if folder == "patterns" and parts.size() > 3 and parts[2] == "colorable":
			meta["colorable"] = true
		for tg in ftags:
			if str(tg).to_lower() == "colorable":
				meta["colorable"] = true
		var sub := "/".join(parts.slice(1, parts.size() - 1))
		if folder == "walls":
			var end_rel := rel.get_basename() + "_end." + rel.get_extension()
			if wall_ends.has(end_rel):
				var end_bytes: PackedByteArray = read.call(wall_ends[end_rel])
				var end_dest := str(ctx.lib.call("_reserve_file", ctx.root.path_join(target).path_join("files").path_join(sub).path_join(end_rel.get_file())))
				if not end_bytes.is_empty() and Store.write_bytes(end_dest, end_bytes):
					meta["wall_end"] = end_dest.substr(ctx.root.path_join(target).length() + 1)
		ingest(ctx, {"bytes": bytes}, rel.get_file(), sub, ftags, target, {"category": map[0], "meta": meta, "source": source}, false)

# ================================================================ Universal VTT

## Dungeondraft colour (AARRGGBB or RRGGBB hex) -> Color.
static func dd_color(s: Variant, default: Color = Color.WHITE) -> Color:
	var t := str(s).strip_edges().trim_prefix("#")
	if t.length() == 8 and t.is_valid_hex_number():
		var c := Color.html(t.substr(2, 6))
		c.a = float(t.substr(0, 2).hex_to_int()) / 255.0
		return c
	if t.length() == 6 and t.is_valid_hex_number():
		return Color.html(t)
	return default


static func _pt(v: Variant, origin: Vector2, ppg: float) -> Array:
	if v is Dictionary:
		return Store.arr((Vector2(Store.f((v as Dictionary).get("x", 0)), Store.f((v as Dictionary).get("y", 0))) - origin) * ppg)
	return [0.0, 0.0]


## Convert parsed UVTT JSON into a Model.map() document. Positions: grid squares -> map px,
## honouring resolution.map_origin. `image_asset` = library id of the extracted map image.
static func uvtt_to_map(data: Dictionary, name: String, image_asset: String = "") -> Dictionary:
	var res: Dictionary = data.get("resolution", {}) if data.get("resolution") is Dictionary else {}
	var ppg := maxf(1.0, Store.f(res.get("pixels_per_grid", 100), 100.0))
	var o: Variant = res.get("map_origin", {})
	var origin := Vector2(Store.f((o as Dictionary).get("x", 0)), Store.f((o as Dictionary).get("y", 0))) if o is Dictionary else Vector2.ZERO
	var ms: Variant = res.get("map_size", {})
	var cells := Vector2(Store.f((ms as Dictionary).get("x", 20), 20.0), Store.f((ms as Dictionary).get("y", 20), 20.0)) if ms is Dictionary else Vector2(20, 20)
	var doc := Model.map(name, roundi(cells.x * ppg), roundi(cells.y * ppg))
	doc["grid"]["px"] = ppg
	if not image_asset.is_empty():
		doc["images"].append(Model.map_image(image_asset))
	for key in ["line_of_sight", "objects_line_of_sight"]:
		var lines: Variant = data.get(key, [])
		if not (lines is Array):
			continue
		for line in lines:
			if not (line is Array) or (line as Array).size() < 2:
				continue
			var w := Model.wall("solid")
			var pts: Array = []
			for p in line:
				var q := _pt(p, origin, ppg)
				if pts.is_empty() or pts[pts.size() - 1] != q:
					pts.append(q)
			if key == "objects_line_of_sight" and pts.size() >= 3:
				if pts[0] == pts[pts.size() - 1]:
					pts.remove_at(pts.size() - 1)
				w["closed"] = pts.size() >= 3
			if pts.size() < 2:
				continue
			w["points"] = pts
			doc["walls"].append(w)
	var portals: Variant = data.get("portals", [])
	if portals is Array:
		for p in portals:
			if not (p is Dictionary):
				continue
			var b: Variant = (p as Dictionary).get("bounds", [])
			if not (b is Array) or (b as Array).size() < 2:
				continue
			var d := Model.wall("door")
			d["points"] = [_pt(b[0], origin, ppg), _pt(b[1], origin, ppg)]
			d["door_state"] = Model.DOOR_CLOSED if (p as Dictionary).get("closed", true) != false else Model.DOOR_OPEN
			doc["walls"].append(d)
	var env: Dictionary = data.get("environment", {}) if data.get("environment") is Dictionary else {}
	var baked: bool = env.get("baked_lighting", false) == true
	var lights: Variant = data.get("lights", [])
	if lights is Array:
		for l in lights:
			if not (l is Dictionary):
				continue
			var ld: Dictionary = l
			var light := Model.light()
			light["pos"] = _pt(ld.get("position", {}), origin, ppg)
			var rng := maxf(0.25, Store.f(ld.get("range", 4), 4.0))
			light["dim"] = snappedf(rng, 0.01)
			light["bright"] = snappedf(rng * 0.5, 0.01)
			var c := dd_color(ld.get("color", "ffffffff"))
			light["color"] = "#" + c.to_html(false)
			light["intensity"] = snappedf(clampf(Store.f(ld.get("intensity", 1), 1.0), 0.0, 8.0), 0.01)
			light["shadows"] = ld.get("shadows", true) != false
			light["enabled"] = not baked          # baked lighting is already painted into the image
			doc["lights"].append(light)
	if env.has("ambient_light"):
		var a := dd_color(env["ambient_light"])
		var v := maxf(a.r, maxf(a.g, a.b))
		if v > 0.001:
			doc["environment"]["ambient"] = "#" + Color(a.r / v, a.g / v, a.b / v).to_html(false)
		doc["environment"]["darkness"] = 0.0 if baked else snappedf(clampf(1.0 - v, 0.0, 1.0), 0.01)
	return doc


static func import_uvtt(ctx: Ctx, path: String, tags: Array = [], col: String = "") -> void:
	var fname := path.get_file()
	ctx.total += 1
	var map_item := Model.library_item("map", pretty_name(fname.get_basename()))
	var file_hash := FileAccess.get_sha256(path)
	var known := str(ctx.lib.call("_claim_hash", file_hash, map_item["id"]))
	if not known.is_empty():
		ctx.duplicates += 1
		ctx.dupe_ids.append(known)
		ctx.step(fname)
		return
	var parsed: Variant = parse_json_lenient(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary) or not (parsed as Dictionary).has("resolution"):
		ctx.lib.call("_release_hash", file_hash)
		ctx.error(T("%s: not a valid Universal VTT file") % fname)
		ctx.step(fname)
		return
	var data: Dictionary = parsed
	var name := pretty_name(fname.get_basename())
	var target := col if not col.is_empty() else "local"
	var source := {"via": "uvtt", "origin": fname}
	for k in ["software", "creator"]:
		if data.has(k):
			source[k] = str(data[k])
	var res: Dictionary = data["resolution"] if data["resolution"] is Dictionary else {}
	var ppg := maxf(1.0, Store.f(res.get("pixels_per_grid", 100), 100.0))
	var image_id := ""
	var img_size := Vector2i.ZERO
	var b64 := str(data.get("image", ""))
	if not b64.is_empty():
		var comma := b64.find(",")
		if b64.begins_with("data:") and comma > 0:
			b64 = b64.substr(comma + 1)
		var bytes := Marshalls.base64_to_raw(b64)
		var ext := sniff_image_ext(bytes)
		if ext.is_empty():
			ctx.error(T("%s: the embedded map image has an unknown format") % fname)
		else:
			var before := ctx.dupe_ids.size()
			# wave 11 (fitlibrary, M12): the UVTT grid is exact — the picture gets its alignment record right away
			# (square cells of pixels_per_grid, the lattice through the picture's corner; source "import")
			var rec := MapFit.make("square", Vector2(ppg, ppg), Vector2.ZERO, true, "import")
			var item := ingest(ctx, {"bytes": bytes}, name + "." + ext, "maps", tags, target,
				{"category": "map_image", "meta": {"grid_px": ppg, "align": rec}, "source": source, "kind": "image"}, false)
			if not item.is_empty():
				image_id = item["id"]
				img_size = Vector2i(int(item["meta"]["w"]), int(item["meta"]["h"]))
			elif ctx.dupe_ids.size() > before:
				image_id = str(ctx.dupe_ids[ctx.dupe_ids.size() - 1])      # reuse the identical image
	data.erase("image")
	var doc := uvtt_to_map(data, name, image_id)
	if img_size.x > 0:
		doc["size"] = [img_size.x, img_size.y]
	map_item["collection"] = target
	var mtags: Array = []
	for t in ctx.opts.get("tags", []):
		_add_tag(mtags, str(t))
	for t in tags:
		_add_tag(mtags, str(t))
	map_item["tags"] = mtags
	source["imported"] = Store.now_iso()
	map_item["source"] = source
	map_item["meta"] = {
		"w": int(doc["size"][0]), "h": int(doc["size"][1]), "grid_px": ppg, "thumb_asset": image_id,
		"walls": (doc["walls"] as Array).size(), "lights": (doc["lights"] as Array).size(), "hash": file_hash,
		"image_assets": Array(ctx.lib.call("map_background_assets", doc)),   # wave 12 (KEY library, N6)
	}
	if not Store.write_json(ctx.root.path_join(target).path_join("docs").path_join(str(map_item["id"]) + ".json"), doc, false, false):
		ctx.lib.call("_release_hash", file_hash)
		ctx.error(T("%s: the map cannot be saved") % fname)
		ctx.step(fname)
		return
	ctx.primary_id = map_item["id"]
	ctx.emit(map_item)
	ctx.step(fname)
