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
##   steps 5–9: the wiki merge (WikiMerge): templates, world pages, characters and parties, notes as pages, typed links;
##           with a backup of its own and a report. After WikiMerge.undo() they wait until WikiMerge.resume().
##   step 10: "Population" is a number field (WikiTplStd.POPULATION) with "Population note" after it: changed place
##           templates and own place templates (category "Places") that still have the text field get both, the pages'
##           texts become numbers (parse_number); what was more than the number stays as the note. Runs after the merge,
##           in its backup and report. A workspace merged before: a backup only when something is to convert, the entries
##           join the merge report; without one they get a report of their own that has nothing to undo (its backup
##           would be merged data already).
## Pages that come in later (a sync, a package, notes joining the wiki, another workspace) are converted the same way:
## upgrade_page / upgrade_pages / upgrade_all_pages (WikiMerge.adopt, after_sync, PkgWorld, NotesSync, run()).
## Numbers in the app: parse_number reads them (the one reader), format_number writes them in the UI language
## (12.000 / 12,000), typed_number is what a number field of the page editor stores.
##
## Every workspace keeps its own state (state(): the step it is at, whether its merge waits, the report of its last run)
## in its own file, so a switch to another workspace migrates that one from where IT is. Older app versions kept one
## app-wide value (SETTING, WikiMerge.SETTING_PAUSED / SETTING_REPORT): a second workspace was then taken for migrated.
## A workspace without the state gets it from its own data at its first run() (_detect).

const STEP := 10                         # the last step this app version knows
## App-wide step of older app versions (one value for every workspace). Not read or written any more: _detect decides.
const SETTING := "world_migration"
## The workspace's own file (App makes it) and the key of the state in it: {"step": int, "paused": bool, "report": the
## report of the last run, relative to the workspace ("" = none)}.
const STATE_FILE := "workspace.json"
const STATE_KEY := "wiki_migration"
## Backup folders of the merge (WikiMerge.backup) in <workspace>/backups/: their report.json tells that a merge ran here.
const MERGE_BACKUP_PREFIX := "wiki-merge-"
## Templates only the merge (or an app version after it) makes pages of.
const MERGE_ONLY_KINDS := ["pc", "party"]
## The kinds of pages before the merge (own kinds aside: a world's "kinds", _before_merge). A page of any other
## template (location, region, note, an own x_… template …) was written by the merge or an app version after it.
const OLD_KINDS := ["place", "npc", "quest", "questline", "faction", "item", "event", "deity"]
## Keys of a world file that only the merge (step 5) or an app version after it writes.
const MERGE_ONLY_WORLD_KEYS := ["categories", "templates_v2", "templates_on", "smart_folders", "folder_looks"]
## Words after a number that multiply it ("1,2 Mio.", "12k", "12 Tsd.", "2 billion"); lower case, without the dot. A
## bare "m" is not one ("3 m" is three metres); an upper-case "M" right after the number is ("3M", MILLION_MARK).
const MULTIPLIERS := {"k": 1000, "tsd": 1000, "tausend": 1000, "thousand": 1000, "thousands": 1000,
	"mio": 1000000, "mill": 1000000, "million": 1000000, "millions": 1000000, "millionen": 1000000, "mn": 1000000,
	"mrd": 1000000000, "milliarde": 1000000000, "milliarden": 1000000000, "billion": 1000000000, "billions": 1000000000, "bn": 1000000000}
const MILLION_MARK := "M"
## Group separators that are never a decimal point: space, no-break spaces, apostrophes ("12 000", "12'000").
const GROUP_MARKS := [" ", "\u00a0", "\u202f", "\u2009", "'", "\u2019"]
## [group mark, decimal mark] by the first two letters of the UI language; other languages write like English.
const NUMBER_MARKS := {"en": [",", "."], "de": [".", ","], "fr": ["\u202f", ","], "es": [".", ","], "it": [".", ","],
	"nl": [".", ","], "pt": [".", ","]}
## Whole numbers get group marks from five digits on: 2400 stays "2400", 12000 becomes "12.000" / "12,000".
const GROUP_DIGITS := 5
## Number fields that hold years never get group marks (keys, and keys containing "year" / "jahr").
const YEAR_KEYS := ["year", "start", "end"]

static var _rx_number: RegEx
static var _rx_word: RegEx
static var _rx_range: RegEx


## Brings the current workspace to the newest step (call at start and after a workspace switch). Returns the steps done.
static func run() -> Array:
	if not has_state():
		save_state(_detect())
	var out := _run()
	WikiMerge._mirror_paused()
	return out


