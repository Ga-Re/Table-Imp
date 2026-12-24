class_name AppLooks
extends RefCounted
## The look of the app and the player display: built-in designs (assets/designs/<id>/) and the user's own in <workspace>/themes/:
## a folder with design.json and pictures (DesignFolder makes a template), or one .json file (from the marketplace: content
## type "theme") that only brings colours or has its drawings inside:
##   {"dmc_theme": 1, "name": "…", "author": "…", "colors": {"accent": "#e0a84a", "bg": "#121317", …},
##    "tv": {"paper": "#efe3c8", "paper_border": "#b79b63", "ink": "#2a2117", "ink_accent": "#5a3a1c", "backdrop": "#0b0c10"}}
## A file without parts uses those of a built-in design: "design": "standard" | "dwarf" | "elf" | "arcane" | "gnome" | "none".
## Missing colours keep the classic value. The interface is built for dark schemes: one that would make texts hard to read is
## refused (check()). A design with "tint": true follows an accent colour the user picks (setting "accents": {look: colour}).

const KEYS := ["bg", "surface", "surface2", "surface3", "border", "text", "muted", "faint", "accent", "accent_dim", "on_accent", "danger", "success", "warning", "info"]
const STANDARD := {"bg": "#121317", "surface": "#1a1c22", "surface2": "#22252d", "surface3": "#2c303a", "border": "#363b48", "text": "#e7e9ee", "muted": "#9aa1b0", "faint": "#6b7282",
	"accent": "#e0a84a", "accent_dim": "#8a6a33", "on_accent": "#1c1407", "danger": "#e5484d", "success": "#46a758", "warning": "#f5a524", "info": "#5b9dff"}
const TV_STANDARD := {"paper": "#efe3c8", "paper_border": "#b79b63", "ink": "#2a2117", "ink_accent": "#5a3a1c", "backdrop": "#0b0c10"}
## [id, folder of the design] or [id, name, colours, TV colours, design whose parts are used ("none" = plain)]
const BUILTIN: Array = [
	["standard", "res://assets/designs/standard"],
	["dwarf", "res://assets/designs/dwarf"],
	["elf", "res://assets/designs/elf"],
	["arcane", "res://assets/designs/arcane"],
	["gnome", "res://assets/designs/gnome"],
	["parchment", "res://assets/designs/parchment"],
	["scifi", "res://assets/designs/scifi"],
	["grove", "res://assets/designs/grove"],
	["infernal", "res://assets/designs/infernal"],
	["nautical", "res://assets/designs/nautical"],
	["celestial", "res://assets/designs/celestial"],
	["crypt", "res://assets/designs/crypt"],
	["minimal", "res://assets/designs/minimal"],
	["cyberpunk", "res://assets/designs/cyberpunk"],
	["contrast", "High contrast", {"bg": "#000000", "surface": "#0b0b0d", "surface2": "#141418", "surface3": "#24242b", "border": "#5c5c68", "text": "#ffffff", "muted": "#cfcfd8", "faint": "#a0a0ac", "accent": "#ffcf40", "accent_dim": "#a8862a", "on_accent": "#000000"}, {"paper": "#ffffff", "paper_border": "#000000", "ink": "#000000", "ink_accent": "#402000", "backdrop": "#000000"}],
]
## Offered accent colours ("" = the design's own).
const ACCENTS: Array = [["As designed##accent", ""], ["Gold", "#e0a84a"], ["Copper", "#d98a5b"], ["Ember red", "#e8705a"], ["Rose", "#e58fb0"], ["Violet", "#b493f0"], ["Frost blue", "#6cc3e6"], ["Sea green", "#5fc9ae"], ["Forest green", "#7fc081"]]
## Colour schemes of earlier versions are accent colours of the standard design now.
const FORMER := {"classic": "#e0a84a", "forest": "#7fc081", "ember": "#ec7f52", "frost": "#6cc3e6"}

static var current := "standard"
static var tintable := false            # the chosen design follows an accent colour
static var tv: Dictionary = TV_STANDARD.duplicate()


static func dir() -> String:
	return App.ws("themes")


static func _name(v: Variant, fallback: String) -> String:
	if v is Dictionary:
		return str((v as Dictionary).get(I18n.language, (v as Dictionary).get("en", fallback)))
	return str(v) if v != null and not str(v).is_empty() else fallback


