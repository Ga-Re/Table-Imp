extends Node
## Autoload `Library`: index of everything reusable — images (objects, tokens, map images,
## textures), maps, sounds, light presets, composite assets, creatures, handouts.
##
## Storage:  <workspace>/library/collections/<collection_id>/collection.json   {id,name,...,items:[item,...]}
##           <workspace>/library/collections/<collection_id>/files/...          binary payloads
##           <workspace>/library/collections/<collection_id>/docs/<item_id>.json structured payloads
## Items are Model.library_item() dictionaries. Collection "local" holds the user's own items,
## "starter" the starter content, every imported pack gets its own collection.
##
## Items returned by the query functions are the LIVE index entries: treat them as read-only, or
## change them and call `save_item(item)` right away so the indexes and the disk follow.
## See library/README.md for the full API and the embeddable AssetBrowser widget.

## Emitted (batched/deferred) whenever the set of items changed.
signal changed
## Emitted when one item's metadata or doc changed.
signal item_changed(id: String)
## Emitted once the index finished loading after startup / workspace switch.
signal loaded
var _broken := PackedStringArray()        # collections whose collection.json could not be read
## Background import progress (import_paths / starter content).
signal import_progress(done: int, total: int, label: String)
## One background import finished. result: {imported, duplicates, errors, unsupported, item_ids, collections, primary_id}
signal import_finished(result: Dictionary)
## A video is being converted during an import. fraction 0 … 1 while running, 2.0 = finished, -1.0 = failed.
signal video_progress(name: String, fraction: float)

## Textures are downscaled to this size on load (the original stays on disk). See texture_scale().
const MAX_TEXTURE_PX := 8192
const THUMB_BUCKETS: Array[int] = [128, 256, 512]
const STARTER_VERSION := 3

## English display names (translate at the point of display: kind_label() / category_label()).
const KIND_LABELS := {
	"image": "Image", "map": "Map", "sound": "Sound", "light": "Light", "composite": "Asset",
	"creature": "Creature", "handout": "Handout", "video": "Video",
}
const CATEGORY_LABELS := {
	"object": "Object", "token": "Token", "map_image": "Map image", "texture": "Texture",
	"terrain": "Terrain", "path": "Path", "pattern": "Pattern", "roof": "Roof", "portal": "Door / portal",
	"wall": "Wall", "light_texture": "Light texture", "portrait": "Portrait", "effect": "Effect picture", "other": "Other",
	"ambience": "Ambience", "music": "Music", "sfx": "Effect", "map_video": "Video map",
}
## Image categories that are tileable surface art (terrain brush, path tool, pattern fill, roofs).
const TILE_CATEGORIES: Array[String] = ["texture", "terrain", "path", "pattern", "roof"]

const _SAVE_DELAY := 1.2
const _SAVE_SLICED_FROM := 1500          # a collection with this many items is saved in the background (_begin_save)
const _SAVE_SLICE_USEC := 4000           # … taking at most this long per frame
const _ORDER_OPS_MAX := 24               # more single changes than this: sort once instead of inserting them
const _QUERY_CACHE_MAX := 16
const _THUMB_WORKERS := 4
const _THUMB_QUEUE_MAX := 800
const _THUMB_MEM_MAX := 96 * 1024 * 1024
const _THUMB_DISK_MAX := 500 * 1024 * 1024   # thumbnail files: above this the oldest go at the next start …
const _THUMB_DISK_KEEP := 400 * 1024 * 1024  # … down to this
const _THUMB_RETRIES := 3                # a failed thumbnail is tried again (file still being copied, memory pressure …)
const _THUMB_RETRY_MS := 8000
const _AUDIO_CACHE_MAX := 24
const _MAP_THUMB_DELAY := 1.5           # s: debounce of the drawn-map thumbnail after save_doc()
const _MAP_THUMB_SCRIPT := "res://library/lib_map_thumb.gd"

var _loaded := false
var _gen := 0                          # bumped on workspace switch; stale worker results are dropped
var _quitting := false
var _tasks: Array[int] = []
var _root := ""                        # <workspace>/library/collections

var _items: Dictionary = {}            # id -> item (live)
var _cols: Dictionary = {}             # id -> collection meta (without items)
var _by_col: Dictionary = {}           # collection -> {id: true}
var _by_kind: Dictionary = {}          # kind -> {id: true}
var _by_tag: Dictionary = {}           # tag -> {id: true}
var _idx: Dictionary = {}              # id -> [kind, collection, tags] as indexed
var _search: Dictionary = {}           # id -> lowercase haystack
var _sortkey: Dictionary = {}          # id -> "name key\tid"
# big libraries (100,000+ entries): no query sorts or scans more than it has to
var _order_keys := PackedStringArray() # all sort keys, sorted …
var _order_ids := PackedStringArray()  # … and the ids in that order
var _order_ok := false                 # false = rebuilt by the next _ensure_order()
var _order_ops: Array = []             # single changes since then: [sort key, id, added?]
var _facet: Dictionary = {}            # id -> facet (kind, category, map picture?) as indexed, see _facet_of()
var _facet_n: Dictionary = {}          # collection -> {facet -> number of items}
var _query_cache: Dictionary = {}      # filter text -> result of query_ids() / tag_counts(); dropped on any change
var _dirty: Dictionary = {}            # collection -> true
var _save_timer: Timer
var _save_job: Dictionary = {}         # the background save under way: {col, ids, at, chunks}, then {col, seq} while a worker writes
var _save_mutex := Mutex.new()         # held while an index file is written; guards _save_seq, _save_latest
var _save_seq := 0
var _save_latest: Dictionary = {}      # index file path -> number of its newest save (a worker drops an older one)
var _save_failed := false              # told the user already
var _changed_pending := false
## The user's own folders (LibFolders): tree, places of the items, operations with undo.
var folders := LibFolders.new(self)
var organizer := LibOrganizer.new()

var _mutex := Mutex.new()              # guards _hashes, _reserved
var _hashes: Dictionary = {}           # content hash -> item id
var _reserved: Dictionary = {}         # absolute paths / collection ids handed out to workers

var _jobs: Array = []                  # queued background jobs
var _prepared_maps := {}               # neighbouring scene paths -> one-shot parsed JSON (main thread)
var _preparing_map := false
var _mask_ref_cache: Dictionary = {}    # mapgap-fix: map doc path -> {t: mtime, refs: PNG files it names} (_doc_mask_refs)
var _file_re: RegEx
var _job_active := false
var _job_ctx: LibImport.Ctx = null     # of the running job
var _job_started := 0
var _job_last_toast := 0
var _last_result: Dictionary = {}
var _video_last_toast := 0
var _poster_tried: Dictionary = {}     # video item id -> true (lazy poster extraction attempted)

## Pictures by key (_tex_key): "<id>" = the full picture (at most MAX_TEXTURE_PX), "<id>|<side>" = a smaller one asked for
## with max_side. Dropping or changing an item goes through _tex_drop(id), which covers all sizes.
var _tex: Dictionary = {}              # key -> [Texture2D, bytes, tick, has mipmaps]
const TEXTURE_SIDE_STEP := 512         # max_side is rounded up to a multiple of it
const TEXTURE_BUDGET_MB := 384
var _tex_bytes := 0
var _tex_tick := 0
var _tex_wait: Dictionary = {}         # key -> [Callable]
const _TEX_HIGH_WORKERS := 3           # high-priority loads at the same time (each holds one decoded picture)
var _tex_jobs: Dictionary = {}         # key -> the load that is on its way (see request_texture)
var _tex_high: Array = []              # high-priority loads waiting for a worker
var _tex_high_running := 0
var _tex_mutex := Mutex.new()          # job.taken

## Animated pictures (anim/, see request_anim): frames in memory, counted in the same texture budget as _tex.
## Longest side of the frames per picture category (request_anim caps the caller's max_side to it).
const ANIM_SIDE_CAPS := {"token": 384, "effect": 384, "portrait": 512}
const ANIM_SIDE_DEFAULT := 384
const _ANIM_PARTS_MAX := 4                # workers sharing one picture's frames
var _anim: Dictionary = {}             # "id|blend hash|side" -> [AnimFrames, bytes, tick]
var _anim_bytes := 0
var _anim_wait: Dictionary = {}        # key -> [Callable]
var _anim_jobs: Dictionary = {}        # key -> {parts, done, images: Array, plan, id, bh}
var _anim_probed: Dictionary = {}      # id -> true: an older item was sniffed for animation this session
var _anim_building: Dictionary = {}    # id -> [[key, side, blend], …]: its canonical animated WebP is being written;
                                       # request_anim calls that wait for it (one build per item, never two at once)
var _anim_build_failed: Dictionary = {} # id -> "<path>|<mtime>": building the canonical file of THIS original failed
                                       # (not retried this session until the file changes)

var _thumb_mem: Dictionary = {}        # key -> [Texture2D, bytes, tick]
var _thumb_bytes := 0
var _thumb_wait: Dictionary = {}       # key -> [Callable]
var _thumb_jobs: Dictionary = {}       # key -> {key, src, cache, bucket, direct, blend, at}: waiting for a worker
var _thumb_queue: Array = []           # their order: [{at: frame, jobs, next}], see _thumb_take()
var _thumb_running := 0
var _thumb_failed: Dictionary = {}     # key -> [attempts, ticks_msec of the last failure]
var _icon_tiles: Dictionary = {}

var _map_thumb_rev: Dictionary = {}    # map id -> int, newest thumbnail request (older results are dropped)
var _map_thumb_pending: Dictionary = {} # map id -> true, waiting for the debounce timer
var _map_thumb_tried: Dictionary = {}   # map id -> true, lazy render attempted this session
var _map_thumb_timer: Timer

var _audio: Dictionary = {}            # id -> [AudioStream, tick]
var _audio_wait: Dictionary = {}

const _GRID_WORKERS := 1                # grid detections at the same time (each holds one decoded picture)
var _grid_wait: Dictionary = {}         # item id -> [Callable] (queued or running detection)
var _grid_queue: Array[String] = []     # item ids waiting for a worker
var _grid_problem: Dictionary = {}      # mapgap-fix r2: item id -> "no_picture" | "unreadable" (last request, not cached)
var _grid_running := 0
var _trash_on_worker := not App.is_headless()   # the system trash takes some ms per file (tests delete at once)
const _TRASH_AT_ONCE := 8                # up to this many files are trashed directly
var _trash_collect := false              # delete_items() runs: _trash() only notes the paths in _trash_list
var _trash_list := PackedStringArray()
var _trash_tasks: Array[int] = []

# wave 11 (fitlibrary-fix): the M6 questions ("Also update the N maps/scenes …") open ONE AT A TIME — a window has one
# exclusive child (several pictures changed by one import, a chained question). Entries {owner, pic, old, users, done}.
var _align_asks: Array = []
var _align_asking := false

## category -> "english label\ntranslated label": search words, built on the main thread (the
## index loader runs on a worker and must not call the TranslationServer).
static var _cat_words: Dictionary = {}


func _ready() -> void:
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = _SAVE_DELAY
	_save_timer.timeout.connect(_save_pending)
	add_child(_save_timer)
	set_process(false)
	_map_thumb_timer = Timer.new()
	_map_thumb_timer.one_shot = true
	_map_thumb_timer.wait_time = _MAP_THUMB_DELAY
	_map_thumb_timer.timeout.connect(_map_thumb_flush)
	add_child(_map_thumb_timer)
	App.workspace_changed.connect(_reload)
	App.language_changed.connect(_on_language_changed)
	_build_cat_words()
	_reload()
	VideoTools.clean_anim_tmp()       # raw frames a crashed video conversion left behind


func _build_cat_words() -> void:
	var words := {}
	for c: String in CATEGORY_LABELS:
		words[c] = str(CATEGORY_LABELS[c]) + "\n" + category_label(c)
	_cat_words = words


## Search haystacks contain the translated category names.
func _on_language_changed() -> void:
	_build_cat_words()
	for id: String in _items:
		_search[id] = _make_haystack(_items[id])
	_query_cache.clear()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		_quitting = true
		flush()


func _exit_tree() -> void:
	_quitting = true
	flush()
	_join_tasks(true)
	if _job_ctx != null:               # files the stopped import copied last: their deferred hand-over no longer runs
		_take_rest(_job_ctx)
		_drop_empty_collections(_job_ctx.col_ids)
		_job_ctx = null
	flush()


## All worker tasks go through here so they can be joined before the autoload is freed
## (a worker calling back into a freed node would crash on quit).
func _spawn(action: Callable, high_priority: bool = false, description: String = "") -> void:
	_join_tasks(false)
	_tasks.append(WorkerThreadPool.add_task(action, high_priority, description))


func _join_tasks(wait: bool) -> void:
	var keep: Array[int] = []
	for t in _tasks:
		if wait or WorkerThreadPool.is_task_completed(t):
			WorkerThreadPool.wait_for_task_completion(t)
		else:
			keep.append(t)
	_tasks = keep


## Collections whose index could not be read (read-only until restored).
func broken_collections() -> PackedStringArray:
	return _broken


func _col_title(col: String) -> String:
	return I18n.t("My content") if col == "local" else col


## The user decides: restore the last good version, or – without one – go on with an empty index for this collection
## (the damaged file stays as its .corrupt copy).
func _offer_restore(col: String) -> void:
	var path := _index_path(col)
	if not Store.has_backup(path):
		_offer_continue(col, "No earlier version was found.")
		return
	App.notice("broken:library:" + col, func() -> String: return I18n.t("The library “%s” could not be read; it is not saved until you decide.") % _col_title(col), func() -> String: return I18n.t("Restore backup"), func() -> void:
		var err := Store.restore_backup(path)
		if err.is_empty():
			App.clear_notice("broken:library:" + col)
			_reload()
		else:
			_offer_continue(col, err))


## why: an English source text (translated when shown, so the notice follows the app language).
func _offer_continue(col: String, why: String) -> void:
	var kept := Store.corrupt_backup(_index_path(col)).get_file()
	App.notice("broken:library:" + col, func() -> String:
		# no copy when the file cannot even be opened: Store moves it aside before the collection is saved again
		var file := I18n.t("The old file is kept. “Continue without it” starts this collection again empty.") if kept.is_empty() \
			else I18n.t("The damaged file is kept as “%s”. “Continue without it” starts this collection again empty.") % kept
		return "%s: %s %s" % [_col_title(col), I18n.t(why), file], func() -> String: return I18n.t("Continue without it"), func() -> void:
		var i := _broken.find(col)
		if i >= 0:
			_broken.remove_at(i)
		App.clear_notice("broken:library:" + col)
		if not _cols.has(col):
			_cols[col] = {"id": col, "name": tr("My content") if col == "local" else col, "created": Store.now_iso(), "source": {}}
		_mark_dirty(col)
		_emit_changed())


## A collection that cannot be read takes nothing new (it is not saved until the user decides).
func _refuse_broken(col: String) -> bool:
	if not _broken.has(col):
		return false
	App.toast(I18n.t("“%s” is read-only until you decide – see the notice at the top.") % _col_title(col), "warning")
	return true


func is_loaded() -> bool:
	return _loaded


## True while the index is loading or a background import / starter generation is running.
func is_busy() -> bool:
	return not _loaded or _job_active or not _jobs.is_empty()


## Player snapshots wait for the full images, independently of thumbnail jobs.
func loading_textures() -> bool:
	return not _tex_wait.is_empty()


## Coroutine: `await Library.wait_idle()` returns once loading and all queued imports are done.
func wait_idle() -> void:
	while is_busy():
		await get_tree().process_frame

# ---------------------------------------------------------------- loading

func _reload() -> void:
	organizer.reset()
	if _loaded:
		if _job_ctx != null:           # a running import stops at the next file; what it copied so far belongs to the old workspace
			_take_rest(_job_ctx)
		flush()
	_root = App.ws("library", "collections")      # before _gen: the stopped import compares it (_register_late)
	_gen += 1
	_job_ctx = null
	_job_active = false                # the old job no longer reports back (_job_done checks the generation)
	_loaded = false
	_items.clear(); _cols.clear(); _by_col.clear(); _by_kind.clear(); _by_tag.clear()
	_idx.clear(); _search.clear(); _sortkey.clear(); _dirty.clear()
	_order_keys.clear(); _order_ids.clear(); _order_ok = false; _order_ops.clear()
	_facet.clear(); _facet_n.clear(); _query_cache.clear()
	_tex.clear(); _tex_bytes = 0; _tex_wait.clear(); _tex_jobs.clear(); _tex_high.clear()
	_anim.clear(); _anim_bytes = 0; _anim_wait.clear(); _anim_jobs.clear(); _anim_probed.clear(); _anim_building.clear()
	_anim_build_failed.clear()
	_thumb_mem.clear(); _thumb_bytes = 0; _thumb_wait.clear(); _thumb_jobs.clear(); _thumb_queue.clear(); _thumb_failed.clear()
	_audio.clear(); _audio_wait.clear()
	_poster_tried.clear()
	_map_thumb_pending.clear(); _map_thumb_tried.clear()
	_grid_wait.clear(); _grid_queue.clear(); _grid_running = 0
	_jobs.clear()
	MapPrep.forget()
	_mask_ref_cache.clear()
	_mutex.lock()
	_hashes.clear()
	_reserved.clear()
	_mutex.unlock()
	folders.reset(App.ws("library", "folders.json"))
	Store.ensure_dir(_root)
	_spawn(_load_thread.bind(_gen, _root), true, "Library index")


func _load_thread(gen: int, root: String) -> void:
	var cols: Array = []
	var broken := PackedStringArray()
	var all_keys := PackedStringArray()
	var tmpl := Model.library_item("", "")
	for d in Store.list_dirs(root):
		var data: Variant = Store.read_json_guarded(root.path_join(d).path_join("collection.json"))
		if Store.read_failed(root.path_join(d).path_join("collection.json")):
			broken.append(d)            # cut off / damaged: kept read-only until the user restores it
			continue
		if not (data is Dictionary):
			continue
		var meta: Dictionary = data
		var raw: Variant = meta.get("items", [])
		meta.erase("items")
		meta["id"] = d
		var items: Array = []
		var keys: Array = []
		var hays: Array = []
		var facets: Array = []
		var upgraded := false
		if raw is Array:
			for it in raw:
				if not (it is Dictionary) or str((it as Dictionary).get("id", "")).is_empty():
					continue
				Model.fill(it, tmpl)
				it["collection"] = d
				if not (it["tags"] is Array):
					it["tags"] = []
				if not (it["meta"] is Dictionary):
					it["meta"] = {}
				if not (it["source"] is Dictionary):
					it["source"] = {}
				if str(it["kind"]) == "creature" and Store.i((it["meta"] as Dictionary).get("creature_v", 0)) < CREATURE_META_V:
					var cdoc: Variant = Store.read_json(root.path_join(d).path_join("docs").path_join(str(it["id"]) + ".json"))
					if cdoc is Dictionary:
						creature_meta(it["meta"], cdoc)
						upgraded = true
				# wave 12 (KEY library, N6): maps indexed before wave 12 have no meta.image_assets → read the doc once
				# (this worker), stamp the index, written with the next flush. A missing key = not indexed yet.
				if str(it["kind"]) == "map" and not (it["meta"] as Dictionary).has("image_assets"):
					var mpath := root.path_join(d).path_join("docs").path_join(str(it["id"]) + ".json")
					var mdoc: Variant = Store.read_json(mpath) if FileAccess.file_exists(mpath) else null
					if mdoc is Dictionary:
						it["meta"]["image_assets"] = Array(map_background_assets(mdoc))
						upgraded = true
				items.append(it)
				keys.append(_make_sortkey(it))
				hays.append(_make_haystack(it))
				facets.append(_facet_of(it))
		cols.append([meta, items, keys, hays, upgraded, facets])
		all_keys.append_array(PackedStringArray(keys))
	all_keys.sort()
	var own_folders := LibFolders.read_file(root.get_base_dir().path_join("folders.json"))
	call_deferred("_load_done", gen, cols, all_keys, _ids_of_keys(all_keys), broken, own_folders)


static func _ids_of_keys(keys: PackedStringArray) -> PackedStringArray:
	var ids := keys.duplicate()
	for i in ids.size():
		ids[i] = ids[i].get_slice("\t", 1)
	return ids


