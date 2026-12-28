class_name SheetSnapshot
extends RefCounted
## A template-neutral snapshot of a character sheet (design 6.0) for print/PDF and the phone remote: plain data, no
## BBCode, Markdown only in "md". kind "compact" (phones; ≤ 64 KB, texts cut to their first paragraph), "full" (every
## section, full texts) or "paper" (full + page layout from the template's paper view + portrait).
##
## can_tick (Q2): the running campaign allows players to tick slots, resources, hit dice and inspiration on their phones
## (campaign table setting "phone_sheet", default off). Only then rows carry "cmd"/"args"; otherwise pips are read-only.
## attribution: the line of the INSTALLED rules package of the character ("" when none).

const VERSION := 1
const MAX_COMPACT := 64 * 1024
## Template widget -> snapshot sections it shows (paper pages follow the template's paper view).
const WIDGET_KEYS := {
	"identity": [], "ability_block": ["abilities", "saves"], "skills": ["skills"], "combat_strip": ["vitals"], "hp": ["vitals"],
	"death_saves": ["vitals"], "inspiration": ["vitals"], "conditions": ["vitals"], "hit_dice": ["hit_dice"],
	"attacks": ["attacks"], "actions": ["attacks"], "spellcasting": ["spellcasting"], "spell_slots": ["spell_slots"],
	"spell_list": ["spells"], "features": ["features"], "traits": ["traits"], "feats": ["feats"], "equipment": ["equipment"],
	"attunement": ["equipment"], "coins": ["coins"], "profs": ["proficiencies"], "languages": ["proficiencies"],
	"text": ["personality"], "notes": ["notes"], "resources": ["resources"], "senses_light": ["senses"], "rests": ["hit_dice"],
}
## Sections left out of the compact (phone) kind.
const FULL_ONLY: Array[String] = ["personality", "notes", "senses"]
const TEXT_KEYS: Array[String] = ["appearance", "backstory", "personality", "ideals", "bonds", "flaws", "allies", "other"]


## The snapshot of a character ({} when unknown). opts: can_tick (bool, default: the running campaign's phone_sheet).
static func build(character_id: String, kind: String = "compact", opts: Dictionary = {}) -> Dictionary:
	var s := SheetSession.open(character_id)
	if s == null:
		return {}
	s.refresh()
	s.flush()
	if not (kind in ["compact", "full", "paper"]):
		kind = "compact"
	var doc := s.doc
	var d := s.derived
	var sh: Dictionary = doc.get("sheet", {}) if doc.get("sheet") is Dictionary else {}
	var can_tick := bool(opts.get("can_tick", tick_allowed()))
	var full := kind != "compact"
	var rules := str(sh.get("rules", ""))
	var snap := {"v": VERSION, "rev": Store.i(sh.get("rev", 0)), "id": character_id, "name": str(doc.get("name", "")),
		"line": line(doc), "rules": rules, "template": s.template.id if s.template != null else str(sh.get("template", "")),
		"can_tick": can_tick, "sections": [], "attribution": RuleSets.attribution(rules) if not rules.is_empty() else ""}
	var ctx := {"s": s, "doc": doc, "d": d, "sh": sh, "tick": can_tick, "full": full, "cid": s.campaign_id()}
	var secs: Array = []
	for f: Callable in [_vitals, _abilities, _saves, _skills, _attacks, _spellcasting, _slots, _hit_dice, _resources, _spells,
			_features, _traits, _feats, _equipment, _coins, _profs, _personality, _notes, _senses]:
		var sec: Dictionary = f.call(ctx)
		if sec.is_empty() or (sec.get("rows", []) as Array).is_empty():
			continue
		if not full and str(sec["key"]) in FULL_ONLY:
			continue
		secs.append(sec)
	snap["sections"] = secs
	if kind == "paper":
		snap["paper"] = str(App.get_setting("sheet_paper", "a4" if I18n.language == "de" else "letter"))
		snap["portrait"] = portrait(doc)
		snap["pages"] = pages(s.template, secs)
	if kind == "compact":
		fit(snap, MAX_COMPACT)
	return snap


## Phones may tick sheet counters: the campaign table setting "phone_sheet" of the RUNNING campaign (Q2, default off).
static func tick_allowed() -> bool:
	return CampaignRules.is_on(RemoteApi.running_campaign_id(), "phone_sheet")


