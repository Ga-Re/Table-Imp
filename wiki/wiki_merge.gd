class_name WikiMerge
extends RefCounted
## Wiki merge (docs/PLAN-wiki-merge.md §5): steps 5–9 of WikiMigrate, run once at start after a full backup.
##   5 templates     worlds get templates_v2 / categories / templates_on; own kinds become own templates (x_<name>), the old
##                   Markdown templates their start text; every template a world uses is switched on.
##   6 world pages   place -> location / region (regions move to "Regions/"), event.when -> year or date, a one-line NPC voice
##                   becomes a field, ally / enemy / kin / related -> the section "Relations". Unknown fields stay.
##   7 people        every character gets a pc page (dmc_character), every campaign a party page.
##   8 notes         every other note becomes a page: note / inbox / campaign -> note, session / scene / handout / journal /
##                   quest -> their templates, npc / location notes -> note (with a link to the page of the same title).
##   9 links         [[Title]] in texts -> typed links when the title is unique; old app links -> typed links.
## A report (report()) lists what happened and what is open; undo() plays the backup back.
## Report and "waits after undo" belong to the workspace (WikiMigrate.state(): "report", "paused"), like its step.

## App-wide report path of older app versions: read only as the report of the workspace it lies in (a workspace
## without a state of its own; WikiMigrate._detect).
const SETTING_REPORT := "wiki_merge_report"
## App-wide copy of paused() for the current workspace (kept in step by run(), set_paused()) for views that read the
## setting; the workspace's own state is what counts.
const SETTING_PAUSED := "wiki_merge_paused"
const ROOTS := ["notes", "campaigns", "worlds", "people"]
const EXTS := ["md", "json", "canvas"]
const NOTE_KINDS := {"note": "note", "inbox": "note", "campaign": "note", "session": "session_note", "scene": "scene_note",
	"handout": "handout", "journal": "journal", "quest": "quest", "npc": "note", "location": "note"}
const OLD_RELATIONS := {"ally": "ally", "enemy": "enemy", "kin": "kin", "related": "related"}

static var _report: Array = []


## Runs the steps after `done` (the last step done before). Returns the report entries.
static func run(done: int) -> Array:
	_report = []
	if done < 5:
		_try(_step5)
	if done < 6:
		_try(_step6)
	if done < 7:
		_try(_step7)
	if done < 8:
		_try(_step8)
	if done < 9:
		_try(_step9)
	return _report


static func _try(step: Callable) -> void:
	step.call()


static func _add(kind: String, text: String, ids: Array = []) -> void:
	_report.append({"kind": kind, "text": text, "ids": ids})

# ================================================================ backup, report, undo

## Every file of notes, campaigns, worlds and people to <workspace>/backups/wiki-merge-<time>/. Returns the folder.
static func backup() -> String:
	var to := WikiMigrate.new_backup_dir(WikiMigrate.MERGE_BACKUP_PREFIX)
	for rel: String in ROOTS:
		var root := App.ws(rel)
		for f in Store.walk(root, PackedStringArray(EXTS)):
			var dest := to.path_join(rel).path_join(f.trim_prefix(root).trim_prefix("/"))
			Store.ensure_dir(dest.get_base_dir())
			Store.copy_file(f, dest)
	return to


## Store the report next to the backup; the app shows it once (WikiView.show_report).
static func save_report(dir: String, entries: Array) -> void:
	var data := {"version": 1, "time": int(Time.get_unix_time_from_system()), "backup": dir, "entries": entries, "seen": false}
	Store.write_json(dir.path_join("report.json"), data)
	set_report_path(dir.path_join("report.json"))


## The report file of the current workspace's last run ("" = none). A workspace without a report in its state: the
## app-wide one of an older app version when it lies in this workspace.
static func report_path() -> String:
	var st := WikiMigrate.state()
	if st.has("report"):
		return WikiMigrate.abs_path(str(st["report"]))
	var legacy := str(App.get_setting(SETTING_REPORT, ""))
	return legacy if WikiMigrate.in_workspace(legacy) else ""


static func set_report_path(path: String) -> void:
	WikiMigrate.save_state({"report": WikiMigrate.rel_path(path)})


