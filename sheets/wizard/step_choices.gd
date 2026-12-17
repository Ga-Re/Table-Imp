class_name StepChoices
extends WizardStep
## Choice points as a page (design 2.6, 5.7 steps 6 and 7): class options (skills, expertise, fighting style, weapon
## mastery, divine order …) or languages. Also the shared code every other page uses for "its" choice points (species
## choices, background tool and origin-feat choices, choices of a new level).
##
## Values: "choice:<choice id>" → Array of chosen keys. A choice point belongs to a page when it matches the page's filter
## and is open before the page, new after the page, or chosen on the page. Chosen values are applied with
## CharBuild.set_choice (validated while the helper is on). With the helper on an unfilled choice blocks Next.

## Kinds of choice points that have their own controls (never in a choice list).
const OWN_KINDS: Array[String] = ["lineage", "size", "background_asi", "subclass", "asi_or_feat", "boon"]

var _title := ""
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
		row["label"] = labels.get(cid, "")
		out.append(row)
	return out


## Applies the chosen values of a page that belong to choice points of the draft. -> {doc, errors}
static func apply_choices(w: WizardSteps, before: Dictionary, vals: Dictionary, f: Callable) -> Dictionary:
	var doc := before
	var errs: Array[String] = []
	var mine := chosen(vals)
	if mine.is_empty() or w.rules() == null:
		return {"doc": doc, "errors": errs}
	var ids := {}
	for c: Variant in w.derive(doc).get("choices", []):
		ids[str(c["id"])] = c
	for cid: String in mine:
		if not ids.has(cid):
			continue
		if f.is_valid() and not bool(f.call(ids[cid])):
			continue
		var r := w.build_action(doc, "set_choice", {"id": cid, "values": mine[cid]})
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
		for v: Variant in cp.get("from", []):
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
			cb.disabled = strict_on and not on and cur.size() >= n
			flow.add_child(cb)
		var head := I18n.t("%s (choose %d)") % [choice_label(cp), n]
		box.add_child(WizardSteps.group(head, flow))
