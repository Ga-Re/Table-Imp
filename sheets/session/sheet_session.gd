class_name SheetSession
extends RefCounted
## The one object sheet views and widgets talk to (design 5.1): the character document, its rule set and template, the
## current derive (CharCalc + overrides) and issues, undo/redo, debounced saving and the live links to the rest of the app.
##
## One live session per character id (weak cache): open() returns the session that is already open. `doc` is the SHARED
## dict of Campaigns.get_character(), so Play, phones and the party table see every change at once.
##
## Saving: every change marks the session dirty; 0.6 s later (or on flush()) sheet.rev goes up by one and the character is
## saved. A pending save keeps the session alive. A session never writes into another workspace than the one it was opened in.
##
## Live state: Play writes hp / hp_temp / conditions straight into the shared dict and saves later, so the session also listens
## to Play.tokens_changed / initiative_changed / state_changed (the derive cache key is sheet.rev + a hash of the state keys).
## Campaigns.changed from other writers re-derives (foreign edits become overrides, 1.5). App.workspace_leaving flushes,
## App.workspace_changed closes every session and reloads the registries, App.language_changed re-projects (display texts in the
## new language – no foreign edit). The hooks are connected once (_ensure_hooks).
##
## Migration (P5, same layer) is looked up BY PATH (design 7.0, permanent): res://sheets/migrate/sheet_migrate.gd
## SheetMigrate.ensure(doc), guarded by ResourceLoader.exists. Without it a character without a sheet gets a free sheet whose
## overrides pin every current value (nothing visible changes).

signal changed(keys: Array)
signal issues_changed
signal closed

const DEBOUNCE := 0.6
const MIGRATE_PATH := "res://sheets/migrate/sheet_migrate.gd"
## State keys whose hash goes into the derive cache key (Play and phones write them).
const LIVE_KEYS: Array[String] = ["hp", "hp_temp", "conditions", "death_saves", "purses"]
## Sheet paths that set_value may write in both modes; FREE_PATHS only while the rules helper is off.
const ALWAYS_PATHS: Array[String] = ["text", "custom", "xp", "inspiration", "attacks_extra"]
const FREE_PATHS: Array[String] = ["abilities_base", "abilities_method", "species", "background", "classes_free", "profs_extra"]
## CharBuild actions that need the rules package while the rules helper is on (3.6).
const RULES_ONLY: Array[String] = ["set_abilities", "set_species", "set_background", "add_level", "remove_last_level", "set_subclass",
	"set_choice", "add_feat", "remove_feat", "add_spell", "set_spell_state", "remove_spell", "apply_starting_equipment", "grant_swaps"]
## Actions that pick a species, background, class or subclass through the rules (drop_picked_names).
const NAME_PICKS: Array[String] = ["set_species", "set_background", "add_level", "remove_last_level", "set_subclass"]
## Top-level keys and sheet keys that never go into the undo history.
const NO_HISTORY: Array[String] = ["sheet", "updated", "id", "created"]
const NO_HISTORY_SHEET: Array[String] = ["rev", "proj", "rules_version", "template_version"]

static var _live: Dictionary = {}       # id -> WeakRef(SheetSession)
static var _pending: Dictionary = {}    # id -> SheetSession (strong while a debounced save waits)
static var _hooked := false

var id := ""
var doc: Dictionary = {}
var rs: RuleSet
var template: SheetTemplate
var derived: Dictionary = {}
var issues: Array = []
var history := SheetHistory.new()
## Migration report of open() ({} when nothing was migrated).
var report: Dictionary = {}
## Override keys released by the last derive ("follows the rules now", 1.4) – shown once.
var released: Array[String] = []

var _ws := ""
var _dirty := false
var _gen := 0
var _saving := false
var _closed := false
var _depth := 0
var _before: Dictionary = {}
var _key := ""
var _live_hash := 0
var _notes: Array = []                  # session-level info issues (rules_updated, pin_released)

# ================================================================ open / close

## The live session of a character (migrated, derived); null when the id is unknown.
static func open(character_id: String) -> SheetSession:
	_ensure_hooks()
	var cur: Dictionary = Campaigns.get_character(character_id)
	if cur.is_empty():
		return null
	var s := live(character_id)
	if s != null:
		if is_same(s.doc, cur):
			return s
		s._detach()
	s = SheetSession.new()
	s.id = character_id
	s.doc = cur
	s._ws = App.workspace
	s._prepare()
	_live[character_id] = weakref(s)     # after the migration save: its Campaigns.changed must not reach a half-built session
	return s


