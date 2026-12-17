extends Node
## Rules smoke test (P16, design 7.2 / 8): the REAL official rules packages (5E 2024 = SRD 5.2.1, 5E 2014 = SRD 5.1)
## - pass RulesSchema.check and install through RuleSets.install_file;
## - derive without script errors and without rule errors for every class × level 1..20 × edition (480 derives) on a default
##   build (standard array, average HP, the first subclass at the subclass level, +1/+1 on the two lowest abilities at every
##   ASI level, an Epic Boon feat at the boon level), each derive checked for its basic shape (level, pb, HP, AC, saves);
## - every formula of every built-in template (calc, show_if, formula parameters, dice templates) compiles, and evaluates
##   over a real derive without an error.
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_rules_smoke_test.gd

const PKGS := {"dnd5e-2024": "res://official-packages/rules-dnd5e-2024.json", "dnd5e-2014": "res://official-packages/rules-dnd5e-2014.json"}
const STD := {"str": 15, "dex": 14, "con": 13, "int": 8, "wis": 10, "cha": 12}

var failures := 0
var checks := 0
var derives := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	I18n.setup("en")
	for id: String in PKGS:
		test_schema(id, str(PKGS[id]))
	for id: String in PKGS:
		var rs := RuleSets.get_set(id)
		check(rs != null, "%s: rule set loaded" % id)
		if rs != null:
			test_derives(rs)
	check(derives == 480, "480 derives (12 classes × 20 levels × 2 editions), got %d" % derives)
	test_templates()
	print("sheet_rules_smoke_test: %d derives, %d checks, %d failure(s)" % [derives, checks, failures])

# ---------------------------------------------------------------- schema + install

func test_schema(id: String, path: String) -> void:
	var bytes := FileAccess.get_file_as_bytes(path)
	check(not bytes.is_empty(), "%s: package file readable" % id)
	var data: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	check(data is Dictionary, "%s: package parses" % id)
	if not (data is Dictionary):
		return
	var errs := RulesSchema.check(data, bytes.size())
	check(errs.is_empty(), "%s: RulesSchema.check has no errors: %s" % [id, str(errs.slice(0, 5))])
	eq_str(str((data as Dictionary).get("id", "")), id, "%s: package id" % id)
	var r := RuleSets.install_file(path, "official")
	check(bool(r.get("ok", false)), "%s: RuleSets.install_file ok (%s)" % [id, str(r.get("error", ""))])
	check(RuleSets.is_installed(id), "%s: installed" % id)
	check(RuleSets.attribution(id).contains("Creative Commons Attribution 4.0"), "%s: attribution after install" % id)


func eq_str(a: String, b: String, msg: String) -> void:
	check(a == b, "%s — got %s, expected %s" % [msg, a, b])

# ---------------------------------------------------------------- 12 classes × 20 levels

func test_derives(rs: RuleSet) -> void:
	var classes := rs.classes()
	check(classes.size() == 12, "%s: 12 classes (%d)" % [rs.id, classes.size()])
	for cls: String in classes:
		var doc := CharBuild.new_doc("Smoke %s" % cls, rs.id, rs.id, true)
		var r := CharBuild.set_abilities(doc, rs, {"method": "standard", "base": STD})
		if not bool(r.get("ok", false)):
			check(false, "%s %s: set_abilities refused: %s" % [rs.id, cls, str(r.get("error", ""))])
			continue
		doc = r["doc"]
		var k := rs.klass(cls)
		var sub_lvl := Store.i(k.get("subclass_level", 3), 3)
		var asi: Array = k.get("asi", []) if k.get("asi") is Array else []
		var boon := Store.i(k.get("boon", 0), 0)
		var subs := rs.subclasses_of(cls)
		for lvl in range(1, 21):
			var a := {"class": cls, "hp_how": "avg"}
			if lvl == sub_lvl and not subs.is_empty():
				a["subclass"] = subs[0]
			if lvl == boon and boon > 0:
				var boons := rs.feats("epic_boon")
				if not boons.is_empty():
					a["feat"] = {"ref": boons[0]}
			elif asi.has(lvl) or asi.has(float(lvl)):
				a["asi"] = _two_lowest(doc, rs)
			var step := CharBuild.add_level(doc, rs, a)
			if not bool(step.get("ok", false)):
				# a choice the default build does not make must never block a level: retry without the extras
				var plain := CharBuild.add_level(doc, rs, {"class": cls, "hp_how": "avg"})
				check(false, "%s %s level %d refused with the default build: %s %s" % [rs.id, cls, lvl, str(step.get("error", "")),
					str(_codes(step.get("errors", [])))])
				if not bool(plain.get("ok", false)):
					break
				step = plain
			doc = step["doc"]
			_check_derive(doc, rs, cls, lvl)


