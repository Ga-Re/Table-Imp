class_name StepChoices
extends WizardStep
## Choice points as a page (design 2.6, 5.7 steps 6 and 7): class options (skills, expertise, fighting style, weapon
## mastery, divine order …) or languages. Also the shared code every other page uses for "its" choice points (species
## choices, background tool and origin-feat choices, choices of a new level).
##
## Values: "choice:<choice id>" → Array of chosen keys. A choice point belongs to a page when it matches the page's filter
## and is open before the page, new after the page, or chosen on the page. Chosen values are applied with
## CharBuild.set_choice (validated while the helper is on). With the helper on an unfilled choice blocks Next.
##
## Option lists (choose kind "feature": invocations, metamagic, fighting styles …) offer the options the derive allows
## (prerequisites met, not taken elsewhere); options whose prerequisite is missing are shown greyed with the reason while
## the helper is on. A choice that only targets a known cantrip ("known": Agonizing Blast) and has nothing to choose from
## yet does not block Next: the spells page offers it once the cantrip is learned.

## Kinds of choice points that have their own controls (never in a choice list).
const OWN_KINDS: Array[String] = ["lineage", "size", "background_asi", "subclass", "asi_or_feat", "boon"]

var _title := ""
var _given := {}                         # choice id -> the languages that were chosen from the species
## func(cp: Dictionary) -> bool on a choice point {id, kind, …}.
var filter: Callable
var hint := ""


func _init(p_id: String = "options", p_title: String = "", p_filter: Callable = Callable(), p_hint: String = "") -> void:
	id = p_id
	_title = p_title
	filter = p_filter
	hint = p_hint


func title() -> String:
	return _title


func applies(before: Dictionary) -> bool:
	return not relevant(wiz, before, before, values, filter).is_empty()


## The languages of the species are chosen already; the player can change them.
func defaults(before: Dictionary) -> void:
	if wiz == null or wiz.rules() == null:
		return
	for cp: Dictionary in relevant(wiz, before, before, {}, filter):
		if str(cp.get("kind", "")) != "language":
			continue
		var k := "choice:" + str(cp["id"])
		if not values.get(k, []) is Array or not (values.get(k, []) as Array).is_empty() and values[k] != _given.get(k):
			continue
		var fit := of_species(wiz.campaign(), before, wiz.derive(before), options_of(wiz, cp, [])["values"], int(cp.get("n", 1)))
		_given[k] = fit
		if fit.is_empty():
			values.erase(k)
		else:
			values[k] = fit.duplicate()


## The languages a character of this species would choose: at most n of `from`, none it has already.
static func of_species(cid: String, doc: Dictionary, derived: Dictionary, from: Array, n: int) -> Array:
	var sp: Variant = CharCalc.sheet_of(doc).get("species", {})
	var wid := WorldPrefs.world_for(cid)
	if not sp is Dictionary or not bool(WorldPrefs.sec(wid, "languages")["follow"]):
		return []
	var profs: Variant = derived.get("profs", {})
	var has: Variant = (profs as Dictionary).get("languages", []) if profs is Dictionary else []
	var out: Array = (WorldTongues.of(wid, WorldTongues.species(str((sp as Dictionary).get("ref", ""))))["list"] as Array).filter(func(k: Variant) -> bool:
		return from.has(k) and not (has is Array and (has as Array).has(k)))
	return out.slice(0, n)


func apply(before: Dictionary) -> Dictionary:
	var r := apply_choices(wiz, before, values, filter)
	return {"ok": true, "doc": r["doc"], "errors": r["errors"]}


func validate(_before: Dictionary, after: Dictionary) -> Array[String]:
	return missing(wiz, after, filter)


func build(box: VBoxContainer, before: Dictionary, after: Dictionary) -> void:
	if not hint.is_empty():
		box.add_child(UI.muted(hint, true))
	if relevant(wiz, before, after, values, filter).is_empty():
		box.add_child(UI.muted(I18n.t("Nothing to choose here."), true))
	add_forms(box, self, before, after, filter)

# ================================================================ shared code

## The value keys of the chosen choice points: {choice id: [keys]}.
static func chosen(vals: Dictionary) -> Dictionary:
	var out := {}
	for k: Variant in vals:
		if str(k).begins_with("choice:") and vals[k] is Array:
			out[str(k).substr(7)] = vals[k]
	return out


