class_name MarketSources
extends RefCounted
## The marketplace sources of the workspace: one file per source, <workspace>/market/sources/<id>.json (format:
## MarketSourceFile, market/README.md), seeded from the built-in defaults below. Copies of GitHub repositories
## (MarketRepo) live in sub-folders. <workspace>/market/sources.json only keeps the app's state: order, switched-off
## sources, seeded defaults, repositories. API keys are NOT stored in the workspace (it may be synced / shared) but in the
## keychain, or without one in the app settings (user://settings.json → "market_keys", which else only names the sources with a key).

const FILE_VERSION := 2


static func path() -> String:
	return App.ws("market", "sources.json")


static func dir() -> String:
	return App.ws("market", "sources")


## Files in the sources folder that could not be read: [[file name, reason]] (shown in the Sources tab).
static var problems: Array = []


static func _state() -> Dictionary:
	var raw: Variant = Store.read_json(path(), null)
	var st := {"version": FILE_VERSION, "seeded": [], "order": [], "disabled": [], "repos": []}
	if raw is Dictionary:
		for k: String in st:
			if (raw as Dictionary).has(k) and typeof(raw[k]) == typeof(st[k]):
				st[k] = raw[k]
	return st


## All sources (normalized), in the user's order. Seeds the folder on first use and adds built-in defaults of a newer app
## version (defaults the user removed stay removed). Built-in defaults are written in the active language (found by id
## only); their untouched texts follow the language. The single list of older versions is split into files once.
static func load_all() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var defs := defaults()
	var raw: Variant = Store.read_json(path(), null)
	var old_list: Variant = raw if raw is Array else ((raw as Dictionary).get("sources") if raw is Dictionary else null)
	var st := _state()
	var dirty := raw == null or old_list is Array
	if old_list is Array:
		for s: Variant in old_list:
			if s is Dictionary and (raw is Array or not str((s as Dictionary).get("id", "")).is_empty()):
				out.append(normalize(s))
		if raw is Dictionary:
			Store.write_json(App.ws("market", "sources-v1.json"), raw)      # the list as it was
	problems.clear()
	for rec: Array in _files():
		var s := read_file(rec[0], rec[1])
		if s.has("error"):
			problems.append([str(rec[0]).get_file(), str(s["error"])])
		elif find(out, str(s["id"])).is_empty():
			s["enabled"] = not (st["disabled"] as Array).has(s["id"])
			out.append(s)
	for s in out:
		if bool(s["builtin"]) and (localize_builtin(s) or upgrade_builtin(s, defs)):
			dirty = true
	var seeded: Array = st["seeded"]
	for d in defs:
		if seeded.has(d["id"]):
			continue
		seeded.append(d["id"])
		dirty = true
		if find(out, str(d["id"])).is_empty():
			out.append(d)
	if not (old_list is Array):
		var order: Array = st["order"]
		var rank := {}
		for i in out.size():
			var at := order.find(out[i]["id"])
			rank[out[i]["id"]] = at if at >= 0 else order.size() + i
		out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(rank[a["id"]]) < int(rank[b["id"]]))
	if dirty:
		_write(out, seeded)
	return out


## [[path, repo id ("" = own file)]] of all source files.
static func _files() -> Array:
	var out: Array = []
	if not DirAccess.dir_exists_absolute(dir()):
		return out
	for f in DirAccess.get_files_at(dir()):
		if f.get_extension().to_lower() == "json" and not f.begins_with("."):
			out.append([dir().path_join(f), ""])
	for rec: Variant in _state()["repos"]:
		if rec is Dictionary and DirAccess.dir_exists_absolute(MarketRepo.dir_of(rec)):
			for f in DirAccess.get_files_at(MarketRepo.dir_of(rec)):
				if f.ends_with(".json"):
					out.append([MarketRepo.dir_of(rec).path_join(f), str(rec["id"])])
	return out


## One source file as a descriptor, or {error}.
static func read_file(p: String, repo: String = "") -> Dictionary:
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(p)) != OK:
		return {"error": I18n.t("not valid JSON (line %d)") % (json.get_error_line() + 1)}
	var id := p.get_file().get_basename()
	var opts := {"id": id, "name": id, "trusted": repo.is_empty()}
	if json.data is Dictionary and (json.data as Dictionary).has("file_url"):
		opts["file_url"] = str(json.data["file_url"])
	var s := MarketSourceFile.from_doc(json.data, opts)
	if s.has("error"):
		return s
	s = normalize(s)
	if not repo.is_empty():
		s["id"] = id                         # never the id a file from the internet claims
		s["repo"] = repo
	return s


