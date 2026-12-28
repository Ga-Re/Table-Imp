class_name SettingsRulesPage
extends SettingsPage
## Rules & sources: linked terms (TermLinker) and where rules, assets and packages come from.


func build() -> void:
	var notes := setting_toggle(tr("Also in notes, wiki and scenes"), "", TermLinker.SETTING_NOTES, true)
	var notes_box := SettingsKit.control(notes) as CheckButton
	notes_box.name = "TermLinksNotes"
	var enable := func() -> void: notes_box.disabled = not bool(App.get_setting(TermLinker.SETTING, true))
	enable.call()
	_live.append(enable)
	var pics := live_pictures([[true, tr("Marked"), SettingsArt.terms(true)], [false, tr("Plain text"), SettingsArt.terms(false)]],
		func() -> Variant: return bool(App.get_setting(TermLinker.SETTING, true)), func(v: Variant) -> void:
			App.set_setting(TermLinker.SETTING, bool(v))
			enable.call())
	pics.name = "TermLinks"
	add_child(SettingsKit.section(tr("Linked terms"), [
		SettingsKit.wide(tr("Terms of the rules in texts"), tr("Point at a marked term for a short explanation."), pics,
			tr("Rules, conditions, spells, monsters, items, damage types and weapon masteries of your compendium sources are marked in texts (compendium, Play, character sheets). Point at one for a short explanation; “Pin” keeps it open, “Open” shows the entry.")
			+ " " + tr("Texts already open show the change when they are shown again.")),
		notes,
	]))
	add_child(SettingsKit.section(tr("Sources"), [
		link(tr("Compendium sources"), tr("Which rule sources are loaded (e.g. SRD 5.2.1) and their update"), "compendium", {"tab": "sources"}),
		link(tr("Marketplace sources"), tr("Asset shops and feeds, downloads folder and logins"), "market", {"tab": "sources"}),
	]))
