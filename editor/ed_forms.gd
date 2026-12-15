class_name EdForms
extends RefCounted
## Property rows per item kind, shared by the tool option panels (template or selected item)
## and the inspector (selection, with undo).

## Option tables: English source labels, translated at display with EdOps.tr_items().
const ANIM_ITEMS := [["None", "none"], ["Torch", "torch"], ["Flicker", "flicker"], ["Pulse", "pulse"], ["Candle", "candle"], ["Magic", "magic"], ["Lightning", "lightning"]]
const TRIGGER_ITEMS := [["Within earshot", "proximity"], ["Always", "always"], ["Manual", "manual"]]
const TOKEN_KINDS := [["Player character", "pc"], ["Party marker", "marker"], ["NPC", "npc"], ["Enemy", "monster"]]
const DISPOSITIONS := [["Friendly", "friendly"], ["Neutral", "neutral"], ["Hostile", "hostile"]]
const DRAW_KINDS := [["Freehand", "freehand"], ["Line", "line"], ["Rectangle", "rect"], ["Ellipse", "ellipse"], ["Polygon", "polygon"], ["Text", "text"]]
const NOTE_ICONS := [["Pin", "map-pin"], ["Info", "info"], ["Warning", "triangle-alert"], ["Treasure", "key"], ["Combat##icon", "swords"], ["Trap", "skull"], ["Secret", "eye"], ["Conversation", "message-square"]]


static func light(f: EdForm, with_name: bool = true) -> void:
	if with_name:
		f.text(I18n.t("Name"), "name", "optional")
	f.spin(I18n.t("Bright"), "bright", 0.0, 200.0, 0.5, I18n.t(" cells")).tooltip_text = I18n.t("Radius of the bright light")
	f.spin(I18n.t("Dim##light"), "dim", 0.0, 200.0, 0.5, I18n.t(" cells")).tooltip_text = I18n.t("Outer radius (dim light)")
	f.color(I18n.t("Colour"), "color")
	f.slider(I18n.t("Intensity"), "intensity", 0.0, 3.0, 0.05)
	f.slider(I18n.t("Cone angle"), "angle", 10.0, 360.0, 5.0)
	f.slider(I18n.t("Direction"), "rotation", -180.0, 180.0, 5.0)
	f.option(I18n.t("Animation"), "anim.type", EdOps.tr_items(ANIM_ITEMS))
	f.slider(I18n.t("Speed"), "anim.speed", 0.1, 4.0, 0.1)
	f.slider(I18n.t("Strength"), "anim.intensity", 0.0, 1.0, 0.05)
	f.check(I18n.t("Walls cast shadows"), "shadows")
	f.check(I18n.t("Switched on"), "enabled")
	f.check(I18n.t("GM only"), "gm_only", I18n.t("The light is off for the players"))


static func sound(f: EdForm, with_name: bool = true) -> void:
	if with_name:
		f.text(I18n.t("Name"), "name", "optional")
	f.asset(I18n.t("Sound file"), "asset_id", {"kind": "sound"}, I18n.t("Choose a sound"), false)
	f.spin(I18n.t("Radius"), "radius", 0.5, 300.0, 0.5, I18n.t(" cells"))
	f.slider(I18n.t("Volume"), "volume", 0.0, 1.0, 0.05, true)
	f.option(I18n.t("Trigger"), "trigger", EdOps.tr_items(TRIGGER_ITEMS))
	f.check(I18n.t("Fade with distance"), "easing")
	f.check(I18n.t("Muffled by walls"), "walls")
	f.check(I18n.t("Loop"), "loop")
	f.check(I18n.t("Active"), "enabled")


static func object(f: EdForm, layers: Array, full: bool = true) -> void:
	if full:
		f.text(I18n.t("Name"), "name", "optional")
		f.asset(I18n.t("Asset"), "asset_id", {"kind": ["image", "composite"]}, I18n.t("Choose an asset"), false)
		f.vec2(I18n.t("Position"), "pos", -100000.0, 100000.0, 1.0)
	f.option(I18n.t("Layer##map"), "layer", layers)
	f.slider(I18n.t("Rotation"), "rotation", -180.0, 180.0, 1.0)
	f.spin(I18n.t("Size"), "scale", 0.05, 50.0, 0.05, " ×")
	var flips := UI.hbox([], 12)
	f.add(flips)
	var c1 := f.check(I18n.t("Flip horizontally"), "flip_h")
	var c2 := f.check(I18n.t("Vertically"), "flip_v")
	f.remove_child(c1)
	f.remove_child(c2)
	flips.add_child(c1)
	flips.add_child(c2)
	f.color(I18n.t("Tint"), "tint")
	f.slider(I18n.t("Opacity"), "opacity", 0.05, 1.0, 0.05, true)
	if full:
		f.spin_int(I18n.t("Order (z)"), "z", -999, 999)
	f.check(I18n.t("Casts shadows (blocks light)"), "blocks_light")
	f.check(I18n.t("Visible to the GM only"), "gm_only")
	if full:
		f.check(I18n.t("Locked"), "locked")