static func _run() -> Array:
	var done := step()
	var out: Array = []
	if done >= STEP:
		WikiMerge.adopt_all()                # notes made outside the wiki since (older app, sync, other device) join it
		upgrade_all_pages()                  # pages with a text population since (sync, another workspace, older app)
		return out
	var needs := not Campaigns.list_campaigns().is_empty() or NpcStore.count() > 0
	if needs and done < 4:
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
	if WikiMerge.paused():
		set_step(4)
		return out
	if done >= 9:
		_after_merge_step10()
	else:
		var data := not Notes.list_notes("*").is_empty() or not Campaigns.list_campaigns().is_empty() or not Campaigns.list_characters().is_empty()
		var dir := WikiMerge.backup() if data else ""
		var entries: Array = WikiMerge.run(maxi(done, 4)).duplicate()
		entries.append_array(_step10())
		if data:
			WikiMerge.save_report(dir, entries)
	for s in range(maxi(done, 4) + 1, STEP + 1):
		out.append(s)
	set_step(STEP)
	return out

# ================================================================ the state of a workspace

## The migration state of the current workspace ({} = none yet: a workspace of an older app version).
static func state() -> Dictionary:
	var meta: Variant = Store.read_json(App.ws(STATE_FILE), {})
	var s: Variant = (meta as Dictionary).get(STATE_KEY) if meta is Dictionary else null
	return (s as Dictionary).duplicate() if s is Dictionary else {}


static func has_state() -> bool:
	return state().has("step")


## The step the current workspace is at (0 = none known yet).
static func step() -> int:
	return int(state().get("step", 0))


static func set_step(n: int) -> void:
	save_state({"step": n})


## Changes keys of the current workspace's state (the other keys of its file stay).
static func save_state(changes: Dictionary) -> void:
	var path := App.ws(STATE_FILE)
	var meta: Variant = Store.read_json(path, {})
	var m: Dictionary = meta if meta is Dictionary else {}
	if m.is_empty():
		m = {"dmc_workspace": 1, "created": Store.now_iso()}
	var s: Dictionary = m[STATE_KEY] if m.get(STATE_KEY) is Dictionary else {}
	s.merge(changes, true)
	m[STATE_KEY] = s
	Store.write_json(path, m)


## The workspace as an older app version left it: without a state of its own (the next run() decides from its data).
static func clear_state() -> void:
	var path := App.ws(STATE_FILE)
	var meta: Variant = Store.read_json(path, {})
	if meta is Dictionary and (meta as Dictionary).has(STATE_KEY):
		(meta as Dictionary).erase(STATE_KEY)
		Store.write_json(path, meta)


## A path inside the current workspace (simplified, "" = none).
static func in_workspace(path: String) -> bool:
	return not path.is_empty() and path.simplify_path().begins_with(App.ws().simplify_path() + "/")


## A path as the state keeps it: relative inside the workspace (it may be moved or copied), else as it is.
static func rel_path(path: String) -> String:
	return path.simplify_path().substr(App.ws().simplify_path().length() + 1) if in_workspace(path) else path


static func abs_path(path: String) -> String:
	return path if path.is_empty() or path.is_absolute_path() else App.ws(path)


## The state of a workspace that has none yet (made by an older app version), from its own data – never from the one
## app-wide step of older versions, which told how far the workspace was that was open then:
##   nothing in it                                         -> the newest step (nothing to migrate)
##   the app-wide report of an older version lies in it   -> merged: the merge (or step 10) ran here last, not undone
##   the newest merge report in its backups is undone      -> waits (below): undo put the data from before the merge back
##   data the merge always converts (_before_merge)        -> not merged
##   data only the merge makes (_after_merge)              -> merged
##   anything else                                         -> not merged
## Merged: 9 when a world has not had the template part of step 10 (step 10 then runs with its backup and report), else
## STEP (pages with a text population that came in since are converted as at every start); the newest merge report in its
## backups is its report.
## Not merged although a merge report lies in its backups: the merge ran here and was undone – it waits (paused) and
## nothing runs until the GM starts it ("Merge now"). Else steps 1–3 run where the data still needs them.
static func _detect() -> Dictionary:
	if not _has_data():
		return {"step": STEP, "paused": false, "report": ""}
	var legacy := str(App.get_setting(WikiMerge.SETTING_REPORT, ""))
	var report := legacy if in_workspace(legacy) and FileAccess.file_exists(legacy) and not _undone(legacy) else ""
	var newest := _newest_report(true)
	if report.is_empty() and not newest.is_empty() and _undone(newest):
		# steps 1–4 of this app version wrote that data, so it may look like the merged app's: the undo decides
		return {"step": 4, "paused": true, "report": ""}
	var merged := not report.is_empty() or (not _before_merge() and _after_merge())
	if merged:
		if report.is_empty():
			report = _newest_report(false)
		return {"step": 9 if templates_need_step10() else STEP, "paused": false, "report": rel_path(report)}
	if not _newest_report(true).is_empty():
		return {"step": 4, "paused": true, "report": ""}
	return {"step": _done_before_merge(), "paused": false, "report": ""}


