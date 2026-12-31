class_name CampaignOps
extends RefCounted
## Campaign → session → scene operations on top of the `Campaigns` / `Notes` autoloads:
## creation helpers, deep duplication, moving / reordering, safe deletes, session flow,
## progress numbers, date parsing and small list helpers. No UI in here (unit tested).

## [label, value] tables: labels are ENGLISH source strings, translated where they are displayed
## (label_of() / localized()); the values are the stable keys stored in the documents.
const CAMPAIGN_STATUS := [["Active", "active"], ["Paused##campaign status", "paused"], ["Completed", "finished"]]
const SESSION_STATUS := [["Planned", "planned"], ["Running", "running"], ["Completed", "done"]]
const SCENE_STATUS := [["Planned", "planned"], ["Active", "active"], ["Played", "done"]]
const SCENE_KINDS := [["Exploration", "exploration"], ["Combat", "combat"], ["Social##scene kind", "social"], ["Travel", "travel"], ["Other", "other"]]
const KIND_ICONS := {"exploration": "compass", "combat": "swords", "social": "message-square", "travel": "route", "other": "shapes"}
const SYSTEMS := [["D&D 5e (2024)", "dnd5e-2024"], ["D&D 5e (2014)", "dnd5e-2014"], ["Pathfinder 2e", "pf2e"], ["Other system", "other"]]
## Files in a scene folder that hold live play state and are not copied when duplicating (see _is_runtime()).
const RUNTIME_FILES := ["scene.json", "state.json", "state.json" + Store.LAST_GOOD, "fog.png"]
## English source strings, index = Time weekday (0 = Sunday); translated at display.
const WEEKDAYS := ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

# ================================================================ labels

## Translated label of `value` in a [label, value] table (the value itself if unknown).
static func label_of(pairs: Array, value: String) -> String:
	for p in pairs:
		if p[1] == value:
			return I18n.t(str(p[0]))
	return value


## Copy of a [label, value] table with translated labels (for option buttons).
static func localized(pairs: Array) -> Array:
	var out: Array = []
	for p: Array in pairs:
		out.append([I18n.t(str(p[0])), p[1]])
	return out


static func kind_icon(kind: String) -> String:
	return str(KIND_ICONS.get(kind, "shapes"))


## The active party of a campaign: its characters without retired or dead ones. Every party count, average level and
## encounter budget uses this.
static func party_of(cid: String) -> Array:
	return Campaigns.characters_of_campaign(cid).filter(func(ch: Dictionary) -> bool: return str(ch.get("status", "active")) == "active")


## Ids of the characters that are away in this session (PlayAttendance).
static func absent_of(session: Dictionary) -> Array:
	return (session["absent"] as Array).map(func(id: Variant) -> String: return str(id)) if session.get("absent") is Array else []


## The session being played: the one of Play's scene, else the one the log runs for. {} = none.
static func session_now(cid: String) -> Dictionary:
	var sc: Dictionary = Play.active_scene() if Play.is_running() else {}
	var live := SessionLog.live()
	for d: Dictionary in [sc, live]:
		if not cid.is_empty() and str(d.get("campaign_id", "")) == cid:
			return Campaigns.get_session(cid, str(d.get("session_id", "")))
	return {}


## The party without those who are away tonight.
static func present_of(cid: String) -> Array:
	var away := absent_of(session_now(cid))
	return party_of(cid).filter(func(ch: Dictionary) -> bool: return not away.has(str(ch["id"])))


## "1 scene" / "3 scenes": formats the matching, already translated pattern with the count:
## plural(n, I18n.t("%d scene"), I18n.t("%d scenes")).
static func plural(n: int, one: String, many: String) -> String:
	return (one if n == 1 else many) % n


## True if `title` is the generated default title of session `number` (in any UI language).
static func is_default_session_title(title: String, number: int) -> bool:
	return title == I18n.t("Session %d") % number or title == "Session %d" % number


## "Session 3 · Title" (title omitted when it is just the default "Session 3").
static func session_label(s: Dictionary) -> String:
	var number := Store.i(s.get("number", 0))
	var title := str(s.get("title", "")).strip_edges()
	if title.is_empty() or is_default_session_title(title, number):
		return I18n.t("Session %d") % number
	return I18n.t("Session %d · %s") % [number, title]

# ================================================================ create

