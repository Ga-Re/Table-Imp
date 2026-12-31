class_name DragCard
extends Control
## What is being dragged, as a card at the pointer: symbol (or picture) and name; the place under the pointer adds what
## happens when it is dropped there ("Goblin 2: Poisoned", "No spell can go here").
##
##   source:  DragCard.put(control, "Fireball", "flame")            in _get_drag_data (instead of set_drag_preview)
##   target:  DragCard.say(I18n.t("Joins the fight"))               in _can_drop_data, every time it is asked
##            DragCard.say(I18n.t("Not possible here"), false)      … it says why not
##            DragCard.keep_clear(rect)                             the card stands beside this area (screen px), not on it
##
## What a target said is gone as soon as the pointer moves on without a new word.

static var _current := 0                 # instance id of the card on screen

var title := ""
var said := ""
var said_ok := true
var _panel: PanelContainer
var _sub: Label
var _said_at := Vector2.INF              # where the pointer was when the target spoke
var _quiet := 0
var _clear := Rect2()


## Shows the card for a drag that starts at `from`. icon: a symbol name or a Texture2D; count > 1: "+n" behind the name.
static func put(from: Control, text: String, icon: Variant = "", count: int = 1) -> DragCard:
	var c := DragCard.new()
	c._fill(text, icon, count)
	_current = c.get_instance_id()
	if from.is_inside_tree() and from.get_viewport().gui_is_dragging():
		from.set_drag_preview(c)
	else:                                # tests ask for the drag data without a drag: no card on screen, none left behind
		_current = 0
		c.free()
		return null
	return c


## The card on screen (null = none).
static func current() -> DragCard:
	return instance_from_id(_current) as DragCard if _current != 0 and is_instance_id_valid(_current) else null


static func say(text: String, ok: bool = true) -> void:
	var c := current()
	if c != null:
		c._say(text, ok)


static func keep_clear(area: Rect2) -> void:
	var c := current()
	if c != null:
		c._clear = area


## Where the pointer of the drag is (screen px of the window): the card hangs on it.
static func pointer(from: CanvasItem) -> Vector2:
	var c := current()
	return c.global_position if c != null and c.is_inside_tree() else from.get_global_mouse_position()


## The same inside a control; without a card (a test, a source of its own) what Godot says counts.
static func inside(c: Control, at: Vector2) -> Vector2:
	var card := current()
	return card.global_position - c.global_position if card != null and card.is_inside_tree() else at


func _fill(text: String, icon: Variant, count: int) -> void:
	title = text
	mouse_filter = MOUSE_FILTER_IGNORE
	z_index = 200
	var name := UI.label(text)
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name.theme_type_variation = "Bold"
	var wide := name.get_theme_font("font").get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, name.get_theme_font_size("font_size")).x
	if wide > UI.s(260):
		name.clip_text = true
		name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name.custom_minimum_size.x = UI.s(260)
	var head := UI.hbox([name], 6)
	if count > 1:
		var more := UI.label("+%d" % (count - 1), "Small")
		more.add_theme_color_override("font_color", AppTheme.ACCENT)
		head.add_child(more)
	_sub = UI.label("", "Small")
	_sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_sub.hide()
	var row := UI.hbox([UI.vbox([head, _sub], 1)], 9)
	var tex: Texture2D = icon if icon is Texture2D else null
	if tex != null or (icon is String and not str(icon).is_empty()):
		var pic := TextureRect.new()
		if tex != null and tex.get_width() <= UI.s(24):   # a symbol of a button
			pic.texture = tex
			pic.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
			pic.modulate = AppTheme.ACCENT
		elif tex != null:
			pic.texture = tex
			pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
			pic.custom_minimum_size = UI.sv(34, 34)
			pic.clip_contents = true
		else:
			pic = UI.icon_rect(str(icon), 16, AppTheme.ACCENT)
		pic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(pic)
		row.move_child(pic, 0)
	_panel = PanelContainer.new()
	_panel.add_child(row)
	_panel.position = UI.sv(14, 16)
	add_child(_panel)
	_style(true)
	for n: Node in find_children("*", "Control", true, false):
		(n as Control).mouse_filter = MOUSE_FILTER_IGNORE


func _style(ok: bool) -> void:
	var s := AppTheme.sb(AppTheme.SURFACE2, 6, AppTheme.ACCENT if ok else AppTheme.DANGER, 1, 10, 7)
	s.shadow_size = UI.s(8)
	s.shadow_color = Color(0, 0, 0, 0.35)
	_panel.add_theme_stylebox_override("panel", s)
	_sub.add_theme_color_override("font_color", AppTheme.MUTED if ok else AppTheme.DANGER)


func _say(text: String, ok: bool) -> void:
	_said_at = global_position
	_quiet = 0
	_clear = Rect2()
	if text == said and ok == said_ok:
		return
	said = text
	if ok != said_ok:
		said_ok = ok
		_style(ok)
	_sub.text = text
	_sub.visible = not text.is_empty()
	_panel.reset_size()


func _process(_delta: float) -> void:
	if not said.is_empty() and global_position != _said_at:
		_quiet += 1
		if _quiet > 1:                   # the target is asked right after the pointer moved: nobody spoke, so it is gone
			_say("", true)
	# near the right / lower edge of the window the card changes sides
	var room := get_viewport_rect().size
	var gap := UI.sv(14, 16)
	var at := global_position
	var r := Rect2(at + gap, _panel.size)
	if _clear.has_area():
		r.position = Vector2(_clear.end.x + UI.s(10), at.y - _panel.size.y * 0.5)
		if r.end.x > room.x:
			r.position.x = _clear.position.x - UI.s(10) - r.size.x
	elif r.end.x > room.x:
		r.position.x = at.x - r.size.x - UI.s(8)
	if r.end.y > room.y:
		r.position.y = minf(at.y, room.y) - r.size.y - UI.s(8)
	_panel.position = r.position - at
