class_name GenSetPicker
extends HBoxContainer
## The selection of lists that is in use (GenLists.sets) as a dropdown; with `manage` also a new one, renaming, deleting and
## making it the one this world starts with.

var _opt: OptionButton
var _more: Button


func setup(manage := false) -> GenSetPicker:
	add_theme_constant_override("separation", UI.s(4))
	_opt = UI.option([], null, func(v: Variant) -> void: GenLists.choose(str(v)))
	_opt.name = "SetOption"
	_opt.fit_to_longest_item = false
	_opt.clip_text = true
	_opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_opt.custom_minimum_size.x = UI.s(120)
	_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_opt.tooltip_text = I18n.t("Which lists the generators use. Each world can have its own selection.")
	add_child(_opt)
	if manage:
		add_child(UI.icon_button("plus", I18n.t("New selection …"), ask_new))
		_more = UI.icon_button("ellipsis", I18n.t("More"), _menu)
		add_child(_more)
	GenLists.hub().changed.connect(_fill)
	WorldContext.bus().changed.connect(_fill)
	visibility_changed.connect(_fill)
	_fill()
	return self


func _fill() -> void:
	if is_inside_tree() and not is_visible_in_tree():
		return
	var start := GenLists.preset()
	UI.option_set_items(_opt, GenLists.sets().map(func(s: Dictionary) -> Array: return [str(s["name"]) + ("  ·  " + I18n.t("preset##selection") if s["id"] == start and GenLists.sets().size() > 1 else ""), s["id"]]), GenLists.active())


func ask_new() -> void:
	UI.prompt(self, I18n.t("New selection"), I18n.t("It starts like the one in use. Then switch the lists on and off."), I18n.t("My selection"), func(t: String) -> void:
		if not t.strip_edges().is_empty():
			GenLists.choose(GenLists.create_set(t.strip_edges())))


func _menu() -> void:
	var id := GenLists.active()
	var own := GenLists.sets().any(func(s: Dictionary) -> bool: return s["id"] == id and s["from"] == "own")
	var wid := WorldPrefs.world_in_use()
	var items: Array = []
	if not wid.is_empty():
		items.append([I18n.t("This world starts with it"), "globe", func() -> void: GenLists.set_preset(wid, id), GenLists.preset(wid) == id])
	items.append([I18n.t("Rename …"), "pencil", func() -> void:
		UI.prompt(self, I18n.t("Rename the selection"), I18n.t("Name"), GenLists.set_name_of(id), func(t: String) -> void:
			if not t.strip_edges().is_empty():
				GenLists.rename_set(id, t.strip_edges())), {"disabled": not own}])
	items.append([I18n.t("Delete"), "trash-2", func() -> void:
		var title := GenLists.set_name_of(id)
		var back := GenLists.snapshot()
		GenLists.remove_set(id)
		App.offer(I18n.t("Selection “%s” deleted. The lists stay.") % title, I18n.t("Undo"), func() -> void:
			GenLists.put_back(back)
			GenLists.choose(id)), {"disabled": not own}])
	UI.context_menu(self, items)
