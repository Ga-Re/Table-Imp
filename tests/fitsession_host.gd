extends Control
## wave 11 (KEY fitsession): a small TEST HOST of the "Align map …" session — a MapView with a generated sample picture
## (square / hex_h / hex_v / iso lattice, per-axis cell size, own anchor, dark or light) placed slightly OFF the scene
## grid, plus MapFitHost (bar, loupe, gizmo, helper grid). Used by tests/fitsession_test.gd (headless) and the
## screenshot / pixel drivers. No model access, no library: the picture is a registered texture.
##   var h = load("res://tests/fitsession_host.gd").new(); add_child(h); h.setup_map("iso", {...}); h.start()

const IMG_ID := "fitsession-pic"

var view: MapView
var session: MapFitSession
var host: MapFitHost
var doc: Dictionary
var img: Dictionary
## The sample picture's own lattice (what a perfect alignment recovers).
var pic_type := "square"
var pic_ppc := Vector2(80, 80)
var pic_anchor := Vector2(23, 31)
var natural := Vector2(1600, 1200)
var results: Array = []


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS
	view = MapView.new()
	view.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(view)


## A picture of `size` px with a lattice of `type` (cells `ppc` px per picture axis, lattice anchor `anchor`): lines and a
## dot on every lattice node. dark = dark floor with light lines, else a light parchment with dark lines.
static func make_picture(type: String, ppc: Vector2, anchor: Vector2, size: Vector2i, dark: bool) -> Image:
	var im := Image.create(size.x, size.y, false, Image.FORMAT_RGB8)
	var bg := Color("#23262d") if dark else Color("#e9e0c8")
	var fg := Color("#c7ccd6") if dark else Color("#4a3d27")
	var dot := Color("#e05050") if dark else Color("#2a6fdb")
	im.fill(bg)
	# a soft checker inside the cells so the picture is not flat (helps judge the loupe)
	var tile := Image.create(16, 16, false, Image.FORMAT_RGB8)
	tile.fill(bg)
	tile.fill_rect(Rect2i(0, 0, 8, 8), bg.lerp(fg, 0.06))
	tile.fill_rect(Rect2i(8, 8, 8, 8), bg.lerp(fg, 0.06))
	for y in range(0, size.y, 16):
		for x in range(0, size.x, 16):
			im.blit_rect(tile, Rect2i(0, 0, 16, 16), Vector2i(x, y))
	var unit := {"type": type, "px": 1.0, "offset": [0.0, 0.0]}
	var lo := Vector2(-anchor.x / ppc.x, -anchor.y / ppc.y) - Vector2(2, 2)
	var hi := Vector2((size.x - anchor.x) / ppc.x, (size.y - anchor.y) / ppc.y) + Vector2(2, 2)
	var cells: Array[Vector2i] = []
	if type == "iso":
		var ab: Array[Vector2] = []
		for c: Vector2 in [lo, Vector2(hi.x, lo.y), hi, Vector2(lo.x, hi.y)]:
			ab.append(MapGeo.iso_ab(c, unit))
		var amin := INF
		var amax := -INF
		var bmin := INF
		var bmax := -INF
		for v: Vector2 in ab:
			amin = minf(amin, v.x)
			amax = maxf(amax, v.x)
			bmin = minf(bmin, v.y)
			bmax = maxf(bmax, v.y)
		for i in range(int(floor(amin)), int(ceil(amax)) + 1):
			for j in range(int(floor(bmin)), int(ceil(bmax)) + 1):
				cells.append(Vector2i(i, j))
	else:
		var c0 := MapGeo.cell_of(lo, unit)
		var c1 := MapGeo.cell_of(hi, unit)
		for cy in range(mini(c0.y, c1.y) - 1, maxi(c0.y, c1.y) + 2):
			for cx in range(mini(c0.x, c1.x) - 1, maxi(c0.x, c1.x) + 2):
				cells.append(Vector2i(cx, cy))
	var rect := Rect2(Vector2(-4, -4), Vector2(size) + Vector2(8, 8))
	for c: Vector2i in cells:
		var poly := MapGeo.cell_polygon(c, unit)
		var pts: Array[Vector2] = []
		for p: Vector2 in poly:
			pts.append(anchor + p * ppc)
		var inside := false
		for p: Vector2 in pts:
			if rect.has_point(p):
				inside = true
				break
		if not inside:
			continue
		for i in pts.size():
			_line(im, pts[i], pts[(i + 1) % pts.size()], fg)
		# lattice nodes: crossings / diamond vertices = the polygon corners; hex = the centre
		if type == "hex_h" or type == "hex_v":
			_dot(im, anchor + MapGeo.cell_center(c, unit) * ppc, dot)
		else:
			_dot(im, pts[0], dot)
	return im


