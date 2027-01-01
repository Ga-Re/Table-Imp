class_name MarketSourceFile
extends RefCounted
## One marketplace source = one JSON file (<workspace>/market/sources/<id>.json), made to be read, written by hand and
## shared. Conversion between the file and the descriptor the adapters work with (MarketSources.normalize).
##
## {"dmc_source": 1, "name": "…", "link": "https://…", "description": "…", "author": "…", "license": "CC BY 4.0" | {…},
##  "api_key": true, "api_key_link": "https://…", "login_required": false, "free": true, "gallery": false,
##  "fetch":    {"type": "rss" | "json_map" | …, "url": "…", …},   live list from a website (optional)
##  "defaults": {"type": "map", "biome": "forest", "tags": […]},   for every entry that says nothing itself
##  "rules":    [{"if": "cave|höhle", "type": "map", "biome": "cave", "unpack": […]}],   (MarketRules)
##  "unpack":   [{"files": "maps/*", "as": "map", "grid_px": 140}],   how to sort archives (MarketUnpack)
##  "entries":  [{"title": "…", "type": "map", "biome": "forest", "image": "…", "link": "…", "download": "…" | {…} | […],
##                "license": "…", "price": 0, "unpack": […]}]}   fixed entries (optional)
##
## Also understood: a single entry, a list of entries, a Table Imp index ({"packages": […]}) and the descriptor
## format of older versions. The API key itself is never in the file.

const VERSION := 1
## file key -> descriptor key
const HEAD := {"name": "name", "description": "description", "link": "homepage", "author": "author", "free": "free", "gallery": "gallery",
	"login_required": "requires_login", "api_key": "needs_key", "api_key_link": "key_help_url", "api_key_header": "key_header",
	"license_notice": "license_notice", "license_confirm": "license_confirm", "image": "thumbnail_url"}
## descriptor keys that are not part of the file (state of the app) or written separately
## Entries the app installs in its own dialogs (Settings → General → More languages, Compendium → Sources, Settings →
## Content → Character sheets for the rules packages), not in the marketplace.
const APP_ONLY := ["language", "look", "icons", "art", "lists", "compendium_source", "compendium_translation", "rules_data"]
const NOT_IN_FETCH := ["id", "enabled", "builtin", "license", "defaults", "rules", "unpack", "entries", "content_types", "tags", "repo", "file_url"]

# ================================================================ write

static func to_doc(src: Dictionary) -> Dictionary:
	var s := MarketSources._compact(src)
	var d := {"dmc_source": VERSION, "id": str(src.get("id", ""))}
	for k: String in HEAD:
		var key: String = HEAD[k]
		if s.has(key) and not MarketPath.is_empty_value(s[key]):
			d[k] = s[key]
	if s.has("license"):
		d["license"] = s["license"]
	var defaults: Dictionary = (s.get("defaults", {}) as Dictionary).duplicate(true) if s.get("defaults") is Dictionary else {}
	if s.has("content_types"):
		defaults["type"] = s["content_types"]
	if s.has("tags"):
		defaults["tags"] = s["tags"]
	var type := str(s.get("type", ""))
	if type == "manual" and (not s.has("downloads")):
		if not d.has("link"):
			d["link"] = str(s.get("url", ""))           # a bookmark needs nothing but its link
		elif str(d["link"]) != str(s.get("url", "")):
			d["fetch"] = {"type": "manual", "url": str(s.get("url", ""))}
	elif type != "entries":
		var f := {"type": type}
		for k: String in s:
			if k != "type" and not NOT_IN_FETCH.has(k) and not HEAD.values().has(k):
				f[k] = s[k]
		if str(f.get("url", "x")).is_empty():
			f.erase("url")
		d["fetch"] = f
	if not defaults.is_empty():
		d["defaults"] = defaults
	for k: String in ["rules", "unpack", "entries"]:
		if s.get(k) is Array and not (s[k] as Array).is_empty():
			d[k] = s[k]
	if bool(src.get("builtin", false)):
		d["builtin"] = true
	return d

# ================================================================ read

## A descriptor from a parsed file. {} + `error` filled when it is no source. opts: id (fallback), name (fallback), file_url
## (relative links are resolved against it), trusted (false = came from the internet: only web addresses, no headers).
static func from_doc(raw: Variant, opts: Dictionary = {}) -> Dictionary:
	var doc: Dictionary = {}
	if raw is Array:
		doc = {"entries": raw}
	elif raw is Dictionary:
		doc = raw
	else:
		return {"error": I18n.t("not a JSON object")}
	if Store.i(doc.get("dmc_source", 1), 1) > VERSION:
		return {"error": I18n.t("made for a newer version of the app")}
	if doc.get("packages") is Array and not doc.has("fetch"):
		var as_source := {"name": doc.get("name", ""), "link": doc.get("homepage", ""), "entries": doc["packages"]}
		doc = as_source
	elif is_entry(doc):
		doc = {"entries": [doc]}
	var s := {}
	if not doc.has("fetch") and not doc.has("entries") and doc.has("type") and (doc.has("url") or doc.has("urls")):
		s = doc.duplicate(true)                      # descriptor of older versions
	else:
		for k: String in HEAD:
			if doc.has(k):
				s[HEAD[k]] = doc[k]
		for k: String in ["id", "license", "builtin", "rules", "unpack", "entries"]:
			if doc.has(k):
				s[k] = doc[k]
		if doc.get("fetch") is Dictionary:
			for k: Variant in doc["fetch"]:
				s[str(k)] = doc["fetch"][k]
			if not s.has("type"):
				s["type"] = "json_map" if s.has("map") else "dmc_index"
		elif doc.get("entries") is Array:
			s["type"] = "entries"
		elif not str(s.get("homepage", "")).is_empty():
			s["type"] = "manual"
			s["url"] = str(s["homepage"])
		else:
			return {"error": I18n.t("neither entries nor an address to fetch them from")}
		var defaults: Dictionary = (doc["defaults"] as Dictionary).duplicate(true) if doc.get("defaults") is Dictionary else {}
		if defaults.has("type"):
			s["content_types"] = MarketRules.types_of(defaults["type"])
			defaults.erase("type")
		if defaults.get("tags") is Array:
			s["tags"] = defaults["tags"]
			defaults.erase("tags")
		if not defaults.is_empty():
			s["defaults"] = defaults
	if s.get("license") is String:
		s["license"] = {"name": str(s["license"]), "spdx": MarketPkg.guess_spdx(str(s["license"]))}
	for k: String in ["rules", "unpack", "entries"]:
		if s.has(k) and not (s[k] is Array):
			s.erase(k)
	if str(s.get("id", "")).is_empty():
		s["id"] = str(opts.get("id", ""))
	if str(s.get("name", "")).strip_edges().is_empty():
		s["name"] = str(opts.get("name", ""))
	if not str(opts.get("file_url", "")).is_empty():
		s["file_url"] = str(opts["file_url"])
	if not bool(opts.get("trusted", true)):
		_distrust(s)
	for t: Array in MarketAdapters.TYPES:
		if t[0] == str(s.get("type", "")):
			return s
	return {"error": I18n.t("unknown fetch type “%s”") % str(s.get("type", ""))}


