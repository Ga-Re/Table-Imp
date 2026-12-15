extends Node
## Colour schemes (marketplace rebuild: "App looks").   tools/godot.sh -s res://tools/test.gd -- res://tests/app_looks_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	for b: Array in AppLooks.BUILTIN:
		var colors: Dictionary = b[2] if b.size() > 2 else AppLooks._builtin_doc(b)["colors"]
		check(AppLooks.check(colors).is_empty(), "%s: readable (%s)" % [b[0], AppLooks.check(colors)])
		AppLooks.apply(b[0])
		check(AppLooks.current == b[0] and AppTheme.ACCENT == AppLooks._col(colors, "accent"), "%s: applied" % b[0])
		check(AppTheme.build() is Theme, "%s: theme" % b[0])
		_design(b[0])
		check(AppLooks.contrast(AppLooks.tv_color("ink"), AppLooks.tv_color("paper")) > 6.0, "%s: handouts are readable" % b[0])
	check(AppLooks.contrast(Color.BLACK, Color.WHITE) > 20.9, "contrast: black on white")
	var tmp := App.cache_dir("looks_test")
	for bad: Array in [["a", "{"], ["b", "{\"colors\": {}}"], ["c", "{\"dmc_theme\": 1, \"colors\": {\"text\": \"#222222\"}}"], ["d", "{\"dmc_theme\": 1, \"colors\": {\"accent\": \"blue-ish\"}}"]]:
		Store.write_text(tmp.path_join(bad[0] + ".json"), bad[1])
		check(AppLooks.install(tmp.path_join(bad[0] + ".json")).has("error"), "refused: %s" % bad[1])
	Store.write_json(tmp.path_join("e.json"), {"dmc_theme": 1, "name": "Süße Rose", "colors": {"accent": "#ff88aa"}, "tv": {"paper": "#ffeeee", "ink": 5}})
	var r := AppLooks.install(tmp.path_join("e.json"))
	check(str(r.get("id", "")) == "file:suesse-rose", "installed (%s)" % str(r))
	AppLooks.apply(str(r["id"]))
	check(AppTheme.ACCENT == Color("#ff88aa") and AppTheme.BG == Color("#121317") and AppLooks.tv_color("paper") == Color("#ffeeee"), "file: colours, the rest stays standard")
	check(AppLooks.choices().any(func(c: Array) -> bool: return c[0] == "Süße Rose"), "file: can be chosen")
	AppLooks.apply("file:../../etc/passwd")
	check(AppLooks.current == "standard" and AppTheme.ACCENT == Color("#c6d3db") and not AppDesign.parts.is_empty(), "unknown look = standard")
	# a theme downloaded in the marketplace is installed, not kept as a file
	var pkg := MarketPkg.make("s", "t")
	pkg["content_types"] = ["theme"]
	DirAccess.remove_absolute(AppLooks.dir().path_join("suesse-rose.json"))
	var job: Dictionary = Downloads._normalize_job({"id": "t1", "url": "https://x.org/e.json", "filename": "e.json", "dest": tmp.path_join("e.json"), "state": "verifying", "title": "Rose", "package": pkg, "auto_import": true})
	Downloads._complete(job)
	check(FileAccess.file_exists(AppLooks.dir().path_join("suesse-rose.json")), "marketplace: installed")
	_levels()
	_foreign(tmp)
	_accents()
	_own_folder(tmp)
	print("app_looks_test: %d failure(s)" % failures)


