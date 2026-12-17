extends SheetWidget
## The combat strip (design 4.4 "combat_strip"): tiles for armor class, shield, initiative (rolls), speed, size, passive
## Perception, proficiency bonus and inspiration – params.show picks and orders them. Rules helper on: values with the
## parts tooltip; free mode: SpinBoxes (own values, "↺" back to the rule value) and deviation markers.

const H := preload("res://sheets/stats/stat_kit.gd")
const ALL: Array[String] = ["ac", "shield", "init", "speed", "size", "passive", "pb"]

var _flow: HFlowContainer


func _build() -> void:
	_flow = UI.flow([], 8)
	_flow.name = "Strip"
	add_child(_flow)


func refresh() -> void:
	if session == null or _flow == null:
		return
	UI.clear(_flow)
	var wanted: Array = params.get("show") if params.get("show") is Array else ALL
	for k: Variant in wanted:
		var t := _tile(str(k))
		if t != null:
			t.name = "Tile_" + str(k)
			_flow.add_child(t)


func _tile(k: String) -> Control:
	var d := session.derived
	match k:
		"ac":
			var ac := H.dict(d.get("ac"))
			return H.tile(I18n.t("Armor class"), H.value_field(self, "ac", I18n.t("Armor class"), ac.get("parts"), {"min": 0, "max": 40, "big": true}))
		"shield":
			var b := _shield_bonus()
			var l := UI.label(H.signed(b) if b != 0 else "—", "H2")
			return H.tile(I18n.t("Shield"), l, I18n.t("Equipped shield") if b != 0 else I18n.t("No shield equipped"))
		"init":
			var v := H.eff_int(session, "init")
			var tip := H.parts_text(session, I18n.t("Initiative"), v, H.dict(d.get("init")).get("parts"))
			var row := UI.hbox([H.roll_button(self, "init", H.signed(v), tip)], 4)
			if H.free_edit(self):
				row.add_child(H.value_field(self, "init", I18n.t("Initiative"), H.dict(d.get("init")).get("parts"), {"min": -10, "max": 30, "width": 66}))
			else:
				var m := H.marker(self, "init")
				if m != null:
					row.add_child(m)
			return H.tile(I18n.t("Initiative"), row)
		"speed":
			var title := _label("speed", I18n.t("Speed##sheet"))
			var shown := func(v: Variant) -> String: return CampaignUnits.feet(session.campaign_id(), Store.f(v))
			return H.tile(title, H.value_field(self, "speed", title, H.dict(d.get("speed")).get("parts"),
				{"min": 0, "max": 300, "step": 5, "suffix": " ft", "big": true, "shown": shown, "tip": _speed_tip()}))
		"size":
			return H.tile(I18n.t("Size"), _size())
		"passive":
			var title := I18n.t("Passive Perception")
			return H.tile(title, H.value_field(self, "passive_perception", title, [], {"min": 0, "max": 50, "big": true,
				"tip": _passive_tip()}))
		"pb":
			return H.tile(I18n.t("Proficiency bonus"), H.value_field(self, "pb", I18n.t("Proficiency bonus"), [],
				{"min": 0, "max": 10, "big": true, "shown": func(v: Variant) -> String: return H.signed(Store.i(v))}))
		"inspiration":
			var on := bool(SheetDoc.dig(session.doc, ["sheet", "inspiration"]))
			var t := _label("inspiration", I18n.t("Heroic Inspiration"))
			var c := UI.check("", on, func(v: bool) -> void: H.report(session.act("set_inspiration", {"on": v})))
			c.disabled = not editable()
			c.tooltip_text = t
			return H.tile(t, c)
	return null


func _label(key: String, fallback: String) -> String:
	return session.template.label(key, fallback) if session.template != null else fallback


## AC bonus of an equipped shield (0 = none).
func _shield_bonus() -> int:
	for p: Variant in H.arr(SheetDoc.dig(session.derived, ["ac", "parts"])):
		if not (p is Dictionary):
			continue
		var src := str((p as Dictionary).get("src", ""))
		if src.begins_with("item:") and session.rs != null and str(session.rs.armor(src.trim_prefix("item:")).get("cat", "")) == "shield":
			return Store.i((p as Dictionary).get("v", 0))
		if src == "shield":
			return Store.i((p as Dictionary).get("v", 0))
	if session.rs == null:
		return 0
	for it: Variant in H.arr(SheetDoc.dig(session.doc, ["sheet", "items"])):
		if it is Dictionary and bool((it as Dictionary).get("equipped", false)):
			var a := CharCalc.armor_of(it, session.rs)
			if str(a.get("cat", "")) == "shield":
				return Store.i(a.get("bonus", 2), 2)
	return 0


func _speed_tip() -> String:
	var sp := H.dict(session.derived.get("speed"))
	var cid := session.campaign_id()
	var lines := PackedStringArray()
	for mode: String in ["climb", "swim", "fly", "burrow"]:
		var v := Store.i(sp.get(mode, 0))
		if v > 0:
			lines.append("%s: %s" % [_mode_name(mode), CampaignUnits.feet(cid, float(v))])
	var ex := H.dict(session.derived.get("exhaustion"))
	if Store.i(ex.get("speed", 0)) != 0:
		lines.append(I18n.t("Exhaustion: speed %s") % CampaignUnits.feet(cid, float(Store.i(ex["speed"]))))
	return "\n".join(lines)


func _mode_name(mode: String) -> String:
	match mode:
		"climb":
			return I18n.t("Climb")
		"swim":
			return I18n.t("Swim")
		"fly":
			return I18n.t("Fly")
		"burrow":
			return I18n.t("Burrow")
	return mode


func _passive_tip() -> String:
	var p := H.dict(session.derived.get("passive"))
	return "%s %s · %s %s" % [H.skill_name(session, "insight"), H.fmt(p.get("insight")), H.skill_name(session, "investigation"),
		H.fmt(p.get("investigation"))]


func _size() -> Control:
	var cur := str(H.eff(session, "size")) if H.eff(session, "size") != null else ""
	if H.free_edit(self):
		var items: Array = [["—", ""]]
		for k: String in H.SIZES:
			items.append([H.size_name(session, k), k])
		var o := UI.option(items, cur, func(v: Variant) -> void:
			H.report(session.set_value("size", H.text_or_null(str(v)))))
		o.name = "SizeOption"
		var row := UI.hbox([o], 4)
		var m := H.marker(self, "size")
		if m != null:
			row.add_child(m)
		return row
	var l := UI.label(H.size_name(session, cur) if not cur.is_empty() else "—", "H3")
	var r2 := UI.hbox([l], 4)
	var m2 := H.marker(self, "size")
	if m2 != null:
		r2.add_child(m2)
	return r2
