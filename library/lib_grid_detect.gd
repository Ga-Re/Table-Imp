class_name LibGridDetect
extends RefCounted
## Grid detection on battle-map pictures (wave 8, KEY mapgap). Pure and thread-safe: call it on a
## WorkerThreadPool task (Library.request_grid_detection does that), never on the main thread for big files.
##
## Method (per axis, picture px):
##   1. Projection profile: mean brightness of every column (x axis) / row (y axis) over up to SAMPLE_LINES
##      evenly spaced rows / columns. Grid lines are straight, so they add up coherently in the profile while
##      floor textures, noise and JPEG artefacts average out.
##   2. High-pass (profile − moving average of HIGHPASS_HALF px each side): removes lighting / large shapes,
##      keeps narrow line dips (dark lines) or bumps (light lines) — thin, thick, dashed and faint lines alike.
##   3. Autocorrelation over the plausible cell range MIN_CELL … MAX_CELL (on a block-decimated profile first,
##      then refined at full resolution); the smallest lag whose peak reaches 75 % of the strongest wins (so
##      multiples of the period are not taken).
##   4. Phase + precise period: the profile is folded modulo the period, the strongest bin gives the line
##      position; then every predicted line is looked up (local extremum, sub-pixel parabola) and a least-squares
##      line through the found positions gives period and phase to a fraction of a pixel.
##   5. Confidence 0..1 from (a) the autocorrelation peak, (b) how concentrated the folded profile is (lines are
##      narrow; a repeating texture or noise is spread over the whole period), (c) the peak-to-noise ratio of the
##      fold and (d) the share of predicted lines that were found. Both axes must agree on the cell size
##      (square cells); one silent axis caps the confidence at "please check".
##   6. (v3, KEY mapgap-fix) Structure check on the picture itself, line by line and cell row by cell row:
##      * continuity: a drawn grid line runs through the whole picture, so it is present in (nearly) every cell row.
##        Brick bonds, parquet and planks have joints that alternate from row to row (a joint, then none, then a
##        joint …) → "stagger": the confidence drops below MEDIUM (estimated, never applied).
##      * tile seams: a grid is drawn OVER the floor, so the floor continues across a line; floor tiles change
##        colour at every seam. Straight continuous seams in both directions ARE geometrically a square grid – no
##        picture analysis can tell them from a drawn one – so such a result is capped at "check" (note "tiles").
##      * cells below MIN_CELL (down to SUB_MIN) are reported with their true size, capped at "check" (note "small"),
##        never as their double.
##   7. (v4, review round 2) corridor pictures: a silent axis is fitted with the other axis' period (2 lines are
##      enough), else the result stays below MEDIUM with note "axis" (no made-up crossing); a rhythm in the line
##      presence (⅓ / ¼ bond) or seam-like lines that break off often (flagstones, parquet) are a floor pattern too;
##      a staggered result is tested for a HEX lattice (note "hex_h" / "hex_v", px = hex size, origin = MapGeo
##      lattice offset); cells up to MAX_CELL 640 px (above LARGE_CELL a fully drawn sub-period wins).
## Result: {ok, px, origin: Vector2 (a grid line crossing, picture px, mod px; hex: lattice offset), confidence, note
## ("" | "stagger" | "tiles" | "small" | "hex_h" | "hex_v" | "axis"), structure: {...}, x: {...}, y: {...}}.
## Textured floors WITHOUT a grid give a low confidence (no narrow periodic structure in both directions).

const VERSION := 4
## smallest cell size reported (sub-periods of a coarse peak are tested down to this; below MIN_CELL = "check")
const SUB_MIN := 16.0
## share of grid line slots that alternate (joint / none / joint) from which the picture counts as bricks / parquet
const STAGGER_MAX := 0.4
## (r2) a rhythm in the line presence from which the picture counts as a bond (⅓ bond 0.67, ¼ bond 0.5, grids 0.0)
const PERIODIC_MIN := 0.3
## (r2) seam-like lines (tiles) present in at most this share of the slots = a laid floor (flagstones 0.5, parquet 0.62)
const LAID_PRESENT_MAX := 0.7
const MIN_CELL := 40.0
const MAX_CELL := 640.0
## (r2) above this a period must not be a multiple of a fully drawn sub-period (MAX_CELL was 400 before r2)
const LARGE_CELL := 400.0
## confidence >= HIGH: the detected cell size counts as known (like one declared in the file name)
const HIGH := 0.6
## confidence >= MEDIUM: shown as "detected – please check" (start value)
const MEDIUM := 0.35
const SAMPLE_LINES := 192
const HIGHPASS_HALF := 10
const COARSE_MAX := 1200          # decimated profile length for the coarse autocorrelation
const MAX_SIDE := 8192            # bigger pictures are shrunk first (results are scaled back)


## Detect the grid of an image file (any format LibImport.load_image reads). `scale` = original px per file px
## (e.g. a video poster smaller than the video). {} result keys as detect(); {ok: false} if unreadable.
static func detect_file(path: String, scale: float = 1.0) -> Dictionary:
	var img := LibImport.load_image(path)
	if img == null or img.is_empty():
		return {"ok": false, "error": "unreadable"}
	var res := detect(img)
	if scale != 1.0 and bool(res.get("ok", false)):
		res["px"] = float(res["px"]) * scale
		res["origin"] = (res["origin"] as Vector2) * scale
	return res


