class_name StepLevel
extends WizardStep
## One level gained (design 5.7 level-up steps 1–5, 2.8 (4)–(8)). Used two ways:
## - part "all": one page per extra start level of the creation assistant (levels 2..N in batch mode: class, hit points,
##   subclass, ASI or feat and the new choices of that level);
## - parts "class" | "hp" | "features" | "asi" | "spells": the pages of the level-up assistant. They share ONE values
##   dictionary (WizardLevel); the "class" page (the lead) applies the whole level with CharBuild.add_level, the other
##   pages show and edit parts of it. Refusals of add_level are shown on the page they belong to (by issue code).
##
## Values: class, hp_how (avg | roll | max), hp_roll, subclass, mode (asi | feat), asi ({ability: n}), feat, "choice:<id>",
## spells_add ([add_spell args]), spells_remove ([{ref, class}]), "replace:<group>" ({id, old, new}: one option of an option
## list with replace "level_up" – Eldritch Invocations, 2024 Metamagic – swapped with this level of its class).

const PARTS: Array[String] = ["all", "class", "hp", "features", "asi", "spells"]
## Issue code -> page of the level-up assistant.
const CODE_PART := {"mc_prereq": "class", "unknown_ref": "class", "hp_roll_out_of_range": "hp", "hp_max_not_allowed": "hp",
	"subclass_level": "features", "subclass_wrong_class": "features", "choice_invalid": "features", "asi_not_at_level": "asi",
	"feat_prereq": "asi", "feat_repeat": "asi", "ability_over_max": "asi", "spell_not_on_list": "spells", "spell_level_too_high": "spells",
	"option_prereq": "features", "option_repeat": "features",
	"too_many_prepared": "spells", "too_many_cantrips": "spells", "too_many_known": "spells", "swap_not_allowed": "spells"}
const HP_LABELS := {"avg": "Average", "roll": "Roll", "max": "Maximum (house rule)"}

var part := "all"
## Creation: the character level this page adds (2..20); 0 = level-up (one level on top of the character).
var level_no := 0
## Id of the page that applies the level (itself for "all" and "class").
var lead := ""
## Lead page: refusal texts per part of the last apply.
var lead_errors: Dictionary = {}


func _init(p_id: String = "level", p_part: String = "all", p_level: int = 0, p_lead: String = "") -> void:
	id = p_id
	part = p_part
	level_no = p_level
	lead = p_lead if not p_lead.is_empty() else p_id


func title() -> String:
	match part:
		"all":
			return I18n.t("Level %d##char") % level_no
		"class":
			return I18n.t("Class")
		"hp":
			return I18n.t("Hit points")
		"features":
			return I18n.t("New features")
		"asi":
			return I18n.t("Ability score improvement or feat")
		"spells":
			return I18n.t("Spells")
	return id


func is_lead() -> bool:
	return lead == id

# ================================================================ context

## The draft before the level.
func pre() -> Dictionary:
	return wiz.doc_before(wiz.index_of(lead))


## The draft with the level.
func post() -> Dictionary:
	return wiz.doc_after(wiz.index_of(lead))


## Class that gains the level: the chosen one, else the class of the last level (creation: of level 1).
func cls() -> String:
	var c := str(values.get("class", ""))
	if not c.is_empty():
		return c
	var lv: Array = CharCalc.sheet_of(pre()).get("levels", []) if CharCalc.sheet_of(pre()).get("levels") is Array else []
	if lv.is_empty():
		return ""
	return str((lv[-1] as Dictionary).get("class", "")) if lv[-1] is Dictionary else ""


## Class level after this level.
func class_level() -> int:
	return int(CharCalc.class_levels(pre()).get(cls(), 0)) + 1


## Character level after this level.
func char_level() -> int:
	var lv: Variant = CharCalc.sheet_of(pre()).get("levels", [])
	return (lv as Array).size() + 1 if lv is Array else 1


func subclass_due() -> bool:
	var rs := wiz.rules()
	if rs == null or cls().is_empty():
		return false
	var subs: Dictionary = CharCalc.sheet_of(pre()).get("subclasses", {}) if CharCalc.sheet_of(pre()).get("subclasses") is Dictionary else {}
	return class_level() >= Store.i(rs.klass(cls()).get("subclass_level", 3), 3) and str(subs.get(cls(), "")).is_empty() \
		and not rs.subclasses_of(cls()).is_empty()


## "asi" | "boon" | "" – the new class level is an ASI / Epic Boon level.
func asi_due() -> String:
	var rs := wiz.rules()
	if rs == null or cls().is_empty():
		return ""
	var cl := class_level()
	if not cl in CharCalc.asi_levels(rs, cls()):
		return ""
	return "boon" if cl == Store.i(rs.klass(cls()).get("boon", 0)) else "asi"


