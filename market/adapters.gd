class_name MarketAdapters
extends RefCounted
## Source adapters: turn a source descriptor + a fetched document into normalized packages
## (MarketPkg). Everything here is pure parsing (no IO) so it is unit-testable with fixtures;
## the network / cache side lives in MarketListing. Descriptor fields: see market/README.md.

## [type key, English label] — translated in type_label()
const TYPES: Array = [
	["entries", "Fixed entries (source file)"],
	["dmc_index", "Table Imp package index (JSON)"],
	["rss", "RSS / Atom feed"],
	["json_map", "JSON API (declarative mapping)"],
	["github_releases", "GitHub releases"],
	["html_opengraph", "Single web page(s) (OpenGraph)"],
	["manual", "Bookmark (opens in browser)"],
	["piwigo", "Piwigo gallery (API)"],
	["fa_shop", "Forgotten Adventures shop (WooCommerce + Patreon)"],
]

const RSS_TTL := 3600
const INDEX_TTL := 21600
const PAGE_TTL := 604800
const OG_PAGE_SIZE := 6
const _DOWNLOAD_EXTS := ["zip", "dungeondraft_pack", "7z", "rar", "ogg", "mp3", "wav", "flac", "dd2vtt", "uvtt", "df2vtt",
	"mp4", "m4v", "mov", "webm", "mkv", "avi", "ogv"]
## Linked images / documents count as files only when the link is a text link (not a wrapped preview).
const _TEXT_LINK_EXTS := ["png", "jpg", "jpeg", "webp", "pdf"]
## Link texts that say nothing about the file.
const _GENERIC_LINK_TEXTS := ["download", "download now", "here", "click here", "link", "file", "get it", "mirror",
	"herunterladen", "hier"]


static func type_label(type: String) -> String:
	for t: Array in TYPES:
		if t[0] == type:
			return I18n.t(str(t[1]))
	return type


## {search: server-side search, paging, direct_download, needs_key}
static func capabilities(source: Dictionary) -> Dictionary:
	var type := str(source.get("type", ""))
	var caps := {"search": false, "paging": false, "direct_download": false, "needs_key": bool(source.get("needs_key", false))}
	match type:
		"entries":
			caps["direct_download"] = true
		"dmc_index":
			caps["paging"] = true
			caps["direct_download"] = true
		"rss":
			caps["paging"] = not _rss_page_param(source).is_empty()
			caps["direct_download"] = str(source.get("dialect", "")) != "itch"
		"json_map":
			var tmpl := str(source.get("url", "")) + str(source.get("search_url", ""))
			caps["search"] = bool(source.get("search", tmpl.find("{query}") >= 0))
			caps["paging"] = str((source.get("paging", {}) as Dictionary).get("type", "none")) != "none"
			var mp: Dictionary = source.get("map", {})
			caps["direct_download"] = (not MarketPath.is_empty_value(mp.get("download_url")) or not MarketPath.is_empty_value(mp.get("files"))) and not bool(source.get("requires_login", false))
		"github_releases":
			caps["paging"] = true
			caps["direct_download"] = true
		"html_opengraph":
			caps["paging"] = page_urls(source).size() > OG_PAGE_SIZE
			caps["direct_download"] = true
		"manual":
			caps["direct_download"] = not (source.get("downloads", []) as Array).is_empty()
		"piwigo":
			caps["search"] = true
			caps["paging"] = true
			caps["direct_download"] = true
		"fa_shop":
			caps["search"] = str(source.get("url", "")).find("{query}") >= 0
			caps["paging"] = true
	return caps


## Seconds a cached listing stays fresh.
static func ttl(source: Dictionary) -> int:
	var custom := int(source.get("ttl", 0))
	if custom > 0:
		return custom
	match str(source.get("type", "")):
		"rss":
			return RSS_TTL
		"html_opengraph":
			return PAGE_TTL
	return INDEX_TTL


## Request for one listing page. -> {url, headers: Array, error}
## `key` = the user's API key for this source ("" if none); `cursor` = `next` of the previous page.
static func request_for(source: Dictionary, query: String = "", page: int = 1, cursor: String = "", key: String = "") -> Dictionary:
	var type := str(source.get("type", ""))
	var url := str(source.get("url", "")).strip_edges()
	var headers: Array = []
	for h in source.get("headers", []):
		headers.append(str(h))
	if bool(source.get("needs_key", false)) and key.is_empty():
		return {"url": "", "headers": headers, "error": I18n.t("API key missing – enter it in the source settings.")}
	var key_header := str(source.get("key_header", ""))
	if not key.is_empty() and not key_header.is_empty():
		headers.append(key_header.replace("{key}", key))
	match type:
		"dmc_index":
			if not cursor.is_empty():
				url = cursor
		"rss":
			var pp := _rss_page_param(source)
			if page > 1 and not pp.is_empty():
				url += ("&" if url.find("?") >= 0 else "?") + "%s=%d" % [pp, page]
		"json_map", "fa_shop":
			var paging: Dictionary = source.get("paging", {})
			var per_page := int(paging.get("per_page", 30))
			var start := int(paging.get("start", 1))
			var q := query.strip_edges()
			if q.is_empty():
				q = str(source.get("default_query", ""))
			var tmpl := url
			if not query.strip_edges().is_empty() and not str(source.get("search_url", "")).is_empty():
				tmpl = str(source["search_url"])
			url = MarketPath.render(tmpl, {}, {
				"query": q, "page": start + page - 1, "offset": (page - 1) * per_page,
				"per_page": per_page, "key": key,
			}, true)
		"github_releases":
			var repo := github_repo(url)
			if repo.is_empty():
				return {"url": "", "headers": headers, "error": I18n.t("Repository not recognized (expected: owner/project or a GitHub URL).")}
			url = "https://api.github.com/repos/%s/releases?per_page=20&page=%d" % [repo, page]
			headers.append("Accept: application/vnd.github+json")
			if not key.is_empty() and key_header.is_empty():
				headers.append("Authorization: Bearer " + key)
	if url.is_empty():
		return {"url": "", "headers": headers, "error": I18n.t("No URL given.")}
	return {"url": url, "headers": headers, "error": ""}


