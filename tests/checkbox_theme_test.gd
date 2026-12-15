extends Node
## checkbox (wave 12, N9): the app's own check marks everywhere.
##   A  theme icon keys for CheckBox, CheckButton (incl. mirrored), PopupMenu, Tree — at several UI scales
##   B  sizes = UI.s(…) (crisp: rasterised at the scale, never stretched)
##   C  unchecked rim contrast ≥ 3:1 on every panel background (pixel read), checked fill too
##   D  disabled = the same mark at CHECK_DISABLED_ALPHA
##   E  radio ≠ box, checked ≠ unchecked ≠ indeterminate, switch knob sides (mirrored)
##   F  live controls use the theme (no per-control overrides in UI.check / UI.toggle / MarketUi /
##      SyncPanel / MapFitBar); the deliberate checklist circles keep theirs; PopupMenu + OptionButton
##      lists + Tree check cells resolve the theme icons
##   G  review fixes (checkbox-fix): UI.context_menu toggle rows are real check / radio items (full theme
##      box, no faked "check" / "square" icons — outliner constraint rows in editor + Play); the green
##      circles only on the session checklist (scene-audio layer on/off and handout "Shown" use the box)

var failures := 0
var checks := 0

const BOX_KEYS := ["checked", "checked_disabled", "unchecked", "unchecked_disabled",
	"radio_checked", "radio_checked_disabled", "radio_unchecked", "radio_unchecked_disabled"]
const SWITCH_KEYS := ["checked", "checked_disabled", "unchecked", "unchecked_disabled",
	"checked_mirrored", "checked_disabled_mirrored", "unchecked_mirrored", "unchecked_disabled_mirrored"]
const TREE_KEYS := ["checked", "checked_disabled", "unchecked", "unchecked_disabled", "indeterminate", "indeterminate_disabled"]


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	var old_scale := UI.scale
	for k: float in [1.0, 1.5, 2.0]:
		UI.scale = k
		test_theme_keys(k)
		test_contrast(k)
		test_disabled(k)
		test_distinct(k)
	UI.scale = old_scale
	await test_controls()
	await test_review_fixes()
	print("checkbox_theme_test: %d checks, %d failures" % [checks, failures])


# ================================================================ A + B

func test_theme_keys(k: float) -> void:
	var t := AppTheme.build()
	for cls: String in ["CheckBox", "PopupMenu"]:
		var px := UI.s(AppTheme.CHECK_PX if cls == "CheckBox" else AppTheme.MENU_CHECK_PX)
		for key: String in BOX_KEYS:
			check(t.has_icon(key, cls), "A %s.%s set (scale %.1f)" % [cls, key, k])
			var tex := t.get_icon(key, cls)
			check(tex != null and tex.get_width() == px and tex.get_height() == px,
				"B %s.%s is %d px (scale %.1f, got %s)" % [cls, key, px, k, str(tex.get_size()) if tex else "null"])
	for key: String in SWITCH_KEYS:
		check(t.has_icon(key, "CheckButton"), "A CheckButton.%s set (scale %.1f)" % [key, k])
		var tex := t.get_icon(key, "CheckButton")
		check(tex != null and tex.get_height() == UI.s(AppTheme.SWITCH_H) and tex.get_width() == UI.s(AppTheme.SWITCH_H * 1.7),
			"B CheckButton.%s is %dx%d (scale %.1f)" % [key, UI.s(AppTheme.SWITCH_H * 1.7), UI.s(AppTheme.SWITCH_H), k])
	for key: String in TREE_KEYS:
		check(t.has_icon(key, "Tree"), "A Tree.%s set (scale %.1f)" % [key, k])
		var tex := t.get_icon(key, "Tree")
		check(tex != null and tex.get_width() == UI.s(AppTheme.TREE_CHECK_PX), "B Tree.%s is %d px (scale %.1f)" % [key, UI.s(AppTheme.TREE_CHECK_PX), k])
	var arrow := UI.s(AppDesign.part_size("arrow").x if AppDesign.has("arrow") else 14.0)      # the design may draw its own
	check(t.get_icon("arrow", "OptionButton").get_width() == arrow and t.get_icon("select_arrow", "Tree").get_width() == UI.s(14), "B drop-down arrows scaled (%d px)" % UI.s(14))
	check(t.get_color("font_disabled_color", "CheckBox") == AppTheme.FAINT, "A CheckBox disabled text = FAINT")
	check(t.get_color("font_disabled_color", "CheckButton") == AppTheme.FAINT, "A CheckButton disabled text = FAINT")
	# cached: the theme holds the UI kit's textures, a second build reuses them
	check(t.get_icon("unchecked", "CheckBox") == UI.check_icon("off", false, AppTheme.CHECK_PX), "B theme icon = cached UI.check_icon")
	# rendered at the scale (not a stretched 1× bitmap): the rim of the 2× image is ~2 px wide, of the 1× one ~1 px
	var img := box("off", false)
	var rim := 0
	for x in img.get_width() / 2:
		if img.get_pixel(x, img.get_height() / 2).a > 0.5 and _lum(img.get_pixel(x, img.get_height() / 2)) > 0.2:
			rim += 1
	check(rim >= int(k) and rim <= int(ceil(k * 1.5)) + 1, "B rim %d px wide at scale %.1f (crisp)" % [rim, k])


