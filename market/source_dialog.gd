class_name MarketSourceDialog
extends VBoxContainer
## Add / edit dialog for one marketplace source: adapter type, address, type-specific mapping
## fields, API key and a "Testen" button that fetches the first listing page.
##
##   MarketSourceDialog.open(owner, source, is_new, func(source: Dictionary, api_key: String) -> void: …)
##
## Fields that the form does not show (extra `map` keys, headers, …) are preserved untouched.

## Label consts below hold ENGLISH texts; they are translated where they are displayed.
## type -> [label of the URL row, placeholder]
const URL_LABELS := {
	"entries": ["Website", "https://…"],
	"dmc_index": ["Index URL", "https://…/index.json"],
	"rss": ["Feed URL", "https://…/feed.xml"],
	"json_map": ["API URL", "https://…/api?search={query}&page={page}"],
	"github_releases": ["Repository", "owner/project or https://github.com/…"],
	"html_opengraph": ["Page", "https://…  (more pages below)"],
	"manual": ["Website", "https://…"],
	"piwigo": ["Gallery URL", "https://…piwigo.com/"],
	"fa_shop": ["API URL", "https://…/wp-json/wc/store/v1/products?category=289&page={page}"],
}
const TYPE_HINTS := {
	"entries": "No website is fetched: the source offers exactly the entries written below.",
	"dmc_index": "Static Table Imp package index (JSON) – the format is described in market/README.md and can be hosted on GitHub Pages, for example.",
	"rss": "RSS or Atom feed. Attachments (enclosures) become downloads. itch.io: append “.xml” to a browse URL.",
	"json_map": "Any JSON API. Placeholders in the URL: {query} {page} {offset} {per_page} {key}. Field paths: a.b.c, a[0].b, a.*.name, alt1|alt2, “=fixed text”, template “https://x/{id}”.",
	"github_releases": "Each release becomes a package; attached files are verified with SHA-256. Without a token GitHub allows 60 requests per hour.",
	"html_opengraph": "Each page becomes a card based on its OpenGraph data (title, image, description); direct links to .zip / audio files become downloads.",
	"piwigo": "Public Piwigo photo gallery: albums, search and every image as its own file (guest API, no sign-in). Opens in its own panel with multi-selection.",
	"fa_shop": "Forgotten Adventures shop: the packs are listed from the public Store API; the files are hosted on Patreon and open in your browser.",
	"manual": "Bookmark card: opens the website in the browser. The folder watcher detects finished browser downloads. Optional: direct files, one per line as “Name | URL | description” (name and description may be left out).",
}
## [map key, label, placeholder, (true = the placeholder is prose and gets translated)]
const MAP_FIELDS := [
	["items_path", "List (items_path)", "e.g. results  ·  empty = root", true],
	["id", "ID", "id"],
	["title", "Title", "name"],
	["author", "Author", "user.name"],
	["description", "Description", "description"],
	["thumbnail", "Thumbnail", "images[0].src"],
	["page_url", "Page URL", "permalink"],
	["download_url", "Download URL", "empty = browser only", true],
	["audio_preview", "Audio preview", "previews.mp3"],
	["tags", "Tags", "tags.*.name"],
	["license_name", "License name", "license"],
	["license_url", "License URL", "license_url"],
]
const _LIST_KEYS := ["tags", "previews", "content_types"]

var _src: Dictionary = {}
var _on_save: Callable

var _name: LineEdit
var _type: OptionButton
var _url_label: Label
var _url: LineEdit
var _hint: Label
var _type_box: VBoxContainer
var _desc: LineEdit
var _license: LineEdit
var _key_row: Collapsible
var _key: LineEdit
var _key_label: Label
var _type_chips: Dictionary = {}       # content type -> Button
var _biome: OptionButton
var _gallery: CheckBox
var _extra: TextEdit                   # entries / rules / unpack as JSON
var _extra_orig := ""
const EXTRA_KEYS := ["entries", "rules", "unpack"]
var _test_btn: Button
var _test_out: Label

