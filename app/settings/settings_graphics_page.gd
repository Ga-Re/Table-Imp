class_name SettingsGraphicsPage
extends SettingsPage
## Graphics & performance (GfxSettings, gfx/README.md): a profile and its single values, once for the main view and once
## for the player display, and below them what cannot differ between the two. Every row is built from GfxSettings.DEFS
## and filled again by sync(): several values have a second place (the display menu and the weather tab in Play, the
## Animation button of the quick bars), and both places always show the same.

var _rows: Array = []                    # a dictionary per row, see _part


func build() -> void:
	_rows = []
	add_child(_view_section(GfxSettings.MAIN, tr("Main view"), tr("Your map in the map editor, in the scene editor and in Play.")))
	add_child(_view_section(GfxSettings.TV, tr("Player display"), tr("The map your players see on the TV.")))
	add_child(_view_section(GfxSettings.APP, I18n.t("Behaviour##graphics"), tr("These count for both views.")))
	if not GfxSettings.bus().changed.is_connected(sync_later):
		GfxSettings.bus().changed.connect(sync_later)
		Play.tv_changed.connect(sync_later)         # another display was chosen: its own resolution
	sync()


## A view: its profile as pictures (where it has profiles), then the single values.
func _view_section(view: String, title: String, about: String) -> Control:
	var rows: Array = []
	if GfxSettings.TABLES.has(view):
		var items := GfxSettings.profiles(view).map(func(p: Array) -> Array: return [p[1], str(p[0]), SettingsArt.profile(str(p[1]))])
		var pics := SettingsKit.pictures(items, GfxSettings.profile(view), func(v: Variant) -> void:
			GfxSettings.set_profile(view, str(v))
			sync_later(), 112, 70)
		# "Custom" is what the values read as, not a choice
		(pics.get_meta("tiles")["custom"] as SettingsKit.Tile).disabled = true
		rows.append(_part({"view": view, "id": "profile"}, pics, SettingsKit.wide(I18n.t("Profile##graphics"), "-", pics, "-")))
	for id: String in GfxSettings.ids(view):
		var e := {"view": view, "id": id}
		var r: MarginContainer
		if GfxSettings.is_switch(view, id):
			r = SettingsKit.toggle(GfxSettings.label(view, id), "-", GfxSettings.flag(view, id), func(on: bool) -> void: GfxSettings.set_value(view, id, on), "-")
		else:
			r = SettingsKit.option(GfxSettings.label(view, id), "-", GfxSettings.choices(view, id), GfxSettings.choice_of(view, id), func(v: Variant) -> void:
				GfxSettings.set_value(view, id, v), "-")
		rows.append(_part(e, SettingsKit.control(r), r))
	return SettingsKit.section(title, rows, about)


## A row, folded away while the value changes nothing (GfxSettings.shown).
func _part(e: Dictionary, control: Control, row: Control) -> Control:
	var hint: Label = row.get_meta("hint")
	control.name = "Gfx_%s_%s" % [e["view"], e["id"]]
	hint.name = "GfxHint_%s_%s" % [e["view"], e["id"]]
	var fold := UI.collapsible(row, true)
	fold.name = "GfxRow_%s_%s" % [e["view"], e["id"]]
	e.merge({"control": control, "row": row, "fold": fold})
	_rows.append(e)
	return fold


## Every row shows what is in force now (no signal is sent, nothing is written).
func sync() -> void:
	super()
	for e: Dictionary in _rows:
		var view := str(e["view"])
		var id := str(e["id"])
		if id == "profile":
			var p := GfxSettings.profile(view)
			SettingsKit.choose(e["control"], p)
			(e["control"].get_meta("tiles")["custom"] as Control).visible = p == "custom"
			SettingsKit.explain(e["row"], GfxSettings.profile_hint(view, p))
			continue
		var fold: Collapsible = e["fold"]
		var shown := GfxSettings.shown(view, id)
		if fold.expanded != shown:
			fold.set_expanded(shown, is_visible_in_tree())
		if e["control"] is OptionButton:
			UI.option_set_items(e["control"], GfxSettings.choices(view, id), GfxSettings.choice_of(view, id))
		else:
			(e["control"] as BaseButton).set_pressed_no_signal(GfxSettings.flag(view, id))
		SettingsKit.explain(e["row"], GfxSettings.hint(view, id))
