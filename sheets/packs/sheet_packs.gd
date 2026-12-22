class_name SheetPacks
extends RefCounted
## Installing, updating, removing and exporting sheet templates in the workspace (design 4.7). The registry
## (SheetTemplates) only READS <workspace>/sheets; every write goes through here.
##
## Workspace file <workspace>/sheets/<id>.json = {template: {…}, origin: "package" | "file", package_id, preview} – the
## preview picture lies next to it as <id>-preview.<png|webp|svg> ("" = none).
##
## Rules:
##   * ids are kept (characters point at templates by id); a template with a built-in id is refused;
##   * writes are atomic (temporary file + rename): a failed or interrupted update leaves the old file;
##   * a rule set bundled with a template goes through RuleSets.install_data (origin "package:<id>"), which refuses the
##     reserved official ids – a template package can never replace the official rules;
##   * official rules are never bundled on export (they come as official packages).
## Results carry translated error texts (shown as they are).

## Test seam: write the temporary file and stop before the rename (a crash in the middle of an update).
static var fail_before_rename := false


## The workspace folder of the installed templates.
static func dir() -> String:
	return SheetTemplates.install_dir()


## Path of an installed template file ("" when the id is not a valid template id).
static func path_of(id: String) -> String:
	if not SheetTemplate.id_ok(id):
		return ""
	return dir().path_join(id + ".json")


## True when a workspace template with this id is installed (built-ins are not "installed").
static func is_installed(id: String) -> bool:
	return not SheetTemplates.is_builtin(id) and FileAccess.file_exists(path_of(id))


## The record of an installed template ({} = none): {id, title, version, rules, origin, package_id, path, preview}.
static func record(id: String) -> Dictionary:
	for t: Dictionary in SheetTemplates.list():
		if str(t["id"]) == id and str(t["origin"]) != "builtin":
			return t
	return {}


## Why a template cannot be installed (translated; "" = it can): invalid data or a built-in id.
static func error_of(template: Variant) -> String:
	var errs := SheetTemplate.check_localized(template)
	if not errs.is_empty():
		return I18n.t("The sheet template is invalid: %s") % errs[0]
	var id := str((template as Dictionary).get("id", ""))
	if SheetTemplates.is_builtin(id):
		return I18n.t("Built-in templates cannot be replaced; give your template its own id.")
	return ""


## Install (or replace) a template. opts: {origin: "file" | "package", package_id, preview: PackedByteArray,
## preview_ext: "png" | "webp" | "svg", rules: rules package data (bundled), rules_origin: "package:<id>" | "file"}.
## -> {ok, id, error (translated), rules_error (translated; the template is installed even when its bundled rule set
## is refused)}
static func install_data(template: Variant, opts: Dictionary = {}) -> Dictionary:
	var err := "" if template is Dictionary else I18n.t("The sheet template is invalid: %s") % I18n.t("The template is not a JSON object.")
	if err.is_empty():
		err = error_of(template)
	if not err.is_empty():
		return {"ok": false, "id": "", "error": err, "rules_error": ""}
	var t: Dictionary = (template as Dictionary).duplicate(true)
	var id := str(t["id"])
	var origin := "package" if str(opts.get("origin", "file")) == "package" else "file"
	var rec := {"template": t, "origin": origin, "package_id": str(opts.get("package_id", "")) if origin == "package" else "", "preview": ""}
	# the preview: next to the file, only a picture that decodes (SheetTemplate.check_media)
	var pv: Variant = opts.get("preview")
	var ext := str(opts.get("preview_ext", "png")).to_lower()
	var pv_name := ""
	if pv is PackedByteArray and not (pv as PackedByteArray).is_empty() and ext in ["png", "webp", "svg"]:
		pv_name = "%s-preview.%s" % [id, ext]
		if SheetTemplate.check_media("media/" + pv_name, pv).is_empty():
			rec["preview"] = pv_name
		else:
			pv_name = ""
	# a bundled rule set first (the template may need it); refused ids do not stop the template
	var rules_error := ""
	if opts.get("rules") is Dictionary and not (opts["rules"] as Dictionary).is_empty():
		var rorigin := str(opts.get("rules_origin", "file"))
		var rid := str((opts["rules"] as Dictionary).get("id", ""))
		if rid in RuleSets.OFFICIAL and not rorigin.begins_with("package:"):
			rorigin = "package:" + rorigin           # only an official package may bring the official ids
		var rr := RuleSets.install_data(opts["rules"], rorigin)
		if not bool(rr.get("ok", false)):
			rules_error = str(rr.get("error", ""))
	if not pv_name.is_empty() and not _write_atomic(dir().path_join(pv_name), pv):
		return {"ok": false, "id": id, "error": I18n.t("The file could not be written."), "rules_error": rules_error}
	if not _write_atomic(path_of(id), JSON.stringify(rec, "\t", false).to_utf8_buffer()):
		return {"ok": false, "id": id, "error": I18n.t("The file could not be written."), "rules_error": rules_error}
	_drop_old_previews(id, pv_name)
	SheetTemplates.refresh()
	return {"ok": true, "id": id, "error": "", "rules_error": rules_error}


