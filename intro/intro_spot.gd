class_name IntroSpot
extends Control
## "Show me": the app is dimmed except for the place an introduction page talks about, a card beside it says what it is. What
## is lit can be used at once; a click there ends the spotlight.
## A place ("spot" of a page) is one of, or several with "|" (the first that is seen counts):
##   var:_name      a property of the view that holds a control      panel:key    a panel of the workspace (it is brought to the front)
##   tool:id        a tool of the rail or of Play's strip            class:Name   a control of this script class
##   text:Label     a button with this text (English source)         tip:Text     a button with this tooltip
##   name:Node      a control with this node name

const CARD_W := 370.0
const GROW := 6.0
## Frames a view gets to lay itself out before its place counts as missing.
const PATIENCE := 30

var page: Dictionary = {}
var _target: Control
var _hole := Rect2()
var _card: PanelContainer
var _card_size := Vector2.ZERO
var _time := 0.0
var _host: Control


func setup(p: Dictionary) -> void:
	page = p


func _init() -> void:
	name = "IntroSpot"
	z_index = 205
	mouse_filter = Control.MOUSE_FILTER_STOP


func _ready() -> void:
	visible = false
	set_process(false)
	var view := str(page["view"])
	if str(Intro.shell().get("_current")) != view and not view.is_empty() and Intro.shell().has_method("_on_navigate"):
		var scene := str(Play.active_scene().get("id", "")) if view == "play" else ""
		App.navigate(view, {} if scene.is_empty() else {"scene_id": scene})       # the scene that is played, not the overview
	for i in PATIENCE:                             # the view lays itself out, a panel slides in
		await get_tree().process_frame
		if i < 3:
			continue
		_host = view_of(view)
		_target = find(_host, str(page["spot"]))
		if _target != null:
			break
	if _target == null:
		App.toast(I18n.t("You see this as soon as something is open here."), "info")
		Intro.open(view, str(page["id"]))
		return
	_make_card()
	visible = true
	set_process(true)
	_follow()
	if not App.is_headless():
		modulate.a = 0.0
		create_tween().tween_property(self, "modulate:a", 1.0, 0.2)


func _make_card() -> void:
	var title := UI.label(str(page["title"]), "H3")
	var text := UI.label(str(page["text"]))
	for l: Label in [title, text]:
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = UI.s(CARD_W - 40)
	var back := UI.button(I18n.t("Back to the introduction"), "arrow-left", func() -> void: Intro.open(str(page["view"]), str(page["id"])))
	back.name = "SpotBack"
	var done := UI.primary(I18n.t("Got it"), "", Intro.close)
	done.name = "SpotDone"
	_card = UI.panel(UI.margin(UI.vbox([title, text, UI.flow([back, done], 8)], 10), 14), "Card")
	_card.name = "SpotCard"
	_card.custom_minimum_size.x = UI.s(CARD_W)
	add_child(_card)


func _process(delta: float) -> void:
	_time += delta
	_follow()
	queue_redraw()


## The place may move (a panel slides in, the window changes its size).
func _follow() -> void:
	if is_queued_for_deletion():                   # another spotlight follows: it must not be closed from here
		return
	if not is_instance_valid(_target) or not _target.is_visible_in_tree():
		Intro.close()
		return
	var r := _target.get_global_rect().grow(UI.s(GROW)).intersection(Rect2(Vector2.ZERO, size).grow(-UI.s(3)))
	r.position -= global_position
	if r == _hole and _card.size == _card_size:    # its texts find their height a frame later
		return
	_hole = r
	_card.reset_size()
	_card_size = _card.size
	_card.position = _beside(_card.size)
	queue_redraw()


## The card stands where there is room: right, left, below, above, else in the middle of the place.
func _beside(card: Vector2) -> Vector2:
	var gap := UI.s(16)
	var most := (size - card - Vector2.ONE * gap).max(Vector2.ONE * gap)
	var mid := _hole.get_center() - card * 0.5
	for p: Vector2 in [Vector2(_hole.end.x + gap, _hole.position.y), Vector2(_hole.position.x - gap - card.x, _hole.position.y), Vector2(mid.x, _hole.end.y + gap),
			Vector2(mid.x, _hole.position.y - gap - card.y)]:
		var q := p.clamp(Vector2.ONE * gap, most)
		if not Rect2(q, card).intersects(_hole):
			return q
	return (_hole.end - card - Vector2.ONE * gap).clamp(Vector2.ONE * gap, most)


