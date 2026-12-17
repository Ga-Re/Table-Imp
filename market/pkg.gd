class_name MarketPkg
extends RefCounted
## Normalized marketplace package (see docs/research/asset-sources.md §2) + helpers.
##
## {id: "<source_id>:<native_id>", source_id, source_name, title, author, description,
##  thumbnail_url, preview_urls[], page_url,
##  download_urls: [{url, filename, size, sha256, mime, requires_login, label, name, description, type}],
##  alternatives: bool (true: the files are the same content in different formats / sizes),
##  license: {spdx, name, url, attribution_text},
##  tags[], content_types[map|token|object|tileset|sound|music|light|pack|…|timp|sheet],
##  price: {amount, currency} | null, size, version, updated, installed_version,
##  audio_preview_url, detail_url, requires_login}

const CONTENT_TYPES := ["map", "token", "object", "tileset", "sound", "music", "light", "pack", "texture", "handout", "frame", "prefab", "theme", "timp", "sheet"]
const AUDIO_EXTS := ["mp3", "ogg", "wav", "flac", "m4a"]
const IMAGE_EXTS := ["png", "jpg", "jpeg", "webp", "svg", "bmp", "tga"]
## Animated battle maps (library kind "video", converted with ffmpeg on import).
const VIDEO_EXTS := ["mp4", "m4v", "mov", "webm", "mkv", "avi", "ogv"]
const ARCHIVE_EXTS := ["zip", "dungeondraft_pack", "dd2vtt", "uvtt", "df2vtt", "7z", "rar"]
const DOC_EXTS := ["pdf", "txt", "md", "rtf", "htm", "html", "epub", "doc", "docx", "odt"]
## File types of package files: [key, English label (translated where displayed), icon]
const FILE_TYPES := [
	["image", "Images", "image"], ["audio", "Audio", "music"], ["video", "Video", "film"],
	["archive", "Archives", "package"], ["pack", "Dungeondraft packs", "package"], ["vtt", "VTT maps", "map"],
	["document", "Documents", "file-text"], ["other", "Other files", "file"],
]


static func make(source_id: String, native_id: String) -> Dictionary:
	return {
		"id": "%s:%s" % [source_id, native_id], "source_id": source_id, "source_name": "",
		"title": "", "author": "", "description": "",
		"thumbnail_url": "", "preview_urls": [], "page_url": "",
		"download_urls": [],
		"license": license(),
		"tags": [], "content_types": [],
		"price": null, "size": 0, "version": "", "updated": "", "installed_version": "",
		"audio_preview_url": "", "detail_url": "", "requires_login": false,
		"alternatives": false, "download_via_browser": false,
	}


## One file of a package. `label` = display name given by the source ("Night version"; "" = none),
## `description` = short text of the source, `type` = FILE_TYPES key ("" = derived from name / MIME).
## The result also carries `name` (label or the file name) for display.
static func download(url: String, filename: String = "", size: int = 0, sha256: String = "", mime: String = "", requires_login: bool = false, label: String = "", description: String = "", type: String = "") -> Dictionary:
	var fn := filename if not filename.is_empty() else MarketDlProto.filename_from_url(url)
	fn = MarketDlProto.sanitize_filename(fn)
	var lbl := label.strip_edges()
	var t := type if _is_file_type(type) else file_type_of(fn, mime)
	return {
		"url": url, "filename": fn, "size": maxi(size, 0),
		"sha256": sha256.to_lower().trim_prefix("sha256:"), "mime": mime,
		"requires_login": requires_login, "label": lbl,
		"name": lbl if not lbl.is_empty() else fn,
		"description": strip_html(description).replace("\n", " ").strip_edges(),
		"type": t,
	}


static func _is_file_type(t: String) -> bool:
	for ft: Array in FILE_TYPES:
		if ft[0] == t:
			return true
	return false


