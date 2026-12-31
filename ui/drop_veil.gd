class_name DropVeil
extends Control
## Takes what is dragged onto a whole area – a panel, a list, a tab strip – instead of every button in it: an invisible
## sheet that lies over the area only while something fitting is being dragged. It also draws the answer.
##
##   DropVeil.over(panel, {
##       "takes": func(data) -> bool                asked once when a drag starts anywhere in the app
##       "plan":  func(at: Vector2, data) -> Dictionary     at in the area's coordinates. {} = nothing here, else
##                {ok, text, run: Callable, rect?: Rect2 (lights up), line?: [Vector2, Vector2] (insert here)}
##       "scroll": ScrollContainer                  scrolls while the pointer waits at its upper / lower edge
##   })
## The text goes to the card at the pointer (DragCard); run is what the drop does.

var _host: Control
var _takes: Callable
var _plan: Callable
var _scroll: ScrollContainer
var _data: Variant
var _now: Dictionary = {}


static func over(host: Control, o: Dictionary) -> DropVeil:
	var v := DropVeil.new()
	v._host = host
	v._takes = o["takes"]
	v._plan = o["plan"]
	v._scroll = o.get("scroll")
	v.top_level = true
	v.visible = false
	v.z_index = 60
	v.name = "DropVeil"
	host.add_child(v, false, Node.INTERNAL_MODE_BACK)
	return v


func _ready() -> void:
	set_process(false)                   # Godot switches it on when a node with _process gets ready
	if get_viewport().gui_is_dragging():
		_begin()                         # the area was built anew in the middle of a drag


func _begin() -> void:
	_data = get_viewport().gui_get_drag_data()
	if _data != null and bool(_takes.call(_data)):
		mouse_filter = MOUSE_FILTER_STOP
		set_process(true)                # the panel may open only later in the drag
		_follow()


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_BEGIN:
		_begin()
	elif what == NOTIFICATION_DRAG_END and is_processing():
		_data = null
		_now = {}
		hide()
		set_process(false)


func _follow() -> void:
	visible = _host.is_visible_in_tree()
	if visible:
		_fit()


func _fit() -> void:
	var r := _host.get_global_rect()
	var p := _host.get_parent()
	while p != null:                     # only what is really seen of it (inside a scrolled list)
		if p is ScrollContainer or (p is Control and (p as Control).clip_contents):
			r = r.intersection((p as Control).get_global_rect())
		p = p.get_parent()
	if r != Rect2(global_position, size):
		global_position = r.position
		size = r.size


func plan_at(at: Vector2, data: Variant) -> Dictionary:
	return _plan.call(at, data)


func _can_drop_data(at: Vector2, data: Variant) -> bool:
	at = DragCard.inside(self, at)
	var p := plan_at(at + global_position - _host.global_position, data)
	if p != _now:
		_now = p
		queue_redraw()
	if p.is_empty():
		return false
	DragCard.say(str(p.get("text", "")), bool(p.get("ok", false)))
	return bool(p.get("ok", false))


func _drop_data(at: Vector2, data: Variant) -> void:
	at = DragCard.inside(self, at)
	var p := plan_at(at + global_position - _host.global_position, data)
	if bool(p.get("ok", false)):
		(p["run"] as Callable).call()


func _process(delta: float) -> void:
	_follow()
	if not visible:
		return
	var at := DragCard.pointer(self)
	if not get_global_rect().has_point(at):
		if not _now.is_empty():
			_now = {}
			queue_redraw()
		return
	if _scroll == null or not is_instance_valid(_scroll):
		return
	var r := _scroll.get_global_rect()
	var edge := UI.s(34)
	var push := 0.0
	if at.y < r.position.y + edge:
		push = -1.0
	elif at.y > r.end.y - edge:
		push = 1.0
	if push != 0.0:
		var was := _scroll.scroll_vertical
		_scroll.scroll_vertical += roundi(push * maxf(1.0, UI.s(420) * delta))
		if _scroll.scroll_vertical != was:
			_can_drop_data(at - global_position, _data)


func _draw() -> void:
	if _now.is_empty():
		return
	var col := AppTheme.ACCENT if bool(_now.get("ok", false)) else AppTheme.DANGER
	var shift := _host.global_position - global_position
	if _now.has("rect"):
		var r: Rect2 = _now["rect"]
		draw_style_box(AppTheme.sb(Color(col, 0.13), 8, col, 2, 0, 0), Rect2(r.position + shift, r.size))
	if _now.has("line"):
		var l: Array = _now["line"]
		draw_line(l[0] + shift, l[1] + shift, col, UI.s(3), true)
		for p: Vector2 in l:
			draw_circle(p + shift, UI.s(4), col, true, -1.0, true)


## Rect of a control inside the host, for "rect" of a plan.
func rect_of(c: Control) -> Rect2:
	return Rect2(c.global_position - _host.global_position, c.size)
