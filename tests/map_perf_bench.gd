extends Node
## Micro benchmark of the vision path on a wall-heavy map (review-perf P2 stress: 300 walls x 10
## points). Prints timings; fails only if the cached fan triangulation is not faster than ear
## clipping. tools/godot.sh -s res://tools/test.gd -- res://tests/map_perf_bench.gd

var failures := 0


func run() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var doc := Model.map("Bench", 8000, 6000)
	for i in 300:
		var w := Model.wall("solid")
		var p := Vector2(rng.randf_range(0, 8000), rng.randf_range(0, 6000))
		var pts: Array = []
		for k in 10:
			pts.append([p.x, p.y])
			p += Vector2(rng.randf_range(-150, 150), rng.randf_range(-150, 150))
		w["points"] = pts
		doc["walls"].append(w)
	var segs := MapGeo.wall_segments(doc["walls"], "sight", 100.0)
	var bounds := Rect2(0, 0, 8000, 6000)
	var t0 := Time.get_ticks_usec()
	var polys: Array[PackedVector2Array] = []
	for s in 6:
		polys.append(MapGeo.visibility_polygon(Vector2(1000 + s * 1000, 3000), segs, 0.0, bounds))
	var t_vis := (Time.get_ticks_usec() - t0) / 6000.0
	var verts := 0
	for p in polys:
		verts += p.size()
	t0 = Time.get_ticks_usec()
	for s in 6:
		MapVision.triangulate(polys[s], Vector2(1000 + s * 1000, 3000))
	var t_fan := (Time.get_ticks_usec() - t0) / 6000.0
	t0 = Time.get_ticks_usec()
	for p in polys:
		Geometry2D.triangulate_polygon(p)
	var t_ear := (Time.get_ticks_usec() - t0) / 6000.0
	print("BENCH %d sight segments: visibility_polygon %.1f ms/source, %d vertices avg; fan %.2f ms, ear clipping %.2f ms per polygon" % [segs.size(), t_vis, verts / 6, t_fan, t_ear])
	if t_fan > t_ear:
		failures += 1
		print("TEST FAIL: fan triangulation slower than ear clipping")