## FILE_TYPES key for a file name (and optional MIME type).
static func file_type_of(filename: String, mime: String = "") -> String:
	var ext := filename.get_extension().to_lower()
	var m := mime.to_lower()
	if ext in AUDIO_EXTS or m.begins_with("audio/"):
		return "audio"
	if ext in VIDEO_EXTS or m.begins_with("video/"):
		return "video"
	if ext in IMAGE_EXTS or m.begins_with("image/"):
		return "image"
	if ext == "dungeondraft_pack":
		return "pack"
	if ext in ["dd2vtt", "uvtt", "df2vtt"]:
		return "vtt"
	if ext in ["zip", "7z", "rar", "tar", "gz", "tgz"] or m == "application/zip" or m == "application/x-zip-compressed":
		return "archive"
	if ext in DOC_EXTS or m == "application/pdf" or m.begins_with("text/"):
		return "document"
	return "other"


## Translated label / icon of a FILE_TYPES key.
static func file_type_label(type: String) -> String:
	for ft: Array in FILE_TYPES:
		if ft[0] == type:
			return I18n.t(str(ft[1]))
	return I18n.t("Other files")


static func file_type_icon(type: String) -> String:
	for ft: Array in FILE_TYPES:
		if ft[0] == type:
			return str(ft[2])
	return "file"


## Display name of a file entry (label of the source, else the file name).
static func file_name(d: Dictionary) -> String:
	var n := str(d.get("label", "")).strip_edges()
	if n.is_empty():
		n = str(d.get("name", ""))
	return n if not n.is_empty() else str(d.get("filename", ""))


## Stable key of a file inside its package (survives URL changes between versions). A source may
## give its own key (`key`: gallery image id "pwg:41557", FA "slug/!core assets part1") – needed
## when the file name is only a placeholder or contains the version.
static func file_key(d: Dictionary) -> String:
	var k := str(d.get("key", "")).strip_edges()
	if not k.is_empty():
		return k
	var fn := str(d.get("filename", "")).strip_edges().to_lower()
	return fn if not fn.is_empty() else str(d.get("url", ""))


## Files the user can select in the detail pane: the direct ones, plus – for sources whose files
## are fetched in the browser – the browser-only ones (sign-in / patron files open there).
static func selectable_files(pkg: Dictionary) -> Array:
	if not bool(pkg.get("download_via_browser", false)):
		return direct_downloads(pkg)
	var out: Array = []
	for d in pkg.get("download_urls", []):
		var u := str(d.get("url", "")) if d is Dictionary else ""
		if d is Dictionary and (u.begins_with("https://") or u.begins_with("http://")):
			out.append(d)
	return out


## True when the file is handed to the browser (source flag, unless the file is marked `direct`
## – e.g. Live-Gallery files of an FA pack –, or the file itself says `browser`).
static func file_via_browser(pkg: Dictionary, d: Dictionary) -> bool:
	if bool(d.get("browser", false)) or (bool(d.get("requires_login", false)) and bool(pkg.get("download_via_browser", false))):
		return true
	return bool(pkg.get("download_via_browser", false)) and not bool(d.get("direct", false))


## Id of an upload in a URL ("…/file?h=17715913&i=10509223" -> "i=10509223"); "" if none.
static func url_id(url: String) -> String:
	var q := url.get_slice("?", 1) if url.contains("?") else ""
	for part in q.split("&", false):
		var k := part.get_slice("=", 0)
		if k in ["i", "m", "id", "file_id"]:
			return part
	return ""


## Browser page of a source for some of its files (`browser_page_url` template, e.g. Tabletop
## Audio's share link "https://tabletopaudio.com/index.html?{nums}"); "" if the source has none.
static func browser_page_for(pkg: Dictionary, files: Array) -> String:
	var tmpl := str(pkg.get("browser_page_url", ""))
	if tmpl.is_empty():
		return ""
	return render_browser_page(tmpl, files)


