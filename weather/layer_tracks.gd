extends RefCounted
## Footprints of a WeatherLayer: a ring buffer in a MultiMesh; the oldest prints go first. Every token keeps its own stride.
## Lengths are weather pixels. Not saved.

const CAP := 512
const STRIDE := 29.0
## The clock of the wear starts again before it gets coarse; prints older than 1 are gone anyway.
const REBASE := 64.0

var mesh := MultiMesh.new()
var erosion := 0.0
var count := 0
var _made := PackedFloat32Array()
var _custom: Array[Color] = []
var _next := 0
var _latest := -10.0
var _gait := {}            # token -> [way left to the next print, side]


func _init() -> void:
	mesh.transform_format = MultiMesh.TRANSFORM_2D
	mesh.use_colors = true
	mesh.use_custom_data = true
	mesh.mesh = QuadMesh.new()
	mesh.instance_count = CAP
	mesh.custom_aabb = AABB(Vector3(-1000, -1000, -1), Vector3(200000, 200000, 2))
	_made.resize(CAP)
	_custom.resize(CAP)
	clear()


func clear() -> void:
	_next = 0
	count = 0
	erosion = 0.0
	_latest = -10.0
	_gait.clear()
	mesh.visible_instance_count = 0


func walk(id: String, from: Vector2, to: Vector2, size: float) -> void:
	var length := from.distance_to(to)
	if length < 0.01:
		return
	var axis := (to - from) / length
	var gait: Array = _gait.get_or_add(id, [0.0, 1.0])
	var stride := STRIDE * size
	var at: float = maxf(gait[0], length - stride * CAP * 0.5)
	while at < length:
		var side: float = gait[1]
		var shoe := from + axis * at + axis.orthogonal() * side * 6.8 * size
		var turn := axis.angle() - side * 0.09
		mesh.set_instance_transform_2d(_next, Transform2D(turn, shoe))
		var whole := (shoe / 64.0).floor()
		mesh.set_instance_color(_next, Color(whole.x, whole.y, shoe.x - whole.x * 64.0, shoe.y - whole.y * 64.0))
		_custom[_next] = Color(erosion, side, size, turn)
		mesh.set_instance_custom_data(_next, _custom[_next])
		_latest = erosion
		gait[1] = -side
		at += stride
		_next = (_next + 1) % CAP
		count = mini(count + 1, CAP)
	gait[0] = at - length
	mesh.visible_instance_count = count


## Wear by the weather. False while there are no prints.
func tick(wear: float) -> bool:
	if count == 0:
		return false
	erosion += wear
	if erosion - _latest >= 1.0:
		clear()
	elif erosion > REBASE:
		for i in count:
			_custom[i].r -= erosion
			mesh.set_instance_custom_data(i, _custom[i])
		_latest -= erosion
		erosion = 0.0
	return count > 0
