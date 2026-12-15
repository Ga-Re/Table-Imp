class_name PlayCalibration
extends RefCounted
## Physical calibration of the player display (TV table): pure math + per-display profiles.
##
##   ppi  = sqrt(res_w² + res_h²) / diagonal_in
##   zoom = ppi * (cell_mm / 25.4) / map_grid_px          (screen px per map px)
##
## Profiles are stored in the settings (key "play_displays") per display, keyed by
## `profile_key(screen_index, native_size)`. Never trust DisplayServer.screen_get_dpi (see research).

const MM_PER_INCH := 25.4
const SETTINGS_KEY := "play_displays"
## [label, diagonal in inch]
const PRESETS: Array = [["24″ Monitor", 24.0], ["27″ Monitor", 27.0], ["32″ TV", 32.0], ["40″ TV", 40.0], ["43″ TV", 43.0], ["50″ TV", 50.0], ["55″ TV", 55.0], ["65″ TV", 65.0]]
## [English label (translated at display, see PlayCalibrationDialog), mm]
const CELL_PRESETS: Array = [["1 inch (25.4 mm)", 25.4], ["25 mm", 25.0], ["1.5 inch (38.1 mm)", 38.1], ["2 inch (50.8 mm)", 50.8], ["20 mm", 20.0]]


## Pixels per inch of a panel from its diagonal and native resolution.
static func ppi(diagonal_in: float, res_w: float, res_h: float) -> float:
	if diagonal_in <= 0.0 or res_w <= 0.0 or res_h <= 0.0:
		return 0.0
	return sqrt(res_w * res_w + res_h * res_h) / diagonal_in


## Pixels per inch from the visible panel width in mm.
static func ppi_from_width(width_mm: float, res_w: float) -> float:
	if width_mm <= 0.0 or res_w <= 0.0:
		return 0.0
	return res_w / (width_mm / MM_PER_INCH)


## Visible width in mm of a panel with this diagonal and aspect ratio.
static func width_mm_from_diagonal(diagonal_in: float, res_w: float, res_h: float) -> float:
	if diagonal_in <= 0.0 or res_w <= 0.0 or res_h <= 0.0:
		return 0.0
	return diagonal_in * MM_PER_INCH * res_w / sqrt(res_w * res_w + res_h * res_h)


static func diagonal_from_width_mm(width_mm: float, res_w: float, res_h: float) -> float:
	if width_mm <= 0.0 or res_w <= 0.0 or res_h <= 0.0:
		return 0.0
	return width_mm / MM_PER_INCH * sqrt(res_w * res_w + res_h * res_h) / res_w


## Camera zoom (screen px per map px) so that one grid cell measures `cell_mm` on the glass.
static func zoom_for(p_ppi: float, cell_mm: float, grid_px: float, fine: float = 1.0) -> float:
	if p_ppi <= 0.0 or cell_mm <= 0.0 or grid_px <= 0.0:
		return 1.0
	return p_ppi * (cell_mm / MM_PER_INCH) / grid_px * fine


## Size in mm of one grid cell on the glass at a given zoom (inverse of zoom_for).
static func cell_mm_at(p_ppi: float, zoom: float, grid_px: float) -> float:
	if p_ppi <= 0.0:
		return 0.0
	return zoom * grid_px / p_ppi * MM_PER_INCH


static func default_profile(res_w: int = 1920, res_h: int = 1080) -> Dictionary:
	return {
		"diagonal_in": 0.0,              # panel diagonal in inch (0 = not calibrated yet)
		"width_mm": 0.0,                 # visible width in mm; if > 0 it wins over the diagonal
		"res_w": res_w, "res_h": res_h,  # native resolution the diagonal refers to
		"cell_mm": MM_PER_INCH,          # desired physical grid cell size
		"fine": 1.0,                     # fine-tune factor from the ruler screen (0.9 … 1.1)
	}


static func is_calibrated(p: Dictionary) -> bool:
	return Store.f(p.get("diagonal_in", 0.0)) > 0.0 or Store.f(p.get("width_mm", 0.0)) > 0.0


## Physical width in mm described by a profile (0 if not calibrated).
static func profile_width_mm(p: Dictionary) -> float:
	var w := Store.f(p.get("width_mm", 0.0))
	if w > 0.0:
		return w
	return width_mm_from_diagonal(Store.f(p.get("diagonal_in", 0.0)), Store.f(p.get("res_w", 1920)), Store.f(p.get("res_h", 1080)))


## Effective ppi of the display for a framebuffer that is `actual_px_w` pixels wide (the window
## may run at another resolution than the panel's native one, e.g. scaled HiDPI modes).
## Not calibrated → a sensible guess (43″ 16:9) so the view is usable before calibration.
static func profile_ppi(p: Dictionary, actual_px_w: float) -> float:
	var w := profile_width_mm(p)
	if w <= 0.0:
		w = width_mm_from_diagonal(43.0, 16.0, 9.0)
	return ppi_from_width(w, actual_px_w)


## Locked zoom for a profile on a framebuffer of `actual_px_w` px width and a map grid of `grid_px`.
static func profile_zoom(p: Dictionary, actual_px_w: float, grid_px: float) -> float:
	return zoom_for(profile_ppi(p, actual_px_w), Store.f(p.get("cell_mm", MM_PER_INCH), MM_PER_INCH), grid_px, clampf(Store.f(p.get("fine", 1.0), 1.0), 0.5, 2.0))


static func profile_key(screen: int, size: Vector2i) -> String:
	return "%d:%dx%d" % [screen, size.x, size.y]


static func load_profile(key: String, res: Vector2i = Vector2i(1920, 1080)) -> Dictionary:
	var all: Variant = App.get_setting(SETTINGS_KEY, {})
	var p: Dictionary = {}
	if all is Dictionary and (all as Dictionary).get(key) is Dictionary:
		p = ((all as Dictionary)[key] as Dictionary).duplicate(true)
	return Model.fill(p, default_profile(res.x, res.y))


static func save_profile(key: String, p: Dictionary) -> void:
	var all: Variant = App.get_setting(SETTINGS_KEY, {})
	var d: Dictionary = (all as Dictionary).duplicate(true) if all is Dictionary else {}
	d[key] = p.duplicate(true)
	App.set_setting(SETTINGS_KEY, d)


## "43″ · 51 ppi · Cell 25.4 mm" (translated)
static func describe(p: Dictionary, actual_px_w: float = 0.0) -> String:
	if not is_calibrated(p):
		return I18n.t("Not calibrated")
	var w := profile_width_mm(p)
	var px := actual_px_w if actual_px_w > 0.0 else Store.f(p.get("res_w", 1920))
	var parts := PackedStringArray()
	if Store.f(p.get("width_mm", 0.0)) > 0.0:
		parts.append(I18n.t("%d mm wide") % int(round(w)))
	else:
		parts.append("%s″" % fmt(Store.f(p.get("diagonal_in", 0.0))))
	parts.append("%d ppi" % int(round(ppi_from_width(w, px))))
	parts.append(I18n.t("Cell %s mm") % fmt(Store.f(p.get("cell_mm", MM_PER_INCH))))
	return " · ".join(parts)


## Number in the UI language: 25.4 -> "25.4" (en) / "25,4" (de), 43.0 -> "43"
static func fmt(v: float, decimals: int = 1) -> String:
	var s := String.num(v, decimals)
	return s.replace(".", ",") if I18n.language == "de" else s