## "asi" (ability score improvement) or "feat"; the Epic Boon level defaults to a feat.
func asi_mode() -> String:
	var m := str(values.get("mode", ""))
	return m if m in ["asi", "feat"] else ("feat" if asi_due() == "boon" else "asi")


## Hit point options: average, roll and – with the campaign house rule hp_max_level – maximum (Q3).
func hp_options() -> Array[String]:
	var out: Array[String] = ["avg", "roll"]
	if bool(wiz.house.get("hp_max", false)):
		out.append("max")
	return out


## Chosen hit point mode ("" = still to choose). Creation passes default to the average; the level-up assistant to the
## setting sheet_hp_mode (ask = no preselection; "max" only with the house rule).
func hp_how() -> String:
	var h := str(values.get("hp_how", ""))
	if not h.is_empty():
		return h
	if part == "all":
		return "avg"
	var pref := str(App.get_setting("sheet_hp_mode", "ask"))
	return pref if pref in hp_options() else ""


func hit_die() -> int:
	var rs := wiz.rules()
	return Store.i(rs.klass(cls()).get("hd", 8), 8) if rs != null and not cls().is_empty() else 8


## The CharBuild.add_level arguments of the plan (no_swap: without the option replacements).
func args(no_swap: bool = false) -> Dictionary:
	var a := {"class": cls(), "hp_how": hp_how() if not hp_how().is_empty() else "avg", "hp_roll": Store.i(values.get("hp_roll", 0)),
		"house": wiz.house}
	if subclass_due() and not str(values.get("subclass", "")).is_empty():
		a["subclass"] = str(values["subclass"])
	if not asi_due().is_empty():
		if asi_mode() == "feat":
			if not str(values.get("feat", "")).is_empty():
				a["feat"] = {"ref": str(values["feat"])}
		elif values.get("asi") is Dictionary and not (values["asi"] as Dictionary).is_empty():
			a["asi"] = values["asi"]
	var ch := StepChoices.chosen(values)
	for k: Variant in values:
		if str(k).begins_with("replace:") and values[k] is Dictionary and not no_swap:
			var r: Dictionary = values[k]
			var pid := str(r.get("id", ""))
			if pid.is_empty() or str(r.get("old", "")).is_empty() or str(r.get("new", "")).is_empty():
				continue
			var now: Array = (ch.get(pid, RuleEffects.chosen(CharCalc.sheet_of(pre()), pid)) as Array).duplicate()
			var at := now.find(str(r["old"]))
			if at >= 0:
				now[at] = str(r["new"])
				ch[pid] = now
	if not ch.is_empty():
		a["choices"] = ch
	var add: Array = values.get("spells_add", []) if values.get("spells_add") is Array else []
	var rem: Array = values.get("spells_remove", []) if values.get("spells_remove") is Array else []
	if not add.is_empty() or not rem.is_empty():
		a["spells"] = {"add": add.duplicate(true), "remove": rem.duplicate(true)}
	return a

# ================================================================ step

func applies(_before: Dictionary) -> bool:
	var rs := wiz.rules()
	if rs == null:
		return false
	match part:
		"all":
			return wiz.has_method("start_level") and int(wiz.call("start_level")) >= level_no and not cls().is_empty()
		"hp":
			return char_level() > 1
		"asi":
			return not asi_due().is_empty()
		"spells":
			for sc: Variant in wiz.derive(post()).get("spellcasting", []):
				if str((sc as Dictionary).get("class", "")) == cls():
					return true
			return false
	return true


func set_value(key: String, v: Variant) -> bool:
	if key == "class" and str(v) != str(values.get("class", "")):
		for k: Variant in values.keys():
			if str(k).begins_with("choice:") or str(k) in ["subclass", "asi", "feat", "mode", "spells_add", "spells_remove"]:
				values.erase(k)
	if key == "hp_how" and str(v) != "roll":
		values.erase("hp_roll")
	if str(key).begins_with("replace:") and not (v is Dictionary and not str((v as Dictionary).get("old", "")).is_empty()):
		values.erase(key)
		return true
	values[key] = v
	return not (key == "hp_roll" and part == "hp")


