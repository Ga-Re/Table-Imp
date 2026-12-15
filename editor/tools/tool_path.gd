extends EdShapeTool
## Path (A): textured strips along a smooth curve — roads, rivers beds, fences, hedges, visible
## wall art. Click to set control points (the curve passes
## through them), or press and drag to draw freehand. Enter / double click / right click
## finishes, a click on the first point closes the loop. Afterwards the points can be moved,
## inserted (double click on the path) and deleted (⌥click). Textures come from the library
## categories "path" / "wall" plus the built-in ones; a path can also block like a wall or be
## turned into a real wall.

func _init_tool() -> void:
	kind = "path"
	shape = "path"
	super._init_tool()


func action() -> String:
	return I18n.t("Draw path")


func accept_asset(item: Dictionary) -> bool:
	if str(item.get("kind", "")) != "image" or not str(item.get("category", "")) in ["path", "wall"]:
		return false
	_apply_texture({"asset_id": str(item.get("id", ""))})
	return true


func _apply_texture(src: Dictionary) -> void:
	var it := edit_item()
	if not it.is_empty():
		ed.edit(I18n.t("Change texture"), [{"kind": kind, "id": str(it["id"])}], func(d: Dictionary) -> void: d.merge(src, true))
	template.merge(src, true)
	_on_form_change("__merge")


## Add a real wall (doc.walls) that follows the selected path. Returns the wall id.
func make_wall(preset: String = "solid") -> String:
	var it := edit_item()
	var p := MapItems.points(it)
	if p.size() < 2:
		return ""
	var w := MapBuild.curve_wall(p, bool(it.get("closed", false)), Store.f(it.get("smooth", 0.5), 0.5), preset)
	w["group"] = str(it.get("group", ""))
	ed.add_items(I18n.t("Create wall along path"), [{"kind": "wall", "item": w}], false)
	App.toast(I18n.t("Wall created along the path."), "success")
	return str(w["id"])


func build_options(box: VBoxContainer) -> void:
	opt_head(box)
	opt_form(box, func(f: EdForm) -> void: EdForms.path(f, ed.layer_items(), false))
	opt_actions(box, [UI.button(I18n.t("Create wall along path"), "brick-wall", func() -> void: make_wall(), "", I18n.t("Adds a normal wall that follows the curve (editable with the wall tool)"))])
	opt_note(box, I18n.t("Width 0 uses the natural width of the texture. Library images of the categories “Path” and “Wall” appear in the palette."))
