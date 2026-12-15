class_name MarketPiwigo
extends RefCounted
## Piwigo gallery sources (type "piwigo", e.g. the Forgotten Adventures Live Gallery): request
## URLs of the public guest web API (ws.php) and parsers that turn its JSON into albums and
## normalized packages (one package per image). Pure functions without IO – fixture-tested.
##
## Descriptor: {id, type: "piwigo", url: "https://<gallery>/", name, homepage, author, free,
##   license {…}, root_albums: [ids] (empty = the gallery's own roots), per_page,
##   album_rules: [{root | path_prefix: "775,1298,1299", category, ppc, tile_cells}],
##   license_confirm (bool), license_notice (English, translated at display)}
## Only guest methods are used: categories.getList / getImages, images.search, tags.getList /
## getImages. Never login, favourites, comments, batch downloads or filteredSearch.

const PER_PAGE := 100
const MAX_PER_PAGE := 500
const ALBUM_TTL := 604800          # album levels: 7 days
const IMAGES_TTL := 86400          # album image pages: 24 h
const SEARCH_TTL := 3600           # search / tag results: 1 h
const OBJECT_PPC := 200            # FA mapmaking objects: 200 px per cell ("_3x3" = 600 px)
const TOKEN_PPC := 400             # FA tokens: 400 px per cell
## Size words of token file names -> footprint in cells.
const SIZE_WORDS := {"tiny": 1, "small": 1, "medium": 1, "large": 2, "huge": 3, "gargantuan": 4}


static func api_base(source: Dictionary) -> String:
	var u := str(source.get("url", "")).strip_edges()
	if u.contains("/ws.php"):
		u = u.get_slice("/ws.php", 0)
	return u.trim_suffix("/") + "/ws.php?format=json"


## URL of one API call. op: "albums" {cat_id}, "album" {cat_id} (the album itself, full path
## name), "images" {cat_id, page (1-based), per_page,
## recursive, order}, "search" {query, page, per_page}, "tag" {tag_id, page, per_page}, "tags".
static func request(source: Dictionary, op: String, args: Dictionary = {}) -> String:
	var base := api_base(source)
	var per_page := clampi(int(args.get("per_page", source.get("per_page", PER_PAGE))), 1, MAX_PER_PAGE)
	var page := maxi(1, int(args.get("page", 1))) - 1          # the API counts pages from 0
	match op:
		"albums":
			return base + "&method=pwg.categories.getList&cat_id=%d&recursive=false" % int(args.get("cat_id", 0))
		"album":
			# one album with its full path name ("FA_Mapmaking_Assets / Lightsources / Campfires")
			return base + "&method=pwg.categories.getList&cat_id=%d&recursive=false&fullname=true" % int(args.get("cat_id", 0))
		"images":
			var url := base + "&method=pwg.categories.getImages&cat_id=%d&per_page=%d&page=%d" % [int(args.get("cat_id", 0)), per_page, page]
			url += "&order=" + str(args.get("order", "file")).uri_encode()
			if bool(args.get("recursive", false)):
				url += "&recursive=true"
			return url
		"search":
			return base + "&method=pwg.images.search&query=%s&per_page=%d&page=%d&order=file" % [str(args.get("query", "")).strip_edges().uri_encode(), per_page, page]
		"tag":
			return base + "&method=pwg.tags.getImages&tag_id=%d&per_page=%d&page=%d" % [int(args.get("tag_id", 0)), per_page, page]
		"tags":
			return base + "&method=pwg.tags.getList&sort_by_counter=true"
	return ""


## {data: Dictionary (the `result` object), error: String}. API failures ({"stat":"fail"}) and
## broken documents become a readable error.
static func parse_result(text: String) -> Dictionary:
	var json := JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		return {"data": {}, "error": I18n.t("Gallery error: %s") % I18n.t("the answer is not valid JSON")}
	var d: Dictionary = json.data
	if str(d.get("stat", "")) != "ok":
		var msg := str(d.get("message", d.get("err", "?")))
		return {"data": {}, "error": I18n.t("Gallery error: %s") % msg}
	var res: Variant = d.get("result")
	return {"data": res if res is Dictionary else {}, "error": ""}