## Detect the grid of an image (not modified; a working copy is made).
static func detect(src: Image) -> Dictionary:
	if src == null or src.is_empty():
		return {"ok": false, "error": "empty"}
	var img := src.duplicate() as Image
	if img.is_compressed():
		img.decompress()
	var k := 1.0
	var longest := maxi(img.get_width(), img.get_height())
	if longest > MAX_SIDE:
		k = LibImport.fit_image(img, MAX_SIDE)
	img.convert(Image.FORMAT_L8)
	var w := img.get_width()
	var h := img.get_height()
	if w < MIN_CELL * 2.0 or h < MIN_CELL * 2.0:
		return {"ok": false, "error": "small"}
	var profs := _profiles(img)
	var ax := analyse_profile(profs[0])
	var ay := analyse_profile(profs[1])
	var out := _combine(ax, ay, profs)
	if bool(out.get("ok", false)):
		_judge_structure(out, img.get_data(), w, h)   # mapgap-fix: bricks / tiles / parquet / small cells
	if k != 1.0 and bool(out.get("ok", false)):
		out["px"] = float(out["px"]) * k
		out["origin"] = (out["origin"] as Vector2) * k
	out["w"] = w
	out["h"] = h
	return out


## Column-mean (x) and row-mean (y) brightness profiles of an L8 image over sampled rows / columns.
static func _profiles(img: Image) -> Array[PackedFloat32Array]:
	var w := img.get_width()
	var h := img.get_height()
	var data := img.get_data()
	var px := PackedFloat32Array()
	px.resize(w)
	var py := PackedFloat32Array()
	py.resize(h)
	var rows := mini(h, SAMPLE_LINES)
	for r in rows:
		var y := int((r + 0.5) * h / rows)
		var base := y * w
		for x in w:
			px[x] += data[base + x]
	var cols := mini(w, SAMPLE_LINES)
	for c in cols:
		var x := int((c + 0.5) * w / cols)
		for y in h:
			py[y] += data[y * w + x]
	for x in w:
		px[x] /= rows
	for y in h:
		py[y] /= cols
	var out: Array[PackedFloat32Array] = [px, py]
	return out


## High-pass: profile minus its moving average (half window `half`).
static func highpass(p: PackedFloat32Array, half: int = HIGHPASS_HALF) -> PackedFloat32Array:
	var n := p.size()
	var pre := PackedFloat64Array()
	pre.resize(n + 1)
	for i in n:
		pre[i + 1] = pre[i] + p[i]
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var a := maxi(0, i - half)
		var b := mini(n, i + half + 1)
		out[i] = p[i] - (pre[b] - pre[a]) / float(b - a)
	return out


## Analyse one profile → {ok, px, phase, confidence, ac, conc, snr, hits, sign}.
static func analyse_profile(prof: PackedFloat32Array) -> Dictionary:
	var n := prof.size()
	var max_p := minf(MAX_CELL, n / 3.0)
	if n < MIN_CELL * 3.0 or max_p < MIN_CELL:
		return {"ok": false, "confidence": 0.0}
	var hp := highpass(prof)
	var mean := 0.0
	for v in hp:
		mean += v
	mean /= n
	var var_sum := 0.0
	for i in n:
		hp[i] -= mean
		var_sum += hp[i] * hp[i]
	var variance := var_sum / n
	if variance < 1e-6:
		return {"ok": false, "confidence": 0.0}
	# ---- coarse autocorrelation on a block-decimated profile
	var f := maxi(1, int(ceil(float(n) / COARSE_MAX)))
	var nc := n / f
	var c := PackedFloat32Array()
	c.resize(nc)
	for i in nc:
		var s := 0.0
		for j in f:
			s += hp[i * f + j]
		c[i] = s
	var c_var := 0.0
	for v in c:
		c_var += v * v
	c_var /= maxf(1.0, nc)
	if c_var < 1e-9:
		return {"ok": false, "confidence": 0.0}
	var lo := maxi(2, int(floor(MIN_CELL / f)) - 1)
	var hi := mini(nc - 2, int(ceil(max_p / f)) + 1)
	if hi <= lo + 2:
		return {"ok": false, "confidence": 0.0}
	var ac := PackedFloat32Array()
	ac.resize(hi + 2)
	for lag in range(lo, hi + 2):
		if lag >= nc:
			break
		var s2 := 0.0
		for i in nc - lag:
			s2 += c[i] * c[i + lag]
		ac[lag] = s2 / ((nc - lag) * c_var)
	# local maxima in the plausible range
	var peaks: Array = []
	var best := 0.0
	for lag in range(lo + 1, hi + 1):
		if ac[lag] > ac[lag - 1] and ac[lag] >= ac[lag + 1] and ac[lag] > 0.0 and float(lag * f) >= MIN_CELL * 0.9 and float(lag * f) <= max_p * 1.05:
			peaks.append(lag)
			best = maxf(best, ac[lag])
	if peaks.is_empty() or best <= 0.0:
		return {"ok": false, "confidence": 0.0}
	var pick := int(peaks[0])
	for lag: int in peaks:
		if ac[lag] >= 0.75 * best:
			pick = lag
			break
	# ---- refine the lag at full resolution
	var p_best := float(pick * f)
	var ac_best := -INF
	var r_lo := maxi(int(MIN_CELL * 0.9), pick * f - 2 * f - 1)
	var r_hi := mini(n - 2, pick * f + 2 * f + 1)
	var ac_vals := {}
	for lag2 in range(r_lo, r_hi + 1):
		var s3 := 0.0
		for i in n - lag2:
			s3 += hp[i] * hp[i + lag2]
		var v2 := s3 / ((n - lag2) * variance)
		ac_vals[lag2] = v2
		if v2 > ac_best:
			ac_best = v2
			p_best = float(lag2)
	# sub-lag parabola
	var li := int(p_best)
	if ac_vals.has(li - 1) and ac_vals.has(li + 1):
		var y0: float = ac_vals[li - 1]
		var y1: float = ac_vals[li]
		var y2: float = ac_vals[li + 1]
		var den := y0 - 2.0 * y1 + y2
		if absf(den) > 1e-9:
			p_best += clampf(0.5 * (y0 - y2) / den, -0.5, 0.5)
	# ---- the coarse pass can lock onto a MULTIPLE of the period (thin lines + a non-integer period alias in the
	# decimated profile, e.g. 45 or 93.33 px): check 1/2 and 1/3 of the lag at full resolution (lightly smoothed,
	# so sub-pixel line positions still overlap) and take the smallest lag that correlates as well
	var sm := _smooth3(hp)
	var sm_var := 0.0
	for v4 in sm:
		sm_var += v4 * v4
	sm_var /= n
	var here := _ac_near(sm, sm_var, p_best, 2)
	for _round in 3:
		var changed := false
		for k in [3, 2]:
			var sub := p_best / float(k)
			# mapgap-fix: also below MIN_CELL (a 25 px grid caught as 50 px must not be reported as 50)
			if sub < SUB_MIN * 0.95:
				continue
			var near := _ac_near(sm, sm_var, sub, 3)
			if float(near["val"]) >= 0.7 * float(here["val"]) and float(near["val"]) > 0.05:
				p_best = float(near["lag"])
				here = near
				var exact := _ac_near(hp, variance, p_best, 1)
				ac_best = float(exact["val"])
				changed = true
				break
		if not changed:
			break
	# mapgap-fix r2: periods above LARGE_CELL (up to MAX_CELL) are often a heavier line every 4th / 5th cell (or a
	# room module): a sub-period ½ … ⅕ whose lines are found at (nearly) every predicted position wins
	if p_best > LARGE_CELL:
		for k2 in [5, 4, 3, 2]:
			var sub2 := p_best / float(k2)
			if sub2 < MIN_CELL * 0.95:
				continue
			var fs := _fit_lines(hp, sub2, variance)
			if bool(fs.get("ok", false)) and float(fs["hits"]) >= 0.85 and int(fs["count"]) >= 4 and absf(float(fs["px"]) - sub2) < sub2 * 0.05:
				p_best = float(fs["px"])
				ac_best = float(_ac_near(hp, variance, p_best, 1)["val"])
				here = {"lag": p_best, "val": ac_best}
				break
	var fit := _fit_lines(hp, p_best, variance)
	if not bool(fit.get("ok", false)):
		return {"ok": false, "confidence": 0.0}
	fit["ac"] = maxf(0.0, maxf(ac_best, float(here["val"])))
	fit["confidence"] = _axis_confidence(fit)
	return fit


