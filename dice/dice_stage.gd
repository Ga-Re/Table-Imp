class_name DiceStage
extends Control
## Shows the dice an extension throws (DiceThrow) to the GM: over the free part of the map in Play, or – chosen so, or when no
## map is visible – in the box of the dice tray (`box`). Lies in the dice tray's overlay, below the drawer; never takes clicks.
## The dice stay over the map as long as the extension says (stay(), else HOLD seconds), then they go: as it shows it (vanish()), else
## they fade. In the box they stay until the next throw.

const HOLD := 5.0
## The sign with the result goes after this time, also when the dice stay longer.
const SIGN_T := 8.0
const FADE := 0.4
## Height kept free above the dice for the result (logical px).
const SIGN_H := 56.0
## Largest picture in pixels: more costs graphics time and shows nothing more.
const MAX_PX := 1920.0 * 1080.0
## Smallest part of the map (logical px) that is enough for dice.
const MIN_W := 420.0
const MIN_H := 260.0

## Set by the Play view: Callable() -> Rect2 (window coordinates): the part of the map without bars and panels on it.
static var map_area := Callable()

var box: Control                         # in the drawer
var on_box := Callable()                 # (show: bool) opens / folds the box
var drawer_open := Callable()            # () -> float: width the open drawer takes at the right
var _pic := TextureRect.new()
var _box_pic := TextureRect.new()
var _note: PanelContainer
var _note_text: Label
var _over_map := false
var _turn := 0
var _going := false                      # the dice are just going away
var _tween: Tween


static func premult() -> CanvasItemMaterial:
	var m := CanvasItemMaterial.new()
	m.blend_mode = CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA
	return m


func _init() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	for p: TextureRect in [_pic, _box_pic]:
		p.mouse_filter = MOUSE_FILTER_IGNORE
		p.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		p.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		p.material = premult()
		p.visible = false
	add_child(_pic)


func _ready() -> void:
	_note = PanelContainer.new()
	_note.mouse_filter = MOUSE_FILTER_IGNORE
	_note.visible = false
	_note_text = UI.label("", "H3")
	_note_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_note.add_child(_note_text)
	add_child(_note)
	box.add_child(UI.full_rect(_box_pic))
	DiceThrow.bus().started.connect(_on_started)
	DiceThrow.bus().finished.connect(_on_finished)
	ExtDocks.bus().changed.connect(_on_dock)


func _exit_tree() -> void:
	App.set_continuous(_key(), false)


func _key() -> String:
	return "dice_stage_%d" % get_instance_id()


## Seconds the dice stay over the map, below 0 = until the next throw.
static func stay() -> float:
	var src := DiceThrow.source()
	return float(src.call("stay")) if src != null and src.has_method("stay") else HOLD


## The free part of the map in window coordinates; empty when there is none to speak of.
func free_map() -> Rect2:
	if not map_area.is_valid():
		return Rect2()
	var r: Rect2 = map_area.call()
	var right := size.x - (float(drawer_open.call()) if drawer_open.is_valid() else 0.0)
	r.size.x = minf(r.end.x, right) - r.position.x
	return r if r.size.x >= UI.s(MIN_W) and r.size.y >= UI.s(MIN_H) else Rect2()


func _on_started(job: Dictionary) -> void:
	_turn += 1
	_going = false
	if _tween != null:
		_tween.kill()
	App.set_continuous(_key(), false)
	var src := DiceThrow.source()
	if src == null:
		return
	var r := free_map() if str(job["place"]) == "map" else Rect2()
	_over_map = r.has_area()
	if _over_map and drawer_open.is_valid() and float(drawer_open.call()) <= 0.0:
		var top := UI.s(SIGN_H)                 # room for the result, so that it never covers a die
		r = Rect2(r.position + Vector2(0, top), r.size - Vector2(0, top))
	_note.visible = false
	if not _over_map and DiceThrow.has_panel():      # the extension shows them in its own panel
		_pic.visible = false
		on_box.call(true)
		src.call("set_area", Vector2i(box.size), false)
		return
	if not _over_map:
		on_box.call(true)
		r = Rect2(Vector2.ZERO, box.custom_minimum_size.max(box.size))
	else:
		on_box.call(false)
		_pic.position = r.position - global_position
		_pic.size = r.size
	var k := minf(1.0, sqrt(MAX_PX / maxf(1.0, r.size.x * r.size.y)))
	src.call("set_area", Vector2i((r.size * k).max(Vector2(64, 64))), _over_map)
	var p := _pic if _over_map else _box_pic
	p.texture = src.call("texture")
	p.modulate.a = 1.0
	_pic.visible = _over_map
	_box_pic.visible = not _over_map