## The open session of a character, or null.
static func live(character_id: String) -> SheetSession:
	var w: Variant = _live.get(character_id)
	if w is WeakRef:
		var o: Variant = (w as WeakRef).get_ref()
		if o is SheetSession and not (o as SheetSession)._closed:
			return o
	return null


## Every open session.
static func all_live() -> Array[SheetSession]:
	var out: Array[SheetSession] = []
	for k: Variant in _live.keys():
		var s := live(str(k))
		if s != null:
			out.append(s)
		else:
			_live.erase(k)
	return out


## Runs SheetMigrate.ensure(doc) through its path (P5, design 7.0). -> {migrated, report}. Characters that already have a sheet
## of this version are left alone. Without the migration script a character without a sheet gets a free sheet that pins
## every current value (fallback_sheet).
static func migrate(d: Dictionary) -> Dictionary:
	if SheetDoc.has_sheet(d) and Store.i((d["sheet"] as Dictionary).get("v"), 0) >= SheetDoc.VERSION:
		return {"migrated": false, "report": {}}
	if ResourceLoader.exists(MIGRATE_PATH):
		var sc := load(MIGRATE_PATH) as GDScript
		if sc != null:
			var r: Variant = sc.call("ensure", d)
			if SheetDoc.has_sheet(d):
				return r if r is Dictionary else {"migrated": true, "report": {}}
	if not SheetDoc.has_sheet(d):
		fallback_sheet(d)
		return {"migrated": true, "report": {}}
	return {"migrated": false, "report": {}}


## A free sheet (rules "", template "free", helper off) for a character without one, used only when the migration script is
## missing: the ability scores become the base and every other projected value a manual pin, so the projection writes the
## same flat values back.
static func fallback_sheet(d: Dictionary) -> void:
	var sh := SheetDoc.empty("", "free", false)
	d["sheet"] = sh
	var ab: Dictionary = d.get("abilities") if d.get("abilities") is Dictionary else {}
	for a: String in SheetDoc.ABILITIES:
		sh["abilities_base"][a] = Store.i(ab.get(a), 10)
	sh["abilities_final"] = true
	sh["abilities_method"] = "legacy"
	for pk: Variant in SheetProject.OVERRIDE_OF:
		if not d.has(pk) or d[pk] == null:
			continue
		var v: Variant = d[pk]
		if str(pk) == "darkvision":
			v = int(round(Store.f(v) * SheetDoc.FT_PER_CELL))
		SheetDoc.set_override(d, str(SheetProject.OVERRIDE_OF[pk]), v, null, "manual", "pin")
	if d.get("save_proficiencies") is Array:
		for s: Variant in d["save_proficiencies"]:
			(sh["profs_extra"]["saves"] as Array).append({"key": str(s), "origin": "import"})


## Saves what is pending (same workspace only) and detaches the session. Views should drop it afterwards.
func close() -> void:
	flush()
	_detach()


func is_closed() -> bool:
	return _closed

# ================================================================ state

## Rules helper effective: sheet.helper AND the rules package installed.
func helper_on() -> bool:
	return rs != null and bool(_sheet().get("helper", false))


## The rules package of sheet.rules is installed (3.6).
func helper_available() -> bool:
	return rs != null


## sheet.helper is on (also while its rules package is missing: then derived values stay locked, 3.6).
func strict() -> bool:
	return bool(_sheet().get("helper", false))


## The campaign the sheet belongs to: the running one if the character is in it, else the first unfinished one.
func campaign_id() -> String:
	return CampaignUnits.campaign_of(id)


## Campaign house rules the rules engine needs (Q3).
func house() -> Dictionary:
	return {"hp_max": CampaignRules.is_on(campaign_id(), "hp_max_level")}


## Display name of a rules key (3.4): compendium name in the UI language → rules data name → readable slug.
func name_of(kind: String, slug: String) -> String:
	if slug.is_empty():
		return ""
	if rs == null:
		return RuleSet.pretty(slug)
	if kind in RulesRefs.TYPES and not slug.contains(":"):
		var n := RulesRefs.display_name(rs.system, kind, slug)
		if not n.is_empty():
			return n
	return rs.name_of(kind, slug)


## A formula ref (4.3) over the current derive and doc.
func value(ref: String) -> Variant:
	return SheetService.resolve(doc, derived, ref, template)


## Resolver Callable for SheetFormula / SheetTemplate.visible.
func resolver() -> Callable:
	return value