## Parse a fetched listing document. ctx: {url, query, page}
## -> {packages: Array[Dictionary], has_more: bool, next: String, error: String}
static func parse(source: Dictionary, text: String, ctx: Dictionary = {}) -> Dictionary:
	var type := str(source.get("type", ""))
	var res := {"packages": [], "has_more": false, "next": "", "error": ""}
	if type == "rss":
		res = parse_rss(source, text, int(ctx.get("page", 1)))
	elif type == "html_opengraph":
		var pkg := parse_opengraph(source, text, str(ctx.get("url", source.get("url", ""))))
		if pkg.is_empty():
			res["error"] = I18n.t("The page contains no usable metadata.")
		else:
			res["packages"] = [pkg]
	elif type == "manual":
		res["packages"] = manual_packages(source)
	elif type == "fa_shop":
		res = MarketFaShop.parse(source, text, ctx.get("groups", {}) if ctx.get("groups") is Dictionary else {}, ctx)
	elif type == "piwigo":
		var pr := MarketPiwigo.parse_images(source, text, ctx)
		res = {"packages": pr["packages"], "has_more": pr["has_more"], "next": "", "error": pr["error"]}
	else:
		var json := JSON.new()
		if json.parse(text) != OK:
			res["error"] = I18n.t("The response is not valid JSON (line %d).") % json.get_error_line()
			return _typed(res)
		var data: Variant = json.data
		match type:
			"dmc_index":
				res = parse_dmc_index(source, data, str(ctx.get("url", source.get("url", ""))))
			"json_map":
				res = parse_json_map(source, data)
			"github_releases":
				res = parse_github_releases(source, data)
			_:
				res["error"] = I18n.t("Unknown source type “%s”.") % type
	return _typed(res)


static func _typed(res: Dictionary) -> Dictionary:
	var typed: Array[Dictionary] = []
	for p in res.get("packages", []):
		if p is Dictionary:
			typed.append(p)
	res["packages"] = typed
	return res

# ================================================================ dmc_index

static func parse_dmc_index(source: Dictionary, data: Variant, base_url: String = "") -> Dictionary:
	var res := {"packages": [], "has_more": false, "next": "", "error": ""}
	if not (data is Dictionary) or not (data as Dictionary).has("packages"):
		res["error"] = I18n.t("Not a Table Imp package index (the “packages” field is missing).")
		return res
	var d: Dictionary = data
	if int(d.get("dmc_index", 1)) > 1:
		res["error"] = I18n.t("Index version %d is not supported by this version of the app.") % int(d["dmc_index"])
		return res
	var sid := str(source.get("id", ""))
	for raw in d.get("packages", []):
		if not (raw is Dictionary):
			continue
		var p: Dictionary = raw
		var native := str(p.get("id", ""))
		if native.is_empty():
			native = Store.slugify(str(p.get("title", "")))
		var pkg := MarketPkg.make(sid, native)
		pkg["title"] = str(p.get("title", native))
		pkg["author"] = str(p.get("author", ""))
		pkg["description"] = str(p.get("description", ""))
		pkg["version"] = str(p.get("version", ""))
		pkg["updated"] = str(p.get("updated", ""))
		pkg["thumbnail_url"] = _abs(base_url, str(p.get("thumbnail_url", "")))
		pkg["page_url"] = _abs(base_url, str(p.get("page_url", d.get("homepage", ""))))
		pkg["detail_url"] = _abs(base_url, str(p.get("manifest", "")))
		for u in p.get("preview_urls", []):
			pkg["preview_urls"].append(_abs(base_url, str(u)))
		for t in p.get("tags", []):
			pkg["tags"].append(str(t))
		for ct: String in MarketRules.types_of(p.get("content_types", [])):
			pkg["content_types"].append(ct)
		pkg["types_given"] = not (pkg["content_types"] as Array).is_empty()
		if p.has("biome"):
			pkg["biome"] = p["biome"]
		if p.get("unpack") is Array:
			pkg["unpack"] = p["unpack"]
		var lic: Variant = p.get("license", {})
		if lic is Dictionary:
			pkg["license"] = MarketPkg.license(str(lic.get("name", "")), str(lic.get("url", "")), str(lic.get("spdx", "")), str(lic.get("attribution", lic.get("attribution_text", ""))))
		elif lic is String:
			pkg["license"] = MarketPkg.license(lic)
		if p.has("price") and p["price"] is Dictionary:
			pkg["price"] = {"amount": MarketPath.to_number(p["price"].get("amount", 0)), "currency": str(p["price"].get("currency", ""))}
		else:
			pkg["price"] = {"amount": 0.0, "currency": ""}
		var total := 0
		for raw_dl in p.get("downloads", []):
			if not (raw_dl is Dictionary):
				continue
			var dl: Dictionary = raw_dl
			var url := _abs(base_url, str(dl.get("url", "")))
			if url.is_empty():
				continue
			var size := int(MarketPath.to_number(dl.get("size", 0)))
			total += size
			pkg["download_urls"].append(MarketPkg.download(url, str(dl.get("filename", "")), size, str(dl.get("sha256", "")),
				_mime_for_format(str(dl.get("format", ""))), bool(dl.get("requires_login", false)),
				str(dl.get("label", dl.get("name", ""))), str(dl.get("description", "")), str(dl.get("type", ""))))
		pkg["size"] = total
		pkg["alternatives"] = bool(p.get("alternatives", false))
		res["packages"].append(_finish(source, pkg))
	var next := str(d.get("next", ""))
	if not next.is_empty():
		res["next"] = _abs(base_url, next)
		res["has_more"] = true
	return res


static func _mime_for_format(format: String) -> String:
	match format:
		"zip":
			return "application/zip"
		"dungeondraft_pack":
			return "application/x-dungeondraft-pack"
	return ""

# ================================================================ rss / atom

static func _rss_page_param(source: Dictionary) -> String:
	var pp := str(source.get("page_param", ""))
	if pp.is_empty() and str(source.get("dialect", "")) == "itch":
		return "page"
	return pp


