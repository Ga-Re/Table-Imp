class_name EncounterTables
extends RefCounted
## Storage of the user's random encounter tables: one JSON file per table in
## <workspace>/enemies/tables/<id>.json (Model.encounter_table()). Pure static, headless-safe.
## Rolling lives in EncounterGen.roll_table().


static func tables_dir() -> String:
	return App.ws("enemies", "tables")


static func _path(id: String) -> String:
	return tables_dir().path_join(Store.safe_filename(id) + ".json")


## All tables, sorted by region, then name.
static func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for fn in Store.list_files(tables_dir(), "json"):
		var d: Variant = Store.read_json(tables_dir().path_join(fn))
		if d is Dictionary:
			out.append(_fill(d, fn.get_basename()))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var c := str(a["region"]).naturalnocasecmp_to(str(b["region"]))
		if c != 0:
			return c < 0
		return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


static func _fill(d: Dictionary, id_hint: String) -> Dictionary:
	var fallback := Model.encounter_table(str(d.get("name", "")))
	if not d.has("id"):
		d["id"] = id_hint
	Model.fill(d, fallback)
	var rows: Array = []
	for r: Variant in d.get("rows", []):
		if r is Dictionary:
			Model.fill(r, Model.encounter_table_row(str((r as Dictionary).get("kind", "enemies"))))
			r["weight"] = maxi(1, Store.i(r["weight"], 1))
			rows.append(r)
	d["rows"] = rows
	return d


static func get_table(id: String) -> Dictionary:
	var d: Variant = Store.read_json(_path(id))
	return _fill(d, id) if d is Dictionary else {}


static func save(table: Dictionary) -> void:
	Store.ensure_dir(tables_dir())
	table["updated"] = Store.now_iso()
	Store.write_json(_path(str(table["id"])), table)


static func create(name: String, region: String = "") -> Dictionary:
	var t := Model.encounter_table(name)
	t["region"] = region
	save(t)
	return t


static func delete(id: String) -> void:
	var p := _path(id)
	if FileAccess.file_exists(p):
		Store.trash(p)


static func duplicate_table(id: String) -> Dictionary:
	var t := get_table(id)
	if t.is_empty():
		return {}
	t["id"] = Store.new_id()
	t["name"] = I18n.t("%s (copy)") % str(t["name"])
	t["created"] = Store.now_iso()
	for r: Dictionary in t["rows"]:
		r["id"] = Store.new_id()
	save(t)
	return t


## A ready-made example table (created in the active UI language) so the editor is not empty:
## uses enemies of the pool when there are any, otherwise text events only.
static func create_example(pool: Array = []) -> Dictionary:
	var t := Model.encounter_table(I18n.t("Forest by night"))
	t["region"] = I18n.t("Forest")
	t["description"] = I18n.t("Roll once per hour of travel at night.")
	var rows: Array = []
	var nothing := Model.encounter_table_row("nothing")
	nothing["weight"] = 7
	nothing["text"] = I18n.t("Only the wind in the trees.")
	rows.append(nothing)
	var event := Model.encounter_table_row("text")
	event["weight"] = 4
	event["text"] = I18n.t("An owl screeches. Something large moves away through the undergrowth.")
	rows.append(event)
	var cheap: Array = []
	for r: Variant in pool:
		if r is Dictionary and float(r.get("cr_num", -1.0)) >= 0.0 and float(r["cr_num"]) <= 1.0:
			cheap.append(r)
	# forest dwellers first, then beasts, then the rest (by name)
	var rank := func(r: Dictionary) -> int:
		if (r.get("envs", []) as Array).has("forest"):
			return 0
		return 1 if str(r.get("type", "")) == "beast" else 2
	cheap.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ra: int = rank.call(a)
		var rb: int = rank.call(b)
		if ra != rb:
			return ra < rb
		return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	var qtys := ["1d4+1", "1d6", "2", "1"]
	var weights := [4, 2, 1, 1]
	for i in mini(cheap.size(), 4):
		var row := Model.encounter_table_row("enemies")
		row["weight"] = weights[i]
		row["enemies"] = [{"ref": cheap[i]["ref"], "name": cheap[i]["name"], "qty": qtys[i]}]
		rows.append(row)
	if cheap.is_empty():
		var tracks := Model.encounter_table_row("text")
		tracks["weight"] = 4
		tracks["text"] = I18n.t("Fresh tracks cross the path.")
		rows.append(tracks)
	var camp := Model.encounter_table_row("text")
	var used := 0
	for r: Dictionary in rows:
		used += int(r["weight"])
	camp["weight"] = maxi(1, 20 - used)   # a d20 table
	camp["text"] = I18n.t("A dying campfire, abandoned in a hurry.")
	rows.append(camp)
	t["rows"] = rows
	save(t)
	return t
