class_name SheetWidgets
extends RefCounted
## Widget factory (design 5.2). The widgets live in HIGHER layers (sheets/stats P9, sheets/gear P10, sheets/rest P12), so
## their scripts are loaded BY PATH from the const map below – one of the documented path lookups of design 7.0. A widget
## whose script is missing (or that is not a SheetWidget) renders the placeholder "(widget missing)".

## w -> script path (every widget of the template whitelist, SheetTemplate.WIDGETS).
const PATHS := {
	"identity": "res://sheets/stats/w_identity.gd", "ability_block": "res://sheets/stats/w_ability_block.gd",
	"skills": "res://sheets/stats/w_skills.gd", "combat_strip": "res://sheets/stats/w_combat_strip.gd",
	"hp": "res://sheets/stats/w_hp.gd", "hit_dice": "res://sheets/stats/w_hit_dice.gd", "death_saves": "res://sheets/stats/w_death_saves.gd",
	"inspiration": "res://sheets/stats/w_inspiration.gd", "conditions": "res://sheets/stats/w_conditions.gd",
	"senses_light": "res://sheets/stats/w_senses_light.gd", "campaigns": "res://sheets/stats/w_campaigns.gd",
	"languages": "res://sheets/stats/w_languages.gd", "profs": "res://sheets/stats/w_profs.gd", "alignment": "res://sheets/stats/w_alignment.gd",
	"coins": "res://sheets/stats/w_coins.gd", "supplies": "res://sheets/stats/w_supplies.gd", "text": "res://sheets/stats/w_text.gd",
	"notes": "res://sheets/stats/w_notes.gd", "stat": "res://sheets/stats/w_stat.gd", "custom_fields": "res://sheets/stats/w_custom_fields.gd",
	"attacks": "res://sheets/gear/w_attacks.gd", "spellcasting": "res://sheets/gear/w_spellcasting.gd",
	"spell_slots": "res://sheets/gear/w_spell_slots.gd", "spell_list": "res://sheets/gear/w_spell_list.gd",
	"features": "res://sheets/gear/w_features.gd", "traits": "res://sheets/gear/w_traits.gd", "feats": "res://sheets/gear/w_feats.gd",
	"equipment": "res://sheets/gear/w_equipment.gd", "attunement": "res://sheets/gear/w_attunement.gd",
	"resources": "res://sheets/gear/w_resources.gd", "actions": "res://sheets/gear/w_actions.gd",
	"rests": "res://sheets/rest/w_rests.gd",
}

## Display name of a widget (English key; title_of() translates): used where a bare widget stands for a section, e.g. the
## folded sections of the table view ("<w>_only").
const TITLES := {
	"identity": "Character", "ability_block": "Ability scores##sheet", "skills": "Skills", "combat_strip": "Combat",
	"hp": "Hit points", "hit_dice": "Hit dice", "death_saves": "Death saves", "inspiration": "Inspiration", "conditions": "Conditions",
	"senses_light": "Senses", "campaigns": "Campaigns", "languages": "Languages", "profs": "Proficiencies", "alignment": "Alignment",
	"coins": "Coins", "supplies": "Supplies", "notes": "Notes", "custom_fields": "Own fields", "attacks": "Attacks##sheet",
	"spellcasting": "Spellcasting", "spell_slots": "Spell slots", "spell_list": "Spells", "features": "Class features",
	"traits": "Species traits", "feats": "Feats", "equipment": "Equipment", "attunement": "Attunement", "resources": "Resources##sheet",
	"actions": "Actions", "rests": "Rests",
}

static var _scripts: Dictionary = {}     # path -> GDScript (or null: missing)


## The translated display name of a widget ("" for an unknown w).
static func title_of(w: String) -> String:
	return I18n.t(str(TITLES[w])) if TITLES.has(w) else ""


## Script path of a widget ("" for an unknown w).
static func path_of(w: String) -> String:
	return str(PATHS.get(w, ""))


## Is the widget's script there?
static func available(w: String) -> bool:
	return _script(path_of(w)) != null


## A ready widget (setup done) or the placeholder. params = the template node ({w, …}).
static func make(w: String, params: Dictionary, session: SheetSession, place: String = "edit") -> SheetWidget:
	return make_from(path_of(w), w, params, session, place)


## Same with an explicit script path (tests, future extension points).
static func make_from(path: String, w: String, params: Dictionary, session: SheetSession, place: String = "edit") -> SheetWidget:
	var sc := _script(path)
	if sc != null:
		var o: Variant = sc.new()
		if o is SheetWidget:
			var wd: SheetWidget = o
			wd.name = "W_" + w
			wd.set_meta("sheet_w", w)
			return wd.setup(session, params, place)
		if o is Node:
			(o as Node).free()
		push_warning("SheetWidgets: %s is not a SheetWidget" % path)
	return placeholder(w, params, session, place)


## The "(widget missing)" placeholder (also a SheetWidget, so views treat it like any other).
static func placeholder(w: String, params: Dictionary, session: SheetSession, place: String = "edit") -> SheetWidget:
	var ph := Missing.new()
	ph.name = "Missing_" + w
	ph.set_meta("sheet_w", w)
	ph.set_meta("sheet_missing", true)
	ph.w = w
	return ph.setup(session, params, place)


## Forget the loaded scripts (after files appeared, tests).
static func reset() -> void:
	_scripts.clear()


static func _script(path: String) -> GDScript:
	if path.is_empty():
		return null
	if _scripts.has(path):
		return _scripts[path]
	var sc: GDScript = null
	if ResourceLoader.exists(path):
		var r: Variant = load(path)
		if r is GDScript and (r as GDScript).can_instantiate():
			sc = r
	if sc != null:
		_scripts[path] = sc
	return sc


## Placeholder widget.
class Missing extends SheetWidget:
	var w := ""

	func _build() -> void:
		var l := UI.muted(I18n.t("(widget missing)"))
		l.tooltip_text = w
		add_child(l)