## The last report of the current workspace ({} = none).
static func report() -> Dictionary:
	var p := report_path()
	if p.is_empty() or not FileAccess.file_exists(p):
		return {}
	var d: Variant = Store.read_json(p, {})
	return d if d is Dictionary else {}


static func mark_seen() -> void:
	var r := report()
	if r.is_empty():
		return
	r["seen"] = true
	Store.write_json(report_path(), r)


## The merge of the current workspace was undone and waits until resume().
static func paused() -> bool:
	return bool(WikiMigrate.state().get("paused", false))


static func set_paused(on: bool) -> void:
	WikiMigrate.save_state({"paused": on})
	_mirror_paused()


## The app-wide copy (SETTING_PAUSED) follows the current workspace.
static func _mirror_paused() -> void:
	var on := paused()
	if bool(App.get_setting(SETTING_PAUSED, false)) != on:
		App.set_setting(SETTING_PAUSED, on)


## The backup folder a report names, in THIS workspace: as stored, or (the workspace was moved or copied) the folder of
## that name in its backups. "" = none: a backup of another workspace is never played back here.
static func _backup_dir(dir: String) -> String:
	if dir.is_empty():
		return ""
	if WikiMigrate.in_workspace(dir) and DirAccess.dir_exists_absolute(dir):
		return dir
	var here := App.ws("backups", dir.simplify_path().get_file())
	return here if DirAccess.dir_exists_absolute(here) else ""


## Play the backup of the last run back: files made since are moved to the trash, the saved ones come back. The migration
## of this workspace then waits (paused()) until resume(); the report is marked "undone". Returns false when there is no
## backup.
static func undo() -> bool:
	var r := report()
	var dir := _backup_dir(str(r.get("backup", "")))
	if dir.is_empty():
		return false
	for rel: String in ROOTS:
		var root := App.ws(rel)
		var saved := {}
		for f in Store.walk(dir.path_join(rel), PackedStringArray(EXTS)):
			saved[f.trim_prefix(dir.path_join(rel)).trim_prefix("/")] = f
		for f in Store.walk(root, PackedStringArray(EXTS)):
			var relp := f.trim_prefix(root).trim_prefix("/")
			if not saved.has(relp):
				Store.trash(f)
		for relp: String in saved:
			var dest := root.path_join(relp)
			Store.ensure_dir(dest.get_base_dir())
			Store.copy_file(str(saved[relp]), dest)
	var path := report_path()
	r["undone"] = true                         # a workspace that loses its state is not taken for merged (WikiMigrate._detect)
	Store.write_json(path, r)
	if not path.is_empty() and str(App.get_setting(SETTING_REPORT, "")).simplify_path() == path.simplify_path():
		App.set_setting(SETTING_REPORT, "")    # the app-wide report of an older version: it is no proof of a merge any more
	WikiMigrate.save_state({"step": 4, "paused": true, "report": ""})
	_mirror_paused()
	_reload_all()
	return true


## Start the migration again after undo().
static func resume() -> Array:
	set_paused(false)
	return WikiMigrate.run()


static func _reload_all() -> void:
	Wiki._worlds.clear()
	Notes.rescan()
	NpcStore.reload()
	if Campaigns.has_method("reload"):
		Campaigns.call("reload")
	Wiki.bus().changed.emit("")

# ================================================================ step 5: templates