## +1 on the two lowest abilities (never over the cap).
func _two_lowest(doc: Dictionary, rs: RuleSet) -> Dictionary:
	var d := CharCalc.derive(doc, rs)
	var list: Array = []
	for ab: String in SheetDoc.ABILITIES:
		list.append([int(((d["abilities"] as Dictionary)[ab] as Dictionary)["score"]), ab])
	list.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0] or (x[0] == y[0] and str(x[1]) < str(y[1])))
	return {str(list[0][1]): 1, str(list[1][1]): 1}


func _check_derive(doc: Dictionary, rs: RuleSet, cls: String, lvl: int) -> void:
	var t0 := Time.get_ticks_usec()
	var d := CharCalc.derive(doc, rs)
	SheetDoc.effective(d, doc)
	derives += 1
	var what := "%s %s %d" % [rs.id, cls, lvl]
	if d.is_empty():
		check(false, what + ": empty derive")
		return
	check(int(d.get("level", 0)) == lvl, what + ": level %s" % str(d.get("level")))
	check(int(d.get("pb", 0)) == rs.pb(lvl), what + ": pb %s" % str(d.get("pb")))
	check(int((d.get("hp_max", {}) as Dictionary).get("value", 0)) >= lvl, what + ": hp_max %s" % str(d.get("hp_max")))
	check(int((d.get("ac", {}) as Dictionary).get("value", 0)) >= 10, what + ": ac %s" % str(d.get("ac")))
	check((d.get("saves", {}) as Dictionary).size() == 6, what + ": six saves")
	check(str(d.get("rules_state", "")) == "ok", what + ": rules_state ok")
	var classes: Array = d.get("classes", [])
	check(classes.size() == 1 and str((classes[0] as Dictionary).get("slug", "")) == cls, what + ": class list")
	var errs: Array = []
	for i: Variant in d.get("issues", []):
		if i is Dictionary and str((i as Dictionary).get("sev", "")) == "error":
			errs.append("%s %s" % [str(i.get("code", "")), str(i.get("key", ""))])
	check(errs.is_empty(), what + ": no rule errors: %s" % str(errs))
	var vals := SheetProject.values(doc, d)
	check(int(vals.get("level", 0)) == lvl and not str(vals.get("class_name", "")).is_empty(), what + ": projection values")
	if Time.get_ticks_usec() - t0 > 200000:
		print("NOTE: slow derive %s: %d ms" % [what, (Time.get_ticks_usec() - t0) / 1000])


func _codes(issues: Variant) -> Array:
	var out: Array = []
	if issues is Array:
		for i: Variant in issues:
			if i is Dictionary and str((i as Dictionary).get("sev", "")) == "error":
				out.append(str((i as Dictionary).get("code", "")))
	return out

# ---------------------------------------------------------------- template formulas

