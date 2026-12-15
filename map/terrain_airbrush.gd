class_name TerrainAirbrush
extends RefCounted
## Gradual "airbrush" stroke on a painted mask layer (MapTerrain): the time-based terrain
## brush. Paint builds up instead of covering at once:
##
## * The deposit is time-based, "the longer you hold, the more texture
##   appears": while the button is held, paint flows at a rate set by the intensity and is spread
##   along the path the cursor covered in that time. A fast swipe is faint, a slow drag strong.
##   Holding still for t seconds gives a centre coverage of 1 - (1 - I)^(K_TIME * t).
## * Every pass adds a small extra amount (K_PASS, about 12 % at 30 %), so even a quick flick
##   leaves a visible trace. The result is independent of how many mouse events arrive and of
##   the frame rate (dabs sit at exact multiples of the spacing along the path; the leftover
##   distance is carried over).
## * Intensity 100 % paints at once (one dab = full replacement).
##
## Precision: during a stroke the touched 128-texel tiles live as RGBAF float images, so many tiny
## lerps never stall on 8-bit truncation; once per frame the changed sub-rects are written back to
## the RGBA8 planes (and uploaded by MapMaskLayer). Nothing is stored between strokes.
##
##   var ab := view.terrain.airbrush(slot)    # radius_px, softness, intensity, before_dab
##   ab.begin(p)  ->  ab.move_to(p) per mouse move, ab.tick(delta) per frame  ->  ab.finish()
##   (ab.abort() throws the float tiles away; restore the planes from the undo snapshot)

const TILE := 128                       # same tiling as EdMaskUndo.TILE
const LEVELS := 48                      # per-dab alpha levels (geometric 0.002 .. 1)
const ALPHA_MIN := 0.002
const K_TIME := 2.0                     # build-up while holding: exponent per second = K_TIME * -ln(1 - I)
## One pass over a texel adds K_PASS * -ln(1 - I) on top of the time deposit. Kept small so the
## paint depends mainly on time (wave 6 review: 3.0 made one flick at 30 % paint ~65 %).
const K_PASS := 0.35
const STILL_DT := 1.0 / 30.0            # holding still: one dab at the cursor every 1/30 s
const MAX_DT := 0.1                     # frame hitches do not dump paint
const OVERSHOOT := 0.6 / 255.0          # float targets cross the 8-bit thresholds (no stall at 254)
const CACHE_MAX := 64                   # brush images kept between dabs / strokes
const INSTANT := 0.999                  # intensity from which one dab replaces fully

static var _level_alpha := PackedFloat32Array()
static var _level_e := PackedFloat32Array()
static var _shapes: Dictionary = {}     # "n|soft" -> PackedFloat32Array (falloff, n*n)
static var _brushes: Dictionary = {}    # key -> Image (RGBAF, A = alpha * falloff)

var layer: MapMaskLayer
## Exact plane colours of "100 % this slot" (MapTerrain.slot_colors).
var colors: Array = []
var radius_px := 200.0
var softness := 0.7
var intensity := 0.3
## Dab spacing as a fraction of the brush diameter (the deposit does not depend on it).
var spacing_frac := 0.10
## Called before every dab with (map_pos: Vector2, radius_px: float), e.g. EdMaskUndo.cover_segment.
var before_dab: Callable
## Statistics (tests / benchmarks).
var dabs := 0

var _active := false
var _size := Vector2i.ZERO
var _targets: Array[Color] = []
var _tiles: Dictionary = {}             # Vector2i -> {rect: Rect2i, imgs: Array, dirty: Rect2i}
var _dirty: Dictionary = {}             # Vector2i -> true (tiles with changes not written back)
var _pts := PackedVector2Array()        # path since the last processed position (first = processed)
var _cur := Vector2.ZERO
var _carry := 0.0                       # path length since the last dab
var _budget := 0.0                      # time deposit (exponent) not placed yet
var _still := 0.0
var _err := 0.0                         # error diffusion of the alpha quantisation (exponent)


static func _init_levels() -> void:
	if not _level_alpha.is_empty():
		return
	_level_alpha.resize(LEVELS)
	_level_e.resize(LEVELS)
	for k in LEVELS:
		var a := ALPHA_MIN * pow(1.0 / ALPHA_MIN, float(k) / float(LEVELS - 1))
		if k == LEVELS - 1:
			a = 1.0
		_level_alpha[k] = a
		_level_e[k] = -log(1.0 - a) if a < 1.0 else 1e9


## Exponent deposited per second while the button is held (intensity 0..1).
static func rate_of(p_intensity: float) -> float:
	return K_TIME * -log(1.0 - clampf(p_intensity, 0.0, 0.995))


## Exponent one brush pass deposits on the centre line.
static func pass_of(p_intensity: float) -> float:
	return K_PASS * -log(1.0 - clampf(p_intensity, 0.0, 0.995))


## Centre coverage after holding still for `seconds` (documentation / UI).
static func hold_coverage(p_intensity: float, seconds: float) -> float:
	return 1.0 - exp(-rate_of(p_intensity) * seconds)