## Raw feed items: Array of Dictionaries keyed by lower-case element path ("title", "author/name",
## "dc:creator", …) plus "_categories", "_enclosures" [{url,type,length}], "_images".
static func parse_feed_items(xml: String) -> Array:
	var items: Array = []
	var p := XMLParser.new()
	if xml.strip_edges().is_empty() or p.open_buffer(xml.to_utf8_buffer()) != OK:
		return items
	var cur: Variant = null
	var stack: Array[String] = []
	var texts: Array[String] = []
	while p.read() == OK:
		match p.get_node_type():
			XMLParser.NODE_ELEMENT:
				var name := p.get_node_name().to_lower()
				if cur == null:
					if name == "item" or name == "entry":
						cur = {"_categories": [], "_enclosures": [], "_images": []}
						stack.clear()
						texts.clear()
					continue
				var item: Dictionary = cur
				if name == "link" and p.has_attribute("href"):
					var rel := p.get_named_attribute_value_safe("rel")
					if rel == "enclosure":
						item["_enclosures"].append({"url": p.get_named_attribute_value_safe("href"), "type": p.get_named_attribute_value_safe("type"), "length": p.get_named_attribute_value_safe("length")})
					elif rel.is_empty() or rel == "alternate":
						item["link"] = p.get_named_attribute_value_safe("href")
				elif name == "enclosure":
					item["_enclosures"].append({"url": p.get_named_attribute_value_safe("url"), "type": p.get_named_attribute_value_safe("type"), "length": p.get_named_attribute_value_safe("length")})
				elif name == "media:thumbnail" or (name == "media:content" and p.get_named_attribute_value_safe("medium") != "audio" and not p.get_named_attribute_value_safe("type").begins_with("audio")):
					var mu := p.get_named_attribute_value_safe("url")
					if not mu.is_empty():
						item["_images"].append(mu)
				elif name == "category" and p.has_attribute("term"):
					item["_categories"].append(p.get_named_attribute_value_safe("term"))
				if not p.is_empty():
					stack.append(name)
					texts.append("")
			XMLParser.NODE_TEXT:
				if cur != null and not texts.is_empty():
					texts[texts.size() - 1] += p.get_node_data().xml_unescape()
			XMLParser.NODE_CDATA:
				# Godot's XMLParser exposes CDATA content through get_node_name()
				if cur != null and not texts.is_empty():
					texts[texts.size() - 1] += p.get_node_name()
			XMLParser.NODE_ELEMENT_END:
				var end_name := p.get_node_name().to_lower()
				if cur == null:
					continue
				if stack.is_empty():
					if end_name == "item" or end_name == "entry":
						items.append(cur)
						cur = null
					continue
				var key := "/".join(PackedStringArray(stack))
				var text := texts[texts.size() - 1].strip_edges()
				stack.pop_back()
				texts.pop_back()
				var it: Dictionary = cur
				if end_name == "category":
					if not text.is_empty():
						it["_categories"].append(text)
				elif not text.is_empty() and not it.has(key):
					it[key] = text
	return items


static func parse_rss(source: Dictionary, xml: String, page: int = 1) -> Dictionary:
	var res := {"packages": [], "has_more": false, "next": "", "error": ""}
	var head := xml.substr(0, 600).to_lower()
	if head.find("<rss") < 0 and head.find("<feed") < 0 and head.find("<rdf") < 0:
		res["error"] = I18n.t("The response is not an RSS/Atom feed.")
		return res
	var itch := str(source.get("dialect", "")) == "itch"
	var sid := str(source.get("id", ""))
	var raw_items := parse_feed_items(xml)
	for raw in raw_items:
		var it: Dictionary = raw
		var link := _first(it, ["link", "guid", "id"])
		var native := _first(it, ["guid", "id", "link"])
		if native.is_empty():
			native = Store.slugify(_first(it, ["title"]))
		var pkg := MarketPkg.make(sid, native)
		pkg["title"] = MarketPkg.strip_html(_first(it, ["plaintitle", "title"]))
		pkg["page_url"] = link
		var raw_desc := _first(it, ["description", "content:encoded", "summary", "content"])
		pkg["description"] = MarketPkg.strip_html(raw_desc)
		pkg["updated"] = _first(it, ["updatedate", "updated", "pubdate", "published", "dc:date"])
		pkg["author"] = MarketPkg.strip_html(_first(it, ["author/name", "dc:creator", "author", "itunes:author"]))
		for c in it["_categories"]:
			pkg["tags"].append(str(c))
		# thumbnail: dialect field, media:*, first <img> of the description, image enclosure
		var thumb := _first(it, ["imageurl"])
		if thumb.is_empty() and not (it["_images"] as Array).is_empty():
			thumb = str(it["_images"][0])
		if thumb.is_empty():
			thumb = first_img_src(raw_desc)
		for enc in it["_enclosures"]:
			var eurl := str(enc.get("url", ""))
			if eurl.is_empty():
				continue
			var mime := str(enc.get("type", ""))
			var ext := MarketDlProto.filename_from_url(eurl).get_extension().to_lower()
			if mime.begins_with("image/") or ext in MarketPkg.IMAGE_EXTS:
				if thumb.is_empty():
					thumb = eurl
				continue
			if itch:
				continue
			var size := str(enc.get("length", "")).to_int() if str(enc.get("length", "")).is_valid_int() else 0
			pkg["download_urls"].append(MarketPkg.download(eurl, "", size, "", mime))
			pkg["size"] = int(pkg["size"]) + size
			if (mime.begins_with("audio/") or ext in MarketPkg.AUDIO_EXTS) and str(pkg["audio_preview_url"]).is_empty():
				pkg["audio_preview_url"] = eurl
		pkg["thumbnail_url"] = thumb
		if not thumb.is_empty():
			pkg["preview_urls"].append(thumb)
		if itch:
			# itch.io: metadata is public, files are only reachable through the store page.
			if it.has("price"):
				pkg["price"] = {"amount": MarketPath.to_number(it["price"]), "currency": _first(it, ["currency"])}
			if str(pkg["author"]).is_empty():
				var host := MarketDlProto.host_of(link)
				if host.ends_with(".itch.io"):
					pkg["author"] = host.trim_suffix(".itch.io")
			if not link.is_empty():
				pkg["detail_url"] = link.trim_suffix("/") + "/data.json"
			pkg["requires_login"] = true
		res["packages"].append(_finish(source, pkg))
	if not _rss_page_param(source).is_empty():
		res["has_more"] = raw_items.size() >= int(source.get("per_page", 25))
	return res


static func first_img_src(html: String) -> String:
	for attrs in tag_attrs(html, "img", 1):
		return MarketPkg.decode_entities(str(attrs.get("src", "")))
	return ""


static func _first(d: Dictionary, keys: Array) -> String:
	for k in keys:
		var v := str(d.get(k, ""))
		if not v.is_empty():
			return v
	return ""

# ================================================================ json_map