## Imports source files chosen or dropped by the user. -> {added: [names], errors: [texts]}
static func import_files(paths: PackedStringArray) -> Dictionary:
	var out := {"added": [], "errors": []}
	var list := load_all()
	for p in paths:
		var s := read_file(p)
		if s.has("error"):
			(out["errors"] as Array).append("%s: %s" % [p.get_file(), s["error"]])
			continue
		s["builtin"] = false
		s["file_url"] = ""
		var base := Store.slugify(str(s["id"]))
		if base.is_empty():
			base = "source"
		var id := base
		var n := 2
		while not find(list, id).is_empty():
			id = "%s-%d" % [base, n]
			n += 1
		s["id"] = id
		s["enabled"] = true
		list.append(s)
		(out["added"] as Array).append(str(s["name"]))
	if not (out["added"] as Array).is_empty():
		save_all(list)
	return out


# ---------------------------------------------------------------- GitHub repositories

static func repos() -> Array:
	_seed_official()
	return (_state()["repos"] as Array).filter(func(r: Variant) -> bool: return r is Dictionary and (r as Dictionary).has("id"))


## The app's own packages (official-packages/ of its repository) are a source from the start; removed, they stay removed.
const OFFICIAL := "Ga-Re/Table-Imp/tree/main/official-packages"


static func _seed_official() -> void:
	var st := _state()
	if (st["seeded"] as Array).has("official-packages"):
		return
	var rec := MarketRepo.parse_address(OFFICIAL)
	if rec.is_empty():
		return
	rec["name"] = "Table Imp – official packages"
	(st["seeded"] as Array).append("official-packages")
	if not (st["repos"] as Array).any(func(r: Variant) -> bool: return r is Dictionary and str((r as Dictionary).get("id", "")) == str(rec["id"])):
		(st["repos"] as Array).append(rec)
	Store.write_json(path(), st)


static func save_repo(rec: Dictionary) -> void:
	var st := _state()
	var list: Array = (st["repos"] as Array).filter(func(r: Variant) -> bool: return r is Dictionary and str((r as Dictionary).get("id", "")) != str(rec["id"]))
	list.append(rec)
	st["repos"] = list
	Store.write_json(path(), st)


static func remove_repo(id: String) -> void:
	var st := _state()
	for r: Variant in st["repos"]:
		if r is Dictionary and str((r as Dictionary).get("id", "")) == id:
			Store.remove_recursive(MarketRepo.dir_of(r))
	st["repos"] = (st["repos"] as Array).filter(func(r: Variant) -> bool: return r is Dictionary and str((r as Dictionary).get("id", "")) != id)
	Store.write_json(path(), st)

# ---------------------------------------------------------------- built-in texts and fields

## Curated texts of a built-in source (name, description, author, tags, license name /
## attribution, download labels) that still equal a shipped default — in any language — are
## switched to the active language. Texts the user edited never match and stay untouched.
## Returns true if something changed.
static func localize_builtin(s: Dictionary) -> bool:
	var changed := false
	for k: String in ["name", "description", "author", "browser_hint", "browser_note", "license_notice"]:
		if s.get(k) is String and _relocalize(s, k):
			changed = true
	if s.get("license") is Dictionary:
		for k: String in ["name", "attribution_text"]:
			if (s["license"] as Dictionary).get(k) is String and _relocalize(s["license"], k):
				changed = true
	if s.get("tags") is Array:
		var tags: Array = s["tags"]
		for i in tags.size():
			var e := _english(str(tags[i]))
			if not e.is_empty() and I18n.t(e) != str(tags[i]):
				tags[i] = I18n.t(e)
				changed = true
	if s.get("downloads") is Array:
		for d: Variant in s["downloads"]:
			if d is Dictionary and (d as Dictionary).get("label") is String and _relocalize(d, "label"):
				changed = true
	return changed