# type specific controls (valid for the currently shown type)
var _dialect: OptionButton
var _page_param: LineEdit
var _map_edits: Dictionary = {}        # map key -> LineEdit
var _map_orig: Dictionary = {}         # map key -> text shown initially
var _paging: OptionButton
var _per_page: SpinBox
var _default_query: LineEdit
var _needs_key: CheckBox
var _key_header: LineEdit
var _login: CheckBox
var _urls: TextEdit
var _alternatives: CheckBox


static func open(owner: Node, source: Dictionary, is_new: bool, on_save: Callable) -> void:
	var form := MarketSourceDialog.new()
	form._src = MarketSources.normalize(source)
	form._on_save = on_save
	form._build()
	var sc := UI.scroll(padded(form))
	sc.custom_minimum_size = UI.sv(640, 560)
	UI.dialog(owner, I18n.t("Add source") if is_new else I18n.t("Edit source"), sc, form._ok, I18n.t("Add") if is_new else I18n.t("Save"), 680, 640)


## The form inside margins that leave room for the scroll bar.
static func padded(form: Control) -> MarginContainer:
	var m := UI.margin(form, 4)
	m.add_theme_constant_override("margin_right", UI.s(16))
	return m


func _build() -> void:
	add_theme_constant_override("separation", UI.s(8))
	_name = UI.line_edit(tr("Name of the source"), str(_src["name"]))
	add_child(UI.form_row(tr("Name"), _name, 150))
	_type = UI.option(MarketAdapters.TYPES.map(func(t: Array) -> Array: return [tr(str(t[1])), t[0]]), str(_src["type"]), func(_v: Variant) -> void: _on_type_changed())
	add_child(UI.form_row(tr("Type"), _type, 150))
	_url = UI.line_edit("", str(_src["url"]))
	var row := UI.form_row(tr("URL"), _url, 150)
	_url_label = row.get_child(0)
	add_child(row)
	_hint = UI.muted("", true)
	add_child(_hint)
	_type_box = UI.vbox([], 8)
	add_child(_type_box)
	add_child(UI.sep())
	_desc = UI.line_edit(tr("Short description (optional)"), str(_src["description"]))
	add_child(UI.form_row(tr("Description"), _desc, 150))
	var chips := UI.flow([], 6)
	for t: String in MarketRules.TYPE_LABELS:
		var c := UI.chip(I18n.t(str(MarketRules.TYPE_LABELS[t])), (_src["content_types"] as Array).has(t))
		_type_chips[t] = c
		chips.add_child(c)
	add_child(UI.form_row(tr("Content"), chips, 150))
	var biomes: Array = [[tr("No default"), ""]]
	for b: String in MarketRules.BIOMES:
		biomes.append([I18n.t(str(MarketRules.BIOMES[b][0])), b])
	var have := MarketRules.biomes_of((_src["defaults"] as Dictionary).get("biome"))
	_biome = UI.option(biomes, str(have[0]) if not have.is_empty() else "")
	_biome.tooltip_text = tr("For packages whose title and tags do not name a landscape")
	add_child(UI.form_row(tr("Biome"), _biome, 150))
	_gallery = MarketUi.check(tr("Show as a gallery (own catalogue instead of mixed into the categories)"), bool(_src.get("gallery", false)))
	add_child(UI.form_row("", _gallery, 150))
	var lic: Dictionary = _src["license"]
	_license = UI.line_edit(tr("e.g. CC0, CC BY 4.0 – applies when a package does not state its own"), str(lic.get("name", "")))
	add_child(UI.form_row(tr("Default license"), _license, 150))
	_key = UI.line_edit(tr("stored only locally in the app settings"), MarketSources.api_key(str(_src["id"])))
	_key.secret = true
	var key_form := UI.form_row(tr("API key"), _key, 150)
	_key_label = key_form.get_child(0)
	_key_row = UI.collapsible(key_form, true)           # folds in / out with the source type and "API key required"
	add_child(_key_row)
	var extra := {}
	for k: String in EXTRA_KEYS:
		if not MarketPath.is_empty_value(_src.get(k)):
			extra[k] = _src[k]
	_extra_orig = JSON.stringify(extra, "  ") if not extra.is_empty() else ""
	_extra = UI.text_edit(_extra_orig, "{\"rules\": [{\"if\": \"cave\", \"type\": \"map\", \"biome\": \"cave\"}],\n \"unpack\": [{\"files\": \"maps/*\", \"as\": \"map\", \"grid_px\": 140}],\n \"entries\": [{\"title\": \"…\", \"type\": \"map\", \"download\": \"https://…\"}]}", 150)
	_extra.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(UI.fold(tr("Entries, rules and unpacking (JSON)"), UI.vbox([UI.muted(tr("The same fields as in the source file – see market/README.md."), true), _extra], 6), not _extra_orig.is_empty()))
	add_child(UI.sep())
	_test_btn = UI.button(tr("Test"), "wifi-off" if MarketListing.offline else "zap", _test, "", tr("Fetch the first page and show what the source returns"))
	_test_out = UI.muted("", true)
	add_child(UI.hbox([_test_btn, _test_out], 12))
	_on_type_changed()


