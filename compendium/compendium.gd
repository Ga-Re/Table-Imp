extends Node
## Autoload `Compendium`: pluggable rules compendiums (spells, species, classes, monsters, ...)
## fetched from EXTERNAL sources described by JSON manifests and cached locally for offline use.
## No rules content ships with the app — only source manifests (res://assets/data/compendium/*.json).
##
## Files (all inside the workspace):
##   compendium/sources/<id>.json                 installed source manifests (user editable)
##   compendium/state.json                        license acknowledgments, favorites
##   compendium/cache/<id>/raw/<collection>.json  raw downloaded items (pages merged)
##   compendium/cache/<id>/entries/<type>.<n>.json normalized entries, 200 per bucket {id: entry}
##                                                (<n> goes on after a rebuild, the index names the buckets in use)
##   compendium/cache/<id>/index.json             compact search index (loaded at startup)
##   compendium/cache/<id>/meta.json              {fetched_at, count, counts, lang, http (etag/last-modified), errors}
##
## Language: summaries and section headings of the normalized entries are built in the UI language
## active while normalizing (meta.lang). When the language (or SCHEMA_VERSION) no longer matches,
## the cache is rebuilt from the stored raw data in the background — no download needed.
##
## Manifest (see docs/research/dnd-sources.md §6 and compendium_map.gd for the mapping language):
##   {id, name, system, language, license, license_url, attribution, description,
##    type: "open5e_v2" | "json_file" | "json_index" | "packaged", map_preset, base_url, params, rate_limit_rps,
##    refresh_days, enabled, collections: [{type, endpoint | url | path | index_url, adapter, params,
##    filter, filter_not, map, root_path, entry_url, match, max_entries, web_base}]}
##
## Packaged sources (type "packaged"): the normalized entries come ready-made from a compendium package file
## ({format: 1, kind: "compendium_source", manifest: {id, name, system, language, license, license_url,
## attribution, homepage, source_url, version, distance_unit, srd, updated, description: {de, en}}, counts,
## entries: [normalized entries]}) – offered in the app's repository (official-packages/, index type
## "compendium_source", install_official_source) or picked as a file (install_package). Installing writes the
## manifest (type "packaged", package_version, provider "official" | "file") and the cache; there is no sync,
## normalizing or language rebuild for them – an update installs the package again. Their attribution goes with
## their content wherever it is shown or leaves the app (entry.attr, see get_entry). Distances of manifests with
## "distance_unit": "m" are converted at display time (CompUnits).
##
## Normalized entry:
##   {id: "<source>:<type>:<key>", source, system, type, name, name_local, summary, tags: Array, num,
##    data: Dictionary (system specific; monsters use size, type, alignment, cr ("1/4"), cr_num, xp, pb,
##          ac, ac_detail, hp, hit_dice, speed{walk, fly, ..., hover}, abilities{str..cha}, saves{},
##          skills{}, senses{darkvision_ft, blindsight_ft, ..., passive_perception}, languages,
##          resistances, immunities, vulnerabilities, condition_immunities, init_bonus,
##          actions[{name, desc, kind: action|bonus|reaction|legendary}], traits[{name, desc}]),
##    body_md: String, license, url, fetched_at}
##   Packaged German entries add name_en (English name) and data.facts [[label, value]], data.kind_line
##   (type line), data.en {field: English original}; monsters data.senses_text / speed_text / skills_text /
##   cr_text, conditions data.effects [{name, desc}], rules data.ruleset / chapter.
## Index row (returned by search, READ-ONLY): {id, source, system, srd, type, name, name_en, summary, tags,
## num, license}. name_en = the English name of a packaged entry (searched too), else the name;
## srd = the source is an SRD (is_srd_source).
## Facet tags: "level:3", "school:evocation", "class:wizard", "concentration", "ritual", "type:fey",
## "size:small", "cr:1/4", "rarity:rare", "attunement", "category:weapon", "feat:general".

## Emitted when sources or cached data changed.
signal changed
## Sync progress: info = {phase: "fetch"|"normalize", label, done, total, fraction (0..1), text}
signal sync_progress(source_id: String, info: Dictionary)
signal sync_finished(source_id: String, ok: bool, message: String)

const Map := preload("res://compendium/compendium_map.gd")
const Norm := preload("res://compendium/compendium_normalize.gd")

const TYPES := ["spell", "monster", "species", "class", "subclass", "feat", "background", "item", "magic_item", "condition", "rule"]
## type -> [singular, plural]: English catalog keys, translated by type_label().
const TYPE_LABELS := {
	"spell": ["Spell", "Spells"], "monster": ["Monster", "Monsters"], "species": ["Species", "Species"],
	"class": ["Class", "Classes"], "subclass": ["Subclass", "Subclasses"], "feat": ["Feat", "Feats"],
	"background": ["Background", "Backgrounds"], "item": ["Item##rules", "Items##rules"],
	"magic_item": ["Magic item", "Magic items"], "condition": ["Condition##rules", "Conditions##rules"],
	"rule": ["Rule", "Rules"],
}
## English catalog keys, translated by system_label().
const SYSTEM_LABELS := {
	"dnd5e-2024": "5E (2024) compatible · SRD 5.2",
	"dnd5e-2014": "5E (2014) compatible · SRD 5.1",
	"black-flag": "Black Flag (5E compatible)",
	"a5e": "Level Up A5E (5E compatible)",
	"pf2e": "PF2E (Remaster) compatible",
}
const PRESET_DIR := "data/compendium"          # in assets/
## Manifest type of a source installed from a compendium package.
const PACKAGED := "packaged"
## "kind" of a compendium package file and index type of the official ones (OfficialPacks.entries).
const PACKAGE_KIND := "compendium_source"
const PACKAGE_FORMAT := 1
## Source id of the user's own entries (<workspace>/compendium/own/entries.json, see "own entries" below). It is no
## installed source: sources() does not list it, it is always on, and its rows carry own = true.
const OWN := "own"
## Types an own entry can have here (own monsters are the bestiary's enemies, own conditions the condition catalogue's).
const OWN_TYPES := ["spell", "item", "magic_item", "species", "class", "subclass", "feat", "background", "rule"]
## Every error text validate_package() / install_package() can return (English catalog keys, shown with I18n.t()).
const PACKAGE_ERRORS := [
	"Not a compendium package.",
	"Unsupported compendium package format.",
	"The compendium package has no valid id.",
	"The compendium package has no name.",
	"The compendium package contains no entries.",
	"The compendium package contains an invalid entry.",
	"The file could not be read.",
	"The compendium package could not be saved.",
	"A source with the id “%s” that is not a package is installed already.",
]
# 4: Open5e document filter fixed (items of foreign documents were cached)
# 5: labels follow the UI language (meta.lang), hit dice stored as "d8"
const SCHEMA_VERSION := 5
const BUCKET_SIZE := 200
const MAX_RETRIES := 3

## Seconds of the first retry delay (doubles per attempt). Tests set this to 0.
var retry_base_sec := 1.0

var _manifests: Dictionary = {}        # id -> manifest
var _meta: Dictionary = {}             # id -> meta.json content
var _status: Dictionary = {}           # id -> {state: "idle"|"queued"|"syncing", error, progress: Dictionary}
var _state: Dictionary = {"ack": {}, "favorites": []}
var _fav: Dictionary = {}              # id -> true
var _src_rows: Dictionary = {}         # source id -> Array of row dictionaries
var _src_ids: Dictionary = {}          # source id -> {entry id: row}
var _rows: Array[Dictionary] = []      # rows of all ENABLED sources, sorted by name
var _names := PackedStringArray()      # lower-case names parallel to _rows
var _names_en := PackedStringArray()   # lower-case source names parallel to _rows ("" = same as the name)
var _off := PackedByteArray()          # parallel to _rows: 1 = not part of the world in use (WorldPrefs "compendium")
var _filter: Array = []                # [sources, what does not exist] of the world in use; [] = everything counts
var _buckets: Dictionary = {}          # bucket file path -> {id: entry}
var _bucket_order: Array[String] = []
var _queue: Array[String] = []
var _cancel: Dictionary = {}
var _fetcher: Callable = Callable()
var _presets_cache: Array[Dictionary] = []
var _results: Dictionary = {}          # id -> {ok, cancelled, partial, message} of the last sync
var _pkg_re: RegEx                     # valid package ids
var _own: Dictionary = {}              # own entries: id -> entry


func _ready() -> void:
	App.workspace_changed.connect(reload)
	App.language_changed.connect(_rebuild_outdated)
	reload()
	_watch_world.call_deferred()


func _watch_world() -> void:
	Wiki.bus().changed.connect(_world_saved)
	WorldContext.bus().changed.connect(_check_world)
	Play.scene_changed.connect(_check_world)
	Play.state_changed.connect(_check_world)
	_check_world()


func _world_saved(_wid: String) -> void:
	_check_world()


## The world in use decides which compendia count and what does not exist in it.
func _check_world() -> void:
	var now := _world_filter()
	if now != _filter:
		_filter = now
		_mark_off()
		changed.emit()


func _world_filter() -> Array:
	var wid := WorldPrefs.world_in_use()
	if wid.is_empty():
		return []
	var s := WorldPrefs.sec(wid, "compendium")
	var from: Array = (s["sources"] as Array).filter(func(id: Variant) -> bool: return _manifests.has(str(id)) and bool(_manifests[str(id)].get("enabled", true)))
	var gone := {}
	for t: String in s["banned"]:
		var b: Dictionary = s["banned"][t]
		if not b.is_empty():
			gone[t] = b.duplicate()
	return [from, gone] if not from.is_empty() or not gone.is_empty() else []


func _mark_off() -> void:
	_off.resize(_rows.size())
	_off.fill(0)
	if _filter.is_empty():
		return
	for i in _rows.size():
		var row := _rows[i]
		if not (_filter[0] as Array).is_empty() and str(row["source"]) != OWN and not (_filter[0] as Array).has(row["source"]) \
				or (_filter[1] as Dictionary).has(row["type"]) and (_filter[1][row["type"]] as Dictionary).has(WorldPrefs.slug(row)):
			_off[i] = 1


func _fit_off() -> void:
	if _off.size() != _rows.size():
		_mark_off()


## Does the world in use leave something out?
func is_filtered() -> bool:
	return not _filter.is_empty()


## Is a source part of the world in use?
func in_world(source_id: String) -> bool:
	return _filter.is_empty() or (_filter[0] as Array).is_empty() or source_id == OWN or (_filter[0] as Array).has(source_id)


# ================================================================ paths

func _root() -> String:
	return App.ws("compendium")


func _sources_dir() -> String:
	return _root().path_join("sources")


func _cache_dir(source_id: String) -> String:
	return _root().path_join("cache").path_join(source_id)

# ================================================================ loading

