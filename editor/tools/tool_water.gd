extends EdShapeTool
## Water (U): lakes, rivers, lava and swamps with a soft animated shore. Brush strokes (rivers),
## polygons, rectangles and ellipses; presets for water / deep sea / swamp / lava / acid / ice set
## the colours, flow speed and glow. Shapes stay editable (points, width, colours).

var _raw := Vector2.ZERO


func _init_tool() -> void:
	kind = "water"
	shape = "stroke"
	super._init_tool()


func action() -> String:
	return I18n.t("Paint water") if shape == "stroke" else I18n.t("Draw water")


func make_item(shape_kind: String, points: PackedVector2Array) -> Dictionary:
	var d := super.make_item(shape_kind, points)
	if shape_kind in ["rect", "ellipse"]:
		d["smooth"] = 0.0
	return d


## Apply a Model.WATER_PRESETS key to the template (and the selected water item).
func set_preset(key: String) -> void:
	if not Model.WATER_PRESETS.has(key):
		return
	var p: Dictionary = Model.WATER_PRESETS[key]
	var v := {"preset": key, "shallow": p["shallow"], "deep": p["deep"], "foam": p["foam"], "speed": p["flow"], "glow": p["glow"]}
	var it := edit_item()
	if not it.is_empty():
		ed.edit(I18n.t("Change water"), [{"kind": kind, "id": str(it["id"])}], func(d: Dictionary) -> void: d.merge(v, true))
	template.merge(v, true)
	_refresh_ui()


func on_key(e: InputEventKey, m: Dictionary) -> bool:
	if not mod(m, "cmd") and e.keycode in [KEY_BRACKETLEFT, KEY_BRACKETRIGHT] and (shape == "stroke" and ed.sel.is_empty()):
		var w := clampf(Store.f(template.get("width", 2.0), 2.0) + (0.25 if e.keycode == KEY_BRACKETRIGHT else -0.25), 0.25, 40.0)
		template["width"] = w
		_refresh_ui()
		redraw()
		return true
	return super.on_key(e, m)


func on_move(p: Vector2, m: Dictionary) -> void:
	_raw = p
	super.on_move(p, m)


func hint() -> String:
	if _id.is_empty() and edit_item().is_empty() and shape == "stroke":
		return I18n.t("Drag to paint water · [ ] brush width · ⌘click selects an existing water area")
	return super.hint()


func draw(ci: MapDrawNode) -> void:
	super.draw(ci)
	if shape == "stroke" and (not _id.is_empty() or edit_item().is_empty()):
		var r := Store.f(template.get("width", 2.0), 2.0) * cell() * 0.5
		var c := _raw
		ci.draw_arc(c, r, 0.0, TAU, 48, Color(0, 0, 0, 0.5), 3.0 * px(), true)
		ci.draw_arc(c, r, 0.0, TAU, 48, Color(Store.color(template.get("shallow", "#4fb3bf")), 0.95), 1.4 * px(), true)


func build_options(box: VBoxContainer) -> void:
	opt_shapes(box, [[I18n.t("Brush"), "stroke"], [I18n.t("Polygon"), "polygon"], [I18n.t("Rectangle"), "rect"], [I18n.t("Ellipse"), "ellipse"]])
	opt_head(box)
	opt_form(box, func(f: EdForm) -> void: EdForms.water(f, ed.layer_items(), false))
	opt_actions(box)
	opt_note(box, I18n.t("Animated water only redraws while it is on screen; the View menu can switch the animation off."))
