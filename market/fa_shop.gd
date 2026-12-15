class_name MarketFaShop
extends RefCounted
## Forgotten Adventures mapmaking packs (source type "fa_shop"): the shop's public WooCommerce
## Store API lists the packs (JSON, no login); the global `downloadGroups` script of the
## website gives the versioned bundles (!Core parts, expansions, Dungeondraft packs) with
## version numbers and dates. Every pack file is hosted on Patreon: the app never requests it,
## it opens the link in the user's browser and imports the file from the Downloads folder (file
## names are only known afterwards: `name_unknown` + `match_tokens`). Free packs additionally get
## their individual files from the Live Gallery (MarketListing.detail, direct downloads).
## Pure functions without IO – fixture-tested (tests/fixtures/fa/packs_*).

## Words of download labels that say nothing about the file (dropped from the match tokens).
const GENERIC_WORDS := ["download", "patreon", "fa", "pack", "the", "free", "version", "and", "of"]
## Category slugs that are not useful as tags.
const SKIP_CATEGORIES := ["map-making", "assets"]
## Category slug -> English tag (translated where displayed).
const CATEGORY_TAGS := {"acu": "Assets update", "premium-addon": "Premium add-on"}
const MONTHS := ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]


# ================================================================ downloadGroups

## `const downloadGroups = {…}` of a website page -> {group_key: {tier: [{url, name, updated,
## version, base, date_iso}]}}; entries without a URL (unused slots) are dropped. {} if absent.
static func parse_download_groups(html: String) -> Dictionary:
	var re := RegEx.new()
	re.compile("downloadGroups\\s*=\\s*\\{")
	var m := re.search(html)
	if m == null:
		return {}
	var start := m.get_end() - 1
	var lit := _object_literal(html, start)
	if lit.is_empty():
		return {}
	var json := JSON.new()
	if json.parse(js_to_json(lit)) != OK or not (json.data is Dictionary):
		return {}
	var out := {}
	var data: Dictionary = json.data
	for g: Variant in data:
		if not (data[g] is Dictionary):
			continue
		var tiers := {}
		for t: Variant in data[g]:
			var list: Variant = (data[g] as Dictionary)[t]
			if not (list is Array):
				continue
			var entries: Array = []
			for e: Variant in list:
				if not (e is Dictionary):
					continue
				var url := str((e as Dictionary).get("url", "")).strip_edges()
				if url.is_empty():
					continue
				var name := str((e as Dictionary).get("name", "")).strip_edges()
				var updated := str((e as Dictionary).get("updated", "")).strip_edges()
				entries.append({"url": url, "name": name, "updated": updated, "version": version_of(name),
					"base": base_name(name), "date_iso": date_iso(updated), "group": str(g), "tier": str(t)})
			if not entries.is_empty():
				tiers[str(t)] = entries
		if not tiers.is_empty():
			out[str(g)] = tiers
	return out


## The `{…}` starting at `start`, balanced and aware of strings and comments ("" if unbalanced).
static func _object_literal(src: String, start: int) -> String:
	var depth := 0
	var i := start
	var n := src.length()
	while i < n:
		var c := src[i]
		if c == "\"" or c == "'" or c == "`":
			i = _skip_string(src, i)
			continue
		if c == "/" and i + 1 < n and src[i + 1] == "*":
			var e := src.find("*/", i + 2)
			i = n if e < 0 else e + 2
			continue
		if c == "/" and i + 1 < n and src[i + 1] == "/":
			var e2 := src.find("\n", i)
			i = n if e2 < 0 else e2
			continue
		if c == "{":
			depth += 1
		elif c == "}":
			depth -= 1
			if depth == 0:
				return src.substr(start, i - start + 1)
		i += 1
	return ""


static func _skip_string(src: String, i: int) -> int:
	var q := src[i]
	var j := i + 1
	while j < src.length():
		if src[j] == "\\":
			j += 2
			continue
		if src[j] == q:
			return j + 1
		j += 1
	return src.length()