## Re-read manifests, state and cached indexes from the workspace.
func reload() -> void:
	_manifests.clear()
	_meta.clear()
	_src_rows.clear()
	_src_ids.clear()
	_buckets.clear()
	_bucket_order.clear()
	Store.ensure_dir(_sources_dir())
	var st: Variant = Store.read_json(_root().path_join("state.json"), {})
	_state = st if st is Dictionary else {}
	if not (_state.get("ack") is Dictionary):
		_state["ack"] = {}
	if not (_state.get("favorites") is Array):
		_state["favorites"] = []
	_fav.clear()
	for f: Variant in _state["favorites"]:
		_fav[str(f)] = true
	for fn in Store.list_files(_sources_dir(), "json"):
		var m: Variant = Store.read_json(_sources_dir().path_join(fn))
		if not (m is Dictionary):
			continue
		var man: Dictionary = m
		var id := str(man.get("id", fn.get_basename()))
		man["id"] = id
		_manifests[id] = man
		var meta: Variant = Store.read_json(_cache_dir(id).path_join("meta.json"), {})
		_meta[id] = meta if meta is Dictionary else {}
		_load_index(id)
	_load_own()
	_rebuild()
	changed.emit()
	_rebuild_outdated.call_deferred()


## Caches normalized in another UI language or with an older schema are rebuilt from their raw
## data (background, no network). Caches from before the language was recorded are German.
## Packaged sources have no raw data: their entries stay as the package wrote them.
func _rebuild_outdated() -> void:
	for id: String in _manifests.keys():
		var meta: Dictionary = _meta.get(id, {})
		if int(meta.get("count", 0)) <= 0 or _queue.has(id) or is_packaged(id):
			continue
		if int(meta.get("schema_version", 0)) != SCHEMA_VERSION or str(meta.get("lang", "de")) != I18n.language:
			renormalize(id)


func _load_index(source_id: String) -> void:
	var rows: Array = []
	var ids := {}
	var man: Dictionary = _manifests.get(source_id, {})
	var idx: Variant = Store.read_json(_cache_dir(source_id).path_join("index.json"))
	# a package's index cannot be rebuilt from raw data: it counts whatever schema it was written with
	var packaged := str(man.get("type", "")) == PACKAGED
	if idx is Dictionary and (int(idx.get("v", 0)) == SCHEMA_VERSION or packaged) and idx.get("rows") is Array:
		var system := str(man.get("system", ""))
		var license := str(man.get("license", ""))
		var srd := is_srd_source(source_id)
		for r: Variant in idx["rows"]:
			if not (r is Array) or (r as Array).size() < 7:
				continue
			var name := str(r[2])
			var en := str(r[7]) if (r as Array).size() > 7 and not str(r[7]).is_empty() else name
			var row := {
				"id": "%s:%s:%s" % [source_id, r[1], r[0]],
				"source": source_id, "system": system, "srd": srd, "type": str(r[1]), "name": name, "name_en": en,
				"summary": str(r[3]), "tags": r[4] if r[4] is Array else [], "num": float(r[5]),
				"license": license, "_b": int(r[6]),
			}
			rows.append(row)
			ids[row["id"]] = row
	_src_rows[source_id] = rows
	_src_ids[source_id] = ids


func _rebuild() -> void:
	var all: Array[Dictionary] = []
	for id: String in _manifests:
		if not bool(_manifests[id].get("enabled", true)):
			continue
		for r: Dictionary in _src_rows.get(id, []):
			all.append(r)
	for r: Dictionary in _src_rows.get(OWN, []):
		all.append(r)
	var keyed: Array = []
	for r in all:
		keyed.append([str(r["name"]).to_lower(), r])
	keyed.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0] < b[0] if a[0] != b[0] else str(a[1]["id"]) < str(b[1]["id"]))
	_rows.clear()
	_names.resize(keyed.size())
	_names_en.resize(keyed.size())
	for i in keyed.size():
		_rows.append(keyed[i][1])
		_names[i] = keyed[i][0]
		var en := str(keyed[i][1]["name_en"]).to_lower()
		_names_en[i] = en if en != keyed[i][0] else ""
	_mark_off()


func _save_state() -> void:
	_state["favorites"] = _fav.keys()
	Store.write_json(_root().path_join("state.json"), _state)

# ================================================================ query

## Index rows matching text (all words must occur in the name – or the English name of a packaged entry –,
## case-insensitive; names starting with the text come first). types = [] means all. limit <= 0 = unlimited.
## opts: system (String), source (String), tags (Array, all must match), num_min / num_max (float,
##       spell level / CR / rarity rank), favorites (bool), sort ("name" default | "num"),
##       all (bool) = also what the world in use leaves out (_check_world)
func search(text: String, types: Array = [], limit: int = 100, opts: Dictionary = {}) -> Array[Dictionary]:
	var words := text.strip_edges().to_lower().split(" ", false)
	var first := words[0] if not words.is_empty() else ""
	var type_set := {}
	for t: Variant in types:
		type_set[str(t)] = true
	var system := str(opts.get("system", ""))
	var source := str(opts.get("source", ""))
	var tags: Array = []
	for t: Variant in opts.get("tags", []):
		tags.append(str(t).to_lower())
	var has_min := opts.has("num_min")
	var has_max := opts.has("num_max")
	var nmin := float(opts.get("num_min", 0.0))
	var nmax := float(opts.get("num_max", 0.0))
	var favs := bool(opts.get("favorites", false))
	var by_num := str(opts.get("sort", "name")) == "num"
	var head: Array[Dictionary] = []
	var tail: Array[Dictionary] = []
	var every := bool(opts.get("all", false))
	var simple := words.is_empty() and not by_num and limit > 0
	_fit_off()
	for i in _rows.size():
		if _off[i] == 1 and not every:
			continue
		var row := _rows[i]
		if not type_set.is_empty() and not type_set.has(row["type"]):
			continue
		if not system.is_empty() and row["system"] != system:
			continue
		if not source.is_empty() and row["source"] != source:
			continue
		if favs and not _fav.has(row["id"]):
			continue
		if has_min and float(row["num"]) < nmin - 0.0001:
			continue
		if has_max and float(row["num"]) > nmax + 0.0001:
			continue
		if not tags.is_empty():
			var rt: Array = row["tags"]
			var ok := true
			for t: String in tags:
				if not rt.has(t):
					ok = false
					break
			if not ok:
				continue
		if words.is_empty():
			head.append(row)
			if simple and head.size() >= limit:
				break
			continue
		var name := _names[i]
		var name_en := _names_en[i]
		if not _has_words(name, words) and (name_en.is_empty() or not _has_words(name_en, words)):
			continue
		if name.begins_with(first) or (not name_en.is_empty() and name_en.begins_with(first)):
			head.append(row)
		else:
			tail.append(row)
	head.append_array(tail)
	if by_num:
		head.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return float(a["num"]) < float(b["num"]) if float(a["num"]) != float(b["num"]) else str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	if limit > 0 and head.size() > limit:
		head.resize(limit)
	return head


func _has_words(name: String, words: PackedStringArray) -> bool:
	for w in words:
		if not name.contains(w):
			return false
	return true


## Number of cached entries of enabled sources. opts: system, source, all.
func count(types: Array = [], opts: Dictionary = {}) -> int:
	if types.is_empty() and opts.is_empty():
		_fit_off()
		return _off.count(0)
	return search("", types, 0, opts).size()


## {type: count} over enabled sources. opts: system, source.
func type_counts(opts: Dictionary = {}) -> Dictionary:
	var out := {}
	var system := str(opts.get("system", ""))
	var source := str(opts.get("source", ""))
	_fit_off()
	for i in _rows.size():
		var row := _rows[i]
		if _off[i] == 1 and not bool(opts.get("all", false)):
			continue
		if not system.is_empty() and row["system"] != system:
			continue
		if not source.is_empty() and row["source"] != source:
			continue
		out[row["type"]] = int(out.get(row["type"], 0)) + 1
	return out


## Distinct facet values for a tag prefix ("school:", "class:", "type:", "size:", "rarity:",
## "category:", "cr:") among rows of the given types. Sorted. opts: system, source.
func tag_values(prefix: String, types: Array = [], opts: Dictionary = {}) -> PackedStringArray:
	var seen := {}
	for row in search("", types, 0, {"system": opts.get("system", ""), "source": opts.get("source", ""), "all": opts.get("all", false)}):
		for t: Variant in row["tags"]:
			var ts := str(t)
			if ts.begins_with(prefix):
				seen[ts.substr(prefix.length())] = true
	var out := PackedStringArray(seen.keys())
	out.sort()
	return out


## Index row of an entry ({} if unknown). Also finds rows of disabled sources.
func get_row(id: String) -> Dictionary:
	var parts := id.split(":", true, 2)
	if parts.size() < 3:
		return {}
	return (_src_ids.get(parts[0], {}) as Dictionary).get(id, {})


## Full normalized entry ({} if unknown / not cached). Returns a copy. Entries of a source whose distances are
## metres (manifest "distance_unit": "m", CompUnits.applies) come with their texts in the campaign's unit
## (CompUnits.convert_entry); entries of a packaged source carry attr = {source, name, license, license_url,
## attribution, url} – its licence asks for the attribution wherever the text is shown or goes (see
## CompRender.attribution_md / attribution_bb).
## opts: cid (String) = campaign for distance units ("" = the current one, CompUnits.NO_CAMPAIGN = feet:
##       use that for anything that is stored); raw (bool) = the entry as cached (metres stay, no attr).
func get_entry(id: String, opts: Dictionary = {}) -> Dictionary:
	var row := get_row(id)
	if row.is_empty():
		return {}
	if str(row["source"]) == OWN:
		return own_entry(id)
	var path := _cache_dir(str(row["source"])).path_join("entries/%s.%d.json" % [row["type"], int(row["_b"])])
	if not _buckets.has(path):
		var b: Variant = Store.read_json(path, {})
		_buckets[path] = b if b is Dictionary else {}
		_bucket_order.append(path)
		while _bucket_order.size() > 24:
			_buckets.erase(_bucket_order.pop_front())
	var e: Variant = (_buckets[path] as Dictionary).get(id)
	if not (e is Dictionary):
		return {}
	var out := (e as Dictionary).duplicate(true)
	if bool(opts.get("raw", false)):
		return out
	var man: Dictionary = _manifests.get(str(row["source"]), {})
	if CompUnits.applies(man):
		out = CompUnits.convert_entry(out, str(opts.get("cid", "")))
	else:
		out = CompUnits.convert_entry(out, str(opts.get("cid", "")), true)
	if str(man.get("type", "")) == PACKAGED:
		out["attr"] = _attr(str(row["source"]), str(out.get("url", "")))
	return out


## attr of an entry of a packaged source ({source, name, license, license_url, attribution, url}; {} for other sources
## and unknown ids) – see get_entry().
func attr_for(id: String) -> Dictionary:
	var row := get_row(id)
	if row.is_empty() or not is_packaged(str(row["source"])):
		return {}
	return _attr(str(row["source"]), "")


