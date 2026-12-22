class_name PkgTemplates
extends RefCounted
## Wiki templates in packages (plan docs/PLAN-wiki-merge.md §6.3): the area "templates". One entry per template of a world
## that is the GM's own or differs from the standard one; world and wiki packages take the templates of their pages along.
##
## Item and local ids: "<world id>/<template key>". Entry data: {template (resolved, as WikiTpl.get_tpl gives it),
## category (label of its category), on}.
## Import into the package's target world: a template the world has the same way is reused; a standard template the world
## has not changed takes the package's version; otherwise the package's template comes as a new one beside the world's
## ("both"). Pages of the package that use a template follow its key there (im.remap "tpl:<key>").
## A select field whose source is a smart folder takes the folder along (WikiSmart.export_def in the source, with the names
## of the pages and campaigns its rules name; on import a folder like it in the target world, or a copy, its category
## carried along when the world lacks it: WikiSmart.carry_sources). The pages and campaigns the rules name follow the ids
## this package gave them there (this import's im.remap "page:" / "campaign:", earlier imports' marks), else their names;
## values whose page or campaign the package still brings wait for finish() (PkgWorld.finish, after all entries), which
## also tells the GM what has no match (a toast; WikiSmart.report_text). A place template of an older package (its
## "population" still a text field) comes in with the number field and the note (WikiMigrate.upgrade_fields).

const AREA := "templates"
## Meta of the import (PkgAreas.Import) with what carry_sources did, for finish().
const CARRY_META := "smart_carry"


static func split(id: String) -> Array:
	var i := id.find("/")
	return [id.left(i), id.substr(i + 1)] if i > 0 else ["", id]


## The templates worth sharing: own ones and changed standard ones.
static func items() -> Array:
	var out: Array = []
	for w: Dictionary in Wiki.worlds():
		var wid := str(w["id"])
		for key: String in WikiTpl.keys(wid):
			var t := WikiTpl.get_tpl(wid, key)
			if not WikiTpl.is_own(wid, key) and not bool(t.get("modified", false)):
				continue
			out.append({"id": "%s/%s" % [wid, key], "title": I18n.t(str(t["label"])),
				"sub": "%s · %s" % [w["name"], I18n.t("Own template") if WikiTpl.is_own(wid, key) else I18n.t("Changed standard template")]})
	return out


## Whether a page's template should travel with it (own or changed).
static func worth(wid: String, key: String) -> bool:
	return WikiTpl.is_own(wid, key) or bool(WikiTpl.get_tpl(wid, key).get("modified", false))


static func export_entry(id: String, _ex: PkgAreas.Export) -> Dictionary:
	var p := split(id)
	var t := WikiTpl.get_tpl(str(p[0]), str(p[1]))
	if t.is_empty():
		return {}
	var cat := ""
	for c: Dictionary in WikiTpl.categories(str(p[0])):
		if (c.get("templates", []) as Array).has(str(p[1])):
			cat = str(c.get("label", ""))
	var clean := t.duplicate(true)
	clean.erase("modified")
	for f: Variant in (clean.get("fields") if clean.get("fields") is Array else []):
		for s: Variant in ((f as Dictionary).get("sources", []) if f is Dictionary and (f as Dictionary).get("sources") is Array else []):
			if s is Dictionary and str((s as Dictionary).get("kind", "")) == "smart":
				var def := WikiSmart.export_def(str(p[0]), str((s as Dictionary).get("folder", "")))
				if not def.is_empty():
					s[WikiSmart.SOURCE_DEF] = def
	return {"area": AREA, "id": id, "title": I18n.t(str(t["label"])),
		"data": {"template": clean, "category": cat, "on": WikiTpl.is_on(str(p[0]), str(p[1]))}}


## "<world>/<key>" of the template an earlier import of this entry made ("" = none).
static func existing(pkg_id: String, entry_id: String) -> String:
	var mark := "%s:%s" % [pkg_id, entry_id]
	for w: Dictionary in Wiki.worlds():
		var made: Variant = w.get("tpl_packages", {})
		if made is Dictionary and (made as Dictionary).has(mark) and WikiTpl.exists(str(w["id"]), str(made[mark])):
			return "%s/%s" % [w["id"], made[mark]]
	return ""