# ================================================================ C

func box(state: String, disabled: bool, size: float = AppTheme.CHECK_PX) -> Image:
	return UI.svg_image(UI.check_svg(state, disabled), size, size, 18, 18)


func radio(on: bool, disabled: bool) -> Image:
	return UI.svg_image(UI.radio_svg(on, disabled), AppTheme.CHECK_PX, AppTheme.CHECK_PX, 18, 18)


func switch(on: bool, disabled: bool, mirrored: bool = false) -> Image:
	return UI.svg_image(UI.switch_svg(on, disabled, mirrored), AppTheme.SWITCH_H * 1.7, AppTheme.SWITCH_H, 34, 20)


## The most opaque pixel of the left edge on the middle row (the rim).
func rim_pixel(img: Image) -> Color:
	var best := Color(0, 0, 0, 0)
	var y := img.get_height() / 2
	for x in mini(img.get_width(), UI.s(4)):
		var c := img.get_pixel(x, y)
		if c.a > best.a:
			best = c
	return best


func over(bg: Color, c: Color) -> Color:
	return Color(bg.lerp(Color(c, 1.0), c.a), 1.0)


static func _lin(v: float) -> float:
	return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)


static func _lum(c: Color) -> float:
	return 0.2126 * _lin(c.r) + 0.7152 * _lin(c.g) + 0.0722 * _lin(c.b)


static func contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


func test_contrast(k: float) -> void:
	var bgs := {
		"BG / Inset": AppTheme.BG, "SURFACE": AppTheme.SURFACE, "SURFACE2 / Card / PopupMenu": AppTheme.SURFACE2,
		"SURFACE3": AppTheme.SURFACE3, "PopupMenu hover": over(AppTheme.SURFACE2, Color(AppTheme.ACCENT, 0.2)),
		"Tree selected": over(AppTheme.SURFACE, Color(AppTheme.ACCENT, 0.24)),
	}
	var marks := {"box": box("off", false), "radio": radio(false, false), "switch": switch(false, false),
		"menu box": box("off", false, AppTheme.MENU_CHECK_PX)}
	for name: String in bgs:
		var bg: Color = bgs[name]
		for m: String in marks:
			var rim := over(bg, rim_pixel(marks[m]))
			var cr := contrast(rim, bg)
			check(cr >= 3.0, "C unchecked %s rim on %s: contrast %.2f ≥ 3 (scale %.1f)" % [m, name, cr, k])
		var on := box("on", false)
		var fill := over(bg, on.get_pixel(int(2.5 * k), int(4.5 * k)))   # the accent fill left of the tick
		check(contrast(fill, bg) >= 3.0, "C checked box on %s: contrast %.2f ≥ 3" % [name, contrast(fill, bg)])
	# the inside of an unchecked box stays dark (no bright blob), darker than the panel behind it
	var off := box("off", false)
	var mid := over(AppTheme.SURFACE2, off.get_pixel(off.get_width() / 2, off.get_height() / 2))
	check(_lum(mid) <= _lum(AppTheme.SURFACE2), "C unchecked inside darkens the panel")
	# the tick is readable on the accent fill
	var on2 := box("on", false)
	var tick_found := false
	for y in on2.get_height():
		for x in on2.get_width():
			var c := on2.get_pixel(x, y)
			if c.a > 0.9 and contrast(Color(c, 1.0), AppTheme.ACCENT) >= 4.5:
				tick_found = true
	check(tick_found, "C tick contrasts with the accent fill")


