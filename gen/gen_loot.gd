class_name GenLoot
extends VBoxContainer
## "Roll loot" after an encounter (gengap, wave 8): treasure for a list of defeated creatures, rolled by
## GenEngine.treasure({groups}) — individual treasure per creature at its own challenge tier, or one hoard at
## the tier of the strongest creature. Re-roll (whole / per field, locks), copy, save as note, add to scene.
##
##   GenLoot.open(owner, groups, {campaign_id, scene_id, mode}) -> AcceptDialog
##   groups: EncounterGen groups / Model.encounter_entry() dicts / [{name, cr, count}]

signal result_changed(result: Dictionary)

var result: Dictionary = {}
var _groups: Array = []
var _opts: Dictionary = {}
var _mode: OptionButton
var _card: GenCard


func _init() -> void:
	add_theme_constant_override("separation", UI.s(10))


## groups: see class doc. opts: campaign_id (notes), scene_id (Add to scene goes there), mode individual|hoard.
func setup(groups: Array, opts: Dictionary = {}) -> void:
	_groups = groups.duplicate(true)
	_opts = opts.duplicate()
	UI.clear(self)
	var mode := str(opts.get("mode", App.get_setting("gen_loot_mode", "individual")))
	_mode = UI.option([[I18n.t("Individual treasure (each creature)"), "individual"], [I18n.t("Treasure hoard"), "hoard"]], mode,
		func(v: Variant) -> void:
			App.set_setting("gen_loot_mode", str(v))
			roll())
	_mode.fit_to_longest_item = false
	_mode.clip_text = true
	_mode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var re := UI.button(I18n.t("Re-roll"), "refresh-cw", func() -> void:
		if not result.is_empty():
			_show(GenEngine.reroll(result)), "", I18n.t("New values for every field that is not locked"))
	add_child(UI.hbox([UI.label(I18n.t("Kind##treasure"), "Muted"), _mode, re], 8))
	_card = GenCard.new()
	_card.reroll_field.connect(func(key: String) -> void:
		if not result.is_empty():
			_show(GenEngine.reroll(result, key)))
	_card.lock_changed.connect(func(key: String, on: bool) -> void:
		if not result.is_empty():
			GenEngine.set_locked(result, key, on)
			_card.show_result(result))
	var sc := UI.scroll(_card)
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.custom_minimum_size.y = UI.s(300)
	add_child(sc)
	var copy := UI.button(I18n.t("Copy"), "copy", func() -> void: GenActions.copy(result), "Flat", I18n.t("Copy as Markdown"))
	var save := UI.button(I18n.t("Save as note"), "notebook-pen", func() -> void:
		GenActions.save_note(result, str(_opts.get("campaign_id", GenActions.default_campaign()))), "Flat")
	var scene := UI.button(I18n.t("Add to scene"), "drama", _add_to_scene, "Flat",
		I18n.t("Adds the result as a note to the scene running in Play, or to a scene you choose"))
	add_child(UI.flow([copy, save, scene], 6))
	add_child(UI.muted(I18n.t("Individual treasure is rolled per creature at its own challenge rating; a hoard uses the strongest creature's. The treasure tables are this app's own; coin and magic item values follow SRD 5.2.1."), true))
	roll()


## Rolls new loot with the current mode.
func roll() -> void:
	if _groups.is_empty():
		return
	_show(GenEngine.treasure({"groups": _groups, "mode": str(UI.option_value(_mode)), "magic_source": str(_opts.get("magic_source", "auto"))}))


func _show(r: Dictionary) -> void:
	result = r
	if _card != null:
		_card.show_result(r)
	result_changed.emit(r)


func _add_to_scene() -> void:
	if result.is_empty():
		return
	var sid := str(_opts.get("scene_id", ""))
	var sc: Dictionary = Campaigns.find_scene(sid) if not sid.is_empty() else {}
	if not sc.is_empty():
		var n := GenEngine.add_to_scene(result, sc)
		if n.is_empty():
			App.toast(I18n.t("Could not save the note."), "error")
		else:
			App.toast(I18n.t("Added to the scene “%s” as a note.") % str(sc.get("title", "")), "success")
		return
	GenActions.add_to_scene(self, result)


## Opens the loot roller as a dialog.
static func open(owner: Node, groups: Array, opts: Dictionary = {}) -> AcceptDialog:
	var panel := GenLoot.new()
	panel.custom_minimum_size = UI.sv(560, 440)
	var dlg := UI.dialog(owner, I18n.t("Roll loot"), panel, Callable(), I18n.t("Done"), 600, 0)
	panel.setup(groups, opts)
	return dlg