## [1, 2, 1] / 4 smoothing of a profile.
static func _smooth3(p: PackedFloat32Array) -> PackedFloat32Array:
	var n := p.size()
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		out[i] = (p[maxi(0, i - 1)] + 2.0 * p[i] + p[mini(n - 1, i + 1)]) * 0.25
	return out


## Best normalised autocorrelation of `p` for lags within ±half of `center` → {lag (sub-px parabola), val}.
static func _ac_near(p: PackedFloat32Array, variance: float, center: float, half: int) -> Dictionary:
	var n := p.size()
	var best_lag := int(roundf(center))
	var best := -INF
	var vals := {}
	for lag in range(maxi(2, int(floor(center)) - half), mini(n - 2, int(ceil(center)) + half) + 1):
		var s := 0.0
		for i in n - lag:
			s += p[i] * p[i + lag]
		var v := s / ((n - lag) * maxf(1e-9, variance))
		vals[lag] = v
		if v > best:
			best = v
			best_lag = lag
	var lag_f := float(best_lag)
	if vals.has(best_lag - 1) and vals.has(best_lag + 1):
		var y0: float = vals[best_lag - 1]
		var y1: float = vals[best_lag]
		var y2: float = vals[best_lag + 1]
		var den := y0 - 2.0 * y1 + y2
		if absf(den) > 1e-9:
			lag_f += clampf(0.5 * (y0 - y2) / den, -0.5, 0.5)
	return {"lag": lag_f, "val": best if best > -INF else 0.0}