# ================================================================ D

func test_disabled(k: float) -> void:
	var pairs := {
		"box on": [box("on", false), box("on", true)], "box off": [box("off", false), box("off", true)],
		"radio on": [radio(true, false), radio(true, true)], "switch on": [switch(true, false), switch(true, true)],
		"switch off": [switch(false, false), switch(false, true)],
	}
	for name: String in pairs:
		var n: Image = pairs[name][0]
		var d: Image = pairs[name][1]
		# the most opaque pixel of each
		var an := 0.0
		var ad := 0.0
		for y in n.get_height():
			for x in n.get_width():
				an = maxf(an, n.get_pixel(x, y).a)
				ad = maxf(ad, d.get_pixel(x, y).a)
		check(absf(ad - an * UI.CHECK_DISABLED_ALPHA) < 0.06, "D %s disabled alpha %.2f ≈ %.2f × %.2f (scale %.1f)" % [name, ad, UI.CHECK_DISABLED_ALPHA, an, k])


# ================================================================ E

func diff_count(a: Image, b: Image) -> int:
	var n := 0
	for y in a.get_height():
		for x in a.get_width():
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			if absf(p.a - q.a) > 0.25 or absf(p.r - q.r) > 0.25:
				n += 1
	return n


func test_distinct(k: float) -> void:
	var area := UI.s(18) * UI.s(18)
	check(diff_count(box("on", false), box("off", false)) > area / 4, "E checked ≠ unchecked")
	check(diff_count(box("on", false), box("mixed", false)) > 0, "E checked ≠ indeterminate")
	check(diff_count(box("off", false), radio(false, false)) > area / 40, "E unchecked radio ≠ unchecked box")
	check(diff_count(box("on", false), radio(true, false)) > area / 20, "E checked radio ≠ checked box")
	# a box's corner is drawn, a radio's corner is empty
	var ab := 0.0
	var ar := 0.0
	var bimg := box("off", false)
	var rimg := radio(false, false)
	for y in UI.s(3):
		for x in UI.s(3):
			ab = maxf(ab, bimg.get_pixel(x, y).a)
			ar = maxf(ar, rimg.get_pixel(x, y).a)
	check(ab > 0.5 and ar < 0.05, "E box has corners (%.2f), radio is round (%.2f)" % [ab, ar])
	# switch knob: on → right, off → left, mirrored swaps
	var kr := Vector2i(UI.s(24 * AppTheme.SWITCH_H / 20.0), UI.s(AppTheme.SWITCH_H / 2.0))
	var kl := Vector2i(UI.s(10 * AppTheme.SWITCH_H / 20.0), kr.y)
	var on := switch(true, false)
	var on_m := switch(true, false, true)
	check(on.get_pixelv(kr).is_equal_approx(Color(AppTheme.ON_ACCENT, 1.0)) or contrast(on.get_pixelv(kr), AppTheme.ON_ACCENT) < 1.2, "E switch on: knob on the right")
	check(contrast(on.get_pixelv(kl), AppTheme.ACCENT) < 1.2, "E switch on: track left of the knob")
	check(contrast(on_m.get_pixelv(kl), AppTheme.ON_ACCENT) < 1.2 and contrast(on_m.get_pixelv(kr), AppTheme.ACCENT) < 1.2, "E mirrored switch on: knob on the left")
	var off := switch(false, false)
	var off_m := switch(false, false, true)
	check(contrast(Color(off.get_pixelv(kl), 1.0), AppTheme.MUTED) < 1.2 and off.get_pixelv(kr).a < 0.5, "E switch off: knob on the left")
	check(contrast(Color(off_m.get_pixelv(kr), 1.0), AppTheme.MUTED) < 1.2 and off_m.get_pixelv(kl).a < 0.5, "E mirrored switch off: knob on the right")


# ================================================================ F