func _attr(source_id: String, url: String) -> Dictionary:
	var man: Dictionary = _manifests.get(source_id, {})
	return {"source": source_id, "name": str(man.get("name", source_id)), "license": str(man.get("license", "")),
		"license_url": str(man.get("license_url", "")), "attribution": str(man.get("attribution", "")), "url": url}


## attr for a creature document made from a compendium entry (library creature, own enemy): from its compendium_id
## (doc or library item meta) when that entry's package is installed, else from the licence + attribution stored with
## the library item (its "source"). {} when there is no attribution.
func creature_attr(doc: Dictionary, item: Dictionary = {}) -> Dictionary:
	var cid := str(doc.get("compendium_id", ""))
	var meta: Variant = item.get("meta", {})
	if cid.is_empty() and meta is Dictionary:
		cid = str((meta as Dictionary).get("compendium_id", ""))
	if not cid.is_empty():
		var at := attr_for(cid)
		if not at.is_empty():
			return at
	var src: Variant = item.get("source", {})
	if src is Dictionary and not str((src as Dictionary).get("attribution", "")).strip_edges().is_empty():
		var sid := str((src as Dictionary).get("source_id", "")).trim_prefix("compendium:")
		return {"source": sid, "name": str(get_source(sid).get("name", sid)), "license": str((src as Dictionary).get("license", "")),
			"license_url": "", "attribution": str(src["attribution"]), "url": str((src as Dictionary).get("page_url", ""))}
	return {}


## The summary of an index row as shown: distances of a source written in metres in the campaign's unit
## (CompUnits.convert_distances), of the others where the campaign does not show plain feet (convert_feet).
func row_summary(row: Dictionary, cid: String = "") -> String:
	var s := str(row.get("summary", ""))
	s = CompUnits.convert_distances(s, cid) if uses_units(str(row.get("id", ""))) else CompUnits.convert_feet(s, cid)
	return Measures.convert_text(s, cid if not cid.is_empty() else CompUnits.current_campaign())


## True when the shown text of an entry depends on the campaign's distance unit (its source writes metres):
## views show such an entry again when the campaign changes (see also CompUnits.signature).
func uses_units(id: String) -> bool:
	var row := get_row(id)
	return not row.is_empty() and CompUnits.applies(_manifests.get(str(row["source"]), {}))


## True when a source holds SRD content: its manifest says so ("srd": true / false), else the shipped preset of
## the same id does (SRD 5.1 / 5.2 presets: yes; Tome of Beasts, Level Up …: no). Custom sources: no unless "srd": true.
func is_srd_source(source_id: String) -> bool:
	var m: Dictionary = _manifests.get(source_id, {})
	if m.has("srd"):
		return bool(m["srd"])
	if _presets_cache.is_empty():
		presets()
	for p in _presets_cache:
		if str(p.get("id", "")) == source_id:
			return bool(p.get("srd", false))
	return false


## Attribution lines for text that names or quotes entries of compendium packages (copied lists, exports): one
## "Source: <package> (<licence>). <attribution>" line per package among `ids` (entry ids; others are skipped). "" when
## none of them comes from a package.
func credits_for(ids: Array) -> String:
	var seen := {}
	var lines := PackedStringArray()
	for id: Variant in ids:
		var row := get_row(str(id))
		var sid := str(row.get("source", ""))
		if sid.is_empty() or seen.has(sid) or not is_packaged(sid):
			continue
		seen[sid] = true
		var man: Dictionary = _manifests.get(sid, {})
		var line := tr("Source: %s (%s)") % [str(man.get("name", sid)), str(man.get("license", ""))]
		var attr := str(man.get("attribution", "")).strip_edges().replace("\n", " ")
		lines.append(line + (". " + attr if not attr.is_empty() else ""))
	return "\n".join(lines)


## True when a source was installed from a compendium package (manifest type "packaged").
func is_packaged(source_id: String) -> bool:
	return str((_manifests.get(source_id, {}) as Dictionary).get("type", "")) == PACKAGED


## Convert a monster entry to a Model.creature() document (for the library / encounters).
## Distances in feet become grid cells (darkvision 60 ft. -> 12 cells).
func to_creature(entry: Dictionary) -> Dictionary:
	if entry.is_empty():
		return {}
	var d: Dictionary = entry.get("data", {}) if entry.get("data") is Dictionary else {}
	var c := Model.creature(str(entry.get("name", tr("New enemy"))))
	var size := str(d.get("size", "Medium"))
	c["size"] = size if not size.is_empty() else "Medium"
	# free-text fields of the creature sheet are written in the active UI language ("Dragon" / "Drache")
	c["type"] = Norm.creature_type_label(str(d.get("type", ""))) if not str(d.get("type", "")).is_empty() else ""
	c["alignment"] = str(d.get("alignment", ""))
	var cr := str(d.get("cr", ""))
	if cr.is_empty() and d.has("level"):
		cr = str(int(d["level"]))
	c["cr"] = cr if not cr.is_empty() else "0"
	c["xp"] = int(d.get("xp", 0))
	c["ac"] = int(d.get("ac", 10))
	c["hp"] = int(d.get("hp", 10))
	c["hit_dice"] = str(d.get("hit_dice", ""))
	var speed: Variant = d.get("speed", {})
	c["speed"] = Norm.speed_text(speed, true) if speed is Dictionary else str(speed)
	c["init_bonus"] = int(d.get("init_bonus", 0))
	var ab: Variant = d.get("abilities", {})
	if ab is Dictionary:
		for a: String in Norm.ABILITIES:
			c["abilities"][a] = int(ab.get(a, 10))
	var saves: Variant = d.get("saves", {})
	if saves is Dictionary and not (saves as Dictionary).is_empty():
		# only list saves that differ from the plain ability modifier (proficient saves)
		var shown := {}
		for k: Variant in saves:
			if int(saves[k]) != Norm.ability_mod(int(c["abilities"].get(k, 10))):
				shown[k] = saves[k]
		c["saves"] = Norm.bonus_list(shown, Norm.ABILITY_EN).replace("−", "-")
	elif d.has("saves_text"):
		c["saves"] = str(d["saves_text"]).replace("−", "-")
	var skills: Variant = d.get("skills", {})
	if skills is Dictionary:
		c["skills"] = Norm.bonus_list(skills).replace("−", "-")
	var senses: Variant = d.get("senses", {})
	if senses is Dictionary:
		c["senses"] = Norm.senses_text(senses)
		c["darkvision"] = float(senses.get("darkvision_ft", 0)) / 5.0
	c["languages"] = str(d.get("languages", ""))
	for k: String in ["resistances", "immunities", "vulnerabilities", "condition_immunities"]:
		c[k] = str(d.get(k, ""))
	var traits: Array = []
	for t: Variant in d.get("traits", []):
		if t is Dictionary:
			traits.append({"name": str(t.get("name", "")), "desc": str(t.get("desc", ""))})
	c["traits"] = traits
	var actions: Array = []
	for a: Variant in d.get("actions", []):
		if a is Dictionary:
			var kind := str(a.get("kind", "action"))
			actions.append({"name": str(a.get("name", "")), "desc": str(a.get("desc", "")), "kind": kind if kind in ["action", "bonus", "reaction", "legendary"] else "action"})
	c["actions"] = actions
	var notes := PackedStringArray()
	if not str(d.get("gear", "")).is_empty():
		notes.append("**Gear.** " + str(d["gear"]))
	if not str(entry.get("body_md", "")).is_empty():
		notes.append(str(entry["body_md"]))
	var src := get_source(str(entry.get("source", "")))
	if not src.is_empty():
		notes.append("*%s*" % (tr("Source: %s (%s)") % [src.get("name", ""), src.get("license", "")]))
	var attr: Dictionary = entry["attr"] if entry.get("attr") is Dictionary else {}
	if not str(attr.get("attribution", "")).strip_edges().is_empty():
		# a package's licence (CC BY …) asks for its attribution wherever its text goes: the notes are stored with
		# library creatures and shown on tokens
		notes.append("*%s*" % str(attr["attribution"]).strip_edges().replace("\n", " ").replace("*", ""))
	c["notes"] = "\n\n".join(notes)
	c["token_size"] = {"tiny": 0.5, "large": 2.0, "huge": 3.0, "gargantuan": 4.0}.get(str(c["size"]).to_lower(), 1.0)
	c["compendium_id"] = str(entry.get("id", ""))
	return c


## Id of the library creature item that was made from this compendium entry ("" if none).
## Items carry meta.compendium_id (wave 5); older ones are recognised by their compendium source
## plus the entry name.
func library_item_for(entry_id: String) -> String:
	var lib := _library()
	if entry_id.is_empty() or lib == null or not lib.has_method("query"):
		return ""
	var row := get_row(entry_id)
	var legacy_src := "compendium:" + str(row.get("source", ""))
	var want_name := str(row.get("name", "")).to_lower()
	var want_en := str(row.get("name_en", want_name)).to_lower()   # packaged entries: also the English name
	var best := ""
	var best_rank := ""
	var fallback := ""
	for it: Dictionary in lib.call("query", {"kind": "creature"}):
		var meta: Variant = it.get("meta", {})
		var cid := str((meta as Dictionary).get("compendium_id", "")) if meta is Dictionary else ""
		if cid == entry_id:
			# several copies (add_to_library duplicate): the one still named like the entry, then the oldest
			var nm := str(it.get("name", "")).to_lower()
			var rank := ("0" if nm == want_name or nm == want_en else "1") + str(it.get("created", ""))
			if best.is_empty() or rank < best_rank:
				best = str(it["id"])
				best_rank = rank
		elif fallback.is_empty() and cid.is_empty() and not row.is_empty():
			var src: Variant = it.get("source", {})
			var nm2 := str(it.get("name", "")).to_lower()
			if src is Dictionary and str((src as Dictionary).get("source_id", "")) == legacy_src and (nm2 == want_name or nm2 == want_en):
				fallback = str(it["id"])
	return best if not best.is_empty() else fallback


