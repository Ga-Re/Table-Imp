class_name Wiki
extends RefCounted
## The wiki of a world: places, NPCs, quests, quest lines, factions, items, history, deities and own kinds – each thing
## ONE page, with fields of its kind and typed relations to other pages. Several campaigns can share a world; what the
## players know is kept per campaign.
##
## Storage
##   worlds:   <workspace>/worlds/<world id>.json   {id, name, folder, kinds: [own kinds], created}
##             campaign.world_id names the world of a campaign (world_of() makes one the first time it is needed)
##   pages:    general notes in the folder "<world folder>/<kind folder>/" (Notes, synced like every note). Frontmatter:
##             dmc_world, dmc_kind, the fields of the kind (plain keys: category, status …) and one list per relation
##             with wiki links: lives_in: ["[[Grauenfels]]"]. Only the side that names a relation stores it (see RELATIONS),
##             the other side is computed (reverse()). Renaming a page rewrites the links of the other pages of its world.
##   players:  <workspace>/campaigns/<campaign id>/wiki.json   {known: {page id: "rumour" | "known"}} (missing = unknown)
##   GM only:  "> [!gm]" callouts in the text (Obsidian-compatible); players never get them (strip_gm()).

## The kinds before the templates (wiki merge E1/E2): kept for the migration and old packages. Today a kind is a template
## (WikiTpl); kinds() gives the templates in this old form. [key, English label, icon, note type, English folder name, fields]
## A field: [key, English label, type, options] with type line | number | choice (options: [[value, English label], …]).
const KINDS := [
	["place", "Place##wiki", "map-pin", "location", "Places", [["category", "Kind##place", "choice", [["city", "City"], ["town", "Town"], ["village", "Village"],
		["region", "Region"], ["dungeon", "Dungeon"], ["building", "Building"], ["landmark", "Landmark"], ["wilderness", "Wilderness"], ["other", "Other##kind"]]],
		["population", "Population", "line", []]]],
	["npc", "NPC##wiki", "user", "npc", "NPCs##folder", [["occupation", "Occupation", "line", []], ["species", "Species", "line", []], ["gender", "Gender", "line", []], ["age", "Age", "line", []], ["attitude", "Attitude", "choice", [["", "Unknown##attitude"], ["friendly", "Friendly##attitude"],
		["neutral", "Neutral##attitude"], ["hostile", "Hostile##attitude"]]], ["life", "State##npc", "choice", [["alive", "Alive##npc"], ["missing", "Missing##npc"], ["dead", "Dead##npc"]]]]],
	["quest", "Quest", "flag", "quest", "Quests", [["status", "Status", "choice", [["open", "Open##quest"], ["active", "Active##quest"], ["done", "Done##quest"], ["failed", "Failed##quest"]]],
		["level", "Level##quest", "line", []], ["reward_text", "Reward", "line", []]]],
	["questline", "Quest line", "route", "quest", "Quest lines", [["status", "Status", "choice", [["open", "Open##quest"], ["active", "Active##quest"], ["done", "Done##quest"], ["failed", "Failed##quest"]]]]],
	["faction", "Faction", "shield", "note", "Factions", [["category", "Kind##faction", "choice", [["guild", "Guild"], ["house", "House"], ["cult", "Cult"], ["order", "Order"],
		["army", "Army"], ["company", "Company"], ["other", "Other##kind"]]], ["goal", "Goal", "line", []]]],
	["item", "Item", "package", "note", "Items", [["category", "Kind##item", "choice", [["weapon", "Weapon"], ["armour", "Armour"], ["artefact", "Artefact"], ["tool", "Tool"],
		["document", "Document"], ["treasure", "Treasure"], ["other", "Other##kind"]]], ["rarity", "Rarity", "choice", [["", "–"], ["common", "Common"], ["uncommon", "Uncommon"],
		["rare", "Rare"], ["very rare", "Very rare"], ["legendary", "Legendary"], ["artifact", "Artifact"]]]]],
	["event", "Event", "history", "note", "History##wiki", [["when", "When", "line", []]]],
	["deity", "Deity", "sun", "note", "Deities", [["domains", "Domains", "line", []], ["alignment", "Alignment", "line", []]]],
]

## [key, English label, English label of the other side, from kinds, to kinds, symmetric]. "*" = every kind (own kinds too).
const RELATIONS := [
	["lives_in", "Lives in", "Inhabitants", ["npc", "pc", "enemy"], ["location", "region"], false],
	["located_in", "Lies in", "Places here", ["location", "region", "item", "event", "shop", "vehicle", "clue", "hazard", "encounter"], ["location", "region"], false],
	["member_of", "Member of", "Members", ["npc", "pc", "enemy"], ["faction", "house", "party"], false],
	["seat", "Seat", "Seat of", ["faction", "house"], ["location", "region"], false],
	["rules", "Rules##relation", "Ruled by", ["npc", "pc", "enemy", "faction", "house"], ["location", "region", "faction"], false],
	["part_of", "Part of", "Parts", ["quest", "questline"], ["questline"], false],
	["giver", "Quest giver", "Gives quests", ["quest", "questline"], ["npc", "pc", "enemy", "faction", "house"], false],
	["quest_place", "Takes place in", "Quests here", ["quest", "questline", "event", "encounter"], ["location", "region"], false],
	["reward", "Reward", "Reward of", ["quest"], ["item"], false],
	["owner", "Owner##item", "Owns", ["item"], ["npc", "pc", "enemy", "faction", "house", "location"], false],
	["worships", "Worships", "Followers", ["npc", "pc", "enemy", "faction", "culture"], ["deity"], false],
	["involved", "Involved", "Took part in", ["event"], ["*"], false],
	["ally", "Allied with", "Allied with", ["npc", "faction"], ["npc", "faction"], true],
	["enemy", "Enemy of", "Enemy of", ["npc", "faction"], ["npc", "faction"], true],
	["kin", "Related by blood", "Related by blood", ["npc"], ["npc"], true],
	["related", "Connected with", "Connected with", ["*"], ["*"], true],
]
const STATES := ["unknown", "rumour", "known"]
## Folder names are English in every language (they show up in sync targets and packages).
const WORLDS_FOLDER := "Worlds"
const GM_MARK := "[!gm]"

static var _bus: Bus
static var _worlds: Dictionary = {}       # world id -> [file time, world, frame the file was looked at] (shared, see get_world)
static var _root := ""
static var _titles: Dictionary = {}       # page id -> title (to see renames)
static var _renaming := false
static var _to_adopt: Dictionary = {}     # note ids to join the wiki (deferred, see _adopt_later)
static var _rev := 0                      # counts changes of the notes (see revision())
static var _world_rev := 0                # counts changes of the world files (see world_revision())
static var _pages_cache: Dictionary = {}  # world id -> [Notes.revision, revision, pages] (see _world_pages)
static var _title_cache: Dictionary = {}  # world id -> [Notes.revision, revision, {lower title: page id}]
static var _known_writes := 0             # wiki.json files written (see known_stamp)
static var _known_cache: Dictionary = {}  # campaign id -> [frame, file time, data of wiki.json, workspace]