## JavaScript object literal -> JSON text: comments removed, unquoted keys quoted, single-quoted
## strings converted, trailing commas dropped. String contents ("https://…") stay untouched.
static func js_to_json(lit: String) -> String:
	var out := ""
	var i := 0
	var n := lit.length()
	while i < n:
		var c := lit[i]
		if c == "\"" or c == "'":
			var end := _skip_string(lit, i)
			var body := lit.substr(i + 1, end - i - 2)
			if c == "'":
				body = body.replace("\\'", "'").replace("\"", "\\\"")
			out += "\"" + body + "\""
			i = end
			continue
		if c == "/" and i + 1 < n and lit[i + 1] == "*":
			var e := lit.find("*/", i + 2)
			i = n if e < 0 else e + 2
			continue
		if c == "/" and i + 1 < n and lit[i + 1] == "/":
			var e2 := lit.find("\n", i)
			i = n if e2 < 0 else e2
			continue
		if c == ",":
			# trailing comma before } or ]
			var j := i + 1
			while j < n and lit[j] in [" ", "\n", "\r", "\t"]:
				j += 1
			if j < n and (lit[j] == "}" or lit[j] == "]"):
				i += 1
				continue
		if _is_ident_start(c):
			var j2 := i
			while j2 < n and (_is_ident_start(lit[j2]) or lit[j2].is_valid_int()):
				j2 += 1
			var word := lit.substr(i, j2 - i)
			var k := j2
			while k < n and lit[k] in [" ", "\t"]:
				k += 1
			if k < n and lit[k] == ":":
				out += "\"" + word + "\""
			else:
				out += word
			i = j2
			continue
		out += c
		i += 1
	return out


static func _is_ident_start(c: String) -> bool:
	var u := c.unicode_at(0)
	return (u >= 65 and u <= 90) or (u >= 97 and u <= 122) or c == "_" or c == "$"


## "!Core Assets Part1 v1.14" -> "1.14", "Dungeondraft Pack – FA_Objects_A_v3.52" -> "3.52", "" if none.
static func version_of(name: String) -> String:
	var re := RegEx.new()
	re.compile("(?:^|[\\s_\\-])v(\\d+(?:\\.\\d+)*)\\s*$")
	var m := re.search(name)
	return m.get_string(1) if m != null else ""


## Name without its version: "!Core Assets Part1 v1.14" -> "!Core Assets Part1".
static func base_name(name: String) -> String:
	var re := RegEx.new()
	re.compile("[\\s_\\-]*v\\d+(?:\\.\\d+)*\\s*$")
	return re.sub(name, "").strip_edges()


## "December 03 2026" -> "2026-12-03" ("" if not understood).
static func date_iso(text: String) -> String:
	var parts := text.strip_edges().split(" ", false)
	if parts.size() != 3:
		return ""
	var m := MONTHS.find(parts[0].to_lower())
	if m < 0 or not parts[1].is_valid_int() or not parts[2].is_valid_int():
		return ""
	return "%04d-%02d-%02d" % [parts[2].to_int(), m + 1, parts[1].to_int()]


## Entries whose name contains every word of `tokens_text` (the website's own rule for its
## "data-patreon-name" buttons), in page order.
static func match_groups(groups: Dictionary, tokens_text: String) -> Array:
	var toks := tokens_text.to_lower().split(" ", false)
	var out: Array = []
	if toks.is_empty():
		return out
	for g: String in groups:
		for t: String in groups[g]:
			for e: Dictionary in groups[g][t]:
				var low := str(e["name"]).to_lower()
				var all := true
				for tok in toks:
					if not low.contains(tok):
						all = false
						break
				if all:
					out.append(e)
	return out


# ================================================================ shop products

