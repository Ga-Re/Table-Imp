class_name MarketListing
extends RefCounted
## Fetches listing pages for a source through the `Http` autoload with an on-disk cache
## (TTL + conditional GET) and turns them into packages via MarketAdapters.
##
## Etiquette: at most one request per second and host (Http's per-host delay), honest
## User-Agent, If-None-Match / If-Modified-Since revalidation, stale cache on errors.
## Only documented feeds / APIs are requested; nothing here logs in anywhere.

const MIN_INTERVAL_MS := 1000

## When true nothing is requested from the network (cache / local files only). Headless test
## runs set this unless DMC_MARKET_LIVE=1.
static var offline: bool = false

## Test hook: when valid, `await http_fetch.call(url, opts)` replaces Http.fetch (same result
## shape {ok, code, headers, body, error}); lets tests answer requests asynchronously.
static var http_fetch: Callable = Callable()

const ROBOTS_TTL := 86400
## Saved listings go after this many days, or the oldest beyond this size (checked once per session and workspace). The files
## of added repositories stay: "Update" only asks for changed ones.
const CACHE_DAYS := 30
const CACHE_BYTES := 50 * 1024 * 1024
static var _pruned := ""                # cache folder checked in this session

static var _robots: Dictionary = {}     # origin -> robots.txt text ("" = none)


static func cache_dir() -> String:
	return App.cache_dir("market/listings")


static func _cache_path(url: String) -> String:
	return cache_dir().path_join(url.sha1_text() + ".json")


## One listing page of a source.
## -> {packages: Array[Dictionary], has_more, next, error, from_cache, stale, fetched (unix)}
## opts: force (bool, ignore TTL), key (String, overrides the stored API key)
static func fetch_page(source: Dictionary, query: String = "", page: int = 1, cursor: String = "", opts: Dictionary = {}) -> Dictionary:
	var out := await _fetch_page(source, query, page, cursor, opts)
	var list: Array[Dictionary] = []
	if page <= 1:
		# the fixed entries of the source file come first
		for p in MarketSourceFile.entry_packages(source):
			if query.is_empty() or not bool(MarketAdapters.capabilities(source)["search"]) or MarketPkg.matches(p, query):
				list.append(p)
	var known := {}
	for p in list:
		known[p["id"]] = true
	for p: Dictionary in out["packages"]:
		if not known.has(p["id"]):
			list.append(p)
	var shown: Array[Dictionary] = []
	for p in list:
		if MarketRules.apply(source, p):
			shown.append(p)
	out["packages"] = shown
	return out


static func _fetch_page(source: Dictionary, query: String, page: int, cursor: String, opts: Dictionary) -> Dictionary:
	var type := str(source.get("type", ""))
	var empty: Array[Dictionary] = []
	var out := {"packages": empty, "has_more": false, "next": "", "error": "", "from_cache": false, "stale": false, "fetched": 0.0}
	if type == "entries":
		return out                           # nothing to fetch
	if type == "manual":
		var r0 := MarketAdapters.parse(source, "", {})
		out["packages"] = r0["packages"]
		return out
	if type == "html_opengraph":
		return await _fetch_pages(source, page, opts, out)
	if type == "piwigo":
		# a gallery is browsed in its own panel (albums, multi-selection): one card leads there
		var none: Array[Dictionary] = []
		out["packages"] = none if page > 1 else gallery_card(source)
		return out
	if type == "fa_shop":
		return await _fetch_fa_shop(source, query, page, opts, out)
	var key := str(opts.get("key", MarketSources.api_key(str(source.get("id", "")))))
	var req := MarketAdapters.request_for(source, query, page, cursor, key)
	if not str(req["error"]).is_empty():
		out["error"] = str(req["error"])
		return out
	var url := str(req["url"])
	var res := await fetch_text(url, req["headers"], MarketAdapters.ttl(source), bool(opts.get("force", false)))
	out["from_cache"] = res["from_cache"]
	out["stale"] = res["stale"]
	out["fetched"] = res["fetched"]
	if not res["ok"]:
		out["error"] = _friendly_error(source, res)
		return out
	var parsed: Dictionary = await parse_text(source, str(res["text"]), {"url": url, "query": query, "page": page})
	out["packages"] = parsed["packages"]
	out["has_more"] = parsed["has_more"]
	out["next"] = parsed["next"]
	out["error"] = str(parsed["error"])
	if bool(res["stale"]) and str(out["error"]).is_empty():
		out["error"] = I18n.t("Offline – showing the saved copy (%s).") % str(res["error"])
	if not str(parsed["error"]).is_empty() and not bool(res["from_cache"]):
		# do not keep a document we cannot parse
		DirAccess.remove_absolute(_cache_path(url))
	return out