func test_templates() -> void:
	var probe := _probe_character()
	var resolve: Callable = SheetService.resolver(probe["doc"], probe["derived"]) if not probe.is_empty() else func(_r: String) -> Variant: return 0.0
	var total := 0
	for id: String in ["dnd5e-2024", "dnd5e-2014", "free"]:
		var path := "res://sheets/core/templates/%s.json" % id
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		check(data is Dictionary, "template %s parses" % id)
		if not (data is Dictionary):
			continue
		var errs := SheetTemplate.check(data)
		check(errs.is_empty(), "template %s: SheetTemplate.check: %s" % [id, str(errs.slice(0, 5))])
		var found: Array = []            # [where, kind ("formula" | "dice"), source]
		_collect(data, found)
		check(not found.is_empty() or id == "free", "template %s has formulas" % id)
		for f: Array in found:
			total += 1
			var where := "%s %s" % [id, str(f[0])]
			if str(f[1]) == "dice":
				var parts := SheetFormula.split_dice(str(f[2]))
				check(bool(parts["ok"]), where + ": dice template splits (%s)" % str(parts.get("error", "")))
				for e: String in parts.get("exprs", []):
					var c := SheetFormula.compile(e)
					check(bool(c["ok"]), where + ": “%s” compiles (%s)" % [e, str(c.get("error", ""))])
				var dt := SheetFormula.dice_text(str(f[2]), resolve)
				check(bool(dt["ok"]), where + ": “%s” gives a dice formula (%s)" % [str(f[2]), str(dt.get("error", ""))])
			else:
				var c2 := SheetFormula.compile(str(f[2]))
				check(bool(c2["ok"]), where + ": “%s” compiles (%s)" % [str(f[2]), str(c2.get("error", ""))])
				for ref: String in c2.get("refs", PackedStringArray()):
					check(SheetFormula.namespace_ok(ref), where + ": ref %s in the namespace" % ref)
				if bool(c2["ok"]) and not str(f[0]).begins_with("calc.") and not str(f[2]).contains("@calc.") and not str(f[2]).contains("@custom."):
					var ev := SheetFormula.eval_ast(c2["ast"], resolve)
					check(bool(ev["ok"]), where + ": “%s” evaluates over a real derive (%s)" % [str(f[2]), str(ev.get("error", ""))])
		var t := SheetTemplate.load_data(data)
		if t != null and not probe.is_empty():
			var calc := t.eval_calc(resolve)
			for k: Variant in calc:
				check(calc[k] != null, "template %s: calc.%s evaluates" % [id, str(k)])
	check(total >= 12, "template formulas found: %d (2024 + 2014: show_if, stat values, calc)" % total)


## A level-5 wizard of the 2024 rules: the derive the template formulas evaluate over.
func _probe_character() -> Dictionary:
	var rs := RuleSets.get_set("dnd5e-2024")
	if rs == null:
		return {}
	var doc := CharBuild.new_doc("Probe", rs.id, rs.id, true)
	doc = CharBuild.set_abilities(doc, rs, {"method": "standard", "base": {"str": 8, "dex": 14, "con": 13, "int": 15, "wis": 12, "cha": 10}})["doc"]
	for i in 5:
		var r := CharBuild.add_level(doc, rs, {"class": "wizard", "hp_how": "avg", "subclass": "evoker" if i == 2 else "",
			"asi": {"int": 1, "con": 1} if i == 3 else {}})
		if bool(r.get("ok", false)):
			doc = r["doc"]
	var d := CharCalc.derive(doc, rs)
	SheetDoc.effective(d, doc)
	return {"doc": doc, "derived": d}


## Every formula of a template: calc values, show_if anywhere, widget parameters of type formula / dice.
func _collect(v: Variant, out: Array, where: String = "", widget: String = "") -> void:
	if v is Dictionary:
		var dct: Dictionary = v
		var w := str(dct.get("w", widget)) if dct.has("w") else ""
		var spec: Dictionary = SheetTemplate.WIDGETS.get(w, {}) if not w.is_empty() else {}
		for k: Variant in dct:
			var key := str(k)
			var val: Variant = dct[k]
			var here := (where + "." + key).trim_prefix(".")
			if where == "" and key == "calc" and val is Dictionary:
				for ck: Variant in val:
					if (val as Dictionary)[ck] is String:
						out.append(["calc." + str(ck), "formula", str((val as Dictionary)[ck])])
				continue
			if key == "show_if" and val is String:
				out.append([here, "formula", str(val)])
				continue
			if spec.has(key) and val is String:
				var t := str((spec[key] as Dictionary).get("t", ""))
				if t == "formula" or t == "dice":
					out.append([here, t, str(val)])
					continue
			_collect(val, out, here, w)
	elif v is Array:
		var i := 0
		for x: Variant in v:
			_collect(x, out, "%s[%d]" % [where, i], widget)
			i += 1
