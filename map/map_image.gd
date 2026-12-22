class_name MapImage
extends Node2D
## A big background image of a map (Model.map_image()). The texture is loaded asynchronously and
## sliced into <= CHUNK px sprites: every chunk is its own CanvasItem, so each one can receive
## 15 lights (Godot's per-item limit) and huge images stay safe.
##
## Video maps: if the asset is a library item of kind "video", the node owns a VideoPlayback and
## all chunk sprites show regions of its ONE texture (same lighting / fog / chunk rules as images).
## The video is drawn at the item's meta.w x meta.h (the size of the original video), looped and
## muted unless the map_image has "video_audio": true. MapView decides when it plays
## (set_video_playing) — nothing is decoded while the map is hidden or the video is off screen.

signal loaded

const CHUNK := 2048

var data: Dictionary = {}
## Set by the owner (MapView.audio_active): false silences the video's audio track.
var audio_enabled := true: set = set_audio_enabled

var _asset := ""
var _tex_size := Vector2.ZERO
var _missing := false
var _is_video := false
var _video: VideoPlayback
var _video_playing := false
var _tex: Texture2D
var _label: MapItemLabel   # wave 10 (assets)


func setup(d: Dictionary) -> void:
	data = d
	position = Store.v2(d.get("pos", [0, 0]))
	rotation = deg_to_rad(Store.f(d.get("rotation", 0.0)))
	_apply_xform()
	# wave 10 (assets): a single map picture hidden from the players (GM only); interact (D12): semi-transparent for the GM
	var gm := bool(d.get("gm_only", false))
	modulate = Color(1, 1, 1, clampf(Store.f(d.get("opacity", 1.0), 1.0), 0.0, 1.0) * (MapView.GM_HIDDEN_ALPHA if gm else 1.0))
	visibility_layer = 2 if gm else 1
	var id := str(d.get("asset_id", ""))
	if id != _asset:
		_asset = id
		_clear()
		_missing = id.is_empty()
		_is_video = MapAssets.kind(id) == "video"
		if _is_video:
			_open_video(id)
		elif not id.is_empty():
			MapAssets.request_texture(id, self, &"_on_texture", true)
	_apply_video_audio()
	_update_label()
	queue_redraw()


## Position / rotation / scale (+ stretch, + wave 10 flip about the picture's middle: pos stays the top-left corner of
## the shown picture).
func _apply_xform() -> void:
	var d := data
	position = Store.v2(d.get("pos", [0, 0]))
	rotation = deg_to_rad(Store.f(d.get("rotation", 0.0)))
	var sc := maxf(0.001, Store.f(d.get("scale", 1.0), 1.0))
	scale = Vector2(sc, sc)
	# wave 7: non-uniform "stretch to map" factor (Model.map_image().stretch, default [1, 1])
	if d.get("stretch") is Array:
		var st := Store.v2(d["stretch"], Vector2.ONE)
		if st.x > 0.0 and st.y > 0.0:
			scale = Vector2(sc * st.x, sc * st.y)
	var fh := bool(d.get("flip_h", false))
	var fv := bool(d.get("flip_v", false))
	if fh or fv:
		var shown := get_size() * scale
		position += Vector2(shown.x if fh else 0.0, shown.y if fv else 0.0).rotated(rotation)
		scale = Vector2(-scale.x if fh else scale.x, -scale.y if fv else scale.y)


## wave 10 (assets): the canvas label under the picture (data.label).
func _update_label() -> void:
	var txt := str(data.get("label", "")).strip_edges()
	if txt.is_empty():
		if _label != null and is_instance_valid(_label):
			_label.visible = false
		return
	if _label == null or not is_instance_valid(_label):
		_label = MapItemLabel.new()
		add_child(_label)
	var cell := 100.0
	var mv := _map_view()
	if mv != null:
		cell = mv.get_cell_px()
	_label.place(self, txt, get_bounds(), cell)


func _map_view() -> MapView:
	var n: Node = get_parent()
	while n != null:
		if n is MapView:
			return n
		n = n.get_parent()
	return null


## Re-request the texture (the library image changed); rebuilds only if the texture differs.
func reload_asset() -> void:
	if _asset.is_empty():
		return
	if _is_video or MapAssets.kind(_asset) == "video":
		_asset = ""
		setup(data)
		return
	MapAssets.request_texture(_asset, self, &"_on_reload_texture", true)


## The map is shown now: a picture still waiting for its turn moves to the front (it arrives once, as asked for).
func hurry() -> void:
	if not _asset.is_empty() and not _is_video and not _missing and not is_loaded() and Library.has_item(_asset):
		Library.request_texture(_asset, func(_tex2: Variant) -> void: pass, 0, true)


func _on_reload_texture(tex: Texture2D, id: String) -> void:
	if id == _asset and tex != _tex:
		_on_texture(tex, id)


func _clear() -> void:
	if _video != null:
		_video.close()
		_video = null
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_label = null
	_tex_size = Vector2.ZERO


func _on_texture(tex: Texture2D, id: String) -> void:
	if id != _asset or _is_video:
		return
	_clear()
	_missing = tex == null
	_tex = tex
	if tex != null:
		var ts := MapAssets.texture_scale(id)
		_tex_size = tex.get_size() * ts
		_build_chunks(tex, Vector2(ts, ts), Vector2i(CHUNK, CHUNK), CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS)
	if bool(data.get("flip_h", false)) or bool(data.get("flip_v", false)):
		_apply_xform()   # the real size is known now (flip pivot)
	_update_label()
	queue_redraw()
	loaded.emit()


