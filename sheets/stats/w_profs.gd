extends SheetWidget
## Equipment training and proficiencies (design 4.4 "profs"): armor training, weapons, tools and – 2024 – the weapon
## masteries, named by the rules data. Free mode: an extra text field per group for proficiencies the rules do not grant
## (sheet.profs_extra; comma separated).

const H := preload("res://sheets/stats/stat_kit.gd")
## [derived.profs key, rules name kind, English title, profs_extra key ("" = not editable)]
const GROUPS := [["armor", "armor_cat", "Armor training", "armor"], ["weapons", "weapon_cat", "Weapons", "weapons"],
	["weapon_items", "weapon", "", ""], ["tools", "tool", "Tools", "tools"], ["masteries", "weapon", "Weapon mastery", ""]]
const FALLBACK := {"light": "Light armor", "medium": "Medium armor", "heavy": "Heavy armor", "shield": "Shields",
	"simple": "Simple weapons", "martial": "Martial weapons"}

var _body: VBoxContainer


func _build() -> void:
	_body = UI.vbox([], 6)
	add_child(_body)


func refresh() -> void:
	if session == null or _body == null:
		return
	UI.clear(_body)
	var pr := H.dict(session.derived.get("profs"))
	var weapons_extra := PackedStringArray()
	for item: Variant in H.arr(pr.get("weapon_items")):
		weapons_extra.append(_name("weapon", str(item)))
	var any := false
	for g: Array in GROUPS:
		var key := str(g[0])
		if key == "weapon_items":
			continue
		if key == "masteries" and session.template != null and session.template.option("weapon_mastery", true) == false:
			continue
		var extra := _extra(str(g[3]))
		var names := PackedStringArray()
		for k: Variant in H.arr(pr.get(key)):
			if str(k) in extra:
				continue
			names.append(_name(str(g[1]), str(k)))
		if key == "weapons":
			names.append_array(weapons_extra)
		var title := I18n.t(str(g[2]))
		var editable_group := H.free_edit(self) and not str(g[3]).is_empty()
		if names.is_empty() and not editable_group:
			continue
		any = true
		var row := UI.vbox([UI.label(title, "Small")], 2)
		row.name = "Group_" + key
		if not names.is_empty():
			var l := UI.paragraph(", ".join(names))
			l.name = "Granted"
			row.add_child(l)
		if editable_group:
			var e := H.line(", ".join(extra), I18n.t("More, separated by commas"), _commit.bind(str(g[3])))
			e.name = "Extra"
			e.tooltip_text = I18n.t("Proficiencies the rules do not grant (free sheet)")
			row.add_child(e)
		_body.add_child(row)
	if not any:
		_body.add_child(UI.muted(I18n.t("No equipment training."), true))


func _name(kind: String, slug: String) -> String:
	if session.rs != null:
		return session.name_of(kind, slug)
	if FALLBACK.has(slug):
		return I18n.t(str(FALLBACK[slug]))
	return slug


## The free-text extras of a group (profs_extra.<key>; entries may be {key, origin}).
func _extra(key: String) -> PackedStringArray:
	var out := PackedStringArray()
	if key.is_empty():
		return out
	for e: Variant in H.arr(SheetDoc.dig(session.doc, ["sheet", "profs_extra", key])):
		var k := str((e as Dictionary).get("key", "")) if e is Dictionary else str(e)
		if not k.strip_edges().is_empty():
			out.append(k.strip_edges())
	return out


func _commit(text: String, key: String) -> void:
	var list: Array = []
	for part: String in text.split(",", false):
		var t := part.strip_edges()
		if not t.is_empty() and not (t in list):
			list.append(t)
	H.report(session.set_value("sheet.profs_extra." + key, list))