## Put a monster entry into the library as kind "creature" (Model.creature doc via to_creature()).
## An item made from the same entry earlier is reused unless opts.duplicate is true.
## opts: {duplicate: bool = false, tags: Array (extra tags), name: String (override)}
## Returns the library item ({} if the entry is unknown / not a monster or the library refused).
func add_to_library(entry_id: String, opts: Dictionary = {}) -> Dictionary:
	if not bool(opts.get("duplicate", false)):
		var existing := library_item_for(entry_id)
		if not existing.is_empty():
			return _library().call("get_item", existing)
	var e := get_entry(entry_id, {"cid": CompUnits.NO_CAMPAIGN})   # stored: plain feet, not one campaign's units
	var lib := _library()
	if e.is_empty() or str(e.get("type", "")) != "monster" or lib == null or not lib.has_method("create_item"):
		return {}
	var src := get_source(str(e.get("source", "")))
	var d: Dictionary = e.get("data", {}) if e.get("data") is Dictionary else {}
	# tags are user data: written once in the active language, the item is found by compendium_id
	var tags: Array = [I18n.t("compendium##tag")]
	if not str(d.get("type", "")).is_empty():
		tags.append(Norm.creature_type_label(str(d["type"])).to_lower())
	if not str(d.get("cr", "")).is_empty():
		tags.append(I18n.t("cr-%s##tag") % str(d["cr"]).replace("/", "-"))
	for t: Variant in opts.get("tags", []):
		tags.append(str(t))
	var doc := to_creature(e)
	var name := str(opts.get("name", e["name"]))
	doc["name"] = name
	# the source's licence and attribution go with the creature (a package's full attribution is its manifest's)
	var attribution := str(src.get("attribution", ""))
	var license := str(src.get("license", e.get("license", "")))
	var item: Variant = lib.call("create_item", "creature", name, {
		"doc": doc,
		"tags": tags,
		"meta": {"compendium_id": entry_id},
		"source": {
			"source_id": "compendium:" + str(e.get("source", "")), "page_url": str(e.get("url", "")),
			"author": "", "license": license, "attribution": attribution,
		},
	})
	return item if item is Dictionary else {}


## The Library autoload, or null while it is missing / failed to load (parallel builds).
func _library() -> Node:
	return get_node_or_null("/root/Library")


## Model.encounter_entry() for a monster entry (hp, ac, init bonus, cr, compendium_id filled in;
## creature_id set when the monster is already in the library). {} if unknown.
func to_encounter_entry(entry_id: String, count: int = 1) -> Dictionary:
	var e := get_entry(entry_id)
	if e.is_empty():
		return {}
	var d: Dictionary = e.get("data", {}) if e.get("data") is Dictionary else {}
	var en := Model.encounter_entry(str(e.get("name", "")))
	en["count"] = maxi(1, count)
	en["compendium_id"] = entry_id
	en["creature_id"] = library_item_for(entry_id)
	en["hp"] = int(d.get("hp", 10))
	en["ac"] = int(d.get("ac", 10))
	en["init_bonus"] = int(d.get("init_bonus", 0))
	en["cr"] = str(d.get("cr", ""))
	return en

# ================================================================ sources

## Installed source manifests with status:
## [{id, name, system, license, attribution, enabled, installed (has cached data), count, counts{type:n},
##   fetched_at (unix), stale (older than refresh_days), syncing, error, needs_ack, ...manifest keys}]
func sources() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in _manifests:
		out.append(_source_info(id))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


## One installed source with status ({} if unknown).
func get_source(id: String) -> Dictionary:
	if id == OWN:
		return {"id": OWN, "name": I18n.t("Own entries"), "system": "", "license": "", "enabled": true, "installed": true, "own": true,
			"count": (_src_rows.get(OWN, []) as Array).size()}
	return _source_info(id) if _manifests.has(id) else {}


func _source_info(id: String) -> Dictionary:
	var s: Dictionary = (_manifests[id] as Dictionary).duplicate(true)
	var meta: Dictionary = _meta.get(id, {})
	var st: Dictionary = _status.get(id, {})
	s["name"] = str(s.get("name", id))
	s["system"] = str(s.get("system", ""))
	s["license"] = str(s.get("license", ""))
	s["enabled"] = bool(s.get("enabled", true))
	s["count"] = (_src_rows.get(id, []) as Array).size()
	s["installed"] = int(s["count"]) > 0
	s["counts"] = meta.get("counts", {})
	s["fetched_at"] = int(meta.get("fetched_at", 0))
	var days := float(s.get("refresh_days", 30))
	s["packaged"] = str(s.get("type", "")) == PACKAGED
	s["stale"] = not bool(s["packaged"]) and int(s["fetched_at"]) > 0 and days > 0.0 and Time.get_unix_time_from_system() - float(s["fetched_at"]) > days * 86400.0
	s["syncing"] = str(st.get("state", "idle")) != "idle"
	s["progress"] = st.get("progress", {})
	s["error"] = str(st.get("error", "")) if st.has("error") else "; ".join(PackedStringArray(meta.get("errors", [])))
	s["needs_ack"] = needs_license_ack(id)
	return s


## Shipped preset manifests (not installed until `add_preset`): manifest + {installed: bool}.
## `name` and `description` are English catalog keys — show them through tr() / source_description().
func presets() -> Array[Dictionary]:
	if _presets_cache.is_empty():
		for path in AppAssets.files(AppAssets.at(PRESET_DIR), ["json"]):
			var m := AppAssets.data(path)
			if m.has("id"):
				_presets_cache.append(m)
		_presets_cache.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.get("order", 99)) < float(b.get("order", 99)))
	var out: Array[Dictionary] = []
	for p in _presets_cache:
		var d := p.duplicate(true)
		d["installed"] = _manifests.has(str(p["id"]))
		out.append(d)
	return out


## Copy a shipped preset into the workspace. Returns {ok, id, error}.
## Name and description are written in the active UI language; the source is found by its id.
func add_preset(preset_id: String) -> Dictionary:
	for p in presets():
		if p["id"] == preset_id:
			p.erase("installed")
			p.erase("order")
			p["name"] = tr(str(p.get("name", preset_id)))
			if p.has("description"):
				p["description"] = tr(str(p["description"]))
			return add_source(p)
	return {"ok": false, "id": "", "error": tr("Unknown preset: %s") % preset_id}


## Description of a source or preset manifest for the UI. Shipped presets (and sources installed
## from them) show the translated preset description; custom sources show their own text; packages and index
## entries ({de: …, en: …} in "description" or "descriptions") the one of the interface language.
func source_description(manifest: Dictionary) -> String:
	var id := str(manifest.get("id", ""))
	if not (manifest.get("description") is Dictionary) and not (manifest.get("descriptions") is Dictionary):
		for p in presets():
			if str(p["id"]) == id and not str(p.get("description", "")).is_empty():
				return tr(str(p["description"]))
	for key: String in ["descriptions", "description"]:
		var ds: Variant = manifest.get(key)
		if ds is Dictionary:
			var d: Dictionary = ds
			for k: String in [I18n.language, "en"]:
				if not str(d.get(k, "")).is_empty():
					return str(d[k])
			for k: Variant in d:
				if not str(d[k]).is_empty():
					return str(d[k])
	return str(manifest.get("description", "")) if manifest.get("description") is String else ""


## Validation problems of a manifest ("" = fine). Translated, for the UI.
func validate_manifest(manifest: Dictionary) -> String:
	var type := str(manifest.get("type", ""))
	if not Map.ADAPTERS.has(type):
		return tr("Unknown source type “%s” (allowed: %s).") % [type, ", ".join(PackedStringArray(Map.ADAPTERS))]
	if str(manifest.get("name", manifest.get("id", ""))).strip_edges().is_empty():
		return tr("The source needs a name.")
	var cols := Map.collections_for(manifest)
	if cols.is_empty():
		return tr("The source does not describe any collections.")
	for col in cols:
		var url := str(col["url"])
		if url.is_empty():
			return tr("Collection “%s”: URL or file missing.") % col["type"]
		if not _is_local(url) and not url.begins_with("http://") and not url.begins_with("https://"):
			return tr("Collection “%s”: “%s” is neither an http(s) URL nor a file path.") % [col["type"], url]
		if str(col["adapter"]) == "json_index" and str(col.get("entry_url", manifest.get("entry_url", ""))).is_empty():
			return tr("Collection “%s”: “entry_url” is missing (template with {path}).") % col["type"]
	return ""


## Install (or replace) a source manifest in the workspace. Returns {ok, id, error}.
func add_source(manifest: Dictionary) -> Dictionary:
	var m := manifest.duplicate(true)
	var err := validate_manifest(m)
	if not err.is_empty():
		return {"ok": false, "id": "", "error": err}
	var id := Store.slugify(str(m.get("id", m.get("name", ""))), 40)
	m["id"] = id
	m["name"] = str(m.get("name", id))
	if not m.has("system"):
		m["system"] = "custom"
	if not m.has("enabled"):
		m["enabled"] = true
	if not m.has("version"):
		m["version"] = 1
	if not Store.write_json(_sources_dir().path_join(id + ".json"), m, true, false):
		return {"ok": false, "id": id, "error": tr("The manifest could not be saved.")}
	_manifests[id] = m
	if not _meta.has(id):
		var meta: Variant = Store.read_json(_cache_dir(id).path_join("meta.json"), {})
		_meta[id] = meta if meta is Dictionary else {}
	_load_index(id)
	_rebuild()
	changed.emit()
	return {"ok": true, "id": id, "error": ""}


## Sources a package switched off when it was installed (manifest "switched_off": ids) that are still installed and off.
func switched_off_by(id: String) -> Array:
	var out: Array = []
	var ids: Variant = (_manifests.get(id, {}) as Dictionary).get("switched_off", [])
	if ids is Array:
		for sid: Variant in ids:
			if _manifests.has(str(sid)) and not bool((_manifests[str(sid)] as Dictionary).get("enabled", true)):
				out.append(str(sid))
	return out


## Remove a source: manifest and its cached data. The sources it switched off when it was installed (a package next to
## the English SRD) are switched on again.
func remove_source(id: String) -> void:
	if not _manifests.has(id):
		return
	var restore := switched_off_by(id)
	cancel_sync(id)
	_manifests.erase(id)
	_meta.erase(id)
	_status.erase(id)
	_results.erase(id)
	_src_rows.erase(id)
	_src_ids.erase(id)
	(_state["ack"] as Dictionary).erase(id)
	for path: String in _buckets.keys():
		if path.begins_with(_cache_dir(id)):
			_buckets.erase(path)
			_bucket_order.erase(path)
	Store.forget_pending(_sources_dir().path_join(id + ".json"))
	DirAccess.remove_absolute(_sources_dir().path_join(id + ".json"))
	Store.remove_recursive(_cache_dir(id))
	for sid: String in restore:
		_manifests[sid]["enabled"] = true
		Store.write_json(_sources_dir().path_join(sid + ".json"), _manifests[sid])
	_save_state()
	_rebuild()
	changed.emit()


func set_source_enabled(id: String, on: bool) -> void:
	if not _manifests.has(id) or bool(_manifests[id].get("enabled", true)) == on:
		return
	_manifests[id]["enabled"] = on
	Store.write_json(_sources_dir().path_join(id + ".json"), _manifests[id])
	_rebuild()
	changed.emit()

# ---------------------------------------------------------------- license gating

## True if a manifest's license mentions the OGL (needs explicit acknowledgment before syncing).
func is_ogl(manifest: Dictionary) -> bool:
	return str(manifest.get("license", "")).to_upper().contains("OGL") or str(manifest.get("license", "")).to_lower().contains("open game")


