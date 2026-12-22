class_name SheetMigrate
extends RefCounted
## Gives an existing character (no `sheet`, or sheet.v < SheetDoc.VERSION) its structured sheet (design 1.6) – lazily, on
## the first open in the people view, Play's sheet window, print or a phone sheet request (SheetSession / SheetService call
## ensure() through a path lookup, design 7.0).
##
## Guarantees for a legacy character:
##   * EVERY flat projection key keeps its value: numbers become import overrides (offset, or a pin flagged "default" when
##     the old value is the old factory default), texts become import pins, saves go through profs_extra / profs_removed,
##     abilities through abilities_final, the level through "the flat level wins". The one exception: an old name that is
##     exactly the rule set's own name of what was mapped ("Dwarf" for the dwarf in a German UI) becomes that name in the
##     UI language – a language-only difference, like SheetProject.foreign_edits sees it (drop_exact_names).
##     Empty old names get no pin (an empty own name never hides the name the sheet knows, SheetDoc.NAME_KEYS).
##   * State keys (hp, death_saves, conditions, purses …) and unknown keys are never touched.
##   * Before anything changes, the unchanged JSON is written to <workspace>/backups/sheets-v1/<id>.json (once per
##     character; a later migration never overwrites it). restore(id) puts it back.
## Blank characters (no class, species, background; level 1; only factory values) are NEW characters instead: default
## rules, helper = setting sheet_helper_default (off while that rules package is not installed), no overrides, no backup,
## mapped = {}.
##
## The report (and sheet.mapped of a legacy character) is data only – the issues bar (P14) renders it:
##   {migrated, new, rules, rules_why ("given" | "campaign" | "score" | "setting"), template, helper,
##    helper_off ({} or {why: "no_class" | "rules_missing" | "no_rules" | "errors", issues: [error issues]}), pending_rules,
##    backup, result (SheetMapper.map_all, {} without rules), issues ([CharValidate issues: level_mismatch, subclass_level …]),
##    overrides ([override keys created]), changed ([flat keys the projection changed – only save_proficiencies by design])}

const BACKUP_DIR := "sheets-v1"
const HELPER_SETTING := "sheet_helper_default"
## Errors that do not keep the helper off (1.6 step 5): open / legacy choices and the deviations themselves.
const HELPER_IGNORES: Array[String] = ["choice_missing", "choice_legacy", "deviation"]
## Numeric flat projection key -> override key.
const NUM_KEYS := {"ac": "ac", "hp_max": "hp_max", "init_bonus": "init", "speed": "speed", "passive_perception": "passive_perception",
	"spell_save_dc": "spell_dc", "darkvision": "darkvision_ft"}
## Text flat projection key -> override key.
const TEXT_KEYS := {"class_name": "class_text", "subclass": "subclass_text", "species": "species_text", "background": "background_text",
	"languages": "languages_text"}
## Sheet keys remap() keeps from the existing sheet (everything that is not identity or a projection override).
const KEEP_KEYS: Array[String] = ["rev", "template", "template_version", "swaps", "abilities_rolls", "feats", "asi", "spells", "slots_used",
	"pact_used", "hit_dice_spent", "resources", "items", "attacks_extra", "inspiration", "xp", "text", "custom"]
## Old Model.character() values that make a character "blank" (besides the factory numbers of SheetDoc.FACTORY_DEFAULTS).
const BLANK_TEXTS: Array[String] = ["class_name", "subclass", "species", "background", "languages"]


## Migrates `doc` in place when it has no sheet of the current version: backup (legacy characters), migrate_v0, save
## (when the character is known to Campaigns). -> {migrated: bool, report: {…}}. Idempotent: a doc with a current sheet
## returns {migrated: false, report: {}} and is not touched.
static func ensure(doc: Dictionary) -> Dictionary:
	if doc.is_empty() or SheetDoc.has_sheet(doc):
		return {"migrated": false, "report": {}}
	var ctx := context(doc)
	if not is_blank(doc):
		ctx["backup"] = backup(doc)
	var res := migrate_v0(doc, ctx)
	_replace(doc, res["doc"])
	var report: Dictionary = res["report"]
	report["saved"] = _save(doc)
	return {"migrated": true, "report": report}


