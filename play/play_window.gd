class_name PlayWindow
extends Window
## The player display (TV table): a native window showing the live map through its own player
## viewport (MapView.attach_player_viewport → no GM-only content, opaque fog) plus overlays:
## weather FX, freeze frame, scene banner, initiative strip, handouts, "Ready" screen, blackout
## and the calibration screen. Everything sits on a "stage" control that is rotated as a whole
## (0/90/180/270) so players on any side of the table can read it.
##
## Play owns and drives the window; nothing here touches persistence.

## The players' map picture stops (frozen, or behind blackout, pause or calibration screen) or runs again.
signal cover_changed

class Painter extends Control:
	var fn: Callable
	func _init(p_fn: Callable) -> void:
		fn = p_fn
		mouse_filter = Control.MOUSE_FILTER_IGNORE
	func _draw() -> void:
		if fn.is_valid():
			fn.call(self)

var view: MapView
var cam: MapCamera
var fx: PlayFx
## playint (wave 7): calendar weather of an outdoor level (calendar/ WeatherFx, follows the campaign) and the
## public dice rolls (dice/ DiceTvOverlay, listens to DiceHub.tv_requested by itself).
var weather: WeatherFx
var dice: DiceTvOverlay
var rotation_deg := 0

var _vp: SubViewport
var _stage: Control
var _backdrop: Painter
var _map_rect: TextureRect
var _published: Painter
var _publication: Dictionary = {}
var _freeze_rect: TextureRect
var _freeze_vp: SubViewport              # holds the frozen picture: a copy made on the graphics card (_freeze_copy)
var _freeze_copying := false             # the copy is drawn with the next frame: the map picture keeps its size until then
var _freeze_resize := false              # … and a new size that was asked for meanwhile follows right after
var _freeze_owed := false                # frozen, and the copy waits for one picture of the map in its new size (_freeze_owe)
var _vp_blank := false                   # the map picture got a new size and no frame has rendered it since (_vp_is_blank)
var _vp_fill := -1                       # … the frame (Engine.get_frames_drawn) that renders it again, -1 = none yet
var _hud: Painter
var _handout: Control
var _handout_img: TextureRect
var _handout_text: RichTextLabel
var _handout_card: PanelContainer
var _handout_caption: Label
var _handout_frame: Control              # the design's frame around a picture
var _handout_atlas: AtlasCanvas          # world map with the revealed places (handout {atlas: {campaign_id, map_id, section}})
var _ready_layer: Painter
var _qr_layer: Painter                   # the players' pairing codes (set_qr_screen)
var _blackout: Painter
var _calib: Painter

## The players' map picture is rendered only in the frames in which something on it can have changed, not for every
## blinking caret, hovered button or camera move of the GM window: `picture` holds the rules and counts the pictures,
## _before_draw asks it for every frame the app draws. What reaches it:
##   world_changed()  a change was told: the signals of the map (_watch), of Play (Play._wire_window), the players' camera,
##                    the size, a click or drag on the live map (_on_map_input), PlayWeather for every step of the weather
##   moves            Play answers while something moves on the map that tells nobody (a drag, a stroke, a walking figure;
##                    Play.is_picture_moving). Not while a tool only waits for the GM's next click (an open fog polygon).
##   the map view     what is animated in front of the players' camera (MapView.players_animation), a fog mask or a
##                    sight that is still being worked out
## and after PlayPictureGate.NET_MS at the latest it is rendered again when the app drew anything (_late makes up for
## the last such frame), so a change nobody announced shows up too.
var picture := PlayPictureGate.new()
## Callable() -> bool, set by Play (_wire_window): something moves on the players' map right now without telling.
var moves: Callable = Callable()
var _late: Timer

## The window's own picture (the stage: map picture, strips, screens, handouts) is drawn and sent to the display only in
## the frames in which it can have changed as well. Drawing it for every frame of the GM window cost those frames a
## second full-screen picture and a second wait for a display (measured on 6880 x 2880: 19.6 to 22 ms a frame instead
## of 16.7 while the map picture rested). `surface` decides like `picture` does, from:
##   stage_changed()  a layer of the stage redrew, moved, was shown or hidden (_watch_stage hears every node of the stage),
##                    the layout, the rotation, a cover, the freeze, the window's focus or size
##   the map picture  every frame that renders it shows it
##   _stage_busy()    a layer animates (it processes while it does: PlayFx, WeatherFx, DiceTvOverlay), a handout is up
## and after PlayPictureGate.NET_MS at the latest, like the map picture. A new layer that animates without processing
## and without redrawing (a Tween on modulate, a shader's TIME) calls stage_changed() or is added to _stage_busy().
var surface := PlayPictureGate.new()
## false: the window is drawn with every frame of the app, as before (tests, drivers, a switch for later settings).
var stage_rest := true:
	set(on):
		stage_rest = on
		stage_changed()
var _stage_on := true
var _stage_late: Timer

var _frozen := false
var _banner := ""
var _init_rows: Array = []
var _init_round := 0
var _init_visible := false
var _ready_title := ""
var _ready_sub := ""
var _break := [0.0, 0.0, ""]           # a break with a clock: end (unix time, 0 = none), length (s), end as text
var _ready_image := ""                   # Library picture behind the pause screen's titles
var _ready_tex: Texture2D
var _ready_side := 0                     # long side in px that was asked for
var _qr_items: Array = []                # [{label, party, tex}]
var _qr_cache := {}                      # link -> texture
var _blackout_text := ""
var _backdrop_title := ""
var _calib_ppmm := 3.0
var _calib_cell_mm := 25.4
var _handout_data: Dictionary = {}

# smooth camera
var _t_center := Vector2.ZERO
var _t_zoom := 1.0
var _cam_anim := false
# Inner resolution of the map picture (PlayRenderScale): the display's own factor and the weather economy's; the
# smaller one counts.
var _scale := 1.0
var _display_scale := 1.0
var _economy_scale := 1.0
var _pixel_exact := false               # the display's factor is the panel's own pixels: enlarged without smoothing
## "Coarser while moving" (Settings → "Graphics & performance"): a third factor, below 1 only while the players' camera moves.
var moving: PlayMotionScale
## The performance display of the same page (set_meter); null while it is off.
var meter: PerfOverlay


func _init() -> void:
	title = tr("Table Imp – Player display")
	transient = false
	exclusive = false
	unresizable = false
	wrap_controls = false
	transparent_bg = false
	_vp = SubViewport.new()
	_vp.disable_3d = true
	_vp.transparent_bg = false
	_vp.gui_disable_input = true
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.size = Vector2i(64, 64)
	add_child(_vp)
	moving = PlayMotionScale.new(self)
	add_child(moving)

	_stage = Control.new()
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stage)
	_backdrop = _layer(Painter.new(_draw_backdrop))
	_map_rect = TextureRect.new()
	_map_rect.texture = _vp.get_texture()
	_map_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_map_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_map_rect.visible = false
	_layer(_map_rect)
	fx = PlayFx.new()
	_layer(fx)
	weather = WeatherFx.new()
	weather.name = "Weather"
	weather.visible = false
	_layer(weather)
	_freeze_rect = TextureRect.new()
	_freeze_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_freeze_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_freeze_rect.visible = false
	_layer(_freeze_rect)
	_published = _layer(Painter.new(_draw_publication))
	_published.visible = false
	_hud = _layer(Painter.new(_draw_hud))

	_handout = Control.new()
	_handout.visible = false
	_layer(_handout)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.88)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_handout.add_child(dim)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_handout_img = TextureRect.new()
	_handout_img.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_handout_img.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_handout_img.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_handout_img.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_handout.add_child(_handout_img)
	_handout_atlas = AtlasCanvas.new()
	_handout_atlas.player = true
	_handout_atlas.visible = false
	_handout.add_child(_handout_atlas)
	_handout_frame = Painter.new(_draw_handout_frame)
	_handout_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_handout.add_child(_handout_frame)
	_handout_card = PanelContainer.new()
	_handout_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_handout.add_child(_handout_card)
	_handout_text = RichTextLabel.new()
	_handout_text.bbcode_enabled = true
	_handout_text.scroll_active = false
	_handout_text.fit_content = false
	_handout_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_handout_card.add_child(_handout_text)
	_handout_caption = Label.new()
	_handout_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_handout_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_handout.add_child(_handout_caption)
	# public dice rolls above the map and handouts, below Ready / blackout / calibration
	dice = DiceTvOverlay.new()
	dice.name = "DiceTvOverlay"
	_layer(dice)

	_ready_layer = _layer(Painter.new(_draw_ready))
	_ready_layer.visible = false
	# the pairing codes lie over the map and the pause screen, below blackout and calibration
	_qr_layer = _layer(Painter.new(_draw_qr))
	_qr_layer.visible = false
	_blackout = _layer(Painter.new(_draw_blackout))
	_blackout.visible = false
	_calib = _layer(Painter.new(_draw_calibration))
	_calib.visible = false
	size_changed.connect(_relayout)
	set_process(false)
	surface.wide_ms = 0                   # the wide net is earned by a coverage test; the stage has the tight one
	_watch_stage(_stage)
	_late = Timer.new()
	_late.one_shot = true
	_late.timeout.connect(_on_late)
	add_child(_late)
	_stage_late = Timer.new()
	_stage_late.one_shot = true
	_stage_late.timeout.connect(_on_stage_late)
	add_child(_stage_late)