static func _has_data() -> bool:
	return not Campaigns.list_campaigns().is_empty() or not Campaigns.list_characters().is_empty() or NpcStore.count() > 0 \
		or not Notes.list_notes("*").is_empty() or not _world_files().is_empty()


## The world files as they are on disk (the cached worlds may hold keys nothing saved yet).
static func _world_files() -> Array:
	var out: Array = []
	for f in Store.list_files(Wiki.worlds_dir(), "json"):
		var w: Variant = Store.read_json(Wiki.worlds_dir().path_join(f), {})
		if w is Dictionary:
			out.append(w)
	return out


## Data the merge always converts and no app version writes after it: a world with own kinds or old Markdown
## templates, a page of the old kind "place", an event with the old field "when".
static func _before_merge() -> bool:
	for w: Dictionary in _world_files():
		if w.get("kinds") is Array and not (w["kinds"] as Array).is_empty():
			return true
		if w.get("templates") is Dictionary and (w["templates"] as Dictionary).values().any(func(v: Variant) -> bool: return v is String):
			return true
	for e: Dictionary in Notes.list_notes("*"):
		if not Wiki.is_page(e):
			continue
		var extra: Dictionary = e["extra"]
		var kind := str(extra.get("dmc_kind", ""))
		if kind == "place" or (kind == "event" and extra.has("when")):
			return true
	return false


## Data only the merge (or an app version after it) makes: a world that stores its templates, their categories or
## smart folders (MERGE_ONLY_WORLD_KEYS), a page of a template that was no kind before (a location, a note page, an own
## x_… template; a player character, a party).
static func _after_merge() -> bool:
	for w: Dictionary in _world_files():
		if MERGE_ONLY_WORLD_KEYS.any(func(k: String) -> bool: return w.has(k)):
			return true
	for e: Dictionary in Notes.list_notes("*"):
		if not Wiki.is_page(e):
			continue
		var kind := str((e["extra"] as Dictionary).get("dmc_kind", ""))
		if MERGE_ONLY_KINDS.has(kind) or (not kind.is_empty() and not OLD_KINDS.has(kind)):
			return true
	return false


## A report whose merge was undone (WikiMerge.undo marks it).
static func _undone(report_file: String) -> bool:
	var r: Variant = Store.read_json(report_file, null)
	return r is Dictionary and bool((r as Dictionary).get("undone", false))


## The newest report of a merge (or of step 10) in the workspace's backups ("" = none); include_undone: also one whose
## merge was undone.
static func _newest_report(include_undone: bool) -> String:
	var best := ""
	var best_time := -1
	var root := App.ws("backups")
	for d: String in Store.list_dirs(root):
		if not d.begins_with(MERGE_BACKUP_PREFIX):
			continue
		var p := root.path_join(d).path_join("report.json")
		var r: Variant = Store.read_json(p, null)
		if not (r is Dictionary) or (not include_undone and bool((r as Dictionary).get("undone", false))):
			continue
		var t := int((r as Dictionary).get("time", 0))
		if t > best_time or (t == best_time and p > best):
			best = p
			best_time = t
	return best


## Steps 1–3 as far as the data shows them done (a workspace of an older app version is at 3; step 3 marks NPCs the
## players met as known, so it does not run again where it ran): 0 = a campaign without its world, 1 = an old map file,
## 2 = an NPC without its page. Step 4 renames only what is left, the merge follows.
static func _done_before_merge() -> int:
	for c: Dictionary in Campaigns.list_campaigns():
		if Wiki.get_world(str(c.get("world_id", ""))).is_empty():
			return 0
	for c: Dictionary in Campaigns.list_campaigns():
		if Atlas.is_old_file(str(c["id"])):
			return 1
	for npc: Dictionary in NpcStore.list():
		if str(npc.get("page_id", "")).is_empty():
			return 2
	return 3