## [[label, id]]: the designs that can be used now (built in, installed as a package), then the user's own files.
static func choices() -> Array:
	var out: Array = []
	var seen := {}
	for b0: Array in BUILTIN:
		var b := _builtin(str(b0[0]))
		if b.is_empty():
			continue                         # a design package that is not installed
		seen[b[0]] = true
		out.append([_name(_builtin_doc(b).get("name"), str(b[0])) if b.size() == 2 else I18n.t(str(b[1])), b[0]])
	for d: String in DirAccess.get_directories_at(AppAssets.at("designs")) if DirAccess.dir_exists_absolute(AppAssets.at("designs")) else PackedStringArray():
		var added := {} if seen.has(d) else _builtin_doc(_builtin(d))      # a folder that was just put into assets/designs
		if not added.is_empty():
			seen[d] = true
			out.append([_name(added.get("name"), d), d])
	for p: Dictionary in LookPacks.installed():
		if not seen.has(str(p["id"])):
			out.append([str(p["name"]), str(p["id"])])
	if DirAccess.dir_exists_absolute(dir()):
		for f in DirAccess.get_files_at(dir()):
			if f.get_extension().to_lower() == "json":
				var r := read(dir().path_join(f))
				if not r.has("error"):
					out.append([str(r["name"]), "file:" + f.get_basename()])
		for d in DirAccess.get_directories_at(dir()):
			if FileAccess.file_exists(dir().path_join(d).path_join("design.json")):
				var r2 := read(dir().path_join(d).path_join("design.json"))
				if not r2.has("error"):
					out.append([str(r2["name"]), "folder:" + d])
	return out


## [id, folder] of a design that comes with the app or is installed as a package, [id, name, colours, tv] of a built-in
## colour scheme; [] = not available. Only the standard design is in the app itself: the others are in the source project
## (development) or installed from their package (same id, so a chosen design stays chosen).
static func _builtin(id: String) -> Array:
	for b: Array in BUILTIN:
		if b[0] == id and b.size() > 2:
			return b
	if id.is_empty() or id.contains(":"):
		return []
	var shipped := AppAssets.at("designs").path_join(id.get_file())
	if FileAccess.file_exists(shipped.path_join("design.json")):
		return [id, shipped]
	var own := LookPacks.folder_of(id)
	return [id, own] if not own.is_empty() else []


## A design that was chosen but is not there now (e.g. after an update, before its package is installed).
static func missing() -> String:
	var want := str(App.get_setting("look", "standard"))
	if want == current or want.contains(":") or FORMER.has(want):
		return ""
	for b: Array in BUILTIN:
		if b[0] == want:
			return want if _builtin(want).is_empty() else ""
	return ""


## The design.json of a built-in or installed design; {} = not usable (damaged, or a change by hand made texts unreadable):
## then it looks like the standard design.
static func _builtin_doc(b: Array) -> Dictionary:
	if b.size() != 2:
		return {}
	var path := str(b[1]).path_join("design.json")
	var d := AppAssets.data(path)
	if d.is_empty():
		return {}
	var usable := d.get("colors") is Dictionary and d.get("parts", {}) is Dictionary and d.get("tv", {}) is Dictionary and d.get("heading", {}) is Dictionary
	if not usable or not check(d["colors"]).is_empty() or not check_parts(d.get("parts", {})).is_empty():
		AppAssets.warn(path)
		return {}
	return d