static func parse_json_map(source: Dictionary, data: Variant) -> Dictionary:
	var res := {"packages": [], "has_more": false, "next": "", "error": ""}
	var m: Dictionary = source.get("map", {})
	var raw: Variant = MarketPath.get_value(data, str(m.get("items_path", "")))
	var items: Array = []
	if raw is Array:
		items = raw
	elif raw is Dictionary:
		items = (raw as Dictionary).values()
	elif raw == null:
		# an empty result set is not an error if the document itself is an object/array
		if not (data is Dictionary or data is Array):
			res["error"] = I18n.t("Unexpected response (not a JSON object).")
		elif data is Dictionary and (data as Dictionary).has("error"):
			res["error"] = I18n.t("API error: %s") % MarketPath.to_text(MarketPath.get_value(data, "error.info|error.message|error.detail|error|detail"))
		elif data is Dictionary and (data as Dictionary).has("detail") and (data as Dictionary).size() == 1:
			res["error"] = I18n.t("API error: %s") % str(data["detail"])
		return res
	else:
		res["error"] = I18n.t("items_path “%s” does not point to a list.") % str(m.get("items_path", ""))
		return res
	var sort_by := str(m.get("sort_by", ""))
	if not sort_by.is_empty():
		items = items.duplicate()
		items.sort_custom(func(a: Variant, b: Variant) -> bool:
			return MarketPath.to_number(MarketPath.get_value(a, sort_by)) < MarketPath.to_number(MarketPath.get_value(b, sort_by)))
	var sid := str(source.get("id", ""))
	for raw_item in items:
		if not (raw_item is Dictionary):
			continue
		var it: Dictionary = raw_item
		var title := MarketPkg.strip_html(_text(it, m.get("title")))
		var strip_prefix := str(m.get("title_strip_prefix", ""))
		if not strip_prefix.is_empty():
			title = title.trim_prefix(strip_prefix)
		var native := _text(it, m.get("id"))
		var id_regex := str(m.get("id_regex", ""))
		if not id_regex.is_empty() and not native.is_empty():
			# e.g. Tabletop Audio: the numeric prefix of the file link ("537_Metro_Dead_Drop.mp3" -> 537)
			var re := RegEx.new()
			if re.compile(id_regex) == OK:
				var mm := re.search(native)
				if mm != null:
					native = mm.get_string(1) if mm.get_group_count() >= 1 else mm.get_string()
		if native.is_empty():
			native = Store.slugify(title)
		if native.is_empty() or (title.is_empty() and m.has("title")):
			continue
		var pkg := MarketPkg.make(sid, native)
		if m.has("legacy_id"):
			var legacy := _text(it, m.get("legacy_id"))
			if not legacy.is_empty() and legacy != native:
				pkg["legacy_id"] = "%s:%s" % [sid, legacy]
		pkg["title"] = title
		pkg["author"] = MarketPkg.strip_html(_text(it, m.get("author")))
		pkg["description"] = MarketPkg.strip_html(_text(it, m.get("description")))
		pkg["page_url"] = _text(it, m.get("page_url"))
		pkg["version"] = _text(it, m.get("version"))
		pkg["updated"] = _text(it, m.get("updated"))
		pkg["audio_preview_url"] = _first_of(it, m.get("audio_preview"))
		pkg["thumbnail_url"] = _first_of(it, m.get("thumbnail"))
		pkg["preview_urls"] = _list(it, m.get("previews"))
		if (pkg["preview_urls"] as Array).is_empty() and not str(pkg["thumbnail_url"]).is_empty():
			pkg["preview_urls"] = [pkg["thumbnail_url"]]
		pkg["tags"] = _list(it, m.get("tags"))
		pkg["size"] = int(MarketPath.to_number(MarketPath.field(it, m.get("size"))))
		# content types: explicit list, or keyword map over a text field
		var ct_text := _text(it, m.get("content_types")).to_lower()
		var ct_map: Variant = m.get("content_type_map")
		if ct_map is Dictionary:
			for kw in ct_map:
				if ct_text.find(str(kw).to_lower()) >= 0 and str(ct_map[kw]) in MarketPkg.CONTENT_TYPES and not pkg["content_types"].has(str(ct_map[kw])):
					pkg["content_types"].append(str(ct_map[kw]))
		else:
			for ct in _list(it, m.get("content_types")):
				if str(ct) in MarketPkg.CONTENT_TYPES:
					pkg["content_types"].append(str(ct))
		# price (optionally in minor units: 499 + minor unit 2 -> 4.99)
		if m.has("price"):
			var pv: Variant = MarketPath.field(it, m.get("price"))
			if pv != null:
				var amount := MarketPath.to_number(pv)
				var minor: Variant = m.get("price_minor_unit")
				if minor != null:
					var exp := MarketPath.to_number(minor if (minor is int or minor is float) else MarketPath.field(it, minor))
					amount /= pow(10.0, exp)
				pkg["price"] = {"amount": amount, "currency": _text(it, m.get("currency"))}
		elif bool(source.get("free", false)):
			pkg["price"] = {"amount": 0.0, "currency": ""}
		# license
		var lic_name := MarketPkg.strip_html(_text(it, m.get("license_name")))
		var lic_url := _text(it, m.get("license_url"))
		if lic_name.is_empty() and not lic_url.is_empty():
			lic_name = license_name_from_url(lic_url)
		var attribution := MarketPkg.strip_html(_text(it, m.get("attribution")))
		if not lic_name.is_empty() or not lic_url.is_empty() or m.has("license_spdx"):
			pkg["license"] = MarketPkg.license(lic_name, lic_url, _text(it, m.get("license_spdx")), attribution)
		elif not attribution.is_empty():
			pkg["_attribution"] = attribution
		# downloads
		var urls := _list(it, m.get("download_url"), "\n")
		var fname := _text(it, m.get("download_filename"))
		var dl_size := int(MarketPath.to_number(MarketPath.field(it, m.get("download_size"))))
		var sha := _text(it, m.get("download_sha256"))
		for u in urls:
			var one := urls.size() == 1
			var dl := MarketPkg.download(str(u), fname if one else "", dl_size if one else 0, sha if one else "", "", bool(source.get("requires_login", false)), str(m.get("download_label", "")))
			pkg["download_urls"].append(dl)
		_map_files(it, m.get("files"), pkg, bool(source.get("requires_login", false)))
		if bool(m.get("files_alternative", false)):
			pkg["alternatives"] = true
		if int(pkg["size"]) == 0:
			pkg["size"] = dl_size
		res["packages"].append(_finish(source, pkg))
	var paging: Dictionary = source.get("paging", {})
	if str(paging.get("type", "none")) != "none":
		var per_page := int(paging.get("per_page", 30))
		res["has_more"] = items.size() >= per_page if per_page > 0 else not items.is_empty()
	return res