## Every part of a design can be drawn, and the theme uses it.
func _design(id: String) -> void:
	check(not AppDesign.parts.is_empty(), "%s: drawn parts" % id)
	for p: String in AppDesign.parts:
		var states: Array = (AppDesign.parts[p].get("states", {}) as Dictionary).keys()
		for st: String in states + [""]:
			var t := AppDesign.tex(p, st)
			check(t != null and t.get_width() == maxi(1, UI.s(AppDesign.part_size(p).x)), "%s: %s %s can be drawn" % [id, p, st])
		check(str(AppDesign.parts[p].get("_svg", "")).contains("{") and not AppDesign.paint(str(AppDesign.parts[p]["_svg"]), {}).contains("{"), "%s: %s: drawn from its file, all colours known" % [id, p])
	check(AppTheme.build().get_stylebox("panel", "Card") is StyleBoxTexture, "%s: frames in the theme" % id)
	var t2 := AppTheme.build()
	if not id.is_empty():
		_stays_inside(id)
		var st: Dictionary = AppDesign.parts["primary"]["states"]["normal"]
		for k: String in ["fill", "fill_hi"]:
			check(AppLooks.contrast(t2.get_color("font_color", "Primary"), AppDesign.color(str(st[k]))) > 3.0, "%s: text on the main button is readable" % id)


## Nothing reaches over its control, and the window frame keeps to its margin (else scrolled content runs into it).
func _stays_inside(id: String) -> void:
	for p: String in AppDesign.parts:
		if p != "slider" and p != "slider_fill":         # the thin groove is drawn higher than its control, inside the row
			check((AppDesign.parts[p].get("out", [0]) as Array).max() <= 0, "%s: %s stays inside its control" % [id, p])
	if not AppDesign.has("window"):
		return                                           # a design without a window frame (Minimal)
	var img := AppDesign.tex("window").get_image()
	var g := AppDesign.gutter()
	check(g > 0 and img.get_region(Rect2i(g, g, img.get_width() - g * 2, img.get_height() - g * 2)).is_invisible(), "%s: the window frame leaves the view free" % id)
	check(AppDesign.part_size("window_mid").y <= AppDesign.edge_of_window(), "%s: the ornament in the middle too" % id)
	for corner: String in ["cell", "tile", "outline", "badge", "trail", "sep_gem", "plate", "card.light"]:
		check(AppDesign.has(corner), "%s: has %s" % [id, corner])
	var bar := AppTheme.bar(Color.RED)
	check(bar is StyleBoxTexture and (bar as StyleBoxTexture).get_expand_margin(SIDE_LEFT) < 0.0, "%s: a bar is filled inside its frame" % id)


func _levels() -> void:
	App.settings["ornament"] = "off"
	AppLooks.apply("dwarf")
	check(AppTheme.build().get_stylebox("panel", "Card") is StyleBoxFlat and not AppDesign.rich(), "ornament off: plain frames")
	check(not (CampaignUi.card("Title", Label.new()) is DesignCard), "ornament off: plain cards")
	App.settings["ornament"] = "light"
	AppLooks.apply("dwarf")
	check(AppTheme.build().get_stylebox("panel", "Card") is StyleBoxTexture and AppDesign.window_frame() == null and AppDesign.gutter() == 0, "ornament subtle: frames, no window frame")
	App.settings.erase("ornament")
	AppLooks.apply("dwarf")
	var card := CampaignUi.card("Zeit & Kalender", Label.new(), [Button.new()], "calendar")
	check(card is DesignCard and (card as DesignCard).title_label.text == "Zeit & Kalender" and (card as DesignCard).title_label.uppercase, "full: title on a plate, the text itself unchanged")
	card.size = Vector2(160, 120)
	add_child(card)
	check(AppDesign.calm_theme() != null, "map views get a quieter theme")
	card.queue_free()
	AppLooks.apply("standard")