func apply(before: Dictionary) -> Dictionary:
	if not is_lead():
		return {"ok": true, "doc": before, "errors": []}
	lead_errors = {}
	var rs := wiz.rules()
	if rs == null or cls().is_empty():
		return {"ok": true, "doc": before, "errors": []}
	var a := args()
	var r := CharBuild.run(before, rs, "add_level", a)
	var doc: Dictionary = r["doc"]
	if not bool(r.get("ok", false)):
		var raw := CharBuild.apply_raw(before, rs, "add_level", a)
		doc = raw["doc"] if bool(raw.get("ok", false)) else before
		var any := false
		for i: Variant in r.get("errors", []):
			if not (i is Dictionary) or str((i as Dictionary).get("sev", "")) != "error":
				continue
			var p := "all" if part == "all" else str(CODE_PART.get(str(i["code"]), "class"))
			if str(i["code"]) == "choice_invalid" and str((i as Dictionary).get("key", "")).begins_with("levels"):
				p = "all" if part == "all" else ("hp" if str(i["key"]) == "levels.hp" else "class")
			if not lead_errors.has(p):
				lead_errors[p] = []
			(lead_errors[p] as Array).append(CharValidate.text(i))
			any = true
		if not any:
			lead_errors[part] = WizardStep.errors_of(r)
	var own: Array[String] = []
	for e: Variant in lead_errors.get(part, []):
		own.append(str(e))
	return {"ok": true, "doc": doc, "errors": own}


## The new-level filter of choice points: gained at this character level, or opened by it (more weapon masteries).
func _filter(open_before: Dictionary, feat_only: int) -> Callable:
	var L := char_level()
	return func(cp: Dictionary) -> bool:
		var cid := str(cp.get("id", ""))
		var is_feat := cid.begins_with("feat:")
		if feat_only == 1 and not is_feat:
			return false
		if feat_only == -1 and is_feat:
			return false
		return int(cp.get("level", 0)) == L or not open_before.has(cid)


func _open_ids(doc: Dictionary) -> Dictionary:
	var out := {}
	for o: Variant in wiz.derive(doc).get("choices_open", []):
		out[str(o["id"])] = true
	return out


## Choice filter of a page: features = everything but feat choices; asi = the feat's choices; all = both.
func choice_filter() -> Callable:
	var ob := _open_ids(pre())
	match part:
		"features":
			return _filter(ob, -1 if not asi_due().is_empty() else 0)
		"asi":
			return _filter(ob, 1)
	return _filter(ob, 0)