## Slice `tex` into sprites showing `step` texture px each (region rects of the same texture),
## drawn `ts` times larger.
func _build_chunks(tex: Texture2D, ts: Vector2, step: Vector2i, filter: CanvasItem.TextureFilter) -> void:
	var w := tex.get_width()
	var h := tex.get_height()
	var step_x := maxi(16, step.x)
	var step_y := maxi(16, step.y)
	var y := 0
	while y < h:
		var ch := mini(step_y, h - y)
		var x := 0
		while x < w:
			var cw := mini(step_x, w - x)
			var spr := Sprite2D.new()
			spr.texture = tex
			spr.centered = false
			spr.region_enabled = true
			spr.region_rect = Rect2(x, y, cw, ch)
			spr.position = Vector2(x, y) * ts
			spr.scale = ts
			spr.texture_filter = filter
			add_child(spr)
			x += cw
		y += ch

# ---------------------------------------------------------------- video

func _open_video(id: String) -> void:
	var path := MapAssets.video_path(id)
	_video = VideoPlayback.new()
	_video.name = "Video"
	_video.loop = true
	_video.muted = true
	add_child(_video)
	if path.is_empty() or not _video.open(path):
		remove_child(_video)
		_video.queue_free()
		_video = null
		_missing = true
		loaded.emit.call_deferred()
		return
	var tex := _video.get_texture()
	var frame := Vector2(tex.get_size())
	if frame.x <= 0.0 or frame.y <= 0.0:
		frame = Vector2(_video.get_video_size())        # headless: dummy textures have no size
	var shown := MapAssets.image_size(id)
	if shown.x <= 0.0 or shown.y <= 0.0:
		shown = Vector2(_video.get_display_size())
	_tex_size = shown
	if tex.get_width() > 0 and tex.get_height() > 0:
		# a small video stretched over a big map still needs <= CHUNK map px per sprite (light limit)
		var ts := shown / frame
		var step := Vector2i(int(floor(CHUNK / maxf(ts.x, 0.001))), int(floor(CHUNK / maxf(ts.y, 0.001))))
		_build_chunks(tex, ts, step, CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS if _video.has_mipmaps() else CanvasItem.TEXTURE_FILTER_LINEAR)
	if _video_playing:
		_video.play()
	loaded.emit.call_deferred()


func is_video() -> bool:
	return _is_video


## The playback node of a video image (null for images or when the file is missing).
func get_video() -> VideoPlayback:
	return _video


## True if the video has an audio track the map wants to hear ("video_audio": true).
func wants_audio() -> bool:
	return _video != null and bool(data.get("video_audio", false)) and _video.has_audio()


## Called by MapView: play while the map is shown and the video is on screen, pause otherwise.
func set_video_playing(on: bool) -> void:
	_video_playing = on
	if _video == null:
		return
	if on and not _video.is_playing():
		_video.play()
	elif not on and _video.is_playing():
		_video.pause()


func is_video_playing() -> bool:
	return _video != null and _video.is_playing()


func set_audio_enabled(on: bool) -> void:
	audio_enabled = on
	_apply_video_audio()


func _apply_video_audio() -> void:
	if _video == null:
		return
	var on := audio_enabled and wants_audio()
	if on:
		MapAudio.ensure_buses()
		_video.audio_bus = MapAudio.BUS
		_video.volume = clampf(Store.f(data.get("video_volume", 1.0), 1.0), 0.0, 1.0)
	if _video.muted == on:
		_video.muted = not on

# ---------------------------------------------------------------- geometry

## Unscaled pixel size (texture size once loaded, library meta before, a default otherwise).
func get_size() -> Vector2:
	if _tex_size != Vector2.ZERO:
		return _tex_size
	var s := MapAssets.image_size(_asset)
	return s if s.x > 0.0 and s.y > 0.0 else Vector2(1000, 700)


func is_loaded() -> bool:
	return _tex_size != Vector2.ZERO


func chunk_count() -> int:
	var n := 0
	for c in get_children():
		if c is Sprite2D:
			n += 1
	return n


## Map-space bounding rect (rotation included).
func get_bounds() -> Rect2:
	return get_transform() * Rect2(Vector2.ZERO, get_size())


func contains(map_pos: Vector2) -> bool:
	return Rect2(Vector2.ZERO, get_size()).has_point(get_transform().affine_inverse() * map_pos)


func _draw() -> void:
	if not _missing:
		return
	var r := Rect2(Vector2.ZERO, get_size())
	draw_rect(r, Color(0.16, 0.17, 0.2, 0.9))
	draw_rect(r, Color(0.9, 0.35, 0.35, 0.9), false, 4.0)
	draw_line(r.position, r.end, Color(0.9, 0.35, 0.35, 0.5), 3.0)
	draw_line(Vector2(r.end.x, 0), Vector2(0, r.end.y), Color(0.9, 0.35, 0.35, 0.5), 3.0)
	draw_string(ThemeDB.fallback_font, Vector2(24, 64), tr("Video missing") if _is_video else tr("Image missing"), HORIZONTAL_ALIGNMENT_LEFT, -1, 40, Color(1, 1, 1, 0.8))
