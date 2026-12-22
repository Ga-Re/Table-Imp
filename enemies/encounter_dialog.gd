class_name EncounterDialog
extends RefCounted
## Modal random encounter generator for other modules (campaign scene editor, play view):
##
##   EncounterDialog.open(self, {campaign_id = cid, scene_id = sid}, func(entries: Array[Dictionary]) -> void:
##       scene["encounter"].append_array(entries))
##
## opts: campaign_id, scene_id, party_level, party_size (all optional; the party comes from the
## campaign's active characters when it has some). on_done receives Model.encounter_entry()
## dictionaries. An encounter is generated right away; the dialog's OK button is "Add to encounter".


static func open(owner: Node, opts: Dictionary, on_done: Callable) -> AcceptDialog:
	var panel := EncounterPanel.new()
	panel.show_scene_actions = false
	panel.custom_minimum_size = UI.sv(860, 520)
	panel.setup(opts)
	var dlg := UI.dialog(owner, I18n.t("Random encounter"), panel, func() -> void:
		var list := panel.entries()
		if not list.is_empty() and on_done.is_valid():
			on_done.call(list), I18n.t("Add to encounter"), 900, 600)
	var ok := dlg.get_ok_button()
	var sync := func() -> void:
		if is_instance_valid(ok):
			ok.disabled = panel.entries().is_empty()
	panel.result_changed.connect(sync)
	panel.enemy_activated.connect(func(ref: String) -> void:
		if ref.is_empty():
			return
		dlg.hide()
		dlg.queue_free()
		# bestiary merge (December 2026): monsters and own enemies live in the Compendium's Monster area
		App.navigate("compendium", {"type": "monster", "ref": ref}))
	panel.generate()
	sync.call()
	return dlg
