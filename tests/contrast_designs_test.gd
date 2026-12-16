extends Node
## Package 2, task 7: in every built-in design the key elements read on their real ground – tabs, tab badges, chips,
## number-field arrows, the current initiative row, the TV initiative box, the hint line in Play, hit point texts.
## Text ≥ 4.5, muted text and symbols ≥ 3.0 (as AppLooks.check). A design that fails is fixed at the colour.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/contrast_designs_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	var ids: Array = []
	for b: Array in AppLooks.BUILTIN:
		var id := str(b[0])
		if not (load("res://ui/app_looks.gd") as GDScript).call("_builtin", id).is_empty():
			ids.append(id)
	check(ids.size() == AppLooks.BUILTIN.size(), "all built-in designs are there (%d of %d)" % [ids.size(), AppLooks.BUILTIN.size()])
	for id: String in ids:
		AppLooks.apply(id)
		_design(id, AppTheme.build())
	AppLooks.apply("standard")


## The colour a text stands on: the stylebox over `under` (pictures sampled in the middle, see-through parts blended).
func _grounds(sb: StyleBox, under: Color) -> Array:
	if sb is StyleBoxFlat:
		var c := (sb as StyleBoxFlat).bg_color
		return [under.lerp(Color(c, 1.0), c.a)]
	if sb is StyleBoxTexture and (sb as StyleBoxTexture).texture != null:
		var img := (sb as StyleBoxTexture).texture.get_image()
		if img != null and not img.is_empty():
			if img.is_compressed():
				img.decompress()
			var out: Array = []
			for y: float in [0.3, 0.5, 0.7]:
				var p := img.get_pixel(img.get_width() / 2, int(img.get_height() * y))
				out.append(under.lerp(Color(p, 1.0), p.a))
			return out
	return [under]


func _reads(text: Color, sb: StyleBox, under: Color) -> float:
	var k := 100.0
	for g: Color in _grounds(sb, under):
		k = minf(k, AppLooks.contrast(text, g))
	return k


func _design(id: String, t: Theme) -> void:
	var page := AppTheme.BG
	var panel := AppTheme.SURFACE
	# ---- tabs (AppTabs: a TabBar in the app theme; the current one may carry the design's tab picture)
	for under: Color in [page, panel]:
		var k := _reads(t.get_color("font_selected_color", "TabBar"), t.get_stylebox("tab_selected", "TabBar"), under)
		check(k >= 4.5, "%s: current tab title %.2f ≥ 4.5" % [id, k])
		k = _reads(t.get_color("font_unselected_color", "TabBar"), t.get_stylebox("tab_unselected", "TabBar"), under)
		check(k >= 3.0, "%s: other tab titles %.2f ≥ 3.0" % [id, k])
		k = _reads(t.get_color("icon_unselected_color", "TabBar"), t.get_stylebox("tab_unselected", "TabBar"), under)
		check(k >= 3.0, "%s: other tab icons %.2f ≥ 3.0" % [id, k])
		# badges: the count is text on its own pill; check / warning / dot are symbols on the tab
		for kind: String in ["ok", "warn", "dot"]:
			var col: Color = AppTabs.badge_colors(kind)[0]
			for sb_name: String in ["tab_selected", "tab_unselected"]:
				k = _reads(col, t.get_stylebox(sb_name, "TabBar"), under)
				check(k >= 3.0, "%s: tab badge %s on %s %.2f ≥ 3.0" % [id, kind, sb_name, k])
	var cnt: Array = AppTabs.badge_colors("count")
	check(AppLooks.contrast(cnt[0], cnt[1]) >= 4.5, "%s: tab count badge %.2f ≥ 4.5" % [id, AppLooks.contrast(cnt[0], cnt[1])])
	# ---- chips
	for under: Color in [page, panel]:
		var k := _reads(t.get_color("font_color", "Chip"), t.get_stylebox("normal", "Chip"), under)
		check(k >= 4.5, "%s: chip text %.2f ≥ 4.5" % [id, k])
		k = _reads(t.get_color("font_pressed_color", "Chip"), t.get_stylebox("pressed", "Chip"), under)
		check(k >= 4.5, "%s: chosen chip text %.2f ≥ 4.5" % [id, k])
	# ---- number fields: the arrows on the input ground
	var k2 := _reads(t.get_color("up_icon_modulate", "SpinBox"), t.get_stylebox("normal", "LineEdit"), panel)
	check(k2 >= 3.0, "%s: number field arrows %.2f ≥ 3.0" % [id, k2])
	# ---- Play: the current initiative row, the TV initiative box, the hint line
	var row_bg := PlayInitiativePanel.current_row_bg()
	check(AppLooks.contrast(AppTheme.TEXT, row_bg) >= 4.5, "%s: current initiative row %.2f ≥ 4.5" % [id, AppLooks.contrast(AppTheme.TEXT, row_bg)])
	var pill_bg := PlayWindow.pill_bg()
	check(AppLooks.contrast(PlayWindow.pill_text(pill_bg), pill_bg) >= 4.5, "%s: TV initiative names %.2f ≥ 4.5" % [id, AppLooks.contrast(PlayWindow.pill_text(pill_bg), pill_bg)])
	var hc: Array = PlayView.hint_colors()
	var hint_ground: Color = panel.lerp(Color(hc[1], 1.0), (hc[1] as Color).a)
	check(AppLooks.contrast(hc[0], hint_ground) >= 4.5, "%s: Play hint line %.2f ≥ 4.5" % [id, AppLooks.contrast(hc[0], hint_ground)])
	# ---- hit points: text on the filled part and on the empty track (package 2, task 9)
	var pu := load("res://people/people_util.gd") as GDScript
	if pu.get_script_method_list().any(func(m: Dictionary) -> bool: return str(m["name"]) == "hp_text_colors"):
		var track: Color = pu.call("hp_track_color")
		for frac: float in [0.1, 0.55, 0.9]:
			var fill := PeopleUtil.hp_color(frac).darkened(0.15)
			var cols: Array = pu.call("hp_text_colors", track, fill)
			for g: Color in [track, fill]:
				var kk := maxf(AppLooks.contrast(cols[0], g), AppLooks.contrast(cols[1], g))
				check(kk >= 4.5, "%s: HP text at %.0f %% %.2f ≥ 4.5" % [id, frac * 100, kk])