class Bus extends RefCounted:
	signal changed(world_id: String)


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
		Notes.changed.connect(_forget)            # first: the handlers after it read fresh lists
		Notes.changed.connect(_on_note_changed)
		for n: Dictionary in Notes.list_notes("*"):
			if is_page(n):
				_titles[str(n["id"])] = str(n["title"])
	return _bus


## Counts the changes of the notes: caches built from all pages of a world (lists, titles, the graph) keep it and are
## built again once it changed.
static func revision() -> int:
	bus()
	return _rev


## Counts the changes of the world files (templates, categories): caches of templates keep it.
static func world_revision() -> int:
	return _world_rev


## A note changed (id "" = many: a rescan, a folder renamed or deleted): the caches go.
static func _forget(id: String = "") -> void:
	_rev += 1
	_pages_cache.clear()
	_title_cache.clear()
	WikiText.forget_body(id)
	if id.is_empty():
		_known_cache.clear()

# ================================================================ worlds

static func worlds_dir() -> String:
	return App.ws("worlds")


static func worlds() -> Array:
	var out: Array = []
	for f in Store.list_files(worlds_dir(), "json"):
		var w := get_world(f.get_basename())
		if not w.is_empty():
			out.append(w)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


static func _fill_world(w: Dictionary) -> Dictionary:
	Model.fill(w, {"name": "", "folder": "", "kinds": [], "created": "", "description": "", "settings": {}, "calendar": {}, "templates": {}})
	if not (w["kinds"] is Array):
		w["kinds"] = []
	for k: String in ["settings", "calendar", "templates"]:
		if not (w[k] is Dictionary):
			w[k] = {}
	if str(w["folder"]).is_empty():
		w["folder"] = Notes.clean_folder("%s/%s" % [WORLDS_FOLDER, w["name"]])
	return w


## The world (shared and cached like a campaign: change it, then save_world()). {} = unknown. Lists ask for it hundreds of times:
## its file is looked at once per frame.
static func get_world(wid: String) -> Dictionary:
	if wid.is_empty():
		return {}
	if _root != App.workspace:
		_root = App.workspace
		_worlds.clear()
	var hit: Array = _worlds.get(wid, [])
	var frame := Engine.get_process_frames()
	if not hit.is_empty() and int(hit[2]) == frame:
		return hit[1]
	var p := worlds_dir().path_join(Store.safe_filename(wid) + ".json")
	if not FileAccess.file_exists(p):
		_worlds.erase(wid)
		return {}
	var mt := FileAccess.get_modified_time(p)
	if not hit.is_empty() and int(hit[0]) == mt:
		hit[2] = frame
		return hit[1]
	var w: Variant = Store.read_json(p)
	if not (w is Dictionary) or str((w as Dictionary).get("id", "")).is_empty():
		return {}
	_fill_world(w)
	_worlds[wid] = [mt, w, frame]
	_world_rev += 1
	return w


## quiet: no "changed" (graph positions: nothing anyone shows changed).
static func save_world(w: Dictionary, quiet: bool = false) -> void:
	var p := worlds_dir().path_join(Store.safe_filename(str(w["id"])) + ".json")
	Store.write_json(p, w)
	_worlds[str(w["id"])] = [FileAccess.get_modified_time(p), w, Engine.get_process_frames()]
	_world_rev += 1
	if not quiet:
		bus().changed.emit(str(w["id"]))


## A settings section of the world ("units", "currency"), filled with `defaults`; edit it, then save_world().
static func section(wid: String, key: String, defaults: Dictionary) -> Dictionary:
	var w := get_world(wid)
	if w.is_empty():
		return defaults
	var s: Dictionary = w["settings"]
	if not (s.get(key) is Dictionary):
		s[key] = {}
	return Model.fill(s[key], defaults)


static func create_world(name: String) -> Dictionary:
	var n := name.strip_edges() if not name.strip_edges().is_empty() else I18n.t("New world")
	var w := _fill_world({"id": Store.new_id(), "name": n, "created": Store.now_iso()})
	save_world(w)
	return w


## The world for things that belong to no campaign (NPCs without one): "General", made the first time it is needed.
static func general_world() -> Dictionary:
	for w: Dictionary in worlds():
		if bool(w.get("general", false)):
			return w
	var w := create_world(I18n.t("General##world"))
	w["general"] = true
	save_world(w)
	return w


## The world of a campaign; the first time one is made with the campaign's name.
static func world_of(cid: String) -> Dictionary:
	var c := Campaigns.get_campaign(cid)
	if c.is_empty():
		return {}
	var w := get_world(str(c.get("world_id", "")))
	if w.is_empty():
		# first time: a world of its own that takes over the campaign's currency, units and calendar
		w = create_world(str(c["name"]))
		var s: Variant = c.get("settings")
		for key: String in CampaignSettings.WORLD_SECTIONS:
			if s is Dictionary and (s as Dictionary).get(key) is Dictionary:
				w["settings"][key] = (s[key] as Dictionary).duplicate(true)
		w["calendar"] = CampaignCalendar.world_part(cid)
		save_world(w)
		c["world_id"] = str(w["id"])
		Campaigns.save_campaign(c)
	return w


## The campaign plays in another world from now on: its purses are exchanged into the world's coins and its
## calendar takes the world's months and days (dates keep their year / month / day).
static func set_world(cid: String, wid: String) -> void:
	var c := Campaigns.get_campaign(cid)
	if c.is_empty() or get_world(wid).is_empty() or str(c.get("world_id", "")) == wid:
		return
	var old_coins := CampaignMoney.all_coins(cid)
	c["world_id"] = wid
	Campaigns.save_campaign(c)
	CampaignMoney.exchange_campaign(c, old_coins, CampaignMoney.coins(cid))
	CampaignCalendar.adopt_world(cid)
	Atlas.world_changed(cid)
	bus().changed.emit(wid)


## Moves the world file to the trash (its pages stay notes). Only for a world without campaigns.
static func delete_world(wid: String) -> void:
	if wid.is_empty() or not campaigns_of(wid).is_empty():
		return
	Store.trash(worlds_dir().path_join(Store.safe_filename(wid) + ".json"))
	Atlas.delete_world(wid)
	_worlds.erase(wid)
	bus().changed.emit(wid)


static func campaigns_of(wid: String) -> Array:
	return Campaigns.list_campaigns().filter(func(c: Dictionary) -> bool: return str(c.get("world_id", "")) == wid)