## MarketAdapters.parse off the main thread for large documents (a catalogue of hundreds of packages took ~45 ms on the
## main thread; package 3). Small documents are read at once. Await it.
const PARSE_BG_BYTES := 64 * 1024

static func parse_text(source: Dictionary, text: String, ctx: Dictionary) -> Dictionary:
	if text.length() < PARSE_BG_BYTES:
		return MarketAdapters.parse(source, text, ctx)
	var src := source.duplicate(true)
	var c := ctx.duplicate(true)
	return await Store.run_async(func() -> Dictionary: return MarketAdapters.parse(src, text, c), "Market catalogue")


static func _fetch_pages(source: Dictionary, page: int, opts: Dictionary, out: Dictionary) -> Dictionary:
	var urls := MarketAdapters.page_urls(source)
	if urls.is_empty():
		out["error"] = I18n.t("No URL given.")
		return out
	var from := (page - 1) * MarketAdapters.OG_PAGE_SIZE
	var errors := PackedStringArray()
	var packages: Array[Dictionary] = []
	for i in range(from, mini(urls.size(), from + MarketAdapters.OG_PAGE_SIZE)):
		var url := str(urls[i])
		if not await robots_allowed(url):
			errors.append(I18n.t("%s: robots.txt disallows automated requests – please add the site as a bookmark") % MarketDlProto.host_of(url))
			continue
		var res := await fetch_text(url, [], MarketAdapters.ttl(source), bool(opts.get("force", false)))
		if not res["ok"]:
			errors.append("%s: %s" % [MarketDlProto.host_of(url), res["error"]])
			continue
		var parsed: Dictionary = await parse_text(source, str(res["text"]), {"url": url})
		if not str(parsed["error"]).is_empty():
			errors.append("%s: %s" % [MarketDlProto.host_of(url), parsed["error"]])
		for p: Dictionary in parsed["packages"]:
			packages.append(p)
		out["fetched"] = maxf(float(out["fetched"]), float(res["fetched"]))
		out["from_cache"] = res["from_cache"]
	out["packages"] = packages
	out["has_more"] = urls.size() > from + MarketAdapters.OG_PAGE_SIZE
	if not errors.is_empty():
		out["error"] = "; ".join(errors)
	return out


