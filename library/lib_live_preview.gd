class_name LibLivePreview
extends VBoxContainer
## Live preview of a composite asset in the library: the real map engine shows it on a stone floor in the dark, with moving
## flames, flickering light and its sounds – exactly as it will be on a map. Buttons below it: darkness, sound, the asset's own
## switches (put out a torch), play one-shot sounds again, a large view.
##
## Sound starts by itself unless it was switched off here before (setting "library_preview_sound") or a game is running:
## then the table must not hear what the GM looks up.

const OBJ := "library-preview-object"
const CELL := 100.0
const MAP_CELLS := Vector2(32, 22)
const DARK := 0.82

var asset_id := ""
var view: MapView
var large := false                      # shown in its own window
var quiet := false                      # enlarged tooltip (LibHover): the picture only, no buttons, no sound

var _map: Dictionary
var _obj: Dictionary
var _buttons: HFlowContainer
var _sound_on := false
var _dark := true
var _has_sound := false
var _origin := Vector2.ZERO


func _init(height: float = 240.0, p_quiet: bool = false) -> void:
	quiet = p_quiet
	add_theme_constant_override("separation", UI.s(6))
	MapAssets.register_texture(AssetCanvas.FLOOR_ID, AssetCanvas.floor_texture())
	_map = Model.map("Preview", int(MAP_CELLS.x * CELL), int(MAP_CELLS.y * CELL))
	_map["grid"]["px"] = CELL
	_map["grid"]["opacity"] = 0.22
	_map["fog"]["enabled"] = false
	var floor_img := Model.map_image(AssetCanvas.FLOOR_ID)
	floor_img["scale"] = MAP_CELLS.x * CELL / float(AssetCanvas.floor_texture().get_width())
	_map["images"] = [floor_img]
	_obj = Model.map_object("")
	_obj["id"] = OBJ
	_obj["locked"] = true
	_map["objects"] = [_obj]
	view = MapView.new()
	view.set_gizmos_visible(false)
	view.audio_active = false
	view.zoom_max = 6.0
	view.custom_minimum_size = UI.sv(200, height)
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view.clip_contents = true
	view.mouse_filter = Control.MOUSE_FILTER_IGNORE      # the wheel scrolls the pane around it
	add_child(view)
	_buttons = UI.flow([], 4)
	_buttons.visible = not quiet
	add_child(_buttons)
	view.resized.connect(_frame)
	visibility_changed.connect(_apply_audio)


func _exit_tree() -> void:
	view.audio_active = false


## Show this composite (again): also after it was changed.
func show_asset(id: String) -> void:
	var same := id == asset_id
	asset_id = id
	var doc := Library.load_doc(id)
	var comps: Array = doc.get("components", []) if doc.get("components") is Array else []
	var of := func(type: String) -> Array: return comps.filter(func(c: Variant) -> bool: return c is Dictionary and str((c as Dictionary).get("type", "")) == type)
	_has_sound = not (of.call("sound") as Array).is_empty()
	var has_light := not (of.call("light") as Array).is_empty()
	if not same:
		_dark = has_light
		_obj["switches"] = {}
		_sound_on = _has_sound and not quiet and App.get_setting("library_preview_sound", true) == true and not Play.is_running()
	var size_cells := Store.v2(doc.get("size", [1, 1]), Vector2.ONE)
	_origin = (MAP_CELLS * 0.5).floor() * CELL + Vector2(CELL * 0.5 if int(ceilf(size_cells.x - 0.001)) % 2 == 1 else 0.0, CELL * 0.5 if int(ceilf(size_cells.y - 0.001)) % 2 == 1 else 0.0)
	_obj["asset_id"] = id
	_obj["pos"] = Store.arr(_origin)
	_apply_dark()
	view.set_map(_map, false)
	view.set_listener(_origin)            # the ear is right at the asset: full volume
	_near = maxf(maxf(size_cells.x, size_cells.y) * 0.75, 1.1)
	_far = _near
	for l: Dictionary in of.call("light"):
		var ld: Dictionary = l.get("light", {})
		_far = maxf(_far, minf(maxf(Store.f(ld.get("bright", 0.0)), Store.f(ld.get("dim", 0.0))) * 1.05, MAP_CELLS.y * 0.45))
	if not same:
		_wide = large
	_frame()
	if not quiet:
		_build_buttons(doc, has_light)
	_apply_audio()