## {name, colors, tv, doc, problems: parts of a folder that cannot be used [text]} or {error}.
static func read(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() > 2 * 1024 * 1024:
		return {"error": I18n.t("The file cannot be read.")}
	var json := JSON.new()
	if json.parse(f.get_as_text()) != OK:
		return {"error": I18n.t("Line %d of %s is not valid: %s") % [json.get_error_line() + 1, path.get_file(), json.get_error_message()]}
	if not (json.data is Dictionary) or not (json.data as Dictionary).has("dmc_theme") or not ((json.data as Dictionary).get("colors") is Dictionary):
		return {"error": I18n.t("This is not a colour scheme for Table Imp.")}
	var d: Dictionary = json.data
	var out := {"name": _name(d.get("name"), path.get_file().get_basename()), "colors": d["colors"], "tv": d.get("tv", {}) if d.get("tv") is Dictionary else {}, "doc": d, "problems": []}
	var problem := check(out["colors"])
	if problem.is_empty() and d.get("parts") is Dictionary:
		problem = check_parts(d["parts"])
		if problem.is_empty() and path.get_file() == "design.json":
			out["problems"] = check_pictures(d["parts"], path.get_base_dir())
	return out if problem.is_empty() else {"error": problem}


## Own designs that cannot be used, or only in part: [[name, text]].
static func troubles() -> Array:
	var out: Array = []
	if not DirAccess.dir_exists_absolute(dir()):
		return out
	for d in DirAccess.get_directories_at(dir()):
		var file := dir().path_join(d).path_join("design.json")
		if not FileAccess.file_exists(file):
			continue
		var r := read(file)
		if r.has("error"):
			out.append([d, str(r["error"])])
		for t: String in r.get("problems", []):
			out.append([str(r["name"]), t])
	return out


## The pictures of a design folder: a missing or damaged one only leaves its part plain.
static func check_pictures(parts: Dictionary, folder: String) -> Array:
	var out: Array = []
	var files := {}                      # folder -> its files
	for k: Variant in parts:
		var name := str((parts[k] as Dictionary).get("image", ""))
		if name.is_empty():
			continue
		if LibImport.safe_rel(name) != name:
			out.append(I18n.t("“%s”: the picture has to be in the design's folder.") % name)
			continue
		var sub := folder.path_join(name).get_base_dir()
		if not files.has(sub):
			files[sub] = AppAssets.listing(sub)
		var stem := name.get_file().get_basename()
		var pixel := AppAssets.pick(files[sub], stem, AppDesign.BITMAPS)
		var drawing := AppAssets.pick(files[sub], stem, [name.get_extension()])
		if not pixel.is_empty():
			if LibImport.load_image(pixel) == null:
				out.append(I18n.t("“%s” cannot be read as a picture.") % pixel.get_file())
		elif drawing.is_empty():
			out.append(I18n.t("The picture “%s” is missing.") % name)
		elif not drawing_is_safe(FileAccess.get_file_as_string(drawing)):
			out.append(I18n.t("“%s” is damaged or loads other files; only plain SVG drawings are used.") % name)
	return out


## An SVG file that draws by itself: no pictures, scripts or links to other files (references inside the drawing are fine).
static func drawing_is_safe(svg: String) -> bool:
	if svg.length() > 1000000 or not LibImport.svg_is_sane(svg.to_utf8_buffer()):
		return false
	var low := svg.to_lower()
	for w: String in ["<image", "<script", "<foreignobject", "<!doctype", "<!entity", "@import"]:
		if low.contains(w):
			return false
	for w: String in ["href=\"", "href='", "url("]:
		var at := low.find(w)
		while at >= 0:
			if not low.substr(at + w.length()).lstrip(" \"'").begins_with("#"):
				return false
			at = low.find(w, at + 1)
	return true


## Does a drawing load anything (pictures, links, scripts, styles)? Only references inside the drawing are fine.
static func _reaches_out(svg: String) -> bool:
	var low := svg.to_lower()
	for w: String in ["<image", "href", "<script", "<style", "<foreignobject", "<use", "<!", "<?", "@import"]:
		if low.contains(w):
			return true
	return low.replace("url(#", "").contains("url(")


## Drawings of a foreign design are only used when they are plain SVG shapes.
static func check_parts(parts: Dictionary) -> String:
	if parts.size() > 200:
		return I18n.t("The design is too large.")
	for k: Variant in parts:
		if not (parts[k] is Dictionary):
			return I18n.t("The part “%s” of the design is not valid.") % str(k)
		var svg := str((parts[k] as Dictionary).get("svg", ""))
		if not svg.is_empty() and (svg.length() > 200000 or _reaches_out(svg) or not LibImport.svg_is_sane(("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\">%s</svg>" % AppDesign.paint(svg, {})).to_utf8_buffer())):
			return I18n.t("The part “%s” of the design is not valid.") % str(k)
	return ""


## "" = usable. Text has to be readable on every surface, and the text on the accent colour too.
static func check(colors: Dictionary) -> String:
	for k: Variant in colors:
		if KEYS.has(str(k)) and not Color.html_is_valid(str(colors[k])):
			return I18n.t("“%s” is not a colour.") % str(colors[k])
	for s: String in ["bg", "surface", "surface2", "surface3"]:
		if contrast(_col(colors, "text"), _col(colors, s)) < 4.5 or contrast(_col(colors, "muted"), _col(colors, s)) < 2.5:
			return I18n.t("Texts would be hard to read with these colours.")
	if contrast(_col(colors, "on_accent"), _col(colors, "accent")) < 3.0:
		return I18n.t("Texts would be hard to read with these colours.")
	return ""


static func _col(colors: Dictionary, key: String) -> Color:
	return Color.html(str(colors.get(key, STANDARD[key])))


static func contrast(a: Color, b: Color) -> float:
	var la := a.srgb_to_linear().get_luminance()
	var lb := b.srgb_to_linear().get_luminance()
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


## Set the colours for a look (an unknown one = standard). Widgets built before keep their colours: see choose().
static func apply(id: String) -> void:
	if FORMER.has(id):
		App.set_setting("look", "standard")
		set_accent("standard", str(FORMER[id]))
		id = "standard"
	var colors := {}
	var tv_colors := {}
	var doc := {}                            # whole design (inks, heading, parts)
	var design := "standard"                 # whose parts a scheme without own ones uses
	var folder := ""
	current = "standard"
	if id.begins_with("file:") or id.begins_with("folder:"):
		folder = dir().path_join(id.get_slice(":", 1).get_file()) if id.begins_with("folder:") else ""
		var r := read(folder.path_join("design.json") if not folder.is_empty() else dir().path_join(id.trim_prefix("file:").get_file() + ".json"))
		if not r.has("error"):
			colors = r["colors"]
			tv_colors = r["tv"]
			doc = r["doc"]
			design = str(doc.get("design", "standard"))
			current = id
	elif not _builtin(id).is_empty():
		current = id
	var own := _builtin(current)
	if own.size() == 2:
		doc = _builtin_doc(own)
		folder = str(own[1])
		colors = doc.get("colors", {})
		tv_colors = doc.get("tv", {})
	elif own.size() >= 4:
		colors = own[2]
		tv_colors = own[3]
		design = str(own[4]) if own.size() > 4 else "standard"
	tintable = bool(doc.get("tint", false))
	var accent := accent_of(current)
	if not accent.is_empty():
		var a := Color.html(accent)
		colors = tinted(colors, a)
		tv_colors = tinted(tv_colors, a)
		doc = doc.duplicate()
		doc["inks"] = tinted(doc.get("inks", {}) if doc.get("inks") is Dictionary else {}, a)
	AppTheme.BG = _col(colors, "bg")
	AppTheme.SURFACE = _col(colors, "surface")
	AppTheme.SURFACE2 = _col(colors, "surface2")
	AppTheme.SURFACE3 = _col(colors, "surface3")
	AppTheme.BORDER = _col(colors, "border")
	AppTheme.TEXT = _col(colors, "text")
	AppTheme.MUTED = _col(colors, "muted")
	AppTheme.FAINT = _col(colors, "faint")
	AppTheme.ACCENT = _col(colors, "accent")
	AppTheme.ACCENT_DIM = _col(colors, "accent_dim")
	AppTheme.ON_ACCENT = _col(colors, "on_accent")
	AppTheme.DANGER = _col(colors, "danger")
	AppTheme.SUCCESS = _col(colors, "success")
	AppTheme.WARNING = _col(colors, "warning")
	AppTheme.INFO = _col(colors, "info")
	var own_icons: Variant = doc.get("icons")         # a scheme's own icon style (kept when it borrows frames)
	if not (doc.get("parts") is Dictionary) and design != "none":
		# a colour scheme in the frames of a built-in design; its inks follow the scheme, the icons are its own or the frames'
		var frames := _builtin(design) if _builtin(design).size() == 2 else _builtin("standard")
		var base := _builtin_doc(frames)
		doc = {"parts": base.get("parts", {}), "heading": base.get("heading", {}), "radius": base.get("radius", -1.0),
			"icons": own_icons if own_icons is Dictionary else base.get("icons", {})}
		folder = str(frames[1])
		doc["palette"] = base.get("palette", {})
	var lv := str(App.settings.get("ornament", "full"))
	AppDesign.level = lv if lv in ["full", "light", "off"] else "full"
	AppDesign.use(doc if doc.get("parts") is Dictionary else {}, folder)
	if doc.get("icons") is Dictionary:
		AppDesign.icon_style = doc["icons"]
	UI.clear_drawn()
	IconPacks.refresh()
	tv = TV_STANDARD.duplicate()
	for k: String in tv:
		if Color.html_is_valid(str(tv_colors.get(k, ""))):
			tv[k] = str(tv_colors[k])


## Accent colour the user picked for a look ("" = the design's own colours).
static func accent_of(id: String) -> String:
	var all: Variant = App.settings.get("accents", {})
	var v := str((all as Dictionary).get(id, "")) if all is Dictionary else ""
	return v if tintable and Color.html_is_valid(v) else ""


static func set_accent(id: String, color: String) -> void:
	var all: Dictionary = (App.settings.get("accents", {}) as Dictionary).duplicate() if App.settings.get("accents") is Dictionary else {}
	if color.is_empty():
		all.erase(id)
	else:
		all[id] = color
	App.set_setting("accents", all)


## How much of the accent's colour each role takes on: [share of its saturation, at most]. Lightness stays as designed, so that
## texts remain as readable as before. Not listed (danger, success …): unchanged.
const TINT := {
	"bg": [0.3, 0.26], "surface": [0.3, 0.26], "surface2": [0.3, 0.26], "surface3": [0.32, 0.28], "fill": [0.32, 0.28], "fill_hi": [0.32, 0.28], "dark": [0.3, 0.3],
	"border": [0.4, 0.35], "line": [0.6, 0.55], "line_hi": [0.8, 0.8], "title": [0.7, 0.7], "text": [0.2, 0.2], "muted": [0.25, 0.2], "faint": [0.25, 0.2], "accent_dim": [0.75, 0.7],
	"paper": [0.5, 0.45], "paper_border": [0.55, 0.5], "ink": [0.3, 0.3], "ink_accent": [0.7, 0.6], "backdrop": [0.3, 0.3],
}

static func tinted(colors: Dictionary, a: Color) -> Dictionary:
	var out := colors.duplicate()
	var sat := a.ok_hsl_s if a.ok_hsl_l > 0.02 and a.ok_hsl_l < 0.98 else 0.0
	var hue := a.ok_hsl_h
	for k: Variant in out:
		if TINT.has(k):
			var c := Color.html(str(out[k]))
			out[k] = "#" + Color.from_ok_hsl(hue, minf(sat * float(TINT[k][0]), float(TINT[k][1])), c.ok_hsl_l).to_html(false)
	if out.has("accent"):
		# light enough to be seen on the dark surfaces; the text on it nearly black
		out["accent"] = "#" + Color.from_ok_hsl(hue, sat, clampf(a.ok_hsl_l, 0.66, 0.9)).to_html(false)
		out["on_accent"] = "#" + Color.from_ok_hsl(hue, minf(sat, 0.5), 0.1).to_html(false)
	return out


static func tv_color(key: String) -> Color:
	return Color.html(str(tv[key]))


## The user chose a look: remember it and build the window anew (like a language switch; a running game goes on).
static func choose(id: String) -> void:
	App.set_setting("look", id)
	apply(id)
	if App.is_inside_tree() and App.get_tree().current_scene != null:
		var play := App.get_tree().root.get_node_or_null("Play")
		if play != null:
			play.call("before_rebuild")      # else the live map would be freed with the old window
		App.get_tree().reload_current_scene.call_deferred()


## The user chose how much ornament: same way.
static func choose_ornament(lv: String) -> void:
	App.set_setting("ornament", lv)
	choose(current)


## The user picked an accent colour for the current design ("" = the design's own): same way.
static func choose_accent(color: String) -> void:
	set_accent(current, color)
	choose(current)


## Copy a scheme file or a packed design folder (.zip) into the workspace. {id, name} or {error}.
static func install(path: String) -> Dictionary:
	if LibArchive.is_archive(path):
		return DesignFolder.unpack(path)
	var r := read(path)
	if r.has("error"):
		return r
	Store.ensure_dir(dir())
	var id := Store.slugify(str(r["name"]))
	if id.is_empty():
		id = "look"
	if not Store.write_bytes(dir().path_join(id + ".json"), FileAccess.get_file_as_bytes(path)):
		return {"error": I18n.t("The file could not be saved.")}
	return {"id": "file:" + id, "name": r["name"]}
