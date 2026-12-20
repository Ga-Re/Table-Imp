class_name AnimThumb
extends Control
## A library picture drawn fitted into the control (token art B2): the thumbnail first, and when the picture is animated
## its frames play (Library.request_anim). Follows Library.item_changed (a new blend, a picture found to be animated).
## Used by the condition manager (rows, picture well, preview) and the blend editor.
##
##   var t := AnimThumb.make(32)        # 32 x 32 px, mouse ignored
##   t.show_asset(asset_id)             # "" = nothing (or the fallback icon)
##   t.tint = Color(1, 1, 1, 0.5)       # opacity

## Longest side the frames are loaded at (the library caps it per category).
var side := 128
## Icon drawn when there is no picture ("" = nothing).
var fallback_icon := ""
var tint := Color.WHITE:
	set(v):
		tint = v
		queue_redraw()

## Fill the control and cut what stands over (centred) instead of fitting the whole picture in.
var cover := false:
	set(v):
		cover = v
		queue_redraw()

## A picture (its still or its frames) arrived: current_texture() has a size now.
signal texture_ready

var asset := ""
var _still: Texture2D
var _frames: AnimFrames
var _t := 0.0
var _frame := -1


static func make(px: float, icon := "") -> AnimThumb:
	var t := AnimThumb.new()
	t.custom_minimum_size = UI.sv(px, px)
	t.fallback_icon = icon
	return t


## A picture well that is itself the button: click it to choose or change the picture. The thumbnail is
## `get_meta("thumb")` (an AnimThumb of px × px in an "Inset" frame); it lights up a little under the pointer.
static func well_button(px: float, tip: String, on_click: Callable, icon := "image-plus") -> Button:
	var b := Button.new()
	b.theme_type_variation = "Flat"
	b.flat = true
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = tip
	var t := AnimThumb.make(px, icon)
	var frame := UI.panel(UI.margin(t, 4), "Inset")
	for c: Node in [frame] + frame.find_children("*", "Control", true, false):
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE      # the click belongs to the button
	b.add_child(UI.full_rect(frame))
	# the button is as big as its framed picture (the frame's margins are known once it has its theme)
	var fit := func() -> void: b.custom_minimum_size = frame.get_combined_minimum_size()
	frame.minimum_size_changed.connect(fit)
	fit.call()
	b.set_meta("thumb", t)
	b.mouse_entered.connect(func() -> void: b.modulate = Color(1.15, 1.15, 1.15))
	b.mouse_exited.connect(func() -> void: b.modulate = Color.WHITE)
	b.pressed.connect(on_click)
	return b


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)


func _enter_tree() -> void:
	if not Library.item_changed.is_connected(_on_item_changed):
		Library.item_changed.connect(_on_item_changed)
	_sync_process()


func _exit_tree() -> void:
	if Library.item_changed.is_connected(_on_item_changed):
		Library.item_changed.disconnect(_on_item_changed)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED:
		_sync_process()


## Show the library picture `id` ("" = none). The same id again does nothing unless `force`.
func show_asset(id: String, force := false) -> void:
	if id == asset and not force:
		return
	asset = id
	_still = null
	_frames = null
	_frame = -1
	_sync_process()
	queue_redraw()
	if id.is_empty() or not Library.has_item(id):
		return
	var me: WeakRef = weakref(self)
	var want := id
	Library.request_thumbnail(id, func(t: Texture2D) -> void:
		var s := me.get_ref() as AnimThumb
		if s != null and s.asset == want:
			s._still = t
			s.queue_redraw()
			s.texture_ready.emit(), maxi(128, side))
	if Library.is_animated(id):
		var f := Library.request_anim(id, side, func(fr: AnimFrames) -> void:
			var s := me.get_ref() as AnimThumb
			if s != null and s.asset == want:
				s._set_frames(fr))
		if f != null:
			_set_frames(f)


## Does it play an animation (more than one frame loaded)?
func is_playing() -> bool:
	return _frames != null and _frames.frame_count() > 1


## What is drawn now (a frame, the still, or null).
func current_texture() -> Texture2D:
	if _frames != null and _frames.frame_count() > 0:
		return _frames.texture_at(_t)
	return _still


## Advance the animation by `dt` seconds (tests; _process does it while visible).
func advance(dt: float) -> void:
	_t += dt
	if _frames != null:
		var i := _frames.frame_at(_t)
		if i != _frame:
			_frame = i
			queue_redraw()


func _set_frames(f: AnimFrames) -> void:
	_frames = f if f != null and f.frame_count() > 0 else null
	_frame = -1
	_sync_process()
	queue_redraw()
	if _frames != null:
		texture_ready.emit()


func _sync_process() -> void:
	set_process(is_playing() and is_visible_in_tree())


func _process(delta: float) -> void:
	advance(delta)


func _on_item_changed(id: String) -> void:
	if id == asset and not asset.is_empty():
		show_asset(asset, true)


func _draw() -> void:
	var tex := current_texture()
	if tex == null:
		if not fallback_icon.is_empty():
			var px := minf(size.x, size.y) * 0.5
			var ic := UI.icon(fallback_icon, px / maxf(0.01, float(UI.s(1))), AppTheme.FAINT)
			if ic != null:
				var isz := ic.get_size()
				draw_texture_rect(ic, Rect2((size - isz) * 0.5, isz), false)
		return
	var ts := tex.get_size()
	if ts.x <= 0.0 or ts.y <= 0.0:
		return
	if cover:
		var c := maxf(size.x / ts.x, size.y / ts.y)
		if c > 0.0:
			var part := size / c
			draw_texture_rect_region(tex, Rect2(Vector2.ZERO, size), Rect2((ts - part) * 0.5, part), tint)
		return
	var k := minf(size.x / ts.x, size.y / ts.y)
	var d := ts * k
	draw_texture_rect(tex, Rect2((size - d) * 0.5, d), false, tint)
