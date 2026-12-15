extends Node
## Reviewer driver (performance lens): how do MapGeo.visibility_polygon and the fog triangulation
## scale with the number of wall points? (headless ok)

func run() -> void:
	var gen: Node = (load("res://tests/review_perf_map.gd") as GDScript).new()
	var doc: Dictionary = gen.call("build_doc", [""], "", [], 0, false)
	gen.free()
	var rect := Rect2(0, 0, 8000, 6000)
	for n_walls: int in [30, 100, 300]:
		var walls: Array = (doc["walls"] as Array).slice(0, n_walls)
		var segs := MapGeo.wall_segments(walls, "sight", 100.0)
		for radius: float in [0.0, 1200.0]:
			var t0 := Time.get_ticks_usec()
			var poly := PackedVector2Array()
			for i in 5:
				poly = MapGeo.visibility_polygon(Vector2(3000 + i * 150, 3000), segs, radius, rect)
			var t_vis := (Time.get_ticks_usec() - t0) / 5000.0
			t0 = Time.get_ticks_usec()
			var idx := Geometry2D.triangulate_polygon(poly)
			var t_tri := (Time.get_ticks_usec() - t0) / 1000.0
			print("VIS walls=%3d points=%4d segs=%4d radius=%5.0f  visibility_polygon=%7.2f ms  poly_vertices=%4d  triangulate=%7.2f ms (tris=%d)" % [n_walls, n_walls * 10, segs.size(), radius, t_vis, poly.size(), t_tri, idx.size() / 3])