## Choice points of a page: matching the filter and open before or after the page, new after it, or chosen on it.
## -> [{id, kind, n, from, label, level}] in a stable order.
static func relevant(w: WizardSteps, before: Dictionary, after: Dictionary, vals: Dictionary, f: Callable) -> Array:
	if w == null or w.rules() == null:
		return []
	var db := w.derive(before)
	var da := db if is_same(before, after) else w.derive(after)
	var labels := {}
	var open_before := {}
	for o: Variant in db.get("choices_open", []):
		labels[str(o["id"])] = str(o.get("label", ""))
		open_before[str(o["id"])] = true
	var open_after := {}
	for o: Variant in da.get("choices_open", []):
		labels[str(o["id"])] = str(o.get("label", ""))
		open_after[str(o["id"])] = true
	var known_before := {}
	for c: Variant in db.get("choices", []):
		known_before[str(c["id"])] = true
	var mine := chosen(vals)
	var out: Array = []
	var seen := {}
	for c: Variant in da.get("choices", []):
		var cp: Dictionary = c
		var cid := str(cp["id"])
		if seen.has(cid) or str(cp.get("kind", "")) in OWN_KINDS:
			continue
		if f.is_valid() and not bool(f.call(cp)):
			continue
		if not (open_before.has(cid) or open_after.has(cid) or not known_before.has(cid) or mine.has(cid)):
			continue
		if int(cp.get("n", 0)) <= 0:
			continue
		seen[cid] = true
		var row := cp.duplicate()
		row["label"] = labels.get(cid, str(cp.get("label", "")))    # a filled choice is not open any more: its own label
		out.append(row)
	return out


## Applies the chosen values of a page that belong to choice points of the draft. -> {doc, errors}
static func apply_choices(w: WizardSteps, before: Dictionary, vals: Dictionary, f: Callable) -> Dictionary:
	var doc := before
	var errs: Array[String] = []
	var mine := chosen(vals)
	if mine.is_empty() or w.rules() == null:
		return {"doc": doc, "errors": errs}
	# a chosen option can open choices of its own (Pact of the Tome's spells): apply in rounds until nothing new opens
	var pending := mine.duplicate()
	var progress := true
	while progress and not pending.is_empty():
		progress = false
		var ids := {}
		for c: Variant in w.derive(doc).get("choices", []):
			ids[str(c["id"])] = c
		for cid: Variant in pending.keys():
			if not ids.has(str(cid)):
				continue
			pending.erase(cid)
			progress = true
			if f.is_valid() and not bool(f.call(ids[str(cid)])):
				continue
			var r := w.build_action(doc, "set_choice", {"id": str(cid), "values": mine[cid]})
			doc = r["doc"]
			errs.append_array(r["errors"])
	return {"doc": doc, "errors": errs}


## Unfilled choice points of the page (helper on only). -> texts
static func missing(w: WizardSteps, after: Dictionary, f: Callable) -> Array[String]:
	var out: Array[String] = []
	if w == null or w.rules() == null or not w.strict(after):
		return out
	for o: Variant in w.derive(after).get("choices_open", []):
		var cp: Dictionary = o
		if str(cp.get("kind", "")) in OWN_KINDS or bool(cp.get("legacy", false)):
			continue
		if f.is_valid() and not bool(f.call(cp)):
			continue
		if cp.has("known") and (cp.get("from", []) as Array).is_empty():
			continue                         # a cantrip target that cannot be chosen yet (no such cantrip known)
		out.append(I18n.t("Choose %d: %s") % [int(cp.get("n", 1)) - int(cp.get("have", 0)), choice_label(cp)])
	return out


## Title of a choice point: its label (owner name) + a readable name of its id.
static func choice_label(cp: Dictionary) -> String:
	var lbl := str(cp.get("label", ""))
	var what := kind_label(str(cp.get("kind", "")))
	var base := lbl if not lbl.is_empty() else RuleSet.pretty(str(cp.get("id", "")))
	return "%s – %s" % [base, what] if not what.is_empty() else base


## Translated word for the kind of a choice point.
static func kind_label(kind: String) -> String:
	match kind:
		"skill":
			return I18n.t("Skills")
		"expertise":
			return I18n.t("Expertise")
		"tool":
			return I18n.t("Tools")
		"language":
			return I18n.t("Languages")
		"feat":
			return I18n.t("Feats")
		"mastery":
			return I18n.t("Weapon mastery")
		"ability":
			return I18n.t("Ability")
		"damage":
			return I18n.t("Damage type")
		"spell":
			return I18n.t("Spells")
		"feature":
			return I18n.t("Option")
	return ""


## Display name of one value of a choice point.
static func value_name(w: WizardSteps, kind: String, v: String) -> String:
	var rs := w.rules()
	match kind:
		"skill", "expertise":
			return w.name_of("skill", v)
		"tool":
			return w.name_of("tool", v)
		"language":
			return w.name_of("language", v)
		"feat":
			return w.name_of("feat", v)
		"mastery":
			return w.name_of("weapon", v)
		"ability":
			return CharValidate.ability_label(v)
		"damage":
			return w.name_of("damage", v)
		"spell":
			return w.name_of("spell", v)
		"feature":
			if rs != null and not rs.feature(v).is_empty():
				return w.name_of("feature", v)
			if rs != null and not rs.klass(v).is_empty():
				return w.name_of("class", v)
			if rs != null and not rs.feat(v).is_empty():
				return w.name_of("feat", v)
	return RuleSet.pretty(v)