## Fold, find the line phase, look up every predicted line, least-squares period + phase, quality measures.
## `fixed` (mapgap-fix r2, used by _refit when the other axis already measured the period): the period is kept,
## lines near the picture edge are searched in a clipped window and 2 lines are enough for the phase – a corridor
## picture 3 cells high has only 2 lines more than 12 % of a cell away from its edges.
static func _fit_lines(hp: PackedFloat32Array, period: float, variance: float, fixed: bool = false) -> Dictionary:
	var n := hp.size()
	var fold := _fold(hp, period, 0.0)
	var bins: PackedFloat32Array = fold
	var nb := bins.size()
	var peak := 0
	for b in nb:
		if absf(bins[b]) > absf(bins[peak]):
			peak = b
	var sign := 1.0 if bins[peak] >= 0.0 else -1.0
	var phase := (peak + 0.5) * period / nb
	var std := sqrt(variance)
	var p := period
	var hits := 0
	var expected := 0
	for _iter in 3:
		var ks := PackedFloat64Array()
		var xs := PackedFloat64Array()
		hits = 0
		expected = 0
		var win := maxi(2, int(p * 0.12))
		var k0 := int(floor(-phase / p))
		var k := k0
		while phase + k * p < n + p:
			var x0 := phase + k * p
			k += 1
			var lo_x := xi_lo(x0, win, n, fixed)
			if lo_x < 0:
				continue
			expected += 1
			var xi := int(roundf(x0))
			var bi := xi
			var bv := -INF
			for x in range(lo_x, mini(n - 1, xi + win) + 1):
				var v := hp[x] * sign
				if v > bv:
					bv = v
					bi = x
			if bv < std * 0.8 or bi <= 0 or bi >= n - 1:
				continue
			# centre of the line: centroid of the part above half the peak (thick lines have a flat bottom)
			var half := bv * 0.5
			var l := bi
			while l > maxi(0, xi - win) and hp[l - 1] * sign >= half:
				l -= 1
			var r := bi
			while r < mini(n - 1, xi + win) and hp[r + 1] * sign >= half:
				r += 1
			var sw := 0.0
			var sxw := 0.0
			for x in range(l, r + 1):
				var wgt := hp[x] * sign - half
				sw += wgt
				sxw += wgt * x
			ks.append(k - 1)
			xs.append(sxw / sw if sw > 1e-9 else float(bi))
			hits += 1
		if ks.size() < (2 if fixed else 3):
			return {"ok": false}
		if fixed:
			# known period: phase = mean of (x − p·k); nothing else to fit
			var acc := 0.0
			for i in ks.size():
				acc += xs[i] - p * ks[i]
			phase = acc / ks.size()
			continue
		# least squares x = phase + p k
		var sk := 0.0
		var sx := 0.0
		var skk := 0.0
		var skx := 0.0
		var m := float(ks.size())
		for i in ks.size():
			sk += ks[i]
			sx += xs[i]
			skk += ks[i] * ks[i]
			skx += ks[i] * xs[i]
		var den2 := m * skk - sk * sk
		if absf(den2) < 1e-9:
			return {"ok": false}
		var np := (m * skx - sk * sx) / den2
		if np < SUB_MIN * 0.85 or np > MAX_CELL * 1.1 or absf(np - p) > p * 0.08:
			break
		p = np
		phase = (sx - p * sk) / m
	phase = fposmod(phase, p)
	# quality of the fold at the final period
	var g := _fold(hp, p, 0.0)
	var gb := g.size()
	var pk := int(floor(phase / p * gb)) % gb
	var best_v := 0.0
	for d in range(-2, 3):
		var bb := posmod(pk + d, gb)
		if g[bb] * sign > best_v:
			best_v = g[bb] * sign
			pk = bb
	var wbin := maxi(1, int(roundf(gb * 0.12)))
	var e_in := 0.0
	var e_tot := 0.0
	var out_sum := 0.0
	var out_sq := 0.0
	var out_n := 0
	for b in gb:
		var e := g[b] * g[b]
		e_tot += e
		var dist := absi(b - pk)
		dist = mini(dist, gb - dist)
		if dist <= wbin:
			e_in += e
		else:
			out_sum += g[b]
			out_sq += e
			out_n += 1
	var conc := e_in / maxf(1e-9, e_tot)
	var o_mean := out_sum / maxf(1.0, out_n)
	var o_std := sqrt(maxf(1e-9, out_sq / maxf(1.0, out_n) - o_mean * o_mean))
	var snr := (best_v - o_mean * sign) / o_std
	return {"ok": true, "px": p, "phase": phase, "sign": sign, "conc": conc, "snr": snr,
		"hits": float(hits) / maxf(1.0, expected), "count": hits, "conc_base": float(2 * wbin + 1) / gb}


## First index of the search window of a predicted line at `x0` (window ±win), −1 = skip this line. Normal fits
## skip lines whose window leaves the profile; `fixed` fits clip the window (the line itself must be inside).
static func xi_lo(x0: float, win: int, n: int, fixed: bool) -> int:
	if not fixed:
		return -1 if (x0 < win or x0 > n - 1 - win) else int(roundf(x0)) - win
	var xi := int(roundf(x0))
	if xi < 1 or xi > n - 2:
		return -1
	return maxi(0, xi - win)


## Mean of hp per phase bin (one bin per px of the period).
static func _fold(hp: PackedFloat32Array, period: float, phase: float) -> PackedFloat32Array:
	var nb := maxi(4, int(roundf(period)))
	var sums := PackedFloat32Array()
	sums.resize(nb)
	var counts := PackedInt32Array()
	counts.resize(nb)
	var k := nb / period
	for i in hp.size():
		var b := int(fposmod(i - phase, period) * k) % nb
		sums[b] += hp[i]
		counts[b] += 1
	for b in nb:
		if counts[b] > 0:
			sums[b] /= counts[b]
	return sums


static func _axis_confidence(f: Dictionary) -> float:
	var ac := clampf((float(f["ac"]) - 0.05) / 0.25, 0.0, 1.0)
	var base := float(f.get("conc_base", 0.25))
	var conc := clampf((float(f["conc"]) - base - 0.15) / maxf(0.05, 0.75 - base), 0.0, 1.0)
	var snr := clampf((float(f["snr"]) - 4.0) / 8.0, 0.0, 1.0)
	var hits := clampf((float(f["hits"]) - 0.4) / 0.45, 0.0, 1.0)
	# all four must hold: a geometric mean punishes any weak one
	return pow(maxf(0.0, ac * conc * snr * hits), 0.25)