func _layer(c: Control) -> Control:
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage.add_child(c)
	return c


func _ready() -> void:
	_relayout()


func _enter_tree() -> void:
	RenderingServer.frame_pre_draw.connect(_before_draw)
	stage_changed()


## The system showed, hid, focused or resized the window: its picture is sent anew.
func _notification(what: int) -> void:
	if what in [NOTIFICATION_VISIBILITY_CHANGED, NOTIFICATION_WM_WINDOW_FOCUS_IN, NOTIFICATION_WM_WINDOW_FOCUS_OUT,
			NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_SIZE_CHANGED,
			NOTIFICATION_WM_DPI_CHANGE, NOTIFICATION_APPLICATION_RESUMED] and _stage != null:
		stage_changed()


func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(_before_draw)
	App.set_continuous(_key(), false)


## The UI language changed: all overlay texts are translated at draw time, so re-title + redraw.
func refresh_texts() -> void:
	title = tr("Table Imp – Player display")
	for p in [_backdrop, _published, _hud, _ready_layer, _qr_layer, _blackout, _calib]:
		(p as Control).queue_redraw()


func _key() -> String:
	return "playwin_%d" % get_instance_id()

# ================================================================ layout / rotation

## Size of the (rotated) stage = what the players perceive as width × height.
func logical_size() -> Vector2:
	var s := Vector2(size)
	return Vector2(s.y, s.x) if rotation_deg % 180 != 0 else s


## UI scale of the stage relative to a 1080p reference.
func k() -> float:
	var l := logical_size()
	return maxf(0.25, minf(l.x / 1920.0, l.y / 1080.0))


func set_rotation_deg(deg: int) -> void:
	rotation_deg = posmod(deg, 360) / 90 * 90
	_relayout()


func _relayout() -> void:
	if _stage == null:
		return
	var s := Vector2(size)
	var l := logical_size()
	_stage.size = l
	_stage.rotation = deg_to_rad(float(rotation_deg))
	match rotation_deg:
		90: _stage.position = Vector2(s.x, 0)
		180: _stage.position = s
		270: _stage.position = Vector2(0, s.y)
		_: _stage.position = Vector2.ZERO
	for c in _stage.get_children():
		(c as Control).position = Vector2.ZERO
		(c as Control).size = l
	var vs := PlayRenderScale.size_for(l, _scale)
	if _vp.size != vs:
		if _freeze_copying:
			_freeze_resize = true    # a new size would empty the picture before it is copied (_freeze_copied)
		else:
			_vp.size = vs
			_vp_blank = true         # empty until a frame renders it
			_vp_fill = -1
			world_changed()
	_fit_filter()
	if _ready_layer.visible:
		_load_ready_image()      # a larger display may need a larger picture
	if _handout.visible:
		_layout_handout()        # show_handout lays it out for the size of that moment
	if dice != null and _qr_layer != null and _qr_layer.visible:
		dice.bottom_inset = qr_band(l).size.y
	for p in [_backdrop, _published, _hud, _ready_layer, _blackout, _calib]:
		(p as Control).queue_redraw()
	stage_changed()                      # the rotation of the stage tells nobody


## Inner resolution of the map picture (weather economy): 1 = every pixel of the display, 0.65 = less than half of
## them, enlarged again. Texts, dice, handouts and strips always stay sharp; the visible part never changes.
func set_render_scale(f: float) -> void:
	_economy_scale = clampf(f, PlayRenderScale.MIN, 1.0)
	_fit_scale()


## Inner resolution the GM chose for this display (Play.tv_render_scale()). pixel_exact: the factor is the panel's own
## pixels (PlayRenderScale.panel_ratio), so the picture is enlarged pixel for pixel and looks the same on the glass.
func set_display_scale(f: float, pixel_exact: bool = false) -> void:
	_display_scale = clampf(f, PlayRenderScale.MIN, 1.0)
	_pixel_exact = pixel_exact
	_fit_scale()


func display_scale() -> float:
	return _display_scale


## The factor in use: the smaller one of the display's and the weather economy's.
func render_scale() -> float:
	return _scale


## Pixels the map picture is rendered in right now.
func render_size() -> Vector2i:
	return _vp.size


## Pixels the map picture has at rest: render_size() without "coarser while moving". What the GM is told about the
## resolution (display menu, dock, settings page) names this size, never the coarse one of a moment.
func rest_render_size() -> Vector2i:
	return PlayRenderScale.size_for(logical_size(), minf(_display_scale, _economy_scale))


# The map picture has no pixels of its present size yet: it was resized and no frame of the app has rendered it since.
func _vp_is_blank() -> bool:
	if _vp_blank and _vp_fill >= 0 and Engine.get_frames_drawn() > _vp_fill:
		_vp_blank = false
	return _vp_blank


## The one place where the factor changes: the picture gets its new size and the camera its new zoom in the same
## step, so the visible part of the map never changes (also in the middle of a camera glide).
func _fit_scale() -> void:
	var f := minf(clampf(_display_scale * moving.factor(), PlayRenderScale.MIN, 1.0), _economy_scale)
	if is_equal_approx(f, _scale):
		_fit_filter()
		return
	var before := _scale
	_scale = f
	_relayout()
	if has_map():
		moving.quiet += 1                     # the zoom step of a new resolution is not a movement
		cam.set_view(cam.get_center(), cam.get_zoom_factor() / before * _scale)
		moving.quiet -= 1


# Enlarged pixel for pixel only while it is exact (the panel's own pixels, a whole factor); softly otherwise.
func _fit_filter() -> void:
	var exact := _pixel_exact and _scale < 1.0 and is_equal_approx(_scale, _display_scale) and PlayRenderScale.is_whole(logical_size(), _vp.size)
	var filter := CanvasItem.TEXTURE_FILTER_NEAREST if exact else CanvasItem.TEXTURE_FILTER_PARENT_NODE
	for r: TextureRect in [_map_rect, _freeze_rect]:
		if r != null and r.texture_filter != filter:
			r.texture_filter = filter
			stage_changed()

# ================================================================ map

## Attach to the live map (null / no map = "Theater of the mind": backdrop only).
func attach(p_view: MapView, has_map: bool) -> void:
	if view != null and is_instance_valid(view) and cam != null:
		view.detach_player_viewport(_vp)
		cam = null
	_watch(view, false)
	view = p_view
	_watch(view, true)
	if view != null and has_map:
		cam = view.attach_player_viewport(_vp)
		_map_rect.visible = true
	else:
		_map_rect.visible = false
	if cam != null:
		cam.moved.connect(world_changed)
		cam.moved.connect(moving.moved)
		_t_center = cam.get_center()
		_t_zoom = cam.get_zoom_factor() / _scale
	world_changed()


func detach() -> void:
	if view != null and is_instance_valid(view) and cam != null:
		view.detach_player_viewport(_vp)
	_watch(view, false)
	cam = null
	view = null
	_map_rect.visible = false


func has_map() -> bool:
	return cam != null and is_instance_valid(cam)


## Visible map rect of the players (Rect2() without a map).
func view_rect() -> Rect2:
	if not has_map():
		return Rect2()
	var s := logical_size() / _t_zoom
	return Rect2(_t_center - s * 0.5, s)


func set_view(center: Vector2, zoom: float, smooth: bool = false) -> void:
	if not has_map():
		return
	_t_center = center
	_t_zoom = clampf(zoom, 0.005, 64.0)
	if smooth and visible and not App.is_headless() and not _frozen:
		_cam_anim = true
		_refresh_process()
	else:
		_cam_anim = false
		cam.set_view(_t_center, _t_zoom * _scale)
		_refresh_process()


