extends Node
## Package 1, task 1: readable colours in every design (current-turn row, TV initiative, badges, number cells,
## number field arrows).   tools/godot.sh -s res://tools/test.gd -- res://tests/readability_test.gd

var failures := 0
const DESIGNS := ["standard", "parchment", "dwarf", "contrast", "scifi", "cyberpunk"]


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	for id: String in DESIGNS:
		AppLooks.apply(id)
		_colours(id)
	# Review focus 1: the user's own accent colours (very light, very dark, pink) on the standard design
	for acc: String in ["#ffcf40", "#1c1407", "#e58fb0"]:
		AppLooks.set_accent("standard", acc)
		AppLooks.apply("standard")
		_colours("standard+" + acc)
	AppLooks.set_accent("standard", "")
	AppLooks.apply("standard")
	_tv_width()
	_list_icons()
	await _editor_tabs()


func _colours(id: String) -> void:
	for c: Color in [AppTheme.ACCENT, AppTheme.ACCENT.darkened(0.72), AppTheme.SURFACE2, AppTheme.BG, Color(0.04, 0.045, 0.06), AppTheme.SUCCESS.darkened(0.35), AppTheme.INFO.darkened(0.45)]:
		check(AppLooks.contrast(AppTheme.readable_on(c), c) >= 4.5, "%s: readable_on(%s) reads %.1f" % [id, c.to_html(false), AppLooks.contrast(AppTheme.readable_on(c), c)])
	# the current-turn row in Play: the row's text (TEXT) on its background
	var row_bg := PlayInitiativePanel.current_row_bg()
	check(AppLooks.contrast(AppTheme.TEXT, row_bg) >= 4.5, "%s: current-turn row text reads %.1f" % [id, AppLooks.contrast(AppTheme.TEXT, row_bg)])
	# names on the TV initiative box (drawn on the design's popup box when it has one)
	var pill_bg := PlayWindow.pill_bg()
	check(AppLooks.contrast(PlayWindow.pill_text(pill_bg), pill_bg) >= 4.5, "%s: TV initiative names read %.1f" % [id, AppLooks.contrast(PlayWindow.pill_text(pill_bg), pill_bg)])
	# the "INITIATIVE" / "ROUND n" title is drawn in the accent: own accents are adjusted by AppLooks, so it reads
	check(AppLooks.contrast(AppTheme.ACCENT, pill_bg) >= 3.0, "%s: TV initiative title reads %.1f" % [id, AppLooks.contrast(AppTheme.ACCENT, pill_bg)])
	# a marketplace badge picks a readable text colour by itself
	var b := MarketCard.badge("CC BY", MarketCard.license_color({"license": {"spdx": "CC-BY-4.0"}}))
	var l: Label = b.find_children("*", "Label", true, false)[0]
	check(AppLooks.contrast(l.get_theme_color("font_color"), MarketCard.license_color({"license": {"spdx": "CC-BY-4.0"}})) >= 4.5, "%s: licence badge readable" % id)
	b.free()
	# numbers in tables use the body's bold face (lining figures), not the design's heading face
	var t := AppTheme.build()
	check(t.is_type_variation("Number", "Label") and t.get_font("font", "Number") == t.get_font("bold_font", "RichTextLabel"), "%s: number cells use the bold body face" % id)
	# a light design: raised surfaces (tiles, buttons) are not darker than the surface – a grey-brown tile reads as disabled
	if AppTheme.BG.get_luminance() > 0.5:
		check(AppTheme.SURFACE3.get_luminance() >= AppTheme.SURFACE.get_luminance(), "%s: raised surfaces are not darker than the surface" % id)
	# hit point bars: the text on a mostly full bar reads on the bar's colour
	for frac: float in [1.0, 0.6]:
		var fill := PeopleUtil.hp_color(frac).darkened(0.15)
		check(AppLooks.contrast(PeopleUtil.hp_text_color(frac), fill) >= 4.5, "%s: HP text on a %.0f %% bar reads %.1f" % [id, frac * 100, AppLooks.contrast(PeopleUtil.hp_text_color(frac), fill)])
	# arrows of number fields are tinted like text, not white
	check(AppLooks.contrast(t.get_color("up_icon_modulate", "SpinBox"), AppTheme.SURFACE) >= 3.0, "%s: number field arrows visible" % id)