## An installed OGL source must be acknowledged once before its first sync.
func needs_license_ack(id: String) -> bool:
	if not _manifests.has(id):
		return false
	return is_ogl(_manifests[id]) and not (_state["ack"] as Dictionary).has(id)


func acknowledge_license(id: String) -> void:
	if not _manifests.has(id):
		return
	(_state["ack"] as Dictionary)[id] = Store.now_iso()
	_save_state()
	changed.emit()


## License + attribution notice of a manifest (markdown) for dialogs and the About screen.
func license_notice(manifest: Dictionary) -> String:
	var lines := PackedStringArray()
	lines.append(tr("**License:** %s") % str(manifest.get("license", tr("unknown"))))
	if not str(manifest.get("license_url", "")).is_empty():
		lines.append("[%s](%s)" % [tr("Open license text"), manifest["license_url"]])
	if not str(manifest.get("attribution", "")).is_empty():
		lines.append("")
		lines.append("> " + str(manifest["attribution"]).replace("\n", " "))
	if is_ogl(manifest):
		lines.append("")
		lines.append(tr("This source contains Open Game Content under the **Open Game License 1.0a**. The content is only downloaded from the source after you confirm, and it is stored locally in your workspace only. If you pass content on, you must include the OGL text and the source's copyright notice (Section 15)."))
	return "\n".join(lines)


## Attribution lines of all installed sources: [{id, name, license, license_url, attribution}].
func attributions() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for s in sources():
		out.append({"id": s["id"], "name": s["name"], "license": s["license"], "license_url": str(s.get("license_url", "")), "attribution": str(s.get("attribution", ""))})
	return out

# ---------------------------------------------------------------- labels / favorites

func type_label(type: String, plural: bool = false) -> String:
	var l: Variant = TYPE_LABELS.get(type)
	return I18n.t(str(l[1 if plural else 0])) if l is Array else type.capitalize()


func system_label(system: String) -> String:
	if SYSTEM_LABELS.has(system):
		return tr(str(SYSTEM_LABELS[system]))
	return system if not system.is_empty() else tr("No system")


## Systems of enabled sources: [{key, label, count}]
func systems() -> Array[Dictionary]:
	var counts := {}
	for id: String in _manifests:
		if bool(_manifests[id].get("enabled", true)):
			var sys := str(_manifests[id].get("system", ""))
			counts[sys] = int(counts.get(sys, 0)) + (_src_rows.get(id, []) as Array).size()
	for r: Dictionary in _src_rows.get(OWN, []):
		if not str(r["system"]).is_empty() and counts.has(str(r["system"])):
			counts[str(r["system"])] = int(counts[str(r["system"])]) + 1
	var out: Array[Dictionary] = []
	for k: String in counts:
		out.append({"key": k, "label": system_label(k), "count": counts[k]})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["label"]) < str(b["label"]))
	return out


func is_favorite(id: String) -> bool:
	return _fav.has(id)


func set_favorite(id: String, on: bool) -> void:
	if on == _fav.has(id):
		return
	if on:
		_fav[id] = true
	else:
		_fav.erase(id)
	_save_state()


func favorites() -> PackedStringArray:
	return PackedStringArray(_fav.keys())

# ================================================================ sync engine

## Test seam: replace the HTTP layer. fetcher.call(url, opts) -> Http.fetch-style result (may be async).
func set_fetcher(fetcher: Callable) -> void:
	_fetcher = fetcher


func is_syncing(source_id: String = "") -> bool:
	if source_id.is_empty():
		return not _queue.is_empty()
	return _queue.has(source_id)


## Outcome of the last finished sync of a source ({} if none in this session):
## {ok, cancelled (bool), partial (bool: loaded, but some collections failed), message (translated)}.
## Use these flags instead of inspecting the translated message of `sync_finished`.
func last_sync_result(source_id: String) -> Dictionary:
	return (_results.get(source_id, {}) as Dictionary).duplicate()


## Latest progress info of a running sync ({} if idle).
func sync_status(source_id: String) -> Dictionary:
	return (_status.get(source_id, {}) as Dictionary).get("progress", {})


## Cancel a running / queued sync (all if source_id is empty). The cache keeps its previous content.
func cancel_sync(source_id: String = "") -> void:
	for id in _queue:
		if source_id.is_empty() or id == source_id:
			_cancel[id] = true


## Download a source in the background (awaitable), cache raw pages, normalize, rebuild the index.
## Returns true on success (also when some collections failed but others are usable — see
## source.error). opts: force (bool, ignore conditional-request validators).
## Sources run one after another. Emits sync_progress / sync_finished / changed.
## A packaged source has nothing to download: sync() refuses it (sync_finished false, last_sync_result says
## why); its update is the package installed again.
func sync(source_id: String, opts: Dictionary = {}) -> bool:
	if not _manifests.has(source_id):
		return false
	if _queue.has(source_id):
		return false
	if is_packaged(source_id):
		var pkg_msg := tr("This source comes from a package. Install the package again to update or repair it.")
		_results[source_id] = {"ok": false, "cancelled": false, "partial": false, "message": pkg_msg}
		sync_finished.emit(source_id, false, pkg_msg)
		return false
	if needs_license_ack(source_id):
		var ack_msg := tr("The license must be confirmed first.")
		_status[source_id] = {"state": "idle", "error": ack_msg}
		_results[source_id] = {"ok": false, "cancelled": false, "partial": false, "message": ack_msg}
		sync_finished.emit(source_id, false, ack_msg)
		changed.emit()
		return false
	_queue.append(source_id)
	_cancel.erase(source_id)
	_status[source_id] = {"state": "queued", "progress": {"phase": "fetch", "label": "", "done": 0, "total": 0, "fraction": 0.0, "text": tr("Waiting …")}}
	changed.emit()
	while _queue[0] != source_id:
		await get_tree().process_frame
		if _cancel.has(source_id):
			break
	var res := _cancelled()
	if not _cancel.has(source_id) and _manifests.has(source_id):
		res = await _run_sync((_manifests[source_id] as Dictionary).duplicate(true), opts)
	_queue.erase(source_id)
	_cancel.erase(source_id)
	if _manifests.has(source_id):
		_status[source_id] = {"state": "idle"}
		if not res["ok"]:
			_status[source_id]["error"] = str(res["message"])
		_results[source_id] = {"ok": bool(res["ok"]), "cancelled": bool(res.get("cancelled", false)),
			"partial": bool(res.get("partial", false)), "message": str(res["message"])}
	sync_finished.emit(source_id, bool(res["ok"]), str(res["message"]))
	changed.emit()
	return bool(res["ok"])


## Rebuild entries + index of a source from the cached raw data (no network). Awaitable.
## Packaged sources have no raw data: false.
func renormalize(source_id: String) -> bool:
	if not _manifests.has(source_id) or _queue.has(source_id) or is_packaged(source_id):
		return false
	_queue.append(source_id)
	while _queue[0] != source_id:
		await get_tree().process_frame
	var src: Dictionary = (_manifests[source_id] as Dictionary).duplicate(true)
	var dir := _cache_dir(source_id)
	var fetched := int((_meta.get(source_id, {}) as Dictionary).get("fetched_at", 0))
	var res: Dictionary = await _in_thread(_normalize_source.bind(src, dir, fetched, [false]))
	_queue.erase(source_id)
	if res["ok"] and _manifests.has(source_id):
		_install_result(source_id, dir, res, {})
	changed.emit()
	return bool(res["ok"])


## Probe a manifest without installing it: fetches a small sample of its first collection(s).
## Returns {ok, error, total (items seen), samples: [{type, name, summary}]}.
func test_source(manifest: Dictionary) -> Dictionary:
	var err := validate_manifest(manifest)
	if not err.is_empty():
		return {"ok": false, "error": err, "total": 0, "samples": []}
	var src := manifest.duplicate(true)
	src["id"] = Store.slugify(str(src.get("id", src.get("name", "test"))), 40)
	var samples: Array = []
	var total := 0
	var errors := PackedStringArray()
	var done := {}
	for col in Map.collections_for(src):
		if samples.size() >= 8 or done.size() >= 3:
			break
		var items: Array = []
		if done.has(col["raw"]):
			items = done[col["raw"]]
		else:
			var r: Dictionary = await _fetch_collection(src, col, {}, "", {"probe": true}, [false], Callable())
			if not str(r["error"]).is_empty():
				errors.append("%s: %s" % [type_label(str(col["type"]), true), r["error"]])
				continue
			items = r["items"]
			done[col["raw"]] = items
			total += int(r.get("total", items.size()))
		var n := 0
		for it: Variant in items:
			if not Map.passes(it, col):
				continue
			var e := Norm.build(src, col, it)
			if e.is_empty():
				continue
			samples.append({"type": e["type"], "name": e["name"], "summary": e["summary"]})
			n += 1
			if n >= 3:
				break
	if samples.is_empty():
		return {"ok": false, "error": "; ".join(errors) if not errors.is_empty() else tr("No entries recognized (check the field mapping)."), "total": total, "samples": []}
	return {"ok": true, "error": "; ".join(errors), "total": total, "samples": samples}

# ---------------------------------------------------------------- sync internals

func _cancelled() -> Dictionary:
	return {"ok": false, "cancelled": true, "message": tr("Cancelled.")}


func _progress(source_id: String, phase: String, label: String, done: int, total: int, fraction: float, text: String) -> void:
	var info := {"phase": phase, "label": label, "done": done, "total": total, "fraction": clampf(fraction, 0.0, 1.0), "text": text}
	if _status.has(source_id):
		_status[source_id]["state"] = "syncing"
		_status[source_id]["progress"] = info
	sync_progress.emit(source_id, info)