static func _step5() -> void:
	for w: Dictionary in Wiki.worlds():
		var wid := str(w["id"])
		var keymap := {}
		# own kinds -> own templates (fields line / number / choice 1:1, keys kept: the pages' values stay)
		for k: Variant in (w.get("kinds", []) as Array).duplicate():
			if not (k is Dictionary) or str((k as Dictionary).get("key", "")).is_empty():
				continue
			var label := str(k.get("label", k["key"]))
			var key := WikiTpl.own_key(wid, label)
			var t := WikiTpl.blank(label, key)
			t["icon"] = str(k.get("icon", ""))
			t["words"] = {I18n.language: [WikiTpl.word(label)]}
			for f: Variant in k.get("fields", []):
				if not (f is Dictionary):
					continue
				var fk := WikiTpl.safe_key(str(f.get("key", f.get("label", ""))))
				if fk.is_empty():
					continue
				var type := {"line": "text", "number": "number", "choice": "select"}.get(str(f.get("type", "line")), "text") as String
				var nf := {"key": fk, "label": str(f.get("label", fk)), "type": type}
				if type == "select":
					nf["sources"] = [{"kind": "options", "options": (f.get("options", []) as Array).duplicate(true)}]
				(t["fields"] as Array).append(nf)
			var rec := WikiTpl.sanitize(t)
			for x: String in ["builtin", "modified", "retired"]:
				rec.erase(x)
			var wr := Wiki.get_world(wid)
			if not (wr.get("templates_v2") is Dictionary):
				wr["templates_v2"] = {}
			wr["templates_v2"][key] = {"own": rec, "retired": []}
			if not (wr.get("templates_on") is Dictionary):
				wr["templates_on"] = {}
			wr["templates_on"][key] = true
			Wiki.save_world(wr)
			keymap[str(k["key"])] = key
			_add("template", I18n.t("Own kind “%s” became an own template") % label)
		# their pages follow
		if not keymap.is_empty():
			for p: Dictionary in Wiki.pages(wid):
				var raw := str((p.get("extra", {}) as Dictionary).get("dmc_kind", ""))
				if keymap.has(raw):
					var n := Notes.get_note(str(p["id"]))
					n["extra"]["dmc_kind"] = keymap[raw]
					Notes.save_note(n)
		# old Markdown templates -> start texts
		var wr2 := Wiki.get_world(wid)
		var old: Dictionary = (wr2.get("templates", {}) as Dictionary).duplicate()
		for kk: Variant in old:
			var key := Wiki.norm_kind(str(keymap.get(str(kk), kk)))
			if WikiTpl.exists(wid, key) and old[kk] is String:
				var t := WikiTpl.get_tpl(wid, key)
				t["start"] = str(old[kk])
				WikiTpl.save_tpl(wid, t)
		wr2 = Wiki.get_world(wid)
		wr2["templates"] = {}
		wr2["kinds"] = []
		WikiTpl._stored_categories(wr2)
		Wiki.save_world(wr2)

# ================================================================ step 6: world pages

static func _step6() -> void:
	for w: Dictionary in Wiki.worlds():
		var wid := str(w["id"])
		var used := {}
		for p: Dictionary in Wiki.pages(wid):
			var id := str(p["id"])
			var n := Notes.get_note(id)
			if n.is_empty():
				continue
			var extra: Dictionary = n["extra"]
			var raw := str(extra.get("dmc_kind", ""))
			var changed := false
			if raw == "place":
				var region := str(extra.get("category", "")) == "region"
				extra["dmc_kind"] = "region" if region else "location"
				if region:
					extra.erase("category")
				changed = true
			var kind := str(extra["dmc_kind"])
			used[kind] = true
			if kind == "event" and extra.has("when"):
				var when := str(extra["when"]).strip_edges()
				if when.is_valid_int():
					extra["year"] = int(when)
				elif not when.is_empty():
					extra["date"] = when
				extra.erase("when")
				changed = true
			if kind == "npc":
				var texts := WikiNpc.texts_of(str(n["body"]))
				var voice := str(texts.get("voice", "")).strip_edges()
				if not voice.is_empty() and not voice.contains("\n") and str(extra.get("voice", "")).is_empty():
					extra["voice"] = voice
					n["body"] = WikiNpc.with_texts(str(n["body"]), {"voice": ""})
					changed = true
			# ally / enemy / kin / related -> the section "Relations"
			var rels: Array = []
			for old: String in OLD_RELATIONS:
				var v: Variant = extra.get(old)
				if v == null:
					continue
				for item: Variant in (v if v is Array else [v]):
					var t := Wiki._title_of_link(str(item))
					if t.is_empty():
						continue
					var tid := Wiki.find(wid, t)
					var tn := Notes.get_note(tid) if not tid.is_empty() else {}
					rels.append({"kind": OLD_RELATIONS[old], "name": str(tn.get("title", t)), "type": Wiki.kind_of(tn) if not tn.is_empty() else "",
						"id": tid, "note": ""})
				extra.erase(old)
				changed = true
			if not rels.is_empty():
				var have := WikiRelations.of_page(n)
				WikiRelations.set_on_page(n, have + rels)
			if changed:
				Notes.save_note(n)
			# regions get their own folder
			if kind == "region" and raw == "place":
				var folder := "%s/%s" % [Wiki.get_world(wid)["folder"], WikiTplStd.FOLDERS["region"]]
				if str(n.get("folder", "")) != folder and str(n.get("campaign", "")).is_empty():
					Notes.move_note(id, folder)
		# every template the world uses is switched on (deity brings "Faith & cultures")
		var wr := Wiki.get_world(wid)
		if not (wr.get("templates_on") is Dictionary):
			wr["templates_on"] = {}
		for k: String in used:
			if WikiTpl.exists(wid, k) and not WikiTpl.is_on(wid, k):
				wr["templates_on"][k] = true
				_add("template", I18n.t("Template “%s” switched on: the world uses it") % I18n.t(str(WikiTpl.get_tpl(wid, k)["label"])))
		Wiki.save_world(wr)

