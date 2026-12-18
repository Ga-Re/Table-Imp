class_name AnimFrames
extends RefCounted
## The frames of one animated picture in memory, ready to draw: one mipmapped ImageTexture per frame (all the same
## size, blend already baked) and how long each is shown. Shared by everything that shows the picture (made and cached
## by Library.request_anim). Frames loop forever; the file's loop count is ignored on the map.
##   var frames := Library.request_anim(id, 384, func(f: AnimFrames) -> void: …)
##   sprite.texture = frames.texture_at(time)     # swap only when frame_at(time) changes

var textures: Array[Texture2D] = []
var delays := PackedFloat32Array()     # seconds per frame
var total := 0.0                       # sum of delays (> 0 once set up)
var size := Vector2i.ZERO
var bytes := 0                         # memory the library counts for these frames
var _ends := PackedFloat64Array()      # cumulative end time of every frame


## Fill from textures and delays (seconds). Delays <= 0 count as 0.1 s.
func setup(p_textures: Array[Texture2D], p_delays: PackedFloat32Array) -> void:
	textures = p_textures
	delays = PackedFloat32Array()
	_ends = PackedFloat64Array()
	total = 0.0
	for i in textures.size():
		var d := p_delays[i] if i < p_delays.size() else 0.1
		if d <= 0.0:
			d = 0.1
		delays.append(d)
		total += d
		_ends.append(total)
	if total <= 0.0:
		total = 0.1
	size = Vector2i(textures[0].get_width(), textures[0].get_height()) if not textures.is_empty() else Vector2i.ZERO
	bytes = int(size.x * size.y * 4 * 1.34) * textures.size()


func frame_count() -> int:
	return textures.size()


## Index of the frame shown at time t (seconds, any value; loops forever).
func frame_at(t: float) -> int:
	var n := _ends.size()
	if n <= 1:
		return 0
	var x := fposmod(t, total)
	var lo := 0
	var hi := n - 1
	while lo < hi:
		var mid := (lo + hi) >> 1
		if _ends[mid] <= x + 0.000001:     # a frame ends exactly at x: the next one shows (float32 delays)
			lo = mid + 1
		else:
			hi = mid
	return lo


## The texture shown at time t (null when there are no frames).
func texture_at(t: float) -> Texture2D:
	if textures.is_empty():
		return null
	return textures[frame_at(t)]