func _load_done(gen: int, cols: Array, order_keys: PackedStringArray, order_ids: PackedStringArray, broken: PackedStringArray = PackedStringArray(), own_folders: Dictionary = {}) -> void:
	if gen != _gen:
		return
	for id: String in App.notices.keys():
		if str(id).begins_with("broken:library:") and not broken.has(str(id).trim_prefix("broken:library:")):
			App.clear_notice(id)
	_broken = broken
	for col: String in broken:
		_offer_restore(col)
	for c: Array in cols:
		var meta: Dictionary = c[0]
		_cols[meta["id"]] = meta
		var items: Array = c[1]
		for i in items.size():
			_index_add(items[i], c[2][i], c[3][i], c[5][i])
		if c.size() > 4 and c[4] == true:
			_dirty[meta["id"]] = true        # creature meta / map image_assets refreshed: written with the next flush
	if order_keys.size() == _items.size():   # sorted on the worker (an id used twice: sorted here on demand)
		_order_keys = order_keys
		_order_ids = order_ids
		_order_ops.clear()
		_order_ok = true
	if not _dirty.is_empty():
		_save_timer.start()
	if not _cols.has("local") and not broken.has("local"):   # a broken "My content" is not re-created empty
		_cols["local"] = {"id": "local", "name": tr("My content"), "created": Store.now_iso(), "source": {}}
	_loaded = true
	folders.take(own_folders)
	loaded.emit()
	_warm_mask_refs.call_deferred()   # mapgap-fix: worker, see _doc_mask_refs
	_spawn(_prune_thumbs.bind(App.cache_dir("thumbs"), _THUMB_DISK_MAX, _THUMB_DISK_KEEP), false, "Library thumbnail folder")
	_emit_changed()
	var state: Variant = Store.read_json(App.ws("library", "library.json"), {})
	var have_version := Store.i((state as Dictionary).get("starter_version", 0)) if state is Dictionary else 0
	# never while the first-run placeholder workspace is active; _reload() runs again on App.workspace_changed
	if App.configured and have_version < STARTER_VERSION:
		_jobs.append({"kind": "starter", "opts": _starter_opts(have_version)})
	_start_next_job()

## Main-thread snapshot the starter generator (worker) needs: what exists, which version, and the
## names / tags in the language active right now.
func _starter_opts(from_version: int) -> Dictionary:
	var have := {}
	for id: String in _by_col.get(LibStarter.COL, {}):
		have[id] = true
	return {"starter_from": from_version, "starter_have": have, "silent": true}

# ---------------------------------------------------------------- index

static func _make_sortkey(it: Dictionary) -> String:
	var name := str(it.get("name", "")).to_lower().replace("\t", " ")
	# German collation: umlauts sort with their base letter ("Öllampe" next to "Ork", not after "Z")
	name = name.replace("ä", "a").replace("ö", "o").replace("ü", "u").replace("ß", "ss").replace("é", "e").replace("è", "e").replace("á", "a").replace("à", "a")
	# zero-pad digit runs so "Tile 2" sorts before "Tile 10"
	var out := ""
	var run := ""
	for ch in name:
		if ch >= "0" and ch <= "9":
			run += ch
		else:
			if not run.is_empty():
				out += run.lpad(6, "0")
				run = ""
			out += ch
	if not run.is_empty():
		out += run.lpad(6, "0")
	return out + "\t" + str(it.get("id", ""))


static func _make_haystack(it: Dictionary) -> String:
	var s := str(it.get("name", ""))
	var tags: Variant = it.get("tags", [])
	if tags is Array:
		for t in tags:
			s += "\n" + str(t)
	var cat := str(it.get("category", ""))
	if not cat.is_empty():
		s += "\n" + cat + "\n" + str(_cat_words.get(cat, ""))
	if str(it.get("kind", "")) == "creature" and it.get("meta") is Dictionary:
		var m: Dictionary = it["meta"]
		s += "\n" + str(m.get("type", ""))
		for e in (m.get("environments", []) if m.get("environments") is Array else []):
			s += "\n" + str(e)
	return s.to_lower()


func _index_add(it: Dictionary, sortkey: String = "", haystack: String = "", facet: String = "") -> void:
	var id := str(it["id"])
	var kind := str(it["kind"])
	var col := str(it["collection"])
	_items[id] = it
	_by_kind.get_or_add(kind, {})[id] = true
	_by_col.get_or_add(col, {})[id] = true
	var tags: Array = (it["tags"] as Array).duplicate()
	for t in tags:
		_by_tag.get_or_add(str(t), {})[id] = true
	if _idx.has(id):                   # the same id in two collections: the later one counts
		_facet_set(id, str(_idx[id][1]), "")
	_idx[id] = [kind, col, tags]
	var key := sortkey if not sortkey.is_empty() else _make_sortkey(it)
	_order_change(id, str(_sortkey.get(id, "")), key)
	_sortkey[id] = key
	_facet_set(id, col, facet if not facet.is_empty() else _facet_of(it))
	if not _query_cache.is_empty():
		_query_cache.clear()
	_search[id] = haystack if not haystack.is_empty() else _make_haystack(it)
	folders.sync(id)
	var h := str((it["meta"] as Dictionary).get("hash", ""))
	if not h.is_empty():
		_mutex.lock()
		if not _hashes.has(h):
			_hashes[h] = id
		_mutex.unlock()


func _index_remove(id: String) -> void:
	if not _idx.has(id):
		return
	var e: Array = _idx[id]
	_set_erase(_by_kind, str(e[0]), id)
	_set_erase(_by_col, str(e[1]), id)
	for t in e[2]:
		_set_erase(_by_tag, str(t), id)
	var it: Dictionary = _items[id]
	var h := str((it["meta"] as Dictionary).get("hash", ""))
	if not h.is_empty():
		_mutex.lock()
		if _hashes.get(h, "") == id:
			_hashes.erase(h)
		_mutex.unlock()
	_order_change(id, _sortkey[id], "")
	_facet_set(id, str(e[1]), "")
	_query_cache.clear()
	_idx.erase(id)
	_items.erase(id)
	_search.erase(id)
	_sortkey.erase(id)


## What the library's rail filters by, in one key (a category never contains a line break).
static func _facet_of(it: Dictionary) -> String:
	return "%s\n%s\n%d" % [it["kind"], it["category"], 1 if is_map_picture(it) else 0]


## Count an item under its facet ("" = the item is gone).
func _facet_set(id: String, col: String, facet: String) -> void:
	var was := str(_facet.get(id, ""))
	if was == facet:
		return
	var n: Dictionary = _facet_n.get_or_add(col, {})
	if not was.is_empty():
		n[was] = int(n.get(was, 0)) - 1
		if int(n[was]) <= 0:
			n.erase(was)
	if facet.is_empty():
		_facet.erase(id)
	else:
		n[facet] = int(n.get(facet, 0)) + 1
		_facet[id] = facet


## An item's sort key changed ("" = none): noted, and worked in by the next _ensure_order().
func _order_change(id: String, old_key: String, new_key: String) -> void:
	if not _order_ok or old_key == new_key:
		return
	if not old_key.is_empty():
		_order_ops.append([old_key, id, false])
	if not new_key.is_empty():
		_order_ops.append([new_key, id, true])
	if _order_ops.size() > _ORDER_OPS_MAX:
		_order_ok = false
		_order_ops.clear()


## Make _order_ids hold all ids by name.
func _ensure_order() -> void:
	if not _order_ok:
		_order_keys = PackedStringArray(_sortkey.values())
		_order_keys.sort()
		_order_ids = _ids_of_keys(_order_keys)
		_order_ops.clear()
		_order_ok = true
		return
	for op: Array in _order_ops:
		var at := _order_keys.bsearch(op[0])
		if op[2]:
			_order_keys.insert(at, op[0])
			_order_ids.insert(at, op[1])
		elif at < _order_keys.size() and _order_keys[at] == op[0]:
			_order_keys.remove_at(at)
			_order_ids.remove_at(at)
	_order_ops.clear()


func _set_erase(index: Dictionary, key: String, id: String) -> void:
	if index.has(key):
		var d: Dictionary = index[key]
		d.erase(id)
		if d.is_empty() and index != _by_col:
			index.erase(key)


func _emit_changed() -> void:
	if _changed_pending:
		return
	_changed_pending = true
	_flush_changed.call_deferred()


func _flush_changed() -> void:
	_changed_pending = false
	changed.emit()


func _mark_dirty(col: String) -> void:
	_dirty[col] = true
	_query_cache.clear()               # every change of an item comes through here
	_save_later()


func _save_later() -> void:
	if _save_timer != null and _save_timer.is_inside_tree() and _save_timer.is_stopped():
		_save_timer.start()


## Write all pending collection indexes NOW, on this thread (quitting, switching the workspace). Normally changes are
## saved on their own a moment later, big collections in the background (_save_pending).
func flush() -> void:
	if not _save_job.is_empty():       # not finished: written here instead, with everything that changed since
		_dirty[_save_job["col"]] = true
		_save_job = {}
		set_process(false)
	var cols := _dirty.keys()
	_dirty.clear()
	for col: String in cols:
		_save_now(col)
	folders.flush()
	organizer.flush()


func _index_path(col: String) -> String:
	return _root.path_join(col).path_join("collection.json")


func _save_now(col: String) -> void:
	_dirty.erase(col)
	if not _cols.has(col) or _broken.has(col):
		return
	var data: Dictionary = (_cols[col] as Dictionary).duplicate()
	var arr: Array = []
	for id in _by_col.get(col, {}):
		arr.append(_items[id])
	data["items"] = arr
	_claim_save(_index_path(col))
	Store.write_json_guarded(_index_path(col), data, arr.size() <= 400)


## From here on only this save may write the file: waits for a running write and makes workers drop older ones.
func _claim_save(path: String) -> int:
	_save_mutex.lock()
	_save_seq += 1
	var seq := _save_seq
	_save_latest[path] = seq
	_save_mutex.unlock()
	return seq


## The debounce timer: small collections are written right away, one big one at a time in the background.
func _save_pending() -> void:
	folders.save_pending()
	for col: String in _dirty.keys():
		if _broken.has(col):
			_dirty.erase(col)           # read-only until the user restores it
			continue
		if (_by_col.get(col, {}) as Dictionary).size() < _SAVE_SLICED_FROM:
			_save_now(col)
		elif _save_job.is_empty():
			_begin_save(col)


## Save a big collection without a stall: the items become JSON a few per frame (_process; the dictionaries are live, so
## no worker may read them), a worker then writes the file. An item changed meanwhile marks the collection dirty again
## and it is saved once more afterwards.
func _begin_save(col: String) -> void:
	_dirty.erase(col)
	_save_job = {"col": col, "ids": (_by_col.get(col, {}) as Dictionary).keys(), "at": 0, "chunks": []}
	set_process(true)


func _process(_delta: float) -> void:
	if not _save_job.has("ids"):
		set_process(false)
		return
	var until := Time.get_ticks_usec() + _SAVE_SLICE_USEC
	var col := str(_save_job["col"])
	var ids: Array = _save_job["ids"]
	var chunks: Array = _save_job["chunks"]
	var at := int(_save_job["at"])
	while at < ids.size() and Time.get_ticks_usec() < until:
		var parts := PackedStringArray()
		for id: String in ids.slice(at, at + 64):
			if _items.has(id):
				parts.append(JSON.stringify(_items[id], "", false))
		at += 64
		if not parts.is_empty():
			chunks.append((("," if not chunks.is_empty() else "") + ",".join(parts)).to_utf8_buffer())
	_save_job["at"] = at
	if at < ids.size():
		return
	set_process(false)
	# the same text as Store.write_json(…, false): the collection's own keys, "items" last
	var head: Dictionary = (_cols[col] as Dictionary).duplicate()
	head.erase("items")
	var text := JSON.stringify(head, "", false)
	chunks.push_front((text.left(-1) + ("," if not head.is_empty() else "") + "\"items\":[").to_utf8_buffer())
	chunks.append("]}".to_utf8_buffer())
	var path := _index_path(col)
	var seq := _claim_save(path)
	_save_job = {"col": col, "seq": seq}
	_spawn(_save_thread.bind(path, chunks, seq), true, "Library save")


func _save_thread(path: String, chunks: Array, seq: int) -> void:
	var bytes := PackedByteArray()
	for c: PackedByteArray in chunks:
		bytes.append_array(c)
	var ok := true
	_save_mutex.lock()
	if int(_save_latest.get(path, 0)) == seq:
		ok = Store.write_guarded(path, bytes)
	_save_mutex.unlock()
	call_deferred("_save_done", seq, ok)


func _save_done(seq: int, ok: bool) -> void:
	if int(_save_job.get("seq", 0)) != seq:
		return                          # flush() or a deleted collection took over
	var col := str(_save_job["col"])
	_save_job = {}
	if not ok:
		_dirty[col] = true             # again with the next change, or on quit
		if not _save_failed:
			App.toast(tr("The library could not be saved – is the disk full? It is tried again with the next change."), "error")
		_save_failed = true
		return
	_save_failed = false
	if not _dirty.is_empty() and _save_timer.is_stopped():
		_save_timer.start()


## The collection is about to go: nothing may write its index any more.
func _forget_save(col: String) -> void:
	_dirty.erase(col)
	if str(_save_job.get("col", "")) == col:
		_save_job = {}
	_claim_save(_index_path(col))

# ---------------------------------------------------------------- query

func all_items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in _items:
		out.append(_items[id])
	return out


## Number of items (cheap).
func item_count() -> int:
	return _items.size()


## {} if unknown.
func get_item(id: String) -> Dictionary:
	if id.begins_with(ArtPacks.PREFIX):
		return ArtPacks.item(id)          # a picture of the chosen style (art/), not in any collection
	return _items.get(id, {})


func has_item(id: String) -> bool:
	return _items.has(id) or id.begins_with(ArtPacks.PREFIX) and not ArtPacks.item(id).is_empty()


## The picture styles changed: their pictures are read again.
func forget_art() -> void:
	for k: String in _tex.keys():
		if k.begins_with(ArtPacks.PREFIX):
			_tex_drop_key(k)


static func _as_list(v: Variant) -> Array:
	if v == null:
		return []
	if v is Array:
		return v
	if v is PackedStringArray:
		return Array(v)
	var s := str(v)
	return [] if s.is_empty() else [s]


