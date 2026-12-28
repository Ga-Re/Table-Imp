class_name CompArtBulk
extends RefCounted
## Assign many pictures at once: a folder of picture files is matched to compendium entries by file name
## ("goblin.webp" → Goblin, "ancient red dragon token.png" → the token picture of Ancient Red Dragon), shown as a check
## list, and only what stays ticked is imported into the Library and assigned (CompArt).
##
##   CompArtBulk.open(owner, type, target)          pick a folder, then the check list (type "" = every type)
##   CompArtBulk.files(dir) -> PackedStringArray     picture files of a folder and its subfolders
##   CompArtBulk.plan(paths, types, world, skip_done) -> {matches: [{path, id, name, type, field}], unmatched: [path]}
##   CompArtBulk.apply(matches, target, all_names) -> int       number of pictures assigned (blocks: tests, a few files)
##   await CompArtBulk.run(owner, matches, target, all_names) -> int     the same in the background, with progress and Cancel
##
## Matching: the file name without extension, lower case, "_" "-" "." as spaces, a trailing number and the words
## "token" / "portrait" / "icon" / "art" dropped, must equal an entry's name or English name; a name that itself ends in a
## number or such a word ("Handaxe (+1)", "Bolts (20)") matches as written first. A folder named like an entry type
## ("monster/", "magic_item/") says which type its files mean (Shield the item or the magic item). Monsters: a file with the
## word "token" becomes the token picture, any other the portrait. Conditions (rule ones and own ones) get their
## Compendium picture (field "cond_picture", kept in the condition catalogue; their pictures on tokens are set in the
## condition manager) – unless the file name ends in "badge" / "symbol" (small symbol at the token's edge), "aura" (aura
## below it) or "effect" (over it): that file becomes the symbol (field "cond_badge") or the effect on tokens (field "cond_art", with that placement). A
## condition has ONE picture on tokens, so one that has an aura already keeps it ("Leave entries that already have …").
## One file per entry and field; the first file wins.

const FIELD_WORDS := ["token", "portrait", "icon", "art", "badge", "symbol", "aura", "effect"]
## Last word of a condition's file -> [field, placement of the effect]
const COND_WORDS := {"badge": ["cond_badge", "badge"], "symbol": ["cond_badge", "badge"], "aura": ["cond_art", "under"], "effect": ["cond_art", "over"]}
const MAX_DEPTH := 4


## Lower case, separators as spaces, single spaces.
static func norm(text: String) -> String:
	var t := text.to_lower()
	for c: String in ["_", "-", ".", "’", "'", "(", ")", ",", "/", ":"]:
		t = t.replace(c, " ")
	return " ".join(t.split(" ", false))


## {key: normalised entry name, token: the name says "token"} of a picture file.
static func parse_name(path: String) -> Dictionary:
	var words := Array(norm(path.get_file().get_basename()).split(" ", false))
	var token := words.has("token")
	var last := str(words[-1]) if words.size() > 1 else ""
	return {"key": _strip(words), "token": token, "cond": COND_WORDS.get(last, ["cond_picture", ""])}


## The name as written, only a trailing "token" / "portrait" dropped ("handaxe +1 token" → "handaxe +1").
static func full_key(path: String) -> String:
	var words := Array(norm(path.get_file().get_basename()).split(" ", false))
	if words.size() > 1 and (["token", "portrait"].has(str(words[-1])) or COND_WORDS.has(str(words[-1]))):
		words.pop_back()
	return " ".join(PackedStringArray(words))


static func _strip(words: Array) -> String:
	while not words.is_empty() and (str(words[-1]).is_valid_int() or FIELD_WORDS.has(str(words[-1]))):
		words.pop_back()
	while words.size() > 1 and FIELD_WORDS.has(str(words[0])):
		words.pop_front()
	return " ".join(PackedStringArray(words))