func test_controls() -> void:
	var host := VBoxContainer.new()
	host.theme = AppTheme.build()   # this test node is a plain Node: it breaks inheritance from the root window
	add_child(host)
	var plain := UI.check("Plain", false)
	var sw := UI.toggle("Switch", true)
	var mk := MarketUi.check("Market", false)
	var mt := MarketUi.toggle("Market switch", false)
	var sync_sw := UI.toggle("Sync", false)
	SyncPanel.style_switch(sync_sw)
	var group := ButtonGroup.new()
	var r1 := CheckBox.new()
	r1.button_group = group
	var dis := UI.check("Disabled", false)
	dis.disabled = true
	for c: Control in [plain, sw, mk, mt, sync_sw, r1, dis]:
		host.add_child(c)
	await frames(1)
	for b: Button in [plain, sw, mk, mt, sync_sw, r1, dis]:
		for key: String in ["checked", "unchecked", "checked_disabled", "unchecked_disabled", "radio_checked", "radio_unchecked"]:
			check(not b.has_theme_icon_override(key), "F %s has no '%s' override" % [b.text, key])
	check(plain.get_theme_icon("unchecked", "CheckBox").get_width() == UI.s(AppTheme.CHECK_PX), "F CheckBox resolves the theme box")
	check(sw.get_theme_icon("checked", "CheckButton").get_height() == UI.s(AppTheme.SWITCH_H), "F CheckButton resolves the theme switch")
	check(r1.get_theme_icon("radio_unchecked", "CheckBox") == UI.radio_icon(false, false, AppTheme.CHECK_PX), "F radio CheckBox resolves the theme radio")
	check(plain.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND and sw.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND, "F pointer cursor on UI.check / UI.toggle")
	# map fit bar: no per-control box any more
	var bar := MapFitBar.new()
	host.add_child(bar)
	bar.set_options([{"id": "save", "label": "Also save on the picture", "value": false}])
	await frames(1)
	for cb: CheckBox in [bar.option_box("save"), bar.check_box("grid"), bar.check_box("lock"), bar.check_box("free")]:
		check(cb != null and not cb.has_theme_icon_override("unchecked"), "F fit bar box uses the theme")
	# deliberate "done" circles stay (N9)
	var circle := CampaignUi.check("Done", false, Callable())
	host.add_child(circle)
	check(circle.has_theme_icon_override("checked") and circle.has_theme_icon_override("unchecked"), "F campaign checklist keeps its circles")
	var pb := UI.check("Active", true)
	PeopleUtil.style_check(pb)
	host.add_child(pb)
	check(pb.has_theme_icon_override("checked"), "F player panel keeps its circle")
	# PopupMenu: check + radio items get the FULL box / radio circle of the theme
	var pm := PopupMenu.new()
	pm.add_check_item("Check")
	pm.add_radio_check_item("Radio")
	host.add_child(pm)
	await frames(1)
	var unchecked := pm.get_theme_icon("unchecked", "PopupMenu")
	check(unchecked != null and unchecked.get_width() == UI.s(AppTheme.MENU_CHECK_PX) and unchecked == UI.check_icon("off", false, AppTheme.MENU_CHECK_PX), "F PopupMenu unchecked = full box")
	check(pm.get_theme_icon("radio_unchecked", "PopupMenu") == UI.radio_icon(false, false, AppTheme.MENU_CHECK_PX), "F PopupMenu radio_unchecked = ring")
	check(pm.get_theme_icon("radio_checked", "PopupMenu") == UI.radio_icon(true, false, AppTheme.MENU_CHECK_PX), "F PopupMenu radio_checked = disc")
	# OptionButton lists are PopupMenus with radio items
	var ob := UI.option(["A", "B"], "A")
	host.add_child(ob)
	await frames(1)
	var pop := ob.get_popup()
	check(pop.is_item_radio_checkable(0), "F OptionButton list items are radio items")
	check(pop.get_theme_icon("radio_checked", "PopupMenu") == UI.radio_icon(true, false, AppTheme.MENU_CHECK_PX), "F OptionButton list uses the theme radio")
	# Tree check cells
	var tree := Tree.new()
	host.add_child(tree)
	var root := tree.create_item()
	var it := tree.create_item(root)
	it.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
	it.set_indeterminate(0, true)
	await frames(1)
	check(tree.get_theme_icon("indeterminate", "Tree") == UI.check_icon("mixed", false, AppTheme.TREE_CHECK_PX), "F Tree indeterminate = theme mark")
	check(tree.get_theme_icon("unchecked", "Tree").get_width() == UI.s(AppTheme.TREE_CHECK_PX), "F Tree unchecked = theme box")
	host.queue_free()
	await frames(1)


# ================================================================ G (checkbox-fix)

func _find_checks(n: Node, out: Array) -> void:
	if n is CheckBox:
		out.append(n)
	for c in n.get_children():
		_find_checks(c, out)


