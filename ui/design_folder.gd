class_name DesignFolder
extends RefCounted
## The user's own designs as folders in <workspace>/themes/<name>/: make a template from the current design, pack one as ZIP to
## pass it on, unpack such a ZIP. Format: assets/designs/README.md; the instructions for users are assets/designs/guide_<language>.txt.

const GUIDE := {"de": "Anleitung.txt", "en": "Guide.txt"}
const KEEP := ["json", "svg", "png", "webp", "jpg", "jpeg", "ttf", "otf", "txt", "md"]      # files of a design
const MAX_FILES := 400
const MAX_BYTES := 64 * 1024 * 1024


static func path_of(look: String) -> String:
	return AppLooks.dir().path_join(look.trim_prefix("folder:")) if look.begins_with("folder:") else ""


static func _free_folder(name: String) -> String:
	var base := Store.slugify(name)
	if base.is_empty():
		base = "design"
	var id := base
	var i := 2
	while DirAccess.dir_exists_absolute(AppLooks.dir().path_join(id)):
		id = "%s-%d" % [base, i]
		i += 1
	return id


## A new design folder with everything the current design consists of, in the colours it has right now, light and dark.
## {id, name} or {error}.
static func create(name: String) -> Dictionary:
	# drawn in the version the design was made for: the states of its parts belong to it
	var had := App.settings.has(AppLooks.MODE_SETTING)
	var setting: Variant = App.settings.get(AppLooks.MODE_SETTING)
	App.settings[AppLooks.MODE_SETTING] = ""
	AppLooks.apply(AppLooks.current)
	var made_for := AppLooks.mode
	var other := AppLooks.LIGHT if made_for == AppLooks.DARK else AppLooks.DARK
	App.settings[AppLooks.MODE_SETTING] = other
	AppLooks.apply(AppLooks.current)
	var second := _colours() if AppLooks.mode == other else {}
	App.settings[AppLooks.MODE_SETTING] = ""
	AppLooks.apply(AppLooks.current)
	var out := _create(name, {} if second.is_empty() else {other: second})
	if had:
		App.settings[AppLooks.MODE_SETTING] = setting
	else:
		App.settings.erase(AppLooks.MODE_SETTING)
	AppLooks.apply(AppLooks.current)
	return out


## The colours and inks in use as they stand in a design.json.
static func _colours() -> Dictionary:
	var out := {"colors": {}, "inks": {}}
	for k: String in AppLooks.KEYS:
		out["colors"][k] = "#" + AppDesign.color(k).to_html(false)
	for k: String in AppDesign.inks:
		out["inks"][k] = "#" + (AppDesign.inks[k] as Color).to_html(false)
	return out


static func _create(name: String, versions: Dictionary) -> Dictionary:
	if AppDesign.parts.is_empty():
		return {"error": I18n.t("This design has no pictures. Choose another one first.")}
	var id := _free_folder(name)
	var to := AppLooks.dir().path_join(id)
	Store.ensure_dir(to)
	# every name used in a drawing gets a colour of its own, so that the colours can be told apart again
	var palette := {}                        # "#hex" -> name
	var hex := {}                            # name -> "#hex"
	var names := RegEx.create_from_string("\\{([a-z_0-9]+[+-]*)\\}")
	var parts := {}
	for k: String in AppDesign.parts:
		var p: Dictionary = (AppDesign.parts[k] as Dictionary).duplicate(true)
		var svg := str(p.get("_svg", ""))
		p.erase("_svg")
		p.erase("svg")
		if not svg.is_empty():
			var out := ""
			var at := 0
			for m in names.search_all(svg):
				var n := m.get_string(1)
				if not hex.has(n):
					hex[n] = _own_colour(AppDesign.color(n), palette)
					palette[hex[n]] = n
				out += svg.substr(at, m.get_start() - at) + str(hex[n])
				at = m.get_end()
			if not Store.write_text(to.path_join(k + ".svg"), out + svg.substr(at)):
				return {"error": I18n.t("The file could not be saved.")}
			p["image"] = k + ".svg"
		parts[k] = p
	var from := AppDesign.folder
	if not from.is_empty():
		for f in DirAccess.get_files_at(from):      # pixel pictures and fonts of the design
			if f.get_extension().to_lower() in ["png", "webp", "jpg", "jpeg", "ttf", "otf"]:
				Store.write_bytes(to.path_join(f), FileAccess.get_file_as_bytes(from.path_join(f)))
	var now := _colours()
	var head := {"dmc_theme": 1, "name": name, "author": "", "colors": now["colors"], "inks": now["inks"], "tv": AppLooks.tv, "radius": AppDesign.radius,
		"tint": false, "tight": AppDesign.tight, "heading": AppDesign.heading, "palette": palette}
	head.merge(versions)
	var lines := PackedStringArray()
	for k: String in parts:
		lines.append("\t\t%s: %s" % [JSON.stringify(k), JSON.stringify(parts[k], "", false)])
	var text := JSON.stringify(head, "\t", false).strip_edges().trim_suffix("}").strip_edges() + ",\n\t\"parts\": {\n" + ",\n".join(lines) + "\n\t}\n}\n"
	Store.write_text(to.path_join("design.json"), text)
	var lang := I18n.language if GUIDE.has(I18n.language) else "en"
	Store.write_text(to.path_join(str(GUIDE[lang])), AppAssets.text(AppAssets.at("designs/guide_%s.txt" % lang)))
	return {"id": "folder:" + id, "name": name}


