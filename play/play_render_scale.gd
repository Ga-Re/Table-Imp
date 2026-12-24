class_name PlayRenderScale
extends RefCounted
## Inner resolution of the players' map picture, in one place (performance package 1).
##
## The player window always has the size of its display, and everything on its stage (pause screen, initiative,
## handouts, dice, codes, calibration) is drawn in every pixel of it. Only the map is rendered into its own viewport
## (PlayWindow), and that viewport may have fewer pixels than the stage shows:
##
##   render size   = logical size × scale        (per axis, whole pixels, see size_for)
##   camera zoom   = logical zoom × scale        (the same part of the map, PlayWindow does this)
##
## Everything else – Play.tv_zoom(), the dashed frame on the GM map, the physical scale (PlayCalibration) – stays in
## logical pixels and never sees the scale.
##
## The GM chooses per display (settings key "play_render_scale", keyed like the calibration profiles):
##   0     automatic: the panel's own pixels. macOS draws every window in the pixel density of the densest screen
##         that is connected; a window on a normal screen next to a Retina screen is rendered with twice the pixels
##         per axis and scaled down by the system afterwards. Automatic renders the map in the pixels the panel
##         really has (enlarged pixel for pixel, so the picture on the glass is the same) – a quarter of the work.
##         On every other display automatic is 100 %.
##   1     100 %: every pixel of the window, as before this package.
##   0.75, 0.5   fewer pixels, enlarged softly: for very large displays or weak graphics hardware.

const SETTINGS_KEY := "play_render_scale"
const AUTO := 0.0
const MIN := 0.3
## [English label (translated at display), value]
const CHOICES: Array = [["Automatic##resolution", 0.0], ["100 %", 1.0], ["75 %", 0.75], ["50 %", 0.5]]


## The saved choice of a display (PlayCalibration.profile_key): 0 = automatic, else 0.3 … 1.
static func load_choice(key: String) -> float:
	var all: Variant = App.get_setting(SETTINGS_KEY, {})
	if not (all is Dictionary) or not (all as Dictionary).has(key):
		return AUTO
	return clean(Store.f((all as Dictionary)[key], AUTO))


static func save_choice(key: String, choice: float) -> void:
	var all: Variant = App.get_setting(SETTINGS_KEY, {})
	var d: Dictionary = (all as Dictionary).duplicate(true) if all is Dictionary else {}
	d[key] = clean(choice)
	App.set_setting(SETTINGS_KEY, d)


## A choice as it may be stored: automatic, or a factor in its limits.
static func clean(choice: float) -> float:
	return AUTO if choice <= 0.0 or is_nan(choice) else clampf(choice, MIN, 1.0)


## Share of the window's pixels (per axis) the panel of this screen really has: 1 on most displays, 0.5 for a normal
## screen beside a Retina screen on macOS (see above). Only macOS is known to render windows above the panel's density.
static func panel_ratio(screen: int) -> float:
	if App.is_headless() or OS.get_name() != "macOS":
		return 1.0
	var n := DisplayServer.get_screen_count()
	if screen < 0 or screen >= n:
		return 1.0
	return ratio_of(DisplayServer.screen_get_scale(screen), DisplayServer.screen_get_max_scale())


## The same from the two densities (tests).
static func ratio_of(own_scale: float, max_scale: float) -> float:
	if own_scale <= 0.0 or max_scale <= 0.0 or own_scale >= max_scale:
		return 1.0
	return clampf(own_scale / max_scale, MIN, 1.0)


## The factor a choice means on a panel with this ratio.
static func resolve(choice: float, ratio: float) -> float:
	choice = clean(choice)
	return clampf(ratio, MIN, 1.0) if choice == AUTO else choice


## Pixels of the map picture for a stage of `logical` pixels: whole numbers, never empty.
static func size_for(logical: Vector2, scale: float) -> Vector2i:
	return Vector2i(maxi(2, roundi(logical.x * scale)), maxi(2, roundi(logical.y * scale)))


## The picture can be enlarged pixel for pixel (no smoothing): every pixel of it covers a whole number of the stage's.
static func is_whole(logical: Vector2, render: Vector2i) -> bool:
	if render.x <= 0 or render.y <= 0:
		return false
	var n := roundi(logical.x / render.x)
	return n >= 1 and render.x * n == roundi(logical.x) and render.y * n == roundi(logical.y)


## Translated name of a choice ("Automatic", "75 %").
static func label(choice: float) -> String:
	choice = clean(choice)
	for c: Array in CHOICES:
		if is_equal_approx(float(c[1]), choice):
			return I18n.t(str(c[0]))
	return "%d %%" % roundi(choice * 100.0)