## `{nums}` = the numeric prefixes of the file names joined by "&" ("536_Battle_Cleric.mp3" -> 536).
static func render_browser_page(tmpl: String, files: Array) -> String:
	var nums := PackedStringArray()
	for d: Variant in files:
		if not (d is Dictionary):
			continue
		var fn := str((d as Dictionary).get("filename", ""))
		if fn.is_empty():
			fn = MarketDlProto.filename_from_url(str((d as Dictionary).get("url", "")))
		var n := fn.get_slice("_", 0)
		if n.is_valid_int() and not nums.has(n):
			nums.append(n)
	if tmpl.contains("{nums}") and nums.is_empty():
		return ""
	return tmpl.replace("{nums}", "&".join(nums))


## Every file a package lists (direct and browser-only ones).
static func files(pkg: Dictionary) -> Array:
	var out: Array = []
	for d in pkg.get("download_urls", []):
		if d is Dictionary and not str((d as Dictionary).get("url", "")).is_empty():
			out.append(d)
	return out


## True when the library can import this file (images, audio, video, archives, packs, VTT maps).
static func importable(filename: String) -> bool:
	var ext := filename.get_extension().to_lower()
	if ext.is_empty() or ext in DOC_EXTS:
		return false
	return LibImport.is_importable(filename)


## File name without its (possibly double) known extensions: "map.night.png" stays "map.night",
## "game-icons.net.svg.zip" -> "game-icons.net". Files sharing it are format alternatives.
static func alternative_base(filename: String) -> String:
	var known: Array = AUDIO_EXTS + IMAGE_EXTS + VIDEO_EXTS + ARCHIVE_EXTS + DOC_EXTS + ["gz", "tar", "tgz"]
	var b := filename.to_lower()
	while known.has(b.get_extension()) and not b.get_basename().is_empty():
		b = b.get_basename()
	return b


## Which direct files are preselected in the detail pane: url -> bool.
## Files already installed are left out (unless everything is installed); of format alternatives
## (same base name, or a package flagged `alternatives`) only the first one is selected.
static func default_selection(pkg: Dictionary, installed: Dictionary = {}) -> Dictionary:
	var all := selectable_files(pkg)
	# files of mixed origin (FA pack: gallery files direct, the pack ZIP via Patreon): the direct,
	# sign-in-free files are preselected; files the library cannot use ("other") never are
	var direct: Array = []
	var rest: Array = []
	for d: Dictionary in all:
		if bool(d.get("requires_login", false)) or bool(d.get("optional", false)) or str(d.get("type", "")) == "other" or (file_via_browser(pkg, d) and bool(pkg.get("mixed_files", false))):
			rest.append(d)
		else:
			direct.append(d)
	if direct.is_empty():
		for d: Dictionary in rest:
			if str(d.get("type", "")) != "other":
				direct.append(d)
	var out := {}
	for d: Dictionary in all:
		out[str(d["url"])] = false
	var all_installed := true
	for d: Dictionary in direct:
		if not installed.has(file_key(d)):
			all_installed = false
	var seen := {}
	var any_selected := false
	for d: Dictionary in direct:
		var on := all_installed or not installed.has(file_key(d))
		var base := "*" if bool(pkg.get("alternatives", false)) else alternative_base(str(d.get("filename", "")))
		if on and seen.has(base):
			on = false
		if on:
			seen[base] = true
			any_selected = true
		out[str(d["url"])] = on
	if not any_selected and not direct.is_empty():
		out[str(direct[0]["url"])] = true
	return out


## "18 MB", "2.1 MB", "512 kB", "1,5 GB", "100 bytes" -> bytes (0 if not understood).
static func parse_size(text: String) -> int:
	var t := text.strip_edges().replace(",", ".").to_lower()
	var num := ""
	var i := 0
	while i < t.length() and (t[i].is_valid_int() or t[i] == "."):
		num += t[i]
		i += 1
	if num.is_empty() or not num.is_valid_float():
		return 0
	var unit := t.substr(i).strip_edges()
	var mult := 1.0
	if unit.begins_with("k"):
		mult = 1024.0
	elif unit.begins_with("m"):
		mult = 1024.0 * 1024.0
	elif unit.begins_with("g"):
		mult = 1024.0 * 1024.0 * 1024.0
	elif unit.begins_with("t"):
		mult = 1024.0 * 1024.0 * 1024.0 * 1024.0
	return int(round(num.to_float() * mult))