func fit_rect(rect: Rect2, smooth: bool = false) -> void:
	if not has_map() or rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return
	var l := logical_size()
	set_view(rect.get_center(), minf(l.x / rect.size.x, l.y / rect.size.y), smooth)


func get_zoom() -> float:
	return _t_zoom


func get_center() -> Vector2:
	return _t_center


func _refresh_process() -> void:
	set_process(_cam_anim)
	App.set_continuous(_key(), _cam_anim)


func _process(delta: float) -> void:
	if not _cam_anim or not has_map():
		_cam_anim = false
		_refresh_process()
		return
	var w := 1.0 - exp(-delta * 7.0)
	var c := cam.get_center().lerp(_t_center, w)
	var z := lerpf(cam.get_zoom_factor() / _scale, _t_zoom, w)
	if c.distance_to(_t_center) * _t_zoom < 0.5 and absf(z - _t_zoom) < _t_zoom * 0.002:
		c = _t_center
		z = _t_zoom
		_cam_anim = false
	cam.set_view(c, z * _scale)
	if not _cam_anim:
		_refresh_process()

# ================================================================ freeze / blackout / ready

## as_it_stands: a tool's hold (Play.set_tv_hold). The players keep exactly the picture of the last frame, whatever the
## tool does to the map in this same turn of the loop. The GM's own Freeze (false) shows a picture at rest: "coarser
## while moving" ends first, so the picture the players look at for minutes has all its pixels (measured before:
## 2064 x 864 on a 3440 x 1440 panel for the whole freeze).
func set_frozen(on: bool, as_it_stands: bool = false) -> void:
	if on == _frozen:
		return
	if on and not as_it_stands:
		moving.settle()
	_frozen = on
	if on:
		if not App.is_headless() and _map_rect.visible:
			if not as_it_stands and _vp_is_blank():
				_freeze_owe()
			else:
				_freeze_copy()
		fx.modulate.a = 0.0
		fx.set_covered(true)
		weather.visible = false   # playint: no weather animation over a frozen picture (and no redraw cost)
	else:
		_freeze_drop()
		fx.modulate.a = 1.0
		fx.set_covered(is_covered())
		_update_weather_visible()
		if has_map():
			cam.set_view(_t_center, _t_zoom * _scale)
	_update_vp()
	if _freeze_owed:
		_vp.render_target_update_mode = SubViewport.UPDATE_ONCE     # after _update_vp, which lets the map picture rest
	stage_changed()                      # the effects fade without a signal


func is_frozen() -> bool:
	return _frozen


## The frozen picture is the map picture as it stands, copied on the graphics card: a viewport of the same size draws the
## picture's texture once and keeps it, whatever happens to the map picture afterwards (another size or resolution,
## another level, no map). Reading the picture back into memory and loading it up again held the whole app for 50 to
## 80 ms at 6880 x 2880. The copy is drawn with the next frame; the map picture rests from now on (_update_vp) and
## keeps its size until then (_relayout).
func _freeze_copy() -> void:
	_freeze_drop()
	var vp := SubViewport.new()
	vp.disable_3d = true
	vp.transparent_bg = false
	vp.gui_disable_input = true
	vp.size = _vp.size
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var r := TextureRect.new()
	r.texture = _vp.get_texture()
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	r.size = Vector2(_vp.size)
	vp.add_child(r)
	add_child(vp)
	_freeze_vp = vp
	_freeze_rect.texture = vp.get_texture()
	_freeze_rect.visible = true
	_freeze_copying = true
	RenderingServer.frame_post_draw.connect(_freeze_copied, CONNECT_ONE_SHOT)


## The map picture was resized in this very turn (the end of "coarser while moving", or another resolution chosen just
## before the freeze) and has no pixels yet: a copy made now is empty, and the players would look at a black picture for
## the whole freeze. The map renders one more picture, the one this frame would have shown them anyway, and the copy
## is made from it. While that picture is owed nothing may rest the map picture (_set_rendering).
func _freeze_owe() -> void:
	_freeze_drop()
	_freeze_owed = true
	RenderingServer.frame_post_draw.connect(_freeze_owed_drawn, CONNECT_ONE_SHOT)


func _freeze_owed_drawn() -> void:
	if not _freeze_owed:
		return
	_freeze_owed = false
	_vp_blank = false
	if _frozen and _map_rect.visible:
		_freeze_copy()
		stage_changed()


## The frame with the copy was drawn: the copy stands on its own now.
func _freeze_copied() -> void:
	if _freeze_vp == null or not _freeze_copying:
		return
	for c in _freeze_vp.get_children():
		c.queue_free()
	_freeze_settle()
	stage_changed()


## Thawed (or frozen anew) before the copy was drawn: nobody waits for that frame any more. Left connected, the next
## copy could not connect (one method connects once, whatever is bound to it) and would stay "being copied" for good.
func _freeze_drop() -> void:
	if RenderingServer.frame_post_draw.is_connected(_freeze_copied):
		RenderingServer.frame_post_draw.disconnect(_freeze_copied)
	if RenderingServer.frame_post_draw.is_connected(_freeze_owed_drawn):
		RenderingServer.frame_post_draw.disconnect(_freeze_owed_drawn)
	_freeze_owed = false
	_freeze_rect.visible = false
	_freeze_rect.texture = null
	if _freeze_vp != null:
		_freeze_vp.queue_free()
		_freeze_vp = null
	_freeze_settle()


func _freeze_settle() -> void:
	_freeze_copying = false
	if _freeze_resize:
		_freeze_resize = false
		_relayout()

# ================================================================ cover (playgap, wave 8)
#
# Blackout, the "Ready" screen and the calibration screen are opaque layers ABOVE everything else of the stage
# (map, weather, banner / initiative strip, handouts, dice; see the layer order in _init). While one of them is up
# nothing below it may animate or render for nothing: the dice overlay is blocked (a running roll is cleared and
# DiceHub.tv_visible() says false), the PlayFx weather and the calendar weather stop their continuous redraw and the
# player viewport stops rendering the map world.

## An opaque screen covers the players' picture (blackout, "Ready" screen or calibration screen).
func is_covered() -> bool:
	return _blackout.visible or _ready_layer.visible or _calib.visible


## Stage layers from bottom to top (tests: everything the players can see lies below the blackout).
func layer_order() -> Array[Control]:
	var out: Array[Control] = []
	for c in _stage.get_children():
		out.append(c as Control)
	return out


## The blackout layer itself (tests / drivers).
func blackout_layer() -> Control:
	return _blackout


func _update_cover() -> void:
	var covered := is_covered()
	if dice != null and dice.blocked != covered:
		dice.set_blocked(covered)
	if fx != null:
		fx.set_covered(covered or _frozen or _published.visible)
	_update_weather_visible()
	_update_vp()
	stage_changed()


## The player viewport renders the map world only while somebody can see it (not frozen, not covered) …
func _update_vp() -> void:
	if _vp == null:
		return
	cover_changed.emit()
	if _blocked():
		_late.stop()
		_set_rendering(false)
	else:
		world_changed()


## Nobody can see the map picture: it is frozen, or behind blackout, pause or calibration screen. It rests completely.
func _blocked() -> bool:
	return _published.visible or _frozen or is_covered()


## … and only while it can have changed. Something on the map changed (signals of the map and of Play, camera, size): the
## picture is rendered in every frame from now on for PlayPictureGate.HOT_MS. The arguments of the signals do not matter.
func world_changed(_a: Variant = null, _b: Variant = null, _c: Variant = null, _d: Variant = null) -> void:
	picture.touch(Time.get_ticks_msec())
	if not _blocked():
		_set_rendering(true)


## The culling gave or took a light or a shadow in the players' part (MapView.players_light_changed): a brief change.
## Where the players see more shadow lights than the budget holds, a pan of the GM's own camera tells this several
## times a second, so it is shown with the next picture the gate allows (PlayPictureGate.touch, brief) and not at once.
## The timer asks for that picture in case no frame of the app follows.
func light_changed() -> void:
	picture.touch(Time.get_ticks_msec(), true)
	if not _blocked() and _late.is_stopped() and _late.is_inside_tree():
		_late.start(maxf(0.01, picture.net_ms / 1000.0))


func _set_rendering(on: bool) -> void:
	if _freeze_owed:
		return                                # one picture is owed to the frozen copy (UPDATE_ONCE): nothing rests it before
	var mode := SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	if _vp.render_target_update_mode != mode:
		_vp.render_target_update_mode = mode


