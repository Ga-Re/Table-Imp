class_name PlayerColors
extends RefCounted
## A very small copy of the players' picture, for lights around their display. Asked for a few times a second at most: the picture
## is shrunk on the graphics card and read back without waiting for it. What counts is what was presented to them (PlayPresentation), never
## the map the GM is still preparing.

const SIZE := Vector2i(32, 18)

static var _vp: SubViewport
static var _tex: TextureRect
static var _busy := 0                    # ms since when a picture is on its way (0 = none)


## cb(image: Image) one or two frames later; nothing when the display is closed or black, nothing was presented yet or another picture is on its way.
static func ask(cb: Callable) -> void:
	var win := Play.window
	if not is_instance_valid(win) or not win.visible or bool(Play.tv.get("blackout", false)) or App.is_headless():
		return
	var seen: Texture2D = Play.presentation.picture.get("texture") if Play.presentation.enabled and not Play.presentation.is_live() else win.player_viewport().get_texture()
	if seen == null:
		return
	var now := Time.get_ticks_msec()
	if _busy > 0 and now - _busy < 3000:
		return
	_busy = now
	if not is_instance_valid(_vp):
		_vp = SubViewport.new()
		_vp.size = SIZE
		_vp.disable_3d = true
		_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_tex = TextureRect.new()
		_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_tex.stretch_mode = TextureRect.STRETCH_SCALE
		_tex.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		_tex.size = Vector2(SIZE)
		_vp.add_child(_tex)
		(Engine.get_main_loop() as SceneTree).root.add_child(_vp)
	_tex.texture = seen
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if not is_instance_valid(_vp):
		_busy = 0
		return
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		_busy = 0
		cb.call(_vp.get_texture().get_image())
		return
	var rid := RenderingServer.texture_get_rd_texture(_vp.get_texture().get_rid())
	var err := rd.texture_get_data_async(rid, 0, func(data: PackedByteArray) -> void:
		_busy = 0
		if cb.is_valid() and data.size() >= SIZE.x * SIZE.y * 4:
			cb.call(Image.create_from_data(SIZE.x, SIZE.y, false, Image.FORMAT_RGBA8, data.slice(0, SIZE.x * SIZE.y * 4))))
	if err != OK:
		_busy = 0


static func quit() -> void:
	if is_instance_valid(_vp):
		_vp.queue_free()
	_vp = null
	_tex = null
	_busy = 0
