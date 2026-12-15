class_name EdDoors
extends RefCounted
## Doors on the grid (wave 5, pure functions, covered by tests/editor_w5_test.gd).
##
##   EdDoors.snap(a, b, grid, step, min_cells)            -> {a, b, cells}
##   EdDoors.opening_on_wall(wall_pts, closed, a, b, grid, opts) -> {a, b, cells, snapped} | {}
##   EdDoors.align_plan(doc, door_id, step)               -> {door, walls, paths, a, b} | {}
##
## A snapped door covers whole (step 1) or half (step 0.5) cells: its direction is one of the 8 grid
## directions and both ends lie on the lattice of `step` cells — grid vertices, with half steps also
## the midpoints of the cell edges. Hex and gridless maps use MapGeo.snap_door (hex corners).

const TOL := 2.0                # px: max. distance of a door end from the wall line


## Snap an opening a-b to the grid. step: 1 = whole cells, 0.5 = half cells. min_cells: shortest
## door (a click without drag gets the default width this way).
static func snap(a: Vector2, b: Vector2, grid: Dictionary, step: float = 1.0, min_cells: float = 0.0) -> Dictionary:
	var px := MapGeo.grid_px(grid)
	if MapGeo.grid_type(grid) != "square" or bool(grid.get("gridless", false)):
		return MapGeo.snap_door(a, b, grid, maxi(1, roundi(min_cells)))
	step = 0.5 if step < 0.75 else 1.0
	var off := Store.v2(grid.get("offset", [0, 0]))
	var v := b - a
	if v.length() < 0.001:
		v = Vector2(px, 0)
	var d := Vector2.from_angle(snappedf(v.angle(), PI / 4.0))
	d = Vector2(roundf(d.x), roundf(d.y))                # (±1|0, ±1|0)
	var h := px * step
	var unit := h * d.length()                            # length of one step along d
	var n := maxi(maxi(1, ceili(min_cells / step - 0.001)), roundi(v.length() / unit))
	var start := (a + b) * 0.5 - d * h * float(n) * 0.5
	start = off + ((start - off) / h).round() * h
	return {"a": start, "b": start + d * h * float(n), "cells": float(n) * step}