func _foreign(tmp: String) -> void:
	var bad := {"dmc_theme": 1, "name": "Bad", "colors": {}, "parts": {"card": {"svg": "<image href=\"file:///etc/passwd\"/>", "size": [10, 10]}}}
	Store.write_json(tmp.path_join("bad.json"), bad)
	check(AppLooks.read(tmp.path_join("bad.json")).has("error"), "a design with foreign links is refused")
	# a folder with a picture as frame
	var img := Image.create(60, 60, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)
	var d := AppLooks.dir().path_join("mine")
	Store.write_bytes(d.path_join("frame.png"), img.save_png_to_buffer())
	Store.write_json(d.path_join("design.json"), {"dmc_theme": 1, "name": "Mine", "colors": {"accent": "#88ccff"}, "parts": {"card": {"image": "frame.png", "size": [30, 30], "slice": [8, 8, 8, 8]}, "inset": {"image": "../mine/frame.png", "size": [30, 30]}}})
	check(AppLooks.choices().any(func(c: Array) -> bool: return c[1] == "folder:mine"), "a design folder can be chosen")
	AppLooks.apply("folder:mine")
	check(AppDesign.tex("card") != null and AppDesign.tex("inset") == null, "pictures come from the design's own folder only")
	check(AppTheme.build().get_stylebox("panel", "Inset") is StyleBoxFlat, "a missing part keeps the plain style")
	AppLooks.apply("standard")


## Every offered accent keeps the standard design readable; the former colour schemes are accents now.
func _accents() -> void:
	for a: Array in AppLooks.ACCENTS + [["white", "#ffffff"], ["black", "#000000"], ["dark blue", "#101060"], ["yellow", "#ffff00"]]:
		AppLooks.set_accent("standard", str(a[1]))
		AppLooks.apply("standard")
		var c := {}
		for k: String in AppLooks.KEYS:
			c[k] = "#" + AppDesign.color(k).to_html(false)
		check(AppLooks.check(c).is_empty(), "accent %s: %s" % [a[0], AppLooks.check(c)])
		if str(a[0]) == "Gold":
			check(absf(AppTheme.ACCENT.ok_hsl_h - Color("#e0a84a").ok_hsl_h) < 0.02 and absf(AppDesign.color("line").ok_hsl_h - AppTheme.ACCENT.ok_hsl_h) < 0.03, "accent: lines follow")
	AppLooks.set_accent("standard", "")
	AppLooks.apply("standard")
	check(AppTheme.ACCENT == Color("#c6d3db"), "accent: back to the design's own")
	AppLooks.apply("frost")
	check(AppLooks.current == "standard" and AppLooks.accent_of("standard") == "#6cc3e6" and str(App.settings["look"]) == "standard", "a former colour scheme becomes an accent")
	AppLooks.set_accent("standard", "")
	AppLooks.set_accent("dwarf", "#6cc3e6")
	AppLooks.apply("dwarf")
	check(AppTheme.ACCENT == Color("#d9a052"), "the other designs keep their colours")