## Merge the axes (square cells). One axis may have caught a multiple of the other's period.
static func _combine(ax: Dictionary, ay: Dictionary, profs: Array[PackedFloat32Array]) -> Dictionary:
	var okx := bool(ax.get("ok", false))
	var oky := bool(ay.get("ok", false))
	if okx and oky:
		var px := float(ax["px"])
		var py := float(ay["px"])
		if absf(px - py) / maxf(px, py) > 0.03:
			# multiple of the other? re-fit the coarser axis at the finer period
			var fine := minf(px, py)
			var ratio := maxf(px, py) / fine
			if absf(ratio - roundf(ratio)) < 0.06 and roundf(ratio) >= 2.0:
				if px > py:
					var rx := _refit(profs[0], fine)
					if bool(rx.get("ok", false)) and float(rx["confidence"]) >= float(ax["confidence"]) * 0.6:
						ax = rx
				else:
					var ry := _refit(profs[1], fine)
					if bool(ry.get("ok", false)) and float(ry["confidence"]) >= float(ay["confidence"]) * 0.6:
						ay = ry
		px = float(ax["px"])
		py = float(ay["px"])
		if absf(px - py) / maxf(px, py) <= 0.03:
			var cx := float(ax["confidence"])
			var cy := float(ay["confidence"])
			var wx := float(ax.get("count", 1)) + 0.001
			var wy := float(ay.get("count", 1)) + 0.001
			var p := (px * wx + py * wy) / (wx + wy)
			return {"ok": true, "px": p, "origin": Vector2(fposmod(float(ax["phase"]), p), fposmod(float(ay["phase"]), p)),
				"confidence": snappedf(minf(cx, cy), 0.001), "x": ax, "y": ay}
		# disagreeing axes: report the stronger one, low confidence
		var strong := ax if float(ax["confidence"]) >= float(ay["confidence"]) else ay
		return {"ok": true, "px": float(strong["px"]), "origin": Vector2(fposmod(float(ax["phase"]), float(strong["px"])), fposmod(float(ay["phase"]), float(strong["px"]))),
			"confidence": snappedf(minf(float(strong["confidence"]) * 0.3, MEDIUM - 0.05), 0.001), "x": ax, "y": ay}
	if okx or oky:
		var one := ax if okx else ay
		var other := ay if okx else ax
		# the silent axis: try the found period there (a grid with very faint lines in one direction)
		var silent := profs[1] if okx else profs[0]
		var re := _refit(silent, float(one["px"]))
		if not (bool(re.get("ok", false)) and float(re["confidence"]) > 0.2):
			# mapgap-fix r2: a corridor picture (≤ 3 cells on its short side) has too few lines there for a free fit;
			# the period is known from the other axis, so fit only the phase (2 lines, edge lines included)
			var re2 := _refit(silent, float(one["px"]), true)
			if bool(re2.get("ok", false)):
				re = re2
		var p2 := float(one["px"])
		var origin := Vector2.ZERO
		var conf := float(one["confidence"]) * 0.55
		var measured := false
		if bool(re.get("ok", false)) and float(re["confidence"]) > 0.2:
			conf = minf(float(one["confidence"]), float(re["confidence"]))
			other = re
			measured = true
		var ph_o := float(other.get("phase", 0.0)) if bool(other.get("ok", false)) else 0.0
		if not measured:
			# mapgap-fix r2: no line position measured on the silent axis – the crossing there would be made up (0).
			# Never applied: below MEDIUM, note "axis" (lines found in one direction only)
			conf = minf(conf, MEDIUM - 0.05)
		origin = Vector2(float(one["phase"]), ph_o) if okx else Vector2(ph_o, float(one["phase"]))
		return {"ok": true, "px": p2, "origin": Vector2(fposmod(origin.x, p2), fposmod(origin.y, p2)), "confidence": snappedf(conf, 0.001),
			"x": ax if okx else other, "y": other if okx else ay, "one_axis": not measured}
	return {"ok": false, "confidence": 0.0, "x": ax, "y": ay}


## Fit lines of a known period into a profile (used to reconcile the axes).
## `fixed` (mapgap-fix r2): keep the period, 2 lines are enough (short side of a corridor picture, see _fit_lines).
static func _refit(prof: PackedFloat32Array, period: float, fixed: bool = false) -> Dictionary:
	var hp := highpass(prof)
	var n := hp.size()
	if n < period * (1.5 if fixed else 3.0):
		return {"ok": false}
	var mean := 0.0
	for v in hp:
		mean += v
	mean /= n
	var var_sum := 0.0
	for i in n:
		hp[i] -= mean
		var_sum += hp[i] * hp[i]
	var variance := var_sum / n
	if variance < 1e-6:
		return {"ok": false}
	var lag := int(roundf(period))
	var s := 0.0
	for i in n - lag:
		s += hp[i] * hp[i + lag]
	var fit := _fit_lines(hp, period, variance, fixed)
	if not bool(fit.get("ok", false)):
		return {"ok": false}
	fit["ac"] = maxf(0.0, s / ((n - lag) * variance))
	fit["confidence"] = _axis_confidence(fit)
	return fit


## Step 6 (v3): look at the found lines in the picture itself and lower the confidence of floors that only LOOK
## like a grid in the projection profiles (see the header). Sets out.note / out.structure, changes out.confidence.
static func _judge_structure(out: Dictionary, data: PackedByteArray, w: int, h: int) -> void:
	var p := float(out["px"])
	var o: Vector2 = out["origin"]
	var conf := float(out["confidence"])
	var note := ""
	var sx := _line_stats(data, w, h, p, o, true, _axis_sign(out.get("x", {})))
	var sy := _line_stats(data, w, h, p, o, false, _axis_sign(out.get("y", {})))
	var stagger := maxf(float(sx["alt"]), float(sy["alt"]))
	var across := (float(sx["across"]) + float(sy["across"])) * 0.5
	var within := (float(sx["within"]) + float(sy["within"])) * 0.5
	var tiles := across >= 2.5 and across > within * 1.8 + 1.0
	var present := minf(float(sx["present"]), float(sy["present"]))
	# mapgap-fix r2: a rhythm in the line presence (⅓ / ¼ running bond: a joint in every 3rd / 4th slot) is a bond too
	var per := maxf(float(sx.get("per", 0.0)), float(sy.get("per", 0.0)))
	# mapgap-fix r2: seams that change colour across (laid floor) AND break off in many slots (flagstones, parquet,
	# bonds) are a floor pattern. A grid drawn OVER the floor never looks like seams, so a grid that is only partly
	# drawn (parchment border, void, furniture over it) is not affected; straight seams through the whole picture
	# (square tiles) stay "tiles"
	var laid := tiles and present <= LAID_PRESENT_MAX
	var pattern := stagger >= STAGGER_MAX or per >= PERIODIC_MIN or laid
	if pattern:
		note = "stagger"
		conf = minf(conf, MEDIUM - 0.05)
		# mapgap-fix r2: a hex grid also has edges that alternate from row to row – recognise it and say so
		var hx := _hex_check(data, w, h, p, o, float(sx["alt"]) >= float(sy["alt"]), out)
		if not hx.is_empty():
			note = str(hx["type"])
			out["px"] = float(hx["px"])
			out["origin"] = hx["origin"]
			out["hex"] = hx
	elif tiles:
		note = "tiles"
		conf = minf(conf, HIGH - 0.01)
	if p < MIN_CELL * 0.97 and not note.begins_with("hex"):
		if note.is_empty():
			note = "small"
		conf = minf(conf, HIGH - 0.01)
	if note.is_empty() and bool(out.get("one_axis", false)):
		note = "axis"
	out["confidence"] = snappedf(conf, 0.001)
	out["note"] = note
	out["structure"] = {"stagger": snappedf(stagger, 0.001), "per": snappedf(per, 0.001), "across": snappedf(across, 0.01),
		"within": snappedf(within, 0.01), "present": snappedf(present, 0.001)}