func _cur_type() -> String:
	return str(UI.option_value(_type))


func _on_type_changed() -> void:
	var type := _cur_type()
	var lbl: Array = URL_LABELS.get(type, ["URL", ""])
	_url_label.text = tr(str(lbl[0]))
	_url.placeholder_text = tr(str(lbl[1]))
	_hint.text = tr(str(TYPE_HINTS[type])) if TYPE_HINTS.has(type) else ""
	UI.clear(_type_box)
	_dialect = null
	_page_param = null
	_map_edits.clear()
	_map_orig.clear()
	_paging = null
	_per_page = null
	_default_query = null
	_needs_key = null
	_key_header = null
	_login = null
	_urls = null
	_alternatives = null
	match type:
		"rss":
			_dialect = UI.option([[tr("Standard (RSS 2.0 / Atom)"), ""], ["itch.io (imageurl, price, plainTitle)", "itch"]], str(_src.get("dialect", "")))
			_type_box.add_child(UI.form_row(tr("Dialect"), _dialect, 150))
			_page_param = UI.line_edit(tr("e.g. paged – empty = no further pages"), str(_src.get("page_param", "")))
			_type_box.add_child(UI.form_row(tr("Page parameter"), _page_param, 150))
		"json_map":
			var presets: Array = [[tr("Load template …"), -1]]
			var all: Array = MarketSources.presets()
			for i in all.size():
				presets.append([str(all[i][0]), i])
			var preset := UI.option(presets, -1, func(v: Variant) -> void:
				if int(v) >= 0:
					_apply_preset(all[int(v)][1]))
			_type_box.add_child(UI.form_row(tr("Template"), preset, 150))
			var m: Dictionary = _src.get("map", {}) if _src.get("map") is Dictionary else {}
			_type_box.add_child(UI.label(tr("FIELD MAPPING"), "Small"))
			for f: Array in MAP_FIELDS:
				var text := _spec_text(m.get(f[0]))
				var e := UI.line_edit(tr(str(f[2])) if f.size() > 3 else str(f[2]), text)
				if f.size() <= 3:
					e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED       # field-path example, not prose
				_map_edits[f[0]] = e
				_map_orig[f[0]] = text
				_type_box.add_child(UI.form_row(tr(str(f[1])), e, 150))
			var paging: Dictionary = _src.get("paging", {}) if _src.get("paging") is Dictionary else {}
			_type_box.add_child(UI.label(tr("REQUESTS"), "Small"))
			_paging = UI.option([[tr("No further pages"), "none"], [tr("Page number {page}"), "page"], [tr("Offset {offset}"), "offset"]], str(paging.get("type", "none")))
			_per_page = UI.spin(1, 200, 1, float(paging.get("per_page", 30)))
			_type_box.add_child(UI.form_row(tr("Paging"), UI.hbox([_paging, UI.muted(tr("Entries per page")), _per_page]), 150))
			_default_query = UI.line_edit(tr("Search term used while the search field is empty"), str(_src.get("default_query", "")))
			_type_box.add_child(UI.form_row(tr("Default search"), _default_query, 150))
			_needs_key = MarketUi.check(tr("API key required"), bool(_src.get("needs_key", false)), func(_on: bool) -> void: _update_key_row())
			_key_header = UI.line_edit(tr("optional, e.g. Authorization: Token {key}"), str(_src.get("key_header", "")))
			_type_box.add_child(UI.form_row(tr("Key"), UI.hbox([_needs_key, _key_header]), 150))
			_login = MarketUi.check(tr("Downloads only after sign-in / purchase in the browser"), bool(_src.get("requires_login", false)))
			_type_box.add_child(UI.form_row("", _login, 150))
		"html_opengraph":
			var lines := PackedStringArray()
			for u in _src.get("urls", []) if _src.get("urls") is Array else []:
				lines.append(str(u))
			_urls = UI.text_edit("\n".join(lines), tr("One page URL per line"), 110)
			_type_box.add_child(UI.form_row(tr("More pages"), _urls, 150))
		"manual":
			var dls: Array = _src.get("downloads", []) if _src.get("downloads") is Array else []
			_urls = UI.text_edit(format_download_lines(dls), tr("Optional: files that can be downloaded without signing in, one per line: URL – or Name | URL – or Name | URL | short description"), 110)       # i18n-ok
			_urls.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED       # user data
			_type_box.add_child(UI.form_row(tr("Direct downloads"), _urls, 150))
			_alternatives = MarketUi.check(tr("Files are alternatives – preselect only the first"), bool(_src.get("alternatives", false)))
			_alternatives.tooltip_text = tr("Same content in different formats or sizes (e.g. SVG and PNG archive)")
			_type_box.add_child(UI.form_row("", _alternatives, 150))
	_update_key_row()