## Adds fields that newer app versions ship for a built-in source (multi-file `map.files`,
## `alternatives`) to the user's copy. Additive only: existing (possibly edited) values stay.
static func upgrade_builtin(s: Dictionary, defs: Array = []) -> bool:
	var d := find(defs if not defs.is_empty() else defaults(), str(s.get("id", "")))
	if d.is_empty() or str(d.get("type", "")) != str(s.get("type", "")):
		return false
	var changed := false
	for k: String in ["alternatives", "download_via_browser", "browser_page_url", "browser_hint", "browser_note", "contact_email",
			"no_probe", "license_confirm", "license_notice", "groups_url", "gallery_url", "album_rules", "root_albums"]:
		if d.has(k) and not s.has(k):
			var dv: Variant = d[k]
			s[k] = dv.duplicate(true) if (dv is Array or dv is Dictionary) else dv
			changed = true
	if d.get("map") is Dictionary and s.get("map") is Dictionary:
		var dm: Dictionary = d["map"]
		var sm: Dictionary = s["map"]
		for k: String in ["files", "files_alternative", "legacy_id"]:
			if dm.has(k) and not sm.has(k):
				var v: Variant = dm[k]
				sm[k] = v.duplicate(true) if (v is Array or v is Dictionary) else v
				changed = true
		# the id regex belongs to the new id field: an untouched old id ("key") switches with it
		if dm.has("id_regex") and not sm.has("id_regex") and str(sm.get("id", "")) == str(dm.get("legacy_id", "")):
			sm["id"] = dm["id"]
			sm["id_regex"] = dm["id_regex"]
			changed = true
	return changed


static func _relocalize(d: Dictionary, key: String) -> bool:
	var e := _english(str(d[key]))
	if e.is_empty() or I18n.t(e) == str(d[key]):
		return false
	d[key] = I18n.t(e)
	return true


static var _reverse: Dictionary = {}     # shipped text in any language -> English source string

## English source string of a shipped text ("" if `text` is not one of the catalog's strings).
static func _english(text: String) -> String:
	if text.is_empty():
		return ""
	if _reverse.is_empty():
		for lang: Array in I18n.LANGUAGES:
			var p := "res://market/i18n_%s.gd" % str(lang[1])
			if not ResourceLoader.exists(p):
				continue
			var script: Variant = load(p)
			var data: Variant = (script as GDScript).get_script_constant_map().get("DATA") if script is GDScript else null
			if data is Dictionary:
				for k: Variant in data:
					_reverse[str(data[k])] = str(k)
		for k: Variant in _reverse.values():
			_reverse[str(k)] = str(k)
	return str(_reverse.get(text, ""))


static func save_all(list: Array) -> void:
	var seeded: Array = _state()["seeded"]
	for d in defaults():
		if not seeded.has(d["id"]):
			seeded.append(d["id"])
	_write(list, seeded)


## Writes the files that changed, removes those of sources that are gone, and the state.
static func _write(list: Array, seeded: Array) -> void:
	Store.ensure_dir(dir())
	var st := _state()
	var keep := {}
	var order: Array = []
	var disabled: Array = []
	for s: Variant in list:
		if not (s is Dictionary):
			continue
		var src: Dictionary = s
		var id := str(src.get("id", ""))
		order.append(id)
		if not bool(src.get("enabled", true)):
			disabled.append(id)
		if not str(src.get("repo", "")).is_empty():
			continue                         # a copy of somebody else's file: never written back
		var file := file_path(id)
		keep[file.get_file()] = true
		var doc := MarketSourceFile.to_doc(src)
		var old: Variant = Store.read_json(file, null)
		if old == null or JSON.stringify(old, "", true) != JSON.stringify(JSON.parse_string(JSON.stringify(doc)), "", true):
			Store.write_json(file, doc)
	for f in DirAccess.get_files_at(dir()):
		if f.get_extension().to_lower() == "json" and not f.begins_with(".") and not keep.has(f):
			var s := read_file(dir().path_join(f))
			if not s.has("error") and not order.has(str(s["id"])):
				Store.trash(dir().path_join(f))          # removed by the user; unreadable files stay
			elif not s.has("error") and keep.has(file_path(str(s["id"])).get_file()):
				Store.trash(dir().path_join(f))          # a hand-made file whose id now has its own file
	Store.write_json(path(), {"version": FILE_VERSION, "seeded": seeded, "order": order, "disabled": disabled, "repos": st["repos"]})


static func file_path(id: String) -> String:
	return dir().path_join(Store.safe_filename(id) + ".json")


static func find(list: Array, id: String) -> Dictionary:
	for s in list:
		if s is Dictionary and str(s.get("id", "")) == id:
			return s
	return {}


