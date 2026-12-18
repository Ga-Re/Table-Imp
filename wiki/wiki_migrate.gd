class_name WikiMigrate
extends RefCounted
## Moving a workspace to worlds (December 2026), automatically at app start (run()), once per step, after a backup.
##   step 1: every campaign gets a world of its own (named after it, with its currency, units and calendar).
##   step 2: the maps, places, regions and routes of every campaign move into its world (Atlas); the campaign keeps
##           party, journeys and what its players know.
##   step 3: every place of a map and every NPC becomes a wiki page (Atlas, NpcStore, WikiNpc); an NPC put at a place
##           lives there; the players know an NPC they met or heard of (met()) and the places they knew.
##   step 4: the folders of the worlds get their English names ("Welten/X/NSCs" -> "Worlds/X/NPCs"), as sync
##           targets show them; the pages move along.

const STEP := 4                          # the last step this app version knows
const SETTING := "world_migration"


## Brings the workspace to the newest step (call at start and after a workspace switch). Returns the steps done.
static func run() -> Array:
	var done := int(App.get_setting(SETTING, 0))
	var out: Array = []
	if done >= STEP:
		return out
	var needs := not Campaigns.list_campaigns().is_empty() or NpcStore.count() > 0
	if needs:
		backup()
	if done < 1:
		for c: Dictionary in Campaigns.list_campaigns():
			if Wiki.get_world(str(c.get("world_id", ""))).is_empty():
				Wiki.world_of(str(c["id"]))
		out.append(1)
	if done < 2:
		for c: Dictionary in Campaigns.list_campaigns():
			if Atlas.is_old_file(str(c["id"])):
				Atlas.state(str(c["id"]))          # reading moves the maps into the world and writes both files
		out.append(2)
	if done < 3:
		_step3()
		out.append(3)
	if done < 4:
		_step4()
		out.append(4)
	App.set_setting(SETTING, STEP)
	return out


## Step 4: translated folder names of the worlds become the English ones. A name that is taken stays as it is.
static func _step4() -> void:
	Notes.rescan()
	var worlds_names := _names_of("Worlds")
	for w: Dictionary in Wiki.worlds():
		var folder := str(w["folder"])
		# the "Worlds" folder above the world
		var top := folder.get_slice("/", 0)
		if folder.contains("/") and top != Wiki.WORLDS_FOLDER and worlds_names.has(top.to_lower()):
			var to := Wiki.WORLDS_FOLDER + folder.substr(top.length())
			if Notes.list_folders("").has(folder):
				var moved := NotesOps.rename_folder("", folder, to)
				if not moved.is_empty():
					folder = moved
			else:
				folder = Notes.clean_folder(to)
			if folder != str(w["folder"]):
				w["folder"] = folder
				Wiki.save_world(w)
		# the folders of the built-in kinds
		for k: Array in Wiki.KINDS:
			var want := Wiki.kind_folder(k)
			for have: String in _names_of(str(k[4])):
				var from := "%s/%s" % [folder, have]
				for f: String in Notes.list_folders(""):
					if f.to_lower() == from.to_lower() and f.get_file() != want:
						NotesOps.rename_folder("", f, "%s/%s" % [folder, want])
	Notes.rescan()


## Lower-case names an English folder key may have had: in the app's language and in German.
static func _names_of(key: String) -> Array:
	var out: Array = [Store.safe_filename(I18n.t(key)).to_lower()]
	for path: String in ["res://wiki/i18n_de.gd", "res://notes/i18n_de.gd", "res://ui/i18n_de.gd", "res://campaign/i18n_de.gd"]:
		var cat: Variant = load(path) if ResourceLoader.exists(path) else null
		var data: Variant = (cat as GDScript).get_script_constant_map().get("DATA") if cat is GDScript else null
		if data is Dictionary and (data as Dictionary).has(key):
			var n := Store.safe_filename(str(data[key])).to_lower()
			if not out.has(n):
				out.append(n)
	return out


