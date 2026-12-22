class_name IconPacks
extends RefCounted
## Icons of the app: the built-in set (Lucide, ui/icon_data.gd), drawn in the style of the design ("icons" in its
## design.json), or an icon package the user chose (.timp, area "icons") — then the package wins.
##
## An icon package: icons/<id>.json = {id, name, author, license, source, version,
##   style: {…} (for the built-in icons the package does not have), icons: {built-in name: complete SVG, 24 px, white}}
## A style: {stroke: line width (built-in: 2), cap: "round" | "square" | "butt", join: "round" | "miter" | "bevel",
##   glow: 0…1 (a soft wider line under the icon, in the icon's colour)}
## Installed packages live in the settings folder (all workspaces): <user>/icons/<id>.json; checks and tests use
## <workspace>/icons. The choice is the setting "icon_pack": "" = as the design, "lucide" = the built-in icons as they are.

const SETTING := "icon_pack"
const PLAIN := "lucide"
const MAX_ICONS := 2000

static var _data: Dictionary = {}          # loaded package of the current choice
static var _data_id := ""
static var _sig := ""                      # what decides how an icon looks (part of the icon cache key)


static func dir() -> String:
	var iso := OS.get_environment("DMC_WORKSPACE")
	var d := iso.path_join("icons") if not iso.is_empty() else OS.get_user_data_dir().path_join("icons")
	Store.ensure_dir(d)
	return d


static func path_of(id: String) -> String:
	return dir().path_join(Store.safe_filename(id) + ".json")


static func is_installed(id: String) -> bool:
	return FileAccess.file_exists(path_of(id))


## [{id, name, version, count}] of the installed packages.
static func installed() -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at(dir()):
		if f.get_extension() != "json":
			continue
		var d: Variant = Store.read_json(dir().path_join(f), {})
		if d is Dictionary and (d as Dictionary).get("icons") is Dictionary:
			out.append({"id": f.get_basename(), "name": AppLooks._name(d.get("name"), f.get_basename()), "version": str(d.get("version", "")), "count": (d["icons"] as Dictionary).size()})
	return out


static func remove(id: String) -> void:
	DirAccess.remove_absolute(path_of(id))
	if chosen() == id:
		App.set_setting(SETTING, "")
	refresh()


## The user's choice: "" (as the design), PLAIN or a package id (a removed package counts as "").
static func chosen() -> String:
	var c := str(App.get_setting(SETTING, ""))
	return c if c.is_empty() or c == PLAIN or is_installed(c) else ""


## The design in use brings its own icon style.
static func design_has_icons() -> bool:
	return not AppDesign.icon_style.is_empty()


## Work out the current choice again (after a design, package or setting changed).
static func refresh() -> void:
	var c := chosen()
	if c != _data_id:
		_data = {}
		_data_id = c
		if not c.is_empty() and c != PLAIN:
			var d: Variant = Store.read_json(path_of(c), {})
			if d is Dictionary and (d as Dictionary).get("icons") is Dictionary:
				_data = d
	_sig = "%s|%s" % [_data_id, JSON.stringify(style())]


static func signature() -> String:
	return _sig


## The style for built-in icons right now.
static func style() -> Dictionary:
	if _data_id == PLAIN:
		return {}
	if not _data.is_empty():
		return _data.get("style", {}) if _data.get("style") is Dictionary else {}
	return AppDesign.icon_style


## The SVG of an icon as it is drawn now ("" = unknown).
static func svg(name: String) -> String:
	if not _data.is_empty():
		var own: Variant = (_data["icons"] as Dictionary).get(name)
		if own is String and not (own as String).is_empty():
			return own
	var base: String = IconData.DATA.get(name, "")
	return styled(base, style()) if not base.is_empty() else ""


## A built-in (Lucide) icon in a style.
static func styled(svg_text: String, st: Dictionary) -> String:
	if st.is_empty():
		return svg_text
	var s := svg_text
	if st.has("stroke"):
		s = s.replace("stroke-width=\"2\"", "stroke-width=\"%s\"" % _n(clampf(float(st["stroke"]), 0.5, 4.0)))
	if str(st.get("cap", "")) in ["round", "square", "butt"]:
		s = s.replace("stroke-linecap=\"round\"", "stroke-linecap=\"%s\"" % st["cap"])
	if str(st.get("join", "")) in ["round", "miter", "bevel"]:
		s = s.replace("stroke-linejoin=\"round\"", "stroke-linejoin=\"%s\"" % st["join"])
	var glow := clampf(float(st.get("glow", 0.0)), 0.0, 1.0)
	if glow > 0.0:
		var a := s.find(">") + 1
		var b := s.rfind("</svg>")
		if a > 0 and b > a:
			var inner := s.substr(a, b - a)
			var w := float(st.get("stroke", 2.0)) + float(st.get("glow_width", 3.0))
			s = s.substr(0, a) + "<g stroke-width=\"%s\" stroke-opacity=\"%s\">%s</g>" % [_n(w), _n(glow * 0.45), inner] + inner + s.substr(b)
	return s

