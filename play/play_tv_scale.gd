class_name PlayTvScale
extends RefCounted
## The TV scale chain (wave 7, "the grid on the TV always has the same size"), in one place:
##
##   map px per cell (grid.px, any value: 70, 100, 140, 256 …)
##     → Play camera zoom in "Physical 1:1" mode = ppi × (cell_mm / 25.4) / grid_px × fine   (PlayCalibration.profile_zoom)
##     → player window px (fullscreen = the display's framebuffer width, the ppi refers to it)
##     → physical size on the glass = zoom × grid_px / (ppi × fine) × 25.4 mm = cell_mm
##
## The map's px per cell cancels out, so every map — also image / video maps wrapped on the fly (grid from the
## item's meta) and after map / scene switches (Play._load_scene → apply_tv) — shows cells of exactly cell_mm.
## `fine` is the ruler fine-tuning factor: it corrects the panel's real ppi (calibration screen uses ppi × fine).

## Result for a map grid of `grid_px` map px per cell. profile / px_w default to the chosen display (Play).
## {calibrated, cell_mm (physical cell edge), target_mm (desired), zoom, ppi (effective), px_w, grid_px, fine}
static func for_grid(grid_px: float, profile: Dictionary = {}, px_w: float = -1.0) -> Dictionary:
	var p := profile if not profile.is_empty() else Play.profile()
	var w := px_w if px_w > 0.0 else Play.physical_px_width()
	var gp := maxf(1.0, grid_px)
	var fine := clampf(Store.f(p.get("fine", 1.0), 1.0), 0.5, 2.0)
	var ppi := PlayCalibration.profile_ppi(p, w)
	var zoom := PlayCalibration.profile_zoom(p, w, gp)
	var target := Store.f(p.get("cell_mm", PlayCalibration.MM_PER_INCH), PlayCalibration.MM_PER_INCH)
	return {
		"calibrated": PlayCalibration.is_calibrated(p),
		"cell_mm": PlayCalibration.cell_mm_at(ppi * fine, zoom, gp),
		"target_mm": target,
		"zoom": zoom,
		"ppi": ppi * fine,
		"px_w": w,
		"grid_px": gp,
		"fine": fine,
	}


## Result for a map document (its grid). wave 11 (KEY iso): + "iso" (bool) — on an isometric grid the cell SIZE (grid.px)
## is the diamond's WIDTH, so at 1:1 a diamond is cell_mm wide on the glass (its height half of that; one diamond edge
## = cell_mm × √5 / 4 ≈ 0.56 × cell_mm). The chain itself is the same for every grid type.
static func for_map(doc: Dictionary, profile: Dictionary = {}, px_w: float = -1.0) -> Dictionary:
	var info := for_grid(MapGeo.grid_px(doc.get("grid", {})), profile, px_w)
	info["iso"] = MapGeo.grid_type(doc.get("grid", {})) == "iso"
	return info


## "On the TV: 1 cell = 25.4 mm (calibrated)" (translated).
static func describe(info: Dictionary) -> String:
	var mm := PlayCalibration.fmt(Store.f(info.get("cell_mm", 0.0)))
	if bool(info.get("iso", false)):   # wave 11 (KEY iso)
		if bool(info.get("calibrated", false)):
			return I18n.t("On the TV: 1 cell (diamond width) = %s mm (calibrated)") % mm
		return I18n.t("On the TV: 1 cell (diamond width) = %s mm (not calibrated yet – assumes a 43″ TV)") % mm
	if bool(info.get("calibrated", false)):
		return I18n.t("On the TV: 1 cell = %s mm (calibrated)") % mm
	return I18n.t("On the TV: 1 cell = %s mm (not calibrated yet – assumes a 43″ TV)") % mm


## Second line: "1920 px wide display · 51 ppi · zoom 0.51 for 100 px per cell" (translated).
static func details(info: Dictionary) -> String:
	return I18n.t("%d px wide display · %s ppi · zoom %s for %s px per cell") % [int(Store.f(info.get("px_w", 0.0))), PlayCalibration.fmt(Store.f(info.get("ppi", 0.0)), 0), PlayCalibration.fmt(Store.f(info.get("zoom", 0.0)), 3), PlayCalibration.fmt(Store.f(info.get("grid_px", 0.0)), 1)]