# ================================================================ step 7: characters and parties

static func _step7() -> void:
	var general := ""
	for ch: Dictionary in Campaigns.list_characters():
		var full := Campaigns.get_character(str(ch["id"]))
		if full.is_empty() or not str(full.get("page_id", "")).is_empty() and Notes.has_note(str(full["page_id"])):
			continue
		if not TypeLinks.page_of_character(str(full["id"])).is_empty():
			full["page_id"] = TypeLinks.page_of_character(str(full["id"]))
			Campaigns.save_character(full)
			continue
		var cid := ""
		for c: Dictionary in Campaigns.list_campaigns():
			if (c.get("character_ids", []) as Array).has(str(full["id"])):
				cid = str(c["id"])
				break
		var wid := str(Wiki.world_of(cid).get("id", "")) if not cid.is_empty() else ""
		if wid.is_empty():
			if general.is_empty():
				general = str(Wiki.general_world()["id"])
			wid = general
		var page := pc_page(wid, cid, full)
		if not page.is_empty():
			_add("pc", I18n.t("Character “%s” got a page") % str(full["name"]), [str(page["id"])])
	for c: Dictionary in Campaigns.list_campaigns():
		if party_page(str(c["id"])).is_empty():
			var p := make_party(str(c["id"]))
			if not p.is_empty():
				_add("party", I18n.t("Campaign “%s” got a party page") % str(c["name"]), [str(p["id"])])


## A pc page for a character (in its campaign, else in the world). The character's notes become the page's text.
static func pc_page(wid: String, cid: String, ch: Dictionary) -> Dictionary:
	var title := Wiki.unique_title(wid, str(ch.get("name", "")))
	var w := Wiki.get_world(wid)
	if w.is_empty():
		return {}
	var folder := WikiScope.folder_for(wid, "pc", "campaign" if not cid.is_empty() else "world")
	var n := Notes.create_note(cid, title, {"folder": folder, "type": "note", "body": str(ch.get("notes", "")).strip_edges()})
	n["extra"] = {"dmc_world": wid, "dmc_kind": "pc", TypeLinks.CHARACTER_KEY: str(ch["id"])}
	var player := Campaigns.get_player(str(ch.get("player_id", "")))
	if not player.is_empty():
		n["extra"]["player"] = str(player.get("name", ""))
		n["extra"]["dmc_ref_player"] = "player/" + str(player["id"])
	Notes.save_note(n)
	ch["page_id"] = str(n["id"])
	Campaigns.save_character(ch)
	return n


## The party page of a campaign ({} = none yet).
static func party_page(cid: String) -> Dictionary:
	for n: Dictionary in Notes.list_notes(cid):
		if Wiki.kind_of(n) == "party":
			return n
	return {}


static func make_party(cid: String) -> Dictionary:
	var c := Campaigns.get_campaign(cid)
	var w := Wiki.world_of(cid)
	if c.is_empty() or w.is_empty():
		return {}
	var wid := str(w["id"])
	var title := Wiki.unique_title(wid, I18n.t("Party of %s") % str(c["name"]))
	var n := Notes.create_note(cid, title, {"folder": WikiScope.folder_for(wid, "party", "campaign"), "type": "note"})
	n["extra"] = {"dmc_world": wid, "dmc_kind": "party"}
	Notes.save_note(n)
	return n

# ================================================================ step 8: notes -> pages