static func image(f: EdForm, layers: Array) -> void:
	f.vec2(I18n.t("Position"), "pos", -100000.0, 100000.0, 1.0, " px")
	f.spin(I18n.t("Scale"), "scale", 0.01, 50.0, 0.01, " ×")
	f.slider(I18n.t("Rotation"), "rotation", -180.0, 180.0, 1.0)
	f.slider(I18n.t("Opacity"), "opacity", 0.05, 1.0, 0.05, true)
	f.option(I18n.t("Layer##map"), "layer", layers)
	f.check(I18n.t("Locked (cannot be moved by accident)"), "locked")


static func wall(f: EdForm) -> void:
	var items: Array = []
	for p: String in Model.WALL_PRESETS:
		items.append([I18n.t(str(Model.WALL_PRESETS[p]["label"])), p])
	f.chips("preset", items)
	f.option(I18n.t("Movement"), "move", [[I18n.t("Blocked"), 20], [I18n.t("Free"), 0]])
	f.option(I18n.t("Sight"), "sight", EdOps.tr_items(EdOps.SENSE_ITEMS))
	f.option(I18n.t("Light"), "light", EdOps.tr_items(EdOps.SENSE_ITEMS))
	f.option(I18n.t("Sound##acoustics"), "sound", EdOps.tr_items(EdOps.SENSE_ITEMS))
	f.option(I18n.t("Direction"), "dir", EdOps.tr_items(EdOps.DIR_ITEMS))
	f.spin(I18n.t("Threshold"), "threshold", 0.0, 50.0, 0.5, I18n.t(" cells"))
	f.option(I18n.t("Door"), "door", [[I18n.t("None"), 0], [I18n.t("Door"), 1], [I18n.t("Secret door"), 2]])
	f.option(I18n.t("State"), "door_state", [[I18n.t("Closed"), 0], [I18n.t("Open##state"), 1], [I18n.t("Locked##door"), 2]])
	f.check(I18n.t("Closed loop"), "closed")


static func token(f: EdForm, full: bool = true) -> void:
	f.text(I18n.t("Name"), "name")
	f.option(I18n.t("Type"), "kind", EdOps.tr_items(TOKEN_KINDS))
	f.asset(I18n.t("Image"), "asset_id", {"kind": "image", "category": ["token", "portrait"]}, I18n.t("Choose a token image"))
	f.spin(I18n.t("Size"), "size", 0.25, 12.0, 0.25, I18n.t(" cells"))
	f.color(I18n.t("Colour"), "color")
	f.option(I18n.t("Disposition"), "disposition", EdOps.tr_items(DISPOSITIONS))
	f.check(I18n.t("Hidden (GM only)"), "hidden")
	f.title(I18n.t("Vision"))
	f.check(I18n.t("Has vision (reveals fog)"), "vision.enabled")
	f.spin(I18n.t("Vision range"), "vision.range", 0.0, 500.0, 1.0, I18n.t(" cells")).tooltip_text = I18n.t("0 = unlimited")
	f.spin(I18n.t("Darkvision"), "vision.darkvision", 0.0, 500.0, 1.0, I18n.t(" cells"))
	if full:
		f.title(I18n.t("Stats"))
		f.spin_int(I18n.t("HP"), "hp", 0, 9999)
		f.spin_int(I18n.t("Max. HP"), "hp_max", 0, 9999)
		f.spin_int(I18n.t("AC"), "ac", 0, 99)
		f.title(I18n.t("Facing"))
		f.slider(I18n.t("Rotation"), "rotation", 0.0, 359.0, 1.0).tooltip_text = I18n.t("0° = up, clockwise. On the map: drag the round handle, ⇧ + wheel (15°), R / ⇧R (90°)")
		f.check(I18n.t("Locked"), "locked")