## The migration context of a character from the workspace: installed rule sets, the system of its first campaign that has
## rules (else of its first campaign with a system), the settings and the templates per rules id.
static func context(doc: Dictionary) -> Dictionary:
	var sets := {}
	for m: Dictionary in RuleSets.list():
		var rs := RuleSets.get_set(str(m.get("id", "")))
		if rs != null:
			sets[rs.id] = rs
	var system := ""
	var other := ""
	var cid := str(doc.get("id", ""))
	if not cid.is_empty():
		for c: Dictionary in PeopleUtil.campaigns_of_character(cid):
			var s := str(c.get("system", ""))
			if not RuleSets.for_system(s).is_empty():
				system = s
				break
			if other.is_empty() and not s.is_empty():
				other = s
	if system.is_empty():
		system = other
	var templates := {}
	var versions := {}
	var ids: Array = sets.keys()
	for id: String in RuleSets.OFFICIAL:
		if not (id in ids):
			ids.append(id)
	ids.append("")
	for id: Variant in ids:
		var tid := SheetTemplates.for_rules(str(id))
		templates[str(id)] = tid
		var t := SheetTemplates.get_template(tid)
		if t != null:
			versions[tid] = t.version
	return {"rule_sets": sets, "campaign_system": system, "default_rules": str(App.get_setting(RuleSets.DEFAULT_SETTING, "dnd5e-2024")),
		"helper_default": _bool(App.get_setting(HELPER_SETTING, true)), "templates": templates, "template_versions": versions,
		"now": int(Time.get_unix_time_from_system())}


## The migration itself – pure: `doc` is not changed. -> {doc: the migrated deep copy, report: {…}}.
## ctx: {rule_sets: {id: RuleSet} (installed), rules_id? (forces the rules), campaign_system? ("" = none), default_rules
## ("dnd5e-2024"), helper_default (true), templates? {rules id: template id}, template_versions? {template id: version},
## backup? (path, recorded in sheet.mapped), confirm? (SheetMapper confirm map), now? (unix time), legacy? (true: never
## treat as blank), keep? (a sheet whose non-identity parts are kept – remap)}.
static func migrate_v0(doc: Dictionary, ctx: Dictionary) -> Dictionary:
	var d: Dictionary = doc.duplicate(true)
	if not bool(ctx.get("legacy", false)) and is_blank(d):
		return _new_character(d, ctx)
	return _legacy(d, ctx)


## Rules package installed later (1.6 step 2, "Jetzt zuordnen"), or the user answered a fuzzy suggestion (`confirm`, see
## SheetMapper): maps the names now. The flat values as they are NOW are the truth (every one is kept, as in the first
## migration); items, spells, feats, texts, custom fields and the other non-identity parts of the sheet are kept. Changes
## `doc` in place; the caller saves (SheetSession). -> the report ({ok: false, error} when doc has no sheet or rs is null).
static func remap(doc: Dictionary, rs: RuleSet, confirm: Dictionary = {}) -> Dictionary:
	if rs == null or not SheetDoc.has_sheet(doc):
		return {"ok": false, "error": "no sheet" if rs != null else "rules missing"}
	var old: Dictionary = (doc["sheet"] as Dictionary).duplicate(true)
	var legacy: Dictionary = doc.duplicate(true)
	legacy.erase("sheet")
	var mapped: Dictionary = old.get("mapped", {}) if old.get("mapped") is Dictionary else {}
	var tid := str(old.get("template", ""))
	var ctx := {"rules_id": rs.id, "rule_sets": {rs.id: rs}, "default_rules": rs.id, "now": int(Time.get_unix_time_from_system()),
		"backup": str(mapped.get("backup", "")), "confirm": confirm, "legacy": true, "keep": old,
		"templates": {rs.id: tid if not tid.is_empty() else SheetTemplates.builtin_for(rs.id)},
		"template_versions": {tid: str(old.get("template_version", ""))}}
	var res := migrate_v0(legacy, ctx)
	_replace(doc, res["doc"])
	var report: Dictionary = res["report"]
	report["ok"] = true
	return report


## Writes the unchanged character to <workspace>/backups/sheets-v1/<id>.json – only when that file does not exist yet.
## Returns the path ("" without an id or when writing failed).
static func backup(doc: Dictionary) -> String:
	var id := str(doc.get("id", ""))
	if id.is_empty():
		return ""
	var path := backup_path(id)
	if FileAccess.file_exists(path):
		return path
	Store.ensure_dir(path.get_base_dir())
	return path if Store.write_json(path, doc, true, false) else ""


static func backup_path(character_id: String) -> String:
	return App.ws("backups", BACKUP_DIR, character_id + ".json")


static func has_backup(character_id: String) -> bool:
	return not character_id.is_empty() and FileAccess.file_exists(backup_path(character_id))