## Fill missing descriptor fields with defaults (never drops unknown keys).
static func normalize(src: Dictionary) -> Dictionary:
	var s := src.duplicate(true)
	var base := {
		"id": "", "name": "", "type": "manual", "url": "", "enabled": true,
		"description": "", "homepage": "", "content_types": [], "tags": [],
		"author": "", "license": {}, "ttl": 0, "needs_key": false, "key_header": "", "key_help_url": "",
		"requires_login": false, "builtin": false, "entries": [], "rules": [], "unpack": [], "defaults": {},
	}
	for k in base:
		if not s.has(k) or typeof(s[k]) != typeof(base[k]):
			if s.has(k) and (base[k] is int or base[k] is float) and (s[k] is int or s[k] is float):
				continue
			s[k] = base[k]
	if str(s["id"]).is_empty():
		s["id"] = Store.slugify(str(s["name"])) + "-" + Store.new_id().substr(8, 4)
	if str(s["name"]).is_empty():
		s["name"] = MarketDlProto.host_of(str(s["url"]))
	match str(s["type"]):
		"json_map":
			if not (s.get("map") is Dictionary):
				s["map"] = {}
			if not (s.get("paging") is Dictionary):
				s["paging"] = {"type": "none"}
			if not (s.get("headers") is Array):
				s["headers"] = []
		"html_opengraph":
			if not (s.get("urls") is Array):
				s["urls"] = []
		"manual":
			if not (s.get("downloads") is Array):
				s["downloads"] = []
	return s


## Drop empty optional fields before writing so the JSON stays readable for hand editing.
static func _compact(src: Dictionary) -> Dictionary:
	var s := src.duplicate(true)
	for k in ["description", "homepage", "author", "key_header", "key_help_url", "thumbnail_url", "dialect", "default_query", "search_url", "page_param"]:
		if s.has(k) and str(s[k]).is_empty():
			s.erase(k)
	for k in ["browser_page_url", "browser_hint", "browser_note", "contact_email", "license_notice", "groups_url", "gallery_url"]:
		if s.has(k) and str(s[k]).is_empty():
			s.erase(k)
	for k in ["content_types", "tags", "license", "headers", "urls", "downloads", "entries", "rules", "unpack", "defaults"]:
		if s.has(k) and MarketPath.is_empty_value(s[k]):
			s.erase(k)
	for k in ["needs_key", "requires_login", "builtin", "free", "download_via_browser", "alternatives", "no_probe", "license_confirm", "gallery", "web_only"]:
		if s.has(k) and s[k] == false:
			s.erase(k)
	if s.has("ttl") and int(s["ttl"]) <= 0:
		s.erase("ttl")
	s.erase("api_key")
	return s


static func blank(type: String = "rss") -> Dictionary:
	return normalize({"id": "", "name": "", "type": type, "url": "", "enabled": true})

# ---------------------------------------------------------------- API keys (app settings)

const IN_KEYCHAIN := "@keychain"
static var _keys := {}                   # source id -> key read from the keychain in this run


static func api_key(source_id: String) -> String:
	var keys: Variant = App.get_setting("market_keys", {})
	var v := str(keys.get(source_id, "")) if keys is Dictionary else ""
	if v == IN_KEYCHAIN:
		if not _keys.has(source_id):
			_keys[source_id] = SyncSecrets.fetch("market:" + source_id, "key")
		return str(_keys[source_id])
	if not v.is_empty() and SyncSecrets.backend() == "keychain":
		set_api_key(source_id, v)              # from an older version of the app: moves there once
	return v


## In the keychain where there is one (the setting only says so), else in the app settings.
static func set_api_key(source_id: String, key: String) -> void:
	var keys: Variant = App.get_setting("market_keys", {})
	var d: Dictionary = (keys as Dictionary).duplicate() if keys is Dictionary else {}
	key = key.strip_edges()
	if str(d.get(source_id, "")) == IN_KEYCHAIN and api_key(source_id) == key:
		return
	if key.is_empty():
		if str(d.get(source_id, "")) == IN_KEYCHAIN:
			SyncSecrets.remove("market:" + source_id, "key")
		d.erase(source_id)
	elif SyncSecrets.backend() == "keychain" and not SyncSecrets.put("market:" + source_id, "key", key).is_empty():
		d[source_id] = IN_KEYCHAIN
	else:
		d[source_id] = key
	_keys.erase(source_id)
	App.set_setting("market_keys", d)

# ---------------------------------------------------------------- templates for the add dialog