## Size of a snapshot as JSON (bytes).
static func size_of(snap: Dictionary) -> int:
	return JSON.stringify(snap).to_utf8_buffer().size()


## Shrinks a snapshot to `limit` bytes: texts to 160 characters, then fewer text rows, then list rows.
static func fit(snap: Dictionary, limit: int) -> void:
	if size_of(snap) <= limit:
		return
	for sec: Dictionary in snap["sections"]:
		for row: Variant in sec.get("rows", []):
			if row is Dictionary and (row as Dictionary).has("md"):
				row["md"] = TermLinker.first_paragraph(str(row["md"]), 160)
	for cap: int in [40, 20, 10]:
		if size_of(snap) <= limit:
			return
		for sec: Dictionary in snap["sections"]:
			var rows: Array = sec.get("rows", [])
			if rows.size() > cap and str(sec.get("kind", "")) in ["text", "list"]:
				sec["more"] = int(sec.get("more", 0)) + rows.size() - cap
				sec["rows"] = rows.slice(0, cap)


## Paper layout: the template's paper pages with its section ids mapped to snapshot keys (by their widgets). Sections no
## page shows are added as a last row.
static func pages(t: SheetTemplate, secs: Array) -> Array:
	var have := {}
	for sec: Dictionary in secs:
		have[str(sec["key"])] = true
	var used := {}
	var out: Array = []
	var view: Dictionary = t.view("paper") if t != null else {}
	for pg: Variant in view.get("pages", []) if view.get("pages") is Array else []:
		if not (pg is Dictionary):
			continue
		var rows: Array = []
		for row: Variant in (pg as Dictionary).get("rows", []) if (pg as Dictionary).get("rows") is Array else []:
			if not (row is Dictionary):
				continue
			var cols: Array = []
			var weights: Array = []
			var src_w: Array = (row as Dictionary).get("weights", []) if (row as Dictionary).get("weights") is Array else []
			var ci := 0
			for col: Variant in (row as Dictionary).get("cols", []) if (row as Dictionary).get("cols") is Array else []:
				var keys: Array = []
				for sid: Variant in col if col is Array else []:
					for k: String in _keys_of(t, str(sid)):
						if have.has(k) and not used.has(k):
							used[k] = true
							keys.append(k)
				if not keys.is_empty():
					cols.append(keys)
					weights.append(Store.i(src_w[ci], 1) if ci < src_w.size() else 1)
				ci += 1
			if not cols.is_empty():
				rows.append({"cols": cols, "weights": weights})
		if not rows.is_empty():
			out.append({"rows": rows})
	var rest: Array = []
	for sec: Dictionary in secs:
		if not used.has(str(sec["key"])):
			rest.append(str(sec["key"]))
	if not rest.is_empty():
		if out.is_empty():
			out.append({"rows": []})
		(out[out.size() - 1]["rows"] as Array).append({"cols": [rest], "weights": [1]})
	return out


## The portrait as a data: URI (PNG, at most 600 px), "" without one.
static func portrait(doc: Dictionary) -> String:
	var asset := PeopleUtil.picture_of(doc)
	if asset.is_empty() or not Library.has_item(asset):
		return ""
	var path := Library.file_path(asset)
	if path.is_empty() or not FileAccess.file_exists(path):
		return ""
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return ""
	var big := maxi(img.get_width(), img.get_height())
	if big > 600:
		var k := 600.0 / float(big)
		img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
	return "data:image/png;base64," + Marshalls.raw_to_base64(img.save_png_to_buffer())

# ================================================================ sections