## `map.files`: several named files per item. Either
##   {"path": "assets", "url": "href", "name": "title", "filename": "", "size": "bytes",
##    "description": "", "sha256": "", "type": "", "mime": ""}   (specs relative to each element;
##    `path` may also point to an object whose values are URLs: its keys become the names), or
##   [{"name": "=Original", "url": "image.url", "size": "image.size"}, …]   (specs relative to the item).
static func _map_files(item: Dictionary, spec: Variant, pkg: Dictionary, login: bool) -> void:
	if spec == null:
		return
	var entries: Array = []            # [[context Dictionary, spec Dictionary, fallback name]]
	if spec is Array:
		for f in spec:
			if f is Dictionary:
				entries.append([item, f, ""])
	elif spec is Dictionary:
		var sd: Dictionary = spec
		var raw: Variant = MarketPath.get_value(item, str(sd.get("path", "")))
		if raw is Array:
			for el in raw:
				if el is Dictionary:
					entries.append([el, sd, ""])
				elif el is String:
					entries.append([{"url": el}, {"url": "url"}, ""])
		elif raw is Dictionary:
			for k in raw:
				var v: Variant = raw[k]
				if v is Dictionary:
					entries.append([v, sd, str(k)])
				elif v is String:
					entries.append([{"url": v}, {"url": "url"}, str(k)])
	var total := 0
	for e: Array in entries:
		var ctx: Dictionary = e[0]
		var f: Dictionary = e[1]
		var url := _text(ctx, f.get("url", "url"))
		if url.is_empty() or not (url.begins_with("http://") or url.begins_with("https://")):
			continue
		var name := _text(ctx, f.get("name")) if f.has("name") else ""
		if name.is_empty():
			name = str(e[2]).replace("-", " ").replace("_", " ").capitalize() if not str(e[2]).is_empty() else ""
		var desc := _file_description(ctx, f.get("description"))
		var dup := false
		for d: Dictionary in pkg["download_urls"]:
			if str(d["url"]) == url:
				dup = true
				# the same file via `download_url`: adopt the name / description of the file list
				if not name.is_empty():
					d["label"] = name
					d["name"] = name
				if not desc.is_empty():
					d["description"] = MarketPkg.strip_html(desc).replace("\n", " ").strip_edges()
				var mime := _text(ctx, f.get("mime"))
				if not mime.is_empty() and str(d.get("mime", "")).is_empty():
					d["mime"] = mime
		if dup:
			continue
		var size := int(MarketPath.to_number(MarketPath.field(ctx, f.get("size"))))
		total += size
		var fname := _text(ctx, f.get("filename")) if f.has("filename") else ""
		pkg["download_urls"].append(MarketPkg.download(url, fname, size, _text(ctx, f.get("sha256")), _text(ctx, f.get("mime")),
			login, name, desc, _text(ctx, f.get("type"))))
	if int(pkg.get("size", 0)) == 0:
		pkg["size"] = total


## Description of a file: a template ("{width} × {height} px") is only used when all its values exist.
static func _file_description(ctx: Dictionary, spec: Variant) -> String:
	if spec is String and not (spec as String).begins_with("=") and (spec as String).find("{") >= 0:
		return MarketPath.render_complete(spec, ctx)
	return _text(ctx, spec)


## Field spec or Array of specs -> text (first non-empty for arrays of specs).
static func _text(item: Dictionary, spec: Variant) -> String:
	if spec is Array:
		for s in spec:
			var t := MarketPath.to_text(MarketPath.field(item, s))
			if not t.is_empty():
				return t
		return ""
	return MarketPath.to_text(MarketPath.field(item, spec)).strip_edges()


static func _first_of(item: Dictionary, spec: Variant) -> String:
	var l := _list(item, spec, "\n")
	return str(l[0]) if not l.is_empty() else ""


## Field spec or Array of specs -> flat list of strings (Array of specs concatenates).
static func _list(item: Dictionary, spec: Variant, sep: String = ",") -> Array:
	var out: Array = []
	if spec is Array:
		for s in spec:
			for v in MarketPath.to_list(MarketPath.field(item, s), sep):
				if not out.has(v):
					out.append(v)
		return out
	return MarketPath.to_list(MarketPath.field(item, spec), sep)


static func license_name_from_url(url: String) -> String:
	var u := url.to_lower()
	var i := u.find("creativecommons.org/")
	if i < 0:
		return ""
	if u.find("/publicdomain/zero") >= 0:
		return "CC0"
	if u.find("/publicdomain/mark") >= 0:
		return "Public Domain"
	var j := u.find("/licenses/")
	if j < 0:
		return "Creative Commons"
	var parts := u.substr(j + 10).split("/", false)
	if parts.is_empty():
		return "Creative Commons"
	var name := "CC " + parts[0].to_upper()
	if parts.size() > 1 and parts[1].is_valid_float():
		name += " " + parts[1]
	return name

# ================================================================ github releases

## "owner/repo" from "owner/repo", a github.com URL or an api.github.com URL ("" if not recognised).
static func github_repo(url: String) -> String:
	var s := url.strip_edges().trim_suffix("/").trim_suffix(".git")
	for prefix in ["https://api.github.com/repos/", "http://api.github.com/repos/", "https://github.com/", "http://github.com/", "github.com/"]:
		if s.begins_with(prefix):
			s = s.substr(prefix.length())
			break
	if s.find("://") >= 0:
		return ""
	var parts := s.split("/", false)
	if parts.size() < 2 or parts[0].is_empty() or parts[1].is_empty():
		return ""
	return "%s/%s" % [parts[0], parts[1]]