## json_map presets: [[label, partial descriptor], …]
static func presets() -> Array:
	return [
		[I18n.t("WooCommerce shop (Store API)"), {
			"url": "https://example.com/wp-json/wc/store/v1/products?per_page={per_page}&page={page}&search={query}",
			"paging": {"type": "page", "start": 1, "per_page": 24}, "requires_login": true,
			"map": {
				"items_path": "", "id": "id", "title": "name", "description": "short_description|description",
				"thumbnail": "images[0].thumbnail|images[0].src", "previews": "images.*.src", "page_url": "permalink",
				"price": "prices.price", "price_minor_unit": "prices.currency_minor_unit", "currency": "prices.currency_code",
				"tags": ["categories.*.name", "tags.*.name"],
			},
		}],
		[I18n.t("WordPress posts (REST API)"), {
			"url": "https://example.com/wp-json/wp/v2/posts?per_page={per_page}&page={page}&search={query}&_embed=1",
			"paging": {"type": "page", "start": 1, "per_page": 20}, "requires_login": true,
			"map": {
				"items_path": "", "id": "id", "title": "title.rendered", "description": "excerpt.rendered",
				"thumbnail": "_embedded.wp:featuredmedia[0].source_url", "page_url": "link",
				"author": "_embedded.author[0].name", "updated": "date",
			},
		}],
		["Tabletop Audio (tta_data)", _tabletop_audio()],
		[I18n.t("Wikimedia Commons (search)"), _wikimedia()],
		[I18n.t("Freesound (API key)"), _freesound()],
		[I18n.t("Pixabay (API key)"), _pixabay()],
	]

# ---------------------------------------------------------------- built-in defaults

static func defaults() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var list: Array = [
		_merge({"id": "tabletop-audio", "name": "Tabletop Audio"}, _tabletop_audio()),
		{
			"id": "itch-battlemaps", "name": I18n.t("itch.io – free battle maps"), "type": "rss", "dialect": "itch",
			"url": "https://itch.io/game-assets/free/tag-battlemap.xml", "homepage": "https://itch.io/game-assets/free/tag-battlemap",
			"content_types": ["map"], "per_page": 36,
			"description": I18n.t("Free battle map packs on itch.io. Browse in the app, download from the store page in your browser (itch.io offers no direct file links)."),
		},
		{
			"id": "itch-tokens", "name": I18n.t("itch.io – free tokens"), "type": "rss", "dialect": "itch",
			"url": "https://itch.io/game-assets/free/tag-tokens.xml", "homepage": "https://itch.io/game-assets/free/tag-tokens",
			"content_types": ["token"], "per_page": 36,
			"description": I18n.t("Free token packs on itch.io. Browse in the app, download from the store page in your browser."),
		},
		{
			"id": "game-icons", "name": I18n.t("game-icons.net – icon archive"), "type": "manual",
			"url": "https://game-icons.net/", "content_types": ["frame", "object", "pack"], "tags": ["Icons", "SVG", I18n.t("Symbols")],
			"author": I18n.t("Lorc, Delapouite & contributors"), "alternatives": true,
			"description": I18n.t("More than 4000 free game icons (white on black) – ideal for markers, conditions and objects. License CC BY 3.0: attribution required."),
			"license": {"name": "CC BY 3.0", "spdx": "CC-BY-3.0", "url": "https://creativecommons.org/licenses/by/3.0/",
				"attribution_text": I18n.t("Icons by Lorc, Delapouite & contributors (https://game-icons.net) – CC BY 3.0")},
			"downloads": [
				{"url": "https://game-icons.net/archives/ffffff/000000/game-icons.net.svg.zip", "filename": "game-icons.net.svg.zip", "label": I18n.t("SVG archive")},
				{"url": "https://game-icons.net/archives/ffffff/000000/game-icons.net.png.zip", "filename": "game-icons.net.png.zip", "label": I18n.t("PNG archive")},
			],
		},
		{
			"id": "opengameart", "name": I18n.t("OpenGameArt – selection (CC0)"), "type": "html_opengraph", "free": true,
			"homepage": "https://opengameart.org/",
			"urls": [
				"https://opengameart.org/content/dungeon-crawl-32x32-tiles",
				"https://opengameart.org/content/dungeon-crawl-32x32-tiles-supplemental",
				"https://opengameart.org/content/rpg-sound-pack",
				"https://opengameart.org/content/80-cc0-rpg-sfx",
				"https://opengameart.org/content/100-cc0-sfx",
			],
			"description": I18n.t("Hand-picked CC0 packs from OpenGameArt.org. You can add more pages as URLs via “Edit”."),
		},
		_merge({"id": "wikimedia-commons", "name": "Wikimedia Commons"}, _wikimedia()),
		_fa_gallery(),
		_fa_mapmaking(),
		{
			"id": "github-lucide", "name": I18n.t("GitHub example: Lucide Icons"), "type": "github_releases", "enabled": false,
			"url": "lucide-icons/lucide", "homepage": "https://github.com/lucide-icons/lucide", "content_types": ["object", "pack"],
			"license": {"name": "ISC", "spdx": "ISC", "url": "https://github.com/lucide-icons/lucide/blob/main/LICENSE"},
			"description": I18n.t("Example of a GitHub releases source: each release is a package and the attached files are verified with SHA-256. Without a token GitHub allows 60 requests per hour."),
		},
		_merge({"id": "freesound", "name": "Freesound", "enabled": false}, _freesound()),
		_merge({"id": "pixabay", "name": "Pixabay", "enabled": false}, _pixabay()),
		_bookmark("forgotten-adventures", "Forgotten Adventures", "https://www.forgotten-adventures.net/",
			I18n.t("Huge collection of Dungeondraft packs, tokens and maps. Downloads via the website or Patreon – after downloading in your browser, the folder watcher offers to import the files."), ["map", "token", "object", "pack"]),
		_bookmark("cartography-assets", "CartographyAssets", "https://cartographyassets.com/",
			I18n.t("Community marketplace for Dungeondraft and Wonderdraft packs. Sign-in required; license varies by pack."), ["object", "pack", "map"]),
		_bookmark("2-minute-tabletop", "2-Minute Tabletop", "https://2minutetabletop.com/",
			I18n.t("Hand-drawn battle maps, tokens and asset packs; many are free (pay what you want) in the shop."), ["map", "token", "object"]),
		_bookmark("czepeku", "Czepeku", "https://www.czepeku.com/",
			I18n.t("Atmospheric fantasy battle maps. Full access via Patreon."), ["map"]),
		_bookmark("tom-cartos", "Tom Cartos", "https://www.tomcartos.com/",
			I18n.t("Richly detailed battle maps and building plans. Full access via Patreon."), ["map"]),
		_bookmark("crosshead", "Crosshead Studios", "https://crossheadstudios.com/",
			I18n.t("Maps and Dungeondraft assets in their own shop."), ["map", "object", "pack"]),
		_bookmark("kenney", "Kenney", "https://kenney.nl/assets",
			I18n.t("Hundreds of CC0 packs (tiles, UI, audio). The download starts from a button on each pack's page."), ["tileset", "object", "sound", "pack"],
			{"name": "CC0", "spdx": "CC0-1.0", "url": "https://creativecommons.org/publicdomain/zero/1.0/"}),
		_bookmark("sonniss", "Sonniss – GDC Game Audio Bundles", "https://sonniss.com/gameaudiogdc",
			I18n.t("Annual royalty-free sound effect bundles (several GB) for game developers."), ["sound", "pack"]),
	]
	for s in list:
		var n := normalize(s)
		n["builtin"] = true
		out.append(n)
	return out