static func rename_world(wid: String, name: String) -> void:
	var w := get_world(wid)
	if w.is_empty() or name.strip_edges().is_empty():
		return
	w["name"] = name.strip_edges()
	var to := Notes.clean_folder("%s/%s" % [str(w["folder"]).get_base_dir() if str(w["folder"]).contains("/") else "", w["name"]])
	if to != str(w["folder"]) and Notes.list_folders("").has(str(w["folder"])):
		var moved := NotesOps.rename_folder("", str(w["folder"]), to)
		if not moved.is_empty():
			w["folder"] = moved
	else:
		w["folder"] = to
	save_world(w)

# ================================================================ kinds and relations

## [key, label, icon, note type, folder, fields, own?] of the templates switched on in a world (wiki merge: a kind is a
## template, WikiTpl). Templates not yet moved over (own kinds of an old world) come after them. Labels of standard
## templates are English (I18n.t); own ones as the GM named them (an 7th element true).
static func kinds(wid: String = "") -> Array:
	var out: Array = []
	var keys: Array = WikiTpl.enabled(wid) if not get_world(wid).is_empty() else WikiTplStd.CORE
	for key: String in keys:
		out.append(_kind_row(wid, key))
	for k: Variant in get_world(wid).get("kinds", []):
		if k is Dictionary and not str((k as Dictionary).get("key", "")).is_empty() and not keys.has(str(k["key"])):
			var fields: Array = []
			for f: Variant in k.get("fields", []):
				if f is Dictionary:
					fields.append([str(f.get("key", "")), str(f.get("label", "")), str(f.get("type", "line")), f.get("options", [])])
			out.append([str(k["key"]), str(k.get("label", k["key"])), str(k.get("icon", "bookmark")), "note", str(k.get("folder", k.get("label", k["key"]))), fields, true])
	return out


## The old row form of a template.
static func _kind_row(wid: String, key: String) -> Array:
	var t := WikiTpl.get_tpl(wid, key)
	var fields: Array = []
	for f: Dictionary in t.get("fields", []):
		match str(f["type"]):
			"text":
				fields.append([str(f["key"]), str(f["label"]), "line", []])
			"number":
				fields.append([str(f["key"]), str(f["label"]), "number", []])
			"scale":
				var opts: Array = []
				if (WorldPrefs.sec(wid, "factions")["steps"] as Array).is_empty():
					for i in WikiTplStd.SCALE.size():
						opts.append([WikiTplStd.SCALE[i], WikiTplStd.SCALE_LABELS[i]])
				else:
					opts = WorldFactions.steps(wid)
				fields.append([str(f["key"]), str(f["label"]), "choice", opts])
			"select":
				var srcs: Array = f["sources"]
				if not str(f.get("rel", "")).is_empty():
					continue
				if srcs.size() == 1 and str(srcs[0]["kind"]) == "options":
					fields.append([str(f["key"]), str(f["label"]), "choice", (srcs[0]["options"] as Array).duplicate(true)])
				else:
					fields.append([str(f["key"]), str(f["label"]), "line", []])
	var own := WikiTpl.is_own(wid, key)
	var row: Array = [key, str(t.get("label", key)), str(t.get("icon", "")) if not str(t.get("icon", "")).is_empty() else "bookmark",
		str(WikiTplStd.NOTE_TYPES.get(key, "note")), WikiScope.template_folder(wid, key), fields]
	if own:
		row.append(true)
	return row


## The notes folder of a kind inside its world's folder: the English name (own kinds: as the GM named them).
static func kind_folder(k: Array) -> String:
	var name := str(k[4])
	var i := name.find("##")
	return name.substr(0, i) if i >= 0 and k.size() <= 6 else name


static func kind(wid: String, key: String) -> Array:
	var k := norm_kind(key)
	if WikiTpl.exists(wid, k):
		return _kind_row(wid, k)
	for row: Array in kinds(wid):
		if str(row[0]) == k:
			return row
	return ["page", "Page##wiki", "file-text", "note", "Pages", []]


static func kind_label(wid: String, key: String) -> String:
	var k := kind(wid, key)
	return str(k[1]) if k.size() > 6 else I18n.t(str(k[1]))


## A new own template of a world (the old "own kind"). fields: [{key, label, type (line | number | choice), options}].
static func add_kind(wid: String, label: String, icon: String = "bookmark", fields: Array = []) -> Dictionary:
	var t := WikiTpl.create(wid, label)
	if t.is_empty():
		return {}
	t["icon"] = icon
	for f: Variant in fields:
		if f is Dictionary:
			var nf := WikiTpl.add_field(t, str(f.get("label", f.get("key", ""))), {"line": "text", "number": "number", "choice": "select"}.get(str(f.get("type", "line")), "text"))
			if not str(f.get("key", "")).is_empty() and not WikiTpl.field_keys(t).has(str(f["key"])):
				nf["key"] = WikiTpl.safe_key(str(f["key"]))
			if str(nf["type"]) == "select":
				nf["sources"] = [{"kind": "options", "options": (f.get("options", []) as Array).duplicate(true)}]
	t = WikiTpl.save_tpl(wid, t)
	return {"key": str(t["key"]), "label": str(t["label"]), "icon": icon, "folder": WikiScope.template_folder(wid, str(t["key"])), "fields": fields}


## Template keys before the templates: "place" is a location (or a region, by its category).
static func norm_kind(key: String) -> String:
	return "location" if key == "place" else key


## The page is a place (location or region): map markers, "lies in" chains.
static func is_place(n: Dictionary) -> bool:
	return WikiTplStd.PLACES.has(kind_of(n))


# ================================================================ templates of new pages

## Headings a new page of a kind starts with (English, translated when used). Own kinds: "description".
## NPC pages have their own sections (WikiNpc), so they have no template here.
const TEMPLATES := {
	"location": ["Description", "Sights", "History", "Rumours"],
	"quest": ["Task", "Background", "Progress", "Outcome"],
	"questline": ["Overview", "Ending"],
	"faction": ["Overview", "Goals and methods", "Resources", "History"],
	"item": ["Description", "Properties", "History"],
	"event": ["What happened", "Consequences"],
	"deity": ["Teachings", "Worship", "Myths"],
}


## Text a new page of the kind starts with: the template's start text, else the world's old template of the kind, else the
## built-in headings.
static func template(wid: String, kind_key: String) -> String:
	var key := norm_kind(kind_key)
	if WikiTplStd.PEOPLE.has(key):
		return ""
	var start := str(WikiTpl.get_tpl(wid, key).get("start", "")) if not get_world(wid).is_empty() else ""
	if not start.is_empty():
		return start
	var own: Variant = (get_world(wid).get("templates", {}) as Dictionary).get(key, (get_world(wid).get("templates", {}) as Dictionary).get(kind_key))
	if own is String:
		return own
	return default_template(key)