## The cache key of the current state (sheet.rev + live state hash).
static func cache_key(d: Dictionary) -> String:
	var sh: Variant = d.get("sheet")
	var rev := Store.i((sh as Dictionary).get("rev"), 0) if sh is Dictionary else -1
	var rules := str((sh as Dictionary).get("rules", "")) if sh is Dictionary else ""
	return "%d|%d|%s|%s" % [rev, live_hash(d), rules, str(RuleSets.is_installed(rules)) if not rules.is_empty() else "-"]


static func live_hash(d: Dictionary) -> int:
	var parts: Array = []
	for k: String in LIVE_KEYS:
		parts.append(d.get(k))
	return hash(var_to_str(parts))

# ================================================================ editing

## May set_value() write this key now?
func can_edit(key: String) -> bool:
	return _edit_target(key, false)["ok"]


## Writes a state key ("hp", "conditions", "notes" …), a sheet path ("sheet.text.backstory", "sheet.custom.<k>", "sheet.xp",
## "sheet.inspiration"; free mode also "sheet.species.name" …) or an override / projection key ("ac", "skill.stealth",
## "class_name" …; free mode only, null = back to the rule value). -> {ok, error}
func set_value(key: String, v: Variant) -> Dictionary:
	if _closed:
		return _fail(I18n.t("The sheet is closed."))
	var t := _edit_target(key, v == null)
	if not bool(t["ok"]):
		return _fail(str(t["error"]))
	return _step(I18n.t("Change##undo"), func() -> Dictionary: return _write(t, key, v))


## Runs a CharBuild action or a SheetActions action by name as one undo step. -> the action's result
## ({ok, error, errors, changed, result}).
func act(action: String, args: Dictionary = {}) -> Dictionary:
	if _closed:
		return _fail(I18n.t("The sheet is closed."))
	var a := args.duplicate(true)
	var opts := {}
	if action in SheetActions.ACTIONS:
		return _step(_label(action), func() -> Dictionary: return SheetActions.run(doc, rs, derived, action, a))
	if strict() and rs == null and action in RULES_ONLY:
		return _fail(I18n.t("The rules package “%s” is not installed. Install it or turn the rules helper off.") % RuleSets.known_title(str(_sheet().get("rules", ""))))
	if action == "add_level":
		if not a.has("house"):
			a["house"] = house()
		opts["level_up"] = true
	return _step(_label(action), func() -> Dictionary: return _build(action, a), opts)


## Several actions as ONE undo step (assistants). fn() may return {ok: false, error}: then everything fn changed is undone.
## -> {ok, error}
func batch(label: String, fn: Callable) -> Dictionary:
	return _step(label, func() -> Dictionary:
		var r: Variant = fn.call()
		return r if r is Dictionary else {"ok": true})


## Rolls a sheet value through the dice tray (history, session log, TV). keys: check.<a>, save.<a>, skill.<s>, init,
## attack.<uid>, damage.<uid>, death, hit_die.<dN>, spell_attack, formula:<text>. mods: {adv, dis, hidden, visibility, open,
## seed}. A death save applies its result (SheetActions.death_save).
func roll(key: String, mods: Dictionary = {}) -> Dictionary:
	var f := SheetActions.roll_formula(derived, key, name_of)
	if not bool(f["ok"]):
		return {"ok": false, "error": str(f["error"])}
	var opts := {"kind": str(f["kind"]), "who": str(doc.get("name", "")), "label": str(f["label"])}
	var adv := bool(mods.get("adv", false)) or str(f["mode"]) == "adv"
	var dis := bool(mods.get("dis", false)) or str(f["mode"]) == "dis"
	if adv != dis:
		opts["mode"] = "adv" if adv else "dis"
	if bool(mods.get("hidden", false)):
		opts["visibility"] = "gm"
	for k: String in ["visibility", "open", "seed", "rng"]:
		if mods.has(k):
			opts[k] = mods[k]
	opts["live"] = bool(mods.get("live", false)) and key != "death"      # a death save needs its number at once
	var res := DiceTray.roll(str(f["formula"]), opts)
	if key == "death" and bool(res.get("ok", false)) and SheetActions.is_dying(doc):
		var n := _natural(res)
		res["death"] = act("death_save", {"roll": n})
	return res


func undo() -> bool:
	if not history.can_undo():
		return false
	history.undo(doc)
	_after_restore()
	return true


func redo() -> bool:
	if not history.can_redo():
		return false
	history.redo(doc)
	_after_restore()
	return true