## Install a plain .json template file (a bare template, or the workspace wrapper {template, preview?}) as origin "file".
## A rule set inside a wrapper is installed too, unless it uses an official id. -> install_data result
static func install_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "id": "", "error": I18n.t("The file could not be read."), "rules_error": ""}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"ok": false, "id": "", "error": I18n.t("The file could not be read."), "rules_error": ""}
	var size := int(f.get_length())
	f.close()
	if size > SheetTemplate.MAX_BYTES + 4096 + RulesSchema.MAX_BYTES:
		return {"ok": false, "id": "", "error": I18n.t("The sheet template is invalid: %s") % I18n.t("The template is too large (at most 512 KB)."), "rules_error": ""}
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(path)) != OK or not (j.data is Dictionary):
		return {"ok": false, "id": "", "error": I18n.t("The file is not valid JSON."), "rules_error": ""}
	var d: Dictionary = j.data
	if str(d.get("format", "")) != SheetTemplate.FORMAT and d.get("template") is Dictionary:
		var opts := {"origin": "file"}
		if d.get("rules") is Dictionary and not str((d["rules"] as Dictionary).get("id", "")) in RuleSets.OFFICIAL:
			opts["rules"] = d["rules"]
		return install_data(d["template"], opts)
	return install_data(d, {"origin": "file"})


## Remove an installed template (its preview too). Characters keep their template id and show the built-in of their
## rules until it is installed again. -> false when it was not installed.
static func remove(id: String) -> bool:
	if not is_installed(id):
		return false
	Store.forget_pending(path_of(id))
	var ok := DirAccess.remove_absolute(path_of(id)) == OK
	_drop_old_previews(id, "")
	SheetTemplates.refresh()
	return ok


