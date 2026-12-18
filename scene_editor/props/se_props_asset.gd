class_name SePropsAsset
extends SePropsBase
## A SCENE asset selected (preview SeAuswahlAsset, "Lagerfeuer der Banditen"): "Scene asset – everything can be changed".
## The full forms of the map editor (EdForms) for a light, a sound source or an object (+ its light / sound when it is a
## composite with them: those are edited in the asset editor), the triggers that switch it, replace / duplicate /
## remove.


func build() -> void:
	var it := item()
	if it.is_empty():
		return
	var bl := UI.label(I18n.t("Scene asset – everything can be changed"), "")
	bl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var badge := UI.panel(UI.margin(UI.hbox([UI.icon_rect("sparkles", 14, AppTheme.SUCCESS), bl], 6), 0, 10, 6), "Inset")
	badge.name = "SceneAssetBadge"
	add_child(badge)
	note(self, I18n.t("It exists only in this scene. The map itself stays unchanged."))
	var f := form()
	add_child(f)
	match kind:
		"light":
			fold(f, I18n.t("Light##noun"))
			EdForms.light(f)
		"sound":
			fold(f, I18n.t("Sound##noun"))
			EdForms.sound(f)
		"object":
			fold(f, I18n.t("Object"))
			EdForms.object(f, ed.layer_items(["object"]))
			f.check(I18n.t("Hidden from the players (GM only)"), "gm_only")
			if MapAssets.kind(str(it.get("asset_id", ""))) == "composite":
				# per-scene light / sound of a composite are not supported: they come from the asset (asset editor)
				var aid := str(it.get("asset_id", ""))
				f.note(I18n.t("Lights and sounds of a composite asset are set in the asset editor."))
				var oa := UI.button(I18n.t("Open in the asset editor ↗"), "external-link", func() -> void:
					App.navigate("asset_editor", {"asset_id": aid}), "Flat")
				oa.name = "OpenAssetEditor"
				oa.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
				f.add(oa)
	f.end_fold()
	_triggers()
	var buttons: Array = []
	if kind == "object":
		var rep := UI.button(I18n.t("Replace …"), "image", func() -> void: ed.replace_image("object", id))
		rep.name = "ReplaceAsset"
		buttons.append(rep)
	buttons.append(duplicate_button())
	buttons.append(remove_button())
	actions(self, buttons)


## Triggers that switch this light / sound (or none: a hint to add one in the flow).
func _triggers() -> void:
	var hits: Array = []
	for t: Variant in ed.record().get("triggers", []):
		if not (t is Dictionary):
			continue
		for fx: Variant in (t as Dictionary).get("then", []):
			if fx is Dictionary and ((kind == "light" and str((fx as Dictionary).get("light_id", "")) == id) or (kind == "sound" and str((fx as Dictionary).get("map_sound_id", "")) == id)):
				hits.append(t)
				break
	if kind == "object":
		return
	if hits.is_empty():
		note(self, I18n.t("No trigger switches it yet – add one in the flow (A), e.g. “Combat ends → light off”."))
		var add := UI.button(I18n.t("+ Trigger in the flow"), "zap", add_trigger, "Chip",
			I18n.t("A new trigger in the flow that switches this – choose its condition there"))
		add.name = "AddTrigger"
		add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		add_child(add)
		return
	for t: Dictionary in hits:
		var b := UI.button(I18n.tf("Changes through the trigger “%s”", [str(t.get("name", ""))]), "zap", func() -> void: ed.set_tool("flow"), "Chip")
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		add_child(b)


## "+ Trigger in the flow": a new trigger ("By hand") whose effect switches this light (to the other state than at the
## start) or this sound source on — one undo step; the flow (A) opens with its card.
func add_trigger() -> String:
	var it := item()
	if it.is_empty() or not kind in ["light", "sound"]:
		return ""
	var t := SceneFlow.new_trigger(str(it.get("name", "")) if not str(it.get("name", "")).is_empty() else I18n.t("New trigger"), "manual")
	var fx := SceneFlow.new_effect(kind)
	if kind == "light":
		fx["light_id"] = id
		fx["on"] = not bool(it.get("enabled", true))
	else:
		fx["sound_id"] = ""
		fx["map_sound_id"] = id
	t["then"] = [fx]
	ed.edit_record(I18n.t("New trigger"), func(r: Dictionary) -> void:
		if not (r.get("triggers") is Array):
			r["triggers"] = []
		(r["triggers"] as Array).append(t))
	var tid := str(t["id"])
	ed.set_tool("flow")
	var fl := ed.get_tool("flow")
	if fl != null and fl.has_method("pick_trigger"):
		fl.call("pick_trigger", tid, true)
	return tid