static func region(f: EdForm) -> void:
	f.text(I18n.t("Name"), "name")
	f.check(I18n.t("Revealed at the start"), "revealed")
	f.multiline(I18n.t("Note"), "note", 70.0)


static func drawing(f: EdForm, layers: Array, with_kind: bool = false) -> void:
	if with_kind:
		f.option(I18n.t("Shape"), "kind", EdOps.tr_items(DRAW_KINDS))
	f.color(I18n.t("Stroke"), "stroke", true)
	f.spin(I18n.t("Stroke width"), "stroke_width", 0.5, 200.0, 0.5, " px")
	f.color(I18n.t("Fill##noun"), "fill", true)
	f.spin_int(I18n.t("Font size"), "font_size", 6, 600, " px")
	f.option(I18n.t("Layer##map"), "layer", layers)
	f.check(I18n.t("Visible to the GM only"), "gm_only")


static func note(f: EdForm) -> void:
	f.text(I18n.t("Title"), "title")
	f.option(I18n.t("Icon"), "icon", EdOps.tr_items(NOTE_ICONS))
	f.multiline(I18n.t("Text"), "text", 110.0, I18n.t("What happens here?"))
	var items: Array = [[I18n.t("— none —"), ""]]
	for n in Notes.list_notes():
		items.append([str(n.get("title", I18n.t("Note"))), str(n.get("id", ""))])
	f.option(I18n.t("Linked note"), "note_id", items)


## Carried light of a token (token.light = {} or {bright, dim, color, anim}).
static func token_light(f: EdForm) -> void:
	f.title(I18n.t("Carried light"))
	var has := func() -> bool:
		var l: Variant = f.getter.call("light") if f.getter.is_valid() else null
		return l is Dictionary and not (l as Dictionary).is_empty()
	var c := UI.check(I18n.t("Carries a light source (torch, lantern …)"), has.call())
	c.toggled.connect(func(on: bool) -> void:
		f._put("light", {"bright": 4.0, "dim": 8.0, "color": "#ffb561", "anim": {"type": "torch", "speed": 1.0, "intensity": 0.5}} if on else {})
		f.refresh.call_deferred())
	f.add(c)
	f._rows.append(func() -> void: c.set_pressed_no_signal(has.call()))
	# the light details fold in / out with the checkbox
	var inner := UI.vbox([], 6)
	inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var details := UI.collapsible(inner, has.call())
	f.add(details)
	var outer_target := f._target
	f._target = inner
	f.spin(I18n.t("Bright"), "light.bright", 0.0, 200.0, 0.5, I18n.t(" cells"))
	f.spin(I18n.t("Dim##light"), "light.dim", 0.0, 200.0, 0.5, I18n.t(" cells"))
	f.color(I18n.t("Light colour"), "light.color")
	f.option(I18n.t("Animation"), "light.anim.type", EdOps.tr_items(ANIM_ITEMS))
	f._target = outer_target
	f._rows.append(func() -> void: details.expanded = has.call())

# ================================================================ wave 3: drawn map content
# (English source strings, translated here — EdForm rows show the text they are given)

static func _order(f: EdForm, layers: Array, full: bool) -> void:
	f.begin_fold(I18n.t("Layer & order"), false, "order")
	f.option(I18n.t("Layer##map"), "layer", layers)
	f.spin_int(I18n.t("Order (z)"), "z", -999, 999)
	f.check(I18n.t("Visible to the GM only"), "gm_only")
	if full:
		f.check(I18n.t("Locked"), "locked")
	f.end_fold()


static func wall_preset_items(none_label: String) -> Array:
	var items: Array = [[none_label, ""]]
	for p: String in ["solid", "terrain", "invisible", "ethereal", "window"]:
		items.append([I18n.t(str(Model.WALL_PRESETS[p]["label"])), p])
	return items