## Picture files of a folder and its subfolders, sorted.
static func files(dir: String, depth := 0) -> PackedStringArray:
	var out := PackedStringArray()
	var d := DirAccess.open(dir)
	if d == null:
		return out
	for f in d.get_files():
		if not f.begins_with(".") and LibImport.IMAGE_EXTS.has(f.get_extension().to_lower()):
			out.append(dir.path_join(f))
	if depth < MAX_DEPTH:
		for sub in d.get_directories():
			if not sub.begins_with("."):
				out.append_array(files(dir.path_join(sub), depth + 1))
	out.sort()
	return out


## Which file goes to which entry. types [] = every type; world = whose pictures count as "has one already" ("-" =
## global); skip_done = entries that have a picture (in that field) are left alone.
static func plan(paths: Array, types: Array = [], world := "-", skip_done := true) -> Dictionary:
	var index := {}                       # normalised name -> row (first of its name)
	var all_rows: Array = Compendium.search("", types, 0, {"all": true})
	if types.is_empty() or types.has("condition"):
		all_rows.append_array(CompConditions.rows(world))      # own conditions and rule ones no source describes
	for row: Dictionary in all_rows:
		if str(row["type"]) == "condition" and _cond_key(row).is_empty():
			continue
		for n: String in [norm(str(row["name"])), norm(str(row.get("name_en", row["name"])))]:
			if n.is_empty():
				continue
			if not index.has(n):
				index[n] = row
			if not index.has(str(row["type"]) + "|" + n):
				index[str(row["type"]) + "|" + n] = row
	var matches: Array = []
	var unmatched: Array = []
	var taken := {}
	var layers := CompArt.layers(world)
	for p: Variant in paths:
		var path := str(p)
		var parsed := parse_name(path)
		var folder := path.get_base_dir().get_file().to_lower() + "|"      # a folder named like a type picks that type
		var row: Dictionary = {}
		for k: String in [folder + full_key(path), folder + str(parsed["key"]), full_key(path), str(parsed["key"])]:
			if index.has(k):
				row = index[k]
				break
		if row.is_empty():
			unmatched.append(path)
			continue
		if str(row["type"]) == "condition":
			var key := _cond_key(row)
			var cfield := str(parsed["cond"][0])
			var cslot := "cond#%s#%s" % [key, cfield]
			if taken.has(cslot) or (skip_done and not _cond_asset(key, cfield, world).is_empty()):
				continue
			taken[cslot] = true
			matches.append({"path": path, "id": str(row["id"]), "name": str(row["name"]), "type": "condition", "field": cfield, "key": key, "placement": str(parsed["cond"][1])})
			continue
		var field := "asset_id"
		if str(row["type"]) == "monster":
			field = "token_asset" if bool(parsed["token"]) else "portrait_asset"
		var slot := CompArt.name_key(row) + "#" + field
		if taken.has(slot):
			continue
		if skip_done and not str(CompArt.art_of_row(row, world, false, layers).get(field, "")).is_empty():
			continue
		taken[slot] = true
		matches.append({"path": path, "id": str(row["id"]), "name": str(row["name"]), "type": str(row["type"]), "field": field})
	return {"matches": matches, "unmatched": unmatched}


## The picture a condition has in a field ("" = none).
static func _cond_asset(key: String, field: String, world: String) -> String:
	if field == "cond_picture":
		return Conditions.picture_of(key, world)
	var d := Conditions.def(key, world)
	return Conditions.badge_asset(d) if field == "cond_badge" else Conditions.effect_asset(d)


## The catalogue key of a condition row: a pseudo row carries it, a source entry is matched by its English name.
static func _cond_key(row: Dictionary) -> String:
	return str(row["cond_key"]) if row.has("cond_key") else CompConditions.key_for_row(row)


## Import the files into the Library and assign them. all_names = for every entry of the name (default of the dialog).
static func apply(matches: Array, target := "", all_names := true) -> int:
	var ids := {}                         # path -> library item id
	for m: Variant in matches:
		if m is Dictionary:
			var it := Library.import_file(str(m["path"]), {"category": _category(m)})
			if not it.is_empty():
				ids[str(m["path"])] = str(it["id"])
	return assign(matches, ids, target, all_names)