## What a choice point's check boxes show: the allowed values (cp.from), options whose prerequisite is missing (greyed
## while the helper is on) and values already chosen that are no longer allowed (so they can be unticked). Option lists
## are sorted by name. -> {values: Array, blocked: {value: reason text}}
static func options_of(w: WizardSteps, cp: Dictionary, cur: Array) -> Dictionary:
	var values: Array = (cp.get("from", []) as Array).duplicate() if cp.get("from") is Array else []
	var blocked := {}
	for b: Variant in cp.get("blocked", []):
		if not (b is Dictionary):
			continue
		var v := str((b as Dictionary).get("value", ""))
		if str((b as Dictionary).get("reason", "")) == "prereq" or v in cur:
			blocked[v] = str((b as Dictionary).get("text", ""))
			if not v in values:
				values.append(v)
	for v2: Variant in cur:
		if not v2 in values:
			values.append(v2)
	var kind := str(cp.get("kind", ""))
	if kind == "language":
		values = WorldPrefs.language_choices(w.campaign(), values, cur)
	if kind == "spell":                          # what does not exist in the world of the campaign
		var gone := WorldPrefs.banned(WorldPrefs.world_for(w.campaign()), "spell")
		if not gone.is_empty():
			values = values.filter(func(v3: Variant) -> bool: return v3 in cur or not gone.has(str(v3)))
	if kind == "feature":
		values.sort_custom(func(a: Variant, b: Variant) -> bool:
			return value_name(w, kind, str(a)).naturalnocasecmp_to(value_name(w, kind, str(b))) < 0)
	return {"values": values, "blocked": blocked}


## The short rules text of an option (its first note in the UI language; "" for other values).
static func option_text(w: WizardSteps, kind: String, v: String) -> String:
	var rs := w.rules()
	if rs == null or kind != "feature":
		return ""
	for e: Variant in rs.feature(v).get("effects", []):
		if e is Dictionary and str((e as Dictionary).get("op", "")) == "note":
			return RuleSet.localized(e.get("text", ""), "")
	return ""


## A tooltip text broken into lines of at most `width` characters (tooltips do not wrap by themselves; a long rules text
## would make a very wide box).
static func wrap_tip(t: String, width: int = 72) -> String:
	var out := PackedStringArray()
	for para: String in t.split("\n"):
		var line := ""
		for word: String in para.split(" ", false):
			if not line.is_empty() and line.length() + 1 + word.length() > width:
				out.append(line)
				line = word
			else:
				line = word if line.is_empty() else line + " " + word
		out.append(line)
	return "\n".join(out)


## The check box lists of a page's choice points.
static func add_forms(box: VBoxContainer, s: WizardStep, before: Dictionary, after: Dictionary, f: Callable) -> void:
	var w := s.wiz
	var strict_on := w.strict(after)
	var mine := chosen(s.values)
	for cp: Dictionary in relevant(w, before, after, s.values, f):
		var cid := str(cp["id"])
		var n := int(cp.get("n", 1))
		var cur: Array = (mine.get(cid, []) as Array).duplicate()
		if cur.is_empty():
			cur = RuleEffects.chosen(CharCalc.sheet_of(after), cid)
		var flow := UI.flow([], 6)
		flow.name = "Choice_" + cid.replace(":", "_")
		var kind := str(cp.get("kind", ""))
		var shown := options_of(w, cp, cur)
		var blocked: Dictionary = shown["blocked"]
		for v: Variant in shown["values"]:
			var key := str(v)
			var on := key in cur
			var cb := UI.check(value_name(w, kind, key), on, func(pressed: bool) -> void:
				var now: Array = (chosen(s.values).get(cid, RuleEffects.chosen(CharCalc.sheet_of(w.doc_after(w.index_of(s.id))), cid)) as Array).duplicate()
				if pressed and not key in now:
					now.append(key)
				elif not pressed:
					now.erase(key)
				w.set_step_value(s.id, "choice:" + cid, now))
			cb.name = "Opt_" + key
			cb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			cb.disabled = strict_on and not on and (cur.size() >= n or blocked.has(key))
			var tip := option_text(w, kind, key)
			if blocked.has(key):
				tip = (I18n.t("Prerequisite missing: %s") % str(blocked[key])) + ("\n\n" + tip if not tip.is_empty() else "")
			cb.tooltip_text = wrap_tip(tip)
			flow.add_child(cb)
		var head := I18n.t("%s (choose %d)") % [choice_label(cp), n]
		if (shown["values"] as Array).is_empty() and cp.has("known"):
			flow.add_child(UI.muted(I18n.t("Learn a matching cantrip first; you choose it on the spells page."), true))
		box.add_child(WizardSteps.group(head, flow))