static func _vitals(c: Dictionary) -> Dictionary:
	var doc: Dictionary = c["doc"]
	var d: Dictionary = c["d"]
	var s: SheetSession = c["s"]
	var eff: Dictionary = d.get("eff", {})
	var rows: Array = []
	var hp := "%d / %d" % [Store.i(doc.get("hp", 0)), Store.i(doc.get("hp_max", 0))]
	if Store.i(doc.get("hp_temp", 0)) > 0:
		hp += " (+%d)" % Store.i(doc.get("hp_temp", 0))
	rows.append({"label": I18n.t("Hit points"), "value": hp})
	rows.append({"label": I18n.t("Armor class"), "value": str(Store.i(eff.get("ac", doc.get("ac", 10))))})
	var init := _roll(d, "init", s)
	rows.append(_with_roll({"label": I18n.t("Initiative"), "value": _signed(Store.i(eff.get("init", doc.get("init_bonus", 0))))}, init))
	rows.append({"label": I18n.t("Speed##sheet"), "value": CampaignUnits.feet(str(c["cid"]), float(Store.i(eff.get("speed", doc.get("speed", 30)))))})
	rows.append({"label": I18n.t("Proficiency bonus"), "value": _signed(Store.i(eff.get("pb", d.get("pb", 2))))})
	rows.append({"label": I18n.t("Passive Perception"), "value": str(Store.i(eff.get("passive_perception", doc.get("passive_perception", 10))))})
	var on := bool((c["sh"] as Dictionary).get("inspiration", false))
	var insp := {"label": I18n.t("Heroic Inspiration") if s.rs == null or s.rs.edition != "2014" else I18n.t("Inspiration"), "value": "●" if on else "○",
		"max": 1, "used": 1 if on else 0}
	if bool(c["tick"]):
		insp["cmd"] = "sheet.inspiration"
		insp["args"] = {"on": not on}
	rows.append(insp)
	var ex := Store.i(SheetDoc.dig(d, ["exhaustion", "level"]))
	if ex > 0:
		rows.append({"label": I18n.t("Exhaustion"), "value": str(ex)})
	if SheetActions.is_dying(doc):
		var dc := SheetActions.death_counts(doc)
		rows.append(_with_roll({"label": I18n.t("Death saves"), "value": "✓%d ✗%d" % [int(dc["success"]), int(dc["fail"])]}, _roll(d, "death", s)))
	return {"key": "vitals", "title": I18n.t("Combat"), "kind": "grid", "rows": rows}