## mapgap-fix r2: is a staggered result a HEX grid? A hex lattice of size H (MapGeo convention: H = distance of
## neighbouring centres) has straight edges every p = H / 2 along one axis (pointy-top: vertical edges along x),
## present in alternating bands of rows that repeat every 2·R, R = √3·p, AND slanted edges at ±30° between them.
## 1. s(t) = line-ness at the even straight-edge positions − at the odd ones, per pixel line t across: a hex grid
##    flips its sign every R (autocorrelation ≤ −0.35 at R, ≥ +0.35 at 2R; a ½ brick bond flips every p, not every R).
## 2. phase of the even bands from the fundamental of s → the hex centres; then a template test on the picture:
##    the predicted slanted edges must be lines too (≥ ½ of the straight edges' contrast). Bricks fail this.
## → {} or {type "hex_h" | "hex_v", px (hex size), origin (MapProps lattice offset, picture px), c1, c2, straight, slanted}.
static func _hex_check(data: PackedByteArray, w: int, h: int, p: float, o: Vector2, straight_vertical: bool, out: Dictionary) -> Dictionary:
	var res := _hex_try(data, w, h, p, o, straight_vertical, out)
	if res.is_empty():
		res = _hex_try(data, w, h, p, o, not straight_vertical, out)
	return res


static func _hex_try(data: PackedByteArray, w: int, h: int, p: float, o: Vector2, vertical: bool, out: Dictionary) -> Dictionary:
	if p < 8.0:
		return {}
	var a_len := w if vertical else h        # straight edges at a = oa + k·p
	var t_len := h if vertical else w
	var oa := o.x if vertical else o.y
	var sign := _axis_sign(out.get("x" if vertical else "y", {}))
	if sign == 0.0:
		sign = -1.0
	var big_r := sqrt(3.0) * p
	if t_len < big_r * 4.0 or a_len < p * 6.0:
		return {}
	# ---- 1. s(t) over up to 24 straight-edge positions (centred) and up to 4096 pixel lines
	var k_lo := int(ceil((2.0 - oa) / p))
	var k_hi := int(floor((a_len - 3.0 - oa) / p))
	if k_hi - k_lo > 23:
		var km := (k_lo + k_hi) / 2
		k_lo = km - 12
		k_hi = km + 11
	if k_hi - k_lo < 5:
		return {}
	var t0 := 0
	var t1 := t_len
	if t_len > 4096:
		t0 = (t_len - 4096) / 2
		t1 = t0 + 4096
	var sv := PackedFloat32Array()
	sv.resize(t1 - t0)
	for t in range(t0, t1):
		var ev := 0.0
		var od := 0.0
		var ne := 0
		var no := 0
		for k in range(k_lo, k_hi + 1):
			var a := int(roundf(oa + k * p))
			var best := -INF
			for d in range(-1, 2):
				var v := float(_px(data, w, a + d, t, vertical)) * sign
				best = maxf(best, v)
			if posmod(k, 2) == 0:
				ev += best
				ne += 1
			else:
				od += best
				no += 1
		sv[t - t0] = ev / maxf(1.0, ne) - od / maxf(1.0, no)
	var n := sv.size()
	var mean := 0.0
	for v in sv:
		mean += v
	mean /= n
	var c0 := 0.0
	for i in n:
		sv[i] -= mean
		c0 += sv[i] * sv[i]
	if c0 < 1e-6:
		return {}
	var c1 := _lag_corr(sv, big_r) / c0
	var c2 := _lag_corr(sv, 2.0 * big_r) / c0
	if c1 > -0.35 or c2 < 0.35:
		return {}
	# ---- 2. phase of the even bands (fundamental, period 2R) → hex centres; template test
	var sc := 0.0
	var ss := 0.0
	for i in n:
		var ang := TAU * float(i + t0) / (2.0 * big_r)
		sc += sv[i] * cos(ang)
		ss += sv[i] * sin(ang)
	var t_e := fposmod(atan2(ss, sc) / TAU * 2.0 * big_r, 2.0 * big_r)
	var r := 2.0 * p / sqrt(3.0)
	var e_str := 0.0
	var e_sla := 0.0
	var e_in := 0.0
	var n_str := 0
	var n_sla := 0
	var n_in := 0
	var rows := int(floor((t_len - t_e) / big_r))
	var row_step := maxi(1, rows / 16)
	var hexes := 0
	for row in range(0, rows + 1, row_step):
		var ct := t_e + row * big_r
		if ct < r + 2.0 or ct > t_len - r - 3.0:
			continue
		# centres between the even edges in the even bands (odd k), between the odd edges one row further (even k)
		var want := 1 if row % 2 == 0 else 0
		var first := k_lo + (0 if posmod(k_lo, 2) == want else 1)
		for k in range(first, k_hi, 2):
			var ca := oa + k * p
			if ca < p + 2.0 or ca > a_len - p - 3.0:
				continue
			hexes += 1
			for f: float in [-0.6, 0.0, 0.6]:
				for side: float in [-1.0, 1.0]:
					e_str += _lineness(data, w, h, ca + side * p, ct + f * r * 0.5, vertical, sign)
					n_str += 1
			for u: float in [0.25, 0.5, 0.75]:
				for sa: float in [-1.0, 1.0]:
					for st: float in [-1.0, 1.0]:
						e_sla += _lineness(data, w, h, ca + sa * p * (1.0 - u), ct + st * (r * 0.5 + u * r * 0.5), vertical, sign)
						n_sla += 1
			for q: Vector2 in [Vector2(0.5 * p, 0.0), Vector2(-0.5 * p, 0.0), Vector2(0.0, 0.45 * r), Vector2(0.0, -0.45 * r), Vector2.ZERO]:
				e_in += _lineness(data, w, h, ca + q.x, ct + q.y, vertical, sign)
				n_in += 1
	if hexes < 6:
		return {}
	var straight := e_str / n_str - e_in / n_in
	var slanted := e_sla / n_sla - e_in / n_in
	if straight < 6.0 or slanted < straight * 0.5:
		return {}
	var hx := 2.0 * p
	# a hex centre in picture px; MapGeo lattice: centre of cell (0, 0) = offset + (½, HEX_R)·H (pointy-top rows),
	# (HEX_R, ½)·H (flat-top columns); the offset repeats every (H, √3·H) resp. (√3·H, H)
	var ca0 := oa + (k_lo + (1 if posmod(k_lo, 2) == 0 else 0)) * p
	var centre := Vector2(ca0, t_e) if vertical else Vector2(t_e, ca0)
	var hex_r := 1.0 / sqrt(3.0)
	var off := centre - (Vector2(0.5, hex_r) if vertical else Vector2(hex_r, 0.5)) * hx
	var per := Vector2(hx, sqrt(3.0) * hx) if vertical else Vector2(sqrt(3.0) * hx, hx)
	off = Vector2(fposmod(off.x, per.x), fposmod(off.y, per.y))
	return {"type": "hex_h" if vertical else "hex_v", "px": hx, "origin": off, "c1": snappedf(c1, 0.01), "c2": snappedf(c2, 0.01),
		"straight": snappedf(straight, 0.1), "slanted": snappedf(slanted, 0.1)}