## Download buttons of a product description: [{url, label, patreon_name}] – Patreon file links,
## Patreon post links (`post: true`) and "data-patreon-name" buttons whose files come from
## downloadGroups.
static func buttons(html: String) -> Array:
	var out: Array = []
	for a: Dictionary in MarketAdapters.anchors(html):
		var attrs: Dictionary = a["attrs"]
		var href := MarketPkg.decode_entities(str(attrs.get("href", ""))).strip_edges()
		var label := MarketPkg.decode_entities(str(a["text"])).strip_edges()
		var pname := MarketPkg.decode_entities(str(attrs.get("data-patreon-name", ""))).strip_edges()
		if not pname.is_empty():
			out.append({"url": "", "label": label, "patreon_name": pname})
			continue
		var host := MarketDlProto.host_of(href)
		if not (host == "www.patreon.com" or host == "patreon.com"):
			continue
		var path := MarketDlProto.parse_url(href).get("path", "") as String
		if path.begins_with("/file"):
			out.append({"url": href, "label": label, "patreon_name": ""})
		elif path.begins_with("/posts/"):
			out.append({"url": href, "label": label, "patreon_name": "", "post": true})
	return out


## Readable file label from a button text ("Download Part 2" -> "<title> – Part 2").
static func file_label(button: String, title: String) -> String:
	var t := button.strip_edges()
	var low := t.to_lower()
	if low == "download" or low == "patreon download":
		return title
	for pre in ["patreon download part", "download part"]:
		if low.begins_with(pre):
			return "%s – Part %s" % [title, t.substr(pre.length()).strip_edges()]
	if low == "download free version":
		return I18n.t("%s – free version") % title
	if low.begins_with("patreon download "):
		return "%s (%s)" % [title, t.substr("patreon download ".length()).strip_edges()]
	for suf in [" – free download", " - free download", " free download"]:
		if low.ends_with(suf):
			return t.substr(0, t.length() - suf.length()).strip_edges()
	return t


## Words for recognising the browser download of a file whose name is unknown in advance.
static func match_tokens(label: String, version: String) -> Array:
	var out: Array = []
	var s := base_name(label).to_lower()
	for ch in ["_", "-", "–", "—", "(", ")", "!", ",", ":", "&"]:
		s = s.replace(ch, " ")
	var words := s.split(" ", false)
	for i in words.size():
		var w := words[i]
		if w in GENERIC_WORDS or out.has(w):
			continue
		out.append(w)
		# "Part 2" is also written "Part2" in file names
		if (w == "part" or w == "vol") and i + 1 < words.size() and words[i + 1].is_valid_int():
			out.append(w + words[i + 1])
	if not version.is_empty():
		out.append(version)
	return out


## Normalized title for matching shop packs with Live-Gallery tags ("Dungeon Decor &#8211; Pack 049" -> "dungeondecorpack49").
static func norm_title(t: String) -> String:
	var s := MarketPkg.decode_entities(t).to_lower().replace("&", "and")
	var out := ""
	var num := ""
	for ch in s:
		var u := ch.unicode_at(0)
		var digit := u >= 48 and u <= 57
		if digit:
			num += ch
			continue
		if not num.is_empty():
			out += str(num.to_int())
			num = ""
		if u >= 97 and u <= 122:
			out += ch
	if not num.is_empty():
		out += str(num.to_int())
	return out


## Placeholder file name (the real one is only known after the browser download).
static func placeholder_filename(label: String, ext: String) -> String:
	var b := base_name(label).replace("/", "-").replace(":", " ").strip_edges()
	return MarketDlProto.sanitize_filename(b + "." + ext)


## Store API products (+ downloadGroups) -> {packages, has_more, next, error}.
## ctx: {page, per_page, query}
static func parse(source: Dictionary, text: String, groups: Dictionary, ctx: Dictionary = {}) -> Dictionary:
	var none: Array[Dictionary] = []
	var res := {"packages": none, "has_more": false, "next": "", "error": ""}
	var json := JSON.new()
	if json.parse(text) != OK:
		res["error"] = I18n.t("The response is not valid JSON (line %d).") % json.get_error_line()
		return res
	if not (json.data is Array):
		var msg := MarketPath.to_text(MarketPath.get_value(json.data, "message|code")) if json.data is Dictionary else ""
		res["error"] = I18n.t("API error: %s") % (msg if not msg.is_empty() else "?")
		return res
	var products: Array = json.data
	var pk: Array[Dictionary] = []
	if int(ctx.get("page", 1)) <= 1 and str(ctx.get("query", "")).strip_edges().is_empty():
		for p: Dictionary in library_packages(source, groups):
			pk.append(p)
	for p: Variant in products:
		if p is Dictionary:
			var pkg := product_package(source, p, groups)
			if not pkg.is_empty():
				pk.append(pkg)
	res["packages"] = pk
	var per_page := int(ctx.get("per_page", (source.get("paging", {}) as Dictionary).get("per_page", 24)))
	res["has_more"] = products.size() >= per_page and per_page > 0
	return res