func _update_key_row() -> void:
	var type := _cur_type()
	var needs := _needs_key != null and _needs_key.button_pressed
	var show_key := type == "github_releases" or (type == "json_map" and (needs or not _key.text.is_empty())) or (type == "dmc_index" and not _key.text.is_empty())
	if show_key != _key_row.is_expanded():
		_key_row.expanded = show_key
	_key_label.text = tr("Token (optional)") if type == "github_releases" else tr("API key")


static func _spec_text(spec: Variant) -> String:
	if spec == null:
		return ""
	if spec is Array:
		var parts := PackedStringArray()
		for s in spec:
			parts.append(str(s))
		return ", ".join(parts)
	return str(spec)


func _apply_preset(preset: Dictionary) -> void:
	var keep := {"id": _src["id"], "name": _name.text, "enabled": _src["enabled"], "builtin": false}
	var merged := preset.duplicate(true)
	for k in keep:
		merged[k] = keep[k]
	_src = MarketSources.normalize(merged)
	_url.text = str(_src["url"])
	if _desc.text.is_empty():
		_desc.text = str(_src["description"])
	var lic: Dictionary = _src["license"]
	_license.text = str(lic.get("name", ""))
	for ct in _type_chips:
		(_type_chips[ct] as Button).button_pressed = (_src["content_types"] as Array).has(ct)
	_on_type_changed()