static func default_template(kind_key: String) -> String:
	var key := norm_kind(kind_key)
	if WikiTplStd.PEOPLE.has(key):
		return ""
	var heads: Array = TEMPLATES.get(key, ["Description"])
	return "\n".join(heads.map(func(h: String) -> String: return "## %s\n" % I18n.t(h + "##wiki template")))


## Set the start text of a template (null = back to the built-in one).
static func set_template(wid: String, kind_key: String, md: Variant) -> void:
	var w := get_world(wid)
	var key := norm_kind(kind_key)
	if w.is_empty() or not WikiTpl.exists(wid, key):
		return
	(w["templates"] as Dictionary).erase(key)
	(w["templates"] as Dictionary).erase(kind_key)
	var t := WikiTpl.get_tpl(wid, key)
	t["start"] = "" if md == null else str(md)
	WikiTpl.save_tpl(wid, t)


## A new page made by the GM (wiki, world page, notes): it starts with the template of its kind. An NPC is made as an
## NPC (portrait, stat block, actions), its page comes with it.
static func new_page(wid: String, kind_key: String, title: String) -> Dictionary:
	if kind_key == "npc" or kind_key == "enemy":
		var camps := campaigns_of(wid)
		var npc := NpcStore.create(title.strip_edges() if not title.strip_edges().is_empty() else I18n.t("New NPC"),
			{"world_id": wid, "campaign_ids": [str(camps[0]["id"])] if not camps.is_empty() else []})
		var page := Notes.get_note(str(npc.get("page_id", "")))
		if kind_key == "enemy" and not page.is_empty():
			page["extra"]["dmc_kind"] = "enemy"
			Notes.save_note(page)
		return page
	var made := create_page(wid, kind_key, title, template(wid, kind_key))
	start_values(wid, made)
	if not made.is_empty() and (is_place(made) or kind_of(made) == "region"):
		WorldPrefs.announce(wid, str(made["id"]))
	return made


## The fields that begin with a fixed value ("default": {"value": …} of the template), where the page has none yet.
static func start_values(wid: String, n: Dictionary) -> void:
	if n.is_empty():
		return
	var ctx: WikiSource.Ctx = null
	for f: Dictionary in WikiTpl.get_tpl(wid, kind_of(n)).get("fields", []):
		if (f.get("default", {}) as Dictionary).has("value") and str(field(n, str(f["key"]))).is_empty():
			if ctx == null:
				ctx = WikiSource.Ctx.new(wid, str(n.get("campaign", "")), n)
			WikiSource.write(ctx, n, f, WikiSource.default_refs(ctx, f))
	if ctx != null:
		Notes.save_note(n)


## A new entry of a template, in the world (cid "") or in a campaign of the world ("applies to" moves the file).
## A player character comes with its character (the sheet lives in the page), in the campaign's party.
static func new_entry(wid: String, kind_key: String, title: String, cid: String = "") -> Dictionary:
	if norm_kind(kind_key) == "pc":
		var ch := Model.character(title.strip_edges() if not title.strip_edges().is_empty() else I18n.t("New character"))
		Campaigns.save_character(ch)
		if not cid.is_empty():
			var c: Dictionary = Campaigns.get_campaign(cid)
			if not c.is_empty() and PeopleUtil.set_membership(c, str(ch["id"]), true):
				Campaigns.save_campaign(c)
		return WikiMerge.pc_page(wid, cid, Campaigns.get_character(str(ch["id"])))
	var n := new_page(wid, kind_key, title)
	if n.is_empty() or cid.is_empty():
		return n
	if WikiScope.move(str(n["id"]), cid):
		n = Notes.get_note(str(n["id"]))
	return n


## A copy of an entry: same template, fields, text and place ("%s (copy)"). An NPC is copied with its NPC data, a player
## character with its character sheet.
static func duplicate_entry(id: String) -> Dictionary:
	var src := Notes.get_note(id)
	if src.is_empty() or not is_page(src):
		return {}
	var wid := world_id_of(src)
	var title := unique_title(wid, I18n.t("%s (copy)") % str(src["title"]))
	var extra: Dictionary = (src.get("extra", {}) as Dictionary).duplicate(true)
	var n: Dictionary = {}
	var npc_id := str(extra.get("dmc_npc", ""))
	if not npc_id.is_empty() and not NpcStore.get_npc(npc_id).is_empty():
		var npc := NpcStore.duplicate_npc(npc_id)
		n = Notes.get_note(str(npc.get("page_id", "")))
		if n.is_empty():
			return {}
		extra["dmc_npc"] = str(npc["id"])
		title = str(n["title"])
	else:
		n = Notes.create_note(str(src.get("campaign", "")), title, {"folder": str(src.get("folder", "")), "type": str(src.get("type", "note"))})
		var ch_id := str(extra.get(TypeLinks.CHARACTER_KEY, ""))
		if not ch_id.is_empty():
			var ch := Campaigns.get_character(ch_id).duplicate(true)
			if not ch.is_empty():
				ch["id"] = Store.new_id()
				ch["name"] = title
				ch["page_id"] = str(n["id"])
				ch["player_id"] = ""                    # plan §2: the copy of a sheet has no player, the campaigns stay
				Campaigns.save_character(ch)
				for c: Dictionary in Campaigns.list_campaigns():
					if (c.get("character_ids", []) as Array).has(ch_id):
						var full := Campaigns.get_campaign(str(c["id"]))
						if PeopleUtil.set_membership(full, str(ch["id"]), true):
							Campaigns.save_campaign(full)
				extra.erase("player")
				extra.erase("dmc_ref_player")
				extra[TypeLinks.CHARACTER_KEY] = str(ch["id"])
			else:
				extra.erase(TypeLinks.CHARACTER_KEY)
	extra.erase("marker")
	n["extra"] = extra
	n["tags"] = (src.get("tags", []) as Array).duplicate()
	n["body"] = str(src.get("body", ""))
	Notes.save_note(n)
	return Notes.get_note(str(n["id"]))


# ================================================================ picture of a page

## Absolute file of the page's own picture (frontmatter "image": a link next to the note, as Obsidian keeps it), "" = none.
static func image_path(n: Dictionary) -> String:
	var v := str(field(n, "image")).strip_edges()
	if v.is_empty():
		return ""
	var wiki := v.begins_with("[[") or v.begins_with("![[")
	if wiki:
		v = v.trim_prefix("!").trim_prefix("[[").trim_suffix("]]").get_slice("|", 0)
	return Notes.resolve_attachment(n, v, wiki)