## "Ursprünglichen Stand wiederherstellen": writes the backup back as the character file (exactly) and replaces the loaded
## character in place (filled like Campaigns.reload does). The backup stays. false when there is none.
static func restore(character_id: String) -> bool:
	if not has_backup(character_id):
		return false
	var data: Variant = Store.read_json(backup_path(character_id))
	if not (data is Dictionary) or str((data as Dictionary).get("id", "")) != character_id:
		return false
	if not Store.write_json(App.ws("people", "characters", character_id + ".json"), data):
		return false
	var live := Campaigns.get_character(character_id)
	if not live.is_empty():
		_replace(live, Model.fill((data as Dictionary).duplicate(true), Model.character()))
	Campaigns.changed.emit("character", character_id)
	return true


## A character nobody has filled in yet (quick create, "new character", packages, tests): no class, species, background,
## subclass, languages; level 1; abilities all 10; the old factory numbers; no save proficiencies.
static func is_blank(doc: Dictionary) -> bool:
	for k: String in BLANK_TEXTS:
		if not str(doc.get(k, "")).strip_edges().is_empty():
			return false
	if Store.i(doc.get("level"), 1) > 1:
		return false
	var ab: Variant = doc.get("abilities")
	if ab is Dictionary:
		for a: String in SheetDoc.ABILITIES:
			if Store.i((ab as Dictionary).get(a), 10) != 10:
				return false
	for pk: String in NUM_KEYS:
		if not doc.has(pk) or doc[pk] == null:
			continue
		var v: Variant = _old_number(doc, pk)
		var key: String = NUM_KEYS[pk]
		if v == null or not SheetDoc.same(v, SheetDoc.FACTORY_DEFAULTS.get(key, 0)):
			return false
	var sp: Variant = doc.get("save_proficiencies")
	return not (sp is Array and not (sp as Array).is_empty())


## The rules id for a character -> {id, why}: ctx.rules_id ("given") → the campaign system ("campaign"; pf2e/other → "")
## → the better SheetMapper.score of at least two rule sets ("score") → ctx.default_rules ("setting").
static func pick_rules(doc: Dictionary, ctx: Dictionary) -> Dictionary:
	if ctx.get("rules_id") is String:
		return {"id": str(ctx["rules_id"]), "why": "given"}
	var sys := str(ctx.get("campaign_system", ""))
	if not sys.is_empty():
		return {"id": _for_system(sys, ctx), "why": "campaign"}
	var sets := _sets(ctx)
	if sets.size() >= 2:
		var best := ""
		var best_pts := -1
		var tie := false
		var ids: Array = sets.keys()
		ids.sort()
		for id: Variant in ids:
			var pts := SheetMapper.score(doc, sets[id])
			if pts > best_pts:
				best_pts = pts
				best = str(id)
				tie = false
			elif pts == best_pts:
				tie = true
		if not tie and not best.is_empty():
			return {"id": best, "why": "score"}
	return {"id": str(ctx.get("default_rules", "dnd5e-2024")), "why": "setting"}

# ---------------------------------------------------------------- the two paths

static func _new_character(d: Dictionary, ctx: Dictionary) -> Dictionary:
	var pick := pick_rules(d, ctx)
	var rid := str(pick["id"])
	var tid := _template(ctx, rid)
	var rs := _rs(ctx, rid)
	# the helper needs its rules package: without one (not installed, or a system without rules) the sheet starts free
	var sheet := SheetDoc.empty(rid, tid, _bool(ctx.get("helper_default", true)) and rs != null)
	sheet["template_version"] = _template_version(ctx, tid)
	sheet["abilities_base"] = _abilities(d)
	if rs != null:
		sheet["rules_version"] = rs.version
	d["sheet"] = sheet
	var report := {"migrated": true, "new": true, "rules": rid, "rules_why": pick["why"], "template": tid, "helper": sheet["helper"],
		"helper_off": {}, "pending_rules": false, "backup": "", "result": {}, "issues": [], "overrides": [], "changed": []}
	return {"doc": d, "report": report}