## Centre coverage of one infinitely fast pass over unpainted ground (the time deposit adds to it:
## see pass_time_exponent).
static func pass_coverage(p_intensity: float) -> float:
	return 1.0 if p_intensity >= INSTANT else 1.0 - exp(-pass_of(p_intensity))


## Time share of the centre exponent of one straight pass of `length_px` that took `seconds`
## (brush radius `radius_px`, softness `p_soft`): the flow spread over the swept band.
static func pass_time_exponent(p_intensity: float, seconds: float, length_px: float, radius_px: float, p_soft: float) -> float:
	var sf := clampf(maxf(0.05, p_soft), 0.05, 1.0)
	return rate_of(p_intensity) * seconds * radius_px * (2.0 - sf) / maxf(length_px, 0.001)


## Centre coverage of one straight pass (fixed pass share + time share).
static func stroke_coverage(p_intensity: float, seconds: float, length_px: float, radius_px: float, p_soft: float) -> float:
	if p_intensity >= INSTANT:
		return 1.0
	return 1.0 - exp(-pass_of(p_intensity) - pass_time_exponent(p_intensity, seconds, length_px, radius_px, p_soft))


func _init(p_layer: MapMaskLayer = null, p_colors: Array = []) -> void:
	layer = p_layer
	colors = p_colors
	_init_levels()


func is_active() -> bool:
	return _active


func is_instant() -> bool:
	return intensity >= INSTANT


func float_tile_count() -> int:
	return _tiles.size()


func soft() -> float:
	return clampf(maxf(0.05, softness), 0.05, 1.0)


func spacing() -> float:
	return maxf(0.75 * layer.texel_px, spacing_frac * 2.0 * radius_px)


func _valid() -> bool:
	return layer != null and layer.is_configured() and layer.tex_size == _size


## Start a stroke at `p` (map px). A click alone shows a trace of paint (a full dab at 100 %).
func begin(p: Vector2) -> bool:
	if layer == null or not layer.is_configured() or colors.size() < layer.plane_count:
		return false
	_active = true
	_size = layer.tex_size
	_tiles = {}
	_dirty = {}
	_targets = []
	for i in layer.plane_count:
		var c: Color = colors[i]
		var t := Color(0, 0, 0, 1)
		for ch in 3:
			t[ch] = 1.0 + OVERSHOOT if c[ch] > 0.5 else -OVERSHOOT
		_targets.append(t)
	_pts = PackedVector2Array([p])
	_cur = p
	_carry = 0.0
	_budget = 0.0
	_still = 0.0
	_err = 0.0
	dabs = 0
	_dab(p, rate_of(intensity) / 60.0)
	_write_back()
	return true


## The cursor moved (call once per mouse move or once per frame; nothing is painted until tick()).
func move_to(p: Vector2) -> void:
	if not _active:
		return
	_cur = p
	if p.distance_squared_to(_pts[_pts.size() - 1]) > 1e-6:
		_pts.append(p)


## Advance the stroke by `dt` seconds: places the dabs along the new path and the time build-up,
## then writes the changed texels back (call once per frame while the button is held).
func tick(dt: float) -> void:
	if not _active:
		return
	if not _valid():
		abort()
		return
	dt = clampf(dt, 0.0, MAX_DT)
	if not is_instant():
		_budget += rate_of(intensity) * dt
	var length := 0.0
	for i in range(1, _pts.size()):
		length += _pts[i - 1].distance_to(_pts[i])
	if length > 0.0001:
		_still = 0.0
		_walk(length)
	elif dt > 0.0:
		_still += dt
		if _still >= STILL_DT and _budget > 0.0:
			_still = fmod(_still, STILL_DT)
			_dab(_cur, _budget)
			_budget = 0.0
	_write_back()


func _walk(length: float) -> void:
	var s := spacing()
	var e_pass := 1e9 if is_instant() else pass_of(intensity) * s / (radius_px * (2.0 - soft()))
	var rho := _budget / maxf(_carry + length, 0.0001)
	var d := _carry
	for i in range(1, _pts.size()):
		var a := _pts[i - 1]
		var b := _pts[i]
		var seg := a.distance_to(b)
		if seg <= 0.0:
			continue
		var t := s - d
		while t <= seg:
			_budget -= rho * s
			_dab(a.lerp(b, t / seg), e_pass + rho * s)
			t += s
		d = seg - (t - s)
	_carry = d
	_budget = maxf(_budget, 0.0)
	_pts = PackedVector2Array([_pts[_pts.size() - 1]])


## End the stroke: remaining path and held time are painted, everything is written back and the
## float tiles are freed. Call BEFORE committing the undo step (it compares the planes).
func finish() -> void:
	if not _active:
		return
	if _valid():
		tick(0.0)
		if _budget > 0.0 and not is_instant():
			_dab(_cur, _budget)
			_budget = 0.0
		_write_back()
	_active = false
	_tiles = {}
	_dirty = {}


## Throw the stroke away (the caller restores the planes, e.g. EdMaskUndo.abort()).
func abort() -> void:
	_active = false
	_tiles = {}
	_dirty = {}
	_pts = PackedVector2Array()