func _on_finished(_job: Dictionary, res: Dictionary) -> void:
	_turn += 1
	if not _over_map:
		return
	# the drawer shows the result; when it is closed, a small sign on the map does
	if drawer_open.is_valid() and float(drawer_open.call()) <= 0.0:
		var good := bool(res.get("crit", false))
		var bad := bool(res.get("fumble", false))
		var col := AppTheme.SUCCESS if good else (AppTheme.DANGER if bad else AppTheme.TEXT)
		var title := str(res.get("label", ""))
		_note_text.text = ("%s · %d" % [title, int(res["total"])] if not title.is_empty() else str(int(res["total"]))) + ("  –  " + DiceEngine.crit_text(res) if good or bad else "")
		_note_text.add_theme_color_override("font_color", col)
		_note.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE, 10, col if good or bad else AppTheme.BORDER, 1.0, 16, 8))
		_note.modulate.a = 1.0
		_note.visible = true
		_note.reset_size()
		_note.position = Vector2(_pic.position.x + (_pic.size.x - _note.size.x) * 0.5, _pic.position.y - _note.size.y - UI.s(2))
	var mine := _turn
	var sec := stay()
	if sec < 0.0 or sec > SIGN_T:
		await get_tree().create_timer(SIGN_T).timeout
		if mine != _turn or not is_inside_tree():
			return
		_fade_sign()
		if sec < 0.0:
			return
		sec -= SIGN_T
	await get_tree().create_timer(sec).timeout
	if mine == _turn and is_inside_tree():
		_go()


func _fade_sign() -> void:
	if not _note.visible:
		return
	App.set_continuous(_key(), true)
	_tween = create_tween()
	_tween.tween_property(_note, "modulate:a", 0.0, FADE)
	_tween.tween_callback(func() -> void:
		_note.visible = false
		App.set_continuous(_key(), false))


## The GM has seen enough: the dice over the map go now.
func go_now() -> void:
	if not _over_map or not _pic.visible or _going:
		return
	_turn += 1
	var mine := _turn
	while DiceThrow.is_busy() and is_inside_tree():      # the marked dice stay a moment before anything else happens
		await get_tree().process_frame
	if mine == _turn and is_inside_tree():
		_go()


func _go() -> void:
	_going = true
	if _tween != null:
		_tween.kill()
	App.set_continuous(_key(), true)
	var src := DiceThrow.source()
	var sec := float(src.call("vanish")) if src != null and src.has_method("vanish") and not DiceThrow.is_busy() else 0.0
	DiceThrow.bus().leaving.emit(sec)
	_tween = create_tween().set_parallel()
	_tween.tween_property(_note, "modulate:a", 0.0, FADE)
	_tween.tween_property(_pic, "modulate:a", 0.0, FADE if sec <= 0.0 else 0.15).set_delay(sec)
	_tween.chain().tween_callback(clear)


## The map is not to be seen any more: its dice go, too. A throw that still runs ends unseen, its result counts.
func leave_map() -> void:
	if _over_map and _pic.visible:
		if not DiceThrow.is_busy():
			DiceThrow.bus().leaving.emit(0.0)
		clear()


## Take the dice away.
func clear() -> void:
	_turn += 1
	_going = false
	App.set_continuous(_key(), false)
	_pic.visible = false
	_box_pic.visible = false
	_note.visible = false
	_pic.texture = null
	_box_pic.texture = null
	var src := DiceThrow.source()
	if src != null and not DiceThrow.is_busy():
		src.call("clear")
		DiceThrow.cleared()


func _on_dock(name: String) -> void:
	if name == "dice.source" and DiceThrow.source() == null:
		clear()
		on_box.call(false)