static func _legacy(d: Dictionary, ctx: Dictionary) -> Dictionary:
	var now := Store.i(ctx.get("now"), int(Time.get_unix_time_from_system()))
	var pick := pick_rules(d, ctx)
	var rid := str(pick["id"])
	var rs := _rs(ctx, rid)
	var tid := _template(ctx, rid)
	var level := clampi(Store.i(d.get("level"), 1), 1, 20)
	var before := _projection_of(d)
	var from := {"species": str(d.get("species", "")), "class_name": str(d.get("class_name", "")), "subclass": str(d.get("subclass", "")),
		"background": str(d.get("background", "")), "languages": str(d.get("languages", "")), "level": level}
	var sheet := SheetDoc.empty(rid, tid, false)
	sheet["template_version"] = _template_version(ctx, tid)
	var keep: Dictionary = ctx.get("keep", {}) if ctx.get("keep") is Dictionary else {}
	if not keep.is_empty():
		_keep_into(sheet, keep)
	sheet["abilities_base"] = _abilities(d)
	sheet["abilities_method"] = "legacy"
	sheet["abilities_final"] = true
	sheet["legacy_until"] = level
	d["sheet"] = sheet
	var issues: Array = []
	var created: Array = []
	var helper_off := {}
	var result := {}
	var mapped_class := false
	if rs == null:
		_fill_free(d, level)
		created = _pin_everything(d, before)
		helper_off = {"why": "rules_missing" if not rid.is_empty() else "no_rules", "issues": []}
	else:
		sheet["rules_version"] = rs.version
		result = SheetMapper.map_all(d, rs, ctx.get("confirm", {}) if ctx.get("confirm") is Dictionary else {})
		mapped_class = _fill_mapped(d, rs, result, issues)
		var derived := CharCalc.derive(d, rs)
		_languages(d, result, derived)
		derived = CharCalc.derive(d, rs)
		_saves(d, derived, before)
		derived = CharCalc.derive(d, rs)
		# ability pins first: they change the modifiers every other computed value uses
		created = _grandfather_abilities(d, derived, before)
		derived = CharCalc.derive(d, rs)
		created.append_array(_grandfather(d, derived, before))
		# an old name that is the rule set's own name (another language, the slug) shows in the UI language instead
		for k: String in drop_exact_names(d, rs):
			created.erase(k)
		# 1.6 step 5: the helper
		derived = CharCalc.derive(d, rs)
		var errs: Array = []
		for i: Dictionary in derived.get("issues", []):
			if str(i.get("sev", "")) == "error" and not (str(i.get("code", "")) in HELPER_IGNORES):
				errs.append(i)
		if not mapped_class:
			helper_off = {"why": "no_class", "issues": []}
		elif not errs.is_empty():
			helper_off = {"why": "errors", "issues": errs}
		sheet["helper"] = helper_off.is_empty()
		if bool(sheet["helper"]):
			_kept_overrides_to_import(d, CharCalc.derive(d, rs))
	# 1.6 step 8: the projection (same values because of the overrides); state keys stay exactly as they were
	var derived2 := CharCalc.derive(d, rs) if rs != null else CharCalc.derive(d, null)
	var changed := _write_projection(d, derived2, before)
	var pending_rules := rs == null and not rid.is_empty()
	sheet["mapped"] = {"at": now, "pending": true, "pending_rules": pending_rules, "backup": str(ctx.get("backup", "")), "from": from,
		"result": result, "issues": issues, "rules_why": pick["why"], "helper_off": helper_off}
	var report := {"migrated": true, "new": false, "rules": rid, "rules_why": pick["why"], "template": tid, "helper": sheet["helper"],
		"helper_off": helper_off, "pending_rules": pending_rules, "backup": str(ctx.get("backup", "")), "result": result, "issues": issues,
		"overrides": created, "changed": changed}
	return {"doc": d, "report": report}

# ---------------------------------------------------------------- legacy steps

## No rule set (package missing, or a system without rules): names stay free text, classes free.
static func _fill_free(d: Dictionary, level: int) -> void:
	var sheet: Dictionary = d["sheet"]
	sheet["species"]["name"] = str(d.get("species", "")).strip_edges()
	sheet["background"]["name"] = str(d.get("background", "")).strip_edges()
	var free: Array = sheet["classes_free"]
	for c: Dictionary in SheetMapper.adjust_levels(SheetMapper.parse_classes(str(d.get("class_name", "")), level), level):
		free.append({"name": c["name"], "level": c["level"]})
	var saves: Array = sheet["profs_extra"]["saves"]
	for a: String in _set_of(d.get("save_proficiencies")):
		if not _has_key(saves, a):
			saves.append({"key": a, "origin": "import"})


## Every projection value as a manual pin (nothing can be computed; 1.6 step 2). Returns the override keys. Texts the free
## sheet already holds itself (species / background name, the free classes) and empty texts get no pin: a pin would hide
## the names chosen later (rules package installed, species or class picked through the rules).
static func _pin_everything(d: Dictionary, before: Dictionary) -> Array:
	var out: Array = []
	var derived := CharCalc.derive(d, null)
	for pk: String in NUM_KEYS:
		var v: Variant = _old_number(d, pk)
		if v == null:
			continue
		var key: String = NUM_KEYS[pk]
		SheetDoc.set_override(d, key, v, SheetDoc.computed(derived, key), "manual", "pin")
		out.append(key)
	for pk: String in TEXT_KEYS:
		if not before.has(pk):
			continue
		var key: String = TEXT_KEYS[pk]
		var old_t := str(before[pk])
		var r: Variant = SheetDoc.computed(derived, key)
		if old_t.strip_edges().is_empty() or (r != null and SheetDoc.same(old_t, str(r))):
			continue
		SheetDoc.set_override(d, key, old_t, r, "manual", "pin")
		out.append(key)
	return out