static func _category(m: Dictionary) -> String:
	var field := str(m["field"])
	return "token" if field == "token_asset" else ("portrait" if field == "portrait_asset" else CompArtBar._category_for(str(m["type"])))


## Assigns pictures that are in the Library: ids = {path: item id}; matches without one are left out.
static func assign(matches: Array, ids: Dictionary, target := "", all_names := true) -> int:
	var n := 0
	var arts: Array = []
	for m: Variant in matches:
		var id := str(ids.get(str((m as Dictionary)["path"]), "")) if m is Dictionary else ""
		if id.is_empty() or str(Library.get_item(id).get("kind", "")) != "image":
			continue
		var field := str(m["field"])
		if not field.begins_with("cond_"):
			arts.append([str(m["id"]), {field: id}])
		elif target.is_empty() or not Wiki.get_world(target).is_empty():
			# a condition's pictures live in the condition catalogue (global or the world)
			var patch := {"picture": {"asset_id": id}}
			if field == "cond_badge":
				patch = {"badge": {"asset_id": id}}
			elif field == "cond_art":
				patch = {"art": {"asset_id": id, "placement": str(m.get("placement", "under"))}}
			ConditionStore.set_def(target, str(m["key"]), patch)
			n += 1
	return n + (CompArt.set_many(arts, target, all_names) if not arts.is_empty() else 0)


## Files per background import: Cancel works between two of them.
const CHUNK := 10
static var _requests := 0


## apply() without blocking: the Library imports on a worker, a window shows the progress (for more than CHUNK files) and
## can cancel. All pictures are assigned at the end in one go – after Cancel those that were imported until then.
## -1 = the workspace was changed meanwhile or the library refused the files: nothing is assigned.
static func run(owner: Node, matches: Array, target := "", all_names := true) -> int:
	var by_category := {}
	for m: Dictionary in matches:
		(by_category.get_or_add(_category(m), []) as Array).append(str(m["path"]))
	var chunks: Array = []                # [category, paths]
	for cat: String in by_category:
		for at in range(0, (by_category[cat] as Array).size(), CHUNK):
			chunks.append([cat, PackedStringArray((by_category[cat] as Array).slice(at, at + CHUNK))])
	var state := {"cancel": false}
	var bar: ProgressBar = null
	var label: Label = null
	var d: AcceptDialog = null
	if matches.size() > CHUNK:
		label = UI.label(I18n.t("Importing … %d of %d") % [0, matches.size()])
		bar = ProgressBar.new()
		bar.max_value = matches.size()
		bar.show_percentage = false
		bar.custom_minimum_size = UI.sv(360, 8)
		d = UI.dialog(owner, I18n.t("Assign pictures from a folder"), UI.vbox([label, bar], 10), Callable(), I18n.t("Cancel"), 420.0)
		d.name = "ArtBulkProgress"
		var stop := func() -> void: state["cancel"] = true
		d.confirmed.connect(stop)
		d.canceled.connect(stop)
	var ws := App.workspace
	var ids := {}
	var done := 0
	for c: Array in chunks:
		if bool(state["cancel"]):
			break
		var r := await _import_chunk(c[1], str(c[0]), ws)
		if r.is_empty():
			if is_instance_valid(d):
				d.queue_free()
			return -1
		ids.merge(r["path_ids"])
		done += (c[1] as PackedStringArray).size()
		if is_instance_valid(d):
			bar.value = done
			label.text = I18n.t("Importing … %d of %d") % [done, matches.size()]
	if is_instance_valid(d):
		d.queue_free()
	return assign(matches, ids, target, all_names)


## One background import: its result, {} when it will never come (another workspace, quitting, read-only library).
static func _import_chunk(paths: PackedStringArray, category: String, ws: String) -> Dictionary:
	_requests += 1
	var rid := "comp-art-%d" % _requests
	var box := {}
	var got := func(res: Dictionary) -> void:
		if str(res.get("request_id", "")) == rid:
			box["r"] = res
	Library.import_finished.connect(got)
	Library.import_paths(paths, {"category": category, "silent": true, "request_id": rid})
	if not Library.broken_collections().has("local"):      # read-only: nothing comes (import_paths said so)
		while not box.has("r") and App.workspace == ws and not Store.quitting():
			await (Engine.get_main_loop() as SceneTree).process_frame
	Library.import_finished.disconnect(got)
	return box.get("r", {}) if App.workspace == ws else {}