var _near := 2.0                         # cells around the asset that are shown (half the height): close …
var _far := 2.0                          # … or with the whole light
var _wide := false

func _frame() -> void:
	if asset_id.is_empty() or view.size.y < 10.0:
		return
	var r := Vector2.ONE * (_far if _wide else _near) * CELL
	view.fit_rect(Rect2(_origin - r, r * 2.0), false, 0.0)


func _apply_dark() -> void:
	_map["environment"] = {"background": "#3a3c42", "ambient": "#ffffff", "darkness": DARK if _dark else 0.0, "global_light": true}


func composite() -> MapComposite:
	var n := view.get_item_node("object", OBJ) as MapObject
	return n.composite if n != null else null


func _build_buttons(doc: Dictionary, has_light: bool) -> void:
	UI.clear(_buttons)
	if has_light:
		_buttons.add_child(_toggle("moon", tr("Dark surroundings"), _dark, func(on: bool) -> void:
			_dark = on
			_apply_dark()
			view.update_environment()))
		if _far > _near * 1.3:
			_buttons.add_child(_toggle("zoom-out", tr("Show the whole light"), _wide, func(on: bool) -> void:
				_wide = on
				_frame()))
	for def: Dictionary in MapComposite.switch_defs_of(doc):
		var id := str(def["id"])
		var name := I18n.t(str(def["label"])) if bool(def["implicit"]) else str(def["label"])
		_buttons.add_child(_toggle(str(def["icon"]), tr("Switch: %s") % name, view.get_object_switch(OBJ, id), func(on: bool) -> void: view.set_object_switch(OBJ, id, on)))
	if _has_sound:
		_buttons.add_child(_toggle("volume-2", tr("Play its sounds in the preview"), _sound_on, func(on: bool) -> void:
			set_sound(on)
			App.set_setting("library_preview_sound", on)))
		_buttons.add_child(UI.icon_button("rotate-ccw", tr("Play the sounds once from the start"), replay, 16))
	if not large:
		_buttons.add_child(UI.spacer())
		_buttons.add_child(UI.icon_button("maximize", tr("Large preview"), _open_large, 16))


func _toggle(icon_name: String, tip: String, on: bool, change: Callable) -> Button:
	var b := UI.tool_button(icon_name, tip)
	b.icon = UI.icon(icon_name, 16)
	b.button_pressed = on
	b.toggled.connect(change)
	return b


func is_sound_on() -> bool:
	return _sound_on


func set_sound(on: bool) -> void:
	_sound_on = on
	_apply_audio()


func _apply_audio() -> void:
	view.audio_active = _sound_on and is_visible_in_tree()
	var c := composite()
	if c == null:
		return
	for s in c.sounds:
		if str(s.data.get("trigger", "proximity")) == "manual":      # on a map the GM starts these
			s.trigger(view.audio_active)


func replay() -> void:
	var c := composite()
	if c != null:
		for s in c.sounds:
			s.play_once()


## Silence at once (another entry was selected).
func stop() -> void:
	asset_id = ""
	view.audio_active = false
	_obj["asset_id"] = ""
	view.set_map(_map, false)


func _open_large() -> void:
	var big := LibLivePreview.new(560.0)
	big.large = true
	big.view.mouse_filter = Control.MOUSE_FILTER_STOP    # wheel and drag move the view
	var was := _sound_on
	set_sound(false)                     # not both at the same time
	var d := UI.dialog(self, str(Library.get_item(asset_id).get("name", "")), big, Callable(), tr("Close"), 900, 660)
	big.size_flags_vertical = Control.SIZE_EXPAND_FILL
	big.show_asset(asset_id)
	big.set_sound(was)
	d.tree_exited.connect(func() -> void:
		if is_instance_valid(self) and not asset_id.is_empty():
			set_sound(was and not Play.is_running()))