## Species, background, classes, subclass from the mapping (exact / alias only – fuzzy suggestions stay free until the user
## confirms them). Returns true when at least one class mapped.
static func _fill_mapped(d: Dictionary, rs: RuleSet, m: Dictionary, issues: Array) -> bool:
	var sheet: Dictionary = d["sheet"]
	var sp: Dictionary = m["species"]
	if _ok(sp):
		sheet["species"]["ref"] = str(sp["ref"])
		sheet["species"]["lineage"] = str(sp["lineage"])
	else:
		sheet["species"]["name"] = str(sp.get("text", ""))
	var bg: Dictionary = m["background"]
	if _ok(bg):
		sheet["background"]["ref"] = str(bg["ref"])
	else:
		sheet["background"]["name"] = str(bg.get("text", ""))
	var levels: Array = sheet["levels"]
	var free: Array = sheet["classes_free"]
	var class_levels := {}
	var any := false
	for c: Dictionary in m["classes"]:
		if _ok(c):
			any = true
			var ref := str(c["ref"])
			var die := Store.i(rs.klass(ref).get("hd", 8), 8)
			for n in int(c["level"]):
				levels.append({"class": ref, "hp": die if levels.is_empty() else CharCalc.hp_avg(die), "hp_how": "legacy"})
			class_levels[ref] = int(class_levels.get(ref, 0)) + int(c["level"])
		else:
			free.append({"name": str(c["name"]), "level": int(c["level"])})
	if bool(m.get("level_mismatch", false)):
		issues.append(CharValidate.issue("info", "level_mismatch", "level", [int(m["level"]), int(m["parsed_level"])]))
	var sub: Dictionary = m["subclass"]
	if _ok(sub):
		var owner := str(sub.get("class", ""))
		var sl := Store.i(rs.klass(owner).get("subclass_level", 3), 3)
		if not class_levels.has(owner):
			issues.append(CharValidate.issue("info", "subclass_wrong_class", "subclasses", [rs.name_of("subclass", str(sub["ref"])),
				rs.name_of("class", owner)]))
		elif int(class_levels[owner]) < sl:
			issues.append(CharValidate.issue("info", "subclass_level", "subclasses." + owner, [rs.name_of("class", owner), sl]))
		else:
			sheet["subclasses"][owner] = str(sub["ref"])
	return any


## Mapped language keys -> the record choices["languages:legacy"] and, when the rules do not grant them already,
## profs_extra.languages {key, origin: "legacy"} (not a deviation); unmatched words -> profs_extra.languages (free text).
static func _languages(d: Dictionary, m: Dictionary, derived: Dictionary) -> void:
	var sheet: Dictionary = d["sheet"]
	var lm: Dictionary = m.get("languages", {})
	var refs: Array = lm.get("refs", [])
	if not refs.is_empty():
		sheet["choices"]["languages:legacy"] = refs.duplicate()
	var have: Array = SheetDoc.dig(derived, ["profs", "languages"]) if SheetDoc.dig(derived, ["profs", "languages"]) is Array else []
	var list: Array = sheet["profs_extra"]["languages"]
	for r: Variant in refs:
		if not (r in have) and not _has_key(list, str(r)):
			list.append({"key": str(r), "origin": "legacy"})
	for w: Variant in lm.get("rest", []):
		if not _has_key(list, str(w)):
			list.append(str(w))


## Old save proficiencies (non-empty) against the computed set: extra -> profs_extra.saves, missing -> profs_removed.saves
## (origin import). An empty old list keeps the computed set (what SaveBonus derived from the first class before).
static func _saves(d: Dictionary, derived: Dictionary, before: Dictionary) -> void:
	var old := _set_of(before.get("save_proficiencies", []))
	if old.is_empty():
		return
	var sheet: Dictionary = d["sheet"]
	var now := _set_of(derived.get("save_proficiencies", []))
	var extra: Array = sheet["profs_extra"]["saves"]
	var removed: Array = sheet["profs_removed"]["saves"]
	for a: String in SheetDoc.ABILITIES:
		if a in old and not (a in now) and not _has_key(extra, a):
			extra.append({"key": a, "origin": "import"})
		elif a in now and not (a in old) and not _has_key(removed, a):
			removed.append({"key": a, "origin": "import"})