## Copies the campaign files, NPCs, worlds and general notes (the wiki pages are there) to
## <workspace>/backups/worlds-<time>/ (before a step changes them).
static func backup() -> String:
	var to := App.ws("backups", "worlds-" + Time.get_datetime_string_from_system().replace(":", "-"))
	for rel: String in ["campaigns", "people", "worlds", "notes"]:
		var root := App.ws(rel)
		for f in Store.walk(root, PackedStringArray(["md"] if rel == "notes" else ["json"])):
			var dest := to.path_join(rel).path_join(f.trim_prefix(root).trim_prefix("/"))
			Store.ensure_dir(dest.get_base_dir())
			Store.copy_file(f, dest)
	return to


## Step 3: every place of a map and every NPC gets its page (Atlas, NpcStore do the writing).
static func _step3() -> void:
	for c: Dictionary in Campaigns.list_campaigns():
		Atlas.state(str(c["id"]))              # reading makes the pages of the places and moves the players' knowledge
	for npc: Dictionary in NpcStore.list():
		if str(npc.get("page_id", "")).is_empty():
			NpcStore.save(NpcStore.get_npc(str(npc["id"])))
	# an NPC put at a place of a map lives there
	for c: Dictionary in Campaigns.list_campaigns():
		for p: Dictionary in Atlas.state(str(c["id"]))["places"]:
			if str(p.get("page_id", "")).is_empty():
				continue
			for nid: Variant in p.get("npc_ids", []):
				var npc := NpcStore.get_npc(str(nid))
				if npc.is_empty():
					continue
				if str(npc["location"]).strip_edges().is_empty():
					npc["location"] = str(p["name"])
					NpcStore.save(npc)
				elif str(npc["location"]).strip_edges().to_lower() != str(p["name"]).to_lower():
					var page := Notes.get_note(str(npc["page_id"]))
					if not page.is_empty() and Wiki.world_id_of(page) == Wiki.world_id_of(Notes.get_note(str(p["page_id"]))):
						Wiki.add_link(page, "lives_in", str(p["page_id"]))
	# what the players know: an NPC they met or heard of
	for npc: Dictionary in NpcStore.list():
		var pid := str(npc.get("page_id", ""))
		var wid := Wiki.world_id_of(Notes.get_note(pid))
		if pid.is_empty() or wid.is_empty():
			continue
		for c: Dictionary in Wiki.campaigns_of(wid):
			if met(str(c["id"]), npc):
				Wiki.set_known(str(c["id"]), pid, "known")


## The party of the campaign met the NPC or heard of it: the session log names it (link or name), or one of its actions
## was used while it belonged to this campaign.
static func met(cid: String, npc: Dictionary) -> bool:
	if (npc.get("campaign_ids", []) as Array).has(cid):
		for a: Variant in npc.get("actions", []):
			if a is Dictionary and Store.i((a as Dictionary).get("used", 0)) > 0:
				return true
	var slog := (Engine.get_main_loop() as SceneTree).root.get_node_or_null("/root/SessionLog")
	if slog == null:
		return false
	var href := AppLinks.href("npc", str(npc["id"]))
	var name := str(npc.get("name", "")).strip_edges().to_lower()
	for s: Dictionary in Campaigns.list_sessions(cid):
		for e: Variant in slog.call("entries", cid, str(s["id"])):
			var text := str((e as Dictionary).get("text", "")) if e is Dictionary else ""
			if text.contains(href) or (name.length() >= 3 and _names(text.to_lower(), name)):
				return true
	return false


## `name` stands in `text` as a word of its own.
static func _names(text: String, name: String) -> bool:
	var at := text.find(name)
	while at >= 0:
		var before := text.substr(at - 1, 1) if at > 0 else " "
		var after := text.substr(at + name.length(), 1) if at + name.length() < text.length() else " "
		if not _letter(before) and not _letter(after):
			return true
		at = text.find(name, at + 1)
	return false


static func _letter(c: String) -> bool:
	return not c.is_empty() and (c.to_lower() != c.to_upper() or c.is_valid_int())