## A widget changed the shared dict in place (e.g. the purse editor): re-derive, save later and tell the views. No undo step.
func edited(keys: Array = []) -> void:
	if _closed:
		return
	var touched := _derive(false)
	_touch()
	var all: Array = keys.duplicate()
	for k: Variant in touched:
		if not (k in all):
			all.append(k)
	changed.emit(all)


func can_undo() -> bool:
	return history.can_undo()


func can_redo() -> bool:
	return history.can_redo()


## Saves now when something is pending (sheet.rev + 1). Never into another workspace.
func flush() -> void:
	if not _dirty:
		return
	var _keep: SheetSession = self       # erasing _pending below may drop the last strong reference
	_dirty = false
	_gen += 1
	if _closed or App.workspace != _ws or Campaigns.get_character(id).is_empty():
		_pending.erase(id)
		return
	if not is_same(Campaigns.get_character(id), doc):
		# another writer replaced the character meanwhile: never save the stale dict over it
		_pending.erase(id)
		sync("character", id)
		return
	var sh := _sheet()
	sh["rev"] = Store.i(sh.get("rev"), 0) + 1
	_saving = true
	Campaigns.save_character(doc)
	_saving = false
	_key = cache_key(doc)
	if _pending.get(id) == self:
		_pending.erase(id)


func is_dirty() -> bool:
	return _dirty


## Campaigns.changed of this character (the host forwards it too): adopt a replaced dict, look for foreign edits, re-derive.
func sync(kind: String, changed_id: String) -> void:
	if _closed or _saving:
		return
	if kind == "character" and (changed_id == id or changed_id.is_empty()):
		var cur: Dictionary = Campaigns.get_character(id)
		if cur.is_empty() or App.workspace != _ws:
			_detach()
			return
		if not is_same(cur, doc):
			doc = cur
			migrate(doc)
		_load_refs()
		if _derive(true).size() > 0:
			_touch()
		changed.emit([])
	elif kind == "campaign":
		_derive(false)
		changed.emit(["campaign"])


## Re-derive when the live state or the rev moved since the last derive (Play, phones). -> true when it re-derived.
func refresh() -> bool:
	if _closed:
		return false
	var cur: Dictionary = Campaigns.get_character(id)
	if cur.is_empty():
		_detach()
		return false
	if not is_same(cur, doc):
		sync("character", id)
		return true
	if cache_key(doc) == _key:
		return false
	var keys := _derive(false)
	if not keys.is_empty():
		_touch()
	changed.emit(keys)
	return true

# ================================================================ internals: derive

func _prepare() -> void:
	var m := migrate(doc)
	report = m.get("report", {}) if m.get("report") is Dictionary else {}
	_load_refs()
	var names := _drop_exact_names()
	var keys := _derive(true)
	if bool(m.get("migrated", false)) or not keys.is_empty() or not names.is_empty():
		_touch()


## SheetMigrate.drop_exact_names through its path (older sheets pinned the rule set's own names, e.g. "Dwarf" in a German
## UI): those names show in the UI language. -> the dropped override keys.
func _drop_exact_names() -> Array:
	if rs == null or not ResourceLoader.exists(MIGRATE_PATH):
		return []
	var sc := load(MIGRATE_PATH) as GDScript
	var r: Variant = sc.call("drop_exact_names", doc, rs) if sc != null else []
	return r if r is Array else []


func _load_refs() -> void:
	var sh := SheetDoc.sheet(doc)
	rs = RuleSets.get_set(str(sh.get("rules", "")))
	var tid := SheetTemplates.fallback_for(doc)
	template = SheetTemplates.get_template(tid)
	if template == null:
		template = SheetTemplates.get_template("free")
	if template != null and template.id == str(sh.get("template", "")) and SheetTemplate.migrate_custom(doc, template):
		_dirty = true