func _tv_width() -> void:
	var f := ThemeDB.fallback_font
	var short := PlayWindow.init_box_width(PackedStringArray(["Thalia Sturmkind"]), f, 22, 1920.0)
	check(short >= f.get_string_size("Thalia Sturmkind", HORIZONTAL_ALIGNMENT_LEFT, -1, 22).x + 80.0, "TV box fits a normal name (%.0f)" % short)
	var long := PlayWindow.init_box_width(PackedStringArray(["Ein ausgesprochen langer Name eines NSC der Gruppe"]), f, 22, 1920.0)
	check(long <= 0.4 * 1920.0 + 0.5, "TV box at most 40 %% of the TV (%.0f)" % long)
	# at real TV size (1920 × 1080: the name font is 30 px there) an over-long name is cut with "…" and fits its row
	var nm := "Ein ausgesprochen langer Name eines NSC der Gruppe aus dem Norden"
	var w := PlayWindow.init_box_width(PackedStringArray([nm]), f, 30, 1920.0)
	check(is_equal_approx(w, 0.4 * 1920.0), "real TV size: the box stops at 40 %% (%.0f)" % w)
	var room := w - 16.0 - 48.0
	var shown := PlayWindow.fit_name(nm, f, 30, room)
	check(shown.ends_with("…") and f.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, 30).x <= room, "real TV size: the name ends in “…” and fits (%s)" % shown)
	check(PlayWindow.fit_name("Mira", f, 30, room) == "Mira", "a short name stays as it is")


## Icons in ItemLists are drawn as they are: a white icon vanishes on a light design. Every list icon gets a colour.
func _list_icons() -> void:
	var rx := RegEx.create_from_string("add_item\\([^\\n]*UI\\.icon\\([^()\\n]*?,\\s*[0-9.]+\\)\\)")
	var bad := PackedStringArray()
	for dir: String in ["app", "library", "wiki", "gen", "notes", "campaign", "people", "market", "play", "editor", "atlas", "compendium", "packages", "sync"]:
		for f in DirAccess.get_files_at("res://" + dir):
			if f.ends_with(".gd") and not f.begins_with("i18n_"):
				var text := FileAccess.get_file_as_string("res://%s/%s" % [dir, f])
				for m in rx.search_all(text):
					bad.append("%s/%s: %s" % [dir, f, m.get_string().left(70)])
	check(bad.is_empty(), "list icons without a colour (white on light designs): %s" % "; ".join(bad))


## The dock tabs of the map editor (also the scene editor) use the app's tab style, not Godot's dark default.
func _editor_tabs() -> void:
	AppLooks.apply("parchment")
	var host := Control.new()
	host.theme = AppTheme.build()
	host.size = Vector2(1400, 900)
	add_child(host)
	var v: Control = (load("res://editor/map_editor_view.gd") as GDScript).new()
	host.add_child(v)
	await get_tree().process_frame
	var app_tab: StyleBox = host.theme.get_stylebox("tab_unselected", "TabBar")
	var found := 0
	for tc: Node in v.find_children("*", "AppTabs", true, false):
		var sb := (tc as AppTabs).bar.get_theme_stylebox("tab_unselected")
		found += 1
		check(sb is StyleBoxFlat and app_tab is StyleBoxFlat and (sb as StyleBoxFlat).bg_color == (app_tab as StyleBoxFlat).bg_color,
			"map editor tabs use the app's tab style (%s vs %s)" % [str((sb as StyleBoxFlat).bg_color) if sb is StyleBoxFlat else str(sb), str((app_tab as StyleBoxFlat).bg_color)])
	check(found > 0, "map editor has dock tabs")
	host.queue_free()
	AppLooks.apply("standard")