## Display form of a Piwigo album / file name: "_Old_Campfires_and_Firepits" -> "Old Campfires and Firepits".
static func display_name(name: String) -> String:
	var s := MarketPkg.decode_entities(name).replace("_", " ").strip_edges()
	while s.contains("  "):
		s = s.replace("  ", " ")
	return s


## Albums of a getList answer: [{id, name, raw_name, path_ids: PackedStringArray, count, own,
## children, thumb, url, stamp, parent}] (the requested album itself is left out).
static func parse_albums(data: Dictionary, parent_id: int = 0) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Variant in data.get("categories", []):
		if not (c is Dictionary):
			continue
		var cd: Dictionary = c
		var id := int(MarketPath.to_number(cd.get("id", 0)))
		if id <= 0 or id == parent_id:
			continue
		var raw := str(cd.get("name_raw", cd.get("name", "")))
		out.append({
			"id": id, "name": display_name(raw), "raw_name": raw,
			"path_ids": PackedStringArray(str(cd.get("uppercats", str(id))).split(",", false)),
			"count": int(MarketPath.to_number(cd.get("total_nb_images", 0))),
			"own": int(MarketPath.to_number(cd.get("nb_images", 0))),
			"children": int(MarketPath.to_number(cd.get("nb_categories", 0))),
			"thumb": str(cd.get("tn_url", "")) if cd.get("tn_url") != null else "",
			"url": str(cd.get("url", "")), "stamp": str(cd.get("max_date_last", "")) if cd.get("max_date_last") != null else "",
			"parent": int(MarketPath.to_number(cd.get("id_uppercat", 0))) if cd.get("id_uppercat") != null else 0,
		})
	return out


## The album `cat_id` of an "album" answer (getList with fullname=true): {id, name (display name of
## the album itself), path_ids, path_names (display names from the root down), url, count, own,
## children}; {} when the answer does not contain it.
static func parse_album_info(data: Dictionary, cat_id: int) -> Dictionary:
	for c: Variant in data.get("categories", []):
		if not (c is Dictionary) or int(MarketPath.to_number((c as Dictionary).get("id", 0))) != cat_id:
			continue
		var cd: Dictionary = c
		var path_ids := PackedStringArray(str(cd.get("uppercats", str(cat_id))).split(",", false))
		var full := MarketPkg.decode_entities(str(cd.get("name", "")))
		var parts := full.split(" / ", false)
		var names: Array = []
		if parts.size() == path_ids.size():
			for part in parts:
				names.append(display_name(part))
		else:
			# a name that itself contains " / ": only the album's own name is reliable
			names.append(display_name(str(cd.get("name_raw", parts[parts.size() - 1] if not parts.is_empty() else ""))))
		var own := str(names[names.size() - 1]) if not names.is_empty() else ""
		if own.is_empty():
			return {}
		return {"id": cat_id, "name": own, "path_ids": path_ids, "path_names": names,
			"url": str(cd.get("url", "")),
			"count": int(MarketPath.to_number(cd.get("total_nb_images", 0))),
			"own": int(MarketPath.to_number(cd.get("nb_images", 0))),
			"children": int(MarketPath.to_number(cd.get("nb_categories", 0)))}
	return {}


## Re-files an image package under a resolved album (newest images / search results only know the
## album id): album name, album tags and the album rules' classification, like album browsing.
static func apply_album(source: Dictionary, pkg: Dictionary, album: Dictionary) -> void:
	var path_ids: PackedStringArray = album.get("path_ids", PackedStringArray()) if album.get("path_ids") is PackedStringArray else PackedStringArray()
	var tags: Array = []
	for n: Variant in album.get("path_names", []):
		var t := display_name(str(n))
		if not t.is_empty() and not tags.has(t) and not t.begins_with("FA "):
			tags.append(t)
	pkg["album_id"] = int(album.get("id", pkg.get("album_id", 0)))
	pkg["album_name"] = str(album.get("name", ""))
	pkg["tags"] = tags
	for d: Variant in pkg.get("download_urls", []):
		if not (d is Dictionary):
			continue
		var dd: Dictionary = d
		var w := int(pkg.get("width", 0))
		var h := int(pkg.get("height", 0))
		var cls := classify(source, str(dd.get("filename", "")), w, h, path_ids)
		dd["import"] = {"category": cls["category"], "meta": (cls["meta"] as Dictionary).duplicate(true), "tags": tags.duplicate()}
		pkg["content_types"] = [str(cls["content_type"])]