## opts (all optional, from the wizard): system, pitch, cover_asset, world_map (library id), modules {key: bool},
## units / currency / rules (sections of campaign.settings), calendar {def, start (minute), climate},
## copy_from (a campaign of the same world) + copy {party, rules, date} (what is taken over from it).
static func create_campaign(name: String = "", opts: Dictionary = {}) -> Dictionary:
	var n := name.strip_edges()
	var c := Campaigns.create_campaign(n if not n.is_empty() else I18n.t("New campaign"), str(opts.get("world_id", "")))
	if opts.is_empty():
		return c
	var cid := str(c["id"])
	for key in ["system", "pitch", "cover_asset"]:
		if opts.has(key):
			c[key] = str(opts[key])
	var world := Wiki.get_world(str(opts.get("world_id", "")))   # an existing world brings calendar, units and currency
	if opts.get("calendar") is Dictionary:
		var cal: Dictionary = opts["calendar"]
		var st := CampaignCalendar.new_state()
		st["def"] = CalendarDef.sanitize((cal["def"] as Dictionary).duplicate(true))
		st["start"] = int(cal.get("start", CalendarDef.default_start(st["def"])))
		st["now"] = st["start"]
		st["climate"] = str(cal.get("climate", st["climate"]))
		if not world.is_empty() and CampaignCalendar.overlay_world(cid, st):
			st["start"] = clampi(int(cal.get("start", st["start"])), 0, 1 << 40)
			st["now"] = st["start"]
		CampaignCalendar.set_state(cid, st)
	for key: String in ["units", "currency", "rules"]:
		if world.is_empty() or not CampaignSettings.WORLD_SECTIONS.has(key):
			if opts.get(key) is Dictionary and not (opts[key] as Dictionary).is_empty():
				c["settings"][key] = (opts[key] as Dictionary).duplicate(true)
	Campaigns.save_campaign(c)
	if world.is_empty():
		# its own new world (made by create_campaign) takes the wizard's calendar, units and currency
		var own := Wiki.world_of(cid)
		for key: String in CampaignSettings.WORLD_SECTIONS:
			if opts.get(key) is Dictionary and not (opts[key] as Dictionary).is_empty():
				own["settings"][key] = (opts[key] as Dictionary).duplicate(true)
		own["calendar"] = CampaignCalendar.world_part(cid)
		Wiki.save_world(own)
	else:
		CampaignCalendar.adopt_world(cid)
	var modules: Dictionary = opts.get("modules", {})
	for key: String in modules:
		if key != "weather" or not bool(modules[key]):
			CampaignSettings.set_module(c, key, bool(modules[key]))
	Campaigns.save_campaign(c)
	if not str(opts.get("world_map", "")).is_empty():
		Atlas.add_map(cid, str(opts["world_map"]))
	_copy_from(c, str(opts.get("copy_from", "")), opts.get("copy", {}) if opts.get("copy") is Dictionary else {})
	return c


## "Take over from" another campaign of the same world: copy {party, rules, date} -> bool.
static func _copy_from(c: Dictionary, src_id: String, copy: Dictionary) -> void:
	var src := Campaigns.get_campaign(src_id)
	if src.is_empty() or src_id == str(c["id"]):
		return
	if bool(copy.get("party", false)):
		for key: String in ["player_ids", "character_ids"]:
			c[key] = (src.get(key, []) as Array).duplicate()
	if bool(copy.get("rules", false)) and (src.get("settings", {}) as Dictionary).get("rules") is Dictionary:
		c["settings"]["rules"] = (src["settings"]["rules"] as Dictionary).duplicate(true)
	Campaigns.save_campaign(c)
	if bool(copy.get("date", false)) and CampaignCalendar.has_calendar(src_id) and CampaignCalendar.has_calendar(str(c["id"])):
		CampaignCalendar.set_now(str(c["id"]), CampaignCalendar.now(src_id), "set", true)


## {} if the campaign does not exist. date: ISO or dotted (24.12.2026) date text (ignored when invalid).
static func create_session(campaign_id: String, title: String = "", date: String = "") -> Dictionary:
	if Campaigns.get_campaign(campaign_id).is_empty():
		return {}
	var s := Campaigns.create_session(campaign_id, title.strip_edges())
	var iso := parse_date(date)
	if not iso.is_empty():
		s["date"] = iso
		Campaigns.save_session(s)
	return s


## {} if the session does not exist.
static func create_scene(campaign_id: String, session_id: String, title: String = "", kind: String = "exploration") -> Dictionary:
	if Campaigns.get_session(campaign_id, session_id).is_empty():
		return {}
	var t := title.strip_edges()
	var sc := Campaigns.create_scene(campaign_id, session_id, t if not t.is_empty() else I18n.t("New scene"))
	if kind != sc["kind"] and KIND_ICONS.has(kind):
		sc["kind"] = kind
		Campaigns.save_scene(sc)
	return sc


## "Name (copy)", "Name (copy 2)", … in the active language, not colliding with `existing` names.
## A copy suffix already present (English or German) is replaced, not stacked.
static func unique_copy_name(name: String, existing: Array) -> String:
	var base := name
	var rx := RegEx.create_from_string("^(.*) \\((?:copy|Kopie)(?: \\d+)?\\)$")   # i18n-ok
	var m := rx.search(name)
	if m != null:
		base = m.get_string(1)
	var candidate := I18n.t("%s (copy)") % base
	var n := 2
	while existing.has(candidate):
		candidate = I18n.t("%s (copy %d)") % [base, n]
		n += 1
	return candidate

# ================================================================ duplicate

static func _copy_note(entry: Dictionary, campaign_id: String, session_id: String, scene_id: String) -> String:
	var full := Notes.get_note(str(entry.get("id", "")))
	if full.is_empty():
		return ""
	var n := Notes.create_note(campaign_id, str(full["title"]), {
		"type": full.get("type", "note"), "session": session_id, "scene": scene_id,
		"tags": (full.get("tags", []) as Array).duplicate(), "body": full.get("body", ""),
		"player_visible": full.get("player_visible", false),
		"from_path": str(full.get("path", "")),   # integrate (wave 9, notesimg-fix request): copies keep picture links
	})
	var extra: Dictionary = full.get("extra", {})
	if not extra.is_empty():
		n["extra"] = extra.duplicate(true)
		Notes.save_note(n)
	return str(n["id"])