## One package per shop product.
static func product_package(source: Dictionary, p: Dictionary, groups: Dictionary) -> Dictionary:
	var slug := str(p.get("slug", ""))
	if slug.is_empty():
		slug = str(p.get("id", ""))
	var title := MarketPkg.decode_entities(str(p.get("name", ""))).strip_edges()
	while title.contains("  "):
		title = title.replace("  ", " ")
	if slug.is_empty() or title.is_empty():
		return {}
	var sid := str(source.get("id", ""))
	var pkg := MarketPkg.make(sid, slug)
	pkg["title"] = title
	pkg["page_url"] = str(p.get("permalink", ""))
	# tier: "FREE", "Subscriber Only" or a price
	var tier := MarketPkg.strip_html(str(p.get("price_html", ""))).strip_edges()
	var subscriber := tier.to_lower().contains("subscriber")
	if tier.to_upper() == "FREE":
		pkg["price"] = {"amount": 0.0, "currency": "USD"}
	elif not subscriber:
		var prices: Dictionary = p.get("prices", {}) if p.get("prices") is Dictionary else {}
		var amount := MarketPath.to_number(prices.get("price", 0))
		var minor := MarketPath.to_number(prices.get("currency_minor_unit", 2))
		pkg["price"] = {"amount": amount / pow(10.0, minor), "currency": str(prices.get("currency_code", "USD"))}
	pkg["patron_only"] = subscriber
	# pictures
	var imgs: Array = p.get("images", []) if p.get("images") is Array else []
	if not imgs.is_empty() and imgs[0] is Dictionary:
		pkg["thumbnail_url"] = str((imgs[0] as Dictionary).get("thumbnail", "")) if not str((imgs[0] as Dictionary).get("thumbnail", "")).is_empty() else str((imgs[0] as Dictionary).get("src", ""))
	var previews: Array = []
	for im: Variant in imgs:
		if im is Dictionary and not str((im as Dictionary).get("src", "")).is_empty() and not previews.has(str(im["src"])):
			previews.append(str(im["src"]))
	var long_desc := str(p.get("description", ""))
	for a: Dictionary in MarketAdapters.tag_attrs(long_desc, "img", 20):
		var src := str(a.get("src", ""))
		if src.begins_with("https://") and not previews.has(src):
			previews.append(src)
	pkg["preview_urls"] = previews
	# categories -> tags / content types
	var cats: Array = p.get("categories", []) if p.get("categories") is Array else []
	var slugs: Array = []
	for c: Variant in cats:
		if not (c is Dictionary):
			continue
		var cs := str((c as Dictionary).get("slug", ""))
		slugs.append(cs)
		if cs in SKIP_CATEGORIES:
			continue
		var tag := str(CATEGORY_TAGS.get(cs, MarketPkg.decode_entities(str((c as Dictionary).get("name", "")))))
		if not tag.is_empty() and not (pkg["tags"] as Array).has(tag):
			(pkg["tags"] as Array).append(tag)
	if subscriber:
		(pkg["tags"] as Array).append("Patreon only")
	if slug.contains("dungeondraft"):
		(pkg["tags"] as Array).append("Dungeondraft")
	var ct: Array = ["object"]
	if slugs.has("textures") or slugs.has("tile-sets"):
		ct.append("tileset")
	if slugs.has("tokens"):
		ct.append("token")
	# files: Patreon buttons, "data-patreon-name" buttons resolved through downloadGroups, and the
	# downloadGroups group named like the product ("dungeondraft-integration")
	var short := str(p.get("short_description", ""))
	var btns := buttons(short + "\n" + long_desc)
	var files: Array = []
	var seen := {}
	var posts: Array = []
	var dd := slug.contains("dungeondraft")
	for b: Dictionary in btns:
		if bool(b.get("post", false)):
			posts.append({"url": str(b["url"]), "label": str(b["label"])})
			continue
		if not str(b["patreon_name"]).is_empty():
			for e: Dictionary in match_groups(groups, str(b["patreon_name"])):
				_add_group_file(pkg, files, seen, e, slug, dd)
			continue
		var url := str(b["url"])
		if seen.has(url):
			continue
		seen[url] = true
		var lbl := file_label(str(b["label"]), title)
		var low := str(b["label"]).to_lower()
		var patron := subscriber and not low.contains("free")
		if not subscriber and low.contains("patreon") and not low.contains("free") and tier.to_upper() != "FREE":
			patron = true                       # paid product: the Patreon file is the patron reward
		var is_csp := low.contains("csp") or low.contains("brush")
		var ext := "dungeondraft_pack" if dd and not low.contains("starter") else "zip"
		var d := _file(url, lbl, slug, "", "", patron, ext, "other" if is_csp else ("pack" if ext == "dungeondraft_pack" else "archive"))
		if low.contains("webp") and not low.contains("png"):
			d["optional"] = true                # same content as the PNG file
		files.append(d)
	var gkey := slug.replace("-", "_")
	if groups.has(gkey):
		for t: String in groups[gkey]:
			for e: Dictionary in groups[gkey][t]:
				_add_group_file(pkg, files, seen, e, slug, true)
	pkg["download_urls"] = files
	if not posts.is_empty():
		pkg["links"] = posts
	# versions / dates
	var versions := PackedStringArray()
	var newest := ""
	for d: Dictionary in files:
		var v := str(d.get("version", ""))
		if not v.is_empty():
			var words := str(d.get("base", "")).split(" ", false)
			var last := words[words.size() - 1] if not words.is_empty() else ""
			versions.append(("%s %s" % [last.get_slice("_", last.get_slice_count("_") - 1), v]).strip_edges())
		if str(d.get("date_iso", "")) > newest:
			newest = str(d["date_iso"])
	if versions.size() == 1:
		for d: Dictionary in files:
			if not str(d.get("version", "")).is_empty():
				pkg["version"] = str(d["version"])
	elif versions.size() > 1:
		pkg["version"] = " · ".join(versions)
	pkg["updated"] = newest
	var blabels := ""
	for b: Dictionary in btns:
		blabels += " " + str(b["label"]).to_lower()
	# "Patreon Download PNG" / "… Webp": the same content in two formats
	pkg["alternatives"] = blabels.contains("png") and blabels.contains("webp")
	if files.size() > 1 or dd or slugs.has("bundles"):
		ct.append("pack")
	pkg["content_types"] = ct
	# description: teaser without the button texts, plus the old keyword lists
	var desc_lines := PackedStringArray()
	var skip := {}
	for b: Dictionary in btns:
		skip[str(b["label"]).strip_edges()] = true
	for line in MarketPkg.strip_html(short).split("\n"):
		var l := line.strip_edges()
		if l.is_empty() or skip.has(l) or l == "Checking…" or l == "Checking...":
			continue
		desc_lines.append(l)
	var desc := "\n".join(desc_lines)
	var kw := MarketPkg.strip_html(long_desc).strip_edges()
	if not kw.is_empty() and kw.length() <= 300 and not long_desc.contains("<img") and not long_desc.contains("<a ") and not kw.contains("\n") and not kw.contains("["):
		desc += "\n\n" + I18n.t("Keywords: %s") % kw
	pkg["description"] = desc.strip_edges()
	pkg["download_via_browser"] = true
	pkg["no_probe"] = true
	pkg["group_always"] = true
	pkg["collection_title"] = "%s – %s" % [str(source.get("author", "Forgotten Adventures")), title]
	pkg["gallery_title"] = title
	return MarketAdapters._finish(source, pkg)