static func path(f: EdForm, layers: Array, full: bool = true) -> void:
	if full:
		f.text(I18n.t("Name"), "name", I18n.t("optional"))
	f.texture(["path", "wall"], ["path", "wall"])
	f.spin(I18n.t("Width"), "width", 0.0, 30.0, 0.05, I18n.t(" cells")).tooltip_text = I18n.t("0 = natural width of the texture")
	f.slider(I18n.t("Smoothing"), "smooth", 0.0, 1.0, 0.05, true)
	f.check(I18n.t("Closed loop"), "closed")
	f.begin_fold(I18n.t("Appearance"), false, "path-look")
	f.spin(I18n.t("Tile stretch"), "tile_scale", 0.1, 10.0, 0.05, " ×")
	f.color(I18n.t("Tint"), "tint")
	f.slider(I18n.t("Opacity"), "opacity", 0.05, 1.0, 0.05, true)
	f.slider(I18n.t("Soft edges"), "fade_edges", 0.0, 0.5, 0.01, true)
	f.spin(I18n.t("Fade in"), "fade_start", 0.0, 30.0, 0.25, I18n.t(" cells"))
	f.spin(I18n.t("Fade out"), "fade_end", 0.0, 30.0, 0.25, I18n.t(" cells"))
	f.begin_fold(I18n.t("Blocking"), false, "path-wall")
	f.option(I18n.t("Blocks like"), "wall_preset", wall_preset_items(I18n.t("Nothing (decoration)")))
	f.note(I18n.t("A blocking path stops movement, sight and light along its centre line (hedge, fence, palisade)."))
	f.end_fold()
	_order(f, layers, full)


static func shape(f: EdForm, layers: Array, full: bool = true) -> void:
	if full:
		f.text(I18n.t("Name"), "name", I18n.t("optional"))
	f.texture(["pattern", "terrain", "texture"], ["pattern", "terrain"])
	f.begin_fold(I18n.t("Texture"), true, "shape-tex")
	f.spin(I18n.t("Tile size"), "tile_cells", 0.0, 60.0, 0.25, I18n.t(" cells")).tooltip_text = I18n.t("0 = natural size of the texture")
	f.slider(I18n.t("Tex. rotation"), "tex_rotation", 0.0, 360.0, 5.0)
	f.spin(I18n.t("Tex. scale"), "tex_scale", 0.1, 10.0, 0.05, " ×")
	f.vec2(I18n.t("Tex. offset"), "tex_offset", -100.0, 100.0, 0.05)
	f.color(I18n.t("Tint"), "tint")
	f.slider(I18n.t("Opacity"), "opacity", 0.05, 1.0, 0.05, true)
	f.begin_fold(I18n.t("Shape"), true, "shape-geo")
	f.slider(I18n.t("Rotation"), "rotation", 0.0, 360.0, 1.0).tooltip_text = I18n.t("Rectangles and ellipses")
	f.slider(I18n.t("Rounding"), "smooth", 0.0, 1.0, 0.05, true).tooltip_text = I18n.t("Polygons: 0 = straight edges, 100 % = curved outline")
	f.spin(I18n.t("Outline"), "outline_width", 0.0, 2.0, 0.01, I18n.t(" cells"))
	f.color(I18n.t("Outline colour"), "outline_color")
	f.end_fold()
	_order(f, layers, full)


static func water_presets() -> Array:
	var items: Array = []
	for k: String in Model.WATER_PRESETS:
		var p: Dictionary = Model.WATER_PRESETS[k]
		items.append([I18n.t(str(p["label"])), k, {"shallow": p["shallow"], "deep": p["deep"], "foam": p["foam"], "speed": p["flow"], "glow": p["glow"]}])
	return items


static func water(f: EdForm, layers: Array, full: bool = true) -> void:
	if full:
		f.text(I18n.t("Name"), "name", I18n.t("optional"))
	f.preset_chips("preset", water_presets())
	f.color(I18n.t("Shallow"), "shallow")
	f.color(I18n.t("Deep"), "deep")
	f.color(I18n.t("Foam"), "foam")
	f.spin(I18n.t("Brush width"), "width", 0.2, 40.0, 0.1, I18n.t(" cells")).tooltip_text = I18n.t("Brush strokes only")
	f.begin_fold(I18n.t("Shore & depth"), true, "water-shore")
	f.spin(I18n.t("Shore"), "shore", 0.0, 6.0, 0.05, I18n.t(" cells"))
	f.spin(I18n.t("Depth"), "depth", 0.0, 12.0, 0.1, I18n.t(" cells"))
	f.slider(I18n.t("Opacity"), "opacity", 0.05, 1.0, 0.05, true)
	f.slider(I18n.t("Smoothing"), "smooth", 0.0, 1.0, 0.05, true)
	f.slider(I18n.t("Rotation"), "rotation", 0.0, 360.0, 1.0).tooltip_text = I18n.t("Rectangles and ellipses")
	f.begin_fold(I18n.t("Animation"), false, "water-anim")
	f.check(I18n.t("Animated"), "animated")
	f.slider(I18n.t("Speed"), "speed", 0.0, 3.0, 0.05)
	f.slider(I18n.t("Wave size"), "wave_scale", 0.25, 4.0, 0.05)
	f.slider(I18n.t("Glow in the dark"), "glow", 0.0, 1.0, 0.05, true)
	f.end_fold()
	_order(f, layers, full)