static func parse_github_releases(source: Dictionary, data: Variant) -> Dictionary:
	var res := {"packages": [], "has_more": false, "next": "", "error": ""}
	if data is Dictionary:
		res["error"] = "GitHub: %s" % str((data as Dictionary).get("message", I18n.t("unexpected response")))
		return res
	if not (data is Array):
		res["error"] = I18n.t("GitHub: unexpected response.")
		return res
	var sid := str(source.get("id", ""))
	var repo := github_repo(str(source.get("url", "")))
	var repo_name := repo.get_file()
	for raw in data:
		if not (raw is Dictionary):
			continue
		var r: Dictionary = raw
		if bool(r.get("draft", false)):
			continue
		var tag := str(r.get("tag_name", ""))
		var pkg := MarketPkg.make(sid, tag if not tag.is_empty() else MarketPath.to_text(r.get("id")))
		var name := str(r.get("name", "")) if r.get("name") != null else ""
		if name.is_empty():
			name = tag
		pkg["title"] = name if name.to_lower().find(repo_name.to_lower()) >= 0 else "%s %s" % [repo_name, name]
		var author: Variant = r.get("author")
		pkg["author"] = str(author.get("login", "")) if author is Dictionary else repo.get_slice("/", 0)
		pkg["description"] = str(r.get("body", "")) if r.get("body") != null else ""
		pkg["page_url"] = str(r.get("html_url", "https://github.com/" + repo))
		pkg["version"] = tag
		pkg["updated"] = str(r.get("published_at", "")) if r.get("published_at") != null else ""
		pkg["price"] = {"amount": 0.0, "currency": ""}
		if bool(r.get("prerelease", false)):
			pkg["tags"].append(I18n.t("Pre-release"))
		var total := 0
		for raw_asset in r.get("assets", []):
			if not (raw_asset is Dictionary):
				continue
			var a: Dictionary = raw_asset
			var url := str(a.get("browser_download_url", ""))
			if url.is_empty():
				continue
			var size := int(MarketPath.to_number(a.get("size", 0)))
			total += size
			var digest := str(a.get("digest", "")) if a.get("digest") != null else ""
			var sha := digest.trim_prefix("sha256:") if digest.begins_with("sha256:") else ""
			var asset_label := str(a.get("label", "")) if a.get("label") != null else ""
			pkg["download_urls"].append(MarketPkg.download(url, str(a.get("name", "")), size, sha, str(a.get("content_type", "")), false, asset_label))
		if (pkg["download_urls"] as Array).is_empty() and not str(r.get("zipball_url", "")).is_empty() and r.get("zipball_url") != null:
			pkg["download_urls"].append(MarketPkg.download(str(r["zipball_url"]), "%s-%s.zip" % [repo_name, tag], 0, "", "application/zip", false, I18n.t("Source code (zip)")))
		pkg["size"] = total
		res["packages"].append(_finish(source, pkg))
	res["has_more"] = (data as Array).size() >= 20
	return res

# ================================================================ html / opengraph

## Attributes of every <tag …> occurrence (lower-case keys). Small tolerant scanner, no full HTML parser.
static func tag_attrs(html: String, tag: String, limit: int = 400) -> Array:
	var out: Array = []
	var lower := html.to_lower()
	var needle := "<" + tag.to_lower()
	var pos := 0
	while out.size() < limit:
		var i := lower.find(needle, pos)
		if i < 0:
			break
		var after := i + needle.length()
		pos = after
		if after >= html.length():
			break
		var next_ch := html[after]
		if next_ch != " " and next_ch != "\n" and next_ch != "\t" and next_ch != "\r" and next_ch != "/":
			continue
		var attrs := {}
		var n := html.length()
		var j := after
		while j < n and html[j] != ">":
			while j < n and (html[j] == " " or html[j] == "\n" or html[j] == "\t" or html[j] == "\r" or html[j] == "/"):
				j += 1
			if j >= n or html[j] == ">":
				break
			var ks := j
			while j < n and html[j] != "=" and html[j] != " " and html[j] != ">" and html[j] != "\n" and html[j] != "/":
				j += 1
			var key := html.substr(ks, j - ks).to_lower()
			var val := ""
			if j < n and html[j] == "=":
				j += 1
				if j < n and (html[j] == "\"" or html[j] == "'"):
					var quote := html[j]
					var end := html.find(quote, j + 1)
					if end < 0:
						end = n
					val = html.substr(j + 1, end - j - 1)
					j = end + 1
				else:
					var vs := j
					while j < n and html[j] != " " and html[j] != ">" and html[j] != "\n":
						j += 1
					val = html.substr(vs, j - vs)
			if not key.is_empty():
				attrs[key] = val
		pos = j
		out.append(attrs)
	return out


## Every <a …>…</a>: [{attrs (lower-case keys), text (plain, collapsed), has_img}].
static func anchors(html: String, limit: int = 400) -> Array:
	var out: Array = []
	var lower := html.to_lower()
	var pos := 0
	while out.size() < limit:
		var i := lower.find("<a", pos)
		if i < 0:
			break
		pos = i + 2
		if pos >= html.length() or not (html[pos] in [" ", "\n", "\t", "\r"]):
			continue
		var gt := html.find(">", pos)
		if gt < 0:
			break
		var attrs_list := tag_attrs(html.substr(i, gt - i + 1), "a", 1)
		var attrs: Dictionary = attrs_list[0] if not attrs_list.is_empty() else {}
		var close := lower.find("</a", gt)
		var next_open := lower.find("<a ", gt)
		var end := close if close >= 0 else gt + 1
		if next_open >= 0 and next_open < end:
			end = next_open             # unclosed <a>: stop at the next link
		var inner := html.substr(gt + 1, maxi(0, end - gt - 1))
		if inner.length() > 2000:
			inner = inner.substr(0, 2000)
		var text := MarketPkg.strip_html(inner).replace("\n", " ").strip_edges()
		out.append({"attrs": attrs, "text": text, "has_img": inner.to_lower().find("<img") >= 0})
		pos = maxi(pos, end)
	return out