## The card of a Piwigo gallery source in the grid ("All sources"): opens the gallery panel.
static func gallery_card(source: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var pkg := MarketPkg.make(str(source.get("id", "")), "gallery")
	pkg["title"] = str(source.get("name", ""))
	pkg["description"] = str(source.get("description", ""))
	pkg["page_url"] = str(source.get("homepage", source.get("url", "")))
	pkg["thumbnail_url"] = str(source.get("thumbnail_url", ""))
	pkg["open_source"] = str(source.get("id", ""))
	out.append(MarketAdapters._finish(source, pkg))
	return out


static var _fa_groups_cache: Dictionary = {}     # groups_url -> {at, groups}

## Forgotten Adventures shop: Store API page + the website's downloadGroups (versions, bundles).
static func _fetch_fa_shop(source: Dictionary, query: String, page: int, opts: Dictionary, out: Dictionary) -> Dictionary:
	var req := MarketAdapters.request_for(source, query, page, "", "")
	if not str(req["error"]).is_empty():
		out["error"] = str(req["error"])
		return out
	var url := str(req["url"])
	if not await robots_allowed(url):
		out["error"] = I18n.t("%s: robots.txt disallows automated requests – please add the site as a bookmark") % MarketDlProto.host_of(url)
		return out
	var res := await fetch_text(url, req["headers"], MarketAdapters.ttl(source), bool(opts.get("force", false)))
	out["from_cache"] = res["from_cache"]
	out["stale"] = res["stale"]
	out["fetched"] = res["fetched"]
	if not res["ok"]:
		out["error"] = _friendly_error(source, res)
		return out
	var groups := await fa_groups(source, bool(opts.get("force", false)))
	var per_page := int((source.get("paging", {}) as Dictionary).get("per_page", 24))
	var parsed := MarketFaShop.parse(source, str(res["text"]), groups, {"page": page, "query": query, "per_page": per_page})
	out["packages"] = parsed["packages"]
	out["has_more"] = parsed["has_more"]
	out["error"] = str(parsed["error"])
	if str(out["error"]).is_empty() and groups.is_empty() and not str(source.get("groups_url", "")).is_empty():
		out["error"] = I18n.t("Version information unavailable.")
	elif bool(res["stale"]) and str(out["error"]).is_empty():
		out["error"] = I18n.t("Offline – showing the saved copy (%s).") % str(res["error"])
	return out


## downloadGroups of the FA website (cached like the listing; {} when unavailable).
static func fa_groups(source: Dictionary, force: bool = false) -> Dictionary:
	var gurl := str(source.get("groups_url", ""))
	if gurl.is_empty():
		return {}
	if not force and _fa_groups_cache.has(gurl) and Time.get_unix_time_from_system() - float(_fa_groups_cache[gurl]["at"]) < float(MarketAdapters.ttl(source)):
		return _fa_groups_cache[gurl]["groups"]
	if not gurl.begins_with("/") and not gurl.begins_with("file://") and not await robots_allowed(gurl):
		return {}
	var gr := await fetch_text(gurl, [], MarketAdapters.ttl(source), force)
	var groups := MarketFaShop.parse_download_groups(str(gr["text"])) if bool(gr["ok"]) else {}
	if not groups.is_empty():
		_fa_groups_cache[gurl] = {"at": Time.get_unix_time_from_system(), "groups": groups}
	return groups


## One call of a Piwigo gallery's API through the listing cache -> {data, error, from_cache}.
static func piwigo_call(source: Dictionary, op: String, args: Dictionary = {}, ttl: int = MarketPiwigo.IMAGES_TTL, force: bool = false) -> Dictionary:
	var url := MarketPiwigo.request(source, op, args)
	if url.is_empty():
		return {"data": {}, "error": I18n.t("No URL given."), "text": ""}
	var res := await fetch_text(url, [], ttl, force)
	if not bool(res["ok"]):
		var err := _friendly_error(source, res)
		if not str(res.get("text", "")).is_empty():
			var pr := MarketPiwigo.parse_result(str(res["text"]))
			if not str(pr["error"]).is_empty():
				err = str(pr["error"])
		return {"data": {}, "error": err, "text": ""}
	var r := MarketPiwigo.parse_result(str(res["text"]))
	if not str(r["error"]).is_empty() and not bool(res["from_cache"]):
		DirAccess.remove_absolute(_cache_path(url))
	r["text"] = str(res["text"])
	r["from_cache"] = res["from_cache"]
	r["stale"] = res["stale"]
	return r


static var _fa_detail_cache: Dictionary = {}     # package id -> enriched package

## FA pack detail: the pack's individual files from the Live Gallery (tag named like the pack),
## as direct downloads next to the Patreon ZIP. Free packs only; cached per session + on disk.
static func _fa_gallery_files(source: Dictionary, pkg: Dictionary) -> Dictionary:
	var pid := str(pkg.get("id", ""))
	if _fa_detail_cache.has(pid):
		return _fa_detail_cache[pid]
	var gurl := str(source.get("gallery_url", ""))
	if gurl.is_empty() or bool(pkg.get("patron_only", false)) or not MarketPkg.is_free(pkg):
		return pkg
	var gsrc := MarketSources.find(MarketSources.defaults(), "fa-gallery")
	if gsrc.is_empty():
		gsrc = {"id": "fa-gallery", "type": "piwigo", "url": gurl, "author": "Forgotten Adventures"}
	gsrc = gsrc.duplicate(true)
	gsrc["url"] = gurl
	var tr_ := await piwigo_call(gsrc, "tags", {}, MarketPiwigo.ALBUM_TTL)
	if not str(tr_["error"]).is_empty():
		return pkg
	var want := MarketFaShop.norm_title(str(pkg.get("gallery_title", pkg.get("title", ""))))
	var want2 := MarketFaShop.norm_title(str(pkg.get("gallery_title", pkg.get("title", ""))).get_slice(" – ", 0))
	var tag: Dictionary = {}
	for t: Dictionary in MarketPiwigo.parse_tags(tr_["data"]):
		var n := MarketFaShop.norm_title(str(t["name"]))
		if n == want:
			tag = t
			break
		if tag.is_empty() and n == want2 and not want2.is_empty():
			tag = t
	if tag.is_empty():
		return pkg
	var out := pkg.duplicate(true)
	var files: Array = out["download_urls"]
	var page := 1
	while page <= 10:
		var ir := await piwigo_call(gsrc, "tag", {"tag_id": int(tag["id"]), "per_page": MarketPiwigo.MAX_PER_PAGE, "page": page}, MarketPiwigo.ALBUM_TTL)
		if not str(ir["error"]).is_empty():
			break
		var parsed := MarketPiwigo.parse_images(gsrc, str(ir["text"]), {})
		for ip: Dictionary in parsed["packages"]:
			for d: Dictionary in ip["download_urls"]:
				var f := d.duplicate(true)
				f["direct"] = true
				files.append(f)
		if not bool(parsed["has_more"]):
			break
		page += 1
	out["mixed_files"] = true
	out["gallery_tag"] = str(tag["name"])
	_fa_detail_cache[pid] = out
	return out


## Extra metadata for one package (lazy, when the detail pane opens). Currently the itch.io
## dialect (`<page>/data.json`: authors, tags, cover image), dmc_index manifests and the Live
## Gallery files of free Forgotten Adventures packs.
## Returns the (possibly enriched) package; never fails loudly.
static func detail(source: Dictionary, pkg: Dictionary) -> Dictionary:
	if str(source.get("type", "")) == "fa_shop":
		return await _fa_gallery_files(source, pkg)
	var url := str(pkg.get("detail_url", ""))
	if url.is_empty() or not url.begins_with("http"):
		return pkg
	var res := await fetch_text(url, [], MarketAdapters.PAGE_TTL, false)
	var json := JSON.new()
	if not res["ok"] or json.parse(str(res["text"])) != OK or not (json.data is Dictionary):
		if str(source.get("dialect", "")) == "itch":
			return await _itch_files(pkg, pkg.duplicate(true))
		return pkg
	var d: Dictionary = json.data
	var out := pkg.duplicate(true)
	if str(source.get("type", "")) == "dmc_index":
		var parsed := MarketAdapters.parse_dmc_index(source, {"packages": [d]}, url)
		if not (parsed["packages"] as Array).is_empty():
			var fresh: Dictionary = parsed["packages"][0]
			fresh["id"] = pkg["id"]
			fresh["detail_url"] = url
			return fresh
		return pkg
	# itch.io data.json
	var authors: Variant = d.get("authors")
	if authors is Array and not (authors as Array).is_empty() and authors[0] is Dictionary:
		var names := PackedStringArray()
		for a in authors:
			if a is Dictionary and not str(a.get("name", "")).is_empty():
				names.append(str(a["name"]))
		if not names.is_empty():
			out["author"] = ", ".join(names)
	var tags: Variant = d.get("tags")
	if tags is Array:
		for t in tags:
			if not out["tags"].has(str(t)):
				out["tags"].append(str(t))
	var cover := str(d.get("cover_image", "")) if d.get("cover_image") != null else ""
	if not cover.is_empty() and not out["preview_urls"].has(cover):
		out["preview_urls"].insert(0, cover)
	for shot in d.get("screenshots", []) if d.get("screenshots") is Array else []:
		if shot is String and not out["preview_urls"].has(shot):
			out["preview_urls"].append(shot)
	return await _itch_files(pkg, out)


## itch.io: list the uploads (names, sizes) of the store page. The page is public and allowed by
## robots.txt; the files themselves stay browser-only (download flow needs a session).
static func _itch_files(pkg: Dictionary, out: Dictionary) -> Dictionary:
	var page := str(pkg.get("page_url", ""))
	if not MarketDlProto.host_of(page).ends_with(".itch.io") or not (await robots_allowed(page)):
		return out
	var pr := await fetch_text(page, [], MarketAdapters.PAGE_TTL, false)
	if not bool(pr["ok"]):
		return out
	var ups := MarketAdapters.parse_itch_uploads(str(pr["text"]), page)
	if ups.is_empty():
		return out
	var total := 0
	for u: Dictionary in ups:
		total += int(u.get("size", 0))
	out["download_urls"] = ups
	if total > 0:
		out["size"] = total
	return out


## robots.txt check before scraping an HTML page (html_opengraph sources). The file is cached
## for a day; a host without robots.txt (or an unreachable one) counts as allowed.
static func robots_allowed(url: String) -> bool:
	var u := MarketDlProto.parse_url(url)
	if not u["ok"]:
		return true
	var origin := MarketDlProto.origin_of(url)
	if not _robots.has(origin):
		var res := await fetch_text(origin + "/robots.txt", [], ROBOTS_TTL, false)
		_robots[origin] = str(res["text"]) if bool(res["ok"]) else ""
	return MarketAdapters.robots_allows(str(_robots[origin]), str(u["path"]), "TableImp")


## GET with disk cache. -> {ok, text, error, code, from_cache, stale, fetched}
## Local files ("file://…" or absolute paths) are read directly — handy for testing an index.
static func fetch_text(url: String, headers: Array = [], ttl: int = 3600, force: bool = false, interval_ms: int = MIN_INTERVAL_MS) -> Dictionary:
	var out := {"ok": false, "text": "", "error": "", "code": 0, "from_cache": false, "stale": false, "fetched": 0.0}
	if url.begins_with("file://") or url.begins_with("/"):
		var p := url.trim_prefix("file://")
		if not FileAccess.file_exists(p):
			out["error"] = I18n.t("File not found: %s") % p
			return out
		out["ok"] = true
		out["text"] = FileAccess.get_file_as_string(p)
		out["fetched"] = Time.get_unix_time_from_system()
		return out
	if not MarketDlProto.parse_url(url)["ok"]:
		out["error"] = I18n.t("Invalid URL.")
		return out
	_prune_soon()
	var cpath := _cache_path(url)
	var cached: Variant = Store.read_json(cpath, null)
	var has_cache: bool = cached is Dictionary and cached.has("body")
	var now := Time.get_unix_time_from_system()
	if has_cache:
		out["fetched"] = float(cached.get("fetched", 0.0))
		if not force and now - float(out["fetched"]) < float(ttl):
			out["ok"] = true
			out["text"] = str(cached["body"])
			out["from_cache"] = true
			return out
	if offline:
		if has_cache:
			out["ok"] = true
			out["text"] = str(cached["body"])
			out["from_cache"] = true
			out["stale"] = true
		else:
			out["offline"] = true
			out["error"] = I18n.t("Offline (no saved copy).")
		return out
	var req_headers: Array = headers.duplicate()
	if has_cache:
		if not str(cached.get("etag", "")).is_empty():
			req_headers.append("If-None-Match: " + str(cached["etag"]))
		elif not str(cached.get("last_modified", "")).is_empty():
			req_headers.append("If-Modified-Since: " + str(cached["last_modified"]))
	var fopts := {"headers": req_headers, "min_interval_ms": interval_ms, "timeout": 25.0}
	var res: Dictionary
	if http_fetch.is_valid():
		res = await http_fetch.call(url, fopts)
	else:
		res = await Http.fetch(url, fopts)
	out["code"] = int(res.get("code", 0))
	if int(res.get("code", 0)) == 304 and has_cache:
		cached["fetched"] = now
		Store.write_json(cpath, cached, false)
		out["ok"] = true
		out["text"] = str(cached["body"])
		out["from_cache"] = true
		out["fetched"] = now
		return out
	if bool(res.get("ok", false)):
		var text: String = Http.text(res)
		var h: Dictionary = res.get("headers", {})
		Store.write_json(cpath, {"url": _redact(url), "fetched": now, "etag": str(h.get("etag", "")), "last_modified": str(h.get("last-modified", "")), "body": text}, false)
		out["ok"] = true
		out["text"] = text
		out["fetched"] = now
		return out
	out["error"] = str(res.get("error", I18n.t("Network error")))
	if has_cache:
		out["ok"] = true
		out["text"] = str(cached["body"])
		out["from_cache"] = true
		out["stale"] = true
	else:
		# API error bodies often explain what is wrong (missing key, rate limit)
		out["text"] = Http.text(res)
	return out


static func _prune_soon() -> void:
	var dir := cache_dir()
	if _pruned == dir:
		return
	_pruned = dir
	var keep := {}
	for rec: Variant in MarketSources._state()["repos"]:
		if rec is Dictionary:
			keep[_cache_path(MarketRepo.list_url(rec)).get_file()] = true
			for f: String in (rec.get("files", {}) as Dictionary if rec.get("files") is Dictionary else {}):
				keep[_cache_path(MarketRepo.raw_url(rec, f)).get_file()] = true
	Store.spawn(prune_cache.bind(dir, keep), "Market listings")


## Removes old listings from `dir` (worker). keep: file names that stay.
static func prune_cache(dir: String, keep: Dictionary) -> void:
	var limit := int(Time.get_unix_time_from_system()) - CACHE_DAYS * 86400
	var entries: Array = []                 # [time, path]
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".json") and not keep.has(f):
			entries.append([FileAccess.get_modified_time(dir.path_join(f)), dir.path_join(f)])
	entries.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
	var bytes := 0
	for e: Array in entries:
		bytes += maxi(0, MarketFolderWatch.file_size(e[1]))
		if int(e[0]) < limit or bytes > CACHE_BYTES:
			DirAccess.remove_absolute(e[1])