static func _line(im: Image, a: Vector2, b: Vector2, col: Color) -> void:
	var r := Rect2i(0, 0, im.get_width(), im.get_height())
	if absf(a.x - b.x) < 0.01 or absf(a.y - b.y) < 0.01:   # axis-aligned: one rect (fast)
		var q0 := Rect2i(Vector2i(int(floor(minf(a.x, b.x))), int(floor(minf(a.y, b.y)))),
			Vector2i(int(absf(a.x - b.x)) + 2, int(absf(a.y - b.y)) + 2)).intersection(r)
		if q0.size.x > 0 and q0.size.y > 0:
			im.fill_rect(q0, col)
		return
	var n := int(ceilf(a.distance_to(b)))
	for i in n + 1:
		var p := a.lerp(b, float(i) / maxf(1.0, n))
		var q := Rect2i(int(floor(p.x)), int(floor(p.y)), 2, 2).intersection(r)
		if q.size.x > 0 and q.size.y > 0:
			im.fill_rect(q, col)


static func _dot(im: Image, p: Vector2, col: Color) -> void:
	var q := Rect2i(int(p.x) - 3, int(p.y) - 3, 7, 7).intersection(Rect2i(0, 0, im.get_width(), im.get_height()))
	if q.size.x > 0 and q.size.y > 0:
		im.fill_rect(q, col)


## Build the map: scene grid `type` (px 100), the sample picture (opts: ppc Vector2, anchor Vector2, size Vector2i, dark
## bool, rotation float, flip_h bool, factor Vector2 = the start factor (default ≈ 0.93 × the right one), shift Vector2 =
## map px the picture is off its lattice, grid_px float).
func setup_map(type: String, opts: Dictionary = {}) -> void:
	var q := MapProps.quarter(float(opts.get("rotation", 0.0)))
	pic_type = MapFit.scene_type_for(type, q)   # the picture's own lattice (hex rows ↔ columns at 90° / 270°)
	pic_ppc = opts.get("ppc", Vector2(80, 80))
	pic_anchor = opts.get("anchor", Vector2(23, 31))
	var sz: Vector2i = opts.get("size", Vector2i(1600, 1200))
	natural = Vector2(sz)
	var dark := bool(opts.get("dark", false))
	var picture := make_picture(pic_type, pic_ppc, pic_anchor, sz, dark)
	var id := "%s-%s-%d-%d" % [IMG_ID, pic_type, int(dark), int(pic_ppc.x * 10.0 + pic_ppc.y)]
	MapAssets.register_texture(id, ImageTexture.create_from_image(picture))
	var g := float(opts.get("grid_px", 100.0))
	doc = Model.map("Fit session", 2400, 1800)
	doc["grid"]["type"] = type
	doc["grid"]["px"] = g
	doc["grid"]["offset"] = [0.0, 0.0]
	doc["grid"]["visible"] = bool(opts.get("grid_visible", false))
	doc["fog"]["enabled"] = false
	doc["environment"]["darkness"] = 0.0
	img = Model.map_image(id)
	img["rotation"] = float(opts.get("rotation", 0.0))
	img["flip_h"] = bool(opts.get("flip_h", false))
	var right := MapFit.factor_for(true_record(), g, q)
	MapFit.set_factor(img, opts.get("factor", right * 0.93))
	img["pos"] = [0.0, 0.0]
	var shift: Vector2 = opts.get("shift", Vector2(37, 21))
	var c := MapFit.xform(img, natural) * (natural * 0.5)
	var pos := Vector2(1200, 900) - c + shift
	img["pos"] = [pos.x, pos.y]
	img["fit"] = "free"
	doc["images"] = [img]
	view.set_map(doc)
	img = view.find_item("image", str(img["id"]))


## Start the session + host (opts go to MapFitSession.begin and MapFitHost.open; on_grid_type defaults to switching the
## scene grid of this test map).
func start(opts: Dictionary = {}) -> MapFitSession:
	session = MapFitSession.new()
	var o := opts.duplicate()
	o["view_rect"] = view.get_view_rect()
	o["px"] = view.get_px_size()
	if not session.begin({"kind": "image", "id": str(img["id"])}, img, natural, view.get_grid(), o):
		return null
	var hopts := opts.duplicate()
	if not hopts.has("on_grid_type"):
		hopts["on_grid_type"] = func(t: String) -> void:
			doc["grid"]["type"] = t
			view.update_grid()
			session.set_grid(view.get_grid())
	host = MapFitHost.open(view, session, self, hopts)
	host.finished.connect(func(ok: bool, res: Dictionary) -> void: results.append([ok, res]))
	return session


## Fit the camera to the picture (+ margin).
func frame_picture(margin_px: float = 40.0) -> void:
	view.camera.fit_rect(MapFit.xform(img, natural) * Rect2(Vector2.ZERO, natural), margin_px)


## Map px of a picture-local point (current pose of the view's image).
func to_map(local: Vector2) -> Vector2:
	return MapFit.xform(view.find_item("image", str(img["id"])), natural) * local


## The picture's lattice record (its true one: the picture was drawn with this anchor = MapFit's offset).
func true_record() -> Dictionary:
	return MapFit.make(pic_type, pic_ppc, pic_anchor)