static func _abilities(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var eff: Dictionary = d.get("eff", {})
	var rows: Array = []
	for a: String in SheetDoc.ABILITIES:
		var score := Store.i(eff.get("ability." + a, SheetDoc.dig(d, ["abilities", a, "score"])), 10)
		var row := {"label": PeopleUtil.ability_label(a), "value": str(score), "sub": _signed(CharCalc.ability_mod(score)), "prof": 0,
			"mark": "◆" if _deviates(d, "ability." + a) else ""}
		rows.append(_with_roll(row, _roll(d, "check." + a, c["s"])))
	return {"key": "abilities", "title": I18n.t("Ability scores##sheet"), "kind": "grid", "rows": rows}


static func _saves(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var eff: Dictionary = d.get("eff", {})
	var rows: Array = []
	for a: String in SheetDoc.ABILITIES:
		var b := Store.i(eff.get("save." + a, SheetDoc.dig(d, ["saves", a, "bonus"])))
		var row := {"label": PeopleUtil.ability_name(a), "value": _signed(b), "prof": Store.f(SheetDoc.dig(d, ["saves", a, "prof"]), 0.0)}
		rows.append(_with_roll(row, _roll(d, "save." + a, c["s"])))
	return {"key": "saves", "title": I18n.t("Saving throws"), "kind": "list", "rows": rows}


static func _skills(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var s: SheetSession = c["s"]
	var eff: Dictionary = d.get("eff", {})
	var rows: Array = []
	var sk: Dictionary = d.get("skills", {}) if d.get("skills") is Dictionary else {}
	var names: Array = sk.keys()
	names.sort_custom(func(x: Variant, y: Variant) -> bool: return s.name_of("skill", str(x)).naturalnocasecmp_to(s.name_of("skill", str(y))) < 0)
	for k: Variant in names:
		var row := {"label": s.name_of("skill", str(k)), "value": _signed(Store.i(eff.get("skill." + str(k), (sk[k] as Dictionary).get("bonus", 0)))),
			"prof": Store.f((sk[k] as Dictionary).get("prof", 0), 0.0)}
		rows.append(_with_roll(row, _roll(d, "skill." + str(k), s)))
	return {"key": "skills", "title": I18n.t("Skills"), "kind": "list", "rows": rows}


static func _attacks(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var s: SheetSession = c["s"]
	var rows: Array = []
	for at: Variant in d.get("attacks", []) if d.get("attacks") is Array else []:
		if not (at is Dictionary):
			continue
		var a: Dictionary = at
		var dmg := str(a.get("damage", ""))
		var dt := str(a.get("damage_type", ""))
		if not dt.is_empty() and s.rs != null:
			dmg += " " + s.name_of("damage", dt)
		var notes := PackedStringArray()
		if not str(a.get("range", "")).is_empty():
			notes.append(str(a["range"]))
		if a.get("props") is Array:
			for p: Variant in a["props"]:
				notes.append(s.name_of("weapon_prop", str(p)) if s.rs != null else str(p))
		if not str(a.get("notes", "")).is_empty():
			notes.append(str(a["notes"]))
		var row := {"cells": [str(a.get("name", "")), _signed(Store.i(a.get("bonus", 0))), dmg, ", ".join(notes)]}
		var uid := str(a.get("uid", ""))
		var r1 := _roll(d, "attack." + uid, s)
		var r2 := _roll(d, "damage." + uid, s)
		if bool(r1["ok"]):
			row["roll"] = r1["formula"]
			row["roll_label"] = r1["label"]
		if bool(r2["ok"]):
			row["roll2"] = r2["formula"]
		rows.append(row)
	return {"key": "attacks", "title": I18n.t("Attacks##sheet"), "kind": "table",
		"cols": [I18n.t("Name"), I18n.t("Bonus"), I18n.t("Damage"), I18n.t("Notes")], "rows": rows}


static func _spellcasting(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var s: SheetSession = c["s"]
	var rows: Array = []
	for sc: Variant in d.get("spellcasting", []) if d.get("spellcasting") is Array else []:
		if not (sc is Dictionary):
			continue
		var x: Dictionary = sc
		var atk := Store.i(x.get("attack", 0))
		rows.append({"label": s.name_of("class", str(x.get("class", ""))), "value": I18n.t("DC %d") % Store.i(x.get("dc", 0)),
			"sub": _signed(atk), "roll": "1d20%+d" % atk, "roll_label": I18n.t("Spell attack")})
	if rows.is_empty() and (d.get("eff", {}) as Dictionary).get("spell_dc") != null and Store.i(d["eff"]["spell_dc"]) > 0:
		var atk2 := Store.i((d["eff"] as Dictionary).get("spell_attack", 0))
		rows.append({"label": I18n.t("Spellcasting"), "value": I18n.t("DC %d") % Store.i(d["eff"]["spell_dc"]), "sub": _signed(atk2),
			"roll": "1d20%+d" % atk2, "roll_label": I18n.t("Spell attack")})
	return {"key": "spellcasting", "title": I18n.t("Spellcasting"), "kind": "grid", "rows": rows}


static func _slots(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var rows: Array = []
	for sl: Variant in d.get("slots", []) if d.get("slots") is Array else []:
		if sl is Dictionary and Store.i((sl as Dictionary).get("max", 0)) > 0:
			var lv := Store.i((sl as Dictionary).get("level", 0))
			var row := {"label": str(lv), "max": Store.i(sl["max"]), "used": Store.i(sl.get("used", 0))}
			if bool(c["tick"]):
				row["cmd"] = "sheet.slot"
				row["args"] = {"level": lv}
			rows.append(row)
	var pact: Dictionary = d.get("pact", {}) if d.get("pact") is Dictionary else {}
	if Store.i(pact.get("max", 0)) > 0:
		var prow := {"label": I18n.t("Pact magic (level %d)") % Store.i(pact.get("level", 0)), "max": Store.i(pact["max"]), "used": Store.i(pact.get("used", 0))}
		if bool(c["tick"]):
			prow["cmd"] = "sheet.pact"
			prow["args"] = {}
		rows.append(prow)
	return {"key": "spell_slots", "title": I18n.t("Spell slots"), "kind": "slots", "rows": rows}


static func _hit_dice(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var rows: Array = []
	var hd: Dictionary = d.get("hit_dice", {}) if d.get("hit_dice") is Dictionary else {}
	var dice: Array = hd.keys()
	dice.sort_custom(func(x: Variant, y: Variant) -> bool: return str(x).trim_prefix("d").to_int() > str(y).trim_prefix("d").to_int())
	for die: Variant in dice:
		var row := {"label": str(die), "max": Store.i((hd[die] as Dictionary).get("max", 0)), "used": Store.i((hd[die] as Dictionary).get("spent", 0))}
		var r := _roll(d, "hit_die." + str(die), c["s"])
		if bool(r["ok"]):
			row["roll"] = r["formula"]
			row["roll_label"] = r["label"]
		if bool(c["tick"]):
			row["cmd"] = "sheet.hit_die"
			row["args"] = {"die": str(die)}
		rows.append(row)
	return {"key": "hit_dice", "title": I18n.t("Hit dice"), "kind": "counters", "rows": rows}


static func _resources(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var rows: Array = []
	for r: Variant in d.get("resources", []) if d.get("resources") is Array else []:
		if not (r is Dictionary) or Store.i((r as Dictionary).get("max", 0)) <= 0:
			continue
		var row := {"label": str((r as Dictionary).get("name", "")), "max": Store.i(r["max"]), "used": Store.i(r.get("used", 0)),
			"sub": SheetGearUI.reset_text(str(r.get("reset", ""))) if str(r.get("reset", "")) in ["short", "short_one"] else I18n.t("Long rest")}
		if bool(c["tick"]):
			row["cmd"] = "sheet.resource"
			row["args"] = {"id": str(r.get("id", ""))}
		rows.append(row)
	return {"key": "resources", "title": I18n.t("Resources##sheet"), "kind": "counters", "rows": rows}


static func _spells(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var s: SheetSession = c["s"]
	var rows: Array = []
	var list: Array = (d.get("spells", []) as Array).duplicate() if d.get("spells") is Array else []
	list.sort_custom(func(x: Variant, y: Variant) -> bool:
		var lx := Store.i((x as Dictionary).get("level", 0))
		var ly := Store.i((y as Dictionary).get("level", 0))
		return lx < ly if lx != ly else str((x as Dictionary).get("name", "")).naturalnocasecmp_to(str((y as Dictionary).get("name", ""))) < 0)
	for sp: Variant in list:
		if not (sp is Dictionary):
			continue
		var x: Dictionary = sp
		var lv := Store.i(x.get("level", 0))
		var flags := PackedStringArray()
		match str(x.get("state", "")):
			"prepared":
				flags.append(I18n.t("Prepared"))
			"always":
				flags.append(I18n.t("Always prepared"))
		if bool(x.get("concentration", false)):
			flags.append(I18n.t("Concentration"))
		if bool(x.get("ritual", false)):
			flags.append(I18n.t("Ritual"))
		var name := str(x.get("name", ""))
		if name.is_empty():
			name = s.name_of("spell", str(x.get("ref", "")))
		var row := {"label": name, "value": I18n.t("Cantrip") if lv == 0 else str(lv), "sub": ", ".join(flags)}
		if bool(c["full"]):
			var bits := PackedStringArray()
			for k: String in ["casting_time", "range"]:
				if not str(x.get(k, "")).is_empty():
					bits.append(str(x[k]))
			if not str(x.get("damage", "")).is_empty():
				bits.append(str(x["damage"]))
			if not bits.is_empty():
				row["md"] = " · ".join(bits)
		rows.append(row)
	return {"key": "spells", "title": I18n.t("Spells"), "kind": "list", "rows": rows}


static func _features(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var s: SheetSession = c["s"]
	var rows: Array = []
	for f: Variant in d.get("features", []) if d.get("features") is Array else []:
		if not (f is Dictionary):
			continue
		var x: Dictionary = f
		var md := ""
		if s.rs != null and x.get("text_ref") is Dictionary:
			var tr_ref: Dictionary = x["text_ref"]
			var nm: Variant = s.rs.feature(str(x.get("id", ""))).get("name", {})
			md = RulesRefs.feature_text(s.rs.system, str(tr_ref.get("kind", "")), str(tr_ref.get("slug", "")),
				nm if nm is Dictionary else {"en": str(nm)}, Store.i(x.get("level", 0)))
		rows.append({"label": str(x.get("name", "")), "sub": I18n.t("Level %d") % Store.i(x.get("level", 0)) if Store.i(x.get("level", 0)) > 0 else "",
			"md": _text(md, bool(c["full"]))})
	return {"key": "features", "title": I18n.t("Class features"), "kind": "text", "rows": rows}


static func _traits(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var rows: Array = []
	for t: Variant in d.get("traits", []) if d.get("traits") is Array else []:
		if t is Dictionary:
			rows.append({"label": str((t as Dictionary).get("name", "")), "md": ""})
	return {"key": "traits", "title": I18n.t("Species traits"), "kind": "text", "rows": rows}


static func _feats(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var s: SheetSession = c["s"]
	var rows: Array = []
	for f: Variant in d.get("feats", []) if d.get("feats") is Array else []:
		if not (f is Dictionary):
			continue
		var md := RulesRefs.entry_md(s.rs.system, "feat", str((f as Dictionary).get("ref", ""))) if s.rs != null else ""
		rows.append({"label": str((f as Dictionary).get("name", "")), "md": _text(md, bool(c["full"]))})
	return {"key": "feats", "title": I18n.t("Feats"), "kind": "text", "rows": rows}


static func _equipment(c: Dictionary) -> Dictionary:
	var sh: Dictionary = c["sh"]
	var s: SheetSession = c["s"]
	var rows: Array = []
	for it: Variant in sh.get("items", []) if sh.get("items") is Array else []:
		if not (it is Dictionary):
			continue
		var x: Dictionary = it
		var name := str(x.get("name", ""))
		if name.is_empty():
			name = s.name_of("item", str(x.get("ref", "")))
		if Store.i(x.get("plus", 0)) > 0:
			name += " +%d" % Store.i(x["plus"])
		var marks := PackedStringArray()
		if bool(x.get("equipped", false)):
			marks.append(I18n.t("equipped"))
		if bool(x.get("attuned", false)):
			marks.append(I18n.t("attuned"))
		if not str(x.get("notes", "")).is_empty():
			marks.append(str(x["notes"]))
		var w := Store.f(x.get("weight", 0.0))
		if w <= 0.0 and s.rs != null:
			w = Store.f(RuleEffects.item_data(x, s.rs).get("weight", 0.0))
		rows.append({"cells": [name, str(maxi(0, Store.i(x.get("qty", 1), 1))), (SheetGearUI.weight_text(w, str(c["cid"]), true) if Measures.changes(str(c["cid"]), "weight", true) else PeopleUtil.num_text(w)) if w > 0.0 else "", ", ".join(marks)]})
	return {"key": "equipment", "title": I18n.t("Equipment"), "kind": "table",
		"cols": [I18n.t("Name"), I18n.t("Quantity##sheet"), I18n.t("Weight"), I18n.t("Notes")], "rows": rows}


static func _coins(c: Dictionary) -> Dictionary:
	var doc: Dictionary = c["doc"]
	var cid := str(c["cid"])
	var purses: Dictionary = doc.get("purses", {}) if doc.get("purses") is Dictionary else {}
	var purse: Dictionary = purses.get(cid, {}) if purses.get(cid) is Dictionary else {}
	var rows: Array = []
	for coin: Variant in CampaignMoney.coins(cid):
		if coin is Dictionary:
			rows.append({"label": CampaignMoney.short_of(coin), "value": str(Store.i(purse.get(str((coin as Dictionary).get("id", "")), 0)))})
	for cur: Dictionary in CampaignMoney.currencies_of(cid).slice(1):
		for coin: Dictionary in cur["coins"]:
			if Store.i(purse.get(str(coin["id"]), 0)) > 0:
				rows.append({"label": CampaignMoney.short_of(coin), "value": str(Store.i(purse[str(coin["id"])]))})
	for t: Dictionary in CampaignMoney.things(purse):
		rows.append({"label": str(t["name"]), "value": "×%d" % Store.i(t["qty"])})
	return {"key": "coins", "title": I18n.t("Coins"), "kind": "grid", "rows": rows}


static func _profs(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var s: SheetSession = c["s"]
	var pr: Dictionary = d.get("profs", {}) if d.get("profs") is Dictionary else {}
	var rows: Array = []
	for pair: Array in [["armor", "armor_cat", I18n.t("Armor")], ["weapons", "weapon_cat", I18n.t("Weapons")], ["tools", "tool", I18n.t("Tools")]]:
		var names := PackedStringArray()
		for k: Variant in pr.get(str(pair[0]), []) if pr.get(str(pair[0])) is Array else []:
			names.append(s.name_of(str(pair[1]), str(k)) if s.rs != null else str(k))
		if not names.is_empty():
			rows.append({"label": str(pair[2]), "md": ", ".join(names)})
	var langs := str((d.get("eff", {}) as Dictionary).get("languages_text", pr.get("languages_text", "")))
	if not langs.is_empty():
		rows.append({"label": I18n.t("Languages"), "md": langs})
	return {"key": "proficiencies", "title": I18n.t("Proficiencies"), "kind": "text", "rows": rows}


static func _personality(c: Dictionary) -> Dictionary:
	var sh: Dictionary = c["sh"]
	var txt: Dictionary = sh.get("text", {}) if sh.get("text") is Dictionary else {}
	var labels := {"appearance": I18n.t("Appearance##sheet"), "backstory": I18n.t("Backstory"), "personality": I18n.t("Personality"),
		"ideals": I18n.t("Ideals"), "bonds": I18n.t("Bonds"), "flaws": I18n.t("Flaws"), "allies": I18n.t("Allies & organizations"),
		"other": I18n.t("Other##sheet")}
	var rows: Array = []
	for k: String in TEXT_KEYS:
		var v := str(txt.get(k, "")).strip_edges()
		if not v.is_empty():
			rows.append({"label": str(labels[k]), "md": v})
	return {"key": "personality", "title": I18n.t("Appearance & personality"), "kind": "text", "rows": rows}


static func _notes(c: Dictionary) -> Dictionary:
	var notes := str((c["doc"] as Dictionary).get("notes", "")).strip_edges()
	if notes.is_empty():
		return {}
	return {"key": "notes", "title": I18n.t("Notes"), "kind": "text", "rows": [{"label": "", "md": notes}]}


static func _senses(c: Dictionary) -> Dictionary:
	var d: Dictionary = c["d"]
	var eff: Dictionary = d.get("eff", {})
	var rows: Array = []
	var dv := Store.i(eff.get("darkvision_ft", 0))
	if dv > 0:
		rows.append({"label": I18n.t("Darkvision"), "value": CampaignUnits.feet(str(c["cid"]), float(dv))})
	var senses: Dictionary = d.get("senses", {}) if d.get("senses") is Dictionary else {}
	for k: Variant in senses:
		if Store.i(senses[k]) > 0:
			rows.append({"label": (c["s"] as SheetSession).name_of("sense", str(k)), "value": CampaignUnits.feet(str(c["cid"]), float(Store.i(senses[k])))})
	return {"key": "senses", "title": I18n.t("Senses"), "kind": "grid", "rows": rows}

# ================================================================ helpers

## "Species · Class 5 (Subclass) · Background" from the flat names (the sheet's projection); empty parts are left out.
static func line(doc: Dictionary) -> String:
	var parts := PackedStringArray()
	var species := str(doc.get("species", "")).strip_edges()
	if not species.is_empty():
		parts.append(species)
	var cls := str(doc.get("class_name", "")).strip_edges()
	if not cls.is_empty():
		cls = cls if RegEx.create_from_string("\\d").search(cls) != null else "%s %d" % [cls, Store.i(doc.get("level", 1), 1)]
	var sub := str(doc.get("subclass", "")).strip_edges()
	if not sub.is_empty():
		cls = "%s (%s)" % [cls, sub] if not cls.is_empty() else sub
	if not cls.is_empty():
		parts.append(cls)
	var bg := str(doc.get("background", "")).strip_edges()
	if not bg.is_empty():
		parts.append(bg)
	return " · ".join(parts)


static func _roll(d: Dictionary, key: String, s: SheetSession) -> Dictionary:
	return SheetActions.roll_formula(d, key, s.name_of if s != null else Callable())


static func _with_roll(row: Dictionary, r: Dictionary) -> Dictionary:
	if bool(r.get("ok", false)):
		row["roll"] = r["formula"]
		row["roll_label"] = r["label"]
		if not str(r.get("mode", "")).is_empty():
			row["mode"] = r["mode"]
	return row


static func _text(md: String, full: bool) -> String:
	if md.strip_edges().is_empty():
		return ""
	return md.strip_edges() if full else TermLinker.first_paragraph(md)


static func _deviates(d: Dictionary, key: String) -> bool:
	var eff: Dictionary = d.get("eff", {})
	var r: Variant = SheetDoc.computed(d, key)
	return eff.has(key) and r != null and not SheetDoc.same(eff[key], r)


static func _keys_of(t: SheetTemplate, sid: String) -> Array:
	var out: Array = []
	var sec := t.section(sid) if t != null else {}
	for w: Variant in sec.get("widgets", []) if sec.get("widgets") is Array else []:
		if w is Dictionary:
			for k: Variant in WIDGET_KEYS.get(str((w as Dictionary).get("w", "")), []):
				if not (k in out):
					out.append(k)
	return out


static func _signed(v: int) -> String:
	return "%+d" % v