## Never persist API keys that are part of a URL.
static func _redact(url: String) -> String:
	var out := url
	for param in ["token=", "key=", "api_key=", "apikey=", "access_token="]:
		var i := out.find(param)
		while i >= 0:
			var prev := out[i - 1] if i > 0 else "?"
			var end := out.find("&", i)
			if end < 0:
				end = out.length()
			if prev == "?" or prev == "&":
				out = out.substr(0, i + param.length()) + "…" + out.substr(end)
			i = out.find(param, i + param.length())
	return out


static func _friendly_error(source: Dictionary, res: Dictionary) -> String:
	var code := int(res.get("code", 0))
	var err := str(res.get("error", ""))
	if code == 401 or code == 403:
		if bool(source.get("needs_key", false)):
			return I18n.t("Access denied (HTTP %d) – check the API key.") % code
		if str(source.get("type", "")) == "github_releases" and code == 403:
			return I18n.t("GitHub rate limit reached (60 requests/hour without a token). Try again later.")
		return I18n.t("Access denied (HTTP %d) – the site does not allow automated requests.") % code
	if code == 404:
		return I18n.t("Not found (HTTP 404) – check the URL.")
	if code == 429:
		return I18n.t("Too many requests (HTTP 429) – try again later.")
	if code == 0:
		if bool(res.get("offline", false)):
			return I18n.t("Offline – no copy of this source has been saved yet.")
		var detail := err.strip_edges().trim_suffix(".")
		if detail.is_empty():
			return I18n.t("No connection to the server – check your internet connection.")
		return I18n.t("No connection to the server – check your internet connection (%s).") % detail
	return err


## Remove every cached listing (the next fetch hits the network again).
static func clear_cache() -> void:
	Store.remove_recursive(cache_dir())