## Template: looks like its model, follows changes, PNG beats SVG, can be packed and added again.
func _own_folder(tmp: String) -> void:
	Store.remove_recursive(AppLooks.dir())
	AppLooks.set_accent("standard", "#e0a84a")
	AppLooks.apply("standard")
	var before := AppDesign.tex("card").get_image()
	var hover := AppDesign.tex("button", "hover").get_image()
	var line := AppDesign.color("line")
	var r := DesignFolder.create("Mein Gold")
	var id := str(r.get("id", ""))
	var dir := DesignFolder.path_of(id)
	check(id == "folder:mein-gold" and FileAccess.file_exists(dir.path_join("card.svg")) and FileAccess.file_exists(dir.path_join("Guide.txt" if I18n.language == "en" else "Anleitung.txt")), "template: folder with pictures and guide (%s)" % str(r))
	check(str(DesignFolder.create("Mein Gold").get("id", "")) == "folder:mein-gold-2", "template: a second one gets its own folder")
	AppLooks.apply(id)
	check(AppLooks.current == id and AppLooks.troubles().is_empty(), "template: usable (%s)" % str(AppLooks.troubles()))
	check(AppDesign.color("line").is_equal_approx(line) and _same(before, AppDesign.tex("card").get_image()) and _same(hover, AppDesign.tex("button", "hover").get_image()), "template: looks like its model")
	# colours changed by hand
	var stamp := DesignFolder.stamp(id)
	var text := FileAccess.get_file_as_string(dir.path_join("design.json"))
	var doc: Dictionary = JSON.parse_string(text)
	doc["inks"]["line"] = "#ff0000"
	Store.write_text(dir.path_join("design.json"), JSON.stringify(doc))
	AppLooks.apply(id)
	check(AppDesign.color("line") == Color.RED and not _same(before, AppDesign.tex("card").get_image()), "template: changed colours show in the pictures")
	# pixel pictures
	var img := Image.create(80, 60, false, Image.FORMAT_RGBA8)
	img.fill(Color.BLUE)
	Store.write_bytes(dir.path_join("button.png"), img.save_png_to_buffer())
	img.fill(Color.GREEN)
	Store.write_bytes(dir.path_join("button.hover.png"), img.save_png_to_buffer())
	check(DesignFolder.stamp(id) != stamp, "template: changes are noticed")
	AppLooks.apply(id)
	check(AppDesign.tex("button", "normal").get_image().get_pixel(5, 5).b > 0.9 and AppDesign.tex("button", "hover").get_image().get_pixel(5, 5).g > 0.9, "template: PNG wins, also per state")
	check(AppDesign.tex("button", "disabled").get_image().get_pixel(5, 5) != Color.BLUE, "template: a missing state is made from the picture")
	# something is wrong with it
	Store.write_text(dir.path_join("plate.svg"), "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\"><image href=\"file:///etc/passwd\"/></svg>")
	DirAccess.remove_absolute(dir.path_join("tile.svg"))
	AppLooks.apply(id)
	check(AppLooks.current == id and AppLooks.troubles().size() == 2 and AppDesign.tex("plate") == null, "template: what is wrong is named, the rest works (%s)" % str(AppLooks.troubles()))
	Store.write_text(dir.path_join("plate.svg"), "<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" width=\"40mm\" height=\"8mm\" viewBox=\"0 0 140 30\"><!-- from a drawing program --><defs><linearGradient id=\"a\"><stop offset=\"0\" stop-color=\"#ffffff\"/></linearGradient><linearGradient id=\"b\" xlink:href=\"#a\"/></defs><rect width=\"140\" height=\"30\" fill=\"url(#b)\"/></svg>")
	AppLooks.apply(id)
	check(AppDesign.tex("plate") != null and AppDesign.tex("plate").get_width() == UI.s(140), "template: a file from a drawing program (mm, own links) works")
	var zip := tmp.path_join("gold.zip")
	check(DesignFolder.pack(id, zip).is_empty(), "packed")
	var r2 := AppLooks.install(zip)
	check(str(r2.get("id", "")) == "folder:mein-gold-3", "packed design added (%s)" % str(r2))
	AppLooks.apply(str(r2["id"]))
	check(AppDesign.tex("button", "hover").get_image().get_pixel(5, 5).g > 0.9, "packed design: pictures included")
	Store.write_text(dir.path_join("design.json"), "{ \"dmc_theme\": 1,\n \"colors\": {\n broken")
	check(str(AppLooks.read(dir.path_join("design.json")).get("error", "")).contains("3"), "a typing mistake is named with its line")
	AppLooks.set_accent("standard", "")
	AppLooks.apply("standard")


func _same(a: Image, b: Image) -> bool:
	if a.get_size() != b.get_size():
		return false
	var off := 0.0
	for i in 200:
		var p := Vector2i(i * 37 % a.get_width(), i * 53 % a.get_height())
		var x := a.get_pixelv(p)
		var y := b.get_pixelv(p)
		off = maxf(off, absf(x.r * x.a - y.r * y.a) + absf(x.g * x.a - y.g * y.a) + absf(x.b * x.a - y.b * y.a) + absf(x.a - y.a))
	return off < 0.05