static func _own_colour(c: Color, taken: Dictionary) -> String:
	var v := Color(c.r, c.g, c.b)
	var h := "#" + v.to_html(false)
	while taken.has(h):
		v = Color8(v.r8, v.g8, v.b8 - 1 if v.b8 > 127 else v.b8 + 1)
		h = "#" + v.to_html(false)
	return h


## Newest change in a design folder (0 = none): tells whether it was edited in another program.
static func stamp(look: String) -> int:
	return stamp_of(path_of(look))


static func stamp_of(p: String) -> int:
	var out := 0
	if p.is_empty():
		return 0
	for f in DirAccess.get_files_at(p):
		out = maxi(out, int(FileAccess.get_modified_time(p.path_join(f))))
	return out + DirAccess.get_files_at(p).size()


## Pack a design folder to pass it on. "" or an error text.
static func pack(look: String, target: String) -> String:
	var from := path_of(look)
	if from.is_empty():
		return I18n.t("The file could not be saved.")
	var zip := SafeZip.new()
	if zip.open(target) == OK:
		for f in DirAccess.get_files_at(from):
			if f.get_extension().to_lower() in KEEP:
				var err := zip.add_file(from.get_file().path_join(f), from.path_join(f))
				if err != OK:
					zip.error = err            # a design without one of its files is no use: nothing is written
					break
	return "" if zip.finish() == OK else I18n.t("The file could not be saved.")


## Install a packed design (the folder with the design.json in it, anywhere in the archive). {id, name} or {error}.
static func unpack(path: String) -> Dictionary:
	var a := LibArchive.open(path, App.ws("cache/import_tmp"))
	if not a.error.is_empty():
		return {"error": a.error}
	var base := ""
	var found := false
	for f in a.get_files():
		if f.get_file() == "design.json" and (not found or f.length() < base.length() + 11) and not f.begins_with("__MACOSX"):
			base = f.get_base_dir()
			found = true
	if not found:
		a.close(true)
		return {"error": I18n.t("There is no design in this archive (no design.json).")}
	var tmp := AppLooks.dir().path_join(".new")
	Store.remove_recursive(tmp)
	Store.ensure_dir(tmp)
	var sizes := a.sizes()
	var count := 0
	var bytes := 0
	for f in a.get_files():
		var name := f.get_file()
		if f.get_base_dir() != base or name.begins_with(".") or not name.get_extension().to_lower() in KEEP or LibImport.safe_rel(name) != name:
			continue
		count += 1
		bytes += Store.i(sizes.get(f, 0))
		if count > MAX_FILES or bytes > MAX_BYTES:
			a.close(true)
			Store.remove_recursive(tmp)
			return {"error": I18n.t("The design is too large.")}
		Store.write_bytes(tmp.path_join(name), a.read_file(f))
	a.close(true)
	var r := AppLooks.read(tmp.path_join("design.json"))
	if r.has("error"):
		Store.remove_recursive(tmp)
		return r
	var id := _free_folder(str(r["name"]))
	if DirAccess.rename_absolute(tmp, AppLooks.dir().path_join(id)) != OK:
		return {"error": I18n.t("The file could not be saved.")}
	return {"id": "folder:" + id, "name": r["name"]}