func validate(_before: Dictionary, _after: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var after := post()
	var strict_on := wiz.strict(after)
	var lead_step := wiz.step(lead) as StepLevel
	if not is_lead() and lead_step != null:
		for e: Variant in lead_step.lead_errors.get(part, []):
			out.append(str(e))
	if part in ["all", "class"] and cls().is_empty():
		out.append(I18n.t("Choose a class."))
		return out
	if part in ["all", "hp"] and char_level() > 1:
		var how := hp_how()
		if how.is_empty():
			out.append(I18n.t("Choose how the hit points grow."))
		elif how == "roll" and Store.i(values.get("hp_roll", 0)) <= 0:
			out.append(I18n.t("Roll the hit die or type the result."))
	if not strict_on:
		return out
	if part in ["all", "features"] and subclass_due() and str(values.get("subclass", "")).is_empty():
		out.append(I18n.t("Choose a subclass."))
	if part in ["all", "asi"] and not asi_due().is_empty():
		var mode := asi_mode()
		if mode == "feat" and str(values.get("feat", "")).is_empty():
			out.append(I18n.t("Choose a feat."))
		elif mode == "asi":
			var asi: Dictionary = values.get("asi", {}) if values.get("asi") is Dictionary else {}
			var vals: Array = asi.values().map(func(x: Variant) -> int: return Store.i(x))
			vals.sort()
			if not (vals == [2] or vals == [1, 1]):
				out.append(I18n.t("Increase one ability by 2 or two abilities by 1."))
	if part in ["all", "features", "asi"]:
		out.append_array(StepChoices.missing(wiz, after, choice_filter()))
	if part == "features":
		for g: Dictionary in replace_groups():
			var r: Variant = values.get("replace:" + str(g["group"]))
			if r is Dictionary and not str((r as Dictionary).get("old", "")).is_empty() and str((r as Dictionary).get("new", "")).is_empty():
				out.append(I18n.t("Choose what replaces %s.") % wiz.name_of("feature", str(r["old"])))
	return out

# ================================================================ pages

func build(box: VBoxContainer, _before: Dictionary, _after: Dictionary) -> void:
	var rs := wiz.rules()
	if rs == null:
		return
	match part:
		"all":
			_class_form(box)
			if char_level() > 1:
				_hp_form(box)
			_subclass_form(box, rs)
			if not asi_due().is_empty():
				_asi_form(box, rs)
			_features_list(box, rs)
			StepChoices.add_forms(box, self, pre(), post(), choice_filter())
		"class":
			_class_form(box)
		"hp":
			_hp_form(box)
		"features":
			_features_list(box, rs)
			_subclass_form(box, rs)
			StepChoices.add_forms(box, self, pre(), post(), choice_filter())
			_replace_form(box)
		"asi":
			_asi_form(box, rs)
			StepChoices.add_forms(box, self, pre(), post(), choice_filter())
		"spells":
			_spells_form(box, rs)


## Class: continue a class or take a new one (multiclass prerequisites shown; blocked classes greyed while strict).
func _class_form(box: VBoxContainer) -> void:
	var strict_on := wiz.strict(pre())
	var have := CharCalc.class_levels(pre())
	var flow := UI.flow([], 6)
	flow.name = "ClassChoice"
	for c: String in class_options():
		var info := class_info(c)
		var label := wiz.name_of("class", c)
		if have.has(c):
			label = "%s %d" % [label, int(have[c]) + 1]
		var chip := UI.chip(label, c == cls(), func(_on: bool) -> void: wiz.set_step_value(id, "class", c))
		chip.name = "Class_" + c
		chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		if not bool(info["ok"]):
			chip.tooltip_text = str(info["text"])
			chip.disabled = strict_on and c != cls()
		flow.add_child(chip)
	box.add_child(WizardSteps.group(I18n.t("Class"), flow, I18n.t("Continue a class or start a new one (multiclassing).") if part != "all" or level_no > 1 else ""))
	var c2 := cls()
	if not c2.is_empty() and not bool(class_info(c2)["ok"]):
		box.add_child(WizardSteps.text(str(class_info(c2)["text"]), "Muted"))


## Classes offered: the character's classes first, then every other class of the rule set.
func class_options() -> Array[String]:
	var rs := wiz.rules()
	var out: Array[String] = []
	for c: Variant in CharCalc.class_levels(pre()):
		if not rs.klass(str(c)).is_empty():
			out.append(str(c))
	for c2: String in WorldPrefs.allowed(wiz.campaign(), "class", rs.classes()):
		if not c2 in out:
			out.append(c2)
	return out


## {ok, text}: may the character take a level in c (Multiclass.can_add)?
func class_info(c: String) -> Dictionary:
	var rs := wiz.rules()
	var mc := Multiclass.can_add(pre(), rs, c)
	if bool(mc["ok"]):
		return {"ok": true, "text": ""}
	return {"ok": false, "text": CharValidate.text(CharValidate.issue("error", "mc_prereq", "levels", [wiz.name_of("class", c), CharValidate.mc_text(mc)]))}


func _hp_form(box: VBoxContainer) -> void:
	var die := hit_die()
	var flow := UI.flow([], 6)
	flow.name = "HpMode"
	for h: String in hp_options():
		var chip := UI.chip(I18n.t(str(HP_LABELS[h])), h == hp_how(), func(_on: bool) -> void: wiz.set_step_value(id, "hp_how", h))
		chip.name = "Hp_" + h
		flow.add_child(chip)
	var col := UI.vbox([flow], 6)
	match hp_how():
		"avg":
			col.add_child(UI.muted(I18n.t("Average of the d%d: %d") % [die, CharCalc.hp_avg(die)], true))
		"max":
			col.add_child(UI.muted(I18n.t("Maximum of the d%d: %d (campaign house rule)") % [die, die], true))
		"roll":
			var spin := UI.spin(1, die, 1, maxi(1, Store.i(values.get("hp_roll", 0))), func(v: float) -> void:
				wiz.set_step_value(id, "hp_roll", int(v)))
			spin.name = "HpRoll"
			spin.tooltip_text = I18n.t("Type the result of a physical die.")
			var rb := UI.button(I18n.t("Roll d%d") % die, "dice-5", func() -> void: roll_hp())
			rb.name = "RollHp"
			col.add_child(UI.hbox([rb, UI.label(I18n.t("or typed:")), spin], 8))
	var pre_d := wiz.derive(pre())
	var post_d := wiz.derive(post())
	var old_max := int(_dict(pre_d.get("hp_max")).get("value", 0))
	var new_max := int(_dict(post_d.get("hp_max")).get("value", 0))
	col.add_child(UI.label(I18n.t("Hit point maximum: %d → %d") % [old_max, new_max]))
	box.add_child(WizardSteps.group(I18n.t("Hit points"), col, I18n.t("Plus your Constitution modifier and bonuses such as Dwarven Toughness or Tough.")))


## Rolls the hit die through the dice tray (recorded in the roll history) and takes the result. -> the roll
func roll_hp() -> int:
	var die := hit_die()
	var who := str(pre().get("name", ""))
	var res := DiceTray.roll("1d%d" % die, {"kind": "hit_points", "who": who, "label": I18n.t("Hit points (level %d)") % char_level()})
	var v := clampi(Store.i(res.get("total", 1), 1), 1, die)
	values["hp_how"] = "roll"
	wiz.set_step_value(id, "hp_roll", v)
	wiz.refresh_ui()
	return v


func _subclass_form(box: VBoxContainer, rs: RuleSet) -> void:
	if not subclass_due():
		return
	var items: Array = [[I18n.t("(choose)"), ""]]
	for sc: String in rs.subclasses_of(cls()):
		items.append([wiz.name_of("subclass", sc), sc])
	var o := UI.option(items, str(values.get("subclass", "")), func(v: Variant) -> void: wiz.set_step_value(id, "subclass", str(v)))
	o.name = "Subclass"
	box.add_child(WizardSteps.group(I18n.t("Subclass"), o))


## Feats offered at this level: {slug: {ok, text}} (ASI levels: general feats + fighting styles; boon level: epic boons too;
## 2014: every feat). The ASI option itself is not a feat here.
func feat_options() -> Dictionary:
	var rs := wiz.rules()
	var out := {}
	var cats: Array = ["general", "fighting_style"] if rs.edition == "2024" else [""]
	if asi_due() == "boon":
		cats.append("epic_boon")
	var dpre := wiz.derive(pre())
	for cat: Variant in cats:
		for f: String in rs.feats(str(cat)):
			if rs.is_asi_option(f) or out.has(f):
				continue
			var fa := CharValidate.feat_allowed(pre(), rs, dpre, f, char_level())
			out[f] = {"ok": bool(fa["ok"]), "text": str(fa.get("text", ""))}
	return out


func _asi_form(box: VBoxContainer, rs: RuleSet) -> void:
	var mode := asi_mode()
	var bar := UI.flow([], 6)
	bar.name = "AsiMode"
	for m: Array in [["asi", I18n.t("Ability score improvement")], ["feat", I18n.t("Feat")]]:
		var chip := UI.chip(str(m[1]), str(m[0]) == mode, func(_on: bool) -> void: wiz.set_step_value(id, "mode", str(m[0])))
		chip.name = "Mode_" + str(m[0])
		bar.add_child(chip)
	var col := UI.vbox([bar], 6)
	if mode == "asi":
		var asi: Dictionary = values.get("asi", {}) if values.get("asi") is Dictionary else {}
		var keys: Array = asi.keys()
		var first := str(keys[0]) if keys.size() > 0 else ""
		var second := str(keys[1]) if keys.size() > 1 else first
		var items: Array = [[I18n.t("(choose)"), ""]]
		for a: String in CharCalc.ABILITIES:
			items.append([CharValidate.ability_label(a), a])
		var o1 := UI.option(items, first, func(v: Variant) -> void: wiz.set_step_value(id, "asi", _asi(str(v), second)))
		o1.name = "Asi1"
		var o2 := UI.option(items, second, func(v: Variant) -> void: wiz.set_step_value(id, "asi", _asi(first, str(v))))
		o2.name = "Asi2"
		col.add_child(UI.hbox([UI.label("+1"), o1, UI.label("+1"), o2], 8))
		col.add_child(UI.muted(I18n.t("The same ability twice gives +2. Maximum %d.") % Store.i(rs.core("ability_max", 20), 20), true))
	else:
		var strict_on := wiz.strict(pre())
		var flow := UI.flow([], 6)
		flow.name = "Feats"
		var opts := feat_options()
		for f: String in opts:
			var chip := UI.chip(wiz.name_of("feat", f), f == str(values.get("feat", "")), func(_on: bool) -> void: wiz.set_step_value(id, "feat", f))
			chip.name = "Feat_" + f
			chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			if not bool(opts[f]["ok"]):
				chip.tooltip_text = I18n.t("Prerequisite missing: %s") % str(opts[f]["text"])
				chip.disabled = strict_on and f != str(values.get("feat", ""))
			flow.add_child(chip)
		col.add_child(flow)
	box.add_child(WizardSteps.group(I18n.t("Ability score improvement or feat"), col))


static func _asi(a: String, b: String) -> Dictionary:
	if a.is_empty() and b.is_empty():
		return {}
	if a.is_empty() or b.is_empty() or a == b:
		return {(a if not a.is_empty() else b): 2}
	return {a: 1, b: 1}


## Features gained with this level (new rows of the derive) with their compendium text.
func new_features() -> Array:
	var before := {}
	for f: Variant in wiz.derive(pre()).get("features", []):
		before["%s|%s" % [str(f.get("id", "")), str(f.get("src", ""))]] = true
	var out: Array = []
	for f: Variant in wiz.derive(post()).get("features", []):
		if not before.has("%s|%s" % [str(f.get("id", "")), str(f.get("src", ""))]):
			out.append(f)
	return out


func _features_list(box: VBoxContainer, rs: RuleSet) -> void:
	var col := UI.vbox([], 6)
	col.name = "Features"
	var feats := new_features()
	if feats.is_empty():
		col.add_child(UI.muted(I18n.t("No new features at this level."), true))
	for f: Variant in feats:
		var fd: Dictionary = f
		var md := ""
		var tr_: Dictionary = fd.get("text_ref", {}) if fd.get("text_ref") is Dictionary else {}
		if not tr_.is_empty():
			var names: Variant = rs.feature(str(fd.get("id", ""))).get("name", {})
			md = RulesRefs.feature_text(rs.system, str(tr_.get("kind", "")), str(tr_.get("slug", "")), names if names is Dictionary else {},
				int(fd.get("level", class_level())))
		var row := UI.vbox([WizardSteps.text(str(fd.get("name", "")), "H3")], 2)
		if not md.is_empty():
			row.add_child(WizardSteps.text(TermLinker.first_paragraph(md, 420)))
		col.add_child(row)
	box.add_child(WizardSteps.group(I18n.t("New features"), col))


# ---------------------------------------------------------------- option replacement (level-up)

## Option lists of the leveled class that allow one replacement per level (choose replace "level_up") and already hold
## chosen options: [{group, label, points: [choice ids], chosen: [[value, choice id]]}] (level-up assistant only). An
## option that another option the character has (or takes with this level) needs as its prerequisite cannot be replaced
## (Pact of the Blade while Thirsting Blade needs it).
func replace_groups() -> Array:
	var out: Array = []
	if level_no != 0 or wiz.rules() == null or cls().is_empty():
		return out
	var sheet := CharCalc.sheet_of(pre())
	var dpre := wiz.derive(pre())
	var needed := needed_options(wiz.derive(no_swap_doc()))
	var by: Dictionary = {}
	var order: Array = []
	for c: Variant in dpre.get("choices", []):
		var cp: Dictionary = c
		if str(cp.get("replace", "")) != "level_up" or str(cp.get("class", "")) != cls() or str(cp.get("kind", "")) != "feature":
			continue
		var g := str(cp.get("group", cp["id"]))
		if not by.has(g):
			by[g] = {"group": g, "label": "", "points": [], "chosen": []}
			order.append(g)
		(by[g]["points"] as Array).append(str(cp["id"]))
		for v: Variant in RuleEffects.chosen(sheet, str(cp["id"])):
			if not needed.has(str(v)):
				(by[g]["chosen"] as Array).append([str(v), str(cp["id"])])
	for o: Dictionary in _feature_labels(dpre):
		if by.has(str(o["group"])) and str(by[str(o["group"])]["label"]).is_empty():
			by[str(o["group"])]["label"] = str(o["label"])
	for g2: Variant in order:
		if not (by[g2]["chosen"] as Array).is_empty():
			if str(by[g2]["label"]).is_empty():
				by[g2]["label"] = RuleSet.pretty(str(g2))
			out.append(by[g2])
	return out


## {group, label} of the features that own option lists (their name labels the replacement).
func _feature_labels(d: Dictionary) -> Array:
	var out: Array = []
	for f: Variant in d.get("features", []):
		if not (f is Dictionary):
			continue
		for e: Variant in wiz.rules().feature(str((f as Dictionary).get("id", ""))).get("effects", []):
			if e is Dictionary and str((e as Dictionary).get("op", "")) == "choose" and (e as Dictionary).has("group"):
				out.append({"group": str(e["group"]), "label": str(f.get("name", ""))})
				break
	return out


## The draft with this level but without the option replacements (CharBuild.add_level of args(true)).
func no_swap_doc() -> Dictionary:
	var rs := wiz.rules()
	if rs == null or cls().is_empty():
		return pre()
	var r := CharBuild.apply_raw(pre(), rs, "add_level", args(true))
	return r["doc"] if bool(r.get("ok", false)) else pre()


## Option refs that a chosen option of the derive `d` needs as its prerequisite (prereq.feature), except by itself.
func needed_options(d: Dictionary) -> Dictionary:
	var out := {}
	var rs := wiz.rules()
	if rs == null:
		return out
	for o: Variant in d.get("options", []):
		if not (o is Dictionary):
			continue
		var pre_d: Variant = rs.feature(str((o as Dictionary).get("ref", ""))).get("prereq", {})
		var need := str((pre_d as Dictionary).get("feature", "")) if pre_d is Dictionary else ""
		if not need.is_empty() and need != str(o.get("ref", "")):
			out[need] = true
	return out


## The options that may replace `old` (chosen in choice point pid), judged on the draft with this level and WITHOUT old:
## prerequisites met (an option that needs old is not offered), not taken elsewhere or already in the same choice point
## (unless repeatable), not old.
func replace_candidates(pid: String, old: String) -> Array:
	var rs := wiz.rules()
	var doc := no_swap_doc().duplicate(true)
	var sh := CharCalc.sheet_of(doc)
	var rest := RuleEffects.chosen(sh, pid).duplicate()
	var at := rest.find(old)
	if at >= 0:
		rest.remove_at(at)
		if sh.get("choices") is Dictionary:
			if rest.is_empty():
				(sh["choices"] as Dictionary).erase(pid)
			else:
				sh["choices"][pid] = rest
	var d := wiz.derive(doc)
	var universe: Array = []
	var group := ""
	for c: Variant in d.get("choices", []):
		if str((c as Dictionary).get("id", "")) == pid:
			group = str((c as Dictionary).get("group", pid))
	for c2: Variant in d.get("choices", []):
		var cp: Dictionary = c2
		if str(cp.get("group", cp["id"])) != group:
			continue
		for v: Variant in cp.get("from", []):
			if not v in universe:
				universe.append(str(v))
		for b: Variant in cp.get("blocked", []):
			if b is Dictionary and not str(b["value"]) in universe:
				universe.append(str(b["value"]))
	var ctx := CharValidate.option_context(doc, rs, d, d.get("options", []), CharCalc.class_levels(doc))
	var out: Array = []
	for v2: String in universe:
		if v2 == old:
			continue
		if v2 in rest and not bool(rs.feature(v2).get("repeatable", false)):
			continue          # already in this choice point: taking it again would lose a slot
		if bool(CharValidate.option_allowed(ctx, v2, {"id": pid, "class": cls()})["ok"]):
			out.append(v2)
	out.sort_custom(func(a: Variant, b: Variant) -> bool: return wiz.name_of("feature", str(a)).naturalnocasecmp_to(wiz.name_of("feature", str(b))) < 0)
	return out


func _replace_form(box: VBoxContainer) -> void:
	for g: Dictionary in replace_groups():
		var key := "replace:" + str(g["group"])
		var r: Dictionary = values.get(key, {}) if values.get(key) is Dictionary else {}
		var old := str(r.get("old", ""))
		var items: Array = [[I18n.t("(none)"), ""]]
		for pair: Array in g["chosen"]:
			items.append([wiz.name_of("feature", str(pair[0])), "%s|%s" % [pair[1], pair[0]]])
		var o1 := UI.option(items, "%s|%s" % [str(r.get("id", "")), old] if not old.is_empty() else "", func(v: Variant) -> void:
			var sv := str(v)
			wiz.set_step_value(id, key, {} if sv.is_empty() else {"id": sv.get_slice("|", 0), "old": sv.get_slice("|", 1), "new": ""}))
		o1.name = "ReplaceOld_" + str(g["group"]).replace(":", "_")
		o1.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var row := UI.hbox([o1], 8)
		if not old.is_empty():
			var items2: Array = [[I18n.t("(choose)"), ""]]
			for c: Variant in replace_candidates(str(r.get("id", "")), old):
				items2.append([wiz.name_of("feature", str(c)), str(c)])
			var o2 := UI.option(items2, str(r.get("new", "")), func(v: Variant) -> void:
				wiz.set_step_value(id, key, {"id": str(r.get("id", "")), "old": old, "new": str(v)}))
			o2.name = "ReplaceNew_" + str(g["group"]).replace(":", "_")
			o2.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			row.add_child(UI.label("→"))
			row.add_child(o2)
		box.add_child(WizardSteps.group(I18n.t("Replace one: %s") % str(g["label"]), row,
			I18n.t("With this level you may swap one of these options for another one whose prerequisites you meet.")))


# ---------------------------------------------------------------- spells (level-up)

## Spellcasting row of the class after the level.
func cast_after() -> Dictionary:
	for sc: Variant in wiz.derive(post()).get("spellcasting", []):
		if str((sc as Dictionary).get("class", "")) == cls():
			return sc
	return {}


## Does the class offer a replacement on this level-up ("level_up_one", 2.8 (6))?
func swap_offered() -> bool:
	var rs := wiz.rules()
	if rs == null or cls().is_empty():
		return false
	return rs.swap_mode(cls(), "spells") == "level_up_one" or rs.swap_mode(cls(), "cantrips") == "level_up_one"


## Spells of the class the character has (candidates for the replacement).
func own_spells() -> Array:
	var out: Array = []
	for s: Variant in CharCalc.sheet_of(pre()).get("spells", []):
		if s is Dictionary and str((s as Dictionary).get("class", "")) == cls() and str((s as Dictionary).get("src", "class")) == "class" \
				and not str((s as Dictionary).get("ref", "")).is_empty():
			out.append(str(s["ref"]))
	return out


## Adds a spell to the plan (picker callback). -> {ok}
func pick_spell(pick: Dictionary) -> Dictionary:
	var add: Array = (values.get("spells_add", []) as Array).duplicate(true) if values.get("spells_add") is Array else []
	var a: Dictionary = (pick.get("args", {}) as Dictionary).duplicate() if pick.get("args") is Dictionary else {"ref": str(pick.get("slug", ""))}
	if not a.has("class"):
		a["class"] = cls()
	for x: Variant in add:
		if x is Dictionary and str(x.get("ref", "")) == str(a.get("ref", "")):
			return {"ok": true}
	add.append(a)
	wiz.set_step_value(id, "spells_add", add)
	return {"ok": true}


func _spells_form(box: VBoxContainer, rs: RuleSet) -> void:
	var sc_pre := {}
	for sc: Variant in wiz.derive(pre()).get("spellcasting", []):
		if str((sc as Dictionary).get("class", "")) == cls():
			sc_pre = sc
	var sc := cast_after()
	var lines := PackedStringArray()
	lines.append(I18n.t("Cantrips: %d → %d") % [int(sc_pre.get("cantrips_max", 0)), int(sc.get("cantrips_max", 0))])
	if int(sc.get("known_max", -1)) >= 0:
		lines.append(I18n.t("Known spells: %d → %d") % [int(sc_pre.get("known_max", 0)), int(sc.get("known_max", 0))])
	else:
		lines.append(I18n.t("Prepared spells: %d → %d") % [int(sc_pre.get("prepared_max", 0)), int(sc.get("prepared_max", 0))])
	lines.append(I18n.t("Highest spell level: %d") % int(sc.get("max_level", 0)))
	var slots_b := _slots_text(wiz.derive(pre()))
	var slots_a := _slots_text(wiz.derive(post()))
	lines.append(I18n.t("Spell slots: %s → %s") % [slots_b, slots_a])
	box.add_child(WizardSteps.text("\n".join(lines), "Muted"))
	if bool(sc.get("spellbook", false)):
		box.add_child(UI.muted(I18n.t("Wizards add two spells of their choice to the spellbook."), true))
	var add: Array = values.get("spells_add", []) if values.get("spells_add") is Array else []
	var list := UI.vbox([], 2)
	list.name = "Added"
	for a: Variant in add:
		var ref := str((a as Dictionary).get("ref", ""))
		var rm := UI.icon_button("x", I18n.t("Remove"), func() -> void:
			var now: Array = (values.get("spells_add", []) as Array).duplicate(true)
			now = now.filter(func(x: Variant) -> bool: return str((x as Dictionary).get("ref", "")) != ref)
			wiz.set_step_value(id, "spells_add", now), 14)
		list.add_child(UI.hbox([WizardSteps.text(wiz.name_of("spell", ref)), rm], 4))
	box.add_child(WizardSteps.group(I18n.t("New spells"), list))
	if swap_offered() and not own_spells().is_empty():
		var items: Array = [[I18n.t("(none)"), ""]]
		for r: String in own_spells():
			items.append([wiz.name_of("spell", r), r])
		var cur_rm: Array = values.get("spells_remove", []) if values.get("spells_remove") is Array else []
		var sel := str((cur_rm[0] as Dictionary).get("ref", "")) if not cur_rm.is_empty() and cur_rm[0] is Dictionary else ""
		var o := UI.option(items, sel, func(v: Variant) -> void:
			wiz.set_step_value(id, "spells_remove", [] if str(v).is_empty() else [{"ref": str(v), "class": cls()}]))
		o.name = "Swap"
		box.add_child(WizardSteps.group(I18n.t("Replace one spell"), o, I18n.t("One spell (or cantrip) may be replaced with this level-up; add the new one above.")))
	var p := SheetAddPanel.picker({"doc": post(), "rs": rs, "derived": wiz.derive(post()), "campaign": wiz.campaign()}, "spell",
		{"class": cls(), "max_level": int(sc.get("max_level", 0)), "on_pick": pick_spell})
	p.name = "Picker"
	p.custom_minimum_size.y = UI.s(260)
	box.add_child(p)


static func _slots_text(d: Dictionary) -> String:
	var parts := PackedStringArray()
	for s: Variant in d.get("slots", []):
		if s is Dictionary and int((s as Dictionary).get("max", 0)) > 0:
			parts.append("%d×%d" % [int(s["max"]), int(s["level"])])
	return " ".join(parts) if not parts.is_empty() else "–"


static func _dict(v: Variant) -> Dictionary:
	return v if v is Dictionary else {}