## Characters of the workspace whose sheet uses the template: [{id, name}] by name.
static func users_of(id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Dictionary in Campaigns.list_characters():
		var sh: Variant = c.get("sheet")
		if sh is Dictionary and str((sh as Dictionary).get("template", "")) == id:
			out.append({"id": str(c["id"]), "name": str(c.get("name", ""))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


## A built-in (or installed) template as a starting point for an own one: <workspace>/sheets/<id>-copy.json (then
## -copy-2 …) with the new id and "(copy)" in the title. -> install_data result
static func duplicate_template(id: String) -> Dictionary:
	var src := SheetTemplates.builtin_data(id) if SheetTemplates.is_builtin(id) else _raw_template(id)
	if src.is_empty():
		return {"ok": false, "id": "", "error": I18n.t("The template was not found."), "rules_error": ""}
	var base := (id + "-copy").left(40)
	var nid := base
	var n := 2
	while SheetTemplates.get_template(nid) != null or FileAccess.file_exists(path_of(nid)):
		nid = "%s-%d" % [base, n]
		n += 1
	src["id"] = nid
	var title: Variant = src.get("title", id)
	if title is Dictionary:
		var t2 := {}
		for lang: Variant in title:
			t2[lang] = "%s (%s)" % [str(title[lang]), I18n.t("copy##sheet")]
		src["title"] = t2
	else:
		src["title"] = "%s (%s)" % [str(title), I18n.t("copy##sheet")]
	src.erase("preview")
	return install_data(src, {"origin": "file"})


## Export a template as a .timp package (the build dialog does the same with its own details). -> Packages.build result
static func export_template(id: String, path: String, info: Dictionary = {}) -> Dictionary:
	var i := info.duplicate()
	if str(i.get("title", "")).is_empty():
		var t := SheetTemplates.get_template(id)
		i["title"] = t.title() if t != null else id
	return Packages.build(path, i, [["sheets", id]])


## The package entry data of an installed template ({} = not installed): {title, data: {template, rules?, preview},
## preview_rel, preview_bytes}. The rule set of the template is bundled when it is installed and NOT official.
static func export_data(id: String) -> Dictionary:
	if not is_installed(id):
		return {}
	var raw := _read(path_of(id))
	var t: Dictionary = raw["template"] if raw.get("template") is Dictionary else raw
	if t.is_empty():
		return {}
	var tmpl := SheetTemplates.get_template(id)
	var out := {"title": tmpl.title() if tmpl != null else id, "preview_rel": "", "preview_bytes": PackedByteArray()}
	var data := {"template": t.duplicate(true), "preview": ""}
	var pv := str(raw.get("preview", "")) if raw.get("preview") is String else ""
	if not pv.is_empty() and Store.safe_filename(pv) == pv and FileAccess.file_exists(dir().path_join(pv)):
		var rel := "media/sheet-%s.%s" % [id, pv.get_extension().to_lower()]
		if SheetTemplate.media_path_ok(rel):
			data["preview"] = rel
			out["preview_rel"] = rel
			out["preview_bytes"] = FileAccess.get_file_as_bytes(dir().path_join(pv))
	var rules := str(t.get("rules", ""))
	if not rules.is_empty() and not rules in RuleSets.OFFICIAL and RuleSets.is_installed(rules):
		var rd := _read(RuleSets.dir().path_join(rules + ".json"))
		rd.erase(RuleSets.INSTALLED_KEY)
		if not rd.is_empty():
			data["rules"] = rd
	out["data"] = data
	return out


## Install a template entry of a package (PkgAreas import / update). entry data: {template, rules?, preview}; files: the
## package files (for the preview). -> install_data result
static func install_entry(data: Dictionary, files: Dictionary, pkg_id: String) -> Dictionary:
	var opts := {"origin": "package", "package_id": pkg_id, "rules_origin": "package:" + pkg_id}
	if data.get("rules") is Dictionary:
		opts["rules"] = data["rules"]
	var pv := str(data.get("preview", "")) if data.get("preview") is String else ""
	if not pv.is_empty() and SheetTemplate.media_path_ok(pv) and files.get(pv) is PackedByteArray:
		opts["preview"] = files[pv]
		opts["preview_ext"] = pv.get_extension().to_lower()
	return install_data(data.get("template"), opts)


## The template of an installed file as it is on disk ({} = none).
static func _raw_template(id: String) -> Dictionary:
	if not is_installed(id):
		return {}
	var raw := _read(path_of(id))
	return (raw["template"] as Dictionary).duplicate(true) if raw.get("template") is Dictionary else raw


static func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(path)) != OK or not (j.data is Dictionary):
		return {}
	return j.data


## Temporary file next to the target, then rename: the old file stays until the new one is complete.
static func _write_atomic(path: String, bytes: PackedByteArray) -> bool:
	if path.is_empty():
		return false
	Store.ensure_dir(path.get_base_dir())
	var tmp := path + ".part"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	var ok := f.store_buffer(bytes)
	f.flush()
	ok = ok and f.get_error() == OK
	f.close()
	if ok:
		ok = FileAccess.get_file_as_bytes(tmp).size() == bytes.size()
	if not ok or fail_before_rename:
		if not fail_before_rename:
			DirAccess.remove_absolute(tmp)
		return false
	if Store._replace(tmp, path):              # rename over the old file (atomic; Store's fallback keeps the old one)
		return true
	DirAccess.remove_absolute(tmp)
	return false


## Remove preview files of a template other than `keep` (also left-over temporary files of the id).
static func _drop_old_previews(id: String, keep: String) -> void:
	for ext: String in ["png", "webp", "svg"]:
		var fn := "%s-preview.%s" % [id, ext]
		if fn != keep and FileAccess.file_exists(dir().path_join(fn)):
			DirAccess.remove_absolute(dir().path_join(fn))
	for fn: String in ["%s.json.part" % id]:
		if FileAccess.file_exists(dir().path_join(fn)) and not fail_before_rename:
			DirAccess.remove_absolute(dir().path_join(fn))