## Deep copy of a scene into (campaign_id, session_id) with new ids for the scene, its handouts
## and encounter entries. Scene notes are copied (handout note links are remapped), files in the
## scene folder are copied except live play state (RUNTIME_FILES). Scene editor (F1): groups, start points and triggers
## get new ids too and every reference follows (triggers → handouts / groups, encounter entries → groups, the copied
## overlays' tokens → entry_id / group_id), see _remap_scene_setup().
static func _clone_scene(scene: Dictionary, campaign_id: String, session_id: String, title: String, order: int) -> Dictionary:
	var src_dir := Campaigns.scene_dir(scene)
	var copy: Dictionary = scene.duplicate(true)
	copy["id"] = Store.new_id()
	copy["campaign_id"] = campaign_id
	copy["session_id"] = session_id
	copy["title"] = title
	copy["order"] = order
	copy["status"] = "planned"
	copy["created"] = Store.now_iso()
	var note_map := {}
	for e in Notes.notes_for_scene(str(scene["id"])):
		var nid := _copy_note(e, campaign_id, session_id, str(copy["id"]))
		if not nid.is_empty():
			note_map[e["id"]] = nid
	var ids := {}   # old id -> new id of everything the scene's own references point at
	for h in copy["handouts"]:
		var old_h := str(h.get("id", ""))
		h["id"] = Store.new_id()
		ids[old_h] = h["id"]
		h["shown"] = false
		if note_map.has(h.get("note_id", "")):
			h["note_id"] = note_map[h["note_id"]]
	for en in copy["encounter"]:
		var old_e := str(en.get("id", ""))
		en["id"] = Store.new_id()
		ids[old_e] = en["id"]
	_remap_scene_setup(copy, ids)
	Campaigns.save_scene(copy)
	var dst_dir := Campaigns.scene_dir(copy)
	for path in Store.walk(src_dir):
		var rel := path.trim_prefix(src_dir).trim_prefix("/")
		if _is_runtime(rel):
			continue
		Store.copy_file(path, dst_dir.path_join(rel))
	for dir in SceneMigration.overlay_dirs(dst_dir):
		_remap_overlay_tokens(dir, ids, note_map)
	return copy


## The scene record, live play state (also the explored fog of the other levels, fog.<level>.png) or a kept damaged file.
static func _is_runtime(rel: String) -> bool:
	return RUNTIME_FILES.has(rel) or rel.begins_with("fog.") or rel.contains(".corrupt-")


## Scene editor (F1) for a copied scene record: groups, start points and triggers get new ids (added to `ids`: old →
## new); encounter entries follow their group, triggers follow handouts / encounter entries / groups
## (SceneFlow.remap_refs). Area / light / door ids stay: they are map or overlay items, copied unchanged.
static func _remap_scene_setup(copy: Dictionary, ids: Dictionary) -> void:
	for key: String in ["groups", "start_points", "triggers"]:
		for it: Variant in (copy.get(key, []) if copy.get(key) is Array else []):
			if it is Dictionary:
				var old := str((it as Dictionary).get("id", ""))
				it["id"] = Store.new_id()
				if not old.is_empty():
					ids[old] = it["id"]
	for en: Variant in (copy.get("encounter", []) if copy.get("encounter") is Array else []):
		if en is Dictionary and ids.has(str((en as Dictionary).get("group_id", ""))):
			en["group_id"] = ids[str(en["group_id"])]
	if copy.get("triggers") is Array:
		SceneFlow.remap_refs(copy["triggers"], ids)


## The copied overlay in `dir`: its own tokens point at the copy's encounter entries and groups (`ids`), its own note
## pins at the copy's scene notes (`notes`: old note id → copied note id; P8). Saved only when something changed.
static func _remap_overlay_tokens(dir: String, ids: Dictionary, notes: Dictionary = {}) -> void:
	var ov := MapOverlay.load_file(dir)
	var levels: Dictionary = ov.get("levels", {}) if ov.get("levels") is Dictionary else {}
	var n := 0
	for lid: Variant in levels:
		var lv: Variant = levels[lid]
		if not (lv is Dictionary) or not ((lv as Dictionary).get("add") is Dictionary):
			continue
		for t: Variant in ((lv as Dictionary)["add"] as Dictionary).get("tokens", []):
			if not (t is Dictionary):
				continue
			for k: String in ["entry_id", "group_id"]:
				var v := str((t as Dictionary).get(k, ""))
				if not v.is_empty() and ids.has(v):
					t[k] = ids[v]
					n += 1
		for pin: Variant in ((lv as Dictionary)["add"] as Dictionary).get("notes", []):
			var nid := str((pin as Dictionary).get("note_id", "")) if pin is Dictionary else ""
			if not nid.is_empty() and notes.has(nid):
				pin["note_id"] = notes[nid]
				n += 1
	if n > 0:
		MapOverlay.save_file(dir, ov, true)


## Duplicate a scene. Same session (default): the copy is placed right after the original.
## Another session of the same campaign: appended at the end. Returns the new scene ({} on failure).
static func duplicate_scene(scene: Dictionary, target_session_id: String = "") -> Dictionary:
	if scene.is_empty():
		return {}
	var cid := str(scene["campaign_id"])
	var sid := target_session_id if not target_session_id.is_empty() else str(scene["session_id"])
	if Campaigns.get_session(cid, sid).is_empty():
		return {}
	var siblings := Campaigns.list_scenes(cid, sid)
	var titles: Array = []
	for sc in siblings:
		titles.append(sc["title"])
	var copy := _clone_scene(scene, cid, sid, unique_copy_name(str(scene["title"]), titles), siblings.size())
	if sid == str(scene["session_id"]):
		var idx := siblings.find(scene)
		if idx >= 0:
			move_scene(copy, sid, idx + 1)
	return copy