func _draw() -> void:
	var dark := Color(0, 0, 0, 0.6)
	draw_rect(Rect2(0, 0, size.x, _hole.position.y), dark)
	draw_rect(Rect2(0, _hole.end.y, size.x, size.y - _hole.end.y), dark)
	draw_rect(Rect2(0, _hole.position.y, _hole.position.x, _hole.size.y), dark)
	draw_rect(Rect2(_hole.end.x, _hole.position.y, size.x - _hole.end.x, _hole.size.y), dark)
	var beat := 0.5 + 0.5 * sin(_time * 4.0)
	draw_style_box(SettingsKit.box(Color.TRANSPARENT, 9, Color(AppTheme.ACCENT, 0.25 + 0.3 * beat), 4), _hole.grow(UI.s(2 + 3 * beat)))
	draw_style_box(SettingsKit.box(Color.TRANSPARENT, 7, AppTheme.ACCENT, 2), _hole)


## What is lit up stays usable.
func _has_point(p: Vector2) -> bool:
	return not _hole.has_point(p)


func _input(event: InputEvent) -> void:
	if not visible:
		return
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and _hole.has_point(mb.global_position - global_position) and not _card.get_global_rect().has_point(mb.global_position):
		Intro.close.call_deferred()                # the click itself reaches the place
	elif event is InputEventKey and (event as InputEventKey).pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		Intro.open(str(page["view"]), str(page["id"]))


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		Intro.close()

# ---------------------------------------------------------------- finding

## The view as the shell shows it, or the one that lies in the window without a shell.
static func view_of(id: String) -> Control:
	var s := Intro.shell()
	var views: Variant = s.get("_views")
	if views is Dictionary:
		return (views as Dictionary).get(id)
	for c: Node in s.find_children("*", "Control", true, false):
		if c.has_meta("keys_view") and str(c.get_meta("keys_view")) == id:
			return c
	return null


## Whether "Show me" is offered: the view is shown and has the place, or it has to be opened first.
static func can_show(p: Dictionary) -> bool:
	var view := str(p["view"])
	if view.is_empty():
		return false
	var host := view_of(view)
	return host == null or not host.is_visible_in_tree() or find(host, str(p["spot"]), false) != null


static func find(view: Control, spots: String, bring := true) -> Control:
	if view == null:
		return null
	for s in spots.split("|", false):
		var c := _find(view, s.get_slice(":", 0), s.substr(s.find(":") + 1), bring)
		if c != null and c.size.x > 1.0 and c.size.y > 1.0 and (c.is_visible_in_tree() or not bring and s.begins_with("panel:")):
			return c
	return null


static func _find(view: Control, kind: String, what: String, bring: bool) -> Control:
	match kind:
		"var":
			var v: Variant = view.get(what)
			return v as Control if is_instance_valid(v) and v is Control else null
		"panel":
			var ws: Variant = view.get("_workspace")
			if not is_instance_valid(ws) or not (ws as Control).is_visible_in_tree() or not (ws as Object).call("has_panel", what) and (ws as Object).call("page", what) == null:
				return null
			if bring:
				(ws as Object).call("reveal", what)
			var pages: Control = (ws as Object).call("pages_for", what)
			return pages if pages != null else (ws as Object).call("page", what)
		"tool":
			var strip: Variant = view.get("_tool_buttons")
			var b: Variant = (strip as Dictionary).get(what) if strip is Dictionary else null
			if b == null and view.get("_rail") is EdRail:
				b = (view.get("_rail") as EdRail).buttons.get(what)
			return b as Control if is_instance_valid(b) else null
	for n: Node in view.find_children("*", "Control", true, false):
		var c := n as Control
		if not c.is_visible_in_tree():
			continue
		match kind:
			"class":
				if c.get_script() != null and str((c.get_script() as Script).get_global_name()) == what:
					return c
			"text":
				if c is Button and (c as Button).text == I18n.t(what):
					return c
			"name":
				if c.name == what:
					return c
			"tip":
				if c is Button and c.tooltip_text == I18n.t(what):
					return c
	return null