## A loose entry: it has something to show or to download, but no list of its own.
static func is_entry(d: Dictionary) -> bool:
	return not d.has("fetch") and not d.has("entries") and not d.has("dmc_source") and d.has("title") and (d.has("download") or d.has("downloads") or d.has("link") or d.has("page_url"))


## Files from the internet: only web addresses, no extra request headers, never marked as built in.
static func _distrust(s: Dictionary) -> void:
	for k: String in ["headers", "builtin", "download_via_browser", "no_probe", "open_source"]:
		s.erase(k)
	for k: String in ["url", "search_url", "homepage", "key_help_url", "thumbnail_url", "browser_page_url", "groups_url", "gallery_url"]:
		if s.has(k) and not str(s[k]).is_empty() and not is_web(str(s[k])) and not (k == "url" and str(s.get("type", "")) == "github_releases"):
			s[k] = ""
	if s.get("urls") is Array:
		s["urls"] = (s["urls"] as Array).filter(func(u: Variant) -> bool: return is_web(str(u)))
	s["web_only"] = true


static func is_web(url: String) -> bool:
	return url.begins_with("https://") or url.begins_with("http://")

# ================================================================ entries

## Packages of the fixed entries of a source.
static func entry_packages(source: Dictionary) -> Array[Dictionary]:
	var list: Array = []
	for e: Variant in (source.get("entries", []) if source.get("entries") is Array else []):
		if e is Dictionary and not APP_ONLY.has(str((e as Dictionary).get("type", ""))):
			list.append(_as_package(e))
	var out: Array[Dictionary] = []
	if list.is_empty():
		return out
	var parsed := MarketAdapters.parse_dmc_index(source, {"packages": list, "homepage": source.get("homepage", "")}, str(source.get("file_url", "")))
	for p: Dictionary in parsed["packages"]:
		if bool(source.get("web_only", false)):
			_only_web(p)
		out.append(p)
	return out


## The short form of an entry ("image", "link", "download") in the words of a package index.
static func _as_package(e: Dictionary) -> Dictionary:
	var p := e.duplicate(true)
	for pair: Array in [["image", "thumbnail_url"], ["link", "page_url"], ["images", "preview_urls"], ["previews", "preview_urls"]]:
		if p.has(pair[0]) and not p.has(pair[1]):
			p[pair[1]] = p[pair[0]]
	if p.get("thumbnail_url") is Array:
		p["preview_urls"] = p["thumbnail_url"]
		p["thumbnail_url"] = str((p["preview_urls"] as Array)[0]) if not (p["preview_urls"] as Array).is_empty() else ""
	if not (p.get("preview_urls") is Array):
		p.erase("preview_urls")
	if p.has("type") and not p.has("content_types"):
		p["content_types"] = p["type"]
	p["content_types"] = MarketRules.types_of(p.get("content_types", []))
	if p.get("tags") is String:
		p["tags"] = Array(str(p["tags"]).split(",", false)).map(func(t: String) -> String: return t.strip_edges())
	elif not (p.get("tags") is Array):
		p.erase("tags")
	if p.has("price") and not (p["price"] is Dictionary):
		p["price"] = {"amount": MarketPath.to_number(p["price"]), "currency": str(p.get("currency", "EUR"))}
	var dl: Variant = p.get("downloads", p.get("download", []))
	if dl is String or dl is Dictionary:
		dl = [dl]
	var files: Array = []
	for x: Variant in (dl if dl is Array else []):
		if x is String:
			files.append({"url": x})
		elif x is Dictionary:
			files.append(x)
	for f: Dictionary in files:
		if not f.has("requires_login") and f.has("login_required"):
			f["requires_login"] = f["login_required"]
	p["downloads"] = files
	return p


static func _only_web(p: Dictionary) -> void:
	for k: String in ["thumbnail_url", "page_url", "detail_url", "audio_preview_url"]:
		if p.has(k) and not is_web(str(p[k])):
			p[k] = ""
	p["preview_urls"] = (p.get("preview_urls", []) as Array).filter(func(u: Variant) -> bool: return is_web(str(u)))
	p["download_urls"] = (p.get("download_urls", []) as Array).filter(func(f: Variant) -> bool: return f is Dictionary and is_web(str((f as Dictionary).get("url", ""))))