## Deep copy of a session (all scenes, session notes) as a new planned session at the end of the
## campaign. The prep checklist is kept with all items unchecked; the date is cleared.
static func duplicate_session(session: Dictionary) -> Dictionary:
	if session.is_empty():
		return {}
	var cid := str(session["campaign_id"])
	var titles: Array = []
	var number := 1
	for s in Campaigns.list_sessions(cid):
		titles.append(s["title"])
		number = maxi(number, Store.i(s["number"]) + 1)
	var title := str(session["title"])
	if is_default_session_title(title, Store.i(session["number"])):
		title = I18n.t("Session %d") % number
	else:
		title = unique_copy_name(title, titles)
	return _clone_session(session, cid, number, title)


static func _clone_session(session: Dictionary, campaign_id: String, number: int, title: String) -> Dictionary:
	var copy: Dictionary = session.duplicate(true)
	copy["id"] = Store.new_id()
	copy["campaign_id"] = campaign_id
	copy["number"] = number
	copy["title"] = title
	copy["status"] = "planned"
	copy.erase("absent")
	copy.erase("attended")
	copy["date"] = ""
	copy["created"] = Store.now_iso()
	for item in copy["prep_checklist"]:
		if item is Dictionary:
			item["done"] = false
	Campaigns.save_session(copy)
	for sc in Campaigns.list_scenes(str(session["campaign_id"]), str(session["id"])):
		_clone_scene(sc, campaign_id, str(copy["id"]), str(sc["title"]), Store.i(sc["order"]))
	for e in Notes.notes_for_session(str(session["id"])):
		# integrate (wave 7): the session log's summary note belongs to the played session, not to a copy
		var tags: Variant = Notes.get_note(str(e["id"])).get("tags", [])
		if tags is Array and JournalSummary.NOTE_TAG in tags:
			continue
		_copy_note(e, campaign_id, str(copy["id"]), "")
	return copy


## Deep copy of a whole campaign (sessions, scenes, notes). Party assignments are kept.
static func duplicate_campaign(campaign: Dictionary) -> Dictionary:
	if campaign.is_empty():
		return {}
	var names: Array = []
	for c in Campaigns.list_campaigns():
		names.append(c["name"])
	var copy: Dictionary = campaign.duplicate(true)
	copy["id"] = Store.new_id()
	copy["name"] = unique_copy_name(str(campaign["name"]), names)
	copy["created"] = Store.now_iso()
	copy["purse"] = {}                       # the money was not doubled
	Campaigns.save_campaign(copy)
	if CampaignCalendar.has_calendar(str(campaign["id"])):
		var cal := CampaignCalendar.read_state(str(campaign["id"])).duplicate(true)
		cal["session_stamps"] = {}             # the copied sessions get new ids
		CampaignCalendar.set_state(str(copy["id"]), cal)
	Atlas.copy_to(str(campaign["id"]), str(copy["id"]))
	for s in Campaigns.list_sessions(str(campaign["id"])):
		_clone_session(s, str(copy["id"]), Store.i(s["number"]), str(s["title"]))
	for e in Notes.list_notes(str(campaign["id"])):
		if str(e["session"]).is_empty() and str(e["scene"]).is_empty():
			_copy_note(e, str(copy["id"]), "", "")
	return copy

# ================================================================ move / reorder

## Write `order` = list index for every scene of the list (saves only scenes that changed).
static func _apply_order(list: Array) -> void:
	for n in list.size():
		var sc: Dictionary = list[n]
		if Store.i(sc["order"]) != n:
			sc["order"] = n
			Campaigns.save_scene(sc)


## Move a scene to `target_session_id` (same campaign) at `index` (position among the OTHER scenes
## of the target session; -1 = end). Also used to reorder inside one session. Scene notes follow.
static func move_scene(scene: Dictionary, target_session_id: String, index: int = -1) -> bool:
	if scene.is_empty():
		return false
	var cid := str(scene["campaign_id"])
	if Campaigns.get_session(cid, target_session_id).is_empty():
		return false
	var old_sid := str(scene["session_id"])
	if old_sid != target_session_id:
		if not Campaigns.move_scene(scene, target_session_id):
			return false
		for e in Notes.notes_for_scene(str(scene["id"])):
			var full := Notes.get_note(str(e["id"]))
			if not full.is_empty():
				full["session"] = target_session_id
				Notes.save_note(full)
		_apply_order(Campaigns.list_scenes(cid, old_sid))
	var list: Array = []
	for sc in Campaigns.list_scenes(cid, target_session_id):
		if sc["id"] != scene["id"]:
			list.append(sc)
	var at := list.size() if index < 0 else mini(index, list.size())
	list.insert(at, scene)
	_apply_order(list)
	return true