## Source descriptor from the form (unknown keys of the original are kept).
func collect() -> Dictionary:
	var s := _src.duplicate(true)
	var type := _cur_type()
	s["type"] = type
	s["url"] = _url.text.strip_edges()
	s["name"] = _name.text.strip_edges()
	if str(s["name"]).is_empty():
		s["name"] = MarketAdapters.github_repo(str(s["url"])) if type == "github_releases" else MarketDlProto.host_of(str(s["url"]))
	s["description"] = _desc.text.strip_edges()
	var types: Array = []
	for ct in _type_chips:
		if (_type_chips[ct] as Button).button_pressed:
			types.append(ct)
	s["content_types"] = types
	if _biome != null:
		var d: Dictionary = (s["defaults"] as Dictionary).duplicate(true) if s.get("defaults") is Dictionary else {}
		var b := str(UI.option_value(_biome))
		if b.is_empty():
			d.erase("biome")
		elif MarketRules.biomes_of(d.get("biome")).find(b) != 0:
			d["biome"] = b
		s["defaults"] = d
		s["gallery"] = _gallery.button_pressed
	if _extra != null and _extra.text != _extra_orig:
		var extra: Variant = JSON.parse_string(_extra.text) if not _extra.text.strip_edges().is_empty() else {}
		for k: String in EXTRA_KEYS:
			s[k] = extra[k] if extra is Dictionary and (extra as Dictionary).get(k) is Array else []
	var lic: Dictionary = (s["license"] as Dictionary).duplicate() if s.get("license") is Dictionary else {}
	var lic_name := _license.text.strip_edges()
	if lic_name != str(lic.get("name", "")):
		lic = {"name": lic_name, "spdx": MarketPkg.guess_spdx(lic_name)} if not lic_name.is_empty() else {}
	s["license"] = lic
	match type:
		"rss":
			s["dialect"] = str(UI.option_value(_dialect))
			s["page_param"] = _page_param.text.strip_edges()
		"json_map":
			var m: Dictionary = (s["map"] as Dictionary).duplicate(true) if s.get("map") is Dictionary else {}
			for k: String in _map_edits:
				var text := (_map_edits[k] as LineEdit).text.strip_edges()
				if text == str(_map_orig.get(k, "")):
					continue                   # untouched: keep the original value (may be a list)
				if text.is_empty():
					m.erase(k)
				elif k in _LIST_KEYS and text.find(",") >= 0:
					var parts: Array = []
					for p in text.split(",", false):
						parts.append(p.strip_edges())
					m[k] = parts
				else:
					m[k] = text
			s["map"] = m
			var paging: Dictionary = (s["paging"] as Dictionary).duplicate() if s.get("paging") is Dictionary else {}
			paging["type"] = str(UI.option_value(_paging))
			paging["per_page"] = int(_per_page.value)
			if paging["type"] == "page" and not paging.has("start"):
				paging["start"] = 1
			s["paging"] = paging
			s["default_query"] = _default_query.text.strip_edges()
			s["needs_key"] = _needs_key.button_pressed
			s["key_header"] = _key_header.text.strip_edges()
			s["requires_login"] = _login.button_pressed
			s.erase("search")                  # derive from {query} in the address
			if str(s["url"]).find("{query}") >= 0:
				s["search"] = true
		"html_opengraph":
			var urls: Array = []
			for line in _urls.text.split("\n", false):
				var u := line.strip_edges()
				if not u.is_empty() and not urls.has(u):
					urls.append(u)
			if not str(s["url"]).is_empty() and not urls.has(s["url"]):
				urls.insert(0, s["url"])
			s["urls"] = urls
			s["url"] = ""
		"manual":
			var old: Array = s.get("downloads", []) if s.get("downloads") is Array else []
			var dls := parse_download_lines(_urls.text, old)
			s["downloads"] = dls
			s["requires_login"] = dls.is_empty()
			if _alternatives != null and _alternatives.button_pressed:
				s["alternatives"] = true
			else:
				s.erase("alternatives")
	return MarketSources.normalize(s)


## Lines of the "Direct downloads" field -> download entries of a manual source.
## Each line: `URL`, `Name | URL` or `Name | URL | description` (the part containing "://" is the
## URL, in any position). Known extra fields of an existing entry with the same URL (sha256, size,
## filename) are kept.
static func parse_download_lines(text: String, old: Array = []) -> Array:
	var out: Array = []
	for line in text.split("\n", false):
		var parts := line.split("|")
		var url := ""
		var rest: Array = []
		for p in parts:
			var t := p.strip_edges()
			if url.is_empty() and (t.find("://") >= 0 or t.begins_with("/")):
				url = t
			elif not t.is_empty():
				rest.append(t)
		if url.is_empty():
			continue
		var entry := {}
		for d in old:
			if d is Dictionary and str(d.get("url", "")) == url:
				entry = (d as Dictionary).duplicate(true)
		entry["url"] = url
		entry.erase("label")
		entry.erase("name")
		entry.erase("description")
		if rest.size() >= 1:
			entry["label"] = str(rest[0])
		if rest.size() >= 2:
			entry["description"] = " | ".join(PackedStringArray(rest.slice(1)))
		var dup := false
		for e in out:
			if str(e["url"]) == url:
				dup = true
		if not dup:
			out.append(entry)
	return out