## Step 10 in a workspace merged before. A backup only when something is to convert. Its entries join the report of the
## merge (first, shown once more; the backup is named in "later_backups"): "Undo the merge" there still goes back to before
## the merge, and resume() runs step 10 again. Without a merge report they get a report of their own whose "backup" is
## empty – WikiMerge.undo() then puts nothing back (a backup of merged data would come back as "not merged", paused);
## the backup is named in "step10_backup". Nothing to tell: no report.
static func _after_merge_step10() -> void:
	if not step10_needed():
		return
	var dir := WikiMerge.backup()
	var entries := _step10()
	var r := WikiMerge.report()
	if not r.is_empty():
		var later: Array = r.get("later_backups", []) if r.get("later_backups") is Array else []
		later.append(dir)
		r["later_backups"] = later
		if not entries.is_empty():
			r["entries"] = entries + (r.get("entries", []) as Array)
			r["seen"] = false
		Store.write_json(WikiMerge.report_path(), r)
		return
	if entries.is_empty():
		return
	var path := dir.path_join("report.json")
	Store.write_json(path, {"version": 1, "time": int(Time.get_unix_time_from_system()), "backup": "", "after_merge": true,
		"step10_backup": dir, "entries": entries, "seen": false})
	WikiMerge.set_report_path(path)


## True when step 10 would change something: a place template with a text population (or the place template without the
## note in "seen"), or a page with a text population whose template has population as a number field (as upgrade_page
## sees it). A workspace that had step 10 has nothing of these: it is not touched again (no backup, no report).
static func step10_needed() -> bool:
	if templates_need_step10():
		return true
	for e: Dictionary in Notes.list_notes("*"):
		if _convertible(e):
			return true
	return false


## True when a world of the workspace has not had the template part of step 10 (upgrade_templates would change it).
static func templates_need_step10() -> bool:
	for w: Dictionary in Wiki.worlds():
		var recs: Variant = w.get("templates_v2")
		if recs is Dictionary and bool(_upgrade_records(str(w["id"]), (recs as Dictionary).duplicate(true))["dirty"]):
			return true
	return false

# ================================================================ step 10: population as a number

## Templates first (a number field with the note after it), then the pages of every template whose "population" is a
## number field. Safe to run again (idempotent): upgraded templates, numbers and empty values stay as they are; a note
## field the GM removed (retired) does not come back. Returns report entries.
static func _step10() -> Array:
	var out: Array = []
	for w: Dictionary in Wiki.worlds():
		var wid := str(w["id"])
		for key: String in upgrade_templates(wid):
			out.append({"kind": "template", "text": I18n.t("Template “%s”: population is a number field now") % I18n.t(str(WikiTpl.get_tpl(wid, key)["label"])),
				"ids": []})
		for key: String in WikiTpl.keys(wid):
			if str(WikiTpl.find_field(WikiTpl.get_tpl(wid, key), WikiTplStd.POPULATION).get("type", "")) != "number":
				continue
			for p: Dictionary in Wiki.pages(wid, key):
				var n := Notes.get_note(str(p["id"]))
				var res := convert_population(n)
				if not bool(res["changed"]):
					continue
				Notes.save_note(n)
				var text := str(res["text"])
				var shown := format_number(res["number"])
				if res["number"] == null:
					out.append({"kind": "population", "text": I18n.t("“%s”: population “%s” holds no number and stays as a note") % [str(n["title"]), text],
						"ids": [str(n["id"])]})
				elif bool(res["note"]):
					out.append({"kind": "population", "text": I18n.t("“%s”: population “%s” became %s, the text stays as a note") % [str(n["title"]), text,
						shown], "ids": [str(n["id"])]})
				elif text != str(res["number"]) and text != shown:
					out.append({"kind": "population", "text": I18n.t("“%s”: population “%s” became %s") % [str(n["title"]), text, shown],
						"ids": [str(n["id"])]})
	return out


## The place templates of a world (WikiTplStd.PLACES and own templates in the category "Places") that still have
## "population" as a text field get a number field with "Population note" right after it (labels and order stay):
## changed standard templates (their stored field list) and own templates (copies of the place template). A changed
## standard template whose population the GM removed gets no note either. Templates of other categories keep their
## field as it is. Returns the keys of the templates whose field became a number. Idempotent: a second call finds
## nothing, changes nothing and does not save the world.
static func upgrade_templates(wid: String) -> Array:
	var w := Wiki.get_world(wid)
	if w.is_empty() or not (w.get("templates_v2") is Dictionary):
		return []
	var res := _upgrade_records(wid, w["templates_v2"])
	if bool(res["dirty"]):
		Wiki.save_world(w)
	return res["keys"]


