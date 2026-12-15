extends EdShapeTool
## Floor (E): rectangles, polygons and ellipses filled with a tileable pattern texture (room
## floors, plazas, carpets). Textures are anchored in map
## space, so neighbouring shapes with the same settings join seamlessly. Rotation / scale /
## offset of the texture, tint, outline; corners are editable afterwards.

func _init_tool() -> void:
	kind = "shape"
	shape = "rect"
	super._init_tool()


func action() -> String:
	return I18n.t("Draw floor")


func accept_asset(item: Dictionary) -> bool:
	if str(item.get("kind", "")) != "image" or not str(item.get("category", "")) in ["pattern", "terrain", "texture"]:
		return false
	var src := {"asset_id": str(item.get("id", ""))}
	var it := edit_item()
	if not it.is_empty():
		ed.edit(I18n.t("Change texture"), [{"kind": kind, "id": str(it["id"])}], func(d: Dictionary) -> void: d.merge(src, true))
	template.merge(src, true)
	_on_form_change("__merge")
	return true


func build_options(box: VBoxContainer) -> void:
	opt_shapes(box, [[I18n.t("Rectangle"), "rect"], [I18n.t("Polygon"), "polygon"], [I18n.t("Ellipse"), "ellipse"]])
	opt_head(box)
	opt_form(box, func(f: EdForm) -> void: EdForms.shape(f, ed.layer_items(), false))
	opt_actions(box)