## derive → (foreign edits) → released pins → projection. -> changed flat keys / paths.
func _derive(check_foreign: bool, opts: Dictionary = {}) -> Array:
	var touched: Array = []
	var sh := _sheet()
	derived = CharCalc.derive(doc, rs, _ctx())
	if check_foreign:
		var edits := SheetProject.foreign_edits(doc, _same_refs)
		if not edits.is_empty():
			touched.append_array(SheetProject.adopt_foreign(doc, derived, edits))
	var rel := SheetDoc.release_pins(doc, derived, _same_rule_text)
	if not rel.is_empty():
		released = rel
		touched.append("sheet.overrides")
	_notes = _notes.filter(func(n: Dictionary) -> bool: return str(n.get("code", "")) != "pin_released")
	if not released.is_empty():
		var labels := PackedStringArray()
		for k: String in released:
			labels.append(SheetDoc.label(k, _skill_namer()))
		_notes.append(CharValidate.issue("info", "pin_released", "overrides", [", ".join(labels)]))
	if rs != null and str(sh.get("rules_version", "")) != rs.version:
		if not str(sh.get("rules_version", "")).is_empty():
			_notes = _notes.filter(func(n: Dictionary) -> bool: return str(n.get("code", "")) != "rules_updated")
			_notes.append(CharValidate.issue("info", "rules_updated", "rules_version", [rs.version]))
		sh["rules_version"] = rs.version
		touched.append("sheet.rules_version")
	touched.append_array(SheetProject.write(doc, derived, opts))
	var all: Array = (derived.get("issues", []) as Array).duplicate()
	for n: Variant in _notes:
		if not all.any(func(x: Variant) -> bool: return x is Dictionary and str((x as Dictionary).get("code", "")) == str((n as Dictionary)["code"])):
			all.append(n)
	issues = all
	_key = cache_key(doc)
	_live_hash = live_hash(doc)
	issues_changed.emit()
	return touched


func _ctx() -> Dictionary:
	return {"house": house(), "names": name_of, "extra_weight": CampaignMoney.weight(campaign_id(), doc)}


## SheetProject.foreign_edits names check: the flat text names the same refs in another UI language (1.5).
func _same_refs(key: String, flat: String, _projected: String) -> bool:
	var pk := key
	var cur := I18n.language
	var langs: Array = [I18n.DEFAULT]
	for l: Array in I18n.LANGUAGES:
		if not (str(l[1]) in langs):
			langs.append(str(l[1]))
	var found := false
	for lang: Variant in langs:
		if str(lang) == cur:
			continue
		I18n.language = str(lang)
		var d2 := CharCalc.derive(doc, rs, _ctx())
		var vals := SheetProject.values(doc, d2)
		I18n.language = cur
		if vals.has(pk) and str(vals[pk]) == flat:
			found = true
			break
	I18n.language = cur
	return found


## release_pins text check: a text pin's rule value is the computed text in another UI language (a language switch is no
## rule change – the player's own wording stays).
func _same_rule_text(key: String, rule: String, _now: String) -> bool:
	var cur := I18n.language
	var found := false
	for l: Array in I18n.LANGUAGES:
		var lang := str(l[1])
		if lang == cur:
			continue
		I18n.language = lang
		var t: Variant = SheetDoc.computed(CharCalc.derive(doc, rs, _ctx()), key)
		I18n.language = cur
		if t != null and str(t) == rule:
			found = true
			break
	I18n.language = cur
	return found


func _skill_namer() -> Callable:
	return func(s: String) -> String: return name_of("skill", s)

# ================================================================ internals: steps

## One undo step: capture → fn() mutates doc (→ {ok, changed?, error}) → derive + project → record → save later → changed.
func _step(label: String, fn: Callable, opts: Dictionary = {}) -> Dictionary:
	var outer := _depth == 0
	if outer:
		_before = _capture()
	_depth += 1
	var r: Variant = fn.call()
	_depth -= 1
	var res: Dictionary = r if r is Dictionary else {"ok": true}
	if not res.has("ok"):
		res["ok"] = true
	if not bool(res["ok"]):
		if outer:
			_restore(_before)
			_before = {}
		if not res.has("error"):
			res["error"] = ""
		return res
	var keys := _derive(false, opts)
	if outer:
		var after := _capture()
		var diff := _diff(_before, after)
		history.record(label, diff[0], diff[1])
		_before = {}
		_touch()
		var all: Array = []
		for k: Variant in res.get("changed", []):
			if not (k in all):
				all.append(k)
		for k: Variant in keys:
			if not (k in all):
				all.append(k)
		changed.emit(all)
	if not res.has("error"):
		res["error"] = ""
	return res


func _build(action: String, a: Dictionary) -> Dictionary:
	var r: Dictionary
	match action:
		"set_rules":
			var rid := str(a.get("rules", ""))
			r = CharBuild.set_rules(doc, RuleSets.get_set(rid), a)
		"set_helper":
			r = CharBuild.set_helper(doc, rs, a)
		"set_override":
			r = CharBuild.set_override(doc, rs, a)
		"apply_starting_equipment":
			r = CharBuild.apply_starting_equipment(doc, rs, a)
		_:
			r = CharBuild.run(doc, rs, action, a)
	if bool(r.get("ok", false)) and r.get("doc") is Dictionary:
		if action in NAME_PICKS:
			drop_picked_names(r["doc"], derived, CharCalc.derive(r["doc"], rs, _ctx()))
		_adopt(r["doc"])
		if action in ["set_rules", "set_helper"]:
			_load_refs()
	return r