## Just before the app draws a frame (in low-processor mode only when something changed somewhere): does the players' map
## take part, and the window itself? The gates answer from what was told and from what is known to move. A frame that
## rests may owe a picture (the safety net, a skipped frame of decoration): a timer brings it once the app has gone
## quiet. It is started anew with every resting frame, so it rings only when no frame follows.
func _before_draw() -> void:
	var now := Time.get_ticks_msec()
	var wait := _picture_turn(now)
	_ring(_late, wait)
	_ring(_stage_late, _stage_turn(now, wait < 0))
	if _vp_blank and _vp_fill < 0 and (wait < 0 or _freeze_owed):
		_vp_fill = Engine.get_frames_drawn()         # this frame renders the map picture in its new size
	if meter != null:
		var usec := Time.get_ticks_usec()
		meter.pace(picture.ambient_ms * 1000)        # decoration is paced on purpose; a longer gap is a picture that rested
		meter.frame(Engine.get_process_frames(), usec)   # every frame of the app: a turn without one ends a run of pictures
		if _stage_on:
			meter.count(usec, wait < 0)


func _ring(timer: Timer, ms: int) -> void:
	if ms > 0:
		timer.start(maxf(0.01, ms / 1000.0))
	else:
		timer.stop()


## The map picture in this frame: -1 = rendered, 0 = rests, > 0 = rests and is owed after that many ms.
func _picture_turn(now: int) -> int:
	if _blocked():
		picture.decide(now, true)
		return 0
	var anim := MapView.PLAYERS_STILL
	var motion := moves.is_valid() and bool(moves.call())
	if view != null and is_instance_valid(view):
		anim = view.players_animation()
		# never at rest while a fog mask is being drawn or a sight is worked out in the background: both end with a signal
		motion = motion or anim == MapView.PLAYERS_FAST or view.fog.is_pending() or view.vision.busy()
	# while the app itself is held at the rate of decoration (nobody touches it), each of its frames carries the picture
	var pace := picture.ambient_ms
	if pace > PlayPictureGate.AMBIENT_MS and view != null and is_instance_valid(view) and view.is_video_playing():
		picture.ambient_ms = PlayPictureGate.AMBIENT_MS      # half rate is for flicker and water: a video keeps its pictures
	var why := picture.decide(now, false, motion, anim == MapView.PLAYERS_AMBIENT, Library.is_busy(), own_pace(Engine.max_fps, picture.ambient_ms))
	picture.ambient_ms = pace
	_set_rendering(why != PlayPictureGate.Why.REST)
	return -1 if why != PlayPictureGate.Why.REST else picture.wait_ms()


## The app draws no faster than this picture's decoration needs (its limit in pictures a second against the least time
## between two of them): 30 a second at the usual pace, 15 at half rate ("Map animations" of the player display).
static func own_pace(max_fps: int, ambient_ms: int) -> bool:
	return max_fps > 0 and max_fps * ambient_ms <= 1000


## The performance display (Settings → "Graphics & performance", GfxSettings "tv.meter"): pictures of this window and
## the players' map pictures among them, counted where they are decided (_before_draw). Numbers only, so the players may
## see it; it lies above the map, the strips and a handout and below pause screen, codes, blackout and calibration.
func set_meter(on: bool) -> void:
	if on == (meter != null):
		return
	if not on:
		_stage.remove_child(meter)
		meter.queue_free()
		meter = null
		return
	meter = PerfOverlay.new()
	meter.auto = false
	meter.by_size = true
	meter.bottom = true
	meter.font_px = 22.0
	meter.margin = 24.0
	meter.map_meter = PerfMeter.new()
	meter.pixels = render_size
	meter.told = _meter_told
	_layer(meter)
	_stage.move_child(meter, _ready_layer.get_index())
	meter.size = logical_size()


# The box has a new text: the window owes one picture (not HOT_MS of them, which a redraw of a layer means otherwise).
func _meter_told() -> void:
	surface.owe()
	_set_stage(true)


## The window's own picture in this frame, with the same three answers. A frame that renders the map shows it.
func _stage_turn(now: int, map_rendered: bool) -> int:
	if not stage_rest:
		_set_stage(true)
		return -1
	if map_rendered:
		surface.owe()
	var why := surface.decide(now, false, _stage_busy())
	_set_stage(why != PlayPictureGate.Why.REST)
	return -1 if why != PlayPictureGate.Why.REST else surface.wait_ms()


func _on_late() -> void:
	if not _blocked():
		picture.owe()
		_set_rendering(true)                  # asks for a frame


func _on_stage_late() -> void:
	surface.owe()
	_set_stage(true)                          # asks for a frame


## Something on the stage changed, or may have: the window is drawn in every frame from now on for
## PlayPictureGate.HOT_MS. The arguments of the signals do not matter.
func stage_changed(_a: Variant = null) -> void:
	surface.touch(Time.get_ticks_msec())
	_set_stage(true)


## Is the window's own picture drawn in the frames of the app right now (tests, drivers)?
func stage_drawn() -> bool:
	return _stage_on


func _set_stage(on: bool) -> void:
	if _stage_on != on:
		_stage_on = on
		RenderingServer.viewport_set_update_mode(get_viewport_rid(),
			RenderingServer.VIEWPORT_UPDATE_WHEN_VISIBLE if on else RenderingServer.VIEWPORT_UPDATE_DISABLED)


## A layer of the stage animates by itself: it processes while it does. A handout may fade or load its parts.
func _stage_busy() -> bool:
	if _handout.visible:
		return true
	for c in _stage.get_children():
		if (c as Control).visible and c.is_processing():
			return true
	return false


## Hear every node of the stage, and whatever joins it later: a redraw, a move, a new size, shown or hidden, added or
## removed. What these cannot tell (modulate, rotation, a shader's own clock) is named where `surface` is declared.
func _watch_stage(n: Node) -> void:
	if n is PerfOverlay:
		return                                # it tells its new text itself (_meter_told)
	if n is CanvasItem:
		var c := n as CanvasItem
		for s: Signal in [c.draw, c.visibility_changed, c.item_rect_changed]:
			if not s.is_connected(stage_changed):
				s.connect(stage_changed)
	if not n.child_entered_tree.is_connected(_stage_joined):
		n.child_entered_tree.connect(_stage_joined)
		n.child_exiting_tree.connect(stage_changed)
	for ch in n.get_children(true):
		_watch_stage(ch)


func _stage_joined(n: Node) -> void:
	_watch_stage(n)
	stage_changed()


## The GM works on the live map with the mouse: what a click or a drag step does there is shown at once, also where no
## signal tells (a preview that only moves nodes). The pointer moving without a button changes nothing for the players;
## the GM's own camera (wheel, pan) never comes this way (MapView keeps those events).
func _on_map_input(event: InputEvent, _pos: Vector2 = Vector2.ZERO) -> void:
	if event is InputEventMouseButton or (event is InputEventMouseMotion and (event as InputEventMouseMotion).button_mask != 0):
		world_changed()


func _watch(which: Variant, on: bool) -> void:
	if not is_instance_valid(which):          # untyped: the view may be freed by now
		return
	var v: MapView = which
	for s: Signal in [v.rebuilt, v.vision_changed, v.token_moved, v.token_rotated, v.token_level_changed, v.door_changed,
			v.item_bounds_changed, v.roof_changed, v.derived_walls_changed, v.object_state_changed, v.level_changed, v.fog.flushed,
			v.token_look_changed]:
		if on and not s.is_connected(world_changed):
			s.connect(world_changed)
		elif not on and s.is_connected(world_changed):
			s.disconnect(world_changed)
	if on and not v.players_light_changed.is_connected(light_changed):
		v.players_light_changed.connect(light_changed)
	elif not on and v.players_light_changed.is_connected(light_changed):
		v.players_light_changed.disconnect(light_changed)
	if on and not v.map_input.is_connected(_on_map_input):
		v.map_input.connect(_on_map_input)
	elif not on and v.map_input.is_connected(_on_map_input):
		v.map_input.disconnect(_on_map_input)


## The viewport the players' map picture is rendered into (tests: its update mode).
func player_viewport() -> SubViewport:
	return _vp

# ================================================================ calendar weather / dice (playint, wave 7)

var _weather_cid := ""


## Show the weather of a campaign's calendar ("" = none: the overlay stops and costs nothing).
func set_weather(campaign_id: String) -> void:
	_weather_cid = campaign_id
	if weather.campaign_id != campaign_id:
		weather.follow(campaign_id)
	_update_weather_visible()