## Store a picture file as the page's picture (copied next to its notes). -> false when it could not be stored.
static func set_image(n: Dictionary, source: String) -> bool:
	var r := Notes.add_attachment_ex(n, source, "", {"shrink": true})
	if not bool(r.get("ok", false)):
		return false
	set_field(n, "image", str(r["link"]))
	return true

## The relations a page of this kind can name.
static func relations_from(kind_key: String) -> Array:
	return RELATIONS.filter(func(r: Array) -> bool: return (r[3] as Array).has(kind_key) or (r[3] as Array).has("*"))


static func relation(key: String) -> Array:
	for r: Array in RELATIONS:
		if str(r[0]) == key:
			return r
	return []

# ================================================================ pages

static func is_page(n: Dictionary) -> bool:
	return not str((n.get("extra", {}) as Dictionary).get("dmc_world", "")).is_empty()


static func world_id_of(n: Dictionary) -> String:
	return str((n.get("extra", {}) as Dictionary).get("dmc_world", ""))


## The template key of a page. Old "place" pages: "region" when their kind says so, else "location".
static func kind_of(n: Dictionary) -> String:
	var extra: Dictionary = n.get("extra", {}) if n.get("extra") is Dictionary else {}
	var k := str(extra.get("dmc_kind", "page"))
	if k == "place":
		return "region" if str(extra.get("category", "")) == "region" else "location"
	return k


## Light entries of the pages of a world (kind_key "" = all; "place" = locations and regions), sorted by title.
static func pages(wid: String, kind_key: String = "") -> Array:
	var all := _world_pages(wid)
	if kind_key.is_empty():
		return all.duplicate()
	var want: Array = WikiTplStd.PLACES if kind_key == "place" else [kind_key]
	return all.filter(func(n: Dictionary) -> bool: return want.has(kind_of(n)))


## The pages of a world, kept while the notes do not change (Notes.revision also counts files changed outside the app,
## once they are noticed). Never change the array: pages() gives copies.
static func _world_pages(wid: String) -> Array:
	bus()
	var hit: Array = _pages_cache.get(wid, [])
	if not hit.is_empty() and int(hit[0]) == Notes.revision and int(hit[1]) == _rev:
		return hit[2]
	var list := Notes.list_notes("*").filter(func(n: Dictionary) -> bool: return world_id_of(n) == wid)
	_pages_cache[wid] = [Notes.revision, _rev, list]
	return list


static func create_page(wid: String, kind_key: String, title: String, body: String = "") -> Dictionary:
	var w := get_world(wid)
	if w.is_empty():
		return {}
	var key := norm_kind(kind_key)
	var k := kind(wid, key)
	var t := title.strip_edges() if not title.strip_edges().is_empty() else I18n.t("New page")
	var folder := "%s/%s" % [w["folder"], kind_folder(k)]
	var n := Notes.create_note("", unique_title(wid, t), {"folder": folder, "type": str(k[3]), "body": body})
	n["extra"] = {"dmc_world": wid, "dmc_kind": key}
	Notes.save_note(n)
	_titles[str(n["id"])] = str(n["title"])
	return n


## A title that no other page of the world has ("Name", "Name (2)" …): wiki links find pages by title.
static func unique_title(wid: String, title: String, except_id: String = "") -> String:
	var taken := {}
	for p: Dictionary in pages(wid):
		if str(p["id"]) != except_id:
			taken[str(p["title"]).to_lower()] = true
	var t := title
	var n := 2
	while taken.has(t.to_lower()):
		t = "%s (%d)" % [title, n]
		n += 1
	return t


## page id of a title in a world ("" = none).
static func find(wid: String, title: String) -> String:
	var want := NotesOps.link_title(title).strip_edges().to_lower()
	bus()
	var hit: Array = _title_cache.get(wid, [])
	if hit.is_empty() or int(hit[0]) != Notes.revision or int(hit[1]) != _rev:
		var map := {}
		for p: Dictionary in _world_pages(wid):
			var t := str(p["title"]).strip_edges().to_lower()
			if not map.has(t):
				map[t] = str(p["id"])
		hit = [Notes.revision, _rev, map]
		_title_cache[wid] = hit
	return str((hit[2] as Dictionary).get(want, ""))


static func field(n: Dictionary, key: String) -> Variant:
	return (n.get("extra", {}) as Dictionary).get(key, "")


static func set_field(n: Dictionary, key: String, value: Variant, save: bool = true) -> void:
	if not (n.get("extra") is Dictionary):
		n["extra"] = {}
	if str(value).is_empty():
		(n["extra"] as Dictionary).erase(key)
	else:
		n["extra"][key] = value
	if save:
		Notes.save_note(n)


## [{rel, id, title}] the page names itself (targets that no longer exist: id "").
static func links(n: Dictionary) -> Array:
	var out: Array = []
	var wid := world_id_of(n)
	for r: Array in RELATIONS:
		var v: Variant = (n.get("extra", {}) as Dictionary).get(str(r[0]))
		for item: Variant in (v if v is Array else ([v] if v is String and not (v as String).is_empty() else [])):
			var t := _title_of_link(str(item))
			if not t.is_empty():
				out.append({"rel": str(r[0]), "title": t, "id": find(wid, t)})
	return out


## [{rel, label, id, title}] of other pages that name this one (the other side of their relation).
static func reverse(n: Dictionary) -> Array:
	var out: Array = []
	var wid := world_id_of(n)
	var me := str(n["title"]).strip_edges().to_lower()
	for p: Dictionary in pages(wid):
		if str(p["id"]) == str(n["id"]):
			continue
		for l: Dictionary in links(p):
			if str(l["title"]).strip_edges().to_lower() == me:
				var r := relation(str(l["rel"]))
				out.append({"rel": str(l["rel"]), "label": I18n.t(str(r[2])), "id": str(p["id"]), "title": str(p["title"])})
	return out


static func add_link(n: Dictionary, rel: String, target_id: String, save: bool = true) -> void:
	var target := Notes.get_note(target_id)
	if target.is_empty() or relation(rel).is_empty():
		return
	if not (n.get("extra") is Dictionary):
		n["extra"] = {}
	var list: Array = []
	var v: Variant = n["extra"].get(rel)
	if v is Array:
		list = (v as Array).duplicate()
	elif v is String and not (v as String).is_empty():
		list = [v]
	var link := "[[%s]]" % target["title"]
	if not list.has(link):
		list.append(link)
	n["extra"][rel] = list
	if save:
		Notes.save_note(n)


static func remove_link(n: Dictionary, rel: String, title: String, save: bool = true) -> void:
	var v: Variant = (n.get("extra", {}) as Dictionary).get(rel)
	if not (v is Array):
		(n["extra"] as Dictionary).erase(rel)
	else:
		var list := (v as Array).filter(func(x: Variant) -> bool: return _title_of_link(str(x)).to_lower() != title.to_lower())
		if list.is_empty():
			(n["extra"] as Dictionary).erase(rel)
		else:
			n["extra"][rel] = list
	if save:
		Notes.save_note(n)