## Place `scene` directly before / after `target` (same campaign, any session).
static func move_scene_next_to(scene: Dictionary, target: Dictionary, after: bool) -> bool:
	if scene.is_empty() or target.is_empty() or scene["id"] == target["id"] or scene["campaign_id"] != target["campaign_id"]:
		return false
	var idx := 0
	for sc in Campaigns.list_scenes(str(target["campaign_id"]), str(target["session_id"])):
		if sc["id"] == scene["id"]:
			continue
		if sc["id"] == target["id"]:
			break
		idx += 1
	return move_scene(scene, str(target["session_id"]), idx + (1 if after else 0))


## Move a scene up (-1) / down (+1) inside its session. False at the ends.
static func shift_scene(scene: Dictionary, delta: int) -> bool:
	var list := Campaigns.list_scenes(str(scene["campaign_id"]), str(scene["session_id"]))
	var idx := list.find(scene)
	var to := idx + delta
	if idx < 0 or to < 0 or to >= list.size():
		return false
	return move_scene(scene, str(scene["session_id"]), to)


## Move a session to `index` (position among the OTHER sessions of its campaign) and renumber
## all sessions consecutively starting at the lowest existing number.
static func move_session(session: Dictionary, index: int) -> bool:
	if session.is_empty():
		return false
	var all := Campaigns.list_sessions(str(session["campaign_id"]))
	if all.is_empty():
		return false
	var first := Store.i(all[0]["number"])
	var list: Array = []
	for s in all:
		if s["id"] != session["id"]:
			list.append(s)
	list.insert(clampi(index, 0, list.size()) if index >= 0 else list.size(), session)
	for n in list.size():
		var s: Dictionary = list[n]
		var old := Store.i(s["number"])
		if old != first + n:
			if is_default_session_title(str(s["title"]), old):
				s["title"] = I18n.t("Session %d") % (first + n)
			s["number"] = first + n
			Campaigns.save_session(s)
	return true


static func move_session_next_to(session: Dictionary, target: Dictionary, after: bool) -> bool:
	if session.is_empty() or target.is_empty() or session["id"] == target["id"] or session["campaign_id"] != target["campaign_id"]:
		return false
	var idx := 0
	for s in Campaigns.list_sessions(str(target["campaign_id"])):
		if s["id"] == session["id"]:
			continue
		if s["id"] == target["id"]:
			break
		idx += 1
	return move_session(session, idx + (1 if after else 0))


## Drag & drop rule for the tree. drag / target: {kind, campaign_id, session_id, scene_id}.
## Scenes may be dropped on / next to scenes and on sessions of the same campaign;
## sessions next to sessions of the same campaign.
static func can_drop(drag: Dictionary, target: Dictionary) -> bool:
	if drag.is_empty() or target.is_empty() or drag.get("campaign_id", "") != target.get("campaign_id", "-"):
		return false
	match str(drag.get("kind", "")):
		"scene":
			if target.get("kind", "") == "scene":
				return target.get("scene_id", "") != drag.get("scene_id", "")
			return target.get("kind", "") == "session"
		"session":
			return target.get("kind", "") == "session" and target.get("session_id", "") != drag.get("session_id", "")
	return false

# ================================================================ delete

static func _release_notes(entries: Array, session_id: String) -> void:
	for e in entries:
		if str(e.get("type", "")) == "handout":
			Notes.delete_note(str(e["id"]))
			continue
		var full := Notes.get_note(str(e["id"]))
		if full.is_empty():
			continue
		full["session"] = session_id
		full["scene"] = ""
		if str(full.get("type", "")) == "scene" or (session_id.is_empty() and str(full.get("type", "")) == "session"):
			full["type"] = "note"
		Notes.save_note(full)


## Moves the scene folder to the trash. Text handouts of the scene are trashed too; other scene
## notes are kept as notes of the session.
static func delete_scene(scene: Dictionary) -> void:
	if scene.is_empty():
		return
	var cid := str(scene["campaign_id"])
	var sid := str(scene["session_id"])
	_release_notes(Notes.notes_for_scene(str(scene["id"])), sid)
	Campaigns.delete_scene(scene)
	_apply_order(Campaigns.list_scenes(cid, sid))


## Moves the session folder (with all scenes) to the trash. Notes are kept as campaign notes.
static func delete_session(session: Dictionary) -> void:
	if session.is_empty():
		return
	var cid := str(session["campaign_id"])
	var sid := str(session["id"])
	for sc in Campaigns.list_scenes(cid, sid):
		_release_notes(Notes.notes_for_scene(str(sc["id"])), "")
	_release_notes(Notes.notes_for_session(sid), "")
	Campaigns.delete_session(cid, sid)


## Moves the whole campaign folder (sessions, scenes, campaign notes) to the trash.
static func delete_campaign(campaign: Dictionary) -> void:
	if campaign.is_empty():
		return
	var had_notes := not Notes.list_notes(str(campaign["id"])).is_empty()
	var wid := str(campaign.get("world_id", ""))
	Campaigns.delete_campaign(str(campaign["id"]))
	if had_notes:
		Notes.rescan()
	# its world goes too when nothing else is in it (no other campaign, no wiki page, no map)
	if not wid.is_empty() and Wiki.campaigns_of(wid).is_empty() and Wiki.pages(wid).is_empty() and Atlas.world_maps(wid).is_empty():
		Wiki.delete_world(wid)

# ================================================================ session flow