static func _step8() -> void:
	var general := ""
	for e: Dictionary in Notes.list_notes("*"):
		if Wiki.is_page(e):
			continue
		var n := Notes.get_note(str(e["id"]))
		if n.is_empty():
			continue
		var cid := str(n.get("campaign", ""))
		var wid := ""
		if not cid.is_empty():
			wid = str(Wiki.world_of(cid).get("id", ""))
		if wid.is_empty():
			if general.is_empty():
				general = str(Wiki.general_world()["id"])
			wid = general
		var type := str(n.get("type", "note"))
		# a same title as a page: a possible double
		var same := Wiki.find(wid, str(n["title"]))
		_mark(n, wid)
		if (type == "npc" or type == "location") and not same.is_empty():
			var page := Notes.get_note(same)
			n["body"] = "%s\n\n%s" % [TypeLinks.make(str(page["title"]), Wiki.kind_of(page), same), str(n["body"])]
		Notes.save_note(n)
		if not same.is_empty():
			_add("duplicate", I18n.t("“%s” has the title of a page: possibly a double") % str(n["title"]), [str(n["id"]), same])


## World and template of a plain note (by its type), with its session / scene as fields.
static func _mark(n: Dictionary, wid: String) -> void:
	var cid := str(n.get("campaign", ""))
	var type := str(n.get("type", "note"))
	if not (n.get("extra") is Dictionary):
		n["extra"] = {}
	n["extra"]["dmc_world"] = wid
	n["extra"]["dmc_kind"] = str(NOTE_KINDS.get(type, "note"))
	if type == "session" and not str(n.get("session", "")).is_empty():
		n["extra"]["session"] = _session_title(cid, str(n["session"]))
		n["extra"]["dmc_ref_session"] = "session/" + str(n["session"])
	if type == "scene" and not str(n.get("scene", "")).is_empty():
		var sc := Campaigns.find_scene(str(n["scene"]))
		n["extra"]["scene"] = str(sc.get("title", ""))
		n["extra"]["dmc_ref_scene"] = "scene/" + str(n["scene"])


## After the merge every note is a wiki entry: a note made elsewhere later (generators, scene notes, the sync …)
## joins the wiki of its campaign's world (no campaign: the general world). True when it was changed.
static func adopt(id: String) -> bool:
	var n := Notes.get_note(id)
	if n.is_empty() or Wiki.is_page(n):
		return false
	var cid := str(n.get("campaign", ""))
	var by_folder := _from_folder(n)
	var wid := str(by_folder[0])
	if wid.is_empty() and not cid.is_empty():
		wid = str(Wiki.world_of(cid).get("id", ""))
	if wid.is_empty():
		wid = str(Wiki.general_world().get("id", ""))
	if wid.is_empty():
		return false
	_mark(n, wid)
	var kind := str(n["extra"].get("dmc_kind", "")) if str(by_folder[1]).is_empty() else str(by_folder[1])
	# a page made in a sync target that names its template itself (dmc_kind) keeps it
	var own := str((Notes.get_note(id).get("extra", {}) as Dictionary).get("dmc_kind", ""))
	if not own.is_empty() and WikiTpl.exists(wid, own):
		kind = own
	n["extra"]["dmc_kind"] = kind
	WikiMigrate.upgrade_page(n)                # a text population becomes the number (as WikiMigrate step 10 does)
	Notes.save_note(n)
	ensure_people(id)
	return true


## [world id, template key] of a note by its folder: "<world folder>/<template folder>/…" or, in a campaign,
## "Wiki/<template folder>/…" ("" = not known).
static func _from_folder(n: Dictionary) -> Array:
	var folder := str(n.get("folder", "")).strip_edges()
	var cid := str(n.get("campaign", ""))
	var wid := ""
	var rest := ""
	for w: Dictionary in Wiki.worlds():
		var wf := str(w.get("folder", ""))
		if not wf.is_empty() and (folder == wf or folder.begins_with(wf + "/")):
			wid = str(w["id"])
			rest = folder.substr(wf.length()).trim_prefix("/")
			break
	if wid.is_empty() and not cid.is_empty() and folder.begins_with(WikiScope.CAMPAIGN_FOLDER + "/"):
		wid = str(Wiki.world_of(cid).get("id", ""))
		rest = folder.substr(WikiScope.CAMPAIGN_FOLDER.length() + 1)
	if wid.is_empty() or rest.is_empty():
		return [wid, ""]
	var first := rest.get_slice("/", 0).to_lower()
	for key: String in WikiTpl.keys(wid):
		if WikiScope.template_folder(wid, key).to_lower() == first:
			return [wid, key]
	return [wid, ""]