func _run_sync(src: Dictionary, opts: Dictionary) -> Dictionary:
	var id := str(src["id"])
	var dir := _cache_dir(id)
	var cancel: Array = [false]
	var meta: Dictionary = (_meta.get(id, {}) as Dictionary).duplicate(true)
	var http: Dictionary = meta.get("http", {}) if meta.get("http") is Dictionary else {}
	if bool(opts.get("force", false)) or int(meta.get("schema_version", 0)) != SCHEMA_VERSION:
		http = {}
	var cols := Map.collections_for(src)
	var groups: Array[Dictionary] = []
	var seen := {}
	for col in cols:
		if not seen.has(col["raw"]):
			seen[col["raw"]] = true
			groups.append(col)
	if groups.is_empty():
		return {"ok": false, "message": tr("The source does not describe any collections.")}
	var errors := PackedStringArray()
	var fetched_any := false
	for gi in groups.size():
		if _cancel.has(id):
			return _cancelled()
		var col := groups[gi]
		var label := type_label(str(col["type"]), true)
		var base_fraction := float(gi) / float(groups.size()) * 0.9
		_progress(id, "fetch", label, 0, 0, base_fraction, tr("Loading %s …") % label)
		var on_progress := func(done: int, total: int) -> void:
			var part := (float(done) / float(total)) if total > 0 else 0.0
			_progress(id, "fetch", label, done, total, base_fraction + part * 0.9 / float(groups.size()),
				"%s: %d%s" % [label, done, (" / %d" % total) if total > 0 else ""])
		var raw_path := dir.path_join("raw/%s.json" % col["raw"])
		var r: Dictionary = await _fetch_collection(src, col, http, raw_path, opts, cancel, on_progress)
		if _cancel.has(id):
			cancel[0] = true
			return _cancelled()
		if not str(r["error"]).is_empty():
			errors.append("%s: %s" % [label, r["error"]])
			continue
		fetched_any = true
		if bool(r.get("not_modified", false)):
			continue
		var items: Array = r["items"]
		var wrote: bool = await _in_thread(func() -> bool: return Store.write_text(raw_path, JSON.stringify(items), false))
		if not wrote:
			errors.append(tr("%s: the cache could not be written.") % label)
			continue
		for u: String in r.get("validators", {}):
			http[u] = r["validators"][u]
	if not fetched_any:
		return {"ok": false, "message": "; ".join(errors) if not errors.is_empty() else tr("Nothing loaded.")}
	_progress(id, "normalize", "", 0, 0, 0.92, tr("Preparing entries …"))
	var now := int(Time.get_unix_time_from_system())
	var res: Dictionary = await _in_thread(_normalize_source.bind(src, dir, now, cancel))
	if _cancel.has(id):
		return _cancelled()
	if not res["ok"]:
		return {"ok": false, "message": str(res["error"])}
	if not _manifests.has(id):
		return {"ok": false, "message": tr("The source was removed.")}
	_install_result(id, dir, res, {"fetched_at": now, "http": http, "errors": Array(errors)})
	_progress(id, "normalize", "", int(res["count"]), int(res["count"]), 1.0, tr("%d entries") % int(res["count"]))
	if not errors.is_empty():
		return {"ok": true, "partial": true, "message": tr("%d entries loaded. Some parts failed: %s") % [int(res["count"]), "; ".join(errors)]}
	return {"ok": true, "message": tr("%d entries loaded.") % int(res["count"])}


## Take over a normalization result: meta.json, in-memory index, bucket cache.
func _install_result(id: String, dir: String, res: Dictionary, extra: Dictionary) -> void:
	var meta: Dictionary = (_meta.get(id, {}) as Dictionary).duplicate(true)
	meta["schema_version"] = SCHEMA_VERSION
	meta["count"] = res["count"]
	meta["counts"] = res["counts"]
	meta["lang"] = str(res.get("lang", I18n.language))
	meta["manifest_hash"] = JSON.stringify(_manifests[id]).md5_text()
	for k: Variant in extra:
		meta[k] = extra[k]
	if meta.has("fetched_at"):
		meta["fetched_iso"] = Time.get_datetime_string_from_unix_time(int(meta["fetched_at"]))
	Store.write_json(dir.path_join("meta.json"), meta)
	_meta[id] = meta
	for path: String in _buckets.keys():
		if path.begins_with(dir):
			_buckets.erase(path)
			_bucket_order.erase(path)
	_load_index(id)
	_drop_old_buckets(id, dir)
	_rebuild()


## Bucket files of the previous cache go only now: the index on disk and the one in memory no longer name them.
func _drop_old_buckets(id: String, dir: String) -> void:
	var used := {}
	for row: Dictionary in _src_rows.get(id, []):
		used["%s.%d.json" % [row["type"], int(row["_b"])]] = true
	if used.is_empty():
		return
	for fn in Store.list_files(dir.path_join("entries"), "json"):
		if not used.has(fn):
			DirAccess.remove_absolute(dir.path_join("entries").path_join(fn))


func _is_local(url: String) -> bool:
	return url.begins_with("file://") or url.begins_with("/") or url.begins_with("user://") or url.begins_with("res://") \
		or (url.length() > 2 and url[1] == ":")


func _in_thread(c: Callable) -> Variant:
	return await Store.run_async(c, "Compendium")


## One HTTP request with retry + exponential backoff on 429 / 5xx / network errors.
func _request(url: String, headers: Array, interval_ms: int) -> Dictionary:
	var res := {}
	for attempt in MAX_RETRIES + 1:
		var o := {"headers": headers, "timeout": 60.0, "min_interval_ms": interval_ms}
		if _fetcher.is_valid():
			res = await _fetcher.call(url, o)
		else:
			res = await Http.fetch(url, o)
		var code := int(res.get("code", 0))
		if bool(res.get("ok", false)):
			return res
		if not (code == 429 or code >= 500 or code == 0) or attempt == MAX_RETRIES:
			break
		var wait := retry_base_sec * pow(2.0, attempt)
		var ra := str((res.get("headers", {}) as Dictionary).get("retry-after", ""))
		if ra.is_valid_int():
			wait = clampf(float(ra.to_int()), wait, 30.0)
		if wait > 0.0:
			await get_tree().create_timer(wait).timeout
		else:
			await get_tree().process_frame
	return res


func _cond_headers(url: String, http: Dictionary, raw_path: String) -> Array:
	var h: Array = ["Accept: application/json"]
	var v: Variant = http.get(url)
	if v is Dictionary and not raw_path.is_empty() and FileAccess.file_exists(raw_path):
		if not str(v.get("etag", "")).is_empty():
			h.append("If-None-Match: " + str(v["etag"]))
		elif not str(v.get("last_modified", "")).is_empty():
			h.append("If-Modified-Since: " + str(v["last_modified"]))
	return h


func _validators(res: Dictionary) -> Dictionary:
	var h: Dictionary = res.get("headers", {})
	var out := {}
	if h.has("etag"):
		out["etag"] = h["etag"]
	if h.has("last-modified"):
		out["last_modified"] = h["last-modified"]
	return out


static func _parse_json_bytes(body: PackedByteArray) -> Variant:
	var j := JSON.new()
	if j.parse(body.get_string_from_utf8()) != OK:
		return null
	return j.data


static func _read_json_file(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(path)) != OK:
		return null
	return j.data


func _with_params(url: String, params: Dictionary) -> String:
	if params.is_empty():
		return url
	var parts := PackedStringArray()
	for k: String in params:
		parts.append("%s=%s" % [k.uri_encode(), str(params[k]).uri_encode().replace("%2C", ",")])
	return url + ("&" if url.contains("?") else "?") + "&".join(parts)


## Fetch all raw items of one collection.
## Returns {error, items: Array, total, not_modified: bool, validators: {url: {etag, last_modified}}}.
func _fetch_collection(src: Dictionary, col: Dictionary, http: Dictionary, raw_path: String, opts: Dictionary, cancel: Array, on_progress: Callable) -> Dictionary:
	var probe := bool(opts.get("probe", false))
	var rps := maxf(0.5, float(src.get("rate_limit_rps", 4)))
	var interval := int(1000.0 / rps)
	var url := str(col["url"])
	var params: Dictionary = (col["params"] as Dictionary).duplicate()
	var out := {"error": "", "items": [], "total": 0, "not_modified": false, "validators": {}}
	var id := str(src.get("id", ""))
	match str(col["adapter"]):
		"open5e_v2":
			if probe:
				params["limit"] = "5"
			var results_path := str(Map.resolve(src, "pagination.results_path|=results"))
			var next_path := str(Map.resolve(src, "pagination.next_path|=next"))
			var page_url := _with_params(url, params)
			var first := true
			var items: Array = []
			var guard := 0
			while not page_url.is_empty() and guard < 400:
				guard += 1
				if _cancel.has(id):
					return out
				var headers := _cond_headers(page_url, http, raw_path) if first else ["Accept: application/json"]
				var res := await _request(page_url, headers, interval)
				if int(res.get("code", 0)) == 304 and first:
					out["not_modified"] = true
					return out
				if not bool(res.get("ok", false)):
					out["error"] = str(res.get("error", tr("Error")))
					return out
				var body: PackedByteArray = res.get("body", PackedByteArray())
				var page: Variant = await _in_thread(_parse_json_bytes.bind(body))
				if not (page is Dictionary):
					out["error"] = tr("The response is not a JSON object.")
					return out
				var list: Variant = Map.resolve(page, results_path)
				if not (list is Array):
					out["error"] = tr("Field “%s” is missing in the response.") % results_path
					return out
				items.append_array(list)
				if first:
					(out["validators"] as Dictionary)[page_url] = _validators(res)
					first = false
				var total := int(page.get("count", items.size())) if (page.get("count") is float or page.get("count") is int) else items.size()
				out["total"] = total
				if on_progress.is_valid():
					on_progress.call(items.size(), total)
				var next: Variant = Map.resolve(page, next_path)
				page_url = str(next) if next is String and not probe else ""
			out["items"] = items
		"json_file":
			var data: Variant = null
			if _is_local(url):
				var p := url.trim_prefix("file://")
				data = await _in_thread(_read_json_file.bind(p))
				if data == null:
					out["error"] = tr("File unreadable or not valid JSON: %s") % p
					return out
			else:
				var full := _with_params(url, params)
				var res2 := await _request(full, _cond_headers(full, http, raw_path), interval)
				if int(res2.get("code", 0)) == 304:
					out["not_modified"] = true
					return out
				if not bool(res2.get("ok", false)):
					out["error"] = str(res2.get("error", tr("Error")))
					return out
				var body2: PackedByteArray = res2.get("body", PackedByteArray())
				data = await _in_thread(_parse_json_bytes.bind(body2))
				if data == null:
					out["error"] = tr("The response is not valid JSON.")
					return out
				(out["validators"] as Dictionary)[full] = _validators(res2)
			var root := str(col.get("root_path", src.get("root_path", "")))
			if not root.is_empty():
				data = Map.resolve(data, root)
			if data is Dictionary:
				# {results: [...]} envelopes and {key: item} maps
				var d: Dictionary = data
				if d.get("results") is Array:
					data = d["results"]
				else:
					var vals: Array = []
					for k: Variant in d:
						if d[k] is Dictionary:
							var item: Dictionary = d[k]
							if not item.has("key") and not item.has("index") and not item.has("id"):
								item["key"] = str(k)
							vals.append(item)
					data = vals
			if not (data is Array):
				out["error"] = tr("No list of entries found.") if root.is_empty() else tr("No list of entries found at “%s”.") % root
				return out
			out["items"] = data
			out["total"] = (data as Array).size()
			if on_progress.is_valid():
				on_progress.call(out["total"], out["total"])
		"json_index":
			var res3 := await _request(url, _cond_headers(url, http, raw_path), interval)
			if int(res3.get("code", 0)) == 304:
				out["not_modified"] = true
				return out
			if not bool(res3.get("ok", false)):
				out["error"] = str(res3.get("error", tr("Error")))
				if int(res3.get("code", 0)) == 403:
					out["error"] = tr("%s (request limit of the index server reached — try again later)") % out["error"]
				return out
			var body3: PackedByteArray = res3.get("body", PackedByteArray())
			var index: Variant = await _in_thread(_parse_json_bytes.bind(body3))
			var listing: Variant = Map.resolve(index, str(col.get("index_path", src.get("index_path", "tree"))))
			if not (listing is Array):
				out["error"] = tr("The index does not contain a list.")
				return out
			var name_key := str(col.get("index_name", src.get("index_name", "path")))
			var suffix := str(col.get("match", src.get("match", ".json")))
			var tpl := str(col.get("entry_url", src.get("entry_url", "")))
			var max_entries := int(col.get("max_entries", src.get("max_entries", 2000)))
			var wanted: Array = []
			for el: Variant in listing:
				var path := str(el.get(name_key, "")) if el is Dictionary else str(el)
				if path.is_empty() or not path.ends_with(suffix) or path.get_file().begins_with("_"):
					continue
				wanted.append([path, str(el.get("sha", "")) if el is Dictionary else ""])
				if wanted.size() >= (2 if probe else max_entries):
					break
			# reuse unchanged entries from the previous raw file (same blob sha)
			var old := {}
			if not raw_path.is_empty() and not probe:
				var prev: Variant = await _in_thread(_read_json_file.bind(raw_path))
				if prev is Array:
					for it: Variant in prev:
						if it is Dictionary and not str(it.get("_sha", "")).is_empty():
							old[str(it.get("_ref", ""))] = it
			var items3: Array = []
			var failed := 0
			for i in wanted.size():
				if _cancel.has(id):
					return out
				var path2: String = wanted[i][0]
				var sha: String = wanted[i][1]
				var reuse: Variant = old.get(path2)
				if reuse is Dictionary and not sha.is_empty() and str(reuse.get("_sha", "")) == sha:
					items3.append(reuse)
				else:
					var eurl := tpl.replace("{path}", path2.uri_encode().replace("%2F", "/"))
					var r := await _request(eurl, ["Accept: application/json"], interval)
					var item2: Variant = Http.json(r) if bool(r.get("ok", false)) else null
					if item2 is Dictionary:
						item2["_ref"] = path2
						item2["_sha"] = sha
						items3.append(item2)
					else:
						failed += 1
						if failed > maxi(5, wanted.size() / 5):
							out["error"] = tr("Too many failed requests (%s).") % str(r.get("error", ""))
							return out
				if on_progress.is_valid() and (i % 5 == 4 or i == wanted.size() - 1):
					on_progress.call(i + 1, wanted.size())
			out["items"] = items3
			out["total"] = wanted.size()
			(out["validators"] as Dictionary)[url] = _validators(res3)
		_:
			out["error"] = tr("Unknown source type: %s") % str(col["adapter"])
	return out


