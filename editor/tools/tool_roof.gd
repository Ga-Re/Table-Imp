extends EdShapeTool
## Roof (H): rectangular gable / hip roofs or flat polygon roofs over buildings. Players see a
## roof until it is hidden — by the GM, or automatically while a player token stands underneath.
## In the editor roofs can be made translucent (View menu) to work on what is below.

func _init_tool() -> void:
	kind = "roof"
	shape = "rect"
	super._init_tool()


func action() -> String:
	return I18n.t("Draw roof")


func make_item(shape_kind: String, points: PackedVector2Array) -> Dictionary:
	var d := super.make_item(shape_kind, points)
	if shape_kind == "polygon":
		d["style"] = "flat"      # gable / hip need a rectangle
	return d


func accept_asset(item: Dictionary) -> bool:
	if str(item.get("kind", "")) != "image" or not str(item.get("category", "")) in ["roof", "texture"]:
		return false
	var src := {"asset_id": str(item.get("id", ""))}
	var it := edit_item()
	if not it.is_empty():
		ed.edit(I18n.t("Change texture"), [{"kind": kind, "id": str(it["id"])}], func(d: Dictionary) -> void: d.merge(src, true))
	template.merge(src, true)
	_on_form_change("__merge")
	return true


## Roof over the selected floor shapes / buildings (their bounding outline, slightly larger).
func roof_selection(overhang_cells: float = 0.25) -> String:
	if iso_box("rect"):
		return _roof_selection_iso(overhang_cells)
	var r := Rect2()
	var first := true
	for s in ed.sel:
		if s["kind"] in ["shape", "path", "wall"]:
			var b := view.item_bounds(str(s["kind"]), str(s["id"]))
			r = b if first else r.merge(b)
			first = false
	if first or r.size.x < 2.0 or r.size.y < 2.0:
		App.toast(I18n.t("Select a floor shape or building first."), "warning")
		return ""
	r = r.grow(overhang_cells * cell())
	return add_shape("rect", PackedVector2Array([r.position, r.end]))


## iso-fix: on iso the roof over the selection is the floor box (along the diamonds) around the selected outlines.
func _roof_selection_iso(overhang_cells: float) -> String:
	var g: Dictionary = doc()["grid"]
	var r := Rect2()
	var first := true
	for s in ed.sel:
		if s["kind"] in ["shape", "path", "wall"]:
			var outline := EdOps.pts(ed.find("wall", str(s["id"]))) if s["kind"] == "wall" else view.item_outline(str(s["kind"]), str(s["id"]))
			for q in outline:
				var gq := MapGeo.to_ground(q, g)
				r = Rect2(gq, Vector2.ZERO) if first else r.expand(gq)
				first = false
	if first or r.size.x < 2.0 or r.size.y < 2.0:
		App.toast(I18n.t("Select a floor shape or building first."), "warning")
		return ""
	r = r.grow(overhang_cells * cell())
	return add_shape("polygon", MapGeo.from_ground_poly(MapGeo.rect_polygon(r), g))


func build_options(box: VBoxContainer) -> void:
	opt_shapes(box, [[I18n.t("Rectangle"), "rect"], [I18n.t("Polygon"), "polygon"]])
	opt_head(box)
	opt_form(box, func(f: EdForm) -> void: EdForms.roof(f, ed.layer_items(), false))
	opt_actions(box)
	opt_title(box, I18n.t("Editor view"))
	var see := UI.check(I18n.t("See through roofs while editing"), view.gm_roof_alpha < 0.99, func(on: bool) -> void: view.gm_roof_alpha = 0.25 if on else 1.0)
	box.add_child(see)
	box.add_child(UI.button(I18n.t("Roof over the selection"), "house", func() -> void: roof_selection(), "", I18n.t("Creates a roof over the selected floor shapes / building")))
	opt_note(box, I18n.t("Gable and hip roofs need a rectangle; polygons are flat roofs. Players never see through a visible roof."))
	if iso_box("rect"):   # iso-fix
		opt_note(box, I18n.t("Isometric grid: a rectangle follows the diamonds and becomes a flat roof (gable and hip roofs need a screen rectangle)."))