static func _add_group_file(pkg: Dictionary, files: Array, seen: Dictionary, e: Dictionary, slug: String, dd_group: bool) -> void:
	var url := str(e["url"])
	if seen.has(url):
		return
	seen[url] = true
	var tier := str(e.get("tier", ""))
	var name := str(e["name"])
	var patron := tier != "free" and not name.to_lower().contains("free")
	var is_dd := str(e.get("group", "")).begins_with("dungeondraft") or (dd_group and name.to_lower().contains("dungeondraft"))
	var ext := "dungeondraft_pack" if is_dd else "zip"
	var d := _file(url, name, slug, str(e.get("version", "")), str(e.get("date_iso", "")), patron, ext, "pack" if is_dd else "archive")
	d["base"] = str(e.get("base", ""))
	if str(e.get("group", "")).contains("webp") or name.to_lower().contains("webp"):
		d["optional"] = true
	files.append(d)


static func _file(url: String, label: String, slug: String, version: String, date: String, patron: bool, ext: String, type: String) -> Dictionary:
	var parts := PackedStringArray([I18n.t("Patreon supporters only") if patron else I18n.t("Free on Patreon")])
	if not date.is_empty():
		parts.append(I18n.t("Updated: %s") % date)
	parts.append(I18n.t("Size unknown – shown after the download"))
	var d := MarketPkg.download(url, placeholder_filename(label, ext), 0, "", "", patron, label, " · ".join(parts), type)
	d["key"] = "%s/%s" % [slug, base_name(label).to_lower()]
	d["version"] = version
	d["date_iso"] = date
	d["name_unknown"] = true
	d["browser"] = true
	d["match_tokens"] = match_tokens(label, version)
	d["expect_exts"] = ["dungeondraft_pack", "zip"] if ext == "dungeondraft_pack" else ["zip"]
	d["patron"] = patron
	return d