## upgrade_templates on the template records of a world (changed in place, not saved): {keys: [...], dirty: bool}.
static func _upgrade_records(wid: String, recs: Dictionary) -> Dictionary:
	var out: Array = []
	var dirty := false
	for key: Variant in recs:
		if not (recs[key] is Dictionary) or not is_place_template(wid, str(key)):
			continue
		var rec: Dictionary = recs[key]
		var retired: Array = rec.get("retired", []) if rec.get("retired") is Array else []
		if rec.get("own") is Dictionary:
			var own: Dictionary = rec["own"]
			if own.get("fields") is Array and upgrade_fields(own["fields"], retired):
				out.append(str(key))
				dirty = true
			continue
		if not WikiTplStd.has(str(key)) or not (rec.get("dev") is Dictionary) or not ((rec["dev"] as Dictionary).get("fields") is Array):
			continue
		var fields: Array = rec["dev"]["fields"]
		var std_note := WikiTpl.find_field(WikiTplStd.get_template(str(key)), WikiTplStd.POPULATION_NOTE)
		if std_note.is_empty():
			# a standard template without population (a region the GM gave one): like an own template
			if upgrade_fields(fields, retired):
				out.append(str(key))
				dirty = true
			continue
		# the place template: the stored list decides; the note is never added at its end by an app update
		if not (rec.get("seen") is Dictionary):
			rec["seen"] = {}
		var seen: Dictionary = rec["seen"]
		if not (seen.get("fields") is Array):
			seen["fields"] = []
		if not (seen["fields"] as Array).has(WikiTplStd.POPULATION_NOTE):
			(seen["fields"] as Array).append(WikiTplStd.POPULATION_NOTE)
			dirty = true
		var pop := _index_of(fields, WikiTplStd.POPULATION)
		if pop < 0:
			continue
		if str((fields[pop] as Dictionary).get("type", "")) == "text":
			fields[pop]["type"] = "number"
			out.append(str(key))
			dirty = true
		if _index_of(fields, WikiTplStd.POPULATION_NOTE) < 0 and not retired.has(WikiTplStd.POPULATION_NOTE):
			fields.insert(pop + 1, std_note.duplicate(true))
			dirty = true
	return {"keys": out, "dirty": dirty}


## A template of places: WikiTplStd.PLACES or one in the category "Places" (own copies of the place template land there).
static func is_place_template(wid: String, key: String) -> bool:
	return WikiTplStd.PLACES.has(key) or WikiTpl.category_of(wid, key) == "places"


## A field list (a template's "fields"): a text field "population" becomes a number field with the note field right
## after it (unless the note is there or was removed). True when the population became a number.
static func upgrade_fields(fields: Array, retired: Array = []) -> bool:
	var pop := _index_of(fields, WikiTplStd.POPULATION)
	if pop < 0 or str((fields[pop] as Dictionary).get("type", "")) != "text":
		return false
	fields[pop]["type"] = "number"
	if _index_of(fields, WikiTplStd.POPULATION_NOTE) < 0 and not retired.has(WikiTplStd.POPULATION_NOTE):
		fields.insert(pop + 1, WikiTpl.find_field(WikiTplStd.get_template("location"), WikiTplStd.POPULATION_NOTE).duplicate(true))
	return true


static func _index_of(fields: Array, key: String) -> int:
	for i in fields.size():
		if fields[i] is Dictionary and str((fields[i] as Dictionary).get("key", "")) == key:
			return i
	return -1


## The text in "population" of a page (a full note, changed in place, not saved) becomes a whole number. When the text was
## more than the number (words, "ca.", a range, a fraction) or held none, it goes to "population_note" (an existing note
## stays: the text is added after it). Numbers, empty values and values kept verbatim stay as they are.
## Returns {changed: bool, text: the old text, number: int | null, note: bool (the text went to the note)}.
static func convert_population(n: Dictionary) -> Dictionary:
	var res := {"changed": false, "text": "", "number": null, "note": false}
	if not (n.get("extra") is Dictionary):
		return res
	var extra: Dictionary = n["extra"]
	var v: Variant = extra.get(WikiTplStd.POPULATION)
	if not (v is String or v is Array):
		return res
	var text := _text_of(v)
	if text.is_empty():
		return res
	res["text"] = text
	var parsed := parse_number(text)
	var keep := true
	if parsed["value"] != null and absf(float(parsed["value"])) < 9.0e15:
		var value := float(parsed["value"])
		var whole := int(roundf(value))
		res["number"] = whole
		extra[WikiTplStd.POPULATION] = whole
		keep = not bool(parsed["exact"]) or not is_equal_approx(value, float(whole))
	else:
		extra.erase(WikiTplStd.POPULATION)
	if keep:
		_add_note(extra, WikiTplStd.POPULATION_NOTE, text)
		res["note"] = true
	res["changed"] = true
	return res


## The text joins the note field `note_key` of the frontmatter `extra`: an empty note becomes the text, a note that does not
## hold it yet gets it after " · ". The note is never overwritten.
static func _add_note(extra: Dictionary, note_key: String, text: String) -> void:
	var had := _text_of(extra.get(note_key, ""))
	if had.is_empty():
		extra[note_key] = text
	elif not had.contains(text):
		extra[note_key] = "%s · %s" % [had, text]