## playint-fix: the weather animates only while it can be seen — not over a frozen picture, the blackout or the
## "Ready" screen (both opaque): a hidden WeatherFx releases its continuous redraw (App.set_continuous).
func _update_weather_visible() -> void:
	if weather != null:
		weather.visible = not _weather_cid.is_empty() and not _frozen and not _published.visible and not is_covered()


func weather_campaign() -> String:
	return _weather_cid


## Remove a dice roll that is still on the screen (scene switch).
func clear_dice() -> void:
	if dice != null:
		dice.clear()


func set_blackout(on: bool, text: String = "") -> void:
	_blackout_text = text
	_blackout.visible = on
	_blackout.queue_redraw()
	_update_cover()   # playgap: nothing below the blackout animates (dice, weather, fx) or renders


## image_id: a Library picture that fills the screen behind the titles ("" = the design's backdrop).
func set_ready_screen(on: bool, title_text: String = "", subtitle: String = "", image_id: String = "") -> void:
	_ready_title = title_text
	_ready_sub = subtitle
	if image_id != _ready_image:
		_ready_image = image_id
		_ready_tex = null
		_ready_side = 0
	_load_ready_image()
	_ready_layer.visible = on
	_ready_layer.queue_redraw()
	_update_cover()   # playgap


## A break with a clock on the pause screen (PlayBreak). ends_at 0 = none.
func set_break(ends_at: float, length: float, until: String) -> void:
	_break = [ends_at, length, until]
	if _ready_layer.visible:
		_ready_layer.queue_redraw()


## The pause picture is loaded ahead (the pause screen appears with it), but not larger than this display shows it.
func _load_ready_image() -> void:
	if _ready_image.is_empty() or not Library.has_item(_ready_image):
		return
	var meta: Dictionary = Library.get_item(_ready_image).get("meta", {})
	var l := logical_size()
	var pic := Vector2(Store.f(meta.get("w", 0.0)), Store.f(meta.get("h", 0.0)))
	# it fills the screen and is cut where it stands over
	var need := int(ceilf(maxf(pic.x, pic.y) * maxf(l.x / pic.x, l.y / pic.y))) if pic.x > 0.0 and pic.y > 0.0 else 1 << 20
	if need <= _ready_side:
		return
	_ready_side = need
	var id := _ready_image
	var me: WeakRef = weakref(self)
	Library.request_texture(id, func(t: Texture2D) -> void:
		var w := me.get_ref() as PlayWindow
		if w != null and w._ready_image == id and t != null and (w._ready_tex == null or t.get_width() >= w._ready_tex.get_width()):
			w._ready_tex = t
			w._ready_layer.queue_redraw(), need if need <= 7680 else 0)


## The players' pairing codes over the whole screen. codes: [{label, link, party}] (Play.player_codes()).
func set_qr_screen(on: bool, codes: Array = []) -> void:
	_qr_items.clear()
	var keep := {}
	if on:
		for c: Variant in codes:
			var link := str((c as Dictionary).get("link", "")) if c is Dictionary else ""
			if link.is_empty():
				continue
			# a code is worked out once per link: this is called with every change of the overlays
			var tex: Texture2D = _qr_cache.get(link)
			if tex == null:
				var qr := RemoteQr.encode(link)
				if qr.is_empty():
					continue
				tex = RemoteQr.texture(qr, 8, 3)
			keep[link] = tex
			_qr_items.append({"label": str(c.get("label", "")), "party": bool(c.get("party", false)), "tex": tex})
		_qr_cache = keep
	_qr_layer.visible = on and not _qr_items.is_empty()
	# the dice card moves up, out of the band's way
	dice.bottom_inset = qr_band(logical_size()).size.y if _qr_layer.visible else 0.0
	dice.queue_redraw()
	_qr_layer.queue_redraw()
	_update_cover()


## Title shown on the backdrop when the scene has no map.
func set_backdrop_title(text: String) -> void:
	_backdrop_title = text
	_backdrop.queue_redraw()


func set_banner(text: String) -> void:
	_banner = text
	_hud.queue_redraw()


## rows: PlayInitiative.public_order(); visible false hides the strip.
func set_initiative(rows: Array, round_no: int, p_visible: bool) -> void:
	_init_rows = rows
	_init_round = round_no
	_init_visible = p_visible
	_hud.queue_redraw()


func set_calibration(on: bool, px_per_mm: float = 3.0, cell_mm: float = 25.4) -> void:
	_calib_ppmm = maxf(0.2, px_per_mm)
	_calib_cell_mm = maxf(5.0, cell_mm)
	_calib.visible = on
	_calib.queue_redraw()
	_update_cover()   # playgap


func is_calibrating() -> bool:
	return _calib.visible

# ================================================================ handouts

## data: {title, caption, texture: Texture2D | null, bbcode: String}
func show_handout(data: Dictionary) -> void:
	_handout_data = data
	var tex: Variant = data.get("texture")
	_handout_img.texture = tex if tex is Texture2D else null
	_handout_img.visible = tex is Texture2D
	var bb := str(data.get("bbcode", ""))
	var atlas: Variant = data.get("atlas")
	_handout_atlas.visible = atlas is Dictionary
	if atlas is Dictionary:
		var section: Variant = (atlas as Dictionary).get("section")
		_handout_atlas.focus_rect = section if section is Rect2 else Rect2()
		_handout_atlas.show_map(str(atlas["campaign_id"]), str(atlas["map_id"]))
	_handout_card.visible = not (tex is Texture2D) and not _handout_atlas.visible
	_handout_text.text = _parchment_bbcode(bb)
	_handout_caption.text = str(data.get("caption", ""))
	_handout_caption.visible = not _handout_caption.text.is_empty()
	_handout.visible = true
	_layout_handout()
	if not App.is_headless():
		_handout.modulate.a = 0.0
		App.keep_smooth(0.35)
		var tw := _handout.create_tween()
		tw.tween_property(_handout, "modulate:a", 1.0, 0.25)


## Markdown BBCode is coloured / sized for the dark app theme: re-ink it for the parchment card
## and scale heading sizes to the TV text size.
func _parchment_bbcode(bb: String) -> String:
	var re := RegEx.new()
	re.compile("\\[color=[^\\]]*\\]")
	bb = re.sub(bb, "[color=#%s]" % AppLooks.tv_color("ink_accent").to_html(false), true)
	re.compile("\\[font_size=(\\d+)\\]")
	var factor := 32.0 * k() / 15.0
	var out := ""
	var last := 0
	for m in re.search_all(bb):
		out += bb.substr(last, m.get_start() - last) + "[font_size=%d]" % int(round(float(m.get_string(1)) * factor))
		last = m.get_end()
	return out + bb.substr(last)


## The world map glides to another section (0..1 of its picture, empty = the whole picture).
func glide_atlas(section: Rect2) -> void:
	if _handout_atlas.visible:
		_handout_atlas.glide(section)


## Width / height of the area that shows a world map.
func atlas_aspect() -> float:
	var l := logical_size()
	var m := 96.0 * k()
	var cap := 60.0 * k()
	return (l.x - m) / maxf(1.0, l.y - m - cap - (AppDesign.edge_of_window() * _design_k() if AppDesign.rich() else 0.0))


func clear_handout() -> void:
	_handout_data = {}
	_handout.visible = false
	_handout_img.texture = null


func is_handout_visible() -> bool:
	return _handout.visible


func _layout_handout() -> void:
	if _handout == null:
		return
	var l := logical_size()
	var kk := k()
	var m := 48.0 * kk
	var cap_h := 0.0
	var font := get_theme_default_font()
	if _handout_caption.visible:
		_handout_caption.add_theme_font_size_override("font_size", int(34 * kk))
		_handout_caption.add_theme_color_override("font_color", Color("#e7e9ee"))
		cap_h = 60.0 * kk
		_handout_caption.position = Vector2(m, l.y - m * 0.6 - cap_h)
		_handout_caption.size = Vector2(l.x - m * 2.0, cap_h)
	# the design's frame stands in the margin; above a caption it needs its own room
	var fr := AppDesign.edge_of_window() * _design_k() if AppDesign.rich() else 0.0
	_handout_img.position = Vector2(m, m)
	_handout_img.size = Vector2(l.x - m * 2.0, l.y - m * 2.0 - cap_h - (fr if cap_h > 0.0 else 0.0))
	_handout_atlas.position = _handout_img.position
	_handout_atlas.size = _handout_img.size
	_handout_atlas.pin_scale = 1.6 * kk / maxf(0.01, UI.scale)
	_handout_atlas.queue_redraw()
	_handout_frame.size = l
	_handout_frame.queue_redraw()
	var card_w := minf(l.x - m * 2.0, 1200.0 * kk)
	if l.y > l.x:
		card_w = l.x - m * 2.0       # portrait (rotated 90° / 270°): use the full width
	_handout_card.add_theme_stylebox_override("panel", _paper_style(kk))
	_handout_card.position = Vector2((l.x - card_w) * 0.5, m)
	_handout_card.size = Vector2(card_w, l.y - m * 2.0 - cap_h)
	_handout_text.add_theme_font_size_override("normal_font_size", int(32 * kk))
	_handout_text.add_theme_font_size_override("bold_font_size", int(32 * kk))
	_handout_text.add_theme_font_size_override("italics_font_size", int(32 * kk))
	_handout_text.add_theme_font_size_override("bold_italics_font_size", int(32 * kk))
	_handout_text.add_theme_font_size_override("mono_font_size", int(28 * kk))
	_handout_text.add_theme_color_override("default_color", AppLooks.tv_color("ink") if ArtPacks.find("tokens", "paper").is_empty() else Color("#2a2018"))
	_handout_text.add_theme_constant_override("line_separation", int(8 * kk))
	if font != null:
		_handout_text.add_theme_font_override("normal_font", font)


