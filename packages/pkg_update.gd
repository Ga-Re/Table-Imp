class_name PkgUpdate
extends RefCounted
## Updating an installed package with a newer version (wiki stage 8). Every installed entry remembers what it was in the
## package (hash_pkg) and what it was here right after the import (hash_local). With the new version each entry is:
##   update      unchanged here, changed in the package          → updated in place (silently, ticked)
##   same        unchanged on both sides                          → nothing
##   new         new in the package                               → made (ticked)
##   conflict    changed here AND in the package                  → keep (default) / take / both (yours stays, theirs as copy)
##   mine        changed here, not in the package                 → yours stays
##   copy_only   an adventure / world maps changed in the package → can only come as a copy (unticked)
##   gone        no longer in the package                         → stays here
##   deleted     you deleted it                                   → not made again unless ticked
const STATUSES := ["update", "new", "conflict", "copy_only", "deleted", "gone", "mine", "same"]
const IN_PLACE_NOT := ["campaign", "world_maps"]


## Is `pre` (an inspected package) a newer version of an installed one? {} = not installed.
static func installed_for(pre: Dictionary) -> Dictionary:
	return Packages.installed_of(str((pre.get("manifest", {}) as Dictionary).get("id", "")))


## [{status, area, entry (id), title, local, data (entry or {})}] for the update overview.
static func plan(pre: Dictionary) -> Array:
	var rec := installed_for(pre)
	var rows: Dictionary = {}
	for r: Dictionary in rec.get("entries", []):
		rows["%s|%s" % [r["area"], r["entry"]]] = r
	var out: Array = []
	var seen := {}
	for e: Dictionary in pre.get("entries", []):
		var key := "%s|%s" % [e["area"], e["id"]]
		seen[key] = true
		var r: Dictionary = rows.get(key, {})
		var row := {"area": str(e["area"]), "entry": str(e["id"]), "title": str(e["title"]), "data": e["data"], "local": str(r.get("local", ""))}
		if r.is_empty():
			row["status"] = "new"
		else:
			var now := PkgAreas.fingerprint(str(e["area"]), str(r["local"]))
			var pkg_changed := Packages.entry_hash(e["data"]) != str(r.get("hash_pkg", ""))
			var mine_changed := now != str(r.get("hash_local", ""))
			if now.is_empty():
				row["status"] = "deleted"
			elif pkg_changed and IN_PLACE_NOT.has(str(e["area"])):
				row["status"] = "copy_only"
			elif pkg_changed and mine_changed:
				row["status"] = "conflict"
			elif pkg_changed:
				row["status"] = "update"
			elif mine_changed:
				row["status"] = "mine"
			else:
				row["status"] = "same"
		out.append(row)
	for key: String in rows:
		if not seen.has(key):
			var r: Dictionary = rows[key]
			out.append({"status": "gone", "area": str(r["area"]), "entry": str(r["entry"]), "title": str(r.get("title", "")), "local": str(r["local"]), "data": {}})
	return out


## Carry out the update. choices: {entry id: "take" | "keep" | "both" (conflicts), true / false (new, update, deleted,
## copy_only: made or not)}; missing = the default (update / new: yes, conflict: keep, deleted / copy_only: no).
## -> {updated, made, copies, kept, failed}
static func apply(pre: Dictionary, rows: Array, choices: Dictionary = {}, opts: Dictionary = {}) -> Dictionary:
	return job(pre, rows, choices, opts).run()