# ---------------------------------------------------------------- pages that come in later

## A page that came in after step 10 (a sync, a package, a note joining the wiki, another workspace; a full note, changed
## in place, not saved): a text in "population" becomes the number like in the migration (convert_population) – only when
## the page's template has population as a number field (a template with a text field keeps its texts). Safe to run
## again. True when the page changed.
static func upgrade_page(n: Dictionary) -> bool:
	if not _convertible(n):
		return false
	return bool(convert_population(n)["changed"])


## A page (light entries too) with a text population whose template has population as a number field.
static func _convertible(n: Dictionary) -> bool:
	if not _has_text_population(n):
		return false
	var t := WikiTpl.get_tpl(Wiki.world_id_of(n), Wiki.kind_of(n))
	return str(WikiTpl.find_field(t, WikiTplStd.POPULATION).get("type", "")) == "number"


## upgrade_page for the notes `ids`, saved. Returns how many changed.
static func upgrade_pages(ids: Array) -> int:
	var count := 0
	for id: Variant in ids:
		var n := Notes.get_note(str(id))
		if not n.is_empty() and upgrade_page(n):
			Notes.save_note(n)
			count += 1
	return count


## upgrade_page for every page with a text population (one pass over the light entries; cheap when there is none).
## Returns how many changed.
static func upgrade_all_pages() -> int:
	var ids: Array = []
	for e: Dictionary in Notes.list_notes("*"):
		if _has_text_population(e):
			ids.append(str(e["id"]))
	return upgrade_pages(ids) if not ids.is_empty() else 0


## A wiki page (light entries too) whose "population" is a text or a list of texts, not empty.
static func _has_text_population(e: Dictionary) -> bool:
	var extra: Variant = e.get("extra")
	if not (extra is Dictionary) or str((extra as Dictionary).get("dmc_world", "")).is_empty():
		return false
	var v: Variant = (extra as Dictionary).get(WikiTplStd.POPULATION)
	return (v is String or v is Array) and not _text_of(v).is_empty()


## A frontmatter value as one line of text: lists joined with ", ", values kept verbatim as written.
static func _text_of(v: Variant) -> String:
	if v is Array:
		return ", ".join(PackedStringArray((v as Array).map(func(x: Variant) -> String: return _text_of(x)))).strip_edges()
	if Frontmatter.is_raw(v):
		return str((v as Dictionary)[Frontmatter.RAW_KEY]).strip_edges()
	if v is Dictionary or v == null:
		return ""
	return str(v).strip_edges()

# ---------------------------------------------------------------- number fields: typing and showing

## A value typed into a number field: the number when the text is just a number ("12.000", "12 000", "12,5", "1,2 Mio.",
## "12k"; int when whole, else float), else the value as it is (text is never lost). Numbers stay numbers.
static func number_value(v: Variant) -> Variant:
	if v is int or v is float or not (v is String):
		return v
	var parsed := parse_number(v as String)
	if parsed["value"] == null or not bool(parsed["exact"]):
		return v
	return _num(float(parsed["value"]))


## int when whole (and not too large for one), else the float.
static func _num(f: float) -> Variant:
	return int(roundf(f)) if is_equal_approx(f, roundf(f)) and absf(f) < 9.0e15 else f


## What the page editor stores for `text` typed into the number field `key` of page n (a full note, changed in place, not
## saved). note_key: the text field for what is more than the number ("population_note" for population; "" = none).
## A value is never destroyed by mistake and what was typed is never lost where a note field can hold it:
##   ""                                     → the field is cleared                                   kind "clear"
##   just a number ("12.000", "12 000", "12,5", "1,2 Mio.") → the number, int when whole          kind "number"
##   more than a number ("ca. 13.000", "10–12k") → the number it starts with; with a note field
##                                            the text joins the note (as the migration does)    kind "note" / "read"
##   no number ("unbekannt")                → the value stays; with a note field the text joins
##                                            the note                                            kind "note" / "kept"
## previous: the texts this field put into the note before (a String or an Array of them; the page editor remembers
## them while the page is open): a correction with a number replaces them at the end of the note instead of adding to it
## ("ca. 13.000" then "ca. 14.000": the note is "ca. 14.000"), a plain number or clearing the field takes them out again;
## a text without a number keeps them (the number they explain stays). Anything else in the note (the GM's own text, the
## migration's) stays.
## Returns {kind, value: what the field holds now ("" = empty), note: the note now ("" = none or unchanged)}.
static func typed_number(n: Dictionary, key: String, text: String, note_key: String = "", previous: Variant = "") -> Dictionary:
	if not (n.get("extra") is Dictionary):
		n["extra"] = {}
	var extra: Dictionary = n["extra"]
	var t := text.strip_edges()
	var before: Array = previous if previous is Array else [previous]
	if t.is_empty():
		extra.erase(key)
		var rest: Variant = _take_note(extra, note_key, before)
		return {"kind": "clear", "value": "", "note": rest if rest != null else ""}
	var parsed := parse_number(t)
	var has: bool = parsed["value"] != null and absf(float(parsed["value"])) < 9.0e15
	if has:
		extra[key] = _num(float(parsed["value"]))
		if bool(parsed["exact"]):
			var left: Variant = _take_note(extra, note_key, before)
			return {"kind": "number", "value": extra[key], "note": left if left != null else ""}
	if note_key.is_empty():
		return {"kind": "read" if has else "kept", "value": extra.get(key, ""), "note": ""}
	if has:
		_take_note(extra, note_key, before)             # the old texts gave the old number: the new one replaces them
	_add_note(extra, note_key, t)                       # no number: the value stays, and so does what explains it
	return {"kind": "note", "value": extra.get(key, ""), "note": _text_of(extra[note_key])}