static func _title_of_link(s: String) -> String:
	var t := s.strip_edges()
	if t.begins_with("[[") and t.ends_with("]]"):
		t = t.substr(2, t.length() - 4)
	return NotesOps.link_title(t)


## Notes made outside the wiki after the merge join it a moment later (the maker may still be saving them).
static func _adopt_later(id: String) -> void:
	if not WikiMerge.merged():
		return
	if _to_adopt.is_empty():
		_adopt_now.call_deferred()
	_to_adopt[id] = true


static func _adopt_now() -> void:
	var ids := _to_adopt.keys()
	_to_adopt.clear()
	if ids.has("*"):
		ids = Notes.list_notes("*").filter(func(e: Dictionary) -> bool: return not is_page(e)).map(func(e: Dictionary) -> String: return str(e["id"]))
	for id: Variant in ids:
		WikiMerge.adopt(str(id))


## A page was renamed: the links of the other pages of its world (relations and wiki links in the text) follow it.
static func _on_note_changed(id: String) -> void:
	if _renaming:
		return
	if id.is_empty():
		_adopt_later("*")
		return
	var n := Notes.get_note(id)
	if n.is_empty():
		return
	if not is_page(n):
		_adopt_later(id)
		return
	var old := str(_titles.get(id, ""))
	_titles[id] = str(n["title"])
	if old.is_empty() or old == str(n["title"]):
		WorldEntries.page_changed(world_id_of(n), n)
		bus().changed.emit(world_id_of(n))
		return
	_renaming = true
	var new_title := str(n["title"])
	notice_outside(world_id_of(n))
	for p: Dictionary in pages(world_id_of(n)):
		if str(p["id"]) == id or not _points_at(p, old, id):
			continue
		var full := Notes.get_note(str(p["id"]))
		var touched := false
		# every field that names the page: relations and select fields ("[[Title]]", alone or in a list)
		for key: Variant in (full["extra"] as Dictionary).keys():
			if str(key).begins_with("dmc_"):
				continue
			var v: Variant = full["extra"][key]
			if v is Array:
				var list: Array = (v as Array).map(func(x: Variant) -> Variant: return "[[%s]]" % new_title if x is String and str(x).begins_with("[[") and _title_of_link(str(x)).to_lower() == old.to_lower() else x)
				if list != v:
					full["extra"][key] = list
					touched = true
			elif v is String and str(v).begins_with("[[") and _title_of_link(str(v)).to_lower() == old.to_lower():
				full["extra"][key] = "[[%s]]" % new_title
				touched = true
		if NotesOps.links_to(str(full["body"]), old):
			full["body"] = str(full["body"]).replace("[[" + old + "]]", "[[" + new_title + "]]").replace("[[" + old + "|", "[[" + new_title + "|").replace("[[" + old + "#", "[[" + new_title + "#")
			touched = true
		# typed links show the current title (Obsidian reads the same name)
		if str(full["body"]).contains("/" + id + ")"):
			var renamed := _retitle_links(str(full["body"]), id, new_title)
			if renamed != str(full["body"]):
				full["body"] = renamed
				touched = true
		if touched:
			Notes.save_note(full)
	_renaming = false
	WorldEntries.page_changed(world_id_of(n), n)
	bus().changed.emit(world_id_of(n))


## Does a page (list entry) name the title in a field or its text, or link to the page's id?
static func _points_at(p: Dictionary, title: String, id: String) -> bool:
	var low := title.to_lower()
	var is_it := func(x: Variant) -> bool: return x is String and str(x).begins_with("[[") and _title_of_link(str(x)).to_lower() == low
	var extra: Dictionary = p["extra"]
	for key: Variant in extra:
		if not str(key).begins_with("dmc_") and ((extra[key] as Array).any(is_it) if extra[key] is Array else is_it.call(extra[key])):
			return true
	var body := WikiText.body_of(p)
	return NotesOps.links_to(body, title) or body.contains("/" + id + ")")


## Pages whose files changed outside the app get their new entry now (for work on all pages by their list entries).
static func notice_outside(wid: String) -> void:
	for p: Dictionary in pages(wid):
		if FileAccess.get_modified_time(str(p["path"])) != int(p["mtime"]):
			Notes.get_note(str(p["id"]))


## The text with every typed link to page `id` showing `title`.
static func _retitle_links(md: String, id: String, title: String) -> String:
	var out := md
	var found := TypeLinks.find_all(md)
	for i in range(found.size() - 1, -1, -1):
		var l: Dictionary = found[i]
		if str(l["id"]) == id and str(l["name"]) != title:
			out = out.substr(0, int(l["start"])) + TypeLinks.make(title, str(l["type"]), id) + out.substr(int(l["end"]))
	return out


## Remember the titles of a world's pages (renames are noticed against these).
static func watch(wid: String) -> void:
	bus()
	for p: Dictionary in pages(wid):
		_titles[str(p["id"])] = str(p["title"])

# ================================================================ lists

## The page this one is put below (WikiNest), lies in or belongs to (located_in, part_of): its title, "" = none.
static func parent_title(n: Dictionary) -> String:
	for rel: String in [WikiNest.KEY, "located_in", "part_of"]:
		var v: Variant = (n.get("extra", {}) as Dictionary).get(rel)
		var first: Variant = (v as Array)[0] if v is Array and not (v as Array).is_empty() else v
		if first is String and not (first as String).is_empty():
			return _title_of_link(first)
	return ""


## [label, icon] for a page in lists: the category of a place, faction or item ("Region", "Town" …), else the kind.
static func badge(n: Dictionary) -> Array:
	var wid := world_id_of(n)
	var now := "%s|%d|%s" % [App.workspace, _world_rev, I18n.language]
	if _badges_of != now:
		_badges_of = now
		_badges.clear()
	var key := "%s|%s|%s" % [wid, kind_of(n), field(n, "category")]
	if not _badges.has(key):
		_badges[key] = _badge(wid, n)
	return (_badges[key] as Array).duplicate()


static var _badges := {}                  # world | kind | category -> [label, icon]; a list asks once per row
static var _badges_of := ""               # workspace, world files and language they were made for


static func _badge(wid: String, n: Dictionary) -> Array:
	var k := kind(wid, kind_of(n))
	var cat := str(field(n, "category"))
	if not cat.is_empty():
		for f: Array in k[5]:
			if str(f[0]) == "category":
				for o: Variant in f[3]:
					if o is Array and str(o[0]) == cat:
						return [I18n.t(str(o[1])), str(k[2])]
	return [kind_label(wid, kind_of(n)), str(k[2])]