## Σ s[i]·s[i + lag] with a fractional lag (linear interpolation).
static func _lag_corr(s: PackedFloat32Array, lag: float) -> float:
	var n := s.size()
	var li := int(floor(lag))
	var fr := lag - li
	var acc := 0.0
	for i in n - li - 1:
		acc += s[i] * (s[i + li] * (1.0 - fr) + s[i + li + 1] * fr)
	return acc


## Grey value at (a, t) (a along the straight edges' axis), clamped into the picture.
static func _px(data: PackedByteArray, w: int, a: int, t: int, vertical: bool) -> int:
	var x := a if vertical else t
	var y := t if vertical else a
	var h := data.size() / w
	return data[clampi(y, 0, h - 1) * w + clampi(x, 0, w - 1)]


## Strongest line response (grey · sign) in the 3 × 3 pixels around (a, t).
static func _lineness(data: PackedByteArray, w: int, _h: int, a: float, t: float, vertical: bool, sign: float) -> float:
	var ai := int(roundf(a))
	var ti := int(roundf(t))
	var best := -INF
	for da in range(-1, 2):
		for dt in range(-1, 2):
			best = maxf(best, float(_px(data, w, ai + da, ti + dt, vertical)) * sign)
	return best


static func _axis_sign(a: Variant) -> float:
	if a is Dictionary and (a as Dictionary).has("sign"):
		return float((a as Dictionary)["sign"])
	return 0.0