## Worker thread: raw files -> entries buckets + index.json. Returns {ok, error, count, counts}.
static func _normalize_source(src: Dictionary, dir: String, fetched_at: int, cancel: Array) -> Dictionary:
	var lang := I18n.language
	var by_type := {}
	var seen := {}
	var raw_cache := {}
	for col in Map.collections_for(src):
		var key := str(col["raw"])
		if not raw_cache.has(key):
			raw_cache[key] = _read_json_file(dir.path_join("raw/%s.json" % key))
		var raw: Variant = raw_cache[key]
		if not (raw is Array):
			continue
		var type := str(col["type"])
		if not by_type.has(type):
			by_type[type] = []
		for item: Variant in raw:
			if cancel[0] or Store.quitting():
				return {"ok": false, "error": I18n.t("Cancelled."), "count": 0, "counts": {}}
			if not Map.passes(item, col):
				continue
			var e := Norm.build(src, col, item, fetched_at)
			if e.is_empty():
				continue
			var id := str(e["id"])
			if seen.has(id):
				var n := 2
				while seen.has("%s-%d" % [id, n]):
					n += 1
				id = "%s-%d" % [id, n]
				e["id"] = id
			seen[id] = true
			(by_type[type] as Array).append(e)
	if seen.is_empty():
		return {"ok": false, "error": I18n.t("No entries recognized (check the field mapping or the source)."), "count": 0, "counts": {}}
	var res := _write_cache(str(src["id"]), dir, by_type)
	res["lang"] = lang
	return res


## Worker thread: normalized entries by type -> entries buckets + index.json (rows sorted by name; an English
## name_en that differs from the name goes into the row as well). The buckets of the cache in use are not touched: the new
## ones get numbers that are free, and index.json, written last, switches over. So index and entries always belong together,
## also after a crash in between. _install_result() removes the old buckets. Returns {ok, error, count, counts}.
static func _write_cache(source_id: String, dir: String, by_type: Dictionary) -> Dictionary:
	var rows: Array = []
	var counts := {}
	var written := PackedStringArray()
	var prefix_len := source_id.length() + 1
	var entries_dir := dir.path_join("entries")
	var next := {}                            # type -> first free bucket number
	for fn in Store.list_files(entries_dir, "json"):
		var type_of := fn.get_slice(".", 0)
		next[type_of] = maxi(int(next.get(type_of, 0)), fn.get_slice(".", 1).to_int() + 1)
	for type: String in by_type:
		var list: Array = by_type[type]
		if list.is_empty():
			continue
		list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
		counts[type] = list.size()
		var bucket := {}
		var bi := int(next.get(type, 0))
		for i in list.size():
			var e: Dictionary = list[i]
			var id2 := str(e["id"])
			bucket[id2] = e
			var row: Array = [id2.substr(prefix_len + type.length() + 1), type, e["name"], e["summary"], e["tags"], e["num"], bi]
			var en := str(e.get("name_en", ""))
			if not en.is_empty() and en != str(e["name"]):
				row.append(en)
			rows.append(row)
			e.erase("num")
			if bucket.size() >= BUCKET_SIZE or i == list.size() - 1:
				var fn := "%s.%d.json" % [type, bi]
				written.append(entries_dir.path_join(fn))
				if Store.quitting() or not Store.write_text(entries_dir.path_join(fn), JSON.stringify(bucket), false):
					_remove_files(written)
					return {"ok": false, "error": I18n.t("The cache could not be written."), "count": 0, "counts": {}}
				bucket = {}
				bi += 1
	if not Store.write_text(dir.path_join("index.json"), JSON.stringify({"v": SCHEMA_VERSION, "source": source_id, "rows": rows}), false):
		_remove_files(written)
		return {"ok": false, "error": I18n.t("The index could not be written."), "count": 0, "counts": {}}
	return {"ok": true, "error": "", "count": rows.size(), "counts": counts}


static func _remove_files(paths: PackedStringArray) -> void:
	for p in paths:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)

# ================================================================ own entries

func _own_path() -> String:
	return _root().path_join("own/entries.json")


func _load_own() -> void:
	_own.clear()
	var d: Variant = Store.read_json(_own_path(), {})
	if d is Dictionary and d.get("entries") is Dictionary:
		for k: Variant in d["entries"]:
			var e: Variant = d["entries"][k]
			if e is Dictionary and str(k).begins_with(OWN + ":") and OWN_TYPES.has(str(e.get("type", ""))):
				(e as Dictionary)["id"] = str(k)
				_own[str(k)] = e
	_index_own()


func _index_own() -> void:
	var rows: Array = []
	var ids := {}
	for id: String in _own:
		var e: Dictionary = _own[id]
		var name := str(e.get("name", ""))
		var row := {
			"id": id, "source": OWN, "system": str(e.get("system", "")), "srd": false, "type": str(e["type"]), "name": name, "name_en": name,
			"summary": str(e.get("summary", "")), "tags": e["tags"] if e.get("tags") is Array else [], "num": float(e.get("num", 0.0)),
			"license": "", "_b": 0, "own": true,
		}
		rows.append(row)
		ids[id] = row
	_src_rows[OWN] = rows
	_src_ids[OWN] = ids


func is_own(id: String) -> bool:
	return id.begins_with(OWN + ":")


## An own entry as stored (a copy; {} if unknown): {id, source: "own", system, type, name, summary, tags, num, data,
## body_md, own: true}. `data` uses the same keys as the entries of the sources (spell: level, school, classes,
## casting_time, range, components, duration, concentration, ritual; item / magic_item: category, rarity, attunement,
## cost, weight; …), so renderers, links and the character sheet treat it like any other entry.
func own_entry(id: String) -> Dictionary:
	if not _own.has(id):
		return {}
	var e: Dictionary = (_own[id] as Dictionary).duplicate(true)
	e["source"] = OWN
	e["own"] = true
	return e


## Creates (id "" / missing) or changes an own entry. Needs a type of OWN_TYPES and a name. Returns its id, "" when refused.
func own_save(entry: Dictionary) -> String:
	var type := str(entry.get("type", ""))
	var name := str(entry.get("name", "")).strip_edges()
	if not OWN_TYPES.has(type) or name.is_empty():
		return ""
	var id := str(entry.get("id", ""))
	if id.is_empty() or not _own.has(id):
		id = "%s:%s:%s" % [OWN, type, Store.new_id()]
	var data: Dictionary = (entry["data"] as Dictionary).duplicate(true) if entry.get("data") is Dictionary else {}
	var e := {
		"id": id, "type": type, "name": name, "system": str(entry.get("system", "")), "summary": str(entry.get("summary", "")).strip_edges(),
		"data": data, "body_md": str(entry.get("body_md", "")), "tags": Norm.own_tags(type, data), "num": Norm.own_num(type, data),
	}
	_own[id] = e
	_save_own()
	return id


func own_delete(id: String) -> void:
	if not _own.has(id):
		return
	_own.erase(id)
	if _fav.has(id):
		_fav.erase(id)
		_save_state()
	_save_own()


func _save_own() -> void:
	var out := {}
	for id: String in _own:
		var e: Dictionary = (_own[id] as Dictionary).duplicate(true)
		e.erase("id")
		out[id] = e
	Store.ensure_dir(_own_path().get_base_dir())
	Store.write_json(_own_path(), {"version": 1, "entries": out})
	_index_own()
	_rebuild()
	changed.emit()

# ================================================================ compendium packages