## apply() in steps, one entry each (PkgJob).
static func job(pre: Dictionary, rows: Array, choices: Dictionary = {}, opts: Dictionary = {}) -> PkgJob:
	var rec := installed_for(pre)
	if not opts.has("conditions_target"):
		# review fix B: new conditions go where the installed ones are (global or that world), not always global
		opts = opts.duplicate()
		opts["conditions_target"] = PkgConditions.target_of_rows(rows + (rec.get("entries", []) as Array))
	var im := Packages.new_import(pre, opts)
	var out := PkgJob.new()
	out.files = im.files
	out.result = {"updated": 0, "made": 0, "copies": 0, "kept": 0, "failed": 0}
	var done: Array = []
	# entries that stay serve the others (the monster of an NPC, the map of a scene, the world)
	for r: Dictionary in rows:
		if not str(r.get("local", "")).is_empty() and str(r["status"]) != "deleted":
			Packages._reuse(im, str(r["area"]), str(r["entry"]), str(r["local"]))
	for area: String in Packages.ORDER:
		for r: Dictionary in rows:
			if str(r["area"]) == area:
				out.steps.append(_apply_row.bind(r, choices, im, out.result, done))
	out.closing.append(PkgWorld.finish.bind(im))
	for i in out.steps.size():
		out.closing.append(Packages._hash_row.bind(done, i))
	out.closing.append(func() -> void: Packages.record(pre, done, []))
	return out


static func _apply_row(r: Dictionary, choices: Dictionary, im: PkgAreas.Import, res: Dictionary, done: Array) -> void:
	var area := str(r["area"])
	var suffix := I18n.t("version %s") % str(im.manifest.get("version", ""))
	var eid := str(r["entry"])
	var entry: Dictionary = r["data"]              # the entry as in the package file {area, id, title, data}
	var pick: Variant = choices.get(eid)
	match str(r["status"]):
		"update":
			if pick == false:
				res["kept"] += 1
				return
			if PkgAreas.update_entry(entry, im, str(r["local"])):
				res["updated"] += 1
				done.append(_row(entry, str(r["local"])))
			else:
				res["failed"] += 1
		"new":
			if pick == false:
				return
			var id := PkgAreas.import_entry(entry, im)
			if id.is_empty():
				res["failed"] += 1
			else:
				res["made"] += 1
				done.append(_row(entry, id))
		"conflict":
			var how := str(pick) if pick is String else "keep"
			if how == "both" and PkgConditions.is_rule_entry(entry):
				how = "keep"          # review fix B: a rule condition exists once; a copy would overwrite yours
			if how == "take":
				if PkgAreas.update_entry(entry, im, str(r["local"])):
					res["updated"] += 1
					done.append(_row(entry, str(r["local"])))
				else:
					res["failed"] += 1
			elif how == "both":
				var id := PkgAreas.import_copy(entry, im, suffix)
				res["copies" if not id.is_empty() else "failed"] += 1
				var keep := _row(entry, str(r["local"]))             # yours stays the one of the package
				keep["hash_local"] = PkgAreas.fingerprint(area, str(r["local"]))
				done.append(keep)
			else:
				res["kept"] += 1
				var keep := _row(entry, str(r["local"]))             # asked once: the next update compares with this
				keep["hash_local"] = PkgAreas.fingerprint(area, str(r["local"]))
				done.append(keep)
		"copy_only", "deleted":
			if pick == true:
				var id := PkgAreas.import_copy(entry, im, suffix) if str(r["status"]) == "copy_only" else PkgAreas.import_entry(entry, im)
				if id.is_empty():
					res["failed"] += 1
				else:
					res["copies" if str(r["status"]) == "copy_only" else "made"] += 1
					if str(r["status"]) == "deleted":
						done.append(_row(entry, id))
		"mine":
			res["kept"] += 1
		"same":
			pass


static func _row(full: Dictionary, local: String) -> Dictionary:
	return {"area": str(full["area"]), "entry": str(full["id"]), "local": local, "title": str(full["title"]), "hash_pkg": Packages.entry_hash(full)}


static func label(status: String) -> String:
	return I18n.t({"update": "Updated (unchanged by you)", "new": "New in the package", "conflict": "Changed by you and in the package",
		"copy_only": "Changed in the package (only as a copy)", "deleted": "Deleted by you", "gone": "No longer in the package",
		"mine": "Changed only by you (stays)", "same": "Unchanged"}.get(status, status))
