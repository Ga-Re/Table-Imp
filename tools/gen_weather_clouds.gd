extends SceneTree
## Makes the cloud texture of the map weather: tileable, seeded, no outside source. Run once after changing the recipe:
##   tools/godot.sh -s res://tools/gen_weather_clouds.gd [-- <out.png>]
## Without a name it writes assets/textures/weather/clouds.webp, but not over a file changed by hand (--force does).

const SIZE := 1024
const SEED := 4127
const OCTAVES := 7

var _grad := PackedVector2Array()
var _rows := []


func _init() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	for i in 4096:
		_grad.append(Vector2.from_angle(rng.randf() * TAU))
	_rows.resize(SIZE)
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(_row, SIZE))
	var all := PackedFloat32Array()
	for r: PackedFloat32Array in _rows:
		all.append_array(r)
	var mean := 0.0
	for v in all:
		mean += v / all.size()
	var spread := 0.0
	for v in all:
		spread += (v - mean) * (v - mean) / all.size()
	spread = sqrt(spread)
	var bytes := PackedByteArray()
	bytes.resize(all.size())
	for i in all.size():
		bytes[i] = clampi(roundi((0.482 + (all[i] - mean) / spread * 0.153) * 255.0), 0, 255)
	var a := OS.get_cmdline_user_args()
	var img := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_L8, bytes)
	if a.size() > 0 and a[0] != "--force":
		img.save_png(a[0])
		print("CLOUDS ", a[0])
	else:
		var made := preload("made_files.gd").new("res://assets/textures", a.has("--force"))
		if made.may_write("weather/clouds.webp"):
			img.save_webp(made.path("weather/clouds.webp"), false)
			made.wrote("weather/clouds.webp")
			print("CLOUDS ", made.path("weather/clouds.webp"))
		made.save()
	quit()


# gradient noise that repeats every `period` cells
func _noise(p: Vector2, period: int, salt: int) -> float:
	var i := p.floor()
	var f := p - i
	var u := f * f * f * (f * (f * 6.0 - Vector2(15, 15)) + Vector2(10, 10))
	var x0 := posmod(int(i.x), period)
	var y0 := posmod(int(i.y), period)
	var x1 := (x0 + 1) % period
	var y1 := (y0 + 1) % period
	var a := _g(x0, y0, salt).dot(f)
	var b := _g(x1, y0, salt).dot(f - Vector2(1, 0))
	var c := _g(x0, y1, salt).dot(f - Vector2(0, 1))
	var d := _g(x1, y1, salt).dot(f - Vector2(1, 1))
	return lerpf(lerpf(a, b, u.x), lerpf(c, d, u.x), u.y)


func _g(x: int, y: int, salt: int) -> Vector2:
	var h := (x * 374761393 + y * 668265263 + salt * 2147483647) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return _grad[(h ^ (h >> 16)) & 4095]


func _row(y: int) -> void:
	var out := PackedFloat32Array()
	out.resize(SIZE)
	for x in SIZE:
		var p := Vector2(x + 0.5, y + 0.5) / SIZE
		# bend the space at four scales: billows with torn, feathery edges
		var q := p
		for b: Vector2 in [Vector2(9, 0.022), Vector2(31, 0.008), Vector2(73, 0.0055), Vector2(151, 0.0045)]:
			var n := int(b.x)
			q += Vector2(_noise(q * n, n, 11 + n), _noise(q * n, n, 12 + n)) * b.y
		var v := _noise(p * 4.0, 4, 1) * 0.22
		var period := 10
		var gain := 1.0
		for o in OCTAVES:
			v += _noise(q * period, period, 2 + o) * gain
			period *= 2
			gain *= 0.54
		out[x] = v
	_rows[y] = out
