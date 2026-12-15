class_name MapAlign
extends RefCounted
## wave 10 (KEY interact): "Align image" — fit a placed picture's OWN drawn grid onto the map grid by changing only the
## INSTANCE's position, scale and rotation (the library asset and its defaults stay as they are). Static, pure math;
## wave 11: the wave-10 gesture (MapAlignGesture) was deleted and there is no "Align image" UI any more — "Align
## map …" (MapFitSession) replaced them; its "Two crossings" quick fit (MapFitSession.solve_two) reproduces this solve. Still used: image_center (LibReplace) and the
## maths as the reference of tests/fitsession_test.gd D / interact_test §2.
##
## The GM marks two crossings A and B of the picture's grid that lie `cols` × `rows` cells apart (drag from A to B, or
## click A then B; 1 × 1 = the corners of one cell). The picture is then transformed by the similarity W(p) =
## C' + k·R(φ)·(p − C) that maps A onto the nearest crossing of the map grid and A→B onto cols × rows map cells:
##   k = |target| / |B − A|   (scale factor),  φ = angle(target) − angle(B − A)  (rotation),
## where target = (±cols, ±rows) × cell px (signs follow the drag). By default the picture's rotation is squared to a
## multiple of 90° (its grid lines then run along the map's); `free_rotation` keeps the exact angle (scans drawn askew).
## Square grids only: on hex grids and maps without a grid it is refused (supported() / why_not()).

const MIN_SCALE := 0.01
const MAX_SCALE := 100.0


## Can a picture be aligned to this grid?
static func supported(grid: Dictionary) -> bool:
	return MapGeo.grid_type(grid) == "square"


## Why aligning is not possible ("" = it is) — English source, translate at display.
static func why_not(grid: Dictionary) -> String:
	match MapGeo.grid_type(grid):
		"square":
			return ""
		"none":
			return "This map has no grid to align to."
	return "Aligning to a hex grid is not supported – it works on square grids."


## Nearest crossing (cell corner) of the map grid.
static func crossing(p: Vector2, grid: Dictionary) -> Vector2:
	return MapGeo.snap_point(p, grid, "full")


## The new transform of a picture: {center, rotation (deg), scale} from its current centre / rotation / scale and the
## two marked crossings A, B. {} when not possible (no square grid, A and B too close).
static func solve(center: Vector2, rot_deg: float, scale: float, a: Vector2, b: Vector2, cols: int, rows: int, grid: Dictionary,
		free_rotation: bool = false) -> Dictionary:
	if not supported(grid):
		return {}
	var v := b - a
	if v.length() < 1.0 or cols < 1 or rows < 1:
		return {}
	var cell := MapGeo.grid_px(grid)
	var target := Vector2(cols * cell * (1.0 if v.x >= 0.0 else -1.0), rows * cell * (1.0 if v.y >= 0.0 else -1.0))
	var k := target.length() / v.length()
	var phi := angle_difference(v.angle(), target.angle())
	var new_rot := rot_deg + rad_to_deg(phi)
	if not free_rotation:
		new_rot = snappedf(new_rot, 90.0)
		phi = deg_to_rad(new_rot - rot_deg)
	var s := clampf(scale * k, MIN_SCALE, MAX_SCALE)
	k = s / maxf(0.000001, scale)
	var a_star := crossing(a, grid)
	var c2 := a_star - (a - center).rotated(phi) * k
	return {"center": c2, "rotation": wrapf(new_rot, -180.0, 180.0), "scale": s}


## Align a map object / scene item dictionary (pos = its centre). Writes pos, rotation, scale. Returns success.
static func apply_object(d: Dictionary, a: Vector2, b: Vector2, cols: int, rows: int, grid: Dictionary, free_rotation: bool = false) -> bool:
	var r := solve(Store.v2(d.get("pos", [0, 0])), Store.f(d.get("rotation", 0.0)), absf(Store.f(d.get("scale", 1.0), 1.0)), a, b, cols, rows, grid, free_rotation)
	if r.is_empty():
		return false
	d["pos"] = Store.arr(r["center"])
	d["rotation"] = float(r["rotation"])
	d["scale"] = float(r["scale"])
	return true


## Centre of a map image (pos = top-left corner of the shown picture; size = unscaled picture px).
static func image_center(d: Dictionary, size: Vector2) -> Vector2:
	return Store.v2(d.get("pos", [0, 0])) + (size * _stretch(d) * Store.f(d.get("scale", 1.0), 1.0) * 0.5).rotated(deg_to_rad(Store.f(d.get("rotation", 0.0))))


## Align a map image dictionary (size = unscaled picture px, MapImage.get_size()). Writes pos, rotation, scale and sets
## fit "free" (a fit mode would undo the alignment). Returns success.
static func apply_image(d: Dictionary, size: Vector2, a: Vector2, b: Vector2, cols: int, rows: int, grid: Dictionary, free_rotation: bool = false) -> bool:
	if size.x <= 0.0 or size.y <= 0.0:
		return false
	var r := solve(image_center(d, size), Store.f(d.get("rotation", 0.0)), Store.f(d.get("scale", 1.0), 1.0), a, b, cols, rows, grid, free_rotation)
	if r.is_empty():
		return false
	var s := float(r["scale"])
	var rot := float(r["rotation"])
	d["scale"] = s
	d["rotation"] = rot
	d["pos"] = Store.arr((r["center"] as Vector2) - (size * _stretch(d) * s * 0.5).rotated(deg_to_rad(rot)))
	if str(d.get("fit", "free")) != "free":
		d["fit"] = "free"
	return true


static func _stretch(d: Dictionary) -> Vector2:
	var st := Store.v2(d.get("stretch", [1.0, 1.0]), Vector2.ONE)
	return st if st.x > 0.0 and st.y > 0.0 else Vector2.ONE