## Lines of one direction (`vertical` = the lines at x = origin.x + k·p) sampled in the middle of every cell row
## (so the crossing lines are not measured) → {alt: share of line slots that alternate present / absent / present
## along a cell row (brick bonds), present: share of slots with a line, across: mean brightness step across a line
## (floor tiles change colour at a seam), within: the same step in the middle of the cells (texture baseline)}.
## Grey levels 0..255. At most 64 lines × 40 cell rows × 5 sampled pixel rows.
static func _line_stats(data: PackedByteArray, w: int, h: int, p: float, o: Vector2, vertical: bool, sign: float) -> Dictionary:
	var empty := {"alt": 0.0, "present": 1.0, "across": 0.0, "within": 0.0}
	var along := w if vertical else h      # the lines' positions run along this side
	var other := h if vertical else w      # the lines run along this side
	var ol := o.x if vertical else o.y
	var oo := o.y if vertical else o.x
	var a := clampi(roundi(p * 0.04), 1, 6)                 # half width of the line window
	var r_in := a + 2
	var r_out := mini(r_in + maxi(2, a), int(p * 0.5) - 1)   # brightness ring beside the line
	if r_out <= r_in or p < 8.0:
		return empty
	# line indices (contiguous, centred) and cell rows (evenly spread)
	var k0 := int(ceil((r_out + 1 - ol) / p))
	var k1 := int(floor((along - 2 - r_out - ol - p * 0.5) / p))
	if k1 - k0 + 1 > 64:
		var mid := (k0 + k1) / 2
		k0 = mid - 32
		k1 = mid + 31
	var j0 := int(ceil(-oo / p))
	var j1 := int(floor((other - oo) / p)) - 1
	if k1 - k0 < 3 or j1 < j0:
		return empty
	# mapgap-fix r2: contiguous cell rows (centred), so a joint that comes back every 3rd / 4th row stays periodic
	if j1 - j0 + 1 > 40:
		var midj := (j0 + j1) / 2
		j0 = midj - 20
		j1 = midj + 19
	var nj := j1 - j0 + 1
	var rows_t := [0.3, 0.4, 0.5, 0.6, 0.7]
	var strength: Array = []          # [band][line]
	var all_s := PackedFloat32Array()
	var across_sum := 0.0
	var within_sum := 0.0
	var count := 0
	for bi in nj:
		var j := j0 + bi
		var line_s := PackedFloat32Array()
		for k in range(k0, k1 + 1):
			var c := ol + k * p
			var m := _window_stats(data, w, h, c, oo + j * p, p, rows_t, a, r_in, r_out, vertical)
			var mm := _window_stats(data, w, h, c + p * 0.5, oo + j * p, p, rows_t, a, r_in, r_out, vertical)
			var s := (m.x - (m.y + m.z) * 0.5)
			line_s.append(s)
			all_s.append(s)
			across_sum += absf(m.y - m.z)
			within_sum += absf(mm.y - mm.z)
			count += 1
		strength.append(line_s)
	if count == 0:
		return empty
	# line sign: dark lines (−) or light lines (+); from the profile fit, else from the data
	if sign == 0.0:
		var tot := 0.0
		for v in all_s:
			tot += v
		sign = 1.0 if tot >= 0.0 else -1.0
	var signed := PackedFloat32Array()
	for v in all_s:
		signed.append(v * sign)
	var sorted := signed.duplicate()
	sorted.sort()
	var ref := sorted[int(sorted.size() * 0.8)]
	var res := {"alt": 0.0, "present": 1.0, "across": across_sum / count, "within": within_sum / count}
	if ref < 2.0:
		return res      # no clear lines in the picture itself: nothing to judge
	var thr := ref * 0.4
	var iso := 0
	var slots := 0
	var present := 0
	var total := 0
	var grid: Array = []              # [band] → PackedByteArray presence per line
	for line_s: PackedFloat32Array in strength:
		var pres := PackedByteArray()
		for v in line_s:
			pres.append(1 if v * sign >= thr else 0)
		grid.append(pres)
		for i in pres.size():
			total += 1
			if pres[i] != 0:
				present += 1
			if i > 0 and i < pres.size() - 1:
				slots += 1
				if pres[i] != pres[i - 1] and pres[i] != pres[i + 1]:
					iso += 1
	res["alt"] = float(iso) / maxf(1.0, slots)
	res["present"] = float(present) / maxf(1.0, total)
	var per := _periodicity(grid)
	res["per"] = per["per"]
	res["lag"] = per["lag"]
	res["agree1"] = per["agree1"]
	return res


## mapgap-fix r2: is the line presence PERIODIC? Floor bonds put a joint into every 2nd / 3rd / 4th slot along a
## cell row and down a line (½, ⅓, ¼ running bond); a drawn grid is present nearly everywhere and is only missing
## where something covers it – in blobs, not in a rhythm. Pooled over both directions (along the cell rows and down
## the lines across the rows): agreement of a slot with the slot L further on, for L = 1 … 4.
## → {per: max over L = 2 … 4 of agree(L) − agree(1) (0 = no rhythm, 1 = a strict rhythm), lag: that L, agree1}.
static func _periodicity(grid: Array) -> Dictionary:
	var same := PackedInt32Array([0, 0, 0, 0, 0])
	var pairs := PackedInt32Array([0, 0, 0, 0, 0])
	var nb := grid.size()
	if nb == 0:
		return {"per": 0.0, "lag": 0, "agree1": 1.0}
	var nl := (grid[0] as PackedByteArray).size()
	for b in nb:
		var row: PackedByteArray = grid[b]
		for i in nl:
			for lag in range(1, 5):
				if i + lag < nl:
					pairs[lag] += 1
					if row[i] == row[i + lag]:
						same[lag] += 1
				if b + lag < nb:
					pairs[lag] += 1
					if row[i] == (grid[b + lag] as PackedByteArray)[i]:
						same[lag] += 1
	var a1 := float(same[1]) / maxf(1.0, pairs[1])
	var best := 0.0
	var best_lag := 0
	for lag in range(2, 5):
		if pairs[lag] == 0:
			continue
		var d := float(same[lag]) / pairs[lag] - a1
		if d > best:
			best = d
			best_lag = lag
	return {"per": best, "lag": best_lag, "agree1": a1}


## Mean brightness of the line window (x), the ring before it (y) and after it (z) at line position `c`, over the
## sampled pixel rows of the cell row starting at `band0`.
static func _window_stats(data: PackedByteArray, w: int, h: int, c: float, band0: float, p: float, rows_t: Array, a: int, r_in: int, r_out: int, vertical: bool) -> Vector3:
	var ci := int(roundf(c))
	var sc := 0.0
	var sl := 0.0
	var sr := 0.0
	var nc := 0
	var nr := 0
	for t: float in rows_t:
		var q := int(band0 + p * t)
		if vertical:
			if q < 0 or q >= h:
				continue
			var base := q * w
			if ci - r_out < 0 or ci + r_out >= w:
				continue
			for d in range(-a, a + 1):
				sc += data[base + ci + d]
			for d in range(r_in, r_out + 1):
				sl += data[base + ci - d]
				sr += data[base + ci + d]
		else:
			if q < 0 or q >= w:
				continue
			if ci - r_out < 0 or ci + r_out >= h:
				continue
			for d in range(-a, a + 1):
				sc += data[(ci + d) * w + q]
			for d in range(r_in, r_out + 1):
				sl += data[(ci - d) * w + q]
				sr += data[(ci + d) * w + q]
		nc += 2 * a + 1
		nr += r_out - r_in + 1
	if nc == 0:
		return Vector3.ZERO
	return Vector3(sc / nc, sl / nr, sr / nr)


## Classify a confidence: "known" (>= HIGH), "check" (>= MEDIUM), "estimated".
static func level(confidence: float) -> String:
	if confidence >= HIGH:
		return "known"
	if confidence >= MEDIUM:
		return "check"
	return "estimated"