static func _remember(wid: String, im: PkgAreas.Import, eid: String, key: String) -> void:
	var w := Wiki.get_world(wid)
	if w.is_empty() or str(im.manifest.get("id", "")).is_empty():
		return
	if not (w.get("tpl_packages") is Dictionary):
		w["tpl_packages"] = {}
	w["tpl_packages"]["%s:%s" % [im.manifest["id"], eid]] = key
	Wiki.save_world(w)


## -> the template key in the target world ("" = not made).
static func import_entry(eid: String, d: Dictionary, im: PkgAreas.Import) -> String:
	var wid := PkgWorld._world(im)
	var t: Dictionary = (d.get("template", {}) as Dictionary).duplicate(true) if d.get("template") is Dictionary else {}
	if wid.is_empty() or t.is_empty():
		return ""
	var key := WikiTpl.safe_key(str(t.get("key", split(eid)[1])))
	t["key"] = key
	_prepare(t, d, wid, im)
	var mode := "both"
	if WikiTpl.exists(wid, key):
		var have := WikiTpl.get_tpl(wid, key)
		have.erase("modified")
		if _same(have, t):
			im.remap["tpl:" + key] = key
			_remember(wid, im, eid, key)
			return "%s/%s" % [wid, key]
		if WikiTplStd.has(key) and not WikiTpl.is_own(wid, key) and not bool(WikiTpl.get_tpl(wid, key).get("modified", false)):
			mode = "replace"
	var new_key := WikiTpl.put(wid, t, mode)
	if new_key.is_empty():
		return ""
	if not str(d.get("category", "")).is_empty() and WikiTpl.is_own(wid, new_key):
		var cat_id := ""
		for c: Dictionary in WikiTpl.categories(wid):
			if I18n.t(str(c.get("label", ""))) == I18n.t(str(d.get("category", ""))):
				cat_id = str(c["id"])
		if cat_id.is_empty() and not str(d.get("category", "")).is_empty():
			cat_id = WikiTpl.add_category(wid, str(d["category"]))
		if not cat_id.is_empty():
			WikiTpl.set_category(wid, new_key, cat_id)
	WikiTpl.set_on(wid, new_key, bool(d.get("on", true)))
	im.remap["tpl:" + key] = new_key
	_remember(wid, im, eid, new_key)
	return "%s/%s" % [wid, new_key]


static func update_entry(eid: String, d: Dictionary, im: PkgAreas.Import, local_id: String) -> bool:
	var p := split(local_id)
	var t: Dictionary = (d.get("template", {}) as Dictionary).duplicate(true) if d.get("template") is Dictionary else {}
	if t.is_empty() or not WikiTpl.exists(str(p[0]), str(p[1])):
		return false
	t["key"] = str(p[1])
	_prepare(t, d, str(p[0]), im)
	WikiTpl.put(str(p[0]), t, "replace")
	im.remap["tpl:" + WikiTpl.safe_key(str((d["template"] as Dictionary).get("key", split(eid)[1])))] = str(p[1])
	return true


## A package's template before it goes into world wid (changed in place): a place template (WikiTplStd.PLACES, flagged
## "place" or of the category "Places") gets population as a number field with the note after it; smart folder sources
## point to a folder of wid (WikiSmart.carry_sources with what the import knows of the package's ids: _ids; what it did
## is kept on im for finish()).
static func _prepare(t: Dictionary, d: Dictionary, wid: String, im: PkgAreas.Import = null) -> void:
	var in_places := false
	for c: Array in WikiTplStd.CATEGORIES:
		if str(c[0]) == "places" and not str(d.get("category", "")).is_empty():
			in_places = I18n.t(str(d["category"])) == I18n.t(str(c[1]))
	if t.get("fields") is Array and (WikiTplStd.PLACES.has(str(t.get("key", ""))) or bool(t.get("place", false)) or in_places):
		WikiMigrate.upgrade_fields(t["fields"], t.get("retired", []) if t.get("retired") is Array else [])
	if not _has_smart(t):
		return
	var report: Array = im.get_meta(CARRY_META, []) if im != null else []
	WikiSmart.carry_sources(t, "", wid, report, _ids(im, wid, true) if im != null else {})
	if im != null and not report.is_empty():
		im.set_meta(CARRY_META, report)