## Takes the texts `parts` (what the number field put there before) off the end of the note `note_key`: the whole note
## or its last " · " parts, as long as they are among them. Returns the note left ("" = none) when it changed, else null.
static func _take_note(extra: Dictionary, note_key: String, parts: Array) -> Variant:
	var want := {}
	for p: Variant in parts:
		if p is String and not (p as String).strip_edges().is_empty():
			want[(p as String).strip_edges()] = true
	if note_key.is_empty() or want.is_empty():
		return null
	var had := _text_of(extra.get(note_key, ""))
	var now := had
	while not now.is_empty():
		var at := now.rfind(" · ")
		var last := now.substr(at + 3) if at >= 0 else now
		if not want.has(last.strip_edges()):
			break
		now = now.left(at) if at >= 0 else ""
	if now == had:
		return null
	if now.is_empty():
		extra.erase(note_key)
	else:
		extra[note_key] = now
	return now


## A number as the UI language writes it (lang "" = I18n.language): 12000 → "12.000" (German) / "12,000" (English), 12.5 →
## "12,5" / "12.5", -12000 → "-12.000". Whole numbers below five digits and years (YEAR_KEYS, keys with "year" / "jahr")
## get no group marks: 2400, 1492. Texts (a text kept in a number field) come back as they are, lists joined with ", ",
## null / "" give "". parse_number reads every result back (a float with exactly three decimals and a short whole part,
## "12,345", reads as a group – the page editor does not read a value back that was not changed).
static func format_number(v: Variant, key: String = "", lang: String = "") -> String:
	if v is Array:
		return ", ".join(PackedStringArray((v as Array).map(func(x: Variant) -> String: return format_number(x, key, lang)))).strip_edges()
	if not (v is int or v is float):
		return _text_of(v)
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return str(v)
	var marks: Array = NUMBER_MARKS.get((lang if not lang.is_empty() else I18n.language).left(2).to_lower(), NUMBER_MARKS["en"])
	var digits := ""
	var dec := ""
	if v is int:
		digits = str(absi(int(v)))
	elif is_equal_approx(f, roundf(f)) and absf(f) < 9.0e15:
		digits = str(absi(int(roundf(f))))
	else:
		var s := String.num(absf(f), 6)
		digits = s.get_slice(".", 0)
		dec = s.get_slice(".", 1) if s.contains(".") else ""
	if digits.length() >= GROUP_DIGITS and not _is_year(key):
		var grouped := ""
		var i := digits.length()
		while i > 3:
			grouped = str(marks[0]) + digits.substr(i - 3, 3) + grouped
			i -= 3
		digits = digits.substr(0, i) + grouped
	var neg := f < 0.0 and (digits.trim_prefix("0") != "" or not dec.is_empty())
	return ("-" if neg else "") + digits + (str(marks[1]) + dec if not dec.is_empty() else "")


static func _is_year(key: String) -> bool:
	var k := key.to_lower()
	return YEAR_KEYS.has(k) or k.contains("year") or k.contains("jahr")  # i18n-ok

# ================================================================ reading numbers in texts