## An NPC / enemy page gets its NPC data, a player character page its character sheet — also when the page is the
## copy of another one (made in a sync target or by hand): then the copy gets copies (portrait, stat block, actions;
## the sheet with no player, in the same campaigns). True when something was made.
static func ensure_people(id: String) -> bool:
	var n := Notes.get_note(id)
	if n.is_empty() or n.has("blank") or not Wiki.is_page(n):
		return false
	var kind := Wiki.kind_of(n)
	if kind in ["npc", "enemy"]:
		var owner := NpcStore.get_npc(str(Wiki.field(n, "dmc_npc")))
		if not owner.is_empty() and str(owner.get("page_id", "")) == id:
			return false
		var doc := NpcStore.blank(str(n["title"]))
		doc.merge(WikiNpc.read(n), true)
		doc["page_id"] = id
		if not owner.is_empty():
			for k: String in ["portrait_asset", "token_asset", "token_crop", "statblock", "campaign_ids"]:
				if owner.has(k):
					doc[k] = (owner[k] as Variant).duplicate(true) if owner[k] is Dictionary or owner[k] is Array else owner[k]
			var acts: Array = []
			for a: Dictionary in NpcActions.of(owner):
				var c := a.duplicate(true)
				c["id"] = Store.new_id()
				c["used"] = 0
				acts.append(c)
			doc["actions"] = acts
		else:
			var camps: Array = Wiki.campaigns_of(Wiki.world_id_of(n))
			if not camps.is_empty():
				doc["campaign_ids"] = [str(WikiScope.campaign_of(n)) if not WikiScope.campaign_of(n).is_empty() else str(camps[0]["id"])]
		NpcStore.save(doc)
		return true
	if kind == "pc":
		var ch_id := str(Wiki.field(n, TypeLinks.CHARACTER_KEY))
		var ch := Campaigns.get_character(ch_id)
		if not ch.is_empty() and (str(ch.get("page_id", "")) == id or str(ch.get("page_id", "")).is_empty()):
			if str(ch.get("page_id", "")).is_empty():
				ch["page_id"] = id
				Campaigns.save_character(ch)
			return false
		var copy := Model.character(str(n["title"])) if ch.is_empty() else ch.duplicate(true)
		copy["id"] = Store.new_id()
		copy["name"] = str(n["title"])
		copy["page_id"] = id
		copy["player_id"] = ""
		Campaigns.save_character(copy)
		var cid := WikiScope.campaign_of(n)
		for c: Dictionary in Campaigns.list_campaigns():
			if (c.get("character_ids", []) as Array).has(ch_id) or str(c["id"]) == cid:
				var full := Campaigns.get_campaign(str(c["id"]))
				if PeopleUtil.set_membership(full, str(copy["id"]), true):
					Campaigns.save_campaign(full)
		n["extra"][TypeLinks.CHARACTER_KEY] = str(copy["id"])
		(n["extra"] as Dictionary).erase("player")
		(n["extra"] as Dictionary).erase("dmc_ref_player")
		Notes.save_note(n)
		return true
	return false


## After a sync run: notes it brought in join the wiki, copies of people pages get their own NPC / sheet, a text
## population becomes the number (WikiMigrate.upgrade_page). Returns how many entries got NPC data or a sheet.
static func after_sync(new_ids: Array) -> int:
	if not merged() or new_ids.is_empty():
		return 0
	var made := 0
	for id: Variant in new_ids:
		var n := Notes.get_note(str(id))
		if n.is_empty():
			continue
		if not Wiki.is_page(n):
			adopt(str(id))
			continue
		if WikiMigrate.upgrade_page(n):            # a page made in the target with a text population
			Notes.save_note(n)
		if ensure_people(str(id)):
			made += 1
	return made


## Every note that is no wiki entry yet joins the wiki (after the merge). Returns how many.
static func adopt_all() -> int:
	if not merged():
		return 0
	var n := 0
	for e: Dictionary in Notes.list_notes("*"):
		if not Wiki.is_page(e) and adopt(str(e["id"])):
			n += 1
	return n