## Download entries -> text for the "Direct downloads" field (inverse of parse_download_lines).
static func format_download_lines(dls: Array) -> String:
	var lines := PackedStringArray()
	for d in dls:
		if not (d is Dictionary) or str(d.get("url", "")).is_empty():
			continue
		var label := str(d.get("label", d.get("name", ""))).strip_edges()
		var desc := str(d.get("description", "")).strip_edges()
		if label.is_empty() and desc.is_empty():
			lines.append(str(d["url"]))
		elif desc.is_empty():
			lines.append("%s | %s" % [label, d["url"]])
		else:
			lines.append("%s | %s | %s" % [label, d["url"], desc])
	return "\n".join(lines)


## "" when the descriptor can be saved, else a (translated) message.
static func validate(s: Dictionary) -> String:
	var type := str(s.get("type", ""))
	var url := str(s.get("url", ""))
	match type:
		"github_releases":
			if MarketAdapters.github_repo(url).is_empty():
				return I18n.t("Please enter a repository (owner/project or GitHub URL).")
		"html_opengraph":
			if MarketAdapters.page_urls(s).is_empty():
				return I18n.t("Please enter at least one page URL.")
			for u in MarketAdapters.page_urls(s):
				if not MarketDlProto.parse_url(str(u))["ok"]:
					return I18n.t("Invalid URL: %s") % str(u)
		"entries":
			if (s.get("entries", []) as Array).is_empty():
				return I18n.t("Please add at least one entry.")
		_:
			if url.is_empty():
				return I18n.t("Please enter a URL.")
			if not (url.begins_with("/") or url.begins_with("file://")) and not MarketDlProto.parse_url(url)["ok"]:
				return I18n.t("The URL must start with http:// or https://.")
	return ""


func _ok() -> void:
	var s := collect()
	var problem := validate(s)
	if _extra != null and not _extra.text.strip_edges().is_empty():
		var json := JSON.new()
		if json.parse(_extra.text) != OK or not (json.data is Dictionary):
			problem = tr("the JSON in “Entries, rules and unpacking” is not valid (line %d)") % (json.get_error_line() + 1)
	if not problem.is_empty():
		App.toast(tr("Source not saved: %s") % problem, "warning")
		return
	_on_save.call(s, _key.text.strip_edges())


func _test() -> void:
	var s := collect()
	var problem := validate(s)
	if not problem.is_empty():
		_show_test(problem, false)
		return
	_test_btn.disabled = true
	_show_test(tr("Fetching the first page …"), true, AppTheme.MUTED)
	var res: Dictionary = await MarketListing.fetch_page(s, "", 1, "", {"force": true, "key": _key.text.strip_edges()})
	if not is_instance_valid(self) or not is_inside_tree():
		return
	_test_btn.disabled = false
	_show_test(describe_test(res), str(res.get("error", "")).is_empty() and not (res["packages"] as Array).is_empty())


## One-line (translated) summary of a listing result (used by the "Test" button).
static func describe_test(res: Dictionary) -> String:
	var pkgs: Array = res.get("packages", [])
	var err := str(res.get("error", ""))
	if pkgs.is_empty():
		return err if not err.is_empty() else I18n.t("The source responds but returns no packages – check the field paths.")
	var first: Dictionary = pkgs[0]
	var direct := 0
	var thumbs := 0
	for p: Dictionary in pkgs:
		if not MarketPkg.direct_downloads(p).is_empty():
			direct += 1
		if not str(p.get("thumbnail_url", "")).is_empty():
			thumbs += 1
	var pattern := I18n.t("%d package(s) found (more pages available). First: “%s”. With thumbnail: %d · direct download: %d.") if bool(res.get("has_more", false)) \
			else I18n.t("%d package(s) found. First: “%s”. With thumbnail: %d · direct download: %d.")
	var t := pattern % [pkgs.size(), str(first.get("title", "")), thumbs, direct]
	if not err.is_empty():
		t = I18n.t("%s Note: %s") % [t, err]
	return t


func _show_test(text: String, ok: bool, color: Color = Color.TRANSPARENT) -> void:
	_test_out.text = text
	var c := color if color.a > 0.0 else (AppTheme.SUCCESS if ok else AppTheme.DANGER)
	_test_out.add_theme_color_override("font_color", c)