## Scale of the design's parts on the player display (in steps: every size is drawn anew).
func _design_k(factor: float = 1.6) -> float:
	return maxf(0.5, snappedf(k() * factor, 0.1))


## The design's frame around the picture or map of a handout (in the margin, so the picture keeps its size).
func _draw_handout_frame(ci: Control) -> void:
	if not AppDesign.rich() or not AppDesign.has("window"):
		return
	var r := Rect2(_handout_img.position, _handout_img.size)
	if _handout_img.visible and _handout_img.texture != null:
		var t := _handout_img.texture.get_size()
		var fit := t * minf(r.size.x / maxf(1.0, t.x), r.size.y / maxf(1.0, t.y))
		r = Rect2(r.get_center() - fit * 0.5, fit)
	elif not _handout_atlas.visible:
		return
	var dk := _design_k()
	AppDesign.draw_window(ci, r.grow(roundf(AppDesign.edge_of_window() * dk)), dk)


## The picture style may bring a paper of its own (tokens/paper).
func _paper_style(kk: float) -> StyleBox:
	var paper := Library.get_texture(ArtPacks.find("tokens", "paper"))
	if paper != null:
		var st := StyleBoxTexture.new()
		st.texture = paper
		st.set_content_margin_all(64.0 * kk)
		return st
	var part := "card" if AppDesign.rich() else "card.light"
	if not AppDesign.has(part):
		return _card_style(kk)
	var b := AppDesign.box(part, "", null, AppDesign.paper_vars(), _design_k())
	b.set_content_margin_all(56.0 * kk)
	return b