## First scene (by order) that is not done yet. {} if none.
static func first_unplayed_scene(session: Dictionary) -> Dictionary:
	if session.is_empty():
		return {}
	for sc in Campaigns.list_scenes(str(session["campaign_id"]), str(session["id"])):
		if str(sc["status"]) != "done":
			return sc
	return {}


## Marks the scene active (other active scenes of the session become done), the session running,
## then hands over to Play.start_scene().
static func start_scene(scene: Dictionary) -> void:
	if scene.is_empty():
		return
	var cid := str(scene["campaign_id"])
	var sid := str(scene["session_id"])
	for other in Campaigns.list_scenes(cid, sid):
		if other["id"] != scene["id"] and str(other["status"]) == "active":
			other["status"] = "done"
			Campaigns.save_scene(other)
	if str(scene["status"]) != "active":
		scene["status"] = "active"
		Campaigns.save_scene(scene)
	var session := Campaigns.get_session(cid, sid)
	if not session.is_empty() and str(session["status"]) != "running":
		session["status"] = "running"
		if str(session["date"]).is_empty():
			session["date"] = Store.today()
		Campaigns.save_session(session)
	Play.start_scene(scene)


## Sets the session running (date = today if empty) and starts its first unplayed scene.
## Returns that scene ({} if the session has no unplayed scene — then nothing is started).
static func start_session(session: Dictionary) -> Dictionary:
	if session.is_empty():
		return {}
	WorldContext.set_campaign(str(session["campaign_id"]))     # the campaign played is the current one
	var sc := first_unplayed_scene(session)
	session["status"] = "running"
	if str(session["date"]).is_empty():
		session["date"] = Store.today()
	Campaigns.save_session(session)
	# integrate (wave 7): an explicit start / "Resume" takes the session log (also from another live session)
	SessionLog.start(str(session["campaign_id"]), str(session["id"]))
	if not sc.is_empty():
		start_scene(sc)
	return sc


## Sets the session done (date = today if empty); scenes still marked active become done.
static func finish_session(session: Dictionary) -> void:
	if session.is_empty():
		return
	for sc in Campaigns.list_scenes(str(session["campaign_id"]), str(session["id"])):
		if str(sc["status"]) == "active":
			sc["status"] = "done"
			Campaigns.save_scene(sc)
	session["status"] = "done"
	if str(session["date"]).is_empty():
		session["date"] = Store.today()
	Campaigns.save_session(session)

# ================================================================ progress

## {sessions, sessions_done, scenes, scenes_done, ratio (0..1 over scenes, sessions if no scenes)}
static func campaign_progress(campaign_id: String) -> Dictionary:
	var out := {"sessions": 0, "sessions_done": 0, "scenes": 0, "scenes_done": 0, "ratio": 0.0}
	for s in Campaigns.list_sessions(campaign_id):
		out["sessions"] += 1
		var done := str(s["status"]) == "done"
		if done:
			out["sessions_done"] += 1
		for sc in Campaigns.list_scenes(campaign_id, str(s["id"])):
			out["scenes"] += 1
			if done or str(sc["status"]) == "done":
				out["scenes_done"] += 1
	if int(out["scenes"]) > 0:
		out["ratio"] = float(out["scenes_done"]) / float(out["scenes"])
	elif int(out["sessions"]) > 0:
		out["ratio"] = float(out["sessions_done"]) / float(out["sessions"])
	return out


## {scenes, scenes_done, checklist, checklist_done}
static func session_progress(session: Dictionary) -> Dictionary:
	var out := {"scenes": 0, "scenes_done": 0, "checklist": 0, "checklist_done": 0}
	if session.is_empty():
		return out
	for sc in Campaigns.list_scenes(str(session["campaign_id"]), str(session["id"])):
		out["scenes"] += 1
		if str(sc["status"]) == "done":
			out["scenes_done"] += 1
	for item in session.get("prep_checklist", []):
		if item is Dictionary:
			out["checklist"] += 1
			if bool(item.get("done", false)):
				out["checklist_done"] += 1
	return out


## Number of notes attached to a scene (text handouts are counted as handouts, not notes).
static func scene_note_count(scene_id: String) -> int:
	var n := 0
	for e in Notes.notes_for_scene(scene_id):
		if str(e.get("type", "")) != "handout":
			n += 1
	return n


## The scene's primary note entry (oldest note of type "scene"). {} if there is none yet.
static func primary_scene_note(scene_id: String) -> Dictionary:
	var best := {}
	for e in Notes.notes_for_scene(scene_id):
		if str(e.get("type", "")) == "scene" and (best.is_empty() or str(e["id"]) < str(best["id"])):
			best = e
	return best

# ================================================================ text merge (scene note vs. sync)

## Upper bound of the line-diff table (lines × lines after trimming the common prefix / suffix).
const MERGE_MAX_CELLS := 1_500_000