static func _has_smart(t: Dictionary) -> bool:
	for f: Variant in (t.get("fields") if t.get("fields") is Array else []):
		if f is Dictionary and (f as Dictionary).get("sources") is Array:
			for s: Variant in f["sources"]:
				if s is Dictionary and str((s as Dictionary).get("kind", "")) == "smart":
					return true
	return false


## What the import knows of the new ids of the package's pages, campaigns and templates in world wid: {page: {old id: new
## id}, campaign: {…}, tpl: {old key: new key}} — from this import (im.remap "page:" / "campaign:" / "tpl:") and from
## earlier imports of the same package (pages marked "dmc_pkg", campaigns' "package", the world's "tpl_packages").
## waiting: also later = {id: true} of the pages and campaigns the package holds that have no id here yet (this import
## still brings them; their smart folder values wait for finish()).
static func _ids(im: PkgAreas.Import, wid: String, waiting: bool = false) -> Dictionary:
	var page := {}
	var camp := {}
	var tpl := {}
	for k: Variant in im.remap:
		var s := str(k)
		if s.begins_with("page:"):
			page[s.substr(5)] = str(im.remap[k])
		elif s.begins_with("campaign:"):
			camp[s.substr(9)] = str(im.remap[k])
		elif s.begins_with("tpl:"):
			tpl[s.substr(4)] = str(im.remap[k])
	var pkg := str(im.manifest.get("id", ""))
	if not pkg.is_empty():
		var mark := pkg + ":"
		for p: Dictionary in Wiki.pages(wid):
			var ex: Dictionary = p.get("extra", {}) if p.get("extra") is Dictionary else {}
			var m := str(ex.get("dmc_pkg", ""))
			if m.begins_with(mark) and not page.has(m.substr(mark.length())):
				page[m.substr(mark.length())] = str(p["id"])
		for c: Dictionary in Wiki.campaigns_of(wid):
			var pv: Dictionary = c.get("package", {}) if c.get("package") is Dictionary else {}
			if str(pv.get("id", "")) == pkg and not str(pv.get("entry", "")).is_empty() and not camp.has(str(pv["entry"])):
				camp[str(pv["entry"])] = str(c["id"])
		var made: Variant = Wiki.get_world(wid).get("tpl_packages", {})
		if made is Dictionary:
			for k: Variant in made:
				if str(k).begins_with(mark):
					var old := str(split(str(k).substr(mark.length()))[1])
					if not tpl.has(old):
						tpl[old] = str(made[k])
	var out := {"page": page, "campaign": camp, "tpl": tpl}
	if waiting:
		var later := {}
		for e: Variant in (im.manifest["entries"] if im.manifest.get("entries") is Array else []):
			if e is Dictionary and str((e as Dictionary).get("area", "")) in ["pages", "campaign"]:
				var id := str((e as Dictionary).get("id", ""))
				if not id.is_empty() and not page.has(id) and not camp.has(id):
					later[id] = true
		out["later"] = later
	return out


## After all entries of an import (PkgWorld.finish): the smart folders this import carried take the ids of the pages and
## campaigns it made (values that waited, WikiSmart.settle), else names; the GM hears what still has no match.
static func finish(im: PkgAreas.Import) -> void:
	if im == null or not im.has_meta(CARRY_META):
		return
	var report: Array = im.get_meta(CARRY_META)
	im.remove_meta(CARRY_META)
	var worlds := {}
	for e: Variant in report:
		if e is Dictionary:
			worlds[str((e as Dictionary).get("world", ""))] = true
	for wid: String in worlds:
		WikiSmart.settle(report.filter(func(e: Variant) -> bool: return e is Dictionary and str((e as Dictionary).get("world", "")) == wid), _ids(im, wid))
	var text := WikiSmart.report_text(report)
	if not text.is_empty():
		App.toast(text, "warning")


static func _same(a: Dictionary, b: Dictionary) -> bool:
	var x := WikiTpl.sanitize(a.duplicate(true))
	var y := WikiTpl.sanitize(b.duplicate(true))
	for k: String in ["builtin", "retired", "modified"]:
		x.erase(k)
		y.erase(k)
	return JSON.stringify(x, "", true) == JSON.stringify(y, "", true)