## 1.6 step 6: every old flat value that differs from the computed one becomes an import override. Returns the keys.
static func _grandfather(d: Dictionary, derived: Dictionary, before: Dictionary) -> Array:
	var out: Array = []
	for pk: String in NUM_KEYS:
		var old: Variant = _old_number(d, pk)
		if old == null:
			continue
		var key: String = NUM_KEYS[pk]
		var r: Variant = SheetDoc.computed(derived, key)
		var dflt := SheetDoc.FACTORY_DEFAULTS.has(key) and SheetDoc.same(old, SheetDoc.FACTORY_DEFAULTS[key])
		if r == null:
			# the rules cannot compute it now (no levels): keep a typed value; the factory default is never projected anyway
			if not dflt:
				SheetDoc.set_override(d, key, old, null, "import", "pin")
				out.append(key)
			continue
		if SheetDoc.same(old, r):
			continue
		if dflt:
			SheetDoc.set_override(d, key, old, r, "import", "pin", {"default": true})
		else:
			# the gap stands for what the migration could not bring over (armour, feats …): it is dropped as soon as a
			# new source starts to count for this value (SheetDoc.release_pins), so it never counts twice
			SheetDoc.set_override(d, key, old, r, "import", "offset", {"srcs": SheetDoc.sources(derived, key)})
		out.append(key)
	for pk: String in TEXT_KEYS:
		if not before.has(pk):
			continue
		var old_t := str(before[pk])
		var key: String = TEXT_KEYS[pk]
		var r: Variant = SheetDoc.computed(derived, key)
		if r == null:
			if old_t.is_empty():
				continue
		elif SheetDoc.same(old_t, str(r)):
			continue
		# an empty old text was the factory value (never typed): grouped with the "never entered" values
		SheetDoc.set_override(d, key, old_t, r, "import", "pin", {"default": true} if old_t.is_empty() else {})
		out.append(key)
	return out


## Name overrides (SheetDoc.NAME_KEYS) that only repeat the rule set's own name of what the sheet has picked – a data
## name in any language or the slug ("Dwarf" or "Zwerg" for the dwarf) – are no own wording: they are dropped (in place),
## so the sheet shows the rule set's name in the UI language. Own wordings ("Kämpferin", "Zwerg vom Berg") and names of
## something else stay. Used by the migration and on every open of a sheet (older migrations pinned such names).
## -> the dropped keys.
static func drop_exact_names(doc: Dictionary, rs: RuleSet) -> Array[String]:
	var out: Array[String] = []
	if rs == null or not SheetDoc.has_sheet(doc):
		return out
	var sh: Dictionary = doc["sheet"]
	if not (sh.get("overrides") is Dictionary):
		return out
	var ov: Dictionary = sh["overrides"]
	for key: String in SheetDoc.NAME_KEYS:
		if not (ov.get(key) is Dictionary):
			continue
		var text := str((ov[key] as Dictionary).get("value", "")).strip_edges()
		if not text.is_empty() and _names_pick(sh, rs, key, text):
			ov.erase(key)
			out.append(key)
	return out


## True when `text` names exactly (SheetMapper.exact) what the sheet has for `key`.
static func _names_pick(sh: Dictionary, rs: RuleSet, key: String, text: String) -> bool:
	match key:
		"species_text", "background_text":
			var part: Dictionary = sh.get(key.trim_suffix("_text"), {}) if sh.get(key.trim_suffix("_text")) is Dictionary else {}
			var ref := str(part.get("ref", ""))
			var hit := SheetMapper.exact(rs, key.trim_suffix("_text"), text)
			if ref.is_empty() or hit.is_empty() or str(hit["ref"]) != ref:
				return false
			if str(hit["lineage"]).is_empty():
				return true
			# a lineage name ("Hochelf") is only the sheet's name where the species text is the lineage's (2014); in 2024
			# the species text is "Elf" and the old text says more
			return rs.edition == "2014" and str(hit["lineage"]) == str(part.get("lineage", ""))
		"subclass_text":
			var hit2 := SheetMapper.exact(rs, "subclass", text)
			var subs: Dictionary = sh.get("subclasses", {}) if sh.get("subclasses") is Dictionary else {}
			return not hit2.is_empty() and str(hit2["ref"]) in subs.values().map(func(v: Variant) -> String: return str(v))
		"class_text":
			if sh.get("classes_free") is Array and not (sh["classes_free"] as Array).is_empty():
				return false
			var have := {}
			var total := 0
			for l: Variant in (sh.get("levels") if sh.get("levels") is Array else []):
				var c := str((l as Dictionary).get("class", "")) if l is Dictionary else ""
				if not c.is_empty():
					have[c] = int(have.get(c, 0)) + 1
					total += 1
			if have.is_empty():
				return false
			var got := {}
			for c: Dictionary in SheetMapper.parse_classes(text, total):
				var hit3 := SheetMapper.exact(rs, "class", str(c["name"]))
				if hit3.is_empty():
					return false
				got[str(hit3["ref"])] = int(got.get(str(hit3["ref"]), 0)) + int(c["level"])
			return SheetDoc.same(got, have)
	return false