## Line based three-way merge: `base` is the text both sides started from, `local` the editor's text,
## `remote` the text found on disk (sync pull / Notes view). Returns {ok: bool, text: String}; ok is
## false when both sides changed the same lines differently (text = local then).
static func merge3(base: String, local: String, remote: String) -> Dictionary:
	if local == remote or remote == base:
		return {"ok": true, "text": local}
	if local == base:
		return {"ok": true, "text": remote}
	var b := Array(base.split("\n"))
	var l := Array(local.split("\n"))
	var r := Array(remote.split("\n"))
	var ml := _line_matches(b, l)
	var mr := _line_matches(b, r)
	if ml.is_empty() and not b.is_empty() or mr.is_empty() and not b.is_empty():
		return {"ok": false, "text": local}          # too large to diff
	var out: Array = []
	var bi := 0
	var li := 0
	var ri := 0
	for a in b.size() + 1:
		var la := l.size()
		var ra := r.size()
		if a < b.size():
			if ml[a] < 0 or mr[a] < 0:
				continue                               # not a stable line on both sides
			la = ml[a]
			ra = mr[a]
		var bc := b.slice(bi, a)
		var lc := l.slice(li, la)
		var rc := r.slice(ri, ra)
		if lc == bc:
			out.append_array(rc)
		elif rc == bc or lc == rc:
			out.append_array(lc)
		else:
			return {"ok": false, "text": local}
		if a < b.size():
			out.append(b[a])
		bi = a + 1
		li = la + 1
		ri = ra + 1
	return {"ok": true, "text": "\n".join(PackedStringArray(out))}