## itch.io store page: the "uploads" list (file name, size, minimum price). The files are only
## downloadable through the store page in the browser, so every entry is `requires_login`.
static func parse_itch_uploads(html: String, page_url: String) -> Array:
	var out: Array = []
	var start := html.find("class=\"uploads\"")
	if start < 0:
		return out
	var stop := html.find("game_comments_widget", start)
	var block := html.substr(start, (stop - start) if stop > start else 40000)
	var parts := block.split("<div class=\"upload\"", false)
	for i in range(1, parts.size()):
		var part: String = parts[i]
		var name := ""
		for a in tag_attrs(part, "strong", 4):
			if str(a.get("class", "")).find("name") >= 0 and not str(a.get("title", "")).is_empty():
				name = MarketPkg.decode_entities(str(a["title"]))
				break
		if name.is_empty():
			name = _text_after(part, "class=\"name\"")
		if name.is_empty():
			continue
		var size_text := ""
		var fs := part.find("class=\"file_size\"")
		if fs >= 0:
			var sp := part.find("<span>", fs)
			var se := part.find("</span>", sp + 6) if sp >= 0 else -1
			if sp >= 0 and se > sp and se - sp < 80:
				size_text = part.substr(sp + 6, se - sp - 6)
		var note := ""
		var mp := part.find("class=\"min_price\"")
		if mp >= 0:
			var gt := part.find(">", mp)
			var endd := part.find("</div>", gt)
			if gt >= 0 and endd > gt:
				note = MarketPkg.strip_html(part.substr(gt + 1, endd - gt - 1))
		var url := page_url.trim_suffix("/") + "#upload-%d" % i
		var d := MarketPkg.download(url, name, MarketPkg.parse_size(size_text), "", "", true, "", note)
		out.append(d)
	return out


## Text between the first tag carrying `marker` (e.g. class='license-name') and its closing "<".
static func _text_after(html: String, marker: String) -> String:
	var i := html.find(marker)
	if i < 0:
		return ""
	var gt := html.find(">", i)
	if gt < 0:
		return ""
	var lt := html.find("<", gt)
	if lt < 0:
		return ""
	return MarketPkg.decode_entities(html.substr(gt + 1, lt - gt - 1)).strip_edges()


## One web page -> one package card via OpenGraph / <title> metadata + direct archive / audio links.
static func parse_opengraph(source: Dictionary, html: String, url: String) -> Dictionary:
	var meta := {}
	for a in tag_attrs(html, "meta"):
		var key := str(a.get("property", a.get("name", ""))).to_lower()
		if not key.is_empty() and a.has("content") and not meta.has(key):
			meta[key] = MarketPkg.decode_entities(str(a["content"]))
	var title := str(meta.get("og:title", meta.get("twitter:title", "")))
	if title.is_empty():
		var ti := html.to_lower().find("<title")
		if ti >= 0:
			title = _text_after(html.substr(ti, 600), "<title")
	if title.is_empty():
		return {}
	var sid := str(source.get("id", ""))
	var pkg := MarketPkg.make(sid, Store.slugify(MarketDlProto.host_of(url) + "-" + str(MarketDlProto.parse_url(url)["path"]), 80))
	pkg["title"] = MarketPkg.strip_html(title)
	pkg["description"] = MarketPkg.strip_html(str(meta.get("og:description", meta.get("description", meta.get("twitter:description", "")))))
	pkg["page_url"] = str(meta.get("og:url", url)) if str(meta.get("og:url", "")).begins_with("http") else url
	var img := str(meta.get("og:image", meta.get("twitter:image", "")))
	if not img.is_empty():
		pkg["thumbnail_url"] = _abs(url, img)
		pkg["preview_urls"] = [pkg["thumbnail_url"]]
	pkg["author"] = str(meta.get("author", meta.get("article:author", "")))
	if str(pkg["author"]).is_empty():
		for marker in ["class=\"username\"", "class='username' ", "rel=\"author\"", "itemprop=\"author\""]:
			var who := _text_after(html, marker)
			if not who.is_empty() and who.length() < 80:
				pkg["author"] = who
				break
	# license: OpenGameArt markup, then rel="license" links
	var lic_name := _text_after(html, "license-name")
	var lic_url := ""
	for link: Dictionary in anchors(html, 2000):
		var a: Dictionary = link["attrs"]
		var href := MarketPkg.decode_entities(str(a.get("href", "")))
		if href.is_empty():
			continue
		if str(a.get("rel", "")).to_lower().find("license") >= 0 and lic_url.is_empty():
			lic_url = _abs(url, href)
			continue
		var abs_url := _abs(url, href)
		var fname := MarketDlProto.filename_from_url(abs_url)
		var ext := fname.get_extension().to_lower()
		var text := str(link["text"])
		if not (ext in _DOWNLOAD_EXTS):
			if not (ext in _TEXT_LINK_EXTS) or text.is_empty() or bool(link["has_img"]) or abs_url == str(pkg["thumbnail_url"]):
				continue
		var dup := false
		for d in pkg["download_urls"]:
			if d["url"] == abs_url:
				dup = true
		if dup or (pkg["download_urls"] as Array).size() >= 40:
			continue
		var size := 0
		var type_attr := str(a.get("type", ""))
		var li := type_attr.find("length=")
		if li >= 0:
			size = int(MarketPath.to_number(type_attr.substr(li + 7)))
		# the link text names the file unless it only repeats the file name / says "download"
		var label := ""
		var lt := text.to_lower()
		if not text.is_empty() and text.length() <= 120 and lt != fname.to_lower() and lt != fname.get_basename().to_lower() \
				and not (lt in _GENERIC_LINK_TEXTS) and lt != ext and not lt.begins_with("http"):
			label = text
		var desc := MarketPkg.decode_entities(str(a.get("title", "")))
		if desc.to_lower() == lt or desc == fname:
			desc = ""
		pkg["download_urls"].append(MarketPkg.download(abs_url, fname, size, "", type_attr.get_slice(";", 0).strip_edges(), false, label, desc))
		pkg["size"] = int(pkg["size"]) + size
	if lic_name.is_empty() and not lic_url.is_empty():
		lic_name = license_name_from_url(lic_url)
	if not lic_name.is_empty():
		pkg["license"] = MarketPkg.license(lic_name, lic_url)
	var site := str(meta.get("og:site_name", ""))
	if not site.is_empty():
		pkg["tags"].append(site)
	return _finish(source, pkg)


## Page URLs of an html_opengraph source: `urls` list and/or the single `url`.
static func page_urls(source: Dictionary) -> Array:
	var out: Array = []
	for u in source.get("urls", []):
		var s := str(u).strip_edges()
		if not s.is_empty() and not out.has(s):
			out.append(s)
	var single := str(source.get("url", "")).strip_edges()
	if not single.is_empty() and not out.has(single) and out.is_empty():
		out.append(single)
	return out