## Abilities: unchanged by construction (abilities_final); anything else (an effect raising a score) is kept as a pin.
static func _grandfather_abilities(d: Dictionary, derived: Dictionary, before: Dictionary) -> Array:
	var out: Array = []
	var ab: Dictionary = before.get("abilities", {}) if before.get("abilities") is Dictionary else {}
	for a: String in SheetDoc.ABILITIES:
		if not ab.has(a):
			continue
		var r2: Variant = SheetDoc.computed(derived, "ability." + a)
		if r2 != null and not SheetDoc.same(Store.i(ab[a], 10), r2):
			SheetDoc.set_override(d, "ability." + a, Store.i(ab[a], 10), r2, "import", "pin")
			out.append("ability." + a)
	return out


## remap with the helper on: manual overrides kept from the old sheet become import overrides (numbers: offset), like
## CharBuild.set_helper "offset" – the helper never holds manual overrides.
static func _kept_overrides_to_import(d: Dictionary, derived: Dictionary) -> void:
	var ov: Dictionary = d["sheet"]["overrides"]
	for k: Variant in ov.keys():
		var o: Dictionary = ov[k]
		if str(o.get("origin", "")) != "manual":
			continue
		var r: Variant = SheetDoc.computed(derived, str(k))
		var numeric := (o.get("value") is int or o.get("value") is float) and (r is int or r is float)
		SheetDoc.set_override(d, str(k), o.get("value"), r, "import", "offset" if numeric else "pin")


## SheetProject.write, then the state the projection must not touch is put back: hp (write clamps it), and an old save
## list that equals the new one as a set keeps its order. Returns the flat keys whose value changed (deep compare).
static func _write_projection(d: Dictionary, derived: Dictionary, before: Dictionary) -> Array:
	var had_hp := d.has("hp")
	var hp: Variant = d.get("hp")
	SheetProject.write(d, derived)
	if had_hp:
		d["hp"] = hp
	else:
		d.erase("hp")
	var old_saves: Variant = before.get("save_proficiencies")
	if old_saves is Array and not (old_saves as Array).is_empty() and _set_of(old_saves) == _set_of(d.get("save_proficiencies")):
		d["save_proficiencies"] = (old_saves as Array).duplicate()
	var changed: Array = []
	for k: String in SheetDoc.PROJECTION_KEYS:
		if before.has(k) != d.has(k) or (before.has(k) and not SheetDoc.same(before[k], d[k])):
			changed.append(k)
	return changed


## remap: the non-identity parts of an existing sheet. Overrides of projection keys, imported/legacy proficiency entries
## and the legacy language record are rebuilt from the flat values; unknown keys are kept.
static func _keep_into(sheet: Dictionary, keep: Dictionary) -> void:
	var known := SheetDoc.empty("", "", false)
	for k: Variant in keep:
		if str(k) in KEEP_KEYS or not known.has(k):
			sheet[k] = keep[k].duplicate(true) if (keep[k] is Dictionary or keep[k] is Array) else keep[k]
	if keep.get("choices") is Dictionary:
		for id: Variant in keep["choices"]:
			if str(id) != "languages:legacy":
				var cv: Variant = keep["choices"][id]
				sheet["choices"][id] = cv.duplicate(true) if (cv is Array or cv is Dictionary) else cv
	if keep.get("profs_extra") is Dictionary:
		var pe: Dictionary = keep["profs_extra"]
		for kind: Variant in pe:
			var v: Variant = pe[kind]
			if v is Array:
				var lst: Array = []
				for e: Variant in v:
					if e is Dictionary and str((e as Dictionary).get("origin", "")) in ["import", "legacy"]:
						continue
					lst.append(e.duplicate(true) if e is Dictionary else e)
				sheet["profs_extra"][kind] = lst
			elif v is Dictionary:
				sheet["profs_extra"][kind] = (v as Dictionary).duplicate(true)
	if keep.get("profs_removed") is Dictionary and (keep["profs_removed"] as Dictionary).get("saves") is Array:
		for e: Variant in keep["profs_removed"]["saves"]:
			if not (e is Dictionary and str((e as Dictionary).get("origin", "")) == "import"):
				(sheet["profs_removed"]["saves"] as Array).append(e)
	if keep.get("overrides") is Dictionary:
		var proj_keys: Array = NUM_KEYS.values() + TEXT_KEYS.values()
		for k: Variant in keep["overrides"]:
			if not (str(k) in proj_keys) and not str(k).begins_with("ability."):
				sheet["overrides"][k] = (keep["overrides"][k] as Dictionary).duplicate(true) if keep["overrides"][k] is Dictionary else keep["overrides"][k]