## For every line of `a`: the index of the matching line in `b` (longest common subsequence), -1 if
## the line was removed / changed. Empty result = too large to compare.
static func _line_matches(a: Array, b: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(a.size())
	out.fill(-1)
	var pre := 0
	while pre < a.size() and pre < b.size() and a[pre] == b[pre]:
		out[pre] = pre
		pre += 1
	var suf := 0
	while suf < a.size() - pre and suf < b.size() - pre and a[a.size() - 1 - suf] == b[b.size() - 1 - suf]:
		out[a.size() - 1 - suf] = b.size() - 1 - suf
		suf += 1
	var n := a.size() - pre - suf
	var m := b.size() - pre - suf
	if n == 0 or m == 0:
		return out
	if n * m > MERGE_MAX_CELLS:
		return PackedInt32Array()
	# dp[i][j] = LCS length of a[pre+i ..] and b[pre+j ..] (flattened, (n+1) × (m+1))
	var w := m + 1
	var dp := PackedInt32Array()
	dp.resize((n + 1) * w)
	dp.fill(0)
	for i in range(n - 1, -1, -1):
		var ai: Variant = a[pre + i]
		for j in range(m - 1, -1, -1):
			if ai == b[pre + j]:
				dp[i * w + j] = dp[(i + 1) * w + j + 1] + 1
			else:
				dp[i * w + j] = maxi(dp[(i + 1) * w + j], dp[i * w + j + 1])
	var i := 0
	var j := 0
	while i < n and j < m:
		if a[pre + i] == b[pre + j]:
			out[pre + i] = pre + j
			i += 1
			j += 1
		elif dp[(i + 1) * w + j] >= dp[i * w + j + 1]:
			i += 1
		else:
			j += 1
	return out

# ================================================================ dates

static func _days_in_month(y: int, m: int) -> int:
	if m == 2:
		return 29 if (y % 4 == 0 and (y % 100 != 0 or y % 400 == 0)) else 28
	return 30 if m in [4, 6, 9, 11] else 31


## Accepts "2026-12-24", "24.12.2026", "24.12.26", "24.12." (current year). Returns the ISO date
## or "" when the text is empty or not a real calendar date.
static func parse_date(text: String) -> String:
	var t := text.strip_edges()
	if t.is_empty():
		return ""
	var y := 0
	var m := 0
	var d := 0
	if t.contains("."):
		var parts := t.split(".", false)
		if parts.size() < 2 or parts.size() > 3:
			return ""
		for p in parts:
			if not p.strip_edges().is_valid_int():
				return ""
		d = parts[0].to_int()
		m = parts[1].to_int()
		y = parts[2].to_int() if parts.size() == 3 else int(Time.get_date_dict_from_system()["year"])
		if parts.size() == 3 and parts[2].strip_edges().length() <= 2:
			y += 2000
	elif t.contains("-"):
		var parts := t.split("-")
		if parts.size() != 3:
			return ""
		for p in parts:
			if not p.strip_edges().is_valid_int():
				return ""
		y = parts[0].to_int()
		m = parts[1].to_int()
		d = parts[2].to_int()
	else:
		return ""
	if y < 1900 or y > 2200 or m < 1 or m > 12 or d < 1 or d > _days_in_month(y, m):
		return ""
	return "%04d-%02d-%02d" % [y, m, d]


## True for an empty text (= no date) or a parseable date.
static func is_valid_date_input(text: String) -> bool:
	return text.strip_edges().is_empty() or not parse_date(text).is_empty()


## ISO date -> date text in the active language: "2026-12-24" (English), "24.12.2026" (German);
## both forms are accepted by parse_date(). "" stays "", unparseable text is returned unchanged.
static func format_date(iso: String, with_weekday: bool = false) -> String:
	var p := parse_date(iso)
	if p.is_empty():
		return iso
	var out := I18n.t("{y}-{m}-{d}").format({"y": p.substr(0, 4), "m": p.substr(5, 2), "d": p.substr(8, 2)})
	if with_weekday:
		var dict := Time.get_datetime_dict_from_datetime_string(p, true)
		out = "%s, %s" % [I18n.t(str(WEEKDAYS[int(dict.get("weekday", 0)) % 7])), out]
	return out

# ================================================================ small list helpers

## Move the element at `index` by `delta` positions inside `list` (in place). False if impossible.
static func shift_item(list: Array, index: int, delta: int) -> bool:
	var to := index + delta
	if index < 0 or index >= list.size() or to < 0 or to >= list.size() or delta == 0:
		return false
	var item: Variant = list[index]
	list.remove_at(index)
	list.insert(to, item)
	return true


static func checklist_add(session: Dictionary, text: String) -> bool:
	var t := text.strip_edges()
	if t.is_empty():
		return false
	(session["prep_checklist"] as Array).append({"text": t, "done": false})
	return true


## New handout appended to scene.handouts (not saved — call Campaigns.save_scene).
static func add_handout(scene: Dictionary, title: String, asset_id: String = "", note_id: String = "") -> Dictionary:
	var h := Model.handout(title if not title.strip_edges().is_empty() else "Handout")
	h["asset_id"] = asset_id
	h["note_id"] = note_id
	(scene["handouts"] as Array).append(h)
	return h


## Text handout: creates a player-visible note of type "handout" bound to the scene and appends
## a handout that points to it (scene not saved).
static func add_text_handout(scene: Dictionary, title: String, body: String = "") -> Dictionary:
	var note := Notes.create_note(str(scene["campaign_id"]), title, {
		"type": "handout", "session": scene["session_id"], "scene": scene["id"], "body": body, "player_visible": true,
	})
	return add_handout(scene, title, "", str(note["id"]))

# ================================================================ maps from pictures / videos

## Filter for "choose a map for a scene": finished maps plus map pictures and video maps
## (animated battle maps, ARCHITECTURE §6d) that get wrapped into a map on selection.
const MAP_SOURCE_FILTER := {"any": [{"kind": "map"}, {"kind": "image", "category": "map_image"}, {"kind": "video"}]}


## Wrap a library picture or video (animated map) into a new library map with that asset as its
## background. Returns the new map item ({} if `asset` is not an image / video or creation failed).
static func create_map_from_asset(asset: Dictionary, name: String = "") -> Dictionary:
	var kind := str(asset.get("kind", ""))
	var asset_id := str(asset.get("id", ""))
	if asset_id.is_empty() or not (kind in ["image", "video"]):
		return {}
	var title := name.strip_edges()
	if title.is_empty():
		title = str(asset.get("name", I18n.t("New map")))
	var meta: Dictionary = asset.get("meta", {}) if asset.get("meta") is Dictionary else {}
	var w := Store.i(meta.get("w", 0))
	var h := Store.i(meta.get("h", 0))
	var doc := Model.map(title, w if w > 0 else 3000, h if h > 0 else 2000)
	var img := Model.map_image(asset_id)
	if MapFit.wrap_doc(doc, asset, img):
		# wave 11 (fitcore): the picture's alignment record — the map keeps it in its own file from now on
		(doc["images"] as Array).append(img)
		MapPrep.add_to(doc, asset, img)   # the walls and doors prepared on the picture
		return Library.create_item("map", title, {"doc": doc, "tags": ["video"] if kind == "video" else []})
	# integrate (wave 8, mapgap-fix request): a KNOWN cell size (file / confident detection) sets the grid through the
	# picture's grid crossing; an estimate ("estimated" / "please check", also a recognised hex size) is only a start
	# value — the grid stays hidden until the GM calibrates it in the map editor (never a visibly wrong grid).
	var st := MapProps.grid_status(asset)
	var grid_px := float(st.get("px", 0.0))
	if grid_px >= 8.0:
		var known := str(st.get("state", "")) in ["file", "detected"]
		if known or MapProps.item_hex_type(asset).is_empty():
			doc["grid"]["px"] = grid_px
		if known:
			var o := MapProps.wrap_offset(st.get("origin", Vector2.ZERO), grid_px)
			doc["grid"]["offset"] = [snappedf(o.x, 0.01), snappedf(o.y, 0.01)]
		else:
			doc["grid"]["visible"] = false
	(doc["images"] as Array).append(img)
	MapPrep.add_to(doc, asset, img)
	return Library.create_item("map", title, {"doc": doc, "tags": ["video"] if kind == "video" else []})


## wave 12 (KEY library, N7): the map for a picture / video picked as a scene's map. When a map FILE already uses it as
## its background the GM is asked first (LibMapReuse): "Use the existing map 'X'" (default) → that map, "Create another
## map" → create_map_from_asset. No map uses it → created at once. on_done.call(map_item: Dictionary, created: bool)
## ({} when the creation failed); Cancel = on_done is not called.
static func map_for_asset(owner: Node, asset: Dictionary, on_done: Callable, name: String = "") -> void:
	var asset_id := str(asset.get("id", ""))
	LibMapReuse.ask(owner, asset_id, func(mid: String) -> void:
		on_done.call(Library.get_item(mid), false),
		func() -> void:
			on_done.call(create_map_from_asset(asset, name), true))


## Library ids of the video items a map uses as background (empty = static map).
static func map_video_ids(map_id: String) -> Array:
	var out: Array = []
	if map_id.is_empty() or Library.get_item(map_id).is_empty():
		return out
	var doc := Library.load_doc(map_id)
	var images: Variant = doc.get("images", [])
	if images is Array:
		for img in images:
			if img is Dictionary:
				var id := str(img.get("asset_id", ""))
				if not id.is_empty() and str(Library.get_item(id).get("kind", "")) == "video" and not out.has(id):
					out.append(id)
	return out