static func _bookmark(id: String, name: String, url: String, description: String, content_types: Array, lic: Dictionary = {}) -> Dictionary:
	return {"id": id, "name": name, "type": "manual", "url": url, "description": description,
		"content_types": content_types, "license": lic, "requires_login": true}


static func _merge(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := b.duplicate(true)
	for k in a:
		out[k] = a[k]
	return out


static func _tabletop_audio() -> Dictionary:
	return {
		"type": "json_map", "url": "https://tabletopaudio.com/tta_data", "homepage": "https://tabletopaudio.com/",
		"author": "Tim Roven (Tabletop Audio)", "free": true,
		# the file host refuses non-browser clients (Cloudflare 403): files are fetched in the
		# browser and picked up from the Downloads folder (market/README.md)
		"download_via_browser": true,
		# the website's own share link loads the chosen tracks into its player; its "Save" button
		# produces exactly the file name the folder watcher waits for
		"browser_page_url": "https://tabletopaudio.com/index.html?{nums}",
		"browser_hint": I18n.t("Click “Save” next to the track on tabletopaudio.com – the file is then imported automatically."),
		"browser_note": I18n.t("Since 9 Dec 2026 the website blocks downloads by apps (also with an honest app name); a real browser may still download. Table Imp does not work around this. Once a week, when you start a download, the app checks once whether direct downloads work again. You can ask the website owner to allow Table Imp."),
		"contact_email": "gm@tabletopaudio.com",
		"description": I18n.t("More than 500 ten-minute ambience and music tracks for game sessions. License CC BY-NC-ND 4.0: use unmodified and non-commercially only."),
		"license": {"name": "CC BY-NC-ND 4.0", "spdx": "CC-BY-NC-ND-4.0", "url": "https://creativecommons.org/licenses/by-nc-nd/4.0/",
			"attribution_text": I18n.t("“{title}” by Tabletop Audio (https://tabletopaudio.com) – CC BY-NC-ND 4.0")},
		"paging": {"type": "none"},
		"map": {
			# id = numeric prefix of the file ("537_Metro_Dead_Drop.mp3"): the site reuses `key`
			# numbers (two tracks had key 536); older installs were recorded under the key
			"items_path": "tracks", "id": "link", "id_regex": "(\\d+)_", "legacy_id": "key",
			"title": "track_title", "description": "flavor_text",
			"thumbnail": "small_image|large_image", "previews": "large_image|small_image",
			"page_url": "=https://tabletopaudio.com/", "download_url": "link", "audio_preview": "link",
			"tags": ["track_genre", "tags"], "content_types": "track_type",
			"content_type_map": {"music": "music", "ambience": "sound"},
		},
	}


static func _wikimedia() -> Dictionary:
	return {
		"type": "json_map", "homepage": "https://commons.wikimedia.org/", "free": true,
		"url": "https://commons.wikimedia.org/w/api.php?action=query&format=json&generator=search&gsrnamespace=6&gsrlimit={per_page}&gsroffset={offset}&gsrsearch={query}%20filetype%3Abitmap&prop=imageinfo&iiprop=url%7Cextmetadata%7Csize%7Cmime&iiurlwidth=480&iiextmetadatafilter=LicenseShortName%7CLicenseUrl%7CArtist%7CImageDescription",
		"search": true, "default_query": "fantasy map",
		"description": I18n.t("Free images from Wikimedia Commons (search). License and creator are listed with every file – please observe the attribution requirements."),
		"paging": {"type": "offset", "per_page": 30},
		"map": {
			"items_path": "query.pages", "sort_by": "index", "id": "pageid", "title": "title", "title_strip_prefix": "File:",
			"author": "imageinfo[0].extmetadata.Artist.value", "description": "imageinfo[0].extmetadata.ImageDescription.value",
			"thumbnail": "imageinfo[0].thumburl", "previews": "imageinfo[0].thumburl",
			"page_url": "imageinfo[0].descriptionurl", "download_url": "imageinfo[0].url",
			"download_size": "imageinfo[0].size", "size": "imageinfo[0].size",
			"license_name": "imageinfo[0].extmetadata.LicenseShortName.value", "license_url": "imageinfo[0].extmetadata.LicenseUrl.value",
			# one file per result (Commons pages hold a single file); named, with its pixel size and MIME type
			"files": [
				{"name": "=" + I18n.t("Original file"), "url": "imageinfo[0].url", "size": "imageinfo[0].size",
					"description": "{imageinfo[0].width} × {imageinfo[0].height} px", "mime": "imageinfo[0].mime"},
			],
		},
	}


static func _freesound() -> Dictionary:
	return {
		"type": "json_map", "homepage": "https://freesound.org/", "needs_key": true, "free": true,
		"key_help_url": "https://freesound.org/apiv2/apply/",
		"url": "https://freesound.org/apiv2/search/text/?query={query}&page={page}&page_size={per_page}&fields=id,name,username,license,previews,images,tags,description,duration,filesize,url&token={key}",
		"search": true, "default_query": "fantasy ambience", "content_types": ["sound"],
		"description": I18n.t("Large sound effect database (CC0 / CC BY / CC BY-NC per sound). Requires a free API key. The HQ MP3 preview is downloaded; original files are available after signing in in the browser."),
		"paging": {"type": "page", "start": 1, "per_page": 30},
		"map": {
			"items_path": "results", "id": "id", "title": "name", "author": "username", "description": "description",
			"thumbnail": "images.waveform_m|images.spectral_m", "previews": "images.waveform_l|images.waveform_m",
			"page_url": "url", "audio_preview": "previews.preview-lq-mp3|previews.preview-hq-mp3",
			"license_url": "license", "tags": "tags", "size": "filesize",
			"files": [
				{"name": "=" + I18n.t("HQ preview (MP3)"), "url": "previews.preview-hq-mp3", "filename": "{name}.mp3"},
				{"name": "=" + I18n.t("HQ preview (OGG)"), "url": "previews.preview-hq-ogg", "filename": "{name}.ogg"},
			],
		},
	}


static func _pixabay() -> Dictionary:
	return {
		"type": "json_map", "homepage": "https://pixabay.com/", "needs_key": true, "free": true,
		"key_help_url": "https://pixabay.com/api/docs/",
		"url": "https://pixabay.com/api/?key={key}&q={query}&image_type=illustration&safesearch=true&per_page={per_page}&page={page}",
		"search": true, "default_query": "fantasy landscape",
		"description": I18n.t("Free illustrations and photos under the Pixabay Content License. Requires a free API key."),
		"license": {"name": I18n.t("Pixabay Content License"), "url": "https://pixabay.com/service/license-summary/"},
		"paging": {"type": "page", "start": 1, "per_page": 30},
		"map": {
			"items_path": "hits", "id": "id", "title": "tags", "author": "user", "tags": "tags",
			"thumbnail": "webformatURL|previewURL", "previews": "webformatURL", "page_url": "pageURL",
			"download_url": "largeImageURL", "size": "imageSize",
			"files": [
				{"name": "=" + I18n.t("Large (1280 px)"), "url": "largeImageURL"},
				{"name": "=" + I18n.t("Medium (640 px)"), "url": "webformatURL"},
			],
			"files_alternative": true,
		},
	}


## Licence of all Forgotten Adventures assets (not CC: personal use, credit when sharing maps,
## no redistribution of the files). The name must not contain "CC" / "attribution" (guess_spdx).
static func _fa_license_notice() -> String:
	return I18n.t("Assets © Forgotten Adventures, free to download. Use them in your own games and maps. You may share maps you make with them for free if you credit Forgotten Adventures with a link to www.forgotten-adventures.net. Not allowed: passing on the unmodified files, commercial use without a commercial license, putting them into other software. Details: Forgotten Adventures License Agreement.")


## Forgotten Adventures Live Gallery: a hosted Piwigo gallery with a public guest API. Every image
## can be downloaded by anyone (the site's own "Download this file" button); nothing is mirrored.
static func _fa_gallery() -> Dictionary:
	return {
		"id": "fa-gallery", "name": I18n.t("Forgotten Adventures – Live Gallery"), "type": "piwigo",
		"url": "https://forgottenadventures.piwigo.com/", "homepage": "https://www.forgotten-adventures.net/live-gallery/",
		"author": "Forgotten Adventures", "free": true, "content_types": ["object", "token", "tileset"],
		"root_albums": [775, 1351], "per_page": 100,
		"album_rules": [
			{"root": 1351, "category": "token", "ppc": 400},
			{"path_prefix": "775,1298,1299", "category": "terrain", "ppc": 200, "tile_cells": 5},
			{"path_prefix": "775,1298,1313", "category": "terrain", "ppc": 200, "tile_cells": 5},
			{"root": 775, "category": "object", "ppc": 200},
		],
		"license": {"name": "Forgotten Adventures License", "spdx": "", "url": "https://www.forgotten-adventures.net/info/",
			"attribution_text": I18n.t("“{title}” – asset by Forgotten Adventures (https://www.forgotten-adventures.net)")},
		"license_confirm": true, "license_notice": _fa_license_notice(),
		"description": I18n.t("More than 150,000 free mapmaking assets and tokens by Forgotten Adventures. Browse the albums, select single or many images and download them directly into the library. Dungeondraft packs and WEBP versions are for Patreon supporters only – see “Forgotten Adventures – mapmaking packs”."),
	}


## Forgotten Adventures mapmaking packs: shop listing (WooCommerce Store API) + versioned bundles
## (downloadGroups of the website). The pack files live on Patreon: browser hand-off only.
static func _fa_mapmaking() -> Dictionary:
	return {
		"id": "fa-mapmaking", "name": I18n.t("Forgotten Adventures – mapmaking packs"), "type": "fa_shop",
		"url": "https://www.forgotten-adventures.net/wp-json/wc/store/v1/products?category=289&per_page={per_page}&page={page}&search={query}&orderby=date&order=desc",
		"groups_url": "https://www.forgotten-adventures.net/mapmaking-assets/",
		"gallery_url": "https://forgottenadventures.piwigo.com/",
		"homepage": "https://www.forgotten-adventures.net/mapmaking-assets/",
		"paging": {"type": "page", "start": 1, "per_page": 24},
		"download_via_browser": true, "no_probe": true, "author": "Forgotten Adventures",
		"content_types": ["object", "tileset", "pack"], "ttl": 21600,
		"license": {"name": "Forgotten Adventures License Agreement", "spdx": "",
			"url": "https://docs.google.com/document/d/1YVEXSHlePMtlD-CPAigBF_b_dX9AoLEDJt4mv0oVyvQ/edit",
			"attribution_text": I18n.t("Assets from Forgotten Adventures (https://www.forgotten-adventures.net)")},
		"license_confirm": true, "license_notice": _fa_license_notice(),
		"description": I18n.t("Free and Patreon asset packs by Forgotten Adventures. Pack files are hosted on Patreon: they open in your browser and are imported automatically from your Downloads folder. Free packs can also be fetched file by file from the Live Gallery. Personal use only – FA assets may not be redistributed."),
	}