static func roof(f: EdForm, layers: Array, full: bool = true) -> void:
	if full:
		f.text(I18n.t("Name"), "name", I18n.t("optional"))
	f.texture(["roof", "texture"], ["roof"])
	f.chips("style", [[I18n.t("Gable"), "gable"], [I18n.t("Hip"), "hip"], [I18n.t("Flat"), "flat"]], I18n.t("Style"))
	f.option(I18n.t("Ridge"), "ridge", [[I18n.t("Automatic"), "auto"], [I18n.t("Horizontal"), "h"], [I18n.t("Vertical"), "v"]])
	f.slider(I18n.t("Rotation"), "rotation", 0.0, 360.0, 1.0)
	f.begin_fold(I18n.t("Appearance"), false, "roof-look")
	f.slider(I18n.t("Slope shading"), "shade", 0.0, 1.0, 0.05, true)
	f.spin(I18n.t("Drop shadow"), "shadow", 0.0, 3.0, 0.05, I18n.t(" cells"))
	f.spin(I18n.t("Tile size"), "tile_cells", 0.0, 60.0, 0.25, I18n.t(" cells")).tooltip_text = I18n.t("0 = natural size of the texture")
	f.slider(I18n.t("Tex. rotation"), "tex_rotation", 0.0, 360.0, 5.0)
	f.color(I18n.t("Tint"), "tint")
	f.slider(I18n.t("Opacity"), "opacity", 0.05, 1.0, 0.05, true)
	f.spin(I18n.t("Outline"), "outline_width", 0.0, 1.0, 0.01, I18n.t(" cells"))
	f.color(I18n.t("Outline colour"), "outline_color")
	f.begin_fold(I18n.t("In play"), true, "roof-play")
	f.check(I18n.t("Hide while a player token is underneath"), "auto_hide")
	f.check(I18n.t("Hidden for the players from the start"), "hidden")
	f.end_fold()
	_order(f, layers, full)


static func label(f: EdForm, layers: Array, full: bool = true, with_text: bool = true) -> void:
	if with_text:
		f.multiline("", "text", 64.0, I18n.t("Text on the map"))
	f.option(I18n.t("Font"), "font", [[I18n.t("Serif"), "serif"], [I18n.t("Sans serif"), "sans"], [I18n.t("Monospace"), "mono"]])
	f.spin(I18n.t("Size"), "font_size", 0.1, 30.0, 0.05, I18n.t(" cells"))
	f.color(I18n.t("Colour"), "color")
	f.slider(I18n.t("Outline"), "outline", 0.0, 0.4, 0.01, true)
	f.color(I18n.t("Outline colour"), "outline_color")
	f.chips("align", [[I18n.t("Left"), "left"], [I18n.t("Centre"), "center"], [I18n.t("Right"), "right"]], I18n.t("Alignment##text"))
	f.slider(I18n.t("Rotation"), "rotation", 0.0, 360.0, 1.0)
	f.slider(I18n.t("Opacity"), "opacity", 0.05, 1.0, 0.05, true)
	# layersedit-fix: text under a closed roof is hidden from the players unless it is written on the roof
	f.check(I18n.t("Readable on top of roofs"), "above_roofs", I18n.t("Players also see this text while a closed roof covers it."))
	if full:
		f.vec2(I18n.t("Position"), "pos", -100000.0, 100000.0, 1.0)
	_order(f, layers, full)


static func trace(f: EdForm) -> void:
	f.asset(I18n.t("Image"), "asset_id", {"kind": "image"}, I18n.t("Choose a trace image"), false)
	f.slider(I18n.t("Opacity"), "opacity", 0.05, 1.0, 0.05, true)
	f.spin(I18n.t("Scale"), "scale", 0.01, 100.0, 0.01, " ×")
	f.slider(I18n.t("Rotation"), "rotation", 0.0, 360.0, 1.0)
	f.vec2(I18n.t("Position"), "pos", -100000.0, 100000.0, 1.0, " px")
	f.check(I18n.t("Visible"), "visible")
	f.check(I18n.t("Above the map content"), "above")
	f.check(I18n.t("Locked (cannot be moved by accident)"), "locked")
