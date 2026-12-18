class_name SePropsMulti
extends SePropsBase
## Several items selected: what they are, then for the scene's own figures: assign a group, hide / show at the start;
## remove the scene's own items. Map items in the selection stay as they are (counted separately).


func _own() -> Array:
	return ed.sel.filter(func(s: Dictionary) -> bool: return not ed.is_map_item(str(s["kind"]), str(s["id"])))


func build() -> void:
	var own := _own()
	var counts := {}
	for s in ed.sel:
		counts[s["kind"]] = int(counts.get(s["kind"], 0)) + 1
	var parts: PackedStringArray = []
	for k: String in counts:
		parts.append(EdOps.count_label(int(counts[k]), k))
	var l := UI.label(", ".join(parts), "")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(l)
	var fixed := ed.sel.size() - own.size()
	if fixed > 0:
		note(self, I18n.tf("%d of them belong to the map: they stay as they are.", [fixed]))
	var toks: Array = own.filter(func(s: Dictionary) -> bool: return str(s["kind"]) == "token")
	if not toks.is_empty():
		var items: Array = [[I18n.t("— no group —"), ""]]
		for g: Variant in ed.record().get("groups", []):
			if g is Dictionary:
				items.append([str((g as Dictionary).get("name", "")), str((g as Dictionary).get("id", ""))])
		var o := UI.option(items, null, func(v: Variant) -> void:
			ed.figures.set_group(toks.map(func(s: Dictionary) -> String: return str(s["id"])), str(v)))   # P4: encounter follows
		o.name = "AssignGroup"
		o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		o.select(-1)
		o.fit_to_longest_item = false
		o.clip_text = true
		o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		# the label above the choice: "Group of 12 figures" next to it would widen the panel (smallest window)
		var gl := UI.label(I18n.tf("Group of %d figures", [toks.size()]), "Small")
		gl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		gl.add_theme_color_override("font_color", AppTheme.MUTED)
		add_child(UI.vbox([gl, o], 2))
		var hide := UI.button(I18n.t("Hidden at the start##scene"), "eye-off", func() -> void:
			ed.edit(I18n.t("Hide"), toks, func(d: Dictionary) -> void: d["hidden"] = true))
		hide.name = "HideAll"
		var show := UI.button(I18n.t("Visible at the start"), "eye", func() -> void:
			ed.edit(I18n.t("Show"), toks, func(d: Dictionary) -> void: d["hidden"] = false))
		show.name = "ShowAll"
		add_child(UI.flow([hide, show], 6))
	var rm := UI.button(I18n.tf("Remove %d from the scene", [own.size()]), "trash-2", func() -> void: ed.remove_items(I18n.t("Remove from the scene"), own.duplicate()), "Danger")
	rm.name = "RemoveSelected"
	rm.disabled = own.is_empty()
	var dup := UI.button(I18n.t("Duplicate"), "copy", func() -> void: ed.duplicate_selection(), "", "⌘D")
	dup.disabled = own.is_empty()
	actions(self, [dup, rm])