## Minimal robots.txt evaluation: rules of the group naming `agent` (else the "*" group);
## the longest matching Allow / Disallow pattern wins ("*" wildcard and "$" end anchor supported).
static func robots_allows(robots: String, path: String, agent: String) -> bool:
	if robots.strip_edges().is_empty():
		return true
	var groups: Array = []            # [{agents: [], rules: [[allow, pattern]]}]
	var cur := {}
	var in_agents := false
	for raw in robots.split("\n"):
		var line := raw
		var hash := line.find("#")
		if hash >= 0:
			line = line.substr(0, hash)
		line = line.strip_edges()
		var colon := line.find(":")
		if colon <= 0:
			continue
		var key := line.substr(0, colon).strip_edges().to_lower()
		var val := line.substr(colon + 1).strip_edges()
		if key == "user-agent":
			if not in_agents:
				cur = {"agents": [], "rules": []}
				groups.append(cur)
				in_agents = true
			cur["agents"].append(val.to_lower())
		elif key == "allow" or key == "disallow":
			in_agents = false
			if not cur.is_empty() and not val.is_empty():
				cur["rules"].append([key == "allow", val])
		else:
			in_agents = false
	var chosen: Array = []
	var specific := false
	var a := agent.to_lower()
	for g: Dictionary in groups:
		for ag: String in g["agents"]:
			if ag != "*" and not ag.is_empty() and a.find(ag) >= 0:
				if not specific:
					chosen = []
				specific = true
				chosen.append_array(g["rules"])
			elif ag == "*" and not specific:
				chosen.append_array(g["rules"])
	var best_len := -1
	var allowed := true
	for r: Array in chosen:
		var pattern := str(r[1])
		var anchored := pattern.ends_with("$")
		if anchored:
			pattern = pattern.trim_suffix("$")
		var hit := false
		if pattern.find("*") >= 0:
			hit = path.match(pattern if anchored else pattern + "*")
		else:
			hit = path == pattern if anchored else path.begins_with(pattern)
		if hit and (pattern.length() > best_len or (pattern.length() == best_len and bool(r[0]))):
			best_len = pattern.length()
			allowed = bool(r[0])
	return allowed

# ================================================================ manual

## A bookmark source is exactly one card. Optional `downloads` make it directly installable.
static func manual_packages(source: Dictionary) -> Array:
	var pkg := MarketPkg.make(str(source.get("id", "")), "bookmark")
	pkg["title"] = str(source.get("name", ""))
	pkg["description"] = str(source.get("description", ""))
	pkg["page_url"] = str(source.get("url", ""))
	pkg["thumbnail_url"] = str(source.get("thumbnail_url", ""))
	if not str(pkg["thumbnail_url"]).is_empty():
		pkg["preview_urls"] = [pkg["thumbnail_url"]]
	for t in source.get("tags", []):
		pkg["tags"].append(str(t))
	var total := 0
	for raw in source.get("downloads", []):
		if not (raw is Dictionary) or str(raw.get("url", "")).is_empty():
			continue
		var size := int(MarketPath.to_number(raw.get("size", 0)))
		total += size
		pkg["download_urls"].append(MarketPkg.download(str(raw["url"]), str(raw.get("filename", "")), size, str(raw.get("sha256", "")), "", false,
			str(raw.get("label", raw.get("name", ""))), str(raw.get("description", "")), str(raw.get("type", ""))))
	pkg["size"] = total
	pkg["alternatives"] = bool(source.get("alternatives", false))
	if (pkg["download_urls"] as Array).is_empty():
		pkg["requires_login"] = bool(source.get("requires_login", true))
	else:
		pkg["price"] = {"amount": 0.0, "currency": ""}
	return [_finish(source, pkg)]

# ================================================================ shared

## Apply source-level defaults (author, license, content types) to a parsed package.
static func _finish(source: Dictionary, pkg: Dictionary) -> Dictionary:
	pkg["source_name"] = str(source.get("name", ""))
	if str(pkg["author"]).is_empty():
		pkg["author"] = str(source.get("author", ""))
	var lic: Dictionary = pkg["license"]
	var src_lic: Variant = source.get("license", {})
	if str(lic.get("name", "")).is_empty() and str(lic.get("spdx", "")).is_empty() and src_lic is Dictionary and not (src_lic as Dictionary).is_empty():
		lic = MarketPkg.license(str(src_lic.get("name", "")), str(src_lic.get("url", "")), str(src_lic.get("spdx", "")), str(src_lic.get("attribution_text", src_lic.get("attribution", ""))))
		pkg["license"] = lic
	if pkg.has("_attribution"):
		lic["attribution_text"] = str(pkg["_attribution"])
		pkg.erase("_attribution")
	var att := str(lic.get("attribution_text", ""))
	if att.find("{") >= 0:
		lic["attribution_text"] = MarketPath.render(att, pkg)
	if (pkg["content_types"] as Array).is_empty():
		for ct in source.get("content_types", []):
			if str(ct) in MarketPkg.CONTENT_TYPES:
				pkg["content_types"].append(str(ct))
	if (pkg["content_types"] as Array).is_empty():
		pkg["content_types"] = MarketPkg.guess_content_types(pkg)
	if bool(source.get("requires_login", false)):
		pkg["requires_login"] = true
	if bool(source.get("download_via_browser", false)):
		pkg["download_via_browser"] = true
		# source-specific browser hand-off: page template, explanation, owner contact
		for k: String in ["browser_page_url", "browser_hint", "browser_note", "contact_email"]:
			if not str(source.get(k, "")).is_empty() and not pkg.has(k):
				pkg[k] = str(source[k])
	if bool(source.get("no_probe", false)):
		pkg["no_probe"] = true
	if bool(source.get("license_confirm", false)):
		pkg["license_confirm"] = true
		pkg["license_notice"] = str(source.get("license_notice", ""))
	if pkg["price"] == null and bool(source.get("free", false)):
		pkg["price"] = {"amount": 0.0, "currency": ""}
	return pkg


## Absolute URL for `ref` relative to `base` ("" stays ""). Local file paths are joined as paths.
static func _abs(base: String, ref: String) -> String:
	var r := ref.strip_edges()
	if r.is_empty() or r.begins_with("http://") or r.begins_with("https://"):
		return r
	if base.begins_with("http://") or base.begins_with("https://"):
		return MarketDlProto.resolve_redirect(base, r)
	if r.begins_with("/") or r.begins_with("file://"):
		return r
	return base.trim_prefix("file://").get_base_dir().path_join(r)