## The width an SVG declares for itself (width attribute, else the viewBox; 24 when it says nothing).
static func declared_width(svg_text: String) -> float:
	var head := svg_text.left(svg_text.find(">") + 1)
	var m := RegEx.create_from_string("\\swidth\\s*=\\s*[\"']([0-9.]+)").search(head)
	if m != null:
		return m.get_string(1).to_float()
	var vb := RegEx.create_from_string("viewBox\\s*=\\s*[\"']\\s*[-0-9.]+[ ,]+[-0-9.]+[ ,]+([0-9.]+)").search(head)
	return vb.get_string(1).to_float() if vb != null else 24.0


## A number as SVG writes it: "1.5", "4", "0.23".
static func _n(v: float) -> String:
	var t := "%.2f" % v
	return t.rstrip("0").trim_suffix(".") if t.contains(".") else t

# ================================================================ packages

## Install an icon package file. -> {ok, id, name, error (English)}
static func install_file(path: String, origin: String = "file") -> Dictionary:
	var r := DmcPack.read(path)
	if not bool(r.get("ok", false)):
		return {"ok": false, "id": "", "name": "", "error": str(r.get("error", ""))}
	for e: Variant in (r["manifest"] as Dictionary).get("entries", []):
		if e is Dictionary and str((e as Dictionary).get("area", "")) == "icons":
			var full := DmcPack.json_of(r["files"], str(e.get("file", "")))
			return install_data(full.get("data", {}) if full.get("data") is Dictionary else full, origin)
	return {"ok": false, "id": "", "name": "", "error": "This is not an icon package."}


## Check and keep a package's data. Only SVG drawings without scripts, links or embedded files are taken.
static func install_data(data: Dictionary, origin: String = "file") -> Dictionary:
	var id := Store.slugify(str(data.get("id", "")), 40) if not str(data.get("id", "")).strip_edges().is_empty() else ""
	if id.is_empty() or id == PLAIN or not (data.get("icons") is Dictionary):
		return {"ok": false, "id": "", "name": "", "error": "This is not an icon package."}
	var icons := {}
	for k: Variant in data["icons"]:
		var v := str(data["icons"][k])
		# a small drawing only: the app draws icons at their size (a huge declared size would cost memory on every icon)
		if icons.size() < MAX_ICONS and v.begins_with("<svg") and v.length() < 40000 and declared_width(v) <= 64.0 and AppLooks.drawing_is_safe(v):
			icons[str(k)] = v
	if icons.is_empty():
		return {"ok": false, "id": "", "name": "", "error": "The icon package holds no usable icons."}
	var out := {"id": id, "name": data.get("name", id), "author": str(data.get("author", "")), "license": str(data.get("license", "")),
		"source": str(data.get("source", "")), "origin": "official" if origin == "official" else "file", "license_text": str(data.get("license_text", "")).left(20000), "version": str(data.get("version", "")), "style": data.get("style", {}) if data.get("style") is Dictionary else {}, "icons": icons}
	if not Store.write_json(path_of(id), out, true, false):
		return {"ok": false, "id": "", "name": "", "error": "The file could not be written."}
	if _data_id == id:
		_data_id = "-"                     # read again
		refresh()
	return {"ok": true, "id": id, "name": AppLooks._name(out["name"], id), "error": ""}


static func write_package(data: Dictionary, path: String) -> String:
	var id := str(data.get("id", ""))
	var title := AppLooks._name(data.get("name"), id)
	var manifest := {"format": DmcPack.FORMAT, "format_version": DmcPack.FORMAT_VERSION, "id": "icons-" + id, "title": title,
		"author": str(data.get("author", "")), "version": str(data.get("version", App.VERSION)), "description": str(data.get("description", "")),
		"license": {"spdx": str(data.get("license", "")), "name": "", "url": str(data.get("source", ""))}, "attribution": str(data.get("attribution", "")),
		"created": Store.now_iso(), "cover": "", "counts": {"icons": 1},
		"entries": [{"area": "icons", "id": id, "title": title, "file": "icons/%s.json" % id}], "media": {}, "refs": {}, "changes": ""}
	return DmcPack.write(path, manifest, {"icons/%s.json" % id: JSON.stringify({"area": "icons", "id": id, "title": title, "data": data})})


## [{id, name, version, download, size, sha256, image}] offered in the repository (await).
static func available() -> Array:
	var out: Array = []
	for e: Dictionary in await OfficialPacks.entries("icons"):
		out.append({"id": str(e.get("id", "")), "name": AppLooks._name(e.get("names", e.get("title", "")), str(e.get("id", ""))), "version": str(e.get("version", "")),
			"download": str(e.get("download", "")), "size": int(e.get("size", 0)), "sha256": str(e.get("sha256", "")), "image": str(e.get("image", "")),
			"description": AppLooks._name(e.get("descriptions", e.get("description", "")), "")})
	return out


static func download(entry: Dictionary) -> Dictionary:
	var d: Dictionary = await OfficialPacks.download(entry)
	if not bool(d["ok"]):
		return {"ok": false, "id": "", "name": "", "error": str(d["error"])}
	var r := install_file(str(d["path"]), "official")
	DirAccess.remove_absolute(str(d["path"]))
	return r