## Pick a folder, then show the check list.
static func open(owner: Node, type := "", target := "") -> void:
	UI.pick_file(owner, func(dir: String) -> void:
		if is_instance_valid(owner):
			show_plan(owner, dir, type, target), "dir", [], I18n.t("Folder with pictures"))


## The check list for a folder. Returns the dialog (null when the folder has no pictures).
static func show_plan(owner: Node, dir: String, type := "", target := "") -> AcceptDialog:
	var paths := files(dir)
	if paths.is_empty():
		App.toast(I18n.t("This folder contains no pictures."), "warning")
		return null
	var state := {"skip": true, "all": true, "plan": {}, "boxes": []}
	var list := UI.vbox([], 2)
	list.name = "Matches"
	var info := UI.muted("", true)
	info.name = "Info"
	info.custom_minimum_size.x = UI.s(520)
	var fill := func() -> void:
		UI.clear(list)
		(state["boxes"] as Array).clear()
		state["plan"] = plan(Array(paths), [] if type.is_empty() else [type], "-" if target.is_empty() else target, bool(state["skip"]))
		for m: Dictionary in state["plan"]["matches"]:
			var what := Compendium.type_label(str(m["type"]))
			if str(m["field"]) == "token_asset":
				what += " · " + I18n.t("Token picture")
			elif str(m["field"]) == "portrait_asset":
				what += " · " + I18n.t("Portrait")
			elif str(m["field"]) in ["cond_art", "cond_badge"]:
				what += " · " + I18n.t({"under": "Aura below", "badge": "Symbol at the edge"}.get(str(m.get("placement", "")), "Over the token"))
			var cb := UI.check("%s  →  %s  (%s)" % [str(m["path"]).get_file(), str(m["name"]), what], true)
			cb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			cb.clip_text = true
			cb.set_meta("match", m)
			(state["boxes"] as Array).append(cb)
			list.add_child(cb)
		var nm := (state["plan"]["matches"] as Array).size()
		var nu := (state["plan"]["unmatched"] as Array).size()
		info.text = I18n.t("%d of %d pictures match an entry. %d have no entry of that name.") % [nm, paths.size(), nu]
		if nu > 0:
			var names := PackedStringArray()
			for u: Variant in (state["plan"]["unmatched"] as Array).slice(0, 8):
				names.append(str(u).get_file())
			info.text += "\n" + I18n.t("Without a match: %s") % (", ".join(names) + (" …" if nu > 8 else ""))
	var skip := UI.check(I18n.t("Leave entries that already have a picture"), true, func(on: bool) -> void:
		state["skip"] = on
		fill.call())
	skip.name = "SkipDone"
	var all := UI.check(I18n.t("Apply to every entry of the same name (all sources and languages)"), true, func(on: bool) -> void: state["all"] = on)
	all.name = "AllNames"
	var scroll := UI.scroll(list)
	scroll.custom_minimum_size = UI.sv(540, 280)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	fill.call()
	var d := UI.dialog(owner, I18n.t("Assign pictures from a folder"), UI.vbox([info, scroll, skip, all], 8), func() -> void:
		var chosen: Array = []
		for cb: Variant in state["boxes"]:
			if is_instance_valid(cb) and (cb as CheckBox).button_pressed:
				chosen.append((cb as CheckBox).get_meta("match"))
		var n := await run(owner, chosen, target, bool(state["all"]))
		if n < 0:
			return
		App.toast((I18n.t("%d picture assigned.") if n == 1 else I18n.t("%d pictures assigned.")) % n, "success" if n > 0 else "info"), I18n.t("Assign"), 580.0, 0.0)
	d.name = "ArtBulk"
	return d