## True once the merge has run in the current workspace (and was not undone).
static func merged() -> bool:
	var st := WikiMigrate.state()
	return int(st.get("step", 0)) >= WikiMigrate.STEP and not bool(st.get("paused", false))


static func _session_title(cid: String, sid: String) -> String:
	var s := Campaigns.get_session(cid, sid)
	return CampaignOps.session_label(s) if not s.is_empty() else ""

# ================================================================ step 9: links

static func _step9() -> void:
	var by_world := {}
	for e: Dictionary in Notes.list_notes("*"):
		var wid := Wiki.world_id_of(e)
		if not by_world.has(wid):
			by_world[wid] = []
		(by_world[wid] as Array).append(e)
	var missing := {}
	var ambiguous := {}
	for wid: String in by_world:
		var pages: Array = by_world[wid]
		for e: Dictionary in pages:
			var n := Notes.get_note(str(e["id"]))
			if n.is_empty():
				continue
			var res := convert_links(str(n["body"]), pages, str(n.get("campaign", "")))
			for t: String in res["missing"]:
				missing[t] = missing.get(t, []) + [str(n["id"])]
			for t: String in res["ambiguous"]:
				ambiguous[t] = ambiguous.get(t, []) + [str(n["id"])]
			if str(res["text"]) != str(n["body"]):
				n["body"] = res["text"]
				Notes.save_note(n)
	for t: String in ambiguous:
		_add("ambiguous", I18n.t("[[%s]] stays: several pages have this title") % t, ambiguous[t])
	for t: String in missing:
		_add("missing", I18n.t("[[%s]] stays: no page has this title") % t, missing[t])


## {text, missing: [titles], ambiguous: [titles]}: [[Title]] / [[Title|Shown]] -> typed links when exactly one page of the
## world (and of the note's campaign or the world level) has the title; old app links -> typed links. Pictures (![[…]]),
## links with a heading ([[Title#Part]]) and code stay.
static func convert_links(md: String, pages: Array, cid: String) -> Dictionary:
	var titles := {}
	for p: Dictionary in pages:
		var pc := str(p.get("campaign", ""))
		if not pc.is_empty() and pc != cid:
			continue
		var key := str(p["title"]).strip_edges().to_lower()
		titles[key] = titles.get(key, []) + [p]
	var missing: Array = []
	var ambiguous: Array = []
	var out := PackedStringArray()
	var fence := false
	var rx := RegEx.create_from_string("(!?)\\[\\[([^\\]\\n]+)\\]\\]")
	for line in md.split("\n"):
		var t := line.strip_edges()
		if t.begins_with("```") or t.begins_with("~~~"):
			fence = not fence
			out.append(line)
			continue
		if fence:
			out.append(line)
			continue
		var res := line
		var ms := rx.search_all(line)
		for i in range(ms.size() - 1, -1, -1):
			var m: RegExMatch = ms[i]
			if m.get_string(1) == "!" or m.get_string(2).contains("#"):
				continue
			var inner := m.get_string(2)
			var title := inner.get_slice("|", 0).strip_edges()
			var shown := inner.get_slice("|", 1).strip_edges() if inner.contains("|") else title
			var hits: Array = titles.get(title.to_lower(), [])
			if hits.size() == 1:
				var p: Dictionary = hits[0]
				res = res.substr(0, m.get_start()) + TypeLinks.make(shown, Wiki.kind_of(p), str(p["id"])) + res.substr(m.get_end())
			elif hits.is_empty():
				if not missing.has(title):
					missing.append(title)
			elif not ambiguous.has(title):
				ambiguous.append(title)
		# old app links
		if res.contains("(dmc:"):
			var found := TypeLinks.find_all(res)
			for i in range(found.size() - 1, -1, -1):
				var l: Dictionary = found[i]
				var target := TypeLinks.href(str(l["type"]), str(l["id"])) if not l.has("cid") else "dmc:place/%s/%s" % [l["cid"], l["id"]]
				var now := TypeLinks.modernize(target)
				if not now.is_empty():
					var nl := TypeLinks.parse(now)
					res = res.substr(0, int(l["start"])) + TypeLinks.make(str(l["name"]), str(nl["type"]), str(nl["id"])) + res.substr(int(l["end"]))
		out.append(res)
	return {"text": "\n".join(out), "missing": missing, "ambiguous": ambiguous}