func _gd_files(dir: String, out: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_gd_files(dir.path_join(d), out)


func test_review_fixes() -> void:
	var host := VBoxContainer.new()
	host.theme = AppTheme.build()
	add_child(host)
	# G1 UI.context_menu: a 4th element makes a check / radio row (the theme's FULL box), callbacks unchanged
	var hits := {"n": 0}
	var m := UI.context_menu_build([
		["Plain", "pencil", func() -> void: hits["n"] += 1],
		null,
		["On", "link", func() -> void: hits["n"] += 10, true],
		["Off", "", Callable(), false],
		["Radio", "", Callable(), {"checked": true, "radio": true}],
		["Disabled", "", Callable(), {"checked": false, "disabled": true}],
		["Legacy", "flag", Callable()],
	])
	host.add_child(m)
	await frames(1)
	check(m.item_count == 7, "G1 seven rows (%d)" % m.item_count)
	check(not m.is_item_checkable(0) and not m.is_item_checkable(6), "G1 3-element rows stay plain items")
	check(m.is_item_checkable(2) and m.is_item_checked(2) and m.get_item_icon(2) != null, "G1 [.., true] = checked check row, icon kept")
	check(m.is_item_checkable(3) and not m.is_item_checked(3) and not m.is_item_radio_checkable(3), "G1 [.., false] = unchecked check row (full box)")
	check(m.is_item_radio_checkable(4) and m.is_item_checked(4), "G1 {radio} = radio row")
	check(m.is_item_checkable(5) and m.is_item_disabled(5), "G1 {disabled} = disabled check row")
	check(m.get_theme_icon("unchecked", "PopupMenu") == UI.check_icon("off", false, AppTheme.MENU_CHECK_PX), "G1 toggle rows resolve the theme box")
	m.index_pressed.emit(0)
	m.index_pressed.emit(2)
	check(int(hits["n"]) == 11, "G1 callbacks still fire (%d)" % int(hits["n"]))
	m.queue_free()
	# G2 no faked toggles left: no "check" / "square" icon chosen by a checked state anywhere in the app's menus
	var files: Array = []
	for d: String in ["res://editor", "res://play", "res://map", "res://campaign", "res://library", "res://people", "res://notes", "res://journal", "res://ui"]:
		_gd_files(d, files)
	var fakes: Array = []
	var circles: Array = []
	var re := RegEx.create_from_string("\"check\" if [^\\n]* else \"square\"")
	for p: String in files:
		var src := FileAccess.get_file_as_string(p)
		if re.search(src) != null:
			fakes.append(p)
		if src.contains("CampaignUi.check(") and not p.ends_with("campaign_ui.gd"):
			circles.append(p.get_file())
	check(fakes.is_empty(), "G2 no faked check rows (\"check\" if … else \"square\"): %s" % str(fakes))
	check(circles == ["session_detail.gd"], "G2 green circles only on the session checklist: %s" % str(circles))
	# G3 live: the scene-audio layer on/off and the handout "Shown" are the app's box (no circle overrides)
	var audio := SceneAudioEditor.new()
	host.add_child(audio)
	audio.setup({"playlist": [], "soundboard": [], "ambience": [{"asset_id": "missing-sound", "enabled": true, "volume": 0.5}]}, Callable())
	await frames(1)
	var boxes: Array = []
	_find_checks(audio, boxes)
	check(not boxes.is_empty(), "G3 the ambience layer row has its on/off box")
	for cb: CheckBox in boxes:
		check(not cb.has_theme_icon_override("checked") and not cb.has_theme_icon_override("unchecked"), "G3 layer on/off uses the theme box")
		check(not cb.tooltip_text.is_empty() and cb.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND, "G3 layer box keeps its tooltip + pointer")
	audio.stop_audio()
	var panel := SceneDetailPanel.new()
	var row: Control = panel.call("_handout_row", {"title": "Map", "asset_id": "", "shown": true}, 0, 1)
	host.add_child(row)
	await frames(1)
	var hb: Array = []
	_find_checks(row, hb)
	check(hb.size() == 1 and (hb[0] as CheckBox).button_pressed, "G3 the handout row has its Shown box")
	for cb: CheckBox in hb:
		check(not cb.has_theme_icon_override("checked") and not cb.has_theme_icon_override("unchecked"), "G3 handout Shown uses the theme box")
	panel.free()
	host.queue_free()
	await frames(1)