## Tags of a tags.getList answer: [{id, name, count}] (FA: the tags are pack names).
static func parse_tags(data: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for t: Variant in data.get("tags", []):
		if t is Dictionary:
			out.append({"id": int(MarketPath.to_number(t.get("id", 0))), "name": MarketPkg.decode_entities(str(t.get("name_raw", t.get("name", "")))),
				"count": int(MarketPath.to_number(t.get("counter", 0)))})
	return out


## Images of a getImages / search / tag answer -> {packages, has_more, total, page, error}.
## ctx: {album: {id, name, path_ids, path_names}} when the album is known (album browsing).
static func parse_images(source: Dictionary, text: String, ctx: Dictionary = {}) -> Dictionary:
	var r := parse_result(text)
	var none: Array[Dictionary] = []
	var out := {"packages": none, "has_more": false, "total": 0, "page": 0, "error": str(r["error"])}
	if not str(r["error"]).is_empty():
		return out
	var data: Dictionary = r["data"]
	var paging: Dictionary = data.get("paging", {}) if data.get("paging") is Dictionary else {}
	var page := int(MarketPath.to_number(paging.get("page", 0)))
	var per_page := int(MarketPath.to_number(paging.get("per_page", PER_PAGE)))
	var total := int(MarketPath.to_number(paging.get("total_count", 0)))
	var imgs: Variant = data.get("images", [])
	if imgs is Dictionary:
		imgs = (imgs as Dictionary).get("images", [])        # older Piwigo versions wrap the list
	var pk: Array[Dictionary] = []
	for img: Variant in imgs if imgs is Array else []:
		if img is Dictionary:
			var p := image_package(source, img, ctx)
			if not p.is_empty():
				pk.append(p)
	out["packages"] = pk
	out["total"] = total
	out["page"] = page + 1
	out["has_more"] = (page + 1) * per_page < total and not pk.is_empty()
	return out


## First derivative URL of `keys` that is a pre-generated file (no "/i?/" on-demand rendering,
## which costs the server work), else `fallback`.
static func static_derivative(derivs: Dictionary, keys: Array, fallback: String = "") -> String:
	for k: String in keys:
		var d: Variant = derivs.get(k)
		if d is Dictionary:
			var u := str((d as Dictionary).get("url", ""))
			if not u.is_empty() and not u.contains("/i?/") and not u.contains("/i.php?"):
				return u
	return fallback


## The 8 hex digits at the end of an upload's file name are the start of its MD5 ("…-31d6b701.png").
static func md5_prefix(element_url: String) -> String:
	var base := element_url.get_file().get_basename()
	var tail := base.get_slice("-", base.get_slice_count("-") - 1) if base.contains("-") else ""
	return tail.to_lower() if tail.length() == 8 and tail.is_valid_hex_number() else ""


## One normalized package for one gallery image. The file carries the stable key "pwg:<id>", the
## import hints (category, px per cell, footprint, album tags) and the image's own package id as
## `alias_package` (it is installed through an album package, see album_package).
static func image_package(source: Dictionary, img: Dictionary, ctx: Dictionary = {}) -> Dictionary:
	var id := int(MarketPath.to_number(img.get("id", 0)))
	var file := str(img.get("file", ""))
	if id <= 0 or file.is_empty():
		return {}
	var sid := str(source.get("id", ""))
	var pkg := MarketPkg.make(sid, str(id))
	var name := display_name(str(img.get("name", ""))) if img.get("name") != null else ""
	if name.is_empty():
		name = display_name(file.get_basename())
	pkg["title"] = name
	pkg["page_url"] = str(img.get("page_url", ""))
	var derivs: Dictionary = img.get("derivatives", {}) if img.get("derivatives") is Dictionary else {}
	var element := str(img.get("element_url", ""))
	pkg["thumbnail_url"] = static_derivative(derivs, ["square", "thumb", "2small"], element)
	var preview := static_derivative(derivs, ["xsmall", "2small", "medium"], element)
	pkg["preview_urls"] = [preview] if not preview.is_empty() else []
	pkg["updated"] = str(img.get("date_available", "")) if img.get("date_available") != null else ""
	pkg["price"] = {"amount": 0.0, "currency": ""}
	var w := int(MarketPath.to_number(img.get("width", 0)))
	var h := int(MarketPath.to_number(img.get("height", 0)))
	# album: the browsed one, else the image's first album (getImages lists it)
	var album: Dictionary = ctx.get("album", {}) if ctx.get("album") is Dictionary else {}
	var album_id := int(album.get("id", 0))
	if album_id <= 0:
		var cats: Variant = img.get("categories")
		if cats is Array and not (cats as Array).is_empty() and cats[0] is Dictionary:
			album_id = int(MarketPath.to_number((cats[0] as Dictionary).get("id", 0)))
	var path_ids: PackedStringArray = album.get("path_ids", PackedStringArray()) if album.get("path_ids") is PackedStringArray else PackedStringArray()
	var path_names: Array = album.get("path_names", []) if album.get("path_names") is Array else []
	var cls := classify(source, file, w, h, path_ids)
	var tags: Array = []
	for n: Variant in path_names:
		var t := display_name(str(n))
		if not t.is_empty() and not tags.has(t) and not t.begins_with("FA "):
			tags.append(t)
	pkg["tags"] = tags
	pkg["content_types"] = [str(cls["content_type"])]
	var ext := file.get_extension().to_lower()
	var mime := "image/jpeg" if ext in ["jpg", "jpeg"] else ("image/png" if ext == "png" else "")
	var desc := ("%d × %d px" % [w, h]) if w > 0 and h > 0 else ""
	var fp: Variant = (cls["meta"] as Dictionary).get("footprint")
	if fp is Array and desc != "":
		desc += " · " + I18n.t("%d × %d cells") % [int(fp[0]), int(fp[1])]
	var url := str(img.get("download_url", ""))
	if url.is_empty():
		url = element
	var d := MarketPkg.download(url, file, 0, "", mime, false, name, desc, "image")
	d["key"] = "pwg:%d" % id
	d["alias_package"] = str(pkg["id"])
	d["import"] = {"category": cls["category"], "meta": (cls["meta"] as Dictionary).duplicate(true), "tags": tags.duplicate()}
	if not element.is_empty() and element != url:
		d["alt_url"] = element
	var md5 := md5_prefix(element)
	if not md5.is_empty():
		d["md5_prefix"] = md5
	pkg["download_urls"] = [d]
	pkg["width"] = w
	pkg["height"] = h
	pkg["album_id"] = album_id
	pkg["album_name"] = str(album.get("name", ""))
	pkg["gallery"] = true
	var fin := MarketAdapters._finish(source, pkg)
	# provenance per image (the album package that downloads it is only a container)
	d["provenance"] = MarketPkg.provenance(fin, url)
	return fin


## Category, px per cell and footprint of a gallery image. Album rules of the source decide when
## the album is known (tokens album, texture albums); otherwise – and for the generic root rule –
## the file name / size heuristic (verified on 1,700 FA images, see wave6-research-fagallery §7).
## -> {category, content_type, meta: {ppc, footprint?, tile_cells?}}
static func classify(source: Dictionary, file: String, w: int, h: int, path_ids: PackedStringArray = PackedStringArray()) -> Dictionary:
	if not path_ids.is_empty():
		var joined := ",".join(path_ids)
		for rule: Variant in source.get("album_rules", []):
			if not (rule is Dictionary):
				continue
			var rd: Dictionary = rule
			var hit := false
			if rd.has("path_prefix"):
				var pre := str(rd["path_prefix"])
				hit = joined == pre or joined.begins_with(pre + ",")
			elif rd.has("root"):
				hit = str(path_ids[0]) == str(int(MarketPath.to_number(rd["root"])))
			if not hit:
				continue
			var cat := str(rd.get("category", "object"))
			if cat == "object" and rd.has("root") and not rd.has("path_prefix"):
				break                     # generic root rule: the heuristic is more precise
			var meta := {"ppc": int(MarketPath.to_number(rd.get("ppc", OBJECT_PPC)))}
			if rd.has("tile_cells"):
				meta["tile_cells"] = MarketPath.to_number(rd["tile_cells"])
			if cat == "token":
				var cells := token_cells(file)
				meta["footprint"] = [cells, cells]
			elif cat == "object":
				var fp := footprint(file)
				if not fp.is_empty():
					meta["footprint"] = fp
			return {"category": cat, "content_type": _content_type(cat), "meta": meta}
	return guess(file, w, h)


## Heuristic of the research report (FA naming conventions).
static func guess(file: String, w: int, h: int) -> Dictionary:
	var ext := file.get_extension().to_lower()
	var fp := footprint(file)
	if not fp.is_empty() and w == int(fp[0]) * OBJECT_PPC and h == int(fp[1]) * OBJECT_PPC:
		return {"category": "object", "content_type": "object", "meta": {"ppc": OBJECT_PPC, "footprint": fp}}
	if ext in ["jpg", "jpeg"] and w == h and w >= 512:
		return {"category": "terrain", "content_type": "tileset", "meta": {"ppc": OBJECT_PPC, "tile_cells": float(w) / float(OBJECT_PPC)}}
	var base := file.get_basename()
	var words := base.to_lower().split("_", false)
	var has_size := false
	for wd in words:
		if SIZE_WORDS.has(wd):
			has_size = true
	var ends_num := words.size() > 0 and words[words.size() - 1].length() == 2 and words[words.size() - 1].is_valid_int()
	if w > 0 and h > 0 and _near_multiple(w, TOKEN_PPC) and _near_multiple(h, TOKEN_PPC) and (has_size or ends_num):
		var cells := token_cells(file)
		return {"category": "token", "content_type": "token", "meta": {"ppc": TOKEN_PPC, "footprint": [cells, cells]}}
	var meta := {"ppc": OBJECT_PPC}
	if not fp.is_empty():
		meta["footprint"] = fp
	return {"category": "object", "content_type": "object", "meta": meta}


static func _near_multiple(v: int, m: int) -> bool:
	var r := v % m
	return r <= 2 or r >= m - 2


## "Barrel_Large_Wood_3x3.png" -> [3, 3] ([] if the name has no "_WxH" part).
static func footprint(file: String) -> Array:
	var re := RegEx.new()
	re.compile("_(\\d{1,2})x(\\d{1,2})(?=_|$)")
	var m := re.search(file.get_basename().to_lower())
	if m == null:
		return []
	var a := m.get_string(1).to_int()
	var b := m.get_string(2).to_int()
	return [a, b] if a > 0 and b > 0 else []


## Footprint of a token from its size word ("…_Large_…" -> 2); 1 when no word is found.
static func token_cells(file: String) -> int:
	for wd in file.get_basename().to_lower().split("_", false):
		if SIZE_WORDS.has(wd):
			return int(SIZE_WORDS[wd])
	return 1


static func _content_type(category: String) -> String:
	match category:
		"token":
			return "token"
		"terrain", "texture", "pattern", "path":
			return "tileset"
	return "object"


## Synthetic multi-file package for downloading several images of one album (or of a search /
## pack): one group in the Downloads tab, one library collection "<author> – <album>", each file
## installed on its own (and its image package through `alias_package`).
## key: "album:<id>" | "tag:<id>" | "search"; label: album / pack name shown in the title.
static func album_package(source: Dictionary, key: String, label: String, images: Array) -> Dictionary:
	var sid := str(source.get("id", ""))
	var pkg := MarketPkg.make(sid, key)
	var author := str(source.get("author", ""))
	var lbl := label.strip_edges()
	if lbl.is_empty():
		lbl = str(source.get("name", ""))
	pkg["title"] = ("%s – %s" % [author, lbl]) if not author.is_empty() and not lbl.begins_with(author) else lbl
	pkg["collection_title"] = pkg["title"]
	pkg["group_always"] = true
	pkg["price"] = {"amount": 0.0, "currency": ""}
	var page := ""
	for p: Variant in images:
		if not (p is Dictionary):
			continue
		for d: Variant in (p as Dictionary).get("download_urls", []):
			if d is Dictionary:
				(pkg["download_urls"] as Array).append((d as Dictionary).duplicate(true))
		if page.is_empty():
			page = str((p as Dictionary).get("page_url", ""))
	pkg["page_url"] = str(source.get("homepage", page))
	pkg["description"] = I18n.t("%d images from %s") % [(pkg["download_urls"] as Array).size(), str(source.get("name", ""))]
	return MarketAdapters._finish(source, pkg)