## filter keys (all optional): kind (String or Array), category (String or Array), tags (Array, all must match),
## text (case-insensitive substring over name+tags; several words must all match), collection (String),
## favorite (bool), limit (int), sort ("name" default | "newest" | "updated" | "kind"), untagged (bool),
## any (Array of sub-filters: an item matches if it passes at least one of them plus all other keys),
## map_picture (bool, wave 12: only map pictures + video maps — is_map_picture(); false = everything else),
## has (Array: parts a composite or map must contain: "light", "sound", "particles" … / "walls", "lights", "tokens" …),
## ids / not_ids (Array: only / without these items),
## folder (own folder: id or Array of ids, with sub-folders; LibFolders.NONE = in no folder; "" = ignored), folder_only (bool:
## without the sub-folders)
func query(filter: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in query_ids(filter):
		out.append(_items[id])
	return out


## Same as query() but returns only the ids (sorted) — cheapest way to fill big lists.
func query_ids(filter: Dictionary = {}) -> PackedStringArray:
	if str(filter.get("sort", "")) == "name":      # the default: one cache entry for both spellings
		filter = filter.duplicate()
		filter.erase("sort")
	var cache_key := var_to_str(filter)
	if not _query_cache.has(cache_key):
		_cache_result(cache_key, _query_ids(filter))
	return (_query_cache[cache_key] as PackedStringArray).duplicate()   # (shares its memory until one is changed)


func _cache_result(key: String, value: Variant) -> void:
	if _query_cache.size() >= _QUERY_CACHE_MAX:
		_query_cache.erase(_query_cache.keys()[0])
	_query_cache[key] = value


func _query_ids(filter: Dictionary) -> PackedStringArray:
	var sort := str(filter.get("sort", "name"))
	var keys := PackedStringArray()
	var any: Variant = filter.get("any")
	if any is Array and not (any as Array).is_empty():
		# union of several sub-filters, each combined with the remaining keys
		var base := filter.duplicate()
		base.erase("any")
		var seen := {}
		for sub in any:
			if not (sub is Dictionary):
				continue
			var f := base.duplicate()
			f.merge(sub, true)
			for key in _query_keys(f, sort):
				seen[key] = true
		for key: String in seen:
			keys.append(key)
	elif sort == "name" and Store.i(filter.get("limit", 0)) <= 0 and _is_broad(filter):
		return _query_in_order(filter)
	else:
		keys = _query_keys(filter, sort)
	keys.sort()
	if sort == "newest" or sort == "updated":
		keys.reverse()
	var limit := Store.i(filter.get("limit", 0))
	if limit > 0 and keys.size() > limit:
		keys.resize(limit)
	for i in keys.size():
		keys[i] = keys[i].get_slice("\t", 1)
	return keys


## True when no index narrows the filter down much: walking the sorted order beats sorting the result.
func _is_broad(filter: Dictionary) -> bool:
	var least := _items.size()
	for t in _as_list(filter.get("tags")):
		least = mini(least, (_by_tag.get(str(t), {}) as Dictionary).size())
	var kinds := _as_list(filter.get("kind"))
	if kinds.size() == 1:
		least = mini(least, (_by_kind.get(kinds[0], {}) as Dictionary).size())
	var col := str(filter.get("collection", ""))
	if not col.is_empty():
		least = mini(least, (_by_col.get(col, {}) as Dictionary).size())
	if not str(filter.get("folder", "")).is_empty():
		least = mini(least, folders.size_of(folders.wanted(filter)))
	return least * 8 > _items.size()


## Facets that pass the filter's kind / category / map_picture: {facet: true}.
func _facets_for(filter: Dictionary) -> Dictionary:
	var kinds := _as_list(filter.get("kind"))
	var cats := _as_list(filter.get("category"))
	var mp: Variant = filter.get("map_picture")
	var out := {}
	for col: String in _facet_n:
		for f: String in _facet_n[col]:
			var p := f.split("\n")
			if (kinds.is_empty() or kinds.has(p[0])) and (cats.is_empty() or cats.has(p[1])) and (mp == null or (p[2] == "1") == bool(mp)):
				out[f] = true
	return out


## Keys the facet counts answer on their own (with "collection" and "sort").
static func _only_facets(filter: Dictionary) -> bool:
	for k: String in filter:
		if not k in ["kind", "category", "map_picture", "collection", "sort"]:
			return false
	return true


## query_ids() by name for filters that keep a good part of the library.
func _query_in_order(filter: Dictionary) -> PackedStringArray:
	_ensure_order()
	var col := str(filter.get("collection", ""))
	var facets := _facets_for(filter)
	if facets.is_empty():
		return PackedStringArray()
	var simple := _only_facets(filter)
	if simple and (col.is_empty() or (_by_col.get(col, {}) as Dictionary).size() == _items.size()):
		var all := true
		for c: String in _facet_n:
			all = all and facets.has_all((_facet_n[c] as Dictionary).keys())
		if all:
			return _order_ids.duplicate()
	var in_col: Dictionary = _by_col.get(col, {}) if not col.is_empty() else {}
	var tags := _as_list(filter.get("tags"))
	var words := str(filter.get("text", "")).to_lower().split(" ", false)
	var fav: Variant = filter.get("favorite")
	var untagged: bool = filter.get("untagged", false) == true
	var mf := _parts_of(filter)
	var out := PackedStringArray()
	if not words.is_empty():           # typing in the search box: the text decides, the rest is checked for its hits
		var first := words[0]
		for id in _order_ids:
			if (_search[id] as String).contains(first) and facets.has(_facet[id]) and (col.is_empty() or in_col.has(id)) \
					and _match(_items[id], [], [], tags, "", words, fav, untagged, mf):
				out.append(id)
		return out
	for id in _order_ids:
		if not facets.has(_facet[id]) or (not col.is_empty() and not in_col.has(id)):
			continue
		if simple or _match(_items[id], [], [], tags, "", words, fav, untagged, mf):
			out.append(id)
	return out


## Number of items that pass `filter` (same keys as query()). Kind / category / collection filters are only added up.
func count(filter: Dictionary = {}) -> int:
	if not _only_facets(filter):
		return query_ids(filter).size()
	var col := str(filter.get("collection", ""))
	var facets := _facets_for(filter)
	var n := 0
	for c: String in _facet_n:
		if col.is_empty() or c == col:
			for f: String in _facet_n[c]:
				if facets.has(f):
					n += int(_facet_n[c][f])
	return n


## Unsorted "sort key \t id" entries of all items matching a plain (no "any") filter.
func _query_keys(filter: Dictionary, sort: String) -> PackedStringArray:
	var kinds := _as_list(filter.get("kind"))
	var cats := _as_list(filter.get("category"))
	var tags := _as_list(filter.get("tags"))
	var col := str(filter.get("collection", ""))
	var words := str(filter.get("text", "")).to_lower().split(" ", false)
	var fav: Variant = filter.get("favorite")
	var untagged: bool = filter.get("untagged", false) == true
	var mf := _parts_of(filter)
	var mp: Variant = filter.get("map_picture")
	# smallest candidate set first
	var cand: Dictionary = _items
	if not tags.is_empty():
		for t in tags:
			var tagset: Dictionary = _by_tag.get(str(t), {})
			if tagset.size() <= cand.size():
				cand = tagset
	if kinds.size() == 1 and (_by_kind.get(kinds[0], {}) as Dictionary).size() < cand.size():
		cand = _by_kind.get(kinds[0], {})
	if not col.is_empty() and (_by_col.get(col, {}) as Dictionary).size() < cand.size():
		cand = _by_col.get(col, {})
	if mf.has("folder") and folders.size_of(mf["folder"]) < cand.size():
		cand = folders.set_of(mf["folder"])
	var keys := PackedStringArray()
	for id: String in cand:
		var it: Dictionary = _items[id]
		if not _match(it, kinds, cats, tags, col, words, fav, untagged, mf, mp):
			continue
		match sort:
			"cr": keys.append("%09.3f " % (Store.f((it["meta"] as Dictionary).get("cr_value", -1.0), -1.0) + 1.0) + str(_sortkey[id]))
			"xp": keys.append("%010d " % Store.i((it["meta"] as Dictionary).get("xp", 0)) + str(_sortkey[id]))
			"newest": keys.append(str(it["created"]) + "\t" + id)
			"updated": keys.append(str(it["updated"]) + "\t" + id)
			"kind": keys.append(str(it["kind"]) + " " + str(it["category"]) + " " + str(_sortkey[id]))
			_: keys.append(_sortkey[id])
	return keys


func _match(it: Dictionary, kinds: Array, cats: Array, tags: Array, col: String, words: PackedStringArray, fav: Variant, untagged: bool, mf: Dictionary = {}, mp: Variant = null) -> bool:
	if not kinds.is_empty() and not kinds.has(it["kind"]):
		return false
	if mp != null and is_map_picture(it) != bool(mp):
		return false
	if not cats.is_empty() and not cats.has(it["category"]):
		return false
	if not col.is_empty() and it["collection"] != col:
		return false
	if fav != null and bool(it["favorite"]) != bool(fav):
		return false
	var itags: Array = it["tags"]
	if untagged and not itags.is_empty():
		return false
	for t in tags:
		if not itags.has(t):
			return false
	if not words.is_empty():
		var hay: String = _search[it["id"]]
		for w in words:
			if not hay.contains(w):
				return false
	if not mf.is_empty():
		if mf.has("folder") and not (mf["folder"] as Dictionary).has(folders.folder_of(it["id"])):
			return false
		if mf.has("ids") and not (mf["ids"] as Dictionary).has(it["id"]) or mf.has("not_ids") and (mf["not_ids"] as Dictionary).has(it["id"]):
			return false
		if mf.has("has") and not _has_parts(it["meta"], mf["has"]):
			return false
		if mf.has("creature") and not _match_meta(it["meta"], mf):
			return false
	return true


## Parts of a composite (meta.components) or of a map (meta.walls, meta.lights …).
static func _has_parts(meta: Dictionary, parts: Array) -> bool:
	var comps: Variant = meta.get("components")
	var from: Dictionary = comps if comps is Dictionary else meta
	for p: Variant in parts:
		if Store.i(from.get(str(p), 0)) <= 0:
			return false
	return true


## Bestiary filter keys (creature items; other kinds never match when one is given). Parsed once per
## query: {cr: [String], cr_min, cr_max, types: [String], sizes: [String], envs: [String], xp_min,
## xp_max, has_token, legendary}.
static func _meta_filter(filter: Dictionary) -> Dictionary:
	var mf := {}
	if filter.has("cr"):
		var crs: Array = []
		for c in _as_list(filter["cr"]):
			var v := cr_value(c)
			if v >= 0.0:
				crs.append(v)
		mf["cr"] = crs
	if filter.has("cr_min"):
		mf["cr_min"] = cr_value(filter["cr_min"])
	if filter.has("cr_max"):
		mf["cr_max"] = cr_value(filter["cr_max"])
	for pair in [["creature_type", "types"], ["size", "sizes"], ["environment", "envs"]]:
		if filter.has(pair[0]):
			var vals: Array = []
			for v in _as_list(filter[pair[0]]):
				var t := str(v).strip_edges().to_lower()
				if not t.is_empty():
					vals.append(t)
			if not vals.is_empty():
				mf[pair[1]] = vals
	if filter.has("xp_min"):
		mf["xp_min"] = Store.i(filter["xp_min"])
	if filter.has("xp_max"):
		mf["xp_max"] = Store.i(filter["xp_max"])
	if filter.has("has_token"):
		mf["has_token"] = filter["has_token"] == true
	if filter.has("legendary"):
		mf["legendary"] = filter["legendary"] == true
	if not mf.is_empty():
		mf["creature"] = true
	for key: String in ["ids", "not_ids"]:
		if filter.has(key):
			var set := {}
			for id: Variant in _as_list(filter[key]):
				set[str(id)] = true
			mf[key] = set
	if not _as_list(filter.get("has")).is_empty():
		mf["has"] = _as_list(filter["has"])
	return mf


## _meta_filter() and the own folders.
func _parts_of(filter: Dictionary) -> Dictionary:
	var mf := _meta_filter(filter)
	if not str(filter.get("folder", "")).is_empty():
		mf["folder"] = folders.wanted(filter)
	return mf


static func _match_meta(meta: Dictionary, mf: Dictionary) -> bool:
	if Store.i(meta.get("creature_v", 0)) <= 0:
		return false
	var crv := Store.f(meta.get("cr_value", -1.0), -1.0)
	if mf.has("cr"):
		var hit := false
		for v: float in mf["cr"]:
			if is_equal_approx(v, crv):
				hit = true
				break
		if not hit:
			return false
	if mf.has("cr_min") and (crv < 0.0 or crv < float(mf["cr_min"]) - 0.0001):
		return false
	if mf.has("cr_max") and float(mf["cr_max"]) >= 0.0 and (crv < 0.0 or crv > float(mf["cr_max"]) + 0.0001):
		return false
	if mf.has("types"):
		var t := str(meta.get("type", "")).to_lower()
		var ok := false
		for want: String in mf["types"]:
			if t == want or t.begins_with(want + " ") or t.begins_with(want + "(") or t.contains("(" + want) or t.contains(" " + want):
				ok = true
				break
		if not ok:
			return false
	if mf.has("sizes") and not (mf["sizes"] as Array).has(str(meta.get("size", "")).to_lower()):
		return false
	if mf.has("envs"):
		var envs: Array = meta.get("environments", []) if meta.get("environments") is Array else []
		var ok2 := false
		for e: String in mf["envs"]:
			if envs.has(e):
				ok2 = true
				break
		if not ok2:
			return false
	var xp := Store.i(meta.get("xp", 0))
	if mf.has("xp_min") and xp < int(mf["xp_min"]):
		return false
	if mf.has("xp_max") and xp > int(mf["xp_max"]):
		return false
	if mf.has("has_token") and (not str(meta.get("token_asset", "")).is_empty()) != bool(mf["has_token"]):
		return false
	if mf.has("legendary") and (meta.get("legendary", false) == true) != bool(mf["legendary"]):
		return false
	return true


## True if the item with this id currently passes `filter` (same keys as query(), sort/limit ignored).
func matches(id: String, filter: Dictionary) -> bool:
	if not _items.has(id):
		return false
	var any: Variant = filter.get("any")
	if any is Array and not (any as Array).is_empty():
		var base := filter.duplicate()
		base.erase("any")
		for sub in any:
			if sub is Dictionary:
				var f := base.duplicate()
				f.merge(sub, true)
				if matches(id, f):
					return true
		return false
	return _match(_items[id], _as_list(filter.get("kind")), _as_list(filter.get("category")), _as_list(filter.get("tags")),
		str(filter.get("collection", "")), str(filter.get("text", "")).to_lower().split(" ", false), filter.get("favorite"),
		filter.get("untagged", false) == true, _parts_of(filter), filter.get("map_picture"))


## [{id, name, count, source, description, created, builtin}] — "local" first, then by name.
func collections() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in _cols:
		var c: Dictionary = (_cols[id] as Dictionary).duplicate()
		c["count"] = (_by_col.get(id, {}) as Dictionary).size()
		c["builtin"] = id == "local" or id == "starter"
		if not c.has("source"):
			c["source"] = {}
		if not c.has("name"):
			c["name"] = id
		out.append(c)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if (a["id"] == "local") != (b["id"] == "local"):
			return a["id"] == "local"
		return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


## Sorted list of all tags in use (optionally only for one kind).
func all_tags(kind: String = "") -> PackedStringArray:
	var out := PackedStringArray()
	if kind.is_empty():
		for t: String in _by_tag:
			out.append(t)
	else:
		var seen := {}
		for id in _by_kind.get(kind, {}):
			for t in _items[id]["tags"]:
				seen[t] = true
		for t: String in seen:
			out.append(t)
	var arr := Array(out)
	arr.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	return PackedStringArray(arr)


## tag -> number of items carrying it, within `filter` (same keys as query(); {} = whole library).
func tag_counts(filter: Dictionary = {}) -> Dictionary:
	var out := {}
	if filter.is_empty():
		for t: String in _by_tag:
			out[t] = (_by_tag[t] as Dictionary).size()
		return out
	var f := filter.duplicate()
	f.erase("limit")
	var cache_key := "tags " + var_to_str(f)
	if _query_cache.has(cache_key):
		return (_query_cache[cache_key] as Dictionary).duplicate()
	for id in query_ids(f):
		for t in _items[id]["tags"]:
			out[t] = int(out.get(t, 0)) + 1
	_cache_result(cache_key, out)
	return out.duplicate()


## kind -> number of items.
func kind_counts() -> Dictionary:
	var out := {}
	for k: String in _by_kind:
		out[k] = (_by_kind[k] as Dictionary).size()
	return out

# ---------------------------------------------------------------- mutate

## Create a doc-kind item (map / composite / creature / light) or an empty item.
## opts: category, tags, collection, doc (Dictionary to store as the item's doc), meta, source, id, folder (own folder)
func create_item(kind: String, name: String, opts: Dictionary = {}) -> Dictionary:
	var it := Model.library_item(kind, name)
	if opts.has("id") and not _items.has(str(opts["id"])) and not str(opts["id"]).is_empty():
		it["id"] = str(opts["id"])
	it["category"] = str(opts.get("category", ""))
	var tags: Array = []
	for t in _as_list(opts.get("tags")):
		var nt := LibImport.norm_tag(str(t))
		if not nt.is_empty() and not tags.has(nt):
			tags.append(nt)
	it["tags"] = tags
	var col := str(opts.get("collection", "local"))
	if not _cols.has(col) and not _broken.has(col):
		col = "local"
	if _refuse_broken(col):
		return {}
	it["collection"] = col
	it["meta"] = (opts.get("meta", {}) as Dictionary).duplicate(true)
	it["source"] = (opts.get("source", {}) as Dictionary).duplicate(true)
	var doc: Variant = opts.get("doc")
	if not (doc is Dictionary):
		doc = _default_doc(kind, name)
	if doc is Dictionary and not (doc as Dictionary).is_empty():
		_meta_from_doc(it, doc)
		Store.write_json(_doc_path(it), doc, kind != "map")
	_index_add(it)
	folders.place_new(str(it["id"]), str(opts.get("folder", "")))
	_mark_dirty(col)
	_emit_changed()
	return it


func _default_doc(kind: String, name: String) -> Dictionary:
	match kind:
		"map": return Model.map(name)
		"composite": return Model.composite(name)
		"creature": return Model.creature(name)
		"light":
			var l := Model.light()
			l["name"] = name
			return l
	return {}


## Persist metadata changes of an item (name, tags, category, favorite, meta ...).
func save_item(item: Dictionary) -> void:
	var id := str(item.get("id", ""))
	if not _items.has(id):
		return
	var live: Dictionary = _items[id]
	if not is_same(live, item):
		live.merge(item, true)
	var e: Array = _idx[id]
	live["collection"] = e[1]          # items cannot change collection through save_item
	var tags: Array = []
	for t in live["tags"] if live["tags"] is Array else []:
		var nt := LibImport.norm_tag(str(t))
		if not nt.is_empty() and not tags.has(nt):
			tags.append(nt)
	live["tags"] = tags
	live["updated"] = Store.now_iso()
	MapPrep.forget(id)
	_set_erase(_by_kind, str(e[0]), id)
	for t in e[2]:
		_set_erase(_by_tag, str(t), id)
	_by_kind.get_or_add(str(live["kind"]), {})[id] = true
	for t in tags:
		_by_tag.get_or_add(str(t), {})[id] = true
	_idx[id] = [str(live["kind"]), e[1], tags.duplicate()]
	var key := _make_sortkey(live)
	_order_change(id, _sortkey[id], key)
	_sortkey[id] = key
	_facet_set(id, str(e[1]), _facet_of(live))
	_search[id] = _make_haystack(live)
	folders.sync(id)
	_mark_dirty(str(e[1]))
	item_changed.emit(id)


func set_favorite(id: String, on: bool) -> void:
	var it := get_item(id)
	if not it.is_empty() and bool(it["favorite"]) != on:
		it["favorite"] = on
		save_item(it)


## Add tags to many items at once.
func add_tags(ids: Array, tags: Array) -> void:
	for id in ids:
		var it := get_item(str(id))
		if it.is_empty():
			continue
		var cur: Array = it["tags"]
		var touched := false
		for t in tags:
			var nt := LibImport.norm_tag(str(t))
			if not nt.is_empty() and not cur.has(nt):
				cur.append(nt)
				touched = true
		if touched:
			save_item(it)


func remove_tags(ids: Array, tags: Array) -> void:
	for id in ids:
		var it := get_item(str(id))
		if it.is_empty():
			continue
		var cur: Array = it["tags"]
		var touched := false
		for t in tags:
			if cur.has(t):
				cur.erase(t)
				touched = true
		if touched:
			save_item(it)


func delete_item(id: String) -> void:
	delete_items([id])


## Many files go to the trash on a worker (joined on quit); the entries are gone at once.
func delete_items(ids: Array) -> void:
	var any := false
	_trash_collect = true
	var map_docs: Array = []    # mapgap-fix: [{col, id, refs}] – sidecars of all deleted maps are checked in ONE pass
	for raw in ids:
		var id := str(raw)
		var it := get_item(id)
		if it.is_empty():
			continue
		any = true
		var col := str(it["collection"])
		_index_remove(id)
		var meta: Dictionary = it["meta"]
		var file := str(it["file"])
		if not file.is_empty() and not (meta.get("shared_file", false) == true and _file_in_use(col, file)):
			var bundle := _payload_rel(str(meta.get("bundle", "")))
			if not bundle.is_empty() and file.begins_with(bundle + "/"):
				_trash(_root.path_join(col).path_join(bundle))      # video: playable file + audio track + poster
			elif not _payload_rel(file).is_empty():
				_trash(_root.path_join(col).path_join(_payload_rel(file)))
			var wall_end := _payload_rel(str(meta.get("wall_end", "")))
			if not wall_end.is_empty():
				_trash(_root.path_join(col).path_join(wall_end))
			var anim_file := _anim_rel(it)          # the canonical animated WebP next to the original
			if not anim_file.is_empty() and anim_file != file:
				_trash(_root.path_join(col).path_join(anim_file))
		var doc := _root.path_join(col).path_join("docs").path_join(id + ".json")
		if FileAccess.file_exists(doc):
			if MapPrep.has_files(it):
				_trash(doc)                         # what the GM prepared on a picture (MapPrep)
			else:
				if str(it["kind"]) == "map":
					map_docs.append({"col": col, "id": id, "refs": _doc_mask_refs(doc)})
				DirAccess.remove_absolute(doc)
				_mask_ref_cache.erase(doc)
		if MapPrep.has_files(it):
			_trash(doc.get_basename() + MapPrep.MASK_EXT)
			_trash(doc.get_basename() + MapPrep.GROUND_EXT)
			MapPrep.drop_draft(id)
			MapPrep.forget(id)
		_thumb_file_drop(col, id)
		_tex_drop(id)
		_anim_drop_item(id)
		_anim_build_failed.erase(id)
		_audio.erase(id)
		_mark_dirty(col)
	if not map_docs.is_empty():
		_trash_map_sidecars_batch(map_docs)
	_trash_collect = false
	var files := _trash_list
	_trash_list = PackedStringArray()
	if _trash_on_worker and files.size() > _TRASH_AT_ONCE:
		_spawn(_trash_files.bind(files, App.is_headless()), false, "Library trash")
		_trash_tasks.append(_tasks.back())
	else:
		_trash_files(files, App.is_headless())
	if any:
		folders.forget(ids)
		_emit_changed()


## Worker-safe. The files existed when their entries were deleted, so no new file can take their names before they are gone
## (_reserve_file); only delete_collection() empties a whole folder and waits for this first.
static func _trash_files(files: PackedStringArray, for_good: bool) -> void:
	for p in files:
		if for_good:
			Store.remove_recursive(p)
		else:
			Store.trash(p)


func _file_in_use(col: String, file: String) -> bool:
	for id in _by_col.get(col, {}):
		if _items[id]["file"] == file:
			return true
	return false


func _trash(path: String) -> void:
	if not FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(path):
		return
	if _trash_collect:
		_trash_list.append(path)
	else:
		_trash_files([path], App.is_headless())


## Copy of an item ("… (Kopie)"). Doc kinds are copied into "local"; file kinds share the payload file.
func duplicate_item(id: String) -> Dictionary:
	var src := get_item(id)
	if src.is_empty():
		return {}
	var it: Dictionary = src.duplicate(true)
	it["id"] = Store.new_id()
	it["name"] = tr("%s (copy)") % str(src["name"])
	it["favorite"] = false
	it["created"] = Store.now_iso()
	it["updated"] = it["created"]
	(it["meta"] as Dictionary).erase("hash")
	if str(src["file"]).is_empty():
		it["collection"] = "local"
		var doc := load_doc(id)
		(it["meta"] as Dictionary).erase("thumb_file")
		(it["meta"] as Dictionary).erase("thumb_src")
		if not doc.is_empty():
			if doc.has("name"):
				doc["name"] = it["name"]
			if str(it["kind"]) == "map":
				_copy_map_sidecars(src, it, doc)
			Store.write_json(_doc_path(it), doc, str(it["kind"]) != "map")
	else:
		it["meta"]["shared_file"] = true
		if src["meta"].get("shared_file", false) != true:
			src["meta"]["shared_file"] = true
			_mark_dirty(str(src["collection"]))
		if MapPrep.has_files(src) and not MapPrep.copy_files(_doc_path(src), _doc_path(it)):
			for k: String in ["prep", "prepared"]:   # no files of its own: the copy is not prepared
				(it["meta"] as Dictionary).erase(k)
	_index_add(it)
	folders.duplicated(id, str(it["id"]))
	_mark_dirty(str(it["collection"]))
	_emit_changed()
	return it


## A duplicated map gets its OWN copies of the painted terrain / cave masks (and fog, thumbnail):
## sharing them would let painting one map change the other. mapgap (wave 8): of EVERY level
## (<doc>.terrain|cave|fog.<level>.png, MapLevels.level_file), and the copies' references are rewritten per level.
func _copy_map_sidecars(src: Dictionary, it: Dictionary, doc: Dictionary) -> void:
	var src_base := _doc_path(src).get_basename()
	var dst_base := _doc_path(it).get_basename()
	Store.ensure_dir(dst_base.get_base_dir())
	var ws := App.ws()
	for e: Dictionary in map_mask_entries(doc):
		var st: Dictionary = e["st"]
		var key := str(e["key"])
		var from := _mask_abs(st)
		if from.is_empty() or not FileAccess.file_exists(from):
			if not str(st.get("file", "")).is_empty():
				st["file"] = ""
			continue
		var to := MapLevels.level_file(dst_base + "." + key + ".png", str(e["level"]))
		if Store.copy_file(from, to):
			st["file"] = to.substr(ws.length() + 1) if to.begins_with(ws + "/") else to
		else:
			st["file"] = ""
	# explored / revealed fog of every level (not referenced by the doc: found by name). mapgap-fix: only of the
	# levels the map still has – the fog file of a deleted level stays with the original (its undo) and is not copied
	var lids := MapLevels.ids(doc)
	if lids.is_empty():
		lids.append(MapLevels.FIRST_ID)
	for lid in lids:
		var fog_from := MapLevels.level_file(src_base + ".fog.png", lid)
		if FileAccess.file_exists(fog_from):
			Store.copy_file(fog_from, MapLevels.level_file(dst_base + ".fog.png", lid))
	var thumb := _thumb_src(src)
	if not thumb.is_empty() and Store.copy_file(thumb, dst_base + ".thumb.webp"):
		var col_dir := _root.path_join(str(it["collection"]))
		it["meta"]["thumb_file"] = (dst_base + ".thumb.webp").substr(col_dir.length() + 1)
		it["meta"]["thumb_src"] = str(src["meta"].get("thumb_src", "auto"))


## mapgap (wave 8): the painted-layer references of every level of a map doc: [{level, key ("terrain" |
## "cave"), st (the Dictionary inside `doc`, editable)}]. The active level's are the top-level keys; maps from
## before levels count as level "main". Does not modify the doc (unlike MapLevels.data_of).
static func map_mask_entries(doc: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var active := str(doc.get("active_level", ""))
	if active.is_empty():
		active = MapLevels.FIRST_ID
	for key: String in ["terrain", "cave"]:
		if doc.get(key) is Dictionary:
			out.append({"level": active, "key": key, "st": doc[key]})
	var levels: Array = doc.get("levels", []) if doc.get("levels") is Array else []
	for l: Variant in levels:
		if not (l is Dictionary):
			continue
		var lid := str((l as Dictionary).get("id", ""))
		if lid.is_empty() or lid == active or not ((l as Dictionary).get("data") is Dictionary):
			continue
		var data: Dictionary = (l as Dictionary)["data"]
		for key: String in ["terrain", "cave"]:
			if data.get(key) is Dictionary:
				out.append({"level": lid, "key": key, "st": data[key]})
	return out


## mapgap (wave 8): every existing sidecar file of a map item: the painted terrain / cave masks and the fog of
## all levels next to the doc (<doc>.terrain|cave|fog[.<level>].png) plus the mask files the levels reference.
## Absolute paths. `doc` = the parsed doc (null: read from disk).
func map_sidecar_files(id: String, doc: Variant = null) -> PackedStringArray:
	var out := PackedStringArray()
	var it := get_item(id)
	if it.is_empty():
		return out
	var base := _doc_path(it).get_basename()
	for key: String in ["terrain", "cave", "fog"]:
		for f in MapLevels.level_files(base + "." + key + ".png"):
			if not out.has(f):
				out.append(f)
	if doc == null:
		doc = Store.read_json(_doc_path(it))
	if doc is Dictionary:
		for e: Dictionary in map_mask_entries(doc):
			var p := _mask_abs(e["st"])
			if not p.is_empty() and FileAccess.file_exists(p) and not out.has(p):
				out.append(p)
	return out


## New empty collection. opts: id, description, source. Returns {id, name, ...}.
func create_collection(name: String, opts: Dictionary = {}) -> Dictionary:
	var id := _reserve_collection(Store.slugify(str(opts.get("id", name))))
	var meta := {
		"id": id, "name": name, "description": str(opts.get("description", "")),
		"source": (opts.get("source", {}) as Dictionary).duplicate(true), "created": Store.now_iso(),
	}
	_cols[id] = meta
	_by_col.get_or_add(id, {})
	_mark_dirty(id)
	_emit_changed()
	return meta.duplicate()


func rename_collection(id: String, name: String) -> void:
	if _cols.has(id) and not name.strip_edges().is_empty():
		_cols[id]["name"] = name.strip_edges()
		_mark_dirty(id)
		_emit_changed()


## Remove a collection with all its items and files ("local" is only emptied).
func delete_collection(id: String) -> void:
	if not _cols.has(id):
		return
	folders.forget_collection((_by_col.get(id, {}) as Dictionary).keys().map(get_item), id != "local")
	for item_id in (_by_col.get(id, {}) as Dictionary).keys():
		_tex_drop(str(item_id))
		_audio.erase(item_id)
		MapPrep.forget(str(item_id))
		_index_remove(str(item_id))
	_by_col.erase(id)
	_facet_n.erase(id)
	_forget_save(id)
	for t in _trash_tasks:
		if _tasks.has(t):
			WorkerThreadPool.wait_for_task_completion(t)
			_tasks.erase(t)
	_trash_tasks.clear()
	_trash(_root.path_join(id))
	if id == "local":
		_by_col["local"] = {}
	else:
		_cols.erase(id)
	_emit_changed()


## Absolute folder of a collection.
func collection_dir(id: String) -> String:
	return _root.path_join(id)


## Copy an external file into the library and index it. Kind is detected from the extension
## unless given. opts: kind, category, tags, collection, name, source, meta. Returns the new item ({} on failure).
## Synchronous (blocks for big files) — use import_paths() for bulk imports. Archives and .dd2vtt
## work too: the map item (UVTT) or the first imported item is returned. A file whose content is
## already in the library is not copied again; the existing item is returned.
## Videos (VideoTools.is_video) are converted with ffmpeg, which can take minutes and BLOCKS here:
## prefer import_paths() for them (worker thread, progress toasts, `video_progress`).
func import_file(path: String, opts: Dictionary = {}) -> Dictionary:
	if _refuse_broken(_import_target(opts)):
		return {}
	var ctx := _make_ctx(opts, true)
	LibImport.import_path(ctx, path)
	_job_batch(_gen, ctx.batch_items, ctx.batch_cols, false, ctx.opts)
	folders.imported_known(ctx.dupe_ids, str(opts.get("folder", "")))
	_last_result = ctx.result()
	_drop_empty_collections(ctx.col_ids)
	if not ctx.primary_id.is_empty() and _items.has(ctx.primary_id):
		return _items[ctx.primary_id]
	if not ctx.item_ids.is_empty():
		return get_item(str(ctx.item_ids[0]))
	if not ctx.dupe_ids.is_empty():
		return get_item(str(ctx.dupe_ids[0]))
	return {}


## Import many files / folders / archives (.zip, .7z, .rar, .dungeondraft_pack, .dd2vtt/.uvtt) in the background.
## Returns immediately; progress via toasts, `changed` fires when done.
## opts: collection, tags, category, kind, source, meta, folder (own folder, LibFolders: what fits its category goes in),
##       silent (no toasts), errors_only (toast
##       only problems – the caller reports the success itself, e.g. one toast per download package),
##       video (Dictionary handed to VideoTools.convert: max_width, max_fps, quality)
func import_paths(paths: PackedStringArray, opts: Dictionary = {}) -> void:
	if paths.is_empty() or _refuse_broken(_import_target(opts)):
		return
	_jobs.append({"kind": "import", "paths": paths.duplicate(), "opts": opts.duplicate(true)})
	_start_next_job()


## Collection an import lands in when it brings no collection of its own ("local" unless opts.collection says otherwise).
func _import_target(opts: Dictionary) -> String:
	var col := str(opts.get("collection", ""))
	return col if not col.is_empty() else "local"


## Result of the most recent import (same shape as the import_finished payload).
func last_import_result() -> Dictionary:
	return _last_result


func _make_ctx(opts: Dictionary, sync: bool) -> LibImport.Ctx:
	var ctx := LibImport.Ctx.new()
	ctx.lib = self
	ctx.root = _root
	ctx.tmp = App.cache_dir("import_tmp")
	ctx.opts = opts
	ctx.names = LibImport.localized_names()
	ctx.gen = _gen
	ctx.sync = sync
	return ctx


func _start_next_job() -> void:
	if _job_active or _jobs.is_empty() or not _loaded:
		return
	var job: Dictionary = _jobs.pop_front()
	_job_active = true
	_job_started = Time.get_ticks_msec()
	_job_last_toast = _job_started
	var ctx := _make_ctx(job.get("opts", {}), false)
	_job_ctx = ctx
	_spawn(_job_thread.bind(job, ctx), false, "Library import")


func _job_thread(job: Dictionary, ctx: LibImport.Ctx) -> void:
	if str(job["kind"]) == "starter":
		LibStarter.build(ctx)
	else:
		for p: String in job["paths"]:
			if ctx.cancelled():
				break
			LibImport.import_path(ctx, p)
	if ctx.gen != _gen:
		var rest := ctx.take()
		_register_late(ctx.root, rest[0], rest[1], str(ctx.opts.get("folder", "")))
		return
	ctx.flush()
	call_deferred("_job_done", ctx.gen, job, ctx.result())


## Deferred by LibImport.Ctx.flush(): enter what the import copied since the last time.
func _job_take(ctx: LibImport.Ctx) -> void:
	var b := ctx.take()
	if ctx.gen == _gen:
		_job_batch(ctx.gen, b[0], b[1], false, ctx.opts)
	elif not (b[0] as Array).is_empty():
		_spawn(_register_late.bind(ctx.root, b[0], b[1], str(ctx.opts.get("folder", ""))), false, "Library late items")


## Starter content brings a new picture for an item that is there: file and measures are taken over, name, tags and folder stay.
func _take_new_file(it: Dictionary) -> void:
	var live: Dictionary = _items[it["id"]]
	var old := file_path(it["id"])
	var old_hash := str((live["meta"] as Dictionary).get("hash", ""))
	live["file"] = it["file"]
	live["meta"] = it["meta"]
	for k: String in _tex.keys():
		if k.get_slice("|", 0) == str(it["id"]):
			_tex_drop_key(k)
	save_item(live)
	# the old picture goes when it is still the one the app made
	if old != file_path(it["id"]) and FileAccess.file_exists(old) and FileAccess.get_sha256(old) == old_hash:
		DirAccess.remove_absolute(old)


## The app quits or leaves the workspace: enter the last files of the running import, without starting tasks for them.
func _take_rest(ctx: LibImport.Ctx) -> void:
	var b := ctx.take()
	_job_batch(ctx.gen, b[0], b[1], true, ctx.opts)


## Worker: the last files of an import whose workspace was left meanwhile go into that workspace's collection files.
func _register_late(root: String, items: Array, cols: Array, folder: String = "") -> void:
	if items.is_empty() or root == _root:      # the workspace is open again: its index is written from memory only
		return
	var by := {}
	for it: Dictionary in items:
		(by.get_or_add(str(it["collection"]), []) as Array).append(it)
	_save_mutex.lock()
	for col: String in by:
		var path := root.path_join(col).path_join("collection.json")
		var data: Variant = Store.read_json_guarded(path)
		if Store.read_failed(path):
			continue
		if not (data is Dictionary):
			data = {"id": col, "name": _col_title(col), "created": Store.now_iso(), "source": {}}
			for meta: Dictionary in cols:
				if str(meta["id"]) == col:
					data = meta.duplicate()
		var list: Array = data["items"] if data.get("items") is Array else []
		list.append_array(by[col])
		data["items"] = list
		Store.write_json_guarded(path, data, list.size() <= 400, false)
	LibFolders.add_late(root.get_base_dir().path_join("folders.json"), items, folder)
	_save_mutex.unlock()


## quiet: only enter them, no follow-up work (quitting / leaving the workspace).
func _job_batch(gen: int, items: Array, cols: Array, quiet: bool = false, opts: Dictionary = {}) -> void:
	if gen != _gen:
		return
	for meta: Dictionary in cols:
		if not _cols.has(meta["id"]):
			_cols[meta["id"]] = meta
			_by_col.get_or_add(meta["id"], {})
			_mark_dirty(str(meta["id"]))
	for it: Dictionary in items:
		if _items.has(it["id"]):
			if bool(it.get("new_file", false)):
				_take_new_file(it)
			continue
		it.erase("new_file")
		if not _cols.has(it["collection"]):
			var cname := tr("My content") if it["collection"] == "local" else str(it["collection"])
			_cols[it["collection"]] = {"id": it["collection"], "name": cname, "created": Store.now_iso(), "source": {}}
		_index_add(it)
		_mark_dirty(str(it["collection"]))
		if quiet or _quitting:
			continue
		# mapgap (wave 8): new map pictures get their grid detected on a worker (never blocks the import)
		if str(it["collection"]) != "starter" and _wants_grid_detection(it):
			request_grid_detection(str(it["id"]))
		# animated pictures imported synchronously (import_file, packages) get their canonical file on a worker
		if it["meta"] is Dictionary and (it["meta"] as Dictionary).get("anim") is Dictionary and _anim_path(it).is_empty():
			_ensure_canonical(str(it["id"]))
	folders.imported(items, str(opts.get("folder", "")))
	if not items.is_empty() or not cols.is_empty():
		_emit_changed()


func _job_progress(gen: int, done: int, total: int, label: String) -> void:
	if gen != _gen:
		return
	import_progress.emit(done, total, label)
	var now := Time.get_ticks_msec()
	if now - _job_started > 2500 and now - _job_last_toast > 5000 and total > 1:
		_job_last_toast = now
		App.toast(tr("Importing … %d of %d") % [done, total])


## Called (deferred) by the importer before a big 7z / RAR archive is unpacked.
func _unpacking_toast(gen: int, name: String) -> void:
	if gen == _gen:
		App.toast(tr("Unpacking “%s” …") % name, "info")


## Called (deferred) by the importer while VideoTools converts a video.
## fraction: 0 … 1 running, 2.0 finished, -1.0 failed.
func _video_progress(gen: int, name: String, fraction: float, silent: bool) -> void:
	if gen != _gen:
		return
	video_progress.emit(name, fraction)
	if silent or fraction < 0.0 or fraction > 1.0:
		return
	var now := Time.get_ticks_msec()
	if fraction <= 0.0:
		_video_last_toast = now
		App.toast(tr("Converting video “%s” … This can take a few minutes.") % name)
	elif now - _video_last_toast > 10000:
		_video_last_toast = now
		App.toast(tr("Converting video “%s” … %d %%") % [name, int(fraction * 100.0)])


func _job_done(gen: int, job: Dictionary, result: Dictionary) -> void:
	if gen != _gen:
		return
	_job_active = false
	_job_ctx = null
	var starter := str(job["kind"]) == "starter"
	if starter:
		LibObjects.finish()
		Store.write_json(App.ws("library", "library.json"), {"starter_version": STARTER_VERSION})
	_drop_empty_collections(result["collections"])
	# wave 10 (assets): the caller's request id comes back, so a view places only ITS import (not a market download
	# that happened to finish first)
	result["request_id"] = str((job.get("opts", {}) as Dictionary).get("request_id", ""))
	if not starter:
		folders.imported_known(result.get("duplicate_ids", []), str((job.get("opts", {}) as Dictionary).get("folder", "")))
		_apply_import_aligns(job.get("opts", {}), result)   # wave 11 (fitlibrary)
	_last_result = result
	if _jobs.is_empty():
		_mutex.lock()
		_reserved.clear()
		_mutex.unlock()
	import_progress.emit(1, 1, "")
	if not starter and not (job.get("opts", {}) as Dictionary).get("silent", false):
		if bool((job.get("opts", {}) as Dictionary).get("errors_only", false)):
			_toast_errors(result)
		else:
			_toast_result(result)
	import_finished.emit(result)
	_emit_changed()
	_start_next_job()


## wave 11 (fitlibrary): an alignment made in the import preview (opts.per_path[path].align) also reaches a picture
## that was ALREADY in the library (a duplicate: path_ids names the existing item). New items carry it from the import
## (LibImport._apply_import_align). Pictures whose record changed this way are listed in result.align_changed
## [{id, old (the item before)}] so the view can offer the update of their maps / scenes (M6).
func _apply_import_aligns(opts: Dictionary, result: Dictionary) -> void:
	var per: Variant = opts.get("per_path", {})
	if not (per is Dictionary):
		return
	var path_ids: Dictionary = result.get("path_ids", {}) if result.get("path_ids") is Dictionary else {}
	var dupes: Array = result.get("duplicate_ids", []) if result.get("duplicate_ids") is Array else []
	var changed: Array = []
	for path: Variant in per:
		var pp: Variant = (per as Dictionary)[path]
		if not (pp is Dictionary) or not ((pp as Dictionary).get("align") is Dictionary):
			continue
		var id := str(path_ids.get(path, ""))
		if id.is_empty() or not _items.has(id) or not dupes.has(id):
			continue
		var it: Dictionary = _items[id]
		if not str(it.get("kind", "")) in ["image", "video"] or LibAlignUpdate.same_record(it, (pp as Dictionary)["align"]):
			continue
		var old := it.duplicate(true)
		var probe := old.duplicate(true)
		MapFit.store(probe, (pp as Dictionary)["align"])
		LibAlignUpdate.hold_scenes(id, old, probe)   # fitlibrary-fix: picture scenes keep the old wrap until asked
		MapFit.store(it, (pp as Dictionary)["align"])
		save_item(it)
		changed.append({"id": id, "old": old})
	if not changed.is_empty():
		result["align_changed"] = changed
		# fitlibrary-fix: Library asks itself (every import caller: library view, Play and editor drop previews), after
		# the import's own callbacks, one question after another
		_ask_import_aligns.call_deferred(changed)


func _ask_import_aligns(changed: Array) -> void:
	for ch: Dictionary in changed:
		LibAlignUpdate.after_change(null, str(ch.get("id", "")), ch.get("old", {}))


## wave 11 (fitlibrary-fix): queue an M6 question (LibAlignUpdate.queue_ask). The next one opens when the previous one
## has left the tree; on_done(stats) runs before. A freed / detached owner falls back to the main window.
func queue_align_question(owner: Node, pic_id: String, old_item: Dictionary, users: Dictionary, on_done: Callable = Callable()) -> void:
	_align_asks.append({"owner": owner, "pic": pic_id, "old": old_item, "users": users, "done": on_done})
	_next_align_question()


## The same queue for another question (LibPrepUpdate): ask.call(done) opens it and calls done.call(stats) once when it has
## left the tree, or at once when there is nothing to ask. Never two questions at a time.
func queue_question(ask: Callable, on_done: Callable = Callable()) -> void:
	_align_asks.append({"ask": ask, "done": on_done})
	_next_align_question()


## Questions waiting behind an open one (+1 while one is open) — tests.
func align_questions_pending() -> int:
	return _align_asks.size() + (1 if _align_asking else 0)


func _next_align_question() -> void:
	if _align_asking or _align_asks.is_empty():
		return
	var e: Dictionary = _align_asks.pop_front()
	var ow: Variant = e.get("owner")
	var owner: Node = ow as Node if is_instance_valid(ow) and (ow as Node).is_inside_tree() else null
	var done: Callable = e.get("done", Callable())
	_align_asking = true
	if e.has("ask"):
		(e["ask"] as Callable).call(func(stats: Dictionary) -> void: _align_question_done.call_deferred(done, stats))
		return
	# on_done comes when the question leaves the tree (maybe in the middle of a teardown) — or at once when there is
	# nothing to ask: go on in the next idle step either way
	LibAlignUpdate.ask(owner, str(e["pic"]), e["old"], e["users"], func(stats: Dictionary) -> void:
		_align_question_done.call_deferred(done, stats))


func _align_question_done(done: Callable, stats: Dictionary) -> void:
	_align_asking = false
	if done.is_valid():
		done.call(stats)
	_next_align_question()


## Collections an import created but left empty (everything was a duplicate) are removed again.
func _drop_empty_collections(ids: Array) -> void:
	for col in ids:
		if _cols.has(col) and (_by_col.get(col, {}) as Dictionary).is_empty():
			_forget_save(str(col))
			_cols.erase(col)
			_by_col.erase(col)
			Store.remove_recursive(_root.path_join(str(col)))


func _toast_result(r: Dictionary) -> void:
	var n := int(r["imported"])
	var d := int(r["duplicates"])
	var errors: PackedStringArray = r["errors"]
	var dupes := tr("1 duplicate") if d == 1 else tr("%d duplicates") % d
	if n > 0:
		var text := tr("1 entry imported") if n == 1 else tr("%d entries imported") % n
		if d > 0:
			text = tr("%s · %s skipped") % [text, dupes]
		App.toast(text, "success")
	elif d > 0:
		App.toast(tr("Already in the library – %s skipped.") % dupes, "info")
	elif errors.is_empty():
		App.toast(tr("Nothing to import found."), "warning")
	if not errors.is_empty():
		var text := errors[0]
		if errors.size() > 1:
			text += "\n" + (tr("… and 1 more message") if errors.size() == 2 else tr("… and %d more messages") % (errors.size() - 1))
		App.toast(text, "warning" if n > 0 else "error")

## Only the problems of an import result (opts.errors_only).
func _toast_errors(r: Dictionary) -> void:
	var errors: PackedStringArray = r["errors"]
	if errors.is_empty():
		return
	var text := errors[0]
	if errors.size() > 1:
		text += "\n" + (tr("… and 1 more message") if errors.size() == 2 else tr("… and %d more messages") % (errors.size() - 1))
	App.toast(text, "warning" if int(r["imported"]) > 0 else "error")

# thread-safe entry points for LibImport ------------------------------------------------

func _claim_hash(hash: String, id: String) -> String:
	_mutex.lock()
	var existing := str(_hashes.get(hash, ""))
	if existing.is_empty():
		_hashes[hash] = id
	_mutex.unlock()
	return existing


func _release_hash(hash: String) -> void:
	_mutex.lock()
	_hashes.erase(hash)
	_mutex.unlock()


## Free absolute path derived from `path` ("name-2.png" …), reserved for the caller.
func _reserve_file(path: String) -> String:
	_mutex.lock()
	var out := path
	var n := 2
	while _reserved.has(out) or FileAccess.file_exists(out):
		out = "%s-%d.%s" % [path.get_basename(), n, path.get_extension()]
		n += 1
	_reserved[out] = true
	_mutex.unlock()
	return out


## Free absolute folder derived from `path` ("name-2" …), created and reserved for the caller.
func _reserve_dir(path: String) -> String:
	_mutex.lock()
	var out := path
	var n := 2
	while _reserved.has(out) or DirAccess.dir_exists_absolute(out) or FileAccess.file_exists(out):
		out = "%s-%d" % [path, n]
		n += 1
	_reserved[out] = true
	Store.ensure_dir(out)
	_mutex.unlock()
	return out


func _reserve_collection(base: String) -> String:
	if base.is_empty() or base == "local" or base == "starter":
		base = "sammlung" if base.is_empty() else base + "-2"
	_mutex.lock()
	var out := base
	var n := 2
	while _reserved.has("col:" + out) or DirAccess.dir_exists_absolute(_root.path_join(out)):
		out = "%s-%d" % [base, n]
		n += 1
	_reserved["col:" + out] = true
	Store.ensure_dir(_root.path_join(out))
	_mutex.unlock()
	return out

# ---------------------------------------------------------------- payload access

func _doc_path(it: Dictionary) -> String:
	return _root.path_join(str(it["collection"])).path_join("docs").path_join(str(it["id"]) + ".json")


## Keep at most the two neighbours. No nodes, textures, game state or overlays are
## prepared on the worker. A fast switch never waits for the worker to finish.
func prepare_maps(ids: PackedStringArray) -> void:
	var wanted := {}
	for id in ids:
		var it := get_item(id)
		if it.get("kind") == "map":
			var path := _doc_path(it)
			wanted[path] = _prepared_maps.get(path)
			if wanted.size() == 2:
				break
	_prepared_maps = wanted
	if not _preparing_map:
		_prepare_next_map()


func _prepare_next_map() -> void:
	for path: String in _prepared_maps:
		if _prepared_maps[path] != null or Store.quitting():
			continue
		_preparing_map = true
		var result: Dictionary = await Store.run_async(_parse_map.bind(path), "Prepare neighbouring map")
		if _prepared_maps.has(path):
			_prepared_maps[path] = result
		_preparing_map = false
		_prepare_next_map()
		return


static func _parse_map(path: String) -> Dictionary:
	# Leave tiny files to the normal path and bound speculative memory on very large maps.
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 128 * 1024 or file.get_length() > 8 * 1024 * 1024:
		return {}
	var text := file.get_as_text()
	var json := JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		return {}
	return {"text": text, "data": json.data}


## Structured payload of a map / composite / creature / light item ({} if none).
func load_doc(id: String) -> Dictionary:
	var it := get_item(id)
	if it.is_empty():
		return {}
	var path := _doc_path(it)
	var prepared := {}
	if OS.get_thread_caller_id() == OS.get_main_thread_id() and _prepared_maps.has(path):
		if _prepared_maps[path] is Dictionary:
			prepared = _prepared_maps[path]
		_prepared_maps.erase(path)
	var data: Variant = Store.read_json(path, null, prepared)
	if not (data is Dictionary):
		return {}
	var doc: Dictionary = data
	match str(it["kind"]):
		"map":
			Model.fill(doc, Model.map(str(it["name"])))
		"composite":
			Model.fill(doc, Model.composite(str(it["name"])))
		"creature":
			Model.fill(doc, Model.creature(str(it["name"])))
		"light":
			var l := Model.light()
			l.erase("id")
			Model.fill(doc, l)
	return doc


## -> false when there is no such entry or the file could not be written yet (kept and tried again, see Store.write_bytes).
func save_doc(id: String, doc: Dictionary) -> bool:
	var it := get_item(id)
	if it.is_empty():
		return false
	var ok := Store.write_json(_doc_path(it), doc, str(it["kind"]) != "map")
	_mask_ref_cache.erase(_doc_path(it))   # mapgap-fix: its mask references may have changed
	MapPrep.forget(id)
	_meta_from_doc(it, doc)
	it["updated"] = Store.now_iso()
	_search[id] = _make_haystack(it)
	_mark_dirty(str(it["collection"]))
	if str(it["kind"]) == "map":
		_queue_map_thumb(id)
	item_changed.emit(id)
	return ok


## Keep the index entry in sync with the facts thumbnails / lists need from the doc.
func _meta_from_doc(it: Dictionary, doc: Dictionary) -> void:
	var meta: Dictionary = it["meta"]
	match str(it["kind"]):
		"map":
			var size := Store.v2(doc.get("size", [0, 0]))
			meta["w"] = int(size.x)
			meta["h"] = int(size.y)
			var grid: Variant = doc.get("grid", {})
			if grid is Dictionary:
				meta["grid_px"] = Store.f((grid as Dictionary).get("px", 100.0), 100.0)
			meta["thumb_asset"] = ""
			var images: Variant = doc.get("images", [])
			if images is Array and not (images as Array).is_empty() and images[0] is Dictionary:
				meta["thumb_asset"] = str(images[0].get("asset_id", ""))
			for k in ["walls", "lights", "tokens", "objects", "sounds"]:
				meta[k] = (doc[k] as Array).size() if doc.get(k) is Array else 0
			# wave 12 (KEY library, N6): the background pictures of every level — cross-links + the N7 reuse question
			meta["image_assets"] = Array(map_background_assets(doc))
		"composite":
			meta["thumb_asset"] = ""
			var types := {}
			var comps: Variant = doc.get("components", [])
			var first := true
			var burns := false
			if comps is Array:
				for c in comps:
					if not (c is Dictionary):
						continue
					var type := str(c.get("type", ""))
					types[type] = int(types.get(type, 0)) + 1
					burns = burns or (type == "particles" and c.get("particles") is Dictionary and str(c["particles"].get("preset", "")) == "fire")
					# the first picture; a fire's burning one lies over it on the Flame switch
					if type == "sprite" and c.get("sprite") is Dictionary and (first or str(c.get("switch", "")) == AssetDoc.FLAME_SWITCH):
						first = false
						meta["thumb_asset"] = str(c["sprite"].get("asset_id", ""))
			# open flames burn on the picture without fire: the list shows the burning one
			if burns:
				meta["thumb_asset"] = LibObjects.lit(str(meta["thumb_asset"]))
			meta["components"] = types
		"creature":
			creature_meta(meta, doc)
		"light":
			meta["color"] = str(doc.get("color", "#ffffff"))
			meta["bright"] = Store.f(doc.get("bright", 0.0))
			meta["dim"] = Store.f(doc.get("dim", 0.0))
			var anim: Variant = doc.get("anim", {})
			meta["anim"] = str((anim as Dictionary).get("type", "none")) if anim is Dictionary else "none"


## wave 12 (KEY library, N6): the library ids of the BACKGROUND picture (map picture or video map) of every level of
## a map doc, in level order, without duplicates. The active level's are the top-level keys; inactive levels keep theirs
## in levels[i].data (MapLevels); maps from before levels count as one level. Pure, worker-safe, does not modify `doc`.
## The background of a level = MapProps.background_index (the flagged picture, else the first on the first layer).
static func map_background_assets(doc: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var datas: Array = [doc]
	var active := str(doc.get("active_level", ""))
	var levels: Array = doc.get("levels", []) if doc.get("levels") is Array else []
	for l: Variant in levels:
		if not (l is Dictionary) or not ((l as Dictionary).get("data") is Dictionary):
			continue
		if not active.is_empty() and str((l as Dictionary).get("id", "")) == active:
			continue                      # the active level lives in the top-level keys
		datas.append((l as Dictionary)["data"])
	for data: Dictionary in datas:
		if not (data.get("images") is Array):
			continue
		var probe := {"images": data["images"], "layers": data["layers"] if data.get("layers") is Array else (doc.get("layers", []) if doc.get("layers") is Array else [])}
		var i := MapProps.background_index(probe)
		if i < 0 or not ((data["images"] as Array)[i] is Dictionary):
			continue
		var aid := str(((data["images"] as Array)[i] as Dictionary).get("asset_id", ""))
		if not aid.is_empty() and not out.has(aid):
			out.append(aid)
	return out


## wave 12 (KEY library, N6): a map picture (or video map) — what the "Map pictures" rail lists and what becomes a map's
## background. D18: the category is never rewritten; a picture whose DEFAULT layer is Maps counts too.
static func is_map_picture(it: Dictionary) -> bool:
	if it.is_empty():
		return false
	match str(it.get("kind", "")):
		"video":
			return true
		"image":
			return str(it.get("category", "")) == "map_image" or str(LibDefaults.raw(it).get("frame", "")) == "map"
	return false


## wave 12 (KEY library, N6/N7): ids of the map FILES that use the picture as a level background (index scan of
## meta.image_assets, no doc reads), sorted by name.
func maps_using(asset_id: String) -> PackedStringArray:
	var keys := PackedStringArray()
	if asset_id.is_empty():
		return keys
	for id: String in _by_kind.get("map", {}):
		var assets: Variant = (_items[id]["meta"] as Dictionary).get("image_assets", [])
		if assets is Array and (assets as Array).has(asset_id):
			keys.append(str(_sortkey[id]))
	keys.sort()
	for i in keys.size():
		keys[i] = keys[i].get_slice("\t", 1)
	return keys


## wave 12 (KEY library, N6): the background picture ids of a map item (from the index; [] = none / not a map).
func map_backgrounds(map_id: String) -> PackedStringArray:
	var it := get_item(map_id)
	if it.is_empty() or str(it["kind"]) != "map":
		return PackedStringArray()
	var assets: Variant = (it["meta"] as Dictionary).get("image_assets", [])
	return PackedStringArray(assets) if assets is Array else PackedStringArray()


## Version of the creature facts in item.meta; older index entries are refreshed from their docs
## while the index loads (worker).
const CREATURE_META_V := 2
## 5e experience points by challenge rating (used when a creature doc has xp = 0).
const CR_XP := {
	"0": 10, "1/8": 25, "1/4": 50, "1/2": 100, "1": 200, "2": 450, "3": 700, "4": 1100, "5": 1800,
	"6": 2300, "7": 2900, "8": 3900, "9": 5000, "10": 5900, "11": 7200, "12": 8400, "13": 10000,
	"14": 11500, "15": 13000, "16": 15000, "17": 18000, "18": 20000, "19": 22000, "20": 25000,
	"21": 33000, "22": 41000, "23": 50000, "24": 62000, "25": 75000, "26": 90000, "27": 105000,
	"28": 120000, "29": 135000, "30": 155000,
}


## Numeric challenge rating: "1/8" -> 0.125, "1/2" -> 0.5, "3" -> 3.0, 4 -> 4.0; -1.0 if unknown / empty.
static func cr_value(cr: Variant) -> float:
	if cr is int or cr is float:
		return float(cr)
	var s := str(cr).strip_edges()
	if s.is_empty():
		return -1.0
	if s.contains("/"):
		var a := s.get_slice("/", 0).strip_edges()
		var b := s.get_slice("/", 1).strip_edges()
		if a.is_valid_float() and b.is_valid_float() and b.to_float() != 0.0:
			return a.to_float() / b.to_float()
		return -1.0
	return s.to_float() if s.is_valid_float() else -1.0


## Canonical CR text of a numeric value (0.125 -> "1/8").
static func cr_text(v: float) -> String:
	for pair in [[0.125, "1/8"], [0.25, "1/4"], [0.5, "1/2"]]:
		if is_equal_approx(v, pair[0]):
			return pair[1]
	return str(int(v)) if is_equal_approx(v, roundf(v)) else str(v)


## XP of a creature doc: doc.xp if set, else the 5e table value of its CR (0 if unknown).
static func creature_xp(doc: Dictionary) -> int:
	var xp := Store.i(doc.get("xp", 0))
	if xp > 0:
		return xp
	var v := cr_value(doc.get("cr", ""))
	return int(CR_XP.get(cr_text(v), 0)) if v >= 0.0 else 0


## Fill item.meta with the bestiary facts of a creature doc (what query() filters on and lists show).
## Pure / thread-safe.
static func creature_meta(meta: Dictionary, doc: Dictionary) -> void:
	var token := str(doc.get("token_asset", ""))
	var portrait := str(doc.get("portrait_asset", ""))
	meta["thumb_asset"] = token if not token.is_empty() else portrait
	meta["token_asset"] = token
	meta["portrait_asset"] = portrait
	meta["cr"] = str(doc.get("cr", ""))
	meta["cr_value"] = cr_value(doc.get("cr", ""))
	meta["xp"] = creature_xp(doc)
	meta["type"] = str(doc.get("type", ""))
	meta["size"] = str(doc.get("size", ""))
	meta["alignment"] = str(doc.get("alignment", ""))
	meta["hp"] = Store.i(doc.get("hp", 0))
	meta["ac"] = Store.i(doc.get("ac", 0))
	var envs: Array = []
	var raw: Variant = doc.get("environments", [])
	for e in (raw if raw is Array else []):
		var k := str(e).strip_edges().to_lower()
		if not k.is_empty() and not envs.has(k):
			envs.append(k)
	meta["environments"] = envs
	meta["compendium_id"] = str(doc.get("compendium_id", ""))
	meta["legendary"] = false
	var acts: Variant = doc.get("actions", [])
	if acts is Array:
		for a in acts:
			if a is Dictionary and str(a.get("kind", "")) == "legendary":
				meta["legendary"] = true
				break
	meta["creature_v"] = CREATURE_META_V


## Absolute path of the item's binary payload ("" if none).
func file_path(id: String) -> String:
	var it := get_item(id)
	if it.is_empty() or str(it["file"]).is_empty():
		return ""
	if it.has("abs"):
		return str(it["abs"])
	return _root.path_join(str(it["collection"])).path_join(str(it["file"]))


## Absolute path of an item's doc JSON ("" if the item is unknown).
func doc_path(id: String) -> String:
	var it := get_item(id)
	return "" if it.is_empty() else _doc_path(it)


## Absolute path of the image that represents an item: the payload of image items, the poster
## (still frame) of video items. "" if there is none.
func _image_path(it: Dictionary) -> String:
	if it.is_empty():
		return ""
	if str(it["kind"]) == "video":
		var poster := _payload_rel(str((it["meta"] as Dictionary).get("poster", "")))
		if poster.is_empty():
			return ""
		var pp := _root.path_join(str(it["collection"])).path_join(poster)
		return pp if FileAccess.file_exists(pp) else ""
	var file := str(it["file"])
	if file.is_empty() or not LibImport.IMAGE_EXTS.has(file.get_extension().to_lower()):
		return ""
	if it.has("abs"):
		return str(it["abs"])
	var canon := _anim_path(it)           # animated: frame 0 of the canonical WebP is the fastest still
	if not canon.is_empty():
		return canon
	return _root.path_join(str(it["collection"])).path_join(file)


## Image a thumbnail is made from: the item's own image, or the rendered thumbnail file of a map
## (docs/<id>.thumb.webp, see set_map_thumbnail / LibMapThumb). "" if none.
func _thumb_src(it: Dictionary) -> String:
	if it.is_empty():
		return ""
	if str(it["kind"]) == "map":
		var rel := _payload_rel(str((it["meta"] as Dictionary).get("thumb_file", "")), "docs/")
		if rel.is_empty():
			return ""
		var p := _root.path_join(str(it["collection"])).path_join(rel)
		return p if FileAccess.file_exists(p) else ""
	return _image_path(it)


## `rel` if it is a safe path inside a collection below `prefix` ("files/" payloads, "docs/" docs),
## else "". Guards every path that comes from collection.json / item.meta before it is deleted or read.
func _payload_rel(rel: String, prefix: String = "files/") -> String:
	if rel.is_empty():
		return ""
	if rel.is_absolute_path() or rel.contains("\\") or rel.contains(":") or rel.contains("�") or not rel.begins_with(prefix):
		return ""
	for part in rel.split("/"):
		if part.is_empty() or part == "." or part == "..":
			return ""
	return rel


## How many ORIGINAL pixels one texture pixel covers (1.0 unless the image was auto-downscaled
## because it exceeds MAX_TEXTURE_PX). Draw size in original px = texture size * texture_scale(id).
## tex: the texture to ask about – needed for one requested with max_side; without it the full picture is meant.
func texture_scale(id: String, tex: Texture2D = null) -> float:
	var it := get_item(id)
	if it.is_empty():
		return 1.0
	var meta: Dictionary = it["meta"]
	var longest := maxf(Store.f(meta.get("w", 0)), Store.f(meta.get("h", 0)))
	if (tex != null or _tex.has(id)) and longest > 0.0:
		var t: Texture2D = tex if tex != null else _tex[id][0]
		return longest / float(maxi(1, maxi(t.get_width(), t.get_height())))
	return maxf(1.0, longest / float(MAX_TEXTURE_PX))


## Cache key for a picture at most max_side px: the plain id (full picture) when no limit is given, the picture is not
## bigger anyway, or the full picture is there or on its way already.
func _tex_key(it: Dictionary, max_side: int) -> String:
	var id := str(it.get("id", ""))
	if max_side <= 0:
		return id
	var side := ceili(float(max_side) / TEXTURE_SIDE_STEP) * TEXTURE_SIDE_STEP
	var meta: Dictionary = it["meta"]
	var longest := maxf(Store.f(meta.get("w", 0)), Store.f(meta.get("h", 0)))
	if side >= MAX_TEXTURE_PX or (longest > 0.0 and longest <= side) or _tex.has(id) or _tex_wait.has(id):
		return id
	return "%s|%d" % [id, side]


static func _tex_side(key: String) -> int:
	return int(key.get_slice("|", 1)) if key.contains("|") else MAX_TEXTURE_PX


func _tex_store(key: String, img: Image) -> Texture2D:
	var tex := ImageTexture.create_from_image(img)
	if tex == null:
		return null
	_tex_drop_key(key)
	var bytes := int(img.get_width() * img.get_height() * 4 * 1.34)
	_tex_tick += 1
	_tex[key] = [tex, bytes, _tex_tick, img.has_mipmaps()]
	_tex_bytes += bytes
	_evict_budget(key, "")
	return tex


## Keep pictures and animation frames together within texture_budget_mb(): the least recently used entry nobody
## shows goes first. Soft limit (package 3): pictures a map still shows are never dropped – dropping one only makes a
## second copy. keep_tex / keep_anim: the entry just stored.
func _evict_budget(keep_tex: String, keep_anim: String) -> void:
	var budget := texture_budget_mb() * 1024 * 1024
	while _tex_bytes + _anim_bytes > budget:
		var oldest := ""
		var is_anim := false
		var tick := _tex_tick
		for k: String in _tex:
			if int(_tex[k][2]) < tick and k != keep_tex and not _tex_in_use(k):
				tick = int(_tex[k][2])
				oldest = k
		for k: String in _anim:
			if int(_anim[k][2]) < tick and k != keep_anim and not _anim_in_use(k):
				tick = int(_anim[k][2])
				oldest = k
				is_anim = true
		if oldest.is_empty():
			break
		if is_anim:
			_anim_drop(oldest)
		else:
			_tex_drop_key(oldest)


## The texture memory limit in MB (setting "library_texture_budget_mb", default 384).
func texture_budget_mb() -> int:
	var v: Variant = App.get_setting("library_texture_budget_mb", TEXTURE_BUDGET_MB)
	return int(Store.f(v, TEXTURE_BUDGET_MB)) if v != null else TEXTURE_BUDGET_MB


## Is the picture of `id` in the texture cache, so that request_texture(id, cb, max_side) answers at once?
func is_texture_cached(id: String, max_side: int = 0) -> bool:
	if max_side <= 0 or _tex.has(id):
		return _tex.has(id)
	var it := get_item(id)
	return not it.is_empty() and _tex.has(_tex_key(it, max_side))


## Does anything but the cache still hold the texture `key` (a map node, a preview …)?
func _tex_in_use(key: String) -> bool:
	var t: Texture2D = _tex[key][0]
	return t.get_reference_count() > 2          # the cache's own reference + this variable


## Let go of every cached picture nobody shows any more (Play stopped, the editor left or switched maps). -> bytes.
func drop_unused_textures() -> int:
	var before := _tex_bytes + _anim_bytes
	for k: String in _tex.keys():
		if not _tex_in_use(k):
			_tex_drop_key(k)
	for k: String in _anim.keys():
		if not _anim_in_use(k):
			_anim_drop(k)
	return before - _tex_bytes - _anim_bytes


## The same after the views' nodes are really freed (they go at the end of the frame).
func drop_unused_textures_soon() -> void:
	var tree := get_tree()
	if tree == null:
		return
	await tree.process_frame
	await tree.process_frame
	drop_unused_textures()


## Forget the item's picture in every size (deleted, changed blend …).
func _tex_drop(id: String) -> void:
	_tex_drop_key(id)
	for k: String in _tex.keys():
		if k.begins_with(id + "|"):
			_tex_drop_key(k)


func _tex_drop_key(key: String) -> void:
	if _tex.has(key):
		_tex_bytes -= int(_tex[key][1])
		_tex.erase(key)


func _tex_hit(key: String) -> Texture2D:
	_tex_tick += 1
	_tex[key][2] = _tex_tick
	return _tex[key][0]


## True if the cached texture of `id` was created WITH a mip chain. Decide by this, not by
## `ImageTexture.has_mipmaps()`, which returns false on Godot 4.7.2 even for textures made from an
## image with mipmaps (review-perf P3: MapAssets re-generated mipmaps on every background load).
## Library textures always get mipmaps unless the source is GPU-compressed; false if not cached.
func texture_has_mipmaps(id: String) -> bool:
	return _tex.has(id) and (_tex[id] as Array).size() > 3 and bool(_tex[id][3])


## Bytes currently held by the texture cache (LRU, budget = setting "library_texture_budget_mb"): pictures and the
## frames of animated pictures (request_anim).
func texture_cache_bytes() -> int:
	return _tex_bytes + _anim_bytes


## Synchronous, cached texture (may block on first use for big files). null if not an image.
## Video items return their poster (still frame); play them with VideoPlayback.
## The picture's blend (blend_of) is baked in; an animated picture gives its first frame (request_anim for all).
func get_texture(id: String) -> Texture2D:
	if _tex.has(id):
		return _tex_hit(id)
	var it := get_item(id)
	var path := _image_path(it)
	if path.is_empty():
		return null
	var img := LibImport.load_image(path)
	if img == null:
		return null
	_tex_prepare(img, MAX_TEXTURE_PX, _blend_snapshot(it))
	return _tex_store(id, img)


## From the decoded picture to what the card takes (worker-safe): size, blend, RGBA8 (the card has no RGB8; converted here,
## not during the upload on the main thread), mipmaps.
static func _tex_prepare(img: Image, side: int, blend: Dictionary) -> void:
	LibImport.fit_image(img, side)
	_bake_still(img, blend)
	if img.is_compressed():
		return
	if img.get_format() == Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()


## Asynchronous texture load: decodes on a worker thread, then calls cb.call(texture_or_null) on the main thread.
## Concurrent requests for the same item share one decode. Cache hits call cb immediately.
## max_side: for viewers and previews – a picture whose longer side is at most this (rounded up to TEXTURE_SIDE_STEP) and
##   which is cached beside the full one. The full picture comes instead when it is loaded anyway, so never derive the
##   original size from the texture (texture_scale(id, tex) tells it). 0 = full (at most MAX_TEXTURE_PX).
## high_priority: only for pictures of a visible map – they do not wait for imports and thumbnails, _TEX_HIGH_WORKERS at a
##   time. Also speeds up a load that was asked for without it before.
func request_texture(id: String, cb: Callable, max_side: int = 0, high_priority: bool = false) -> void:
	if _tex.has(id):
		cb.call(_tex_hit(id))
		return
	var it := get_item(id)
	var path := _image_path(it)
	if path.is_empty():
		cb.call(null)
		return
	var key := _tex_key(it, max_side)
	if _tex.has(key):
		cb.call(_tex_hit(key))
		return
	if _tex_wait.has(key):
		(_tex_wait[key] as Array).append(cb)
		if high_priority:
			_tex_hurry(_tex_jobs[key])
		return
	_tex_wait[key] = [cb]
	var job := {"key": key, "id": id, "path": path, "gen": _gen, "blend": _blend_snapshot(it), "high": false, "taken": false}
	_tex_jobs[key] = job
	if high_priority:
		_tex_hurry(job)
	else:
		_spawn(_tex_thread.bind(job), false, "Library texture")


## Queue a load with high priority. It may wait in the low-priority queue as well: whichever task comes first does the work
## (job.taken), the other one does nothing.
func _tex_hurry(job: Dictionary) -> void:
	if bool(job["high"]):
		return
	job["high"] = true
	_tex_high.append(job)
	_tex_pump()


func _tex_pump() -> void:
	while _tex_high_running < _TEX_HIGH_WORKERS and not _tex_high.is_empty():
		_tex_high_running += 1
		_spawn(_tex_high_thread.bind(_tex_high.pop_front()), true, "Library texture")


func _tex_high_thread(job: Dictionary) -> void:
	_tex_thread(job)
	_tex_high_done.call_deferred()


func _tex_high_done() -> void:
	_tex_high_running -= 1
	_tex_pump()


func _tex_thread(job: Dictionary) -> void:
	_tex_mutex.lock()
	var mine := not bool(job["taken"])
	job["taken"] = true
	_tex_mutex.unlock()
	if not mine:
		return
	var img := LibImport.load_image(str(job["path"]))
	if img != null:
		_tex_prepare(img, _tex_side(str(job["key"])), job["blend"])
	_tex_done.call_deferred(job, img)


func _tex_done(job: Dictionary, img: Image) -> void:
	if int(job["gen"]) != _gen:
		return
	var key := str(job["key"])
	var id := str(job["id"])
	var cbs: Array = _tex_wait.get(key, [])
	_tex_wait.erase(key)
	_tex_jobs.erase(key)
	var tex: Texture2D = null
	if _tex.has(key):
		tex = _tex_hit(key)
	elif img != null and has_item(id):       # (also a picture of a style: ArtPacks)
		if ImageBlend.hash_of(job["blend"]) == ImageBlend.hash_of(blend_of(id)):
			tex = _tex_store(key, img)
		else:
			# the blend changed meanwhile (gate A1): every waiting caller – also those who asked after set_blend and
			# joined this load – gets the picture with the CURRENT blend, loaded again
			for cb: Callable in cbs:
				if cb.is_valid():
					request_texture(id, cb, _tex_side(key) if key != id else 0, bool(job["high"]))
			return
	for cb: Callable in cbs:
		if cb.is_valid():
			cb.call(tex)


## The blend record of an item to hand to a worker ({} = normal). Only pictures have one.
func _blend_snapshot(it: Dictionary) -> Dictionary:
	if it.is_empty() or not str(it.get("kind", "")) in ["image", "handout"] or not (it.get("meta") is Dictionary):
		return {}
	return ImageBlend.normalized((it["meta"] as Dictionary).get("blend"))


## Bake a blend into a still (worker-safe). GPU-compressed pictures (DDS / KTX) are left as they are.
static func _bake_still(img: Image, blend: Dictionary) -> void:
	if blend.is_empty() or img == null or img.is_compressed():
		return
	ImageBlend.apply(img, blend)

# ---- blend and animated pictures (anim/)
#
# Blend (per PICTURE): item.meta.blend = {mode, color, tolerance, softness} (ImageBlend; none = normal). It is baked
# into the pixels: get_texture / request_texture / thumbnails / request_anim all show it. set_blend drops the caches.
# Animated picture: kind "image" (or "handout") + item.meta.anim = {file, frames, w, h, duration, loops, source}.
#   item.file      the ORIGINAL file (GIF, APNG, animated WebP; for a video: the WebP made from it)
#   meta.anim.file the canonical animated WebP (AnimWebP; "<file>.anim.webp" next to it, or item.file itself when the
#                  original already is canonical). Missing (packages, import_file, older items): built on a worker.
#   frames / w / h / duration / loops: of the canonical file; source: "gif" | "apng" | "webp" | "video".

## The picture's blend record ({} = normal).
func blend_of(item_id: String) -> Dictionary:
	return _blend_snapshot(get_item(item_id))


## Set a picture's blend (normal / {} removes it): saves meta.blend, drops its textures, frames and thumbnails from
## memory and emits item_changed. Unchanged values do nothing.
func set_blend(item_id: String, blend: Dictionary) -> void:
	if ArtPacks.is_art(item_id):
		return
	var it := get_item(item_id)
	if it.is_empty() or not str(it["kind"]) in ["image", "handout"]:
		return
	var n := ImageBlend.normalized(blend)
	var meta: Dictionary = it["meta"]
	if n.is_empty():
		if not meta.has("blend"):
			return
		meta.erase("blend")
	else:
		if meta.get("blend") is Dictionary and ImageBlend.normalized(meta["blend"]) == n:
			return
		meta["blend"] = n
	_tex_drop(item_id)
	_anim_drop_item(item_id)
	save_item(it)


## Does the item show an animation (meta.anim)? An older animated WebP / APNG imported before animation support is
## sniffed once on a worker: when it turns out animated, item_changed follows and this returns true.
func is_animated(item_id: String) -> bool:
	var it := get_item(item_id)
	if it.is_empty() or not str(it["kind"]) in ["image", "handout"]:
		return false
	if (it["meta"] as Dictionary).get("anim") is Dictionary:
		return true
	_anim_probe(it)
	return false


## Longest side of an animated picture's frames in memory for its category (token / effect 384, portrait 512).
func anim_side_cap(item_id: String) -> int:
	return int(ANIM_SIDE_CAPS.get(str(get_item(item_id).get("category", "")), ANIM_SIDE_DEFAULT))


## The frames of an animated picture at most max_side px (capped by anim_side_cap), blend baked, shared by every
## caller. Cached -> returned at once (cb is not called). Else returns null and cb.call(frames_or_null) follows on
## the main thread (decoded on workers; a missing canonical file is built first). Not animated -> null and
## cb.call(null) on the next idle step. The frames count in the texture budget; entries something still shows
## (a reference to the AnimFrames or one of its textures) are never dropped.
func request_anim(item_id: String, max_side: int, cb: Callable) -> AnimFrames:
	var it := get_item(item_id)
	if it.is_empty() or not is_animated(item_id):
		_anim_reply.call_deferred(cb, null)
		return null
	var side := clampi(max_side, 16, anim_side_cap(item_id))
	var blend := _blend_snapshot(it)
	var key := "%s|%s|%d" % [item_id, ImageBlend.hash_of(blend), side]
	if _anim.has(key):
		_tex_tick += 1
		_anim[key][2] = _tex_tick
		return _anim[key][0]
	if _anim_wait.has(key):
		(_anim_wait[key] as Array).append(cb)
		return null
	var canon := _anim_path(it)
	if canon.is_empty():
		# the canonical file comes first: one build per item (a request during a running build waits for it);
		# a build that failed for this very file is not tried again this session
		if not _ensure_canonical(item_id):
			_anim_reply.call_deferred(cb, null)
			return null
		_anim_wait[key] = [cb]
		(_anim_building[item_id] as Array).append([key, side, blend])
		return null
	_anim_wait[key] = [cb]
	_spawn(_anim_prep.bind(key, item_id, canon, side, blend, _gen), false, "Library animation")
	return null


## Is the animation of `item_id` in memory at this size with its current blend?
func is_anim_cached(item_id: String, max_side: int) -> bool:
	var side := clampi(max_side, 16, anim_side_cap(item_id))
	return _anim.has("%s|%s|%d" % [item_id, ImageBlend.hash_of(blend_of(item_id)), side])


## Bytes held by animation frames (part of texture_cache_bytes()).
func anim_cache_bytes() -> int:
	return _anim_bytes


func _anim_reply(cb: Callable, frames: AnimFrames) -> void:
	if cb.is_valid():
		cb.call(frames)


## Safe relative path of the canonical file ("" if none).
func _anim_rel(it: Dictionary) -> String:
	var anim: Variant = (it.get("meta", {}) as Dictionary).get("anim") if it.get("meta") is Dictionary else null
	if not (anim is Dictionary):
		return ""
	return _payload_rel(str((anim as Dictionary).get("file", "")))


## Absolute path of the canonical file when it exists ("" if not).
func _anim_path(it: Dictionary) -> String:
	var rel := _anim_rel(it)
	if rel.is_empty():
		return ""
	var p := _root.path_join(str(it["collection"])).path_join(rel)
	return p if FileAccess.file_exists(p) else ""


## Where a new canonical file goes: "<file>.anim.webp" next to the original. Deterministic (two builds of the same
## picture write the same file, atomically); a name another item uses as its payload is skipped ("….anim-2.webp").
func _anim_target(it: Dictionary) -> String:
	var rel := _payload_rel(str(it.get("file", "")))
	if rel.is_empty():
		return ""
	var col := str(it["collection"])
	var cand := rel + ".anim.webp"
	var n := 2
	while _file_in_use(col, cand) and n < 50:
		cand = "%s.anim-%d.webp" % [rel, n]
		n += 1
	return _root.path_join(col).path_join(cand)


func _anim_in_use(key: String) -> bool:
	var f: AnimFrames = _anim[key][0]
	if f.get_reference_count() > 2:       # the cache's own reference + this variable
		return true
	for t: Texture2D in f.textures:
		if t.get_reference_count() > 2:   # the frames' array + this variable: anything more is a sprite showing it
			return true
	return false


func _anim_drop(key: String) -> void:
	if _anim.has(key):
		_anim_bytes -= int(_anim[key][1])
		_anim.erase(key)


## Drop every cached size / blend of an item's frames.
func _anim_drop_item(id: String) -> void:
	for k: String in _anim.keys():
		if k.begins_with(id + "|"):
			_anim_drop(k)


## Worker: read and index the canonical file, plan the frames.
func _anim_prep(key: String, id: String, canon: String, side: int, blend: Dictionary, gen: int) -> void:
	var bytes := FileAccess.get_file_as_bytes(canon)
	var ix := AnimWebP.index(bytes)
	if not AnimWebP.is_canonical(ix):
		call_deferred("_anim_failed", key, gen)
		return
	var plan := AnimBuild.plan(ix, side)
	call_deferred("_anim_prepped", key, id, gen, bytes, ix, plan, blend)


func _anim_failed(key: String, gen: int) -> void:
	if gen != _gen:
		return
	var cbs: Array = _anim_wait.get(key, [])
	_anim_wait.erase(key)
	_anim_jobs.erase(key)
	for cb: Callable in cbs:
		if cb.is_valid():
			cb.call(null)


func _anim_prepped(key: String, id: String, gen: int, bytes: PackedByteArray, ix: Dictionary, plan: Dictionary, blend: Dictionary) -> void:
	if gen != _gen:
		return
	var n := int(plan["n"])
	if n <= 0:
		_anim_failed(key, gen)
		return
	var parts := clampi(ceili(n / 12.0), 1, _ANIM_PARTS_MAX)
	var images: Array = []
	images.resize(n)
	_anim_jobs[key] = {"parts": parts, "done": 0, "images": images, "plan": plan, "id": id, "bh": ImageBlend.hash_of(blend)}
	for k in parts:
		_spawn(_anim_part.bind(key, gen, bytes, ix, plan, blend, k, parts), false, "Library animation frames")


func _anim_part(key: String, gen: int, bytes: PackedByteArray, ix: Dictionary, plan: Dictionary, blend: Dictionary, part: int, parts: int) -> void:
	var got := AnimBuild.load_frames(bytes, ix, plan, blend, part, parts)
	call_deferred("_anim_part_done", key, gen, got)


func _anim_part_done(key: String, gen: int, got: Array) -> void:
	if gen != _gen or not _anim_jobs.has(key):
		return
	var job: Dictionary = _anim_jobs[key]
	var images: Array = job["images"]
	for e: Array in got:
		# gate A1: textures are made as each part arrives (the upload is spread over the parts, and the decoded
		# images are let go at once instead of all of them being held until the last part)
		images[int(e[0])] = ImageTexture.create_from_image(e[1]) if e[1] is Image else null
	job["done"] = int(job["done"]) + 1
	if int(job["done"]) < int(job["parts"]):
		return
	_anim_jobs.erase(key)
	var textures: Array[Texture2D] = []
	for tex: Variant in images:
		if not (tex is Texture2D):
			_anim_failed(key, gen)
			return
		textures.append(tex)
	var frames := AnimFrames.new()
	frames.setup(textures, (job["plan"] as Dictionary)["delays"])
	var id := str(job["id"])
	# a blend changed meanwhile: the callers still get what they asked for, but it is not kept
	if _items.has(id) and str(job["bh"]) == ImageBlend.hash_of(blend_of(id)):
		_anim_drop(key)
		_tex_tick += 1
		_anim[key] = [frames, frames.bytes, _tex_tick]
		_anim_bytes += frames.bytes
		_evict_budget("", key)
	var cbs: Array = _anim_wait.get(key, [])
	_anim_wait.erase(key)
	for cb: Callable in cbs:
		if cb.is_valid():
			cb.call(frames)


## Record a freshly built canonical file in the item (no item_changed: the picture looks the same).
## false: the item is gone or lives elsewhere now (the file is not recorded).
func _canon_store(id: String, built: Dictionary, canon_abs: String) -> bool:
	if not _items.has(id):
		return false
	var it: Dictionary = _items[id]
	var col_dir := _root.path_join(str(it["collection"]))
	if not canon_abs.begins_with(col_dir + "/"):
		return false
	var meta: Dictionary = it["meta"]
	var anim: Dictionary = (meta["anim"] as Dictionary).duplicate() if meta.get("anim") is Dictionary else {}
	var facts: Dictionary = built.get("anim", {})
	for k in ["frames", "w", "h", "duration", "loops"]:
		if facts.has(k):
			anim[k] = facts[k]
	if not anim.has("source"):
		anim["source"] = str(facts.get("source", ""))
	anim["file"] = canon_abs.substr(col_dir.length() + 1)
	meta["anim"] = anim
	_mark_dirty(str(it["collection"]))
	return true


## Build the canonical file of an animated item on a worker unless it exists. true: a build runs for it now (just
## started or already running). A build that failed for the item's current original is not started again.
func _ensure_canonical(id: String) -> bool:
	if _anim_building.has(id):
		return true
	var it := get_item(id)
	if it.is_empty() or not _anim_path(it).is_empty():
		return false
	var src := file_path(id)
	var target := _anim_target(it)
	if src.is_empty() or target.is_empty() or not FileAccess.file_exists(src):
		return false
	if str(_anim_build_failed.get(id, "")) == _anim_src_sig(src):
		return false
	_anim_building[id] = []
	_spawn(_canon_thread.bind(id, src, target, _gen), false, "Library animation file")
	return true


## Identity of an original file for _anim_build_failed (path + modification time).
static func _anim_src_sig(path: String) -> String:
	return "%s|%d" % [path, FileAccess.get_modified_time(path)]


func _canon_thread(id: String, src: String, target: String, gen: int) -> void:
	var built := AnimBuild.build_canonical(src, target)
	call_deferred("_canon_done", id, built, src, target, gen)


func _canon_done(id: String, built: Dictionary, src: String, target: String, gen: int) -> void:
	if gen != _gen:
		return
	var waiting: Array = _anim_building.get(id, [])
	_anim_building.erase(id)
	if bool(built.get("ok", false)):
		_anim_build_failed.erase(id)
		var same := bool(built.get("same", false))
		if not _canon_store(id, built, src if same else target) and not same:
			_canon_orphan(target)       # the item was deleted (or moved) while its file was built
	elif _items.has(id):
		_anim_build_failed[id] = _anim_src_sig(src)
	var canon := _anim_path(get_item(id))
	for w: Array in waiting:
		if canon.is_empty():
			_anim_failed(str(w[0]), gen)
		else:
			_spawn(_anim_prep.bind(str(w[0]), id, canon, int(w[1]), w[2] as Dictionary, gen), false, "Library animation")


## A canonical file written for an item that no longer exists there: removed unless an item of its collection uses
## it (as payload or canonical file) or may build it itself (an item with the same original name: it would write
## the same "<file>.anim.webp" again).
func _canon_orphan(canon_abs: String) -> void:
	if not canon_abs.begins_with(_root + "/") or not FileAccess.file_exists(canon_abs):
		return
	var rest := canon_abs.substr(_root.length() + 1)
	var slash := rest.find("/")
	if slash <= 0:
		return
	var col := rest.left(slash)
	var rel := rest.substr(slash + 1)
	for oid: String in _by_col.get(col, {}):
		var o: Dictionary = _items[oid]
		var f := str(o["file"])
		if f == rel or _anim_rel(o) == rel or (not f.is_empty() and rel.begins_with(f + ".anim")):
			return
	DirAccess.remove_absolute(canon_abs)


## An item without meta.anim whose file may be animated (WebP / PNG / GIF), imported before animation support:
## sniffed once per session on a worker.
func _anim_probe(it: Dictionary) -> void:
	var id := str(it["id"])
	if _anim_probed.has(id) or not str(it["file"]).get_extension().to_lower() in ["webp", "png", "apng", "gif"]:
		return
	_anim_probed[id] = true
	var path := file_path(id)
	if path.is_empty():
		return
	_spawn(_anim_probe_thread.bind(id, path, _gen), false, "Library animation sniff")


func _anim_probe_thread(id: String, path: String, gen: int) -> void:
	var facts := {}
	if not AnimDecode.format_of(LibImport._file_head(path, 65536)).is_empty():
		facts = AnimDecode.info(FileAccess.get_file_as_bytes(path))
	call_deferred("_anim_probe_done", id, facts, gen)


func _anim_probe_done(id: String, facts: Dictionary, gen: int) -> void:
	if gen != _gen or facts.is_empty() or not _items.has(id):
		return
	var it: Dictionary = _items[id]
	var meta: Dictionary = it["meta"]
	if meta.get("anim") is Dictionary:
		return
	meta["anim"] = LibImport.anim_meta(facts)
	_tex_drop(id)
	_mark_dirty(str(it["collection"]))
	item_changed.emit(id)
	_ensure_canonical(id)

# ---- thumbnails

static func thumb_bucket(size: int) -> int:
	for b in THUMB_BUCKETS:
		if size <= b:
			return b
	return THUMB_BUCKETS[THUMB_BUCKETS.size() - 1]


## Disk cache file of an image item's thumbnail for a requested size ("" for non-image items).
func thumb_cache_path(id: String, size: int = 128) -> String:
	var it := get_item(id)
	if _thumb_src(it).is_empty():
		return ""
	var key := _thumb_key(it, thumb_bucket(size))
	return App.cache_dir("thumbs").path_join(key.left(2)).path_join(key + ".webp")


func _thumb_key(it: Dictionary, bucket: int) -> String:
	var meta: Dictionary = it["meta"]
	var h := str(meta.get("hash", ""))
	if str(it["kind"]) == "map":
		h = (str(it["collection"]) + "/" + str(meta.get("thumb_file", "")) + "#" + str(meta.get("thumb_stamp", ""))).md5_text()
	elif h.is_empty():
		h = (str(it["collection"]) + "/" + str(it["file"])).md5_text()
	elif h.contains(":"):
		h = h.md5_text()        # "<sha256>:anim" (animated picture made from a video): not the video map's key
	var bh := ImageBlend.hash_of(meta.get("blend")) if str(it["kind"]) in ["image", "handout"] else ""
	if not bh.is_empty():
		return "%s-%s_%d" % [h.left(24), bh, bucket]      # the thumbnail shows the picture's blend
	return "%s_%d" % [h.left(24), bucket]


## Asynchronous thumbnail (disk cached). cb.call(texture_or_null). Works for every kind (maps/composites
## get a rendered or representative thumbnail, sounds an icon). Cache hits call cb immediately;
## under heavy scrolling old queued requests are dropped (cb gets null — just ask again when visible).
## Order: the newest frame first, within one frame in the order of the calls: ask for the visible rows first.
func request_thumbnail(id: String, cb: Callable, size: int = 128) -> void:
	var it := get_item(id)
	if it.is_empty():
		cb.call(null)
		return
	var bucket := thumb_bucket(size)
	var src := _thumb_src(it)
	if src.is_empty():
		if str(it["kind"]) == "map":
			_lazy_map_thumb(it)
		if str(it["kind"]) == "light":
			cb.call(_light_thumb(it))
			return
		if str(it["kind"]) == "video":
			_request_poster(id)
		var ref := str((it["meta"] as Dictionary).get("thumb_asset", ""))
		if not ref.is_empty() and ref != id and not _image_path(get_item(ref)).is_empty():
			request_thumbnail(ref, cb, size)
		else:
			cb.call(kind_icon(it))
		return
	var key := _thumb_key(it, bucket)
	if _thumb_mem.has(key):
		_tex_tick += 1
		_thumb_mem[key][2] = _tex_tick
		cb.call(_thumb_mem[key][0])
		return
	if _thumb_failed.has(key):
		var fail: Array = _thumb_failed[key]
		if int(fail[0]) >= _THUMB_RETRIES or Time.get_ticks_msec() - int(fail[1]) < _THUMB_RETRY_MS:
			cb.call(kind_icon(it))
			return
	if _thumb_wait.has(key):
		(_thumb_wait[key] as Array).append(cb)
		if _thumb_jobs.has(key):
			_thumb_enqueue(_thumb_jobs[key])      # looked at again: it moves up
		return
	_thumb_wait[key] = [cb]
	var meta: Dictionary = it["meta"]
	var small := maxi(Store.i(meta.get("w", 0)), Store.i(meta.get("h", 0)))
	_thumb_enqueue({
		"key": key, "src": src, "bucket": bucket,
		"cache": App.cache_dir("thumbs").path_join(key.left(2)).path_join(key + ".webp"),
		"direct": small > 0 and small <= bucket and src.get_extension().to_lower() != "svg",
		"blend": _blend_snapshot(it),
	})
	while _thumb_jobs.size() > _THUMB_QUEUE_MAX:
		var old := _thumb_drop()
		if old.is_empty():
			break
		var cbs: Array = _thumb_wait.get(old["key"], [])
		_thumb_wait.erase(old["key"])
		for c: Callable in cbs:
			if c.is_valid():
				c.call(null)
	_thumb_pump()


# ---- drawn map thumbnails (docs/<id>.thumb.webp)

## Absolute path of a map's rendered thumbnail file ("" if it has none yet).
func map_thumbnail_path(id: String) -> String:
	var it := get_item(id)
	return _thumb_src(it) if not it.is_empty() and str(it["kind"]) == "map" else ""


## Hand over an exact thumbnail of a map (e.g. rendered by the map editor's export viewport). Call it
## AFTER save_doc(): it cancels the library's own approximate render of that save. The image is
## shrunk to 512 px and written on a worker; lists update through item_changed. False if `id` is
## not a map or the image is empty.
func set_map_thumbnail(id: String, img: Image) -> bool:
	var it := get_item(id)
	if it.is_empty() or str(it["kind"]) != "map" or img == null or img.is_empty():
		return false
	_map_thumb_pending.erase(id)
	var rev := int(_map_thumb_rev.get(id, 0)) + 1
	_map_thumb_rev[id] = rev
	var copy := img.duplicate() as Image
	_spawn(_map_thumb_thread.bind(id, rev, {}, copy, _map_thumb_file(it), _gen), false, "Library map thumbnail")
	return true


## Render the approximate thumbnail of a map now (asynchronous; LibMapThumb). Normally automatic.
func refresh_map_thumbnail(id: String) -> void:
	_map_thumb_pending.erase(id)
	_render_map_thumb(id)


func _map_thumb_file(it: Dictionary) -> String:
	return _root.path_join(str(it["collection"])).path_join("docs").path_join(str(it["id"]) + ".thumb.webp")


func _queue_map_thumb(id: String) -> void:
	_map_thumb_pending[id] = true
	if _map_thumb_timer != null and _map_thumb_timer.is_inside_tree():
		_map_thumb_timer.start()


func _map_thumb_flush() -> void:
	var ids := _map_thumb_pending.keys()
	_map_thumb_pending.clear()
	for id: String in ids:
		_render_map_thumb(id)


## A map without a thumbnail file was asked for its thumbnail: render it once per session.
func _lazy_map_thumb(it: Dictionary) -> void:
	var id := str(it["id"])
	if _map_thumb_tried.has(id) or _map_thumb_pending.has(id):
		return
	_map_thumb_tried[id] = true
	if not str((it["meta"] as Dictionary).get("thumb_asset", "")).is_empty():
		return                          # maps with a background image use that image
	_render_map_thumb(id)


func _render_map_thumb(id: String) -> void:
	var it := get_item(id)
	if it.is_empty() or str(it["kind"]) != "map":
		return
	var meta: Dictionary = it["meta"]
	if not str(meta.get("thumb_asset", "")).is_empty() and str(meta.get("thumb_src", "")) != "auto":
		return                          # it has a background picture (_meta_from_doc) and no drawn one to drop
	var doc := load_doc(id)
	if doc.is_empty():
		return
	var images: Variant = doc.get("images", [])
	if images is Array and not (images as Array).is_empty():
		# background image maps: their image is the thumbnail; drop an outdated drawn one
		if str(meta.get("thumb_src", "")) == "auto" and not str(meta.get("thumb_file", "")).is_empty():
			_thumb_file_drop(str(it["collection"]), id)
			meta.erase("thumb_file")
			meta.erase("thumb_src")
			_mark_dirty(str(it["collection"]))
			item_changed.emit(id)
		return
	var script: Script = load(_MAP_THUMB_SCRIPT)
	if script == null:
		return
	var ctx: Dictionary = script.call("prepare", self, doc, true)
	ctx["script"] = script
	var rev := int(_map_thumb_rev.get(id, 0)) + 1
	_map_thumb_rev[id] = rev
	_spawn(_map_thumb_thread.bind(id, rev, ctx, null, _map_thumb_file(it), _gen), false, "Library map thumbnail")


## Worker: render (ctx given) or shrink a handed-over image, write "<out>.<rev>.tmp".
func _map_thumb_thread(id: String, rev: int, ctx: Dictionary, given: Image, out: String, gen: int) -> void:
	var img: Image = given
	if img == null and ctx.has("script"):
		img = (ctx["script"] as Script).call("render", ctx)
	var tmp := ""
	if img != null and not img.is_empty():
		if img.is_compressed():
			img.decompress()
		if img.get_format() != Image.FORMAT_RGBA8:
			img.convert(Image.FORMAT_RGBA8)
		LibImport.fit_image(img, THUMB_BUCKETS[THUMB_BUCKETS.size() - 1])
		Store.ensure_dir(out.get_base_dir())
		tmp = "%s.%d.tmp" % [out, rev]
		if img.save_webp(tmp, true, 0.9) != OK:
			DirAccess.remove_absolute(tmp)
			tmp = ""
	call_deferred("_map_thumb_done", id, rev, tmp, out, given != null, gen)


func _map_thumb_done(id: String, rev: int, tmp: String, out: String, exact: bool, gen: int) -> void:
	if tmp.is_empty():
		return
	if gen != _gen or rev != int(_map_thumb_rev.get(id, 0)) or not _items.has(id):
		DirAccess.remove_absolute(tmp)
		return
	if DirAccess.rename_absolute(tmp, out) != OK:
		DirAccess.remove_absolute(tmp)
		return
	var it: Dictionary = _items[id]
	var col_dir := _root.path_join(str(it["collection"]))
	if not out.begins_with(col_dir + "/"):
		return
	var meta: Dictionary = it["meta"]
	if not str(meta.get("thumb_stamp", "")).is_empty():        # the small files of the picture it replaces
		for b in THUMB_BUCKETS:
			DirAccess.remove_absolute(thumb_cache_path(id, b))
	meta["thumb_file"] = out.substr(col_dir.length() + 1)
	meta["thumb_src"] = "editor" if exact else "auto"
	meta["thumb_stamp"] = "%d-%d" % [Time.get_unix_time_from_system(), rev]
	_mark_dirty(str(it["collection"]))
	item_changed.emit(id)


# ---- grid detection of map pictures (wave 8, KEY mapgap; LibGridDetect)
#
# meta.grid_px       picture px per cell                     meta.grid_origin  [x, y] a grid line crossing (picture px)
# meta.grid_source   "file" (file name / pack / entered) | "detected" (image analysis) | "estimated" (size guess)
# meta.grid_confidence 0..1 of the detection                 meta.grid_detect_v LibGridDetect.VERSION (cache marker)
# meta.grid_guess    legacy flag, true whenever the value is not known (estimated or "please check")
# MapProps.grid_status(item) reads this for the UI and the editor / Play.

## True if a picture should get (or still needs) a grid detection: map pictures / video maps whose cell size
## was not declared by the file or entered by the user, and that were not analysed by this version yet.
func _wants_grid_detection(it: Dictionary) -> bool:
	var kind := str(it.get("kind", ""))
	if not (kind == "image" and str(it.get("category", "")) == "map_image") and kind != "video":
		return false
	var meta: Dictionary = it.get("meta", {}) if it.get("meta") is Dictionary else {}
	if MapProps.grid_status(it)["state"] == "file":
		return false
	if MapFit.has_align(it):
		return false   # wave 11 (fitcore): a user alignment record is never analysed over
	return Store.i(meta.get("grid_detect_v", 0)) != LibGridDetect.VERSION


## Number of grid detections queued or running.
func grid_detection_pending() -> int:
	return _grid_wait.size()


## True if the item is a map picture / video map whose grid was not declared and not analysed yet (a request
## would start a detection). Public for the editor ("detecting the grid …").
func needs_grid_detection(id: String) -> bool:
	var it := get_item(id)
	return not it.is_empty() and _wants_grid_detection(it)


## True while a detection of the item is queued or running.
func is_detecting_grid(id: String) -> bool:
	return _grid_wait.has(id)


## mapgap-fix r2: why the last grid detection request of an item could not analyse anything (nothing is cached, so
## needs_grid_detection() stays true): "no_picture" (missing file, video map without a poster yet), "unreadable"
## (the file cannot be decoded); "" = none / not tried. The library detail says so instead of "detecting …".
func grid_detection_problem(id: String) -> String:
	if _grid_wait.has(id):
		return ""
	return str(_grid_problem.get(id, ""))


## Detect the grid of a map picture on a worker (cached in item.meta, see above). `cb(id, meta)` is called on the
## main thread when the result is there (at once if it is cached or the item has nothing to analyse). Never blocks.
## A cell size from the file name / pack / user input is never overwritten.
func request_grid_detection(id: String, cb: Callable = Callable()) -> void:
	var it := get_item(id)
	if it.is_empty() or not _wants_grid_detection(it):
		if cb.is_valid():
			cb.call(id, (it.get("meta", {}) as Dictionary) if not it.is_empty() else {})
		return
	if _grid_wait.has(id):
		if cb.is_valid():
			(_grid_wait[id] as Array).append(cb)
			# someone waits for it now (detail pane, map background): move it to the front of the queue
			var qi := _grid_queue.find(id)
			if qi > 0:
				_grid_queue.remove_at(qi)
				_grid_queue.push_front(id)
		return
	_grid_wait[id] = [cb] if cb.is_valid() else []
	if cb.is_valid():
		_grid_queue.push_front(id)
	else:
		_grid_queue.append(id)
	_grid_pump()


func _grid_pump() -> void:
	while _grid_running < _GRID_WORKERS and not _grid_queue.is_empty():
		var id: String = _grid_queue.pop_front()
		var it := get_item(id)
		var path := _image_path(it)
		if path.is_empty():
			# nothing to analyse (missing file, video without a poster yet): answer without caching
			_grid_problem[id] = "no_picture"
			_grid_finish(id, {})
			continue
		var w := Store.f((it["meta"] as Dictionary).get("w", 0.0))
		_grid_running += 1
		_spawn(_grid_thread.bind(id, path, w, _gen), false, "Grid detection")


func _grid_thread(id: String, path: String, meta_w: float, gen: int) -> void:
	var img := LibImport.load_image(path)
	var res: Dictionary = {"ok": false}
	if img != null and not img.is_empty():
		res = LibGridDetect.detect(img)
		# a video poster may be smaller than the video: picture px are the item's meta.w units
		if meta_w > 0.0 and img.get_width() > 0 and absf(meta_w - img.get_width()) > 1.0 and bool(res.get("ok", false)):
			var k := meta_w / img.get_width()
			res["px"] = float(res["px"]) * k
			res["origin"] = (res["origin"] as Vector2) * k
	res["read"] = img != null
	call_deferred("_grid_done", id, res, gen)


func _grid_done(id: String, res: Dictionary, gen: int) -> void:
	if gen != _gen:
		return
	_grid_running = maxi(0, _grid_running - 1)
	var it := get_item(id)
	if not it.is_empty() and not bool(res.get("read", false)):
		_grid_problem[id] = "unreadable"
	if not it.is_empty() and bool(res.get("read", false)) and _wants_grid_detection(it):
		_grid_problem.erase(id)
		apply_grid_detection(it, res)
		save_item(it)
	_grid_finish(id, it.get("meta", {}) if not it.is_empty() else {})
	_grid_pump()


func _grid_finish(id: String, meta: Dictionary) -> void:
	var cbs: Array = _grid_wait.get(id, [])
	_grid_wait.erase(id)
	for cb: Callable in cbs:
		if cb.is_valid():
			cb.call(id, meta)


## Write a LibGridDetect result into item.meta (pure on the dictionary; the caller saves). Confident and
## "please check" detections replace an estimate; a weak one keeps the estimate (or offers its period as one).
static func apply_grid_detection(it: Dictionary, res: Dictionary) -> void:
	var meta: Dictionary = it["meta"]
	meta["grid_detect_v"] = LibGridDetect.VERSION
	if MapFit.has_align(it):
		return   # wave 11 (fitcore): detection NEVER overwrites a user alignment (meta.align + its synced grid keys)
	var conf := float(res.get("confidence", 0.0)) if bool(res.get("ok", false)) else 0.0
	meta["grid_confidence"] = snappedf(conf, 0.001)
	# mapgap-fix: why a result is not certain ("tiles", "small", "stagger" = a floor pattern; see LibGridDetect)
	var note := str(res.get("note", "")) if bool(res.get("ok", false)) else ""
	if note.is_empty():
		meta.erase("grid_note")
	else:
		meta["grid_note"] = note
	# wave 11 (fitcore): a reliable meta.grid_type (MapProps.item_grid_type): a recognised hex, or a square grid found
	# with at least medium confidence; nothing for a weak / failed analysis (the detector never runs on user values)
	meta.erase("grid_type")
	if note in ["hex_h", "hex_v"] and bool(res.get("ok", false)):
		meta["grid_type"] = note
	elif bool(res.get("ok", false)) and conf >= LibGridDetect.MEDIUM:
		meta["grid_type"] = "square"
	if bool(res.get("ok", false)) and conf >= LibGridDetect.MEDIUM:
		var o: Vector2 = res["origin"]
		meta["grid_px"] = snappedf(float(res["px"]), 0.01)
		meta["grid_origin"] = [snappedf(o.x, 0.01), snappedf(o.y, 0.01)]
		meta["grid_source"] = "detected"
		if conf >= LibGridDetect.HIGH:
			meta.erase("grid_guess")
		else:
			meta["grid_guess"] = true
		return
	# mapgap-fix r2: a recognised hex grid (note hex_h / hex_v, px = hex size, origin = lattice offset) is a better
	# estimate than the importer's size guess: it replaces it (still "estimated" – a square grid is never applied)
	var hex := note.begins_with("hex") and bool(res.get("ok", false)) and float(res.get("px", 0.0)) >= 8.0
	if (hex or Store.f(meta.get("grid_px", 0.0)) < 8.0) and bool(res.get("ok", false)) and float(res.get("px", 0.0)) >= 8.0:
		meta["grid_px"] = snappedf(float(res["px"]), 0.01)
		var o2: Vector2 = res["origin"]
		meta["grid_origin"] = [snappedf(o2.x, 0.01), snappedf(o2.y, 0.01)]
	if Store.f(meta.get("grid_px", 0.0)) >= 8.0:
		meta["grid_source"] = "estimated"
		meta["grid_guess"] = true


func _thumb_file_drop(col: String, id: String) -> void:
	var p := _root.path_join(col).path_join("docs").path_join(id + ".thumb.webp")
	if FileAccess.file_exists(p):
		DirAccess.remove_absolute(p)


## Painted layers stored next to a map doc ("<doc>.terrain.png", ".cave.png", ".fog.png", mapgap (wave 8): and
## those of every level "<doc>.terrain.<level>.png" …) plus the files the doc's levels reference. Trashed with
## the map unless another map doc still uses them (copies made before wave 5 shared the files of their original).
## mapgap-fix: `maps` = [{col, id, refs (_doc_mask_refs of its doc)}] of ALL maps deleted in one delete_items call (already out of the index).
## The other maps are checked once per call, not once per deleted map, and through _doc_mask_refs (a cached,
## regex-based scan of the doc text – no JSON parse, re-read only when a doc changed): deleting 30 of 300 painted
## maps no longer parses 9000 docs on the main thread.
func _trash_map_sidecars_batch(maps: Array) -> void:
	var listing := {}     # docs dir -> its file names (listed once per call)
	var cands := {}
	for m: Dictionary in maps:
		var docs_dir := _root.path_join(str(m["col"])).path_join("docs")
		if not listing.has(docs_dir):
			listing[docs_dir] = DirAccess.get_files_at(docs_dir) if DirAccess.dir_exists_absolute(docs_dir) else PackedStringArray()
		var id := str(m["id"])
		for key: String in ["terrain", "cave", "fog"]:
			var stem := id + "." + key + "."
			for f: String in listing[docs_dir]:
				if f == id + "." + key + ".png" or (f.begins_with(stem) and f.ends_with(".png")):
					cands[docs_dir.path_join(f)] = true
		for p: String in m["refs"]:
			if p.begins_with(_root + "/"):
				cands[p] = true
	var existing := {}
	for p: String in cands:
		if FileAccess.file_exists(p):
			existing[p] = true
	if existing.is_empty():
		return
	for other: String in _by_kind.get("map", {}):
		for r in _doc_mask_refs(doc_path(other)):
			existing.erase(r)
		if existing.is_empty():
			return
	for p: String in existing:
		_trash(p)


## Absolute paths of the PNG files a map doc names in a "file" field: in a map doc only the terrain / cave masks of
## its levels have one (Model.terrain / Model.cave), so this equals map_mask_entries() without parsing the JSON.
## Cached per doc path, re-read when the file's modification time changes or Library.save_doc wrote it.
func _doc_mask_refs(path: String) -> PackedStringArray:
	if path.is_empty() or not FileAccess.file_exists(path):
		return PackedStringArray()
	var t := FileAccess.get_modified_time(path)
	var c: Variant = _mask_ref_cache.get(path)
	if c is Dictionary and int((c as Dictionary)["t"]) == t:
		return (c as Dictionary)["refs"]
	if _file_re == null:
		_file_re = _mask_file_regex()
	var refs := _scan_mask_refs(path, _file_re)
	_mask_ref_cache[path] = {"t": t, "refs": refs}
	return refs


static func _mask_file_regex() -> RegEx:
	return RegEx.create_from_string("\"file\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*\\.png)\"")


## Thread-safe part of _doc_mask_refs (own RegEx per thread).
static func _scan_mask_refs(path: String, re: RegEx) -> PackedStringArray:
	var refs := PackedStringArray()
	for m in re.search_all(FileAccess.get_file_as_string(path)):
		var raw: Variant = JSON.parse_string("\"" + m.get_string(1) + "\"")
		var p := _mask_abs({"file": str(raw) if raw is String else m.get_string(1)})
		if not p.is_empty() and not refs.has(p):
			refs.append(p)
	return refs


## mapgap-fix: fill the mask-reference cache of all map docs on a worker (low priority, once after loading), so
## even the first delete of a session does not read every map doc on the main thread.
func _warm_mask_refs() -> void:
	var paths := PackedStringArray()
	for id: String in _by_kind.get("map", {}):
		var p := doc_path(id)
		if not p.is_empty() and not _mask_ref_cache.has(p):
			paths.append(p)
	if paths.is_empty():
		return
	var gen := _gen
	_spawn(func() -> void:
		var re := _mask_file_regex()
		var out := {}
		for p in paths:
			if FileAccess.file_exists(p):
				var t := FileAccess.get_modified_time(p)
				out[p] = {"t": t, "refs": _scan_mask_refs(p, re)}
		_merge_mask_refs.call_deferred(gen, out), false, "library mask refs")


func _merge_mask_refs(gen: int, found: Dictionary) -> void:
	if gen != _gen:
		return
	for p: String in found:
		# a doc saved meanwhile is read again when needed
		if not _mask_ref_cache.has(p) and FileAccess.get_modified_time(p) == int((found[p] as Dictionary)["t"]):
			_mask_ref_cache[p] = found[p]


## Absolute path of doc.terrain.file / doc.cave.file ("" if none).
static func _mask_abs(st: Variant) -> String:
	if not (st is Dictionary):
		return ""
	var file := str(st.get("file", ""))
	if file.is_empty():
		return ""
	return (file if file.is_absolute_path() else App.ws(file)).simplify_path()


## Video without a stored poster (e.g. created by another module): extract the first frame once
## on a worker; `item_changed` then makes lists ask for the thumbnail again.
func _request_poster(id: String) -> void:
	if _poster_tried.has(id):
		return
	_poster_tried[id] = true
	var path := file_path(id)
	if path.is_empty() or not FileAccess.file_exists(path):
		return
	_spawn(_poster_thread.bind(id, path, _gen), false, "Library video poster")


func _poster_thread(id: String, path: String, gen: int) -> void:
	var img: Image = VideoTools.poster(path)
	var out := ""
	if img != null and not img.is_empty():
		out = path.get_basename() + ".poster.webp"
		if img.save_webp(out, true, 0.85) != OK:
			out = ""
	call_deferred("_poster_done", id, out, img.get_size() if img != null else Vector2i.ZERO, gen)


func _poster_done(id: String, path: String, size: Vector2i, gen: int) -> void:
	if gen != _gen or path.is_empty() or not _items.has(id):
		return
	var it: Dictionary = _items[id]
	var col_dir := _root.path_join(str(it["collection"]))
	if not path.begins_with(col_dir + "/"):
		return
	var meta: Dictionary = it["meta"]
	meta["poster"] = path.substr(col_dir.length() + 1)
	if Store.i(meta.get("w", 0)) <= 0 and size.x > 0:
		meta["w"] = size.x
		meta["h"] = size.y
	_mark_dirty(str(it["collection"]))
	item_changed.emit(id)


func _thumb_pump() -> void:
	while _thumb_running < _THUMB_WORKERS and not _thumb_jobs.is_empty():
		var job := _thumb_take()
		if job.is_empty():
			return
		_thumb_running += 1
		_spawn(_thumb_thread.bind(job, _gen), false, "Library thumbnail")


## Put a thumbnail job into the batch of this frame. A job that waits in an older batch moves here (its old place is skipped:
## job.at no longer names that batch).
func _thumb_enqueue(job: Dictionary) -> void:
	var now := Engine.get_process_frames()
	if int(job.get("at", -1)) == now:
		return
	if _thumb_queue.is_empty() or int(_thumb_queue.back()["at"]) != now:
		_thumb_queue.append({"at": now, "jobs": [], "next": 0})
	job["at"] = now
	(_thumb_queue.back()["jobs"] as Array).append(job)
	_thumb_jobs[job["key"]] = job


## The next job: the newest batch (what the user looks at now) from its beginning – a list asks from top to bottom.
func _thumb_take() -> Dictionary:
	while not _thumb_queue.is_empty():
		var b: Dictionary = _thumb_queue.back()
		var jobs: Array = b["jobs"]
		while int(b["next"]) < jobs.size():
			var job: Dictionary = jobs[b["next"]]
			b["next"] += 1
			if int(job["at"]) == int(b["at"]):
				_thumb_jobs.erase(job["key"])
				if _thumb_jobs.is_empty():
					_thumb_queue.clear()
				return job
		_thumb_queue.pop_back()
	return {}


## The job to give up when too many wait: the last of the oldest batch.
func _thumb_drop() -> Dictionary:
	while not _thumb_queue.is_empty():
		var b: Dictionary = _thumb_queue.front()
		var jobs: Array = b["jobs"]
		while jobs.size() > int(b["next"]):
			var job: Dictionary = jobs.pop_back()
			if int(job["at"]) == int(b["at"]):
				_thumb_jobs.erase(job["key"])
				return job
		_thumb_queue.pop_front()
	return {}


## Worker: load the cached thumbnail or build (and cache) it. Pure Image work, no GPU.
func _thumb_thread(job: Dictionary, gen: int) -> void:
	var img := make_thumbnail_image(str(job["src"]), str(job["cache"]), int(job["bucket"]), bool(job["direct"]), job.get("blend", {}))
	call_deferred("_thumb_done", str(job["key"]), img, gen)


## Thumbnail image for a source file: read from `cache_path` if present, else decode + shrink the
## source and write the cache (webp). `direct` = source is already small, skip the cache. Thread-safe.
## Decoding a big source (4k-8k maps) is the expensive part, so one decode fills the cache files of
## ALL buckets ("…_128.webp", "…_256.webp", "…_512.webp"): changing the preview size afterwards only
## reads small files. A smaller bucket is also derived from a bigger cached one when that exists.
## blend: the picture's blend record (Library.blend_of), baked into the thumbnail (cache files of a blended picture
## have their own key, see _thumb_key).
static func make_thumbnail_image(src: String, cache_path: String, bucket: int, direct: bool = false, blend: Dictionary = {}) -> Image:
	var img: Image = null
	if not direct and FileAccess.file_exists(cache_path):
		img = Image.load_from_file(cache_path)
		if img != null and not img.is_empty():
			return img
	var suffix := "_%d.webp" % bucket
	var siblings := not direct and cache_path.ends_with(suffix)
	if siblings:
		for b in THUMB_BUCKETS:             # smallest bigger bucket that is cached already
			var bigger := cache_path.trim_suffix(suffix) + "_%d.webp" % b
			if b > bucket and FileAccess.file_exists(bigger):
				img = Image.load_from_file(bigger)
				if img != null and not img.is_empty():
					LibImport.make_thumb(img, bucket)
					_save_thumb(img, cache_path)
					return img
	img = LibImport.load_image(src)
	if img == null:
		return null
	if direct:
		LibImport.make_thumb(img, bucket)
		_bake_still(img, blend)
		return img
	if not siblings:
		LibImport.make_thumb(img, bucket)
		_bake_still(img, blend)
		_save_thumb(img, cache_path)
		return img
	var out: Image = null
	var longest := maxi(img.get_width(), img.get_height())
	var baked := blend.is_empty()
	for i in range(THUMB_BUCKETS.size() - 1, -1, -1):       # big to small, each from the previous one
		var b := THUMB_BUCKETS[i]
		if b != bucket and (b < bucket or longest <= b):    # only the bigger buckets the source really fills:
			continue                                        # smaller ones are derived from this file on demand
		LibImport.make_thumb(img, b)
		if not baked:                                       # bake once, on the biggest bucket; the smaller follow
			_bake_still(img, blend)
			baked = true
		var path := cache_path.trim_suffix(suffix) + "_%d.webp" % b
		if b == bucket:
			out = img.duplicate()
			_save_thumb(out, path)
		elif not FileAccess.file_exists(path):
			_save_thumb(img, path)
	return out


## Worker, once after loading: keep the thumbnail folder in bounds. One that is still needed is simply made again.
static func _prune_thumbs(dir: String, limit: int, keep: int) -> void:
	var files: Array = []
	var total := 0
	for p in Store.walk(dir):
		var fa := FileAccess.open(p, FileAccess.READ)
		var size := fa.get_length() if fa != null else 0
		total += size
		files.append([FileAccess.get_modified_time(p), size, p])
	if total <= limit:
		return
	files.sort()
	for f: Array in files:
		if total <= keep or Store.quitting():
			return
		if DirAccess.remove_absolute(str(f[2])) == OK:
			total -= int(f[1])


static func _save_thumb(img: Image, path: String) -> void:
	Store.ensure_dir(path.get_base_dir())
	# unique temp name: two workers may write sibling buckets of the same image at the same time
	var tmp := "%s.%d.tmp" % [path, OS.get_thread_caller_id()]
	if img.save_webp(tmp, true, 0.9) == OK:
		DirAccess.rename_absolute(tmp, path)
	else:
		DirAccess.remove_absolute(tmp)


func _thumb_done(key: String, img: Image, gen: int) -> void:
	_thumb_running = maxi(0, _thumb_running - 1)
	if gen != _gen:
		return
	_thumb_pump()
	var cbs: Array = _thumb_wait.get(key, [])
	_thumb_wait.erase(key)
	var tex: Texture2D = null
	if img != null:
		tex = ImageTexture.create_from_image(img)
	if tex == null:
		var attempts := int((_thumb_failed.get(key, [0, 0]) as Array)[0]) + 1
		_thumb_failed[key] = [attempts, Time.get_ticks_msec()]
	else:
		_thumb_failed.erase(key)
		var bytes := img.get_width() * img.get_height() * 4
		_tex_tick += 1
		_thumb_mem[key] = [tex, bytes, _tex_tick]
		_thumb_bytes += bytes
		if _thumb_bytes > _THUMB_MEM_MAX:
			_thumb_evict()
	for cb: Callable in cbs:
		if cb.is_valid():
			cb.call(tex)


func _thumb_evict() -> void:
	var entries: Array = []
	for k: String in _thumb_mem:
		entries.append([int(_thumb_mem[k][2]), k])
	entries.sort()
	for e: Array in entries:
		if _thumb_bytes <= _THUMB_MEM_MAX * 0.7:
			break
		_thumb_bytes -= int(_thumb_mem[e[1]][1])
		_thumb_mem.erase(e[1])


func _light_thumb(it: Dictionary) -> Texture2D:
	var meta: Dictionary = it["meta"]
	var color := Store.color(meta.get("color", "#ffb561"), Color("#ffb561"))
	var dim := maxf(0.1, Store.f(meta.get("dim", 8.0), 8.0))
	var ratio := clampf(Store.f(meta.get("bright", 4.0), 4.0) / dim, 0.05, 0.95)
	var key := "light|%s|%.2f" % [color.to_html(), ratio]
	if _icon_tiles.has(key):
		return _icon_tiles[key]
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, ratio * 0.9, 0.9])
	g.colors = PackedColorArray([color.lightened(0.45), Color(color, 0.75), Color(color, 0.0)])
	var t := GradientTexture2D.new()
	t.gradient = g
	t.width = 128
	t.height = 128
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	_icon_tiles[key] = t
	return t


## Translated display name of a kind ("map" -> "Karte").
static func kind_label(kind: String) -> String:
	return I18n.t(str(KIND_LABELS[kind])) if KIND_LABELS.has(kind) else kind


## Translated display name of an image / sound category ("terrain" -> "Gelände"); "" stays "".
static func category_label(category: String) -> String:
	return I18n.t(str(CATEGORY_LABELS[category])) if CATEGORY_LABELS.has(category) else category


## Lucide icon name that represents an item (see IconData).
static func kind_icon_name(it: Dictionary) -> String:
	match str(it.get("kind", "")):
		"map": return "map"
		"sound":
			match str(it.get("category", "")):
				"music": return "music"
				"sfx": return "zap"
			return "audio-lines"
		"light": return "lightbulb"
		"composite": return "component"
		"creature": return "skull"
		"handout": return "file-image"
		"video": return "film"
	return "image"


## Signature colour of a kind (placeholder tiles, kind badges on grid tiles).
static func kind_color(it: Dictionary) -> Color:
	match str(it.get("kind", "")):
		"sound": return Color("#6fa8dc")
		"creature": return Color("#d0736b")
		"composite": return Color("#b08fe0")
		"map": return Color("#7fb98a")
		"video": return Color("#e0a84a")
		"light": return Color("#f2c75c")
		"handout": return Color("#c9b48a")
	return AppTheme.FAINT


## Padded placeholder tile (128 px) with the kind icon — what lists show until a thumbnail arrives.
func kind_icon(it: Dictionary) -> Texture2D:
	var name := kind_icon_name(it)
	var color := AppTheme.FAINT if str(it.get("kind", "")) == "light" else kind_color(it)
	var key := name + color.to_html()
	if _icon_tiles.has(key):
		return _icon_tiles[key]
	var svg: String = IconData.svg(name if IconData.has(name) else "image")
	svg = svg.replace("#ffffff", "#" + color.to_html(false))
	var glyph := Image.new()
	if svg.is_empty() or glyph.load_svg_from_string(svg, 52.0 / maxf(1.0, IconPacks.declared_width(svg))) != OK:
		glyph.load_svg_from_string(IconData.NEUTRAL, 52.0 / 24.0)
	glyph.convert(Image.FORMAT_RGBA8)
	var canvas := Image.create(128, 128, false, Image.FORMAT_RGBA8)
	canvas.blit_rect(glyph, Rect2i(Vector2i.ZERO, glyph.get_size()), (Vector2i(128, 128) - glyph.get_size()) / 2)
	var tex := ImageTexture.create_from_image(canvas)
	_icon_tiles[key] = tex
	return tex

# ---- audio

## Loaded audio stream for a sound item (ogg / mp3 / wav). null on failure. Cached (small LRU).
func get_audio(id: String) -> AudioStream:
	if _audio.has(id):
		_tex_tick += 1
		_audio[id][1] = _tex_tick
		return _audio[id][0]
	var path := file_path(id)
	if path.is_empty() or not LibImport.AUDIO_EXTS.has(path.get_extension().to_lower()):
		return null
	return _audio_store(id, LibImport.load_audio(path))


## Asynchronous variant of get_audio(): loads on a worker thread, cb.call(stream_or_null) on the main thread.
func request_audio(id: String, cb: Callable) -> void:
	if _audio.has(id):
		cb.call(get_audio(id))
		return
	var path := file_path(id)
	if path.is_empty() or not LibImport.AUDIO_EXTS.has(path.get_extension().to_lower()):
		cb.call(null)
		return
	if _audio_wait.has(id):
		(_audio_wait[id] as Array).append(cb)
		return
	_audio_wait[id] = [cb]
	var gen := _gen
	_spawn(func() -> void:
		call_deferred("_audio_done", id, LibImport.load_audio(path), gen), false, "Library audio")


func _audio_done(id: String, stream: AudioStream, gen: int) -> void:
	if gen != _gen:
		return
	var cbs: Array = _audio_wait.get(id, [])
	_audio_wait.erase(id)
	if not _audio.has(id) and _items.has(id):
		_audio_store(id, stream)
	for cb: Callable in cbs:
		if cb.is_valid():
			cb.call(stream)


func _audio_store(id: String, stream: AudioStream) -> AudioStream:
	if stream == null:
		return null
	_tex_tick += 1
	_audio[id] = [stream, _tex_tick]
	while _audio.size() > _AUDIO_CACHE_MAX:
		var oldest := ""
		var tick := _tex_tick
		for k: String in _audio:
			if int(_audio[k][1]) < tick:
				tick = int(_audio[k][1])
				oldest = k
		if oldest.is_empty():
			break
		_audio.erase(oldest)
	return stream

# ---------------------------------------------------------------- convenience

## Human readable one-liner for lists / detail panes ("Token · 512 × 512 px").
func describe(it: Dictionary) -> String:
	var parts := PackedStringArray()
	var kind := str(it.get("kind", ""))
	var cat := str(it.get("category", ""))
	parts.append(category_label(cat) if CATEGORY_LABELS.has(cat) else kind_label(kind))
	var meta: Dictionary = it.get("meta", {})
	match kind:
		"image", "handout", "map":
			if Store.i(meta.get("w", 0)) > 0:
				parts.append("%d × %d px" % [Store.i(meta["w"]), Store.i(meta["h"])])
			if MapFit.has_align(it) and Store.i(meta.get("w", 0)) > 0:
				# fitlibrary-fix: an aligned picture counts its cells per axis (the record's own cell size)
				var pa := MapFit.ppc(MapFit.record(it))
				parts.append(tr("%d × %d cells") % [roundi(Store.f(meta["w"]) / pa.x), roundi(Store.f(meta["h"]) / pa.y)])
			elif meta.has("grid_px") and Store.f(meta["grid_px"]) > 0.0 and Store.i(meta.get("w", 0)) > 0:
				parts.append(tr("%d × %d cells") % [roundi(Store.f(meta["w"]) / Store.f(meta["grid_px"])), roundi(Store.f(meta["h"]) / Store.f(meta["grid_px"]))])
			if meta.get("anim") is Dictionary:
				var an: Dictionary = meta["anim"]
				parts.append(tr("animated, %d frames") % Store.i(an.get("frames", 0)))
				if Store.f(an.get("duration", 0.0)) > 0.0:
					parts.append(tr("%s s") % str(snappedf(Store.f(an["duration"]), 0.1)).replace(".", I18n.t(".##decimal separator")))
		"sound":
			parts.append(format_duration(Store.f(meta.get("duration", 0.0))))
		"video":
			if Store.i(meta.get("w", 0)) > 0:
				parts.append("%d × %d px" % [Store.i(meta["w"]), Store.i(meta["h"])])
			if Store.f(meta.get("duration", 0.0)) > 0.0:
				parts.append(format_duration(Store.f(meta["duration"])))
			if Store.f(meta.get("fps", 0.0)) > 0.0:
				parts.append(tr("%s fps") % str(snappedf(Store.f(meta["fps"]), 0.01)).replace(".", I18n.t(".##decimal separator")))
		"light":
			parts.append(I18n.t("bright %s / dim %s cells##library") % [str(snappedf(Store.f(meta.get("bright", 0)), 0.1)), str(snappedf(Store.f(meta.get("dim", 0)), 0.1))])
		"creature":
			if not str(meta.get("cr", "")).is_empty():
				parts.append(tr("CR %s") % str(meta["cr"]))
			if not str(meta.get("type", "")).is_empty():
				parts.append(str(meta["type"]))
		"composite":
			var comps: Variant = meta.get("components", {})
			if comps is Dictionary:
				var n := 0
				for k in comps:
					n += Store.i(comps[k])
				parts.append(tr("1 component") if n == 1 else tr("%d components") % n)
	return " · ".join(parts)


static func format_duration(sec: float) -> String:
	var s := int(round(sec))
	if s >= 3600:
		return "%d:%02d:%02d" % [s / 3600, (s / 60) % 60, s % 60]
	return "%d:%02d" % [s / 60, s % 60]


## Open a link from library content: the one app-wide check (UI.open_link – web, mail, obsidian; never file://, app
## schemes, javascript: …). Returns true if it was opened.
func open_url(url: String) -> bool:
	return UI.open_link(url)


## Show the item's file (or doc) in Finder.
func reveal(id: String) -> void:
	var p := file_path(id)
	if p.is_empty():
		p = doc_path(id)
	if not p.is_empty() and FileAccess.file_exists(p):
		UI.reveal(p)
	else:
		var it := get_item(id)
		if not it.is_empty():
			UI.reveal(_root.path_join(str(it["collection"])))