## List rows (each with "id") in their order, pages that lie in another listed page moved right below it with "depth" 1, 2 …
static func nest_rows(rows: Array) -> Array:
	var notes := {}
	for e: Dictionary in Notes.list_notes(""):
		if is_page(e):
			notes[str(e["id"])] = e
	var by_key := {}
	for r: Dictionary in rows:
		var e: Dictionary = notes.get(str(r["id"]), {})
		if not e.is_empty():
			by_key[world_id_of(e) + "|" + str(e["title"]).strip_edges().to_lower()] = str(r["id"])
	var children := {}
	var has_parent := {}
	for r: Dictionary in rows:
		var e: Dictionary = notes.get(str(r["id"]), {})
		if e.is_empty():
			continue
		var pt := parent_title(e)
		if pt.is_empty():
			continue
		var pid := str(by_key.get(world_id_of(e) + "|" + pt.strip_edges().to_lower(), ""))
		if pid.is_empty() or pid == str(r["id"]):
			continue
		if not children.has(pid):
			children[pid] = []
		(children[pid] as Array).append(r)
		has_parent[str(r["id"])] = true
	if has_parent.is_empty():
		return rows
	var out: Array = []
	var seen := {}
	var walk := func(self_ref: Callable, r: Dictionary, depth: int) -> void:
		if seen.has(str(r["id"])):
			return
		seen[str(r["id"])] = true
		r["depth"] = depth
		out.append(r)
		for c: Dictionary in children.get(str(r["id"]), []):
			self_ref.call(self_ref, c, depth + 1)
	for r: Dictionary in rows:
		if not has_parent.has(str(r["id"])):
			walk.call(walk, r, 0)
	for r: Dictionary in rows:                # a circle (A in B, B in A): still listed
		if not seen.has(str(r["id"])):
			walk.call(walk, r, 0)
	return out

# ================================================================ what the players know

static func _known_path(cid: String) -> String:
	return App.ws("campaigns", cid, "wiki.json")


## The data of the campaign's wiki.json, read once and kept (the file time is checked once a frame; every write here
## drops it). Never change it: the public functions give copies.
static func _known_data(cid: String) -> Dictionary:
	if cid.is_empty():
		return {}
	var frame := Engine.get_process_frames()
	var hit: Array = _known_cache.get(cid, [])
	if not hit.is_empty() and str(hit[3]) == App.workspace and int(hit[0]) == frame:
		return hit[2]
	var p := _known_path(cid)
	var mt := FileAccess.get_modified_time(p) if FileAccess.file_exists(p) else -1
	if not hit.is_empty() and str(hit[3]) == App.workspace and int(hit[1]) == mt:
		hit[0] = frame
		return hit[2]
	var d: Variant = Store.read_json(p, {}) if mt >= 0 else {}
	var data: Dictionary = d if d is Dictionary else {}
	_known_cache[cid] = [frame, mt, data, App.workspace]
	return data


## What tells two states of a campaign's wiki.json apart (its file time and how often it was written here).
static func known_stamp(cid: String) -> Array:
	_known_data(cid)
	return [(_known_cache.get(cid, [0, -1]) as Array)[1], _known_writes]


static func _write_known(cid: String, file: Dictionary) -> void:
	_known_writes += 1
	Store.write_json(_known_path(cid), file)
	_known_cache.erase(cid)


static func known_map(cid: String) -> Dictionary:
	var k: Variant = _known_data(cid).get("known", {})
	return (k as Dictionary).duplicate() if k is Dictionary else {}


static func _known_file(cid: String) -> Dictionary:
	return _known_data(cid).duplicate(true)


## Wiki stage 5: the players' phones show "What we know" of this campaign (switch per campaign, off by default).
static func phones_on(cid: String) -> bool:
	if cid.is_empty():
		return false
	var world := str(WorldPrefs.of(cid, "players")["wiki"])       # the world can decide for all its campaigns
	return bool(_known_data(cid).get("phones", false)) if world.is_empty() else world == "on"


static func set_phones(cid: String, on: bool) -> void:
	if cid.is_empty() or phones_on(cid) == on:
		return
	if not str(WorldPrefs.of(cid, "players")["wiki"]).is_empty():
		App.toast(I18n.t("The settings of the world decide what the phones show."), "info")
		bus().changed.emit(str(world_of(cid).get("id", "")))
		return
	var file := _known_file(cid)
	file["version"] = 1
	file["phones"] = on
	_write_known(cid, file)
	var w := world_of(cid)
	bus().changed.emit(str(w.get("id", "")))


## page id -> unix time the players of the campaign learned of it (set_known; older entries have none).
static func known_when(cid: String) -> Dictionary:
	var w: Variant = _known_data(cid).get("when", {})
	return (w as Dictionary).duplicate() if w is Dictionary else {}


static func known(cid: String, page_id: String) -> String:
	var k: Variant = _known_data(cid).get("known", {})
	var s := str((k as Dictionary).get(page_id, "unknown")) if k is Dictionary else "unknown"
	return s if STATES.has(s) else "unknown"


## why: "" = the GM; else what made it known (logged). Returns true if it changed.
static func set_known(cid: String, page_id: String, state: String, why: String = "") -> bool:
	if cid.is_empty() or not STATES.has(state) or known(cid, page_id) == state:
		return false
	var map := known_map(cid)
	var when := known_when(cid)
	if state == "unknown":
		map.erase(page_id)
		when.erase(page_id)
	else:
		map[page_id] = state
		when[page_id] = int(Time.get_unix_time_from_system())
	var file := _known_file(cid)
	file.merge({"version": 1, "known": map, "when": when}, true)
	_write_known(cid, file)
	var n := Notes.get_note(page_id)
	var slog := (Engine.get_main_loop() as SceneTree).root.get_node_or_null("/root/SessionLog")
	if slog != null and not n.is_empty() and state != "unknown" and bool(slog.call("is_live")):
		var text := (I18n.t("The players heard of %s") if state == "rumour" else I18n.t("The players know %s")) % "[[%s]]" % n["title"]
		slog.call("add", "note", text + (" (%s)" % why if not why.is_empty() else ""), {"gm_only": true})
	bus().changed.emit(world_id_of(n))
	return true

## Wiki merge E1, knowledge v2: what the players hear while a page is a rumour (may be wrong; "" = none).
static func rumour(cid: String, page_id: String) -> String:
	var r: Variant = _known_data(cid).get("rumour", {})
	return str((r as Dictionary).get(page_id, "")) if r is Dictionary else ""


static func set_rumour(cid: String, page_id: String, text: String) -> void:
	if cid.is_empty() or rumour(cid, page_id) == text.strip_edges():
		return
	var file := _known_file(cid)
	var r: Dictionary = file.get("rumour", {}) if file.get("rumour") is Dictionary else {}
	if text.strip_edges().is_empty():
		r.erase(page_id)
	else:
		r[page_id] = text.strip_edges()
	file["version"] = 1
	file["rumour"] = r
	_write_known(cid, file)
	bus().changed.emit(world_id_of(Notes.get_note(page_id)))