## The "Download Complete FA Assets Library" section of the website as packages (PNG / WebP):
## the free !Core parts plus the patron expansions.
static func library_packages(source: Dictionary, groups: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for spec: Array in [["assets_png", "complete-library-png", "Complete FA Assets Library (PNG)"], ["assets_webp", "complete-library-webp", "Complete FA Assets Library (WebP)"]]:
		if not groups.has(spec[0]):
			continue
		var g: Dictionary = groups[spec[0]]
		var pkg := MarketPkg.make(str(source.get("id", "")), str(spec[1]))
		pkg["title"] = I18n.t(str(spec[2]))
		pkg["page_url"] = str(source.get("homepage", ""))
		pkg["thumbnail_url"] = str(source.get("thumbnail_url", ""))
		pkg["description"] = I18n.t("All Forgotten Adventures mapmaking assets in one download: the free !Core parts and the expansions for patrons. Several GB – the files open on Patreon in your browser and are imported automatically.")
		var files: Array = []
		var seen := {}
		var newest := ""
		for t: String in ["free", "premium"]:
			for e: Dictionary in g.get(t, []):
				_add_group_file(pkg, files, seen, e, str(spec[1]), false)
				var last: Dictionary = files[files.size() - 1]
				last.erase("optional")
				if str(e.get("date_iso", "")) > newest:
					newest = str(e["date_iso"])
		if files.is_empty():
			continue
		pkg["download_urls"] = files
		pkg["updated"] = newest
		pkg["tags"] = ["Bundles"]
		pkg["content_types"] = ["object", "tileset", "pack"]
		pkg["download_via_browser"] = true
		pkg["no_probe"] = true
		pkg["group_always"] = true
		pkg["collection_title"] = "%s – %s" % [str(source.get("author", "Forgotten Adventures")), pkg["title"]]
		out.append(MarketAdapters._finish(source, pkg))
	return out