## Check a compendium package (parsed JSON). Returns "" or an English error (one of PACKAGE_ERRORS; the last
## one is a template with the id). Every entry needs a known type and a name.
func validate_package(data: Variant) -> String:
	if not (data is Dictionary) or str((data as Dictionary).get("kind", "")) != PACKAGE_KIND or not ((data as Dictionary).get("manifest") is Dictionary):
		return PACKAGE_ERRORS[0]
	var p: Dictionary = data
	if Store.i(p.get("format", 0)) != PACKAGE_FORMAT:
		return PACKAGE_ERRORS[1]
	var m: Dictionary = p["manifest"]
	if _pkg_re == null:
		_pkg_re = RegEx.create_from_string("^[a-z0-9][a-z0-9_-]{0,39}$")
	if not (m.get("id") is String) or _pkg_re.search(str(m["id"])) == null:
		return PACKAGE_ERRORS[2]
	if not (m.get("name") is String) or str(m["name"]).strip_edges().is_empty():
		return PACKAGE_ERRORS[3]
	if not (p.get("entries") is Array) or (p["entries"] as Array).is_empty():
		return PACKAGE_ERRORS[4]
	for e: Variant in p["entries"]:
		if not (e is Dictionary) or not TYPES.has(str((e as Dictionary).get("type", ""))) \
				or not ((e as Dictionary).get("name") is String) or str(e["name"]).strip_edges().is_empty():
			return PACKAGE_ERRORS[5]
		if (e as Dictionary).has("data") and not (e["data"] is Dictionary):
			return PACKAGE_ERRORS[5]
	return ""


## Parsed JSON of a package file chosen by the user (null if missing or not JSON). Unlike Store.read_json it leaves a
## broken file alone (no backup copy next to it, no warning toast): it is not the app's own file.
static func read_package_file(path: String) -> Variant:
	return _read_json_file(path) if not path.is_empty() else null


## Install a compendium package from a file (await): manifest (type "packaged") + cache from its entries. A package
## of an installed id is replaced (an update; it keeps the source's switch). Nothing else is switched: on a first install
## "twins" lists the enabled SRD sources of the same system in another language (both on = every entry twice) – the
## user decides which stay active (choose_active()).
## origin: "file" (picked by the user) | "official" (downloaded from the app's repository).
## data: the file's content when the caller has read it already (read_package_file).
## Returns {ok, id, name, error (translated), replaced (bool), twins: [{id, name}], switched_off: [] (kept for callers)}.
func install_package(path: String, origin: String = "file", data: Variant = null) -> Dictionary:
	if data == null:
		data = await _in_thread(read_package_file.bind(path))
	if data == null:
		return _pkg_fail(PACKAGE_ERRORS[6])
	var err: String = await _in_thread(validate_package.bind(data))
	if not err.is_empty():
		return _pkg_fail(err)
	var pkg: Dictionary = data
	var pm: Dictionary = pkg["manifest"]
	var id := str(pm["id"])
	if _manifests.has(id) and not is_packaged(id):
		var taken := _pkg_fail("", id)
		taken["error"] = I18n.t(PACKAGE_ERRORS[8]) % id
		return taken
	if _queue.has(id):
		return _pkg_fail(PACKAGE_ERRORS[7], id)
	var replaced := _manifests.has(id)
	var man := {}
	for k: String in ["name", "system", "language", "license", "license_url", "attribution", "homepage", "source_url", "distance_unit", "updated"]:
		man[k] = str(pm.get(k, "")) if pm.get(k) != null else ""
	man["id"] = id
	man["name"] = str(man["name"]).strip_edges()
	if str(man["system"]).is_empty():
		man["system"] = "custom"
	if str(man["language"]).is_empty():
		man["language"] = "en"
	man["description"] = pm["description"] if pm.get("description") is Dictionary else str(pm.get("description", ""))
	man["srd"] = bool(pm.get("srd", false))
	man["type"] = PACKAGED
	man["package_version"] = str(pm.get("version", ""))
	man["provider"] = "official" if origin == "official" else "file"
	man["refresh_days"] = 0
	man["enabled"] = bool((_manifests[id] as Dictionary).get("enabled", true)) if replaced else true
	if replaced and (_manifests[id] as Dictionary).get("switched_off") is Array:
		man["switched_off"] = (_manifests[id] as Dictionary)["switched_off"]      # an update keeps what to switch on again
	var dir := _cache_dir(id)
	var res: Dictionary = await _in_thread(_write_package.bind(id, dir, str(man["system"]), str(man["license"]), pkg["entries"]))
	if not bool(res["ok"]):
		return _pkg_fail(PACKAGE_ERRORS[7], id)
	if not Store.write_json(_sources_dir().path_join(id + ".json"), man, true, false):
		return _pkg_fail(PACKAGE_ERRORS[7], id)
	_manifests[id] = man
	_status.erase(id)
	_results.erase(id)
	res["lang"] = str(man["language"])
	_install_result(id, dir, res, {"fetched_at": int(Time.get_unix_time_from_system()), "package_version": man["package_version"], "origin": man["provider"], "errors": []})
	var twins: Array = [] if replaced else twins_of(id)
	changed.emit()
	return {"ok": true, "id": id, "name": str(man["name"]), "error": "", "replaced": replaced, "twins": twins, "switched_off": []}


## Worker: a package's entries into the cache – ids of this source, defaults filled; ids that do not fit get one from the
## (English) name. -> _write_cache()
static func _write_package(id: String, dir: String, system: String, license: String, entries: Array) -> Dictionary:
	var by_type := {}
	var seen := {}
	for v: Variant in entries:
		var e: Dictionary = (v as Dictionary).duplicate(true)
		var type := str(e["type"])
		var eid := str(e.get("id", ""))
		var parts := eid.split(":", true, 2)
		if parts.size() < 3 or parts[0] != id or parts[1] != type or parts[2].is_empty():
			eid = "%s:%s:%s" % [id, type, Store.slugify(str(e.get("name_en", e["name"])), 80)]
		var base := eid
		var n := 2
		while seen.has(eid):
			eid = "%s-%d" % [base, n]
			n += 1
		seen[eid] = true
		e["id"] = eid
		e["source"] = id
		e["system"] = system
		e["name"] = str(e["name"]).strip_edges()
		e["name_local"] = str(e.get("name_local", e["name"]))
		e["summary"] = str(e.get("summary", "")) if e.get("summary") != null else ""
		e["tags"] = (e["tags"] as Array).map(func(t: Variant) -> String: return str(t)) if e.get("tags") is Array else []
		e["num"] = float(e.get("num", 0.0)) if (e.get("num") is float or e.get("num") is int) else 0.0
		if not (e.get("data") is Dictionary):
			e["data"] = {}
		e["body_md"] = str(e.get("body_md", "")) if e.get("body_md") != null else ""
		if str(e.get("license", "")).is_empty():
			e["license"] = license
		if not by_type.has(type):
			by_type[type] = []
		(by_type[type] as Array).append(e)
	return _write_cache(id, dir, by_type)


## Failed install result; err is an English catalog key.
func _pkg_fail(err: String, id: String = "") -> Dictionary:
	return {"ok": false, "id": id, "name": "", "error": I18n.t(err) if not err.is_empty() else "", "replaced": false, "twins": [], "switched_off": []}


## The enabled SRD sources of the same system as package `id` whose content is in another language (the English SRD 5.2
## next to the German package): with both on, every entry is listed twice. -> [{id, name}]
func twins_of(id: String) -> Array:
	var man: Dictionary = _manifests.get(id, {})
	var out: Array = []
	if not bool(man.get("srd", false)):
		return out
	var lang := str(man.get("language", "en")).get_slice("-", 0)
	for sid: String in _manifests.keys():
		var m: Dictionary = _manifests[sid]
		if sid == id or not bool(m.get("enabled", true)) or str(m.get("system", "")) != str(man.get("system", "")) or not is_srd_source(sid):
			continue
		if str(m.get("language", "en")).get_slice("-", 0) != lang:
			out.append({"id": sid, "name": str(m.get("name", sid))})
	return out


## The user's choice after installing package `id` next to its twins: keep "package" (twins off; removing the package
## switches them on again), "other" (the package off) or "both" (nothing changes). Switches stay editable in the sources tab.
func choose_active(id: String, keep: String) -> void:
	match keep:
		"package":
			_switch_off_twins(id)
			changed.emit()
		"other":
			set_source_enabled(id, false)


## Switch off the twins of package `id` (twins_of) and remember them in its manifest. Returns their names.
func _switch_off_twins(id: String) -> Array:
	var man: Dictionary = _manifests.get(id, {})
	var out: Array = []
	var ids: Array = []
	for t: Dictionary in twins_of(id):
		var sid := str(t["id"])
		var m: Dictionary = _manifests[sid]
		m["enabled"] = false
		Store.write_json(_sources_dir().path_join(sid + ".json"), m)
		out.append(str(m.get("name", sid)))
		ids.append(sid)
	if not out.is_empty():
		# remembered: removing the package switches them on again
		man["switched_off"] = ids
		Store.write_json(_sources_dir().path_join(id + ".json"), man)
		_rebuild()
	return out


## Compendium packages offered in the app's repository (await; OfficialPacks entries of type "compendium_source")
## with mark_package_offer() filled in. [] = the list could not be loaded (OfficialPacks.is_loaded() false) or none.
func official_packages() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Variant in await OfficialPacks.entries(PACKAGE_KIND):
		if not (e is Dictionary) or str((e as Dictionary).get("id", "")).is_empty():
			continue
		var o: Dictionary = (e as Dictionary).duplicate(true)
		mark_package_offer(o)
		out.append(o)
	return out


## Fill an offer's installed state: installed (package version, "?" without one, "" = not installed), update (the
## offer is newer than the installed official package) and own (a source with that id that is not the official
## package – a package file or another source: installing the offer replaces a package file, so ask first).
func mark_package_offer(o: Dictionary) -> void:
	var id := str(o.get("id", ""))
	var have: Dictionary = _manifests.get(id, {})
	var ver := str(have.get("package_version", ""))
	var official := not have.is_empty() and is_packaged(id) and str(have.get("provider", "")) == "official"
	o["installed"] = ("?" if ver.is_empty() else ver) if not have.is_empty() else ""
	o["own"] = not have.is_empty() and not official
	o["update"] = official and OfficialPacks.is_newer(str(o.get("version", "")), ver)


## Download a package offered in the app's repository and install it (await). The download is checked against the
## sha256 of the index (OfficialPacks.download). -> install_package() result
func install_official_package(entry: Dictionary) -> Dictionary:
	var d: Dictionary = await OfficialPacks.download(entry)
	if not bool(d.get("ok", false)):
		return _pkg_fail(str(d.get("error", "")))
	var r: Dictionary = await install_package(str(d["path"]), "official")
	DirAccess.remove_absolute(str(d["path"]))
	return r


## Markdown paragraphs for the licence notes (Settings → About): one per installed packaged source with its name,
## licence and full attribution. "" without packages. Labels are translated; names and attributions are package data.
func about_text() -> String:
	var parts := PackedStringArray()
	for s in sources():
		if not bool(s.get("packaged", false)):
			continue
		var head := I18n.t("**Compendium package “%s”**") % str(s["name"]).replace("*", "")
		if not str(s.get("license", "")).is_empty():
			head += " – " + I18n.t("License: %s") % str(s["license"])
		parts.append(head)
		var attr := str(s.get("attribution", "")).strip_edges()
		if not attr.is_empty():
			parts.append("> " + attr.replace("\n", " "))
	return "\n\n".join(parts)