## Sections and tabs of a known page the players do not see yet: section keys, template tab keys as "tab:<key>", own tabs
## as "tab:<name>".
static func held(cid: String, page_id: String) -> Array:
	var h: Variant = _known_data(cid).get("held", {})
	var v: Variant = (h as Dictionary).get(page_id, []) if h is Dictionary else []
	return (v as Array).map(func(x: Variant) -> String: return str(x)) if v is Array else []


static func is_held(cid: String, page_id: String, key: String) -> bool:
	return held(cid, page_id).has(key)


## Hold a section / tab back (hold = true) or give it to the players. Returns true if it changed.
static func set_held(cid: String, page_id: String, key: String, hold: bool) -> bool:
	var list := held(cid, page_id)
	if cid.is_empty() or key.is_empty() or list.has(key) == hold:
		return false
	if hold:
		list.append(key)
	else:
		list.erase(key)
	var file := _known_file(cid)
	var h: Dictionary = file.get("held", {}) if file.get("held") is Dictionary else {}
	if list.is_empty():
		h.erase(page_id)
	else:
		h[page_id] = list
	file["version"] = 1
	file["held"] = h
	_write_known(cid, file)
	bus().changed.emit(world_id_of(Notes.get_note(page_id)))
	return true

# ================================================================ text only for the GM

## The text without "> [!gm]" callouts (what players may get).
## What the players of a campaign may read of a page (phones, handouts): the text sections of its visible tabs and its
## own tabs, without the GM parts, the held back sections and tabs, and the tabs hidden on the page.
static func players_md(cid: String, n: Dictionary) -> String:
	var id := str(n.get("id", ""))
	var t := WikiTpl.get_tpl(world_id_of(n), kind_of(n))
	var body := str(n.get("body", ""))
	if t.is_empty():
		return strip_gm(body)
	var hidden := WikiSections.hidden_tabs(n)
	var parts := PackedStringArray()
	for tab: Array in WikiTpl.visible_tabs(t, hidden):
		if is_held(cid, id, "tab:" + str(tab[0])):
			continue
		for skey: String in WikiTpl.sections_in(t, str(tab[0])):
			if skey == "secret" or is_held(cid, id, skey):
				continue
			if skey == "body":
				parts.append(WikiSections.get_text(body, "body", t))
			elif skey.begins_with("f:"):
				var txt := strip_gm(WikiSections.get_text(body, skey, t)).strip_edges()
				if not txt.is_empty():
					parts.append("## %s\n\n%s" % [WikiSections.heading_for(skey, t), txt])
	for name: String in WikiSections.tab_names(n):
		if hidden.has("own:" + name) or is_held(cid, id, "tab:" + name):
			continue
		var txt := strip_gm(WikiSections.tab_text(n, name)).strip_edges()
		if not txt.is_empty():
			parts.append("## %s\n\n%s" % [name, txt])
	return "\n\n".join(Array(parts).filter(func(x: String) -> bool: return not x.strip_edges().is_empty())).strip_edges()


static func strip_gm(md: String) -> String:
	var out := PackedStringArray()
	var inside := false
	for line in md.split("\n"):
		var t := line.strip_edges()
		if t.begins_with(">") and t.trim_prefix(">").strip_edges().to_lower().begins_with(GM_MARK):
			inside = true
			continue
		if inside and t.begins_with(">"):
			continue
		inside = false
		out.append(line)
	return "\n".join(out).strip_edges()


## A callout for the GM, to put into the text.
static func gm_block() -> String:
	return "> %s %s\n> " % [GM_MARK, I18n.t("Only for you")]


## The text of the first section only for the GM (without its "> " and its title line), "" = none. label (English): only a
## section whose first text line begins with "**label:**" (English or translated; cut off), "" = the first one without a label.
static func gm_text(md: String, label: String = "") -> String:
	var b := _gm_block(md, label)
	return str(b["text"]) if not b.is_empty() else ""


## The text with the section only for the GM set to `text` ("" = removed); a new section goes to the end.
static func with_gm_text(md: String, text: String, label: String = "") -> String:
	var lines := md.split("\n")
	var b := _gm_block(md, label)
	var t := text.strip_edges()
	var block := PackedStringArray()
	if not t.is_empty():
		block.append("> %s %s" % [GM_MARK, I18n.t("Only for you")])
		var first := true
		for l in t.split("\n"):
			block.append(("> **%s:** %s" % [I18n.t(label), l] if first and not label.is_empty() else "> " + l).rstrip(" "))
			first = false
	var out := PackedStringArray()
	if b.is_empty():
		var body := md.rstrip("\n ")
		if block.is_empty():
			return md
		return (body + "\n\n" if not body.is_empty() else "") + "\n".join(block)
	for i in lines.size():
		if i == int(b["from"]):
			out.append_array(block)
		if i < int(b["from"]) or i >= int(b["to"]):
			out.append(lines[i])
	var s := "\n".join(out)
	while s.contains("\n\n\n"):
		s = s.replace("\n\n\n", "\n\n")
	return s.strip_edges()


## {from, to (line after the block), text} of the first matching GM section, {} = none.
static func _gm_block(md: String, label: String) -> Dictionary:
	var lines := md.split("\n")
	var i := 0
	while i < lines.size():
		var t := lines[i].strip_edges()
		if t.begins_with(">") and t.trim_prefix(">").strip_edges().to_lower().begins_with(GM_MARK):
			var j := i + 1
			var body := PackedStringArray()
			while j < lines.size() and lines[j].strip_edges().begins_with(">"):
				var l := lines[j].strip_edges().trim_prefix(">")
				body.append(l.substr(1) if l.begins_with(" ") else l)
				j += 1
			var text := "\n".join(body).strip_edges()
			var head := _label_head(text)
			if (label.is_empty() and head.is_empty()) or (not label.is_empty() and _same_label(head, label)):
				if not head.is_empty():
					text = text.substr(text.find(":**") + 3).strip_edges()
				return {"from": i, "to": j, "text": text}
			i = j
			continue
		i += 1
	return {}


## "Secret" of a text that begins with "**Secret:**", else "".
static func _label_head(text: String) -> String:
	if text.begins_with("**") and text.find(":**") > 2:
		return text.substr(2, text.find(":**") - 2)
	return ""


## A label written in English or in the language of the app.
static func _same_label(head: String, label: String) -> bool:
	var h := head.strip_edges().to_lower()
	return h == label.to_lower() or h == I18n.t(label).to_lower() or h == I18n.t(label).get_slice("##", 0).to_lower()