## A species, background, class or subclass picked through the rules replaces an own text of that name (an older own text,
## e.g. pinned by the migration, would hide the pick): every name override (SheetDoc.NAME_KEYS) of `d` whose computed text
## the pick changed (`before` -> `after` derive) is dropped. Returns the dropped keys. The class text is compared without
## the class levels ("Fighter 3 / Wizard 2"): a level in a class the character already has picks no class.
static func drop_picked_names(d: Dictionary, before: Dictionary, after: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for key: String in SheetDoc.NAME_KEYS:
		if SheetDoc.dig(d, ["sheet", "overrides", key]) == null:
			continue
		var was: Variant = SheetDoc.computed(before, key)
		var now: Variant = SheetDoc.computed(after, key)
		if key == "class_text" and now != null:
			was = _class_names(before) if was != null else was
			now = _class_names(after)
		if now != null and not str(now).is_empty() and (was == null or not SheetDoc.same(str(was), str(now))):
			SheetDoc.clear_override(d, key)
			out.append(key)
	return out


## The classes of a derive without their levels ("Fighter / Wizard"), for comparing class picks.
static func _class_names(derived: Dictionary) -> String:
	var names := PackedStringArray()
	for c: Variant in derived.get("classes", []):
		if c is Dictionary:
			names.append(str((c as Dictionary).get("slug", "")) + "|" + str((c as Dictionary).get("name", "")))
	return " / ".join(names)


## Copies a changed document (CharBuild results are deep copies) into the shared dict, in place.
func _adopt(d: Dictionary) -> void:
	for k: Variant in doc.keys():
		if not d.has(k):
			doc.erase(k)
	for k: Variant in d:
		doc[k] = d[k]


func _after_restore() -> void:
	SheetDoc.normalize(doc)
	_load_refs()
	_derive(false)
	_touch()
	changed.emit([])


## {path: copy} of every top-level key (state + projection) and every sheet key (the undo unit, design 6.0).
func _capture() -> Dictionary:
	var out := {}
	for k: Variant in doc:
		if str(k) in NO_HISTORY:
			continue
		out[str(k)] = _copy(doc[k])
	var sh := _sheet()
	for k: Variant in sh:
		if str(k) in NO_HISTORY_SHEET:
			continue
		out["sheet." + str(k)] = _copy(sh[k])
	return out


## Puts the captured values back and erases keys that did not exist (failed batch). Unchanged values keep their identity
## (widgets may hold nested dicts such as the purses).
func _restore(before: Dictionary) -> void:
	var now := _capture()
	var moved := false
	for p: Variant in now:
		if not before.has(p):
			_erase_path(str(p))
			moved = true
	for p: Variant in before:
		if not now.has(p) or not SheetDoc.same(now[p], before[p]):
			_put_path(str(p), _copy(before[p]))
			moved = true
	if moved:
		SheetDoc.normalize(doc)
		_load_refs()
		_derive(false)


## [before, after] restricted to the paths that differ.
static func _diff(before: Dictionary, after: Dictionary) -> Array:
	var b := {}
	var a := {}
	for p: Variant in before:
		if not after.has(p) or not SheetDoc.same(before[p], after[p]):
			b[p] = before[p]
			if after.has(p):
				a[p] = after[p]
	for p: Variant in after:
		if not before.has(p):
			a[p] = after[p]
	return [b, a]


func _touch() -> void:
	if _closed:
		return
	_dirty = true
	_gen += 1
	_pending[id] = self
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		flush()
		return
	tree.create_timer(DEBOUNCE).timeout.connect(_on_debounce.bind(_gen))


func _on_debounce(gen: int) -> void:
	if gen == _gen:
		flush()


func _detach() -> void:
	if _closed:
		return
	var _keep: SheetSession = self
	_closed = true
	_dirty = false
	_gen += 1
	var w: Variant = _live.get(id)
	if w is WeakRef and (w as WeakRef).get_ref() == self:
		_live.erase(id)
	if _pending.get(id) == self:
		_pending.erase(id)
	closed.emit()

# ================================================================ internals: set_value

## What set_value(key) writes: {ok, error, kind: "state" | "path" | "override" | "saves" | "abilities", key}.
func _edit_target(key: String, clearing: bool) -> Dictionary:
	var locked := I18n.t(str(CharValidate.MSG["helper_locked"]))
	if key in SheetDoc.STATE_KEYS:
		return {"ok": true, "kind": "state", "key": key}
	if key.begins_with("sheet."):
		var first := key.substr(6).get_slice(".", 0)
		if first in ALWAYS_PATHS:
			return {"ok": true, "kind": "path", "key": key}
		if first in FREE_PATHS:
			return {"ok": not strict(), "kind": "path", "key": key, "error": locked}
		return {"ok": false, "error": I18n.t("This value cannot be changed here.")}
	if key == "abilities":
		return {"ok": not strict(), "kind": "abilities", "key": key, "error": locked}
	if key == "save_proficiencies":
		return {"ok": not strict(), "kind": "saves", "key": key, "error": locked}
	var okey := str(SheetProject.OVERRIDE_OF.get(key, key))
	if SheetDoc.is_overridable(okey):
		return {"ok": clearing or not strict(), "kind": "override", "key": okey, "flat": key, "error": locked}
	return {"ok": false, "error": I18n.t("This value cannot be changed here.")}


func _write(t: Dictionary, key: String, v: Variant) -> Dictionary:
	match str(t["kind"]):
		"state":
			if v == null:
				doc.erase(key)
			elif not is_same(v, doc.get(key)):
				doc[key] = v.duplicate(true) if (v is Dictionary or v is Array) else v
			if key == "hp" and v != null:
				var mx := Store.i(doc.get("hp_max", 0))
				doc["hp"] = clampi(Store.i(v), 0, mx) if mx > 0 else maxi(0, Store.i(v))
				if Store.i(doc["hp"]) > 0:
					doc.erase(SheetActions.DEATH_KEY)
			return {"ok": true, "changed": [key]}
		"path":
			_put_path(key, v.duplicate(true) if (v is Dictionary or v is Array) else v)
			return {"ok": true, "changed": [key.get_slice(".", 0) + "." + key.get_slice(".", 1)]}
		"abilities":
			if not (v is Dictionary):
				return _fail(I18n.t("This value cannot be changed here."))
			for a: String in SheetDoc.ABILITIES:
				if (v as Dictionary).has(a):
					SheetDoc.set_override(doc, "ability." + a, Store.i(v[a], 10), SheetDoc.computed(derived, "ability." + a), "manual", "pin")
			return {"ok": true, "changed": ["sheet.overrides"]}
		"saves":
			_set_saves(v if v is Array else [])
			return {"ok": true, "changed": ["sheet.profs_extra", "sheet.profs_removed"]}
		"override":
			var okey := str(t["key"])
			var val: Variant = v
			if str(t.get("flat", "")) == "darkvision" and v != null:
				val = int(round(Store.f(v) * SheetDoc.FT_PER_CELL))
			if val == null:
				SheetDoc.clear_override(doc, okey)
			else:
				SheetDoc.set_override(doc, okey, val, SheetDoc.computed(derived, okey), "manual", "pin")
			return {"ok": true, "changed": ["sheet.overrides"]}
	return _fail(I18n.t("This value cannot be changed here."))


## Free mode: the wanted save proficiencies become manual profs_extra / profs_removed entries.
func _set_saves(wanted: Array) -> void:
	var sh := _sheet()
	var want: Array = []
	for s: Variant in wanted:
		want.append(str(s))
	var extra: Array = (sh["profs_extra"] as Dictionary).get("saves", [])
	var removed: Array = (sh["profs_removed"] as Dictionary).get("saves", []) if sh.get("profs_removed") is Dictionary else []
	var keep_extra: Array = []
	for e: Variant in extra:
		var k := str((e as Dictionary).get("key", "")) if e is Dictionary else str(e)
		if k in want:
			keep_extra.append(e)
	var rule: Array = []
	for a: String in SheetDoc.ABILITIES:
		var removed_now := removed.any(func(x: Variant) -> bool: return (str((x as Dictionary).get("key", "")) if x is Dictionary else str(x)) == a)
		var has_extra := extra.any(func(x: Variant) -> bool: return (str((x as Dictionary).get("key", "")) if x is Dictionary else str(x)) == a)
		var computed := Store.f(SheetDoc.dig(derived, ["saves", a, "prof"]), 0.0) >= 1.0 and not has_extra
		if removed_now and not has_extra:
			computed = true      # the rules grant it; profs_removed took it away
		if computed:
			rule.append(a)
	var new_removed: Array = []
	for a: String in SheetDoc.ABILITIES:
		var in_rule: bool = a in rule
		var in_want: bool = a in want
		var already := keep_extra.any(func(x: Variant) -> bool: return (str((x as Dictionary).get("key", "")) if x is Dictionary else str(x)) == a)
		if in_want and not in_rule and not already:
			keep_extra.append({"key": a, "origin": "manual"})
		elif in_rule and not in_want:
			new_removed.append({"key": a, "origin": "manual"})
	sh["profs_extra"]["saves"] = keep_extra
	if not (sh.get("profs_removed") is Dictionary):
		sh["profs_removed"] = {}
	sh["profs_removed"]["saves"] = new_removed


func _put_path(path: String, v: Variant) -> void:
	var keys := path.split(".")
	var cur: Dictionary = doc
	for i in keys.size() - 1:
		if not (cur.get(keys[i]) is Dictionary):
			cur[keys[i]] = {}
		cur = cur[keys[i]]
	if v == null and path.begins_with("sheet.custom."):
		cur.erase(keys[keys.size() - 1])
	else:
		cur[keys[keys.size() - 1]] = v


func _erase_path(path: String) -> void:
	var keys := path.split(".")
	var cur: Variant = doc
	for i in keys.size() - 1:
		if not (cur is Dictionary) or not (cur as Dictionary).has(keys[i]):
			return
		cur = cur[keys[i]]
	if cur is Dictionary:
		(cur as Dictionary).erase(keys[keys.size() - 1])


func _sheet() -> Dictionary:
	if not (doc.get("sheet") is Dictionary):
		doc["sheet"] = {}
	return doc["sheet"]


func _label(action: String) -> String:
	match action:
		"damage":
			return I18n.t("Damage")
		"heal":
			return I18n.t("Healing")
		"death_save":
			return I18n.t("Death save")
		"short_rest":
			return I18n.t("Short rest")
		"long_rest":
			return I18n.t("Long rest")
		"add_level":
			return I18n.t("Level up")
	return I18n.t("Change##undo")


## The kept d20 of a death save roll (also with advantage).
static func _natural(res: Dictionary) -> int:
	var raw := Store.i(res.get("crit_raw", -1), -1)
	return raw if raw >= 1 else clampi(Store.i(res.get("total", 0)), 1, 20)


static func _copy(v: Variant) -> Variant:
	return v.duplicate(true) if (v is Dictionary or v is Array) else v


static func _fail(msg: String) -> Dictionary:
	return {"ok": false, "error": msg, "errors": [], "changed": [], "result": {}}

# ================================================================ app hooks (connected once)

static func _ensure_hooks() -> void:
	if _hooked:
		return
	_hooked = true
	Campaigns.changed.connect(_on_campaigns_changed)
	Play.tokens_changed.connect(_on_play_changed)
	Play.initiative_changed.connect(_on_play_changed)
	Play.state_changed.connect(_on_play_changed)
	App.workspace_leaving.connect(_on_workspace_leaving)
	App.workspace_changed.connect(_on_workspace_changed)
	App.language_changed.connect(_on_language_changed)
	RuleSets.bus().changed.connect(_on_rules_changed)
	SheetTemplates.bus().changed.connect(_on_templates_changed)


static func _on_campaigns_changed(kind: String, changed_id: String) -> void:
	if kind == "character":
		SheetService.forget(changed_id)
	for s: SheetSession in all_live():
		if kind == "campaign" or changed_id.is_empty() or changed_id == s.id:
			s.sync(kind, changed_id)


## Play changed hp / hp_temp / conditions in the shared dicts (saved later): refresh the sessions whose state moved.
static func _on_play_changed() -> void:
	for s: SheetSession in all_live():
		if live_hash(s.doc) != s._live_hash:
			s.refresh()


static func _on_workspace_leaving() -> void:
	for s: SheetSession in all_live():
		s.flush()
	for s: Variant in _pending.values():
		if s is SheetSession:
			(s as SheetSession).flush()


static func _on_workspace_changed() -> void:
	for s: SheetSession in all_live():
		s._detach()
	_live.clear()
	_pending.clear()
	RuleSets.refresh()
	SheetTemplates.refresh()
	RulesRefs.reindex()
	SheetService.clear_cache()


static func _on_language_changed() -> void:
	SheetService.clear_cache()
	for s: SheetSession in all_live():
		if s._derive(false).size() > 0:
			s._touch()
		s.changed.emit([])


static func _on_rules_changed() -> void:
	SheetService.clear_cache()
	for s: SheetSession in all_live():
		s._load_refs()
		if s._derive(false).size() > 0:
			s._touch()
		s.changed.emit([])


static func _on_templates_changed() -> void:
	for s: SheetSession in all_live():
		s._load_refs()
		s.changed.emit([])