## The first number of a text: {value: float | null, exact: bool}. Thousands separators of both languages ("12.000",
## "12,000", "12 000", "1.200.000"; a single "." or "," before exactly three digits groups, else it is the decimal point;
## after a lone "0" it is always the decimal point: "0,125"; both together: the last one is the decimal point), a word
## after it multiplies ("1,2 Mio.", "1.2 million", "12k", "12 Tsd.", "3M"; then a single separator is the decimal point),
## a range "10.000–12.000" gives its first number (with the word after the second: "1–2 Mio."). A minus right before the
## digits, at the start or after a space or bracket, makes it negative ("-3", "Temperatur -3"; not "10-12").
## exact = the text is nothing but the number (with that word).
static func parse_number(text: String) -> Dictionary:
	var t := text.strip_edges()
	var none := {"value": null, "exact": false}
	_regexes()
	var m := _rx_number.search(t)
	if m == null:
		return none
	var tok := m.get_string()
	var rest := t.substr(m.get_end())
	var mult := 1
	var word_len := 0
	var wm := _rx_word.search(rest)
	if wm != null and _multiplier(wm.get_string(1), wm.get_start(1)) != 1:
		mult = _multiplier(wm.get_string(1), wm.get_start(1))
		word_len = wm.get_end()
	else:
		# "1–2 Mio.", "10-12k": the word after the second number counts for the first one too
		var rm := _rx_range.search(rest)
		if rm != null:
			var wm2 := _rx_word.search(rest.substr(rm.get_end()))
			if wm2 != null:
				mult = _multiplier(wm2.get_string(1), wm2.get_start(1))
	var value := _token_value(tok, mult != 1) * mult
	var before := t.substr(0, m.get_start())
	if before.ends_with("-") or before.ends_with("−"):
		var lead := before.substr(0, before.length() - 1)
		if lead.is_empty() or lead.right(1) in [" ", "\t", "(", "[", " ", "~", "≈", ":"]:
			value = -value
			before = lead
	var exact := before.is_empty() and rest.substr(word_len).strip_edges().is_empty()
	return {"value": value, "exact": exact}


## The factor of a word after a number (MULTIPLIERS, case ignored; an upper-case "M" only right after the number:
## "3M" is three million, "3 m" three metres). 1 = none.
static func _multiplier(word: String, at: int) -> int:
	if word == MILLION_MARK and at == 0:
		return 1000000
	return int(MULTIPLIERS.get(word.to_lower(), 1))


static func _regexes() -> void:
	if _rx_number != null:
		return
	# grouped by threes (a decimal part may follow), else plain digits with a decimal part
	_rx_number = RegEx.create_from_string("\\d{1,3}(?:[.,' \\x{00A0}\\x{202F}\\x{2009}\\x{2019}]\\d{3})+(?:[.,]\\d+)?(?!\\d)|\\d+(?:[.,]\\d+)?")
	_rx_word = RegEx.create_from_string("^\\s*([A-Za-zÄÖÜäöüß]+)\\.?")  # i18n-ok
	_rx_range = RegEx.create_from_string("^\\s*(?:-|–|—|bis|to|und|and|\\.\\.\\.?|…)\\s*(?=\\d)\\d+(?:[.,' \\x{00A0}\\x{202F}\\x{2009}\\x{2019}]\\d+)*")  # i18n-ok


## The value of a number as written: group marks go, the decimal point becomes ".".
static func _token_value(tok: String, scaled: bool) -> float:
	var s := tok
	for g: String in GROUP_MARKS:
		s = s.replace(g, "")
	var dot := s.rfind(".")
	var comma := s.rfind(",")
	var dec := -1
	if dot >= 0 and comma >= 0:
		dec = maxi(dot, comma)
	elif dot >= 0 or comma >= 0:
		var at := maxi(dot, comma)
		var single := s.count(s[at]) == 1
		# "12.000" groups, "12,5" / "1.2 million" / "1234,567" / "0,125" are decimals (a group never follows a lone 0)
		if single and (scaled or s.length() - at - 1 != 3 or at > 3 or s.substr(0, at) == "0"):
			dec = at
	var out := ""
	for i in s.length():
		var ch := s[i]
		if ch >= "0" and ch <= "9":
			out += ch
		elif i == dec:
			out += "."
	return out.to_float()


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


## A new, empty backup folder <workspace>/backups/<prefix><time>/ – never one that is there already (two backups in one
## second, e.g. step 10 right after the merge, would mix their files).
static func new_backup_dir(prefix: String) -> String:
	var base := App.ws("backups", prefix + Time.get_datetime_string_from_system().replace(":", "-"))
	var to := base
	var n := 2
	while DirAccess.dir_exists_absolute(to):
		to = "%s-%d" % [base, n]
		n += 1
	Store.ensure_dir(to)
	return to


## Copies the campaign files, NPCs, worlds and general notes (the wiki pages are there) to
## <workspace>/backups/worlds-<time>/ (before a step changes them).
static func backup() -> String:
	var to := new_backup_dir("worlds-")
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