# ---------------------------------------------------------------- dabs

func _nearest_level(e: float) -> int:
	var a := 1.0 - exp(-e)
	var top := LEVELS - 2
	if a >= _level_alpha[top]:
		return top
	var k := roundi(log(a / ALPHA_MIN) / log(1.0 / ALPHA_MIN) * float(LEVELS - 1))
	return clampi(k, 0, top)


## One stamp with exponent `e` at its centre (error diffusion keeps the total exact).
func _dab(c: Vector2, e: float) -> void:
	var k := LEVELS - 1
	if not is_instant():
		e += _err
		if e < _level_e[0] * 0.5:
			_err = e
			return
		k = _nearest_level(e)
		_err = e - _level_e[k]
	if before_dab.is_valid():
		before_dab.call(c, radius_px)
	var n := maxi(1, roundi(radius_px * 2.0 / layer.texel_px))
	var tc := c / layer.texel_px
	var o := Vector2i(roundi(tc.x - n * 0.5), roundi(tc.y - n * 0.5))
	var rect := Rect2i(o, Vector2i(n, n)).intersection(Rect2i(Vector2i.ZERO, layer.tex_size))
	if not rect.has_area():
		return
	var imgs: Array[Image] = []
	for p in layer.plane_count:
		imgs.append(_brush(n, k, _targets[p]))
	var src := Rect2i(0, 0, n, n)
	var t0 := rect.position / TILE
	var t1 := (rect.end - Vector2i.ONE) / TILE
	for ty in range(t0.y, t1.y + 1):
		for tx in range(t0.x, t1.x + 1):
			var key := Vector2i(tx, ty)
			var ft := _tile(key)
			var tr: Rect2i = ft["rect"]
			for p in layer.plane_count:
				(ft["imgs"][p] as Image).blend_rect(imgs[p], src, o - tr.position)
			var d := rect.intersection(tr)
			ft["dirty"] = d if not _dirty.has(key) else (ft["dirty"] as Rect2i).merge(d)
			_dirty[key] = true
	dabs += 1


func _tile(key: Vector2i) -> Dictionary:
	if _tiles.has(key):
		return _tiles[key]
	var r := Rect2i(key * TILE, Vector2i(TILE, TILE)).intersection(Rect2i(Vector2i.ZERO, layer.tex_size))
	var imgs: Array = []
	for p in layer.plane_count:
		var img := layer.planes[p].get_region(r)
		img.convert(Image.FORMAT_RGBAF)
		imgs.append(img)
	var ft := {"rect": r, "imgs": imgs, "dirty": Rect2i()}
	_tiles[key] = ft
	return ft


## Changed float texels -> RGBA8 planes (+ chunk upload on the next frame).
func _write_back() -> void:
	if _dirty.is_empty():
		return
	for key: Vector2i in _dirty:
		var ft: Dictionary = _tiles[key]
		var d: Rect2i = ft["dirty"]
		var tr: Rect2i = ft["rect"]
		var local := Rect2i(d.position - tr.position, d.size)
		for p in layer.plane_count:
			var sub := (ft["imgs"][p] as Image).get_region(local)
			sub.convert(layer.planes[p].get_format())
			layer.planes[p].blit_rect(sub, Rect2i(Vector2i.ZERO, d.size), d.position)
		layer.mark_dirty(d)
	_dirty = {}

# ---------------------------------------------------------------- brush images

## Radial falloff 1 - smoothstep(1 - softness, 1, d / r) on an n x n grid.
static func shape(n: int, p_soft: float) -> PackedFloat32Array:
	var key := "%d|%.3f" % [n, p_soft]
	if _shapes.has(key):
		return _shapes[key]
	var f := PackedFloat32Array()
	f.resize(n * n)
	var h := n * 0.5
	var inner := 1.0 - p_soft
	for y in n:
		var dy := (y + 0.5 - h) / h
		for x in n:
			var dx := (x + 0.5 - h) / h
			var d := sqrt(dx * dx + dy * dy)
			f[y * n + x] = 0.0 if d >= 1.0 else 1.0 - smoothstep(inner, 1.0, d)
	if _shapes.size() > 16:
		_shapes.clear()
	_shapes[key] = f
	return f


func _brush(n: int, k: int, target: Color) -> Image:
	var sf := soft()
	var key := "%d|%.3f|%d|%d%d%d" % [n, sf, k, int(target.r > 0.5), int(target.g > 0.5), int(target.b > 0.5)]
	if _brushes.has(key):
		return _brushes[key]
	var f := shape(n, sf)
	var a := _level_alpha[k]
	var data := PackedFloat32Array()
	data.resize(n * n * 4)
	var r := target.r
	var g := target.g
	var b := target.b
	for i in n * n:
		var o := i * 4
		data[o] = r
		data[o + 1] = g
		data[o + 2] = b
		data[o + 3] = f[i] * a
	var img := Image.create_from_data(n, n, false, Image.FORMAT_RGBAF, data.to_byte_array())
	if _brushes.size() >= CACHE_MAX:
		_brushes.clear()
	_brushes[key] = img
	return img