# ---------------------------------------------------------------- helpers

## The flat projection values of a character (deep copies of the keys it has).
static func _projection_of(d: Dictionary) -> Dictionary:
	var out := {}
	for k: String in SheetDoc.PROJECTION_KEYS:
		if d.has(k) and d[k] != null:
			out[k] = d[k].duplicate(true) if (d[k] is Dictionary or d[k] is Array) else d[k]
	return out


## An old numeric flat value in override units (darkvision: cells -> ft); null when missing or not a number.
static func _old_number(d: Dictionary, pk: String) -> Variant:
	var v: Variant = d.get(pk)
	if v is String and (v as String).strip_edges().is_valid_float():
		v = (v as String).strip_edges().to_float()
	if not (v is int or v is float):
		return null
	if pk == "darkvision":
		var ft := float(v) * SheetDoc.FT_PER_CELL
		if is_equal_approx(ft, roundf(ft)):
			return int(ft)
		return ft
	return int(v) if is_equal_approx(float(v), roundf(float(v))) else v


static func _abilities(d: Dictionary) -> Dictionary:
	var ab: Dictionary = d.get("abilities", {}) if d.get("abilities") is Dictionary else {}
	var out := {}
	for a: String in SheetDoc.ABILITIES:
		out[a] = Store.i(ab.get(a), 10)
	return out


static func _ok(m: Dictionary) -> bool:
	return str(m.get("conf", "")) in ["exact", "alias"] and not str(m.get("ref", "")).is_empty()


static func _sets(ctx: Dictionary) -> Dictionary:
	var out := {}
	var s: Variant = ctx.get("rule_sets", {})
	if s is Dictionary:
		for id: Variant in s:
			if s[id] is RuleSet:
				out[str(id)] = s[id]
	return out


static func _rs(ctx: Dictionary, rid: String) -> RuleSet:
	if rid.is_empty():
		return null
	var s := _sets(ctx)
	return s[rid] if s.has(rid) else null


## Campaign system -> rules id: the official systems, else a rule set of ctx with that system, else "" (no rules).
static func _for_system(sys: String, ctx: Dictionary) -> String:
	if RuleSets.SYSTEM_RULES.has(sys):
		return str(RuleSets.SYSTEM_RULES[sys])
	var sets := _sets(ctx)
	var ids: Array = sets.keys()
	ids.sort()
	for id: Variant in ids:
		if (sets[id] as RuleSet).system == sys:
			return str(id)
	return ""


static func _template(ctx: Dictionary, rid: String) -> String:
	var t: Variant = ctx.get("templates", {})
	if t is Dictionary and not str((t as Dictionary).get(rid, "")).is_empty():
		return str(t[rid])
	return SheetTemplates.builtin_for(rid)


static func _template_version(ctx: Dictionary, tid: String) -> String:
	var v: Variant = ctx.get("template_versions", {})
	return str((v as Dictionary).get(tid, "")) if v is Dictionary else ""


## Sorted unique ability keys of a save list (strings or {key}).
static func _set_of(v: Variant) -> Array:
	var out: Array = []
	if v is Array:
		for e: Variant in v:
			var s := str((e as Dictionary).get("key", "")) if e is Dictionary else str(e)
			s = s.strip_edges().to_lower()
			if not s.is_empty() and not (s in out):
				out.append(s)
	out.sort()
	return out


static func _has_key(list: Array, key: String) -> bool:
	for e: Variant in list:
		if (e is Dictionary and str((e as Dictionary).get("key", "")) == key) or (not (e is Dictionary) and str(e) == key):
			return true
	return false


## Puts `src` into `dst` in place (the same Dictionary object stays referenced by callers and Campaigns).
static func _replace(dst: Dictionary, src: Dictionary) -> void:
	if is_same(dst, src):
		return
	for k: Variant in dst.keys():
		if not src.has(k):
			dst.erase(k)
	for k: Variant in src:
		dst[k] = src[k]


## Saves through Campaigns when the character is one of its characters. -> true when saved.
static func _save(doc: Dictionary) -> bool:
	var id := str(doc.get("id", ""))
	if id.is_empty() or Campaigns.get_character(id).is_empty():
		return false
	Campaigns.save_character(doc)
	return true


static func _bool(v: Variant) -> bool:
	if v is bool:
		return v
	if v is int or v is float:
		return float(v) != 0.0
	return str(v).to_lower() == "true"