## An opening (door / window) on a wall polyline. a == b (click): `width` cells centred on the
## click; otherwise the drag a-b. Both are kept on the wall segment nearest to `a`.
## opts: width (cells, 1), step (1 | 0.5), snap (bool, true), cell_px (grid px).
## Snapped: ends on the grid lattice when the wall runs along the grid; on walls at other angles
## only the width is snapped. Returns {a, b, cells, snapped} or {} if nothing fits.
static func opening_on_wall(wp: PackedVector2Array, closed: bool, a: Vector2, b: Vector2, grid: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var ns := EdOps.nearest_segment(wp, closed, a)
	var i := int(ns["index"])
	if i < 0:
		return {}
	var s0 := wp[i]
	var s1 := wp[(i + 1) % wp.size()]
	var seg_len := s0.distance_to(s1)
	if seg_len < 1.0:
		return {}
	var dir := (s1 - s0) / seg_len
	var cell := maxf(1.0, Store.f(opts.get("cell_px", MapGeo.grid_px(grid)), 100.0))
	var width := maxf(0.25, Store.f(opts.get("width", 1.0), 1.0))
	var step := 0.5 if Store.f(opts.get("step", 1.0), 1.0) < 0.75 else 1.0
	var click := a.distance_to(b) < 2.0
	# iso-fix: on iso a cell is measured on the FLOOR — `gk` = ground px per map px along this wall (1 elsewhere), so a
	# click door of N cells is N floor cells long and `cells` is a floor length; iso openings are never snapped
	var iso := MapGeo.grid_type(grid) == "iso"
	var gk := 1.0
	if iso:
		gk = maxf(0.001, MapGeo.ground_basis(grid).affine_inverse().basis_xform(dir).length())
	var ta := (a - s0).dot(dir)
	var tb := (b - s0).dot(dir)
	if click:
		tb = ta + width * cell * 0.5 / gk
		ta = ta - width * cell * 0.5 / gk
	if ta > tb:
		var t := ta
		ta = tb
		tb = t
	if bool(opts.get("snap", true)) and not iso:
		var raw_a := s0 + dir * ta
		var raw_b := s0 + dir * tb
		var s := snap(raw_a, raw_b, grid, step, width if click else step)
		var sa: Vector2 = s["a"]
		var sb: Vector2 = s["b"]
		var on_line := MapGeo.dist_to_segment(sa, s0 - dir * 1e5, s1 + dir * 1e5) <= TOL and MapGeo.dist_to_segment(sb, s0 - dir * 1e5, s1 + dir * 1e5) <= TOL
		var n_ta: float
		var n_tb: float
		var unit: float
		if on_line and sa.distance_to(sb) > 1.0:
			n_ta = (sa - s0).dot(dir)
			n_tb = (sb - s0).dot(dir)
			unit = cell * step * (sb - sa).normalized().abs().x + cell * step * (sb - sa).normalized().abs().y
			unit = cell * step if unit <= 0.0 else unit
		else:
			# the wall does not run along the grid: snap the width only
			var n := maxi(maxi(1, ceili((width if click else step) / step - 0.001)), roundi((tb - ta) / (cell * step)))
			var c := (ta + tb) * 0.5
			n_ta = c - n * cell * step * 0.5
			n_tb = c + n * cell * step * 0.5
			unit = cell * step
		if n_ta > n_tb:
			var t2 := n_ta
			n_ta = n_tb
			n_tb = t2
		# keep the opening on the segment: shift by whole steps
		if n_tb - n_ta <= seg_len + 0.5:
			var guard := 0
			while n_ta < -0.5 and guard < 64:
				n_ta += unit
				n_tb += unit
				guard += 1
			while n_tb > seg_len + 0.5 and guard < 128:
				n_ta -= unit
				n_tb -= unit
				guard += 1
			if n_ta >= -0.5 and n_tb <= seg_len + 0.5:
				return {"a": s0 + dir * clampf(n_ta, 0.0, seg_len), "b": s0 + dir * clampf(n_tb, 0.0, seg_len), "cells": (n_tb - n_ta) / cell, "snapped": true}
	# unsnapped (or the snapped door does not fit): clamp onto the segment
	if tb - ta > seg_len:
		ta = 0.0
		tb = seg_len
	elif ta < 0.0:
		tb -= ta
		ta = 0.0
	elif tb > seg_len:
		ta -= tb - seg_len
		tb = seg_len
	if tb - ta < 1.0:
		return {}
	return {"a": s0 + dir * ta, "b": s0 + dir * tb, "cells": (tb - ta) * gk / cell, "snapped": false}


## Plan to move an existing door onto the grid: the door gets snapped ends and every wall piece /
## straight wall-art path that ends at the old door ends (in line with the door) follows, so the gap
## stays closed. Returns {door: id, a, b, walls: {id: PackedVector2Array}, paths: {id: …}} or {}
## when the door is already aligned or cannot move (a neighbouring piece would vanish).
static func align_plan(doc: Dictionary, door_id: String, step: float = 1.0) -> Dictionary:
	var door: Dictionary = {}
	for w in (doc.get("walls", []) as Array):
		if w is Dictionary and str(w.get("id", "")) == door_id:
			door = w
	if door.is_empty():
		return {}
	var dp := EdOps.pts(door)
	if dp.size() < 2:
		return {}
	var a := dp[0]
	var b := dp[dp.size() - 1]
	var grid: Dictionary = doc.get("grid", {})
	var s := snap(a, b, grid, step)
	var na: Vector2 = s["a"]
	var nb: Vector2 = s["b"]
	var dir := (b - a).normalized()
	# a door on a wall at another angle keeps its line: snap only its width
	if absf(dir.cross((nb - na).normalized())) > 0.01 or MapGeo.dist_to_segment(na, a - dir * 1e5, b + dir * 1e5) > TOL:
		var cell := MapGeo.grid_px(grid)
		var st := 0.5 if step < 0.75 else 1.0
		var n := maxi(1, roundi(a.distance_to(b) / (cell * st)))
		var c := (a + b) * 0.5
		na = c - dir * n * cell * st * 0.5
		nb = c + dir * n * cell * st * 0.5
	if (nb - na).dot(b - a) < 0.0:
		var t := na
		na = nb
		nb = t
	if na.distance_to(a) < 0.01 and nb.distance_to(b) < 0.01:
		return {}
	var plan := {"door": door_id, "a": na, "b": nb, "walls": {}, "paths": {}}
	for key: String in ["walls", "paths"]:
		for it in (doc.get(key, []) as Array):
			if not (it is Dictionary) or str(it.get("id", "")) == door_id:
				continue
			if key == "walls" and int(it.get("door", 0)) != Model.DOOR_NONE:
				continue
			if key == "paths" and Store.f(it.get("smooth", 0.0)) > 0.01:
				continue
			if bool(it.get("closed", false)):
				continue
			var p := EdOps.pts(it)
			if p.size() < 2:
				continue
			var changed := false
			for end: int in [0, p.size() - 1]:
				var nb_i := 1 if end == 0 else p.size() - 2
				var q := p[end]
				var target := Vector2.INF
				if q.distance_to(a) <= TOL:
					target = na
				elif q.distance_to(b) <= TOL:
					target = nb
				if target == Vector2.INF:
					continue
				var nbr := p[nb_i]
				# only pieces in line with the door follow (a perpendicular wall stays)
				if MapGeo.dist_to_segment(nbr, a - dir * 1e5, b + dir * 1e5) > TOL:
					continue
				if (target - nbr).dot(q - nbr) <= 0.0 or target.distance_to(nbr) < 1.0:
					return {}          # the neighbouring piece would vanish or flip
				p[end] = target
				changed = true
			if changed:
				(plan[key] as Dictionary)[str(it["id"])] = p
	return plan