static func license(name: String = "", url: String = "", spdx: String = "", attribution_text: String = "") -> Dictionary:
	var s := spdx if not spdx.is_empty() else guess_spdx(name)
	var n := name if not name.is_empty() else s
	return {"spdx": s, "name": n, "url": url, "attribution_text": attribution_text}


## Best-effort SPDX id from a human license name ("" if unknown).
static func guess_spdx(name: String) -> String:
	var n := name.to_lower().strip_edges()
	if n.is_empty():
		return ""
	if n.find("cc0") >= 0 or n.find("public domain") >= 0 or n.find("gemeinfrei") >= 0 or n.find("creative commons 0") >= 0 or n.find("cc zero") >= 0 or n.find("commons zero") >= 0:
		return "CC0-1.0"
	var words: Array = []
	var cur := ""
	for ch in n:
		var c := ch.unicode_at(0)
		if (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or ch == ".":
			cur += ch
		else:
			if not cur.is_empty():
				words.append(cur)
			cur = ""
	if not cur.is_empty():
		words.append(cur)
	var is_cc := words.has("cc") or n.find("creative commons") >= 0 or (words.has("by") and n.begins_with("cc"))
	if is_cc or words.has("attribution"):
		var id := "CC-BY"
		if words.has("nc") or words.has("noncommercial") or n.find("non-commercial") >= 0:
			id += "-NC"
		if words.has("nd") or words.has("noderivs") or words.has("noderivatives"):
			id += "-ND"
		elif words.has("sa") or words.has("sharealike") or n.find("share-alike") >= 0 or n.find("share alike") >= 0:
			id += "-SA"
		var ver := ""
		for v in ["4.0", "3.0", "2.5", "2.0", "1.0"]:
			if words.has(v):
				ver = v
				break
		return id + ("-" + ver if not ver.is_empty() else "")
	for pair in [["mit", "MIT"], ["isc", "ISC"], ["apache", "Apache-2.0"], ["ofl", "OFL-1.1"], ["gpl", "GPL"]]:
		if n == pair[0] or n.begins_with(pair[0] + " ") or n.find(pair[0] + " license") >= 0:
			return pair[1]
	return ""


## Coarse class for filtering: "cc0" | "cc" | "cc-nc" | "open" | "other" | "unknown"
static func license_class(pkg: Dictionary) -> String:
	var lic: Dictionary = pkg.get("license", {})
	var spdx := str(lic.get("spdx", "")).to_upper()
	var name := str(lic.get("name", ""))
	if spdx.is_empty():
		spdx = guess_spdx(name).to_upper()
	if spdx.is_empty():
		return "unknown" if name.is_empty() else "other"
	if spdx.begins_with("CC0"):
		return "cc0"
	if spdx.begins_with("CC-"):
		return "cc-nc" if spdx.find("-NC") >= 0 else "cc"
	if spdx in ["MIT", "ISC", "APACHE-2.0", "OFL-1.1", "GPL"]:
		return "open"
	return "other"


## Short badge text for cards ("" if no license known).
static func license_badge(pkg: Dictionary) -> String:
	var lic: Dictionary = pkg.get("license", {})
	var spdx := str(lic.get("spdx", ""))
	if not spdx.is_empty():
		var s := spdx.replace("-1.0", "").replace("-2.0", "").replace("-2.5", "").replace("-3.0", "").replace("-4.0", "")
		return s.replace("CC-", "CC ")
	var name := str(lic.get("name", ""))
	return name if name.length() <= 16 else name.substr(0, 15) + "…"


## "Free" / "4.99 USD" / "" (unknown); translated, decimal separator per language
static func price_text(pkg: Dictionary) -> String:
	var p: Variant = pkg.get("price")
	if not (p is Dictionary):
		return ""
	var amount := float(p.get("amount", 0.0))
	if amount <= 0.0:
		return I18n.t("Free##price")
	var cur := str(p.get("currency", ""))
	return ("%.2f %s" % [amount, cur]).strip_edges().replace(".", I18n.t(".##decimal separator"))


static func is_free(pkg: Dictionary) -> bool:
	var p: Variant = pkg.get("price")
	return p is Dictionary and float(p.get("amount", 0.0)) <= 0.0


## Direct downloads the app may fetch itself (no login / paywall).
static func direct_downloads(pkg: Dictionary) -> Array:
	var out: Array = []
	if bool(pkg.get("requires_login", false)):
		return out
	for d in pkg.get("download_urls", []):
		# only http(s) files can be fetched by the download manager (a local test index may
		# resolve its file links to local paths)
		var u := str(d.get("url", "")) if d is Dictionary else ""
		if d is Dictionary and not bool(d.get("requires_login", false)) and (u.begins_with("https://") or u.begins_with("http://")):
			out.append(d)
	return out


## Attribution line for credits (“Title” by author – license – URL), in the active language.
static func attribution_text(pkg: Dictionary) -> String:
	var lic: Dictionary = pkg.get("license", {})
	var custom := str(lic.get("attribution_text", ""))
	if not custom.is_empty():
		return custom
	var parts := PackedStringArray()
	var t := I18n.t("“%s”") % str(pkg.get("title", ""))
	var author := str(pkg.get("author", ""))
	if not author.is_empty():
		t = I18n.t("“%s” by %s") % [str(pkg.get("title", "")), author]
	parts.append(t)
	var ln := str(lic.get("name", ""))
	if not ln.is_empty():
		parts.append(ln)
	var page := str(pkg.get("page_url", ""))
	if not page.is_empty():
		parts.append(page)
	return " – ".join(parts)


## Provenance stored on library items (Model.library_item().source) for a downloaded file.
static func provenance(pkg: Dictionary, url: String = "") -> Dictionary:
	if pkg.is_empty():
		return {"source_id": "", "page_url": url, "author": "", "license": "", "attribution": "", "url": url}
	var lic: Dictionary = pkg.get("license", {})
	return {
		"source_id": str(pkg.get("source_id", "")),
		"source_name": str(pkg.get("source_name", "")),
		"package_id": str(pkg.get("id", "")),
		"title": str(pkg.get("title", "")),
		"page_url": str(pkg.get("page_url", "")),
		"author": str(pkg.get("author", "")),
		"license": str(lic.get("name", "")),
		"license_spdx": str(lic.get("spdx", "")),
		"license_url": str(lic.get("url", "")),
		"attribution": attribution_text(pkg),
		"version": str(pkg.get("version", "")),
		"url": url,
	}


## The content types of a package, with "sheet" added for a Table Imp package that holds character sheet templates (an
## index entry of type "timp" whose tags name the package area "sheets"): it shows under "Character sheets" AND "Table Imp
## packages".
static func content_types_of(pkg: Dictionary) -> Array:
	var types: Array = (pkg.get("content_types", []) as Array).duplicate() if pkg.get("content_types") is Array else []
	var tags: Array = pkg.get("tags", []) if pkg.get("tags") is Array else []
	if types.has("timp") and not types.has("sheet") and tags.any(func(t: Variant) -> bool: return str(t).to_lower() == "sheets"):
		types.append("sheet")
	return types


## Case-insensitive match of every search word against title / author / tags / description.
static func matches(pkg: Dictionary, text: String) -> bool:
	var q := text.strip_edges().to_lower()
	if q.is_empty():
		return true
	var hay := "%s %s %s %s" % [pkg.get("title", ""), pkg.get("author", ""), " ".join(PackedStringArray(pkg.get("tags", []))), pkg.get("description", "")]
	hay = hay.to_lower()
	for word in q.split(" ", false):
		if hay.find(word) < 0:
			return false
	return true


## Content types guessed from title / tags / file extensions when the source does not say.
static func guess_content_types(pkg: Dictionary) -> Array:
	var hay := (" %s %s " % [pkg.get("title", ""), " ".join(PackedStringArray(pkg.get("tags", [])))]).to_lower()
	var out: Array = []
	var rules := [
		["map", ["battlemap", "battle map", "battle-map", " map", "maps", "karte", "dungeon map"]],
		["token", ["token"]],
		["tileset", ["tileset", "tile set", " tiles"]],
		["object", ["asset", "prop", "object", "icon", "sprite", "furniture"]],
		["music", ["music", "soundtrack", "musik", " ost"]],
		["sound", ["sfx", "sound", "ambience", "ambient", "audio"]],
		["pack", ["pack", "bundle", "collection", "paket"]],
	]
	for r: Array in rules:
		for kw: String in r[1]:
			if hay.find(kw) >= 0:
				out.append(r[0])
				break
	for d in pkg.get("download_urls", []):
		var ext := str((d as Dictionary).get("filename", "")).get_extension().to_lower()
		if ext in AUDIO_EXTS and not out.has("sound") and not out.has("music"):
			out.append("sound")
		if ext in ["zip", "7z", "rar", "dungeondraft_pack"] and not out.has("pack"):
			out.append("pack")
		if ext in VIDEO_EXTS and not out.has("map"):
			out.append("map")           # video files are animated maps
	return out


## True when at least one direct download is a video file (animated map).
static func has_video(pkg: Dictionary) -> bool:
	for d in pkg.get("download_urls", []):
		if d is Dictionary and str((d as Dictionary).get("filename", "")).get_extension().to_lower() in VIDEO_EXTS:
			return true
	return false


## Plain text from an HTML fragment (tags removed, entities decoded, whitespace collapsed).
static func strip_html(html: String) -> String:
	if html.find("<") < 0 and html.find("&") < 0:
		return html.strip_edges()
	var s := html
	for br in ["<br>", "<br/>", "<br />", "</p>", "</div>", "</li>", "</h1>", "</h2>", "</h3>"]:
		s = s.replace(br, br + "\n")
	var out := ""
	var pos := 0
	while true:
		var open := s.find("<", pos)
		if open < 0:
			break
		var close := s.find(">", open)
		if close < 0:
			break
		out += s.substr(pos, open - pos)
		pos = close + 1
	out += s.substr(pos)
	out = decode_entities(out)
	var lines := PackedStringArray()
	for line in out.split("\n"):
		var l := line.strip_edges()
		while l.find("  ") >= 0:
			l = l.replace("  ", " ")
		if not l.is_empty() or (not lines.is_empty() and not lines[lines.size() - 1].is_empty()):
			lines.append(l)
	return "\n".join(lines).strip_edges()


static func decode_entities(text: String) -> String:
	if text.find("&") < 0:
		return text
	var s := text
	for pair in [["&nbsp;", " "], ["&quot;", "\""], ["&apos;", "'"], ["&lt;", "<"], ["&gt;", ">"],
			["&hellip;", "…"], ["&ndash;", "–"], ["&mdash;", "—"], ["&rsquo;", "’"], ["&lsquo;", "‘"],
			["&ldquo;", "“"], ["&rdquo;", "”"], ["&auml;", "ä"], ["&ouml;", "ö"], ["&uuml;", "ü"],
			["&Auml;", "Ä"], ["&Ouml;", "Ö"], ["&Uuml;", "Ü"], ["&szlig;", "ß"], ["&copy;", "©"]]:
		s = s.replace(pair[0], pair[1])
	# numeric entities
	var out := ""
	var pos := 0
	while true:
		var i := s.find("&#", pos)
		if i < 0:
			break
		var semi := s.find(";", i)
		if semi < 0 or semi - i > 9:
			out += s.substr(pos, i + 2 - pos)
			pos = i + 2
			continue
		var num := s.substr(i + 2, semi - i - 2)
		var code := -1
		if num.begins_with("x") or num.begins_with("X"):
			if num.substr(1).is_valid_hex_number():
				code = num.substr(1).hex_to_int()
		elif num.is_valid_int():
			code = num.to_int()
		out += s.substr(pos, i - pos)
		if code > 0:
			out += String.chr(code)
		else:
			out += s.substr(i, semi + 1 - i)
		pos = semi + 1
	out += s.substr(pos)
	return out.replace("&amp;", "&")