static func _card_style(kk: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = AppLooks.tv_color("paper")
	sb.border_color = AppLooks.tv_color("paper_border")
	sb.set_border_width_all(maxi(1, int(3 * kk)))
	sb.set_corner_radius_all(int(10 * kk))
	sb.set_content_margin_all(48.0 * kk)
	sb.shadow_color = Color(0, 0, 0, 0.6)
	sb.shadow_size = int(24 * kk)
	return sb

# ================================================================ drawing

func _font() -> Font:
	var f := get_theme_default_font()
	return f if f != null else ThemeDB.fallback_font


func _text_center(ci: Control, text: String, y: float, px: float, col: Color, max_w: float = -1.0, f: Font = null) -> void:
	if f == null:
		f = _font()
	var fs := maxi(8, int(px))
	var w := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var lim := max_w if max_w > 0.0 else ci.size.x * 0.9
	while w > lim and fs > 10:
		fs = int(fs * 0.9)
		w = f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	ci.draw_string(f, Vector2((ci.size.x - w) * 0.5, y + f.get_ascent(fs) * 0.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)


## Big titles are written in the design's heading face.
func _title_font() -> Font:
	return AppDesign.heading_font(_font()) if AppDesign.rich() else null


## Distance of the strips at the edge: clear of the window frame while that is drawn (no map).
func _hud_margin(kk: float) -> float:
	return 24.0 * kk if _map_rect.visible or not AppDesign.rich() else maxf(24.0 * kk, AppDesign.edge_of_window() * _design_k(1.8) + 12.0 * kk)


func _draw_backdrop(ci: Control) -> void:
	ci.draw_rect(Rect2(Vector2.ZERO, ci.size), AppLooks.tv_color("backdrop"))
	if not _map_rect.visible:
		_draw_title(ci, _backdrop_title)


## Theater of the mind: quiet vignette + title.
func _draw_title(ci: Control, title: String) -> void:
	var kk := k()
	var c := ci.size * 0.5
	for i in 6:
		var r := ci.size.y * (0.75 - i * 0.1)
		ci.draw_circle(c, r, Color(AppTheme.ACCENT, 0.012 + i * 0.004))
	AppDesign.draw_window(ci, Rect2(Vector2.ZERO, ci.size), _design_k(1.8))
	if not title.is_empty():
		_text_center(ci, title, c.y, 72 * kk, Color(0.91, 0.9, 0.87, 0.9), -1.0, _title_font())
		_draw_rule(ci, Vector2(c.x, c.y + 71 * kk), 180 * kk, kk)


func _draw_ready(ci: Control) -> void:
	ci.draw_rect(Rect2(Vector2.ZERO, ci.size), AppLooks.tv_color("backdrop"))
	var kk := k()
	var c := ci.size * 0.5
	if _ready_tex != null and _ready_tex.get_width() > 0 and _ready_tex.get_height() > 0:
		# the GM's own pause picture fills the screen (cut where it stands over), darkened so the titles stay readable
		var ts := _ready_tex.get_size()
		var f := maxf(ci.size.x / ts.x, ci.size.y / ts.y)
		var part := ci.size / f
		ci.draw_texture_rect_region(_ready_tex, Rect2(Vector2.ZERO, ci.size), Rect2((ts - part) * 0.5, part))
		ci.draw_rect(Rect2(Vector2.ZERO, ci.size), Color(0, 0, 0, 0.45))
	else:
		for i in 6:
			ci.draw_circle(c, ci.size.y * (0.8 - i * 0.11), Color(AppTheme.ACCENT, 0.014 + i * 0.005))
	AppDesign.draw_window(ci, Rect2(Vector2.ZERO, ci.size), _design_k(1.8))
	if float(_break[0]) > 0.0:
		_draw_break(ci, c, kk)
		return
	if not _ready_sub.is_empty():
		_text_center(ci, _ready_sub.to_upper(), c.y - 110 * kk, 34 * kk, AppTheme.ACCENT)
	_text_center(ci, _ready_title if not _ready_title.is_empty() else tr("Ready"), c.y, 96 * kk, Color("#f1efe9"), -1.0, _title_font())
	_draw_rule(ci, Vector2(c.x, c.y + 87 * kk), 220 * kk, kk)
	_text_center(ci, tr("We'll begin shortly …"), c.y + 150 * kk, 30 * kk, Color(0.6, 0.63, 0.69))


## A ring that empties around the time that is left, below it when the game goes on.
func _draw_break(ci: Control, c: Vector2, kk: float) -> void:
	var left := maxi(0, ceili(float(_break[0]) - Time.get_unix_time_from_system()))
	var r := 250.0 * kk
	var line := maxf(2.0, 10.0 * kk)
	var white := Color("#f1efe9")
	var mid := c - Vector2(0, 20 * kk)
	if not _ready_sub.is_empty():
		_text_center(ci, _ready_sub.to_upper(), mid.y - r - 70 * kk, 34 * kk, AppTheme.ACCENT)
	ci.draw_circle(mid, r, Color(0, 0, 0, 0.25), true, -1.0, true)
	ci.draw_arc(mid, r, 0.0, TAU, 128, Color(white, 0.14), line, true)
	if left > 0:
		ci.draw_arc(mid, r, -PI * 0.5, -PI * 0.5 + TAU * clampf(left / maxf(1.0, float(_break[1])), 0.0, 1.0), 128, AppTheme.ACCENT, line, true)
		_text_center(ci, tr("Break"), mid.y - 105 * kk, 40 * kk, Color(white, 0.75), -1.0, _title_font())
		_text_center(ci, PlayBreak.clock(left), mid.y + 10 * kk, 150 * kk, white, r * 1.7)
		_text_center(ci, tr("On at %s") % _break[2], mid.y + 135 * kk, 32 * kk, Color(white, 0.75))
	else:
		_text_center(ci, tr("We'll go on"), mid.y - 30 * kk, 62 * kk, white, r * 1.7, _title_font())
		_text_center(ci, tr("in a moment"), mid.y + 45 * kk, 40 * kk, Color(white, 0.75), r * 1.7)


## The pairing codes: the party code large on the left (alone: in the middle), the characters' codes in a grid right of
## it, each on a white card with its name below.
## Where the codes' band lies on the stage: along the lower edge, the picture above it stays in sight.
func qr_band(stage: Vector2) -> Rect2:
	var h := stage.y * 0.3
	return Rect2(0, stage.y - h, stage.x, h)


## The players' codes as a band over the running picture: the party's code first, then one per character.
func _draw_qr(ci: Control) -> void:
	if _qr_items.is_empty():
		return
	var kk := k()
	var band := qr_band(ci.size)
	var bg := AppLooks.tv_color("backdrop")
	ci.draw_rect(band, Color(bg, 0.9))
	ci.draw_rect(Rect2(band.position, Vector2(band.size.x, maxf(1.0, 2 * kk))), Color(AppTheme.ACCENT, 0.7))
	var pad := 22.0 * kk
	var title_fs := maxi(10, int(26 * kk))
	var tf := _title_font()
	var title_h := tf.get_height(title_fs)
	ci.draw_string(tf, Vector2(band.position.x + pad, band.position.y + pad * 0.6 + tf.get_ascent(title_fs)), tr("Scan with your phone"),
		HORIZONTAL_ALIGNMENT_LEFT, -1, title_fs, Color("#f1efe9"))
	var label_h := 34.0 * kk
	var area := Rect2(band.position.x + pad, band.position.y + pad * 0.6 + title_h + 8.0 * kk, band.size.x - pad * 2.0, 0)
	area.size.y = band.end.y - area.position.y - pad * 0.4
	var items: Array = _qr_items.filter(func(e: Dictionary) -> bool: return bool(e["party"]))
	items.append_array(_qr_items.filter(func(e: Dictionary) -> bool: return not bool(e["party"])))
	var n := items.size()
	var gap := 18.0 * kk
	var side := minf(area.size.y - label_h, (area.size.x - gap * (n - 1)) / n)
	if side <= 4.0:
		return
	var x := area.position.x + (area.size.x - (side * n + gap * (n - 1))) * 0.5
	for i in n:
		_draw_code(ci, items[i], Rect2(x + i * (side + gap), area.position.y, side, side), 22 * kk, kk)


func _draw_code(ci: Control, e: Dictionary, r: Rect2, font_px: float, kk: float) -> void:
	var card := StyleBoxFlat.new()
	card.bg_color = Color.WHITE
	card.set_corner_radius_all(int(10 * kk))
	ci.draw_style_box(card, r)
	var tex: Texture2D = e["tex"]
	if tex != null:
		var pad := r.size.x * 0.03
		ci.draw_texture_rect(tex, Rect2(r.position + Vector2(pad, pad), r.size - Vector2(pad, pad) * 2.0), false)
	var f := _font()
	var fs := maxi(10, int(font_px))
	var text := str(e["label"])
	var w := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	while w > r.size.x and fs > 10:
		fs = int(fs * 0.9)
		w = f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	ci.draw_string(f, Vector2(r.position.x + (r.size.x - w) * 0.5, r.end.y + f.get_ascent(fs) + 8.0 * kk), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
		AppTheme.ACCENT if bool(e["party"]) else Color("#f1efe9"))


## Short line under a title, with the design's gem in its middle.
func _draw_rule(ci: Control, c: Vector2, w: float, kk: float) -> void:
	if not AppDesign.rich() or not AppDesign.has("sep_gem"):
		ci.draw_rect(Rect2(c.x - w * 0.5, c.y - 1.5 * kk, w, maxf(1.0, 3 * kk)), AppTheme.ACCENT)
		return
	var gem := AppDesign.tex("sep_gem", "", {}, _design_k(2.2))
	var s := gem.get_size()
	for dir: float in [-1.0, 1.0]:
		ci.draw_line(c + Vector2(dir * s.x * 0.55, 0), c + Vector2(dir * (s.x * 0.55 + w * 0.6), 0), Color(AppDesign.color("line"), 0.8), maxf(1.0, 2 * kk))
	ci.draw_texture(gem, (c - s * 0.5).round())


func _draw_blackout(ci: Control) -> void:
	ci.draw_rect(Rect2(Vector2.ZERO, ci.size), Color.BLACK)
	if not _blackout_text.is_empty():
		_text_center(ci, _blackout_text, ci.size.y * 0.5, 80 * k(), Color(0.86, 0.85, 0.82))


## The opaque layer is above the live map, weather and freeze, but below
## explicitly sent handouts, dice, blackout and calibration.
func show_publication(snapshot: Dictionary) -> void:
	_publication = snapshot
	_published.visible = true
	_published.queue_redraw()
	_hud.queue_redraw()
	_update_cover()


## The players see the map itself again.
func hide_publication() -> void:
	_publication = {}
	_published.visible = false
	_hud.queue_redraw()
	_update_cover()


func render_publication() -> void:
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	stage_changed()


func public_hud() -> Dictionary:
	return {"banner": _banner, "rows": _init_rows.duplicate(true), "round": _init_round, "initiative": _init_visible,
		"backdrop": _backdrop_title}


func _draw_publication(ci: Control) -> void:
	ci.draw_rect(Rect2(Vector2.ZERO, ci.size), Color.BLACK)
	var tex := _publication.get("texture") as Texture2D
	if tex != null:
		var ratio := ci.size / tex.get_size()
		var extent := tex.get_size() * minf(ratio.x, ratio.y)
		ci.draw_texture_rect(tex, Rect2((ci.size - extent) * 0.5, extent), false)
	elif not _publication.is_empty():
		ci.draw_rect(Rect2(Vector2.ZERO, ci.size), AppLooks.tv_color("backdrop"))
		_draw_title(ci, str(_publication.backdrop))


func _draw_hud(ci: Control) -> void:
	if _published.visible:
		if not _publication.is_empty():
			_paint_hud(ci, _publication.banner, _publication.rows, _publication.round, _publication.initiative)
	else:
		_paint_hud(ci, _banner, _init_rows, _init_round, _init_visible)


func _paint_hud(ci: Control, banner: String, order: Array, round_no: int, show_order: bool) -> void:
	var kk := k()
	var f := _font()
	var gap := _hud_margin(kk)
	if not banner.is_empty():
		var fs := int(40 * kk)
		var w := f.get_string_size(banner, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var pad := 28.0 * kk
		var r := Rect2((ci.size.x - w) * 0.5 - pad, gap, w + pad * 2.0, 68 * kk)
		_pill(ci, r, Color(0.04, 0.045, 0.06, 0.82), Color(AppTheme.ACCENT, 0.9), kk)
		ci.draw_string(f, Vector2(r.position.x + pad, r.position.y + r.size.y * 0.5 + f.get_ascent(fs) * 0.36), banner, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, pill_text(pill_bg()))
	if show_order and not order.is_empty():
		var fs2 := int(30 * kk)
		var row_h := 52.0 * kk
		var names := PackedStringArray()
		for r0: Variant in order:
			names.append(str((r0 as Dictionary).get("name", "")))
		var w2 := init_box_width(names, f, fs2, ci.size.x)
		var head := 54.0 * kk
		var rows := mini(order.size(), int((ci.size.y - 32 * kk - gap * 2.0 - head) / row_h))
		# keep the current combatant inside the visible window of rows
		var first := 0
		for i in order.size():
			if bool((order[i] as Dictionary).get("current", false)):
				first = clampi(i - 1, 0, maxi(0, order.size() - rows))
		var box := Rect2(ci.size.x - w2 - gap, gap, w2, head + rows * row_h + 12 * kk)
		_pill(ci, box, Color(0.04, 0.045, 0.06, 0.84), Color(1, 1, 1, 0.12), kk)
		var title_text := tr("Initiative") if round_no <= 0 else tr("Round %d") % round_no
		ci.draw_string(f, box.position + Vector2(20 * kk, head * 0.5 + f.get_ascent(int(24 * kk)) * 0.4), title_text.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, int(24 * kk), AppTheme.ACCENT)
		for n in rows:
			var row: Dictionary = order[first + n]
			var rr := Rect2(box.position.x + 8 * kk, box.position.y + head + n * row_h, w2 - 16 * kk, row_h - 6 * kk)
			var cur := bool(row.get("current", false))
			var dead := bool(row.get("dead", false))
			if cur:
				ci.draw_style_box(_flat(Color(AppTheme.ACCENT, 0.95), (8.0 if AppDesign.radius < 0.0 else minf(8.0, AppDesign.radius)) * kk), rr)
			var ink := pill_text(pill_bg())
			var col := AppTheme.readable_on(AppTheme.ACCENT) if cur else (Color(ink, 0.4) if dead else ink)
			var dot := Color("#4c9be8") if str(row.get("kind", "")) == "pc" else (Color("#9aa1b0") if str(row.get("kind", "")) == "npc" else Color("#d2524a"))
			ci.draw_circle(rr.position + Vector2(18 * kk, rr.size.y * 0.5), 7 * kk, Color(dot, 0.4 if dead else 1.0))
			var hp := str(row.get("hp", ""))
			var hp_w := f.get_string_size(hp, HORIZONTAL_ALIGNMENT_LEFT, -1, int(22 * kk)).x if not hp.is_empty() else 0.0
			var name_w := rr.size.x - 48 * kk - hp_w - (12 * kk if hp_w > 0.0 else 0.0)
			var base_y := rr.position.y + rr.size.y * 0.5 + f.get_ascent(fs2) * 0.36
			ci.draw_string(f, Vector2(rr.position.x + 36 * kk, base_y), fit_name(str(row.get("name", "")), f, fs2, name_w), HORIZONTAL_ALIGNMENT_LEFT, -1, fs2, col)
			if dead:
				var tw := minf(name_w, f.get_string_size(str(row.get("name", "")), HORIZONTAL_ALIGNMENT_LEFT, -1, fs2).x)
				ci.draw_line(Vector2(rr.position.x + 36 * kk, rr.position.y + rr.size.y * 0.5), Vector2(rr.position.x + 36 * kk + tw, rr.position.y + rr.size.y * 0.5), col, maxf(1.0, 2 * kk))
			if hp_w > 0.0:
				ci.draw_string(f, Vector2(rr.end.x - hp_w - 12 * kk, base_y - 2 * kk), hp, HORIZONTAL_ALIGNMENT_LEFT, -1, int(22 * kk), Color(col, 0.75))


func _flat(col: Color, radius: float, border: Color = Color.TRANSPARENT, bw: float = 0.0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(int(radius))
	if bw > 0.0:
		sb.border_color = border
		sb.set_border_width_all(maxi(1, int(bw)))
	return sb


## Ground of the boxes on the TV (banner, initiative): the design's popup box when it has one, else a dark glass.
static func pill_bg() -> Color:
	return AppTheme.SURFACE2 if AppDesign.has("popup") else Color(0.04, 0.045, 0.06)


## Text on those boxes: readable on their ground in every design (light designs have a light popup box).
static func pill_text(bg: Color) -> Color:
	return AppTheme.readable_on(bg)


## Width of the initiative box on the TV: room for the longest name (and the hit points), at least the classic 380 px
## (at 1×), at most 40 % of the TV.
static func init_box_width(names: PackedStringArray, font: Font, size_px: int, tv_width: float) -> float:
	var longest := 0.0
	for n: String in names:
		longest = maxf(longest, font.get_string_size(n, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x)
	var want := maxf(size_px * 12.67, longest + size_px * 4.5)
	return minf(want, tv_width * 0.4)


## A name that fits `width`: as it is, or cut with "…" (the box is at most 40 % of the TV).
static func fit_name(name: String, font: Font, size_px: int, width: float) -> String:
	if font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x <= width:
		return name
	var n := name.length()
	while n > 1 and font.get_string_size(name.left(n).strip_edges() + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x > width:
		n -= 1
	return name.left(n).strip_edges() + "…"


func _pill(ci: Control, r: Rect2, bg: Color, border: Color, kk: float) -> void:
	if AppDesign.has("popup"):
		var b := AppDesign.box("popup", "", null, {}, _design_k(1.3))
		b.modulate_color.a = 0.93
		ci.draw_style_box(b, r)
		return
	ci.draw_style_box(_flat(bg, 14 * kk, border, 2 * kk), r)


func _draw_calibration(ci: Control) -> void:
	var kk := k()
	var f := _font()
	ci.draw_rect(Rect2(Vector2.ZERO, ci.size), Color("#101216"))
	var mm := _calib_ppmm
	var cell := _calib_cell_mm * mm
	# grid of physical cells over the whole screen
	var grid_col := Color(1, 1, 1, 0.13)
	var x := fmod(ci.size.x * 0.5, cell)
	while x < ci.size.x:
		ci.draw_line(Vector2(x, 0), Vector2(x, ci.size.y), grid_col, 1.0)
		x += cell
	var y := fmod(ci.size.y * 0.5, cell)
	while y < ci.size.y:
		ci.draw_line(Vector2(0, y), Vector2(ci.size.x, y), grid_col, 1.0)
		y += cell
	# one highlighted cell in the centre
	var c := Vector2(ci.size.x * 0.12, ci.size.y * 0.7)
	var cell_rect := Rect2(c.x, c.y, cell, cell)
	ci.draw_rect(cell_rect, Color(0.88, 0.66, 0.29, 0.25))
	ci.draw_rect(cell_rect, AppTheme.ACCENT, false, maxf(2.0, 3 * kk))
	ci.draw_string(f, cell_rect.position + Vector2(6 * kk, cell + 30 * kk), tr("1 cell = %s mm") % PlayCalibration.fmt(_calib_cell_mm), HORIZONTAL_ALIGNMENT_LEFT, -1, int(24 * kk), AppTheme.ACCENT)
	# horizontal ruler: as many full 100 mm as fit (max 300)
	# the test square of PlayCalibrationQuick: 100 × 100 mm, ticks every 10 mm, in the middle of the screen
	var side := PlayCalibrationQuick.SQUARE_MM * mm
	var sq := Rect2(ci.size * 0.5 - Vector2(side, side) * 0.5, Vector2(side, side))
	ci.draw_rect(sq, Color("#101216"))
	ci.draw_rect(sq, Color("#f1efe9"), false, maxf(2.0, 3.0 * kk))
	for i in range(1, 10):
		var t := i * 10.0 * mm
		var long := (14.0 if i == 5 else 8.0) * kk
		for e: Array in [[sq.position + Vector2(t, 0), Vector2(0, long)], [sq.position + Vector2(0, t), Vector2(long, 0)], [sq.end - Vector2(t, 0), Vector2(0, -long)], [sq.end - Vector2(0, t), Vector2(-long, 0)]]:
			ci.draw_line(e[0], (e[0] as Vector2) + (e[1] as Vector2), Color("#f1efe9"), maxf(1.0, 2.0 * kk))
	_text_center(ci, tr("10 × 10 cm"), sq.get_center().y + 14 * kk, 40 * kk, AppTheme.ACCENT)
	_text_center(ci, tr("Measure one edge of the square and enter the length in Table Imp."), sq.position.y - 50 * kk, 32 * kk, Color("#f1efe9"))


func _ruler(ci: Control, a: Vector2, dir: Vector2, len_mm: float, mm: float, kk: float) -> void:
	var f := _font()
	var n := dir.orthogonal()
	var thick := 26.0 * kk
	var b := a + dir * len_mm * mm
	var r := Rect2(a, Vector2.ZERO).expand(b).expand(a - n * thick).expand(b - n * thick)
	ci.draw_rect(r, Color("#f1efe9"))
	var i := 0
	while i <= int(len_mm):
		var p := a + dir * i * mm
		var h := thick if i % 10 == 0 else (thick * 0.6 if i % 5 == 0 else thick * 0.35)
		if i % 5 == 0 or mm >= 3.0:
			ci.draw_line(p, p - n * h, Color("#101216"), maxf(1.0, kk * (2.0 if i % 10 == 0 else 1.0)))
		if i % 50 == 0:
			var tp := p + n * 30 * kk + (Vector2(-14 * kk, 0) if dir.x > 0.5 else Vector2(14 * kk, 34 * kk))
			if dir.y > 0.5:
				tp = p + Vector2(14 * kk, 9 * kk)
			ci.draw_string(f, tp, str(i), HORIZONTAL_ALIGNMENT_LEFT, -1, int(24 * kk), Color("#f1efe9"))
		i += 1

# ================================================================ input

func _unhandled_key_input(event: InputEvent) -> void:
	var e := event as InputEventKey
	if e != null and e.pressed and not e.echo and e.keycode == KEY_ESCAPE:
		close_requested.emit()
