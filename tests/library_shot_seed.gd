extends Node
## Visual QA driver for the library view (tools/shot.sh … res://tests/library_shot_seed.gd).
## Seeds a realistic library (~150 items: map images, objects from a ZIP pack, tokens, textures,
## portraits, handouts, sounds, creatures, maps, lights, composites, a video) once per workspace and
## then brings the view into the state named by the env var LIB_SHOT:
##   empty | all | small | large | maps | detail_<kind> | multi | tags | favs | search | video_play
##   picker | creature_editor | map_from_image | narrow | import_progress
## Reuse the seeded workspace between shots:  DMC_WORKSPACE=/tmp/dmc-ws-libshot tools/shot.sh …

const PLACES := ["Kerker von Grauenfels", "Taverne Zum Schiefen Krug", "Schmugglerhöhle", "Waldlichtung am Runenstein",
	"Krypta der Aschenkönigin", "Marktplatz von Tiefwasserfurt", "Zwergenschmiede Eisenbart", "Turmruine Rabenhorst",
	"Sumpfpfad bei Nebelmoor", "Hafenkai Salzwind", "Bergpass Donnerzahn", "Thronsaal der Dornenburg"]
const OBJECTS := {
	"Möbel/Tische": ["Eichentisch rund", "Schanktisch lang", "Werkbank", "Kartentisch", "Alchemietisch"],
	"Möbel/Sitzgelegenheiten": ["Hocker", "Sessel rot", "Thron", "Bank Holz", "Schemel"],
	"Möbel/Betten": ["Strohbett", "Himmelbett", "Feldbett", "Schlafrolle"],
	"Behälter": ["Schatztruhe", "Weinfass", "Vorratskiste", "Sack Mehl", "Urne", "Korb Äpfel"],
	"Natur/Bäume": ["Eiche alt", "Tanne", "Toter Baum", "Birke", "Busch dicht"],
	"Natur/Felsen": ["Findling", "Geröll", "Stalagmit", "Moosfels"],
	"Dungeon": ["Altar blutig", "Sarkophag", "Fallgitter", "Kohlebecken", "Knochenhaufen", "Statue Wächter"],
	"Licht": ["Kronleuchter", "Wandfackel alt", "Laterne Messing", "Kerzenständer", "Feuerschale"],
}
const TOKENS := ["Thalia Sturmklinge", "Borin Eisenbart", "Mirela Nachtwind", "Ser Aldric von Hohenfels", "Goblin Späher",
	"Goblin Schamane", "Ork Brecher", "Skelettkrieger", "Zombie", "Riesenspinne", "Wolf", "Banditin", "Kultist der Asche",
	"Dorfwache", "Händler Oswin", "Wirtin Hedda"]
const TEXTURES := ["Kopfsteinpflaster", "Dielenboden dunkel", "Waldboden", "Sand fein", "Wasser tief", "Lava", "Schnee",
	"Marmor weiß", "Erde feucht", "Gras kurz"]
const PORTRAITS := ["Thalia Porträt", "Borin Porträt", "Mirela Porträt", "Aldric Porträt", "Aschenkönigin Porträt", "Wirtin Hedda Porträt"]
const HANDOUTS := ["Handout Steckbrief Roter Rurik", "Handout Brief der Aschenkönigin", "Handout Schatzkarte", "Handout Runeninschrift", "Handout Tavernenrechnung"]
const SOUNDS := [["Tavernenlärm Loop", 22.0], ["Regen auf Dach Loop", 30.0], ["Höhlentropfen Atmo", 18.0], ["Waldnacht Atmo", 26.0],
	["Marktplatz Stimmen", 20.0], ["Kampfmusik Trommeln Theme", 34.0], ["Musik Lagerfeuer Laute", 28.0], ["Musik Düstere Krypta", 31.0],
	["Schwerthieb SFX", 0.6], ["Tür knarrt SFX", 1.4], ["Feuerball Spell", 1.8], ["Falle schnappt SFX", 0.5], ["Wolfsheulen", 3.5], ["Donner Storm", 6.0]]

var _view: Control
var _rng := RandomNumberGenerator.new()
var _tmp := ""


func run() -> void:
	var mode := OS.get_environment("LIB_SHOT")
	if mode.is_empty():
		mode = "all"
	_view = _find_view()
	await Library.wait_idle()
	if mode == "empty":
		Library.delete_collection("starter")
		await _frames(6)
		return
	if Library.item_count() < 100:
		await _seed()
	await _frames(4)
	var browser: AssetBrowser = _view.get("_browser") if _view != null else null
	if browser == null:
		print("SHOT DRIVER: library view not found")
		return
	browser.icon_size = 104.0
	match mode:
		"all":
			pass
		"small":
			browser.icon_size = 48.0
		"large":
			browser.icon_size = 256.0
		"maps":
			_view.call("open", {"kind": "map"})
		"tags":
			_view.set("_sel_tags", ["Möbel"])
			_view.call("_apply_filter")
			_view.call("_refresh_rail")
		"favs":
			browser.set_favorites_only(true)
		"search":
			browser.set_text(I18n.t("Torch"))
		"multi":
			_view.call("open", {"kind": "token"})
			await get_tree().create_timer(0.4).timeout
			for i in [0, 2, 3, 5, 6, 9]:
				if i < browser.list.item_count:
					browser.list.select(i, false)
			browser.list.multi_selected.emit(0, true)
		"minwin", "minwin_maps":
			# smallest supported window (app/main.gd MIN_W x MIN_H); the shell collapses the sidebar
			get_window().size = Vector2i(UI.s(1100), UI.s(680))
			var drawn := _drawn_map()
			await get_tree().create_timer(2.5).timeout          # debounced thumbnail render
			if mode == "minwin_maps":
				_view.call("open", {"kind": "map"})
			else:
				_view.set("_collection", "starter")
				_view.call("_apply_filter")
				_view.call("_refresh_rail")
			await _frames(6)
			if mode == "minwin_maps":
				_view.call("_show_item", drawn)
			else:
				_select_first({"collection": "starter", "kind": "composite"})
		"narrow":
			get_window().size = Vector2i(UI.s(1040), UI.s(680))
			await _frames(4)
			_select_first({"kind": "image", "category": "map_image"})
		"picker":
			await _embed_picker()
		"creature_editor", "map_from_image", "map_from_video", "viewer":
			await _embed_dialog(mode)
		"creature_editor_end":
			await _embed_dialog("creature_editor")
			await _frames(6)
			for sc in get_window().find_children("*", "ScrollContainer", true, false):
				if (sc as Control).custom_minimum_size == UI.sv(700, 560):
					(sc as ScrollContainer).scroll_vertical = 100000
		"starter":
			_view.set("_collection", "starter")
			_view.call("_apply_filter")
			_view.call("_refresh_rail")
			browser.icon_size = 128.0
		"flows":
			await _flows(browser)
		"import_progress":
			_view.call("_on_video_progress", "Lavahöhle animiert 32x18", 0.42)
		"video_play":
			_select_first({"kind": "video"})
			await _frames(20)
			(_view.get("_detail") as LibDetail).toggle_video()
			await _frames(20)
		_:
			if mode.begins_with("detail_"):
				_select_kind(mode.trim_prefix("detail_"))
	await _frames(30)
	_print_errors()
	# tools/shot.gd awaits RenderingServer.frame_post_draw: in low-processor mode (re-enabled by any
	# App.set_continuous(key, false)) a static view never draws again and the shot would stall.
	App.set_continuous("library_shot_driver", true)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _find_view() -> Control:
	return _find_script(get_tree().root, "res://library/library_view.gd") as Control


func _find_script(node: Node, path: String) -> Node:
	var s: Variant = node.get_script()
	if s is Script and (s as Script).resource_path == path:
		return node
	for c in node.get_children():
		var r := _find_script(c, path)
		if r != null:
			return r
	return null


func _print_errors() -> void:
	pass


## A map drawn from scratch (no background image): shapes, water, a road and walls (wave 5 thumbnail).
func _drawn_map() -> String:
	for id in Library.query_ids({"kind": "map", "text": "Burghof"}):
		return id
	var it := Library.create_item("map", "Burghof (gezeichnet)")
	var doc := Library.load_doc(str(it["id"]))
	doc["size"] = [3000, 2000]
	var floor_shape := Model.pattern_shape("", "rect")
	floor_shape["points"] = [[400, 300], [1600, 1300]]
	floor_shape["builtin"] = "planks"
	doc["shapes"].append(floor_shape)
	var yard := Model.pattern_shape("", "polygon")
	yard["points"] = [[1700, 300], [2700, 400], [2600, 1300], [1700, 1200]]
	yard["builtin"] = "stone_tiles"
	doc["shapes"].append(yard)
	var pond := Model.water_shape("ellipse")
	pond["points"] = [[1900, 1400], [2700, 1900]]
	doc["waters"].append(pond)
	var road := Model.path()
	road["points"] = [[0, 1650], [900, 1500], [1700, 1750], [3000, 1600]]
	doc["paths"].append(road)
	var wall := Model.wall()
	wall["points"] = [[400, 300], [1600, 300], [1600, 1300], [400, 1300]]
	wall["closed"] = true
	doc["walls"].append(wall)
	var door := Model.wall("door")
	door["points"] = [[900, 1300], [1100, 1300]]
	doc["walls"].append(door)
	Library.save_doc(str(it["id"]), doc)
	return str(it["id"])


func _select_first(filter: Dictionary) -> void:
	var ids := Library.query_ids(filter)
	if ids.is_empty():
		print("SHOT DRIVER: nothing matches ", filter)
		return
	_view.call("_show_item", ids[0])


func _select_kind(kind: String) -> void:
	match kind:
		"image": _select_first({"kind": "image", "category": "object", "text": "Schatztruhe"})
		"mapimage": _select_first({"kind": "image", "category": "map_image"})
		"token": _select_first({"kind": "image", "category": "token", "text": "Thalia"})
		"texture": _select_first({"kind": "image", "category": "texture"})
		"sound": _select_first({"kind": "sound", "text": "Tavernenlärm"})
		"light": _view.call("_show_item", "starter-light-fackel")        # starter items: by id, never by name
		"composite": _view.call("_show_item", "starter-asset-fackel")
		"creature": _select_first({"kind": "creature", "text": "Aschenkönigin"})
		"map": _select_first({"kind": "map", "text": "Kerker"})
		"handout": _select_first({"kind": "handout"})
		"video": _select_first({"kind": "video"})
		"starter": _view.call("_show_item", "starter-img-fass")
		_: _select_first({"kind": kind})

# ================================================================ dialogs shown inside the view

## Native dialogs are separate OS windows; to look at their content it is re-parented into an
## overlay panel on top of the view.
func _overlay(content: Control, title: String, size: Vector2) -> void:
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(dim)
	if content.get_parent() != null:
		content.get_parent().remove_child(content)
	var box := UI.vbox([UI.h3(title), content], 10)
	var panel := UI.panel(UI.margin(box, 14), "Card")
	panel.custom_minimum_size = size
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.add_child(panel)
	dim.add_child(center)


func _steal_dialog(title: String) -> bool:
	for c in get_window().get_children():
		if c is AcceptDialog and str((c as AcceptDialog).title) == title:
			var dlg := c as AcceptDialog
			var content: Control = null
			for ch in dlg.get_children():
				if ch is Control and not (ch is Label) and ch != dlg.get_ok_button().get_parent() and not (ch is LineEdit and ch == null):
					if (ch as Control).get_child_count() > 0 or ch is AssetBrowser:
						content = ch
			if content == null:
				return false
			var size := Vector2(dlg.min_size)
			dlg.hide()
			_overlay(content, title + "   [%s]  [%s]" % [dlg.get_ok_button().text, I18n.t("Cancel")], size)
			return true
	return false


func _embed_picker() -> void:
	AssetPicker.pick(_view, {"kind": ["image", "video"], "category": ["map_image", "map_video"]}, func(_it: Dictionary) -> void: pass, "Kartenhintergrund wählen")
	await _frames(6)
	if not _steal_dialog("Kartenhintergrund wählen"):
		print("SHOT DRIVER: picker dialog not found")
	await _frames(20)


func _embed_dialog(mode: String) -> void:
	match mode:
		"creature_editor":
			var ids := Library.query_ids({"kind": "creature", "text": "Aschenkönigin"})
			_view.call("_show_item", ids[0])
			await _frames(6)
			LibCreatureEditor.open(_view, ids[0])
			await _frames(4)
			_steal_dialog(I18n.t("Edit creature"))
		"map_from_image":
			var ids := Library.query_ids({"kind": "image", "category": "map_image"})
			_view.call("_show_item", ids[0])
			await _frames(6)
			_view.call("_map_from_image", ids[0])
			await _frames(4)
			_steal_dialog(I18n.t("New map from image"))
		"map_from_video":
			var ids := Library.query_ids({"kind": "video"})
			if ids.is_empty():
				return
			_view.call("_show_item", ids[0])
			await _frames(6)
			_view.call("_map_from_image", ids[0])
			await _frames(4)
			_steal_dialog(I18n.t("New map from video"))
		"viewer":
			var ids := Library.query_ids({"kind": "image", "category": "map_image"})
			_view.call("_show_item", ids[0])
			await _frames(6)
			(_view.get("_detail") as LibDetail).call("_open_viewer", ids[0])
			await _frames(30)
			_steal_dialog(str(Library.get_item(ids[0])["name"]))

# ================================================================ seeding

func _seed() -> void:
	_rng.seed = 20261207
	_tmp = App.cache_dir("shot_seed")
	var paths := PackedStringArray()
	# ---- battle map images
	var maps_dir := _tmp.path_join("Battlemaps")
	for i in PLACES.size():
		var cols := [30, 24, 40, 20][i % 4] as int
		var rows := [20, 18, 30, 20][i % 4] as int
		var p := maps_dir.path_join(["Dungeon", "Stadt", "Wildnis"][i % 3]).path_join("%s %dx%d.jpg" % [PLACES[i], cols, rows])
		_map_image(cols, rows, 50, i).save_jpg(_mk(p), 0.86)
	paths.append(maps_dir)
	# ---- tokens / textures / portraits / handouts
	for i in TOKENS.size():
		var p := _tmp.path_join("Tokens").path_join(["Helden", "Monster", "NSC"][clampi(i / 5, 0, 2)]).path_join(TOKENS[i] + " Token.png")
		_token(256, i).save_png(_mk(p))
	paths.append(_tmp.path_join("Tokens"))
	for i in TEXTURES.size():
		_texture(256, i).save_png(_mk(_tmp.path_join("Texturen").path_join(TEXTURES[i] + " seamless texture.png")))
	paths.append(_tmp.path_join("Texturen"))
	for i in PORTRAITS.size():
		_portrait(300, 400, i).save_png(_mk(_tmp.path_join("Portraits").path_join(PORTRAITS[i].replace("Porträt", "portrait") + ".png")))
	paths.append(_tmp.path_join("Portraits"))
	for i in HANDOUTS.size():
		_handout(600, 800, i).save_jpg(_mk(_tmp.path_join("Handouts").path_join(HANDOUTS[i] + ".jpg")), 0.9)
	paths.append(_tmp.path_join("Handouts"))
	# ---- sounds
	for s: Array in SOUNDS:
		var f := FileAccess.open(_mk(_tmp.path_join("Sounds").path_join(str(s[0]) + ".wav")), FileAccess.WRITE)
		f.store_buffer(_wav(float(s[1]), 110.0 + _rng.randf() * 500.0))
		f.close()
	paths.append(_tmp.path_join("Sounds"))
	# ---- ZIP pack with manifest
	var zip_path := _tmp.path_join("schmiedewerk-moebelpaket.zip")
	var zp := ZIPPacker.new()
	zp.open(zip_path)
	zp.start_file("dmc_package.json")
	zp.write_file(JSON.stringify({
		"id": "schmiedewerk-moebel", "name": "Schmiedewerk Möbel & Dungeon", "description": "Handgezeichnete Objekte für Tavernen, Dungeons und Wildnis.",
		"author": "Atelier Schmiedewerk", "license": "CC BY 4.0", "attribution": "Objekte von Atelier Schmiedewerk (CC BY 4.0)",
		"page_url": "https://schmiedewerk.example/pakete/moebel-und-dungeon", "version": "1.2", "tags": ["Schmiedewerk"],
	}).to_utf8_buffer())
	zp.close_file()
	var n := 0
	for folder: String in OBJECTS:
		for name: String in OBJECTS[folder]:
			zp.start_file("%s/%s.png" % [folder, name])
			zp.write_file(_object(192 if n % 3 > 0 else 256, 192 if n % 4 > 0 else 320, n).save_png_to_buffer())
			zp.close_file()
			n += 1
	zp.close()
	paths.append(zip_path)
	# ---- video (needs ffmpeg; otherwise the import reports it)
	var ffmpeg := VideoTools.ffmpeg_path()
	if not ffmpeg.is_empty():
		var clip := _tmp.path_join("Lavahöhle animiert 32x18.mp4")
		OS.execute(ffmpeg, ["-y", "-loglevel", "error", "-f", "lavfi", "-i", "mandelbrot=size=1280x720:rate=24:maxiter=120", "-t", "3", "-pix_fmt", "yuv420p", clip], [], true)
		if FileAccess.file_exists(clip):
			paths.append(clip)
		var clip2 := _tmp.path_join("Sternenhimmel Portal 20x20.webm")
		OS.execute(ffmpeg, ["-y", "-loglevel", "error", "-f", "lavfi", "-i", "life=size=640x640:rate=12:mold=10:life_color=#e0a84a:death_color=#3a1c50", "-f", "lavfi", "-i", "sine=frequency=220:duration=2", "-t", "2", "-shortest", clip2], [], true)
		if FileAccess.file_exists(clip2):
			paths.append(clip2)
	Library.import_paths(paths, {"silent": true})
	await Library.wait_idle()
	print("SHOT DRIVER: import ", Library.last_import_result()["imported"], " errors ", Library.last_import_result()["errors"])
	_seed_docs()
	# favorites + a few extra tags
	var ids := Library.query_ids({"kind": "image"})
	for i in range(0, ids.size(), 9):
		Library.set_favorite(ids[i], true)
	Library.add_tags(Array(Library.query_ids({"text": "Taverne"})), ["Phandelin-Ersatz", "Sitzung 1"])
	Library.add_tags(Array(Library.query_ids({"text": "Krypta"})), ["Sitzung 3", "Boss"])
	Library.add_tags(Array(Library.query_ids({"text": "Goblin"})), ["Goblinoid", "Sitzung 1"])
	Library.flush()
	await _frames(10)


func _seed_docs() -> void:
	# ---- creatures
	var token_ids := {}
	for it in Library.query({"kind": "image", "category": "token"}):
		token_ids[str(it["name"])] = str(it["id"])
	var creatures := [
		["Aschenkönigin Velmira", "Medium", "Untoter (Leichnam)", "rechtschaffen böse", "12", 8400, 17, 135, "18W8 + 54", "Kultist der Asche Token"],
		["Goblin Späher", "Small", "Humanoid (Goblinoid)", "neutral böse", "1/4", 50, 15, 7, "2W6", "Goblin Späher Token"],
		["Goblin Schamane", "Small", "Humanoid (Goblinoid)", "neutral böse", "1", 200, 13, 21, "6W6", "Goblin Schamane Token"],
		["Ork Brecher", "Medium", "Humanoid (Ork)", "chaotisch böse", "2", 450, 14, 45, "6W8 + 18", "Ork Brecher Token"],
		["Riesenspinne", "Large", "Tier", "gesinnungslos", "1", 200, 14, 26, "4W10 + 4", "Riesenspinne Token"],
		["Skelettkrieger", "Medium", "Untoter", "rechtschaffen böse", "1/4", 50, 13, 13, "2W8 + 4", "Skelettkrieger Token"],
	]
	for c: Array in creatures:
		var doc := Model.creature(str(c[0]))
		doc["size"] = c[1]; doc["type"] = c[2]; doc["alignment"] = c[3]; doc["cr"] = c[4]; doc["xp"] = c[5]
		doc["ac"] = c[6]; doc["hp"] = c[7]; doc["hit_dice"] = c[8]; doc["speed"] = "9 m"
		doc["abilities"] = {"str": 11, "dex": 16, "con": 16, "int": 20, "wis": 14, "cha": 16} if str(c[4]) == "12" else {"str": 8, "dex": 14, "con": 10, "int": 10, "wis": 8, "cha": 8}
		doc["senses"] = "Dunkelsicht 18 m, passive Wahrnehmung 12"
		doc["languages"] = "Gemeinsprache, Goblinisch"
		doc["darkvision"] = 12
		doc["token_asset"] = str(token_ids.get(c[9], ""))
		doc["traits"] = [{"name": "Flinke Flucht", "desc": "Kann in jedem Zug als Bonusaktion die Aktion Rückzug oder Verstecken ausführen."}]
		doc["actions"] = [{"name": "Krummsäbel", "kind": "action", "desc": "Nahkampfwaffenangriff: +4 auf Treffer, Reichweite 1,5 m. Treffer: 5 (1W6 + 2) Hiebschaden."},
			{"name": "Kurzbogen", "kind": "action", "desc": "Fernkampfwaffenangriff: +4 auf Treffer, Reichweite 24/96 m. Treffer: 5 (1W6 + 2) Stichschaden."}]
		Library.create_item("creature", str(c[0]), {"doc": doc, "tags": ["Sitzung 1" if str(c[4]) != "12" else "Boss", "Die Asche von Grauenfels"]})
	# ---- maps built from the imported map images
	var imgs := Library.query({"kind": "image", "category": "map_image"})
	for i in mini(4, imgs.size()):
		var im: Dictionary = imgs[i]
		var w := Store.i(im["meta"]["w"])
		var h := Store.i(im["meta"]["h"])
		var doc := Model.map(str(im["name"]).get_slice(" ", 0) + " – Szene %d" % (i + 1), w, h)
		doc["name"] = ["Kerker von Grauenfels – Zellentrakt", "Taverne Zum Schiefen Krug – Schankraum", "Schmugglerhöhle – Anlegestelle", "Krypta der Aschenkönigin – Vorhalle"][i]
		doc["grid"]["px"] = Store.f(im["meta"].get("grid_px", 50.0), 50.0)
		doc["images"].append(Model.map_image(str(im["id"])))
		for k in 5:
			var wall := Model.wall("solid")
			var x0 := w * (0.12 + 0.16 * k)
			wall["points"] = [[x0, h * 0.15], [x0, h * (0.45 + 0.08 * (k % 2))], [x0 + w * 0.1, h * (0.45 + 0.08 * (k % 2))]]
			doc["walls"].append(wall)
		var room := Model.wall("solid")
		room["points"] = [[w * 0.08, h * 0.1], [w * 0.92, h * 0.1], [w * 0.92, h * 0.9], [w * 0.08, h * 0.9]]
		room["closed"] = true
		doc["walls"].append(room)
		var door := Model.wall("door")
		door["points"] = [[w * 0.5, h * 0.9], [w * 0.56, h * 0.9]]
		doc["walls"].append(door)
		for k in 4:
			var l := Model.light()
			l["pos"] = [w * (0.2 + 0.2 * k), h * (0.25 + 0.5 * (k % 2))]
			l["color"] = ["#ffb561", "#ff8a3c", "#9ad0ff", "#c9a0ff"][k]
			doc["lights"].append(l)
		Library.create_item("map", str(doc["name"]), {"doc": doc, "tags": ["Die Asche von Grauenfels", "Sitzung %d" % (i + 1)]})
	var blank := Model.map("Leere Wildnis-Skizze", 2400, 1600)
	Library.create_item("map", "Leere Wildnis-Skizze", {"doc": blank})
	# ---- extra light presets
	for l: Array in [["Öllampe", "#ffc477", 3.0, 6.0, "candle"], ["Feenlicht", "#8fe3c0", 2.0, 5.0, "pulse"], ["Glutbecken", "#ff6a2a", 4.0, 9.0, "torch"], ["Blitzgewitter", "#cfe0ff", 12.0, 24.0, "lightning"]]:
		var ld := Model.light()
		ld.erase("id")
		ld["name"] = l[0]; ld["color"] = l[1]; ld["bright"] = l[2]; ld["dim"] = l[3]
		ld["anim"] = {"type": l[4], "speed": 1.0, "intensity": 0.5}
		Library.create_item("light", str(l[0]), {"doc": ld, "tags": ["Eigene Lichter"]})
	# ---- composite
	var comp := Model.composite("Kohlebecken mit Glut")
	var objs := Library.query({"kind": "image", "text": "Kohlebecken"})
	if not objs.is_empty():
		var sprite := Model.component("sprite")
		sprite["sprite"]["asset_id"] = str(objs[0]["id"])
		comp["components"].append(sprite)
	comp["components"].append(Model.component("light"))
	comp["components"].append(Model.component("particles"))
	Library.create_item("composite", "Kohlebecken mit Glut", {"doc": comp, "tags": ["Dungeon", "Licht"]})
	Library.create_item("composite", "Leeres Asset", {})


func _mk(path: String) -> String:
	Store.ensure_dir(path.get_base_dir())
	return path

# ---- procedural pictures (fast: FastNoiseLite images + rect fills)

func _noise_img(w: int, h: int, seed_v: int, freq: float, a: Color, b: Color) -> Image:
	var n := FastNoiseLite.new()
	n.seed = seed_v
	n.frequency = freq
	n.fractal_octaves = 4
	var g := n.get_image(w, h, false, false, true)
	g.convert(Image.FORMAT_RGBA8)
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	out.fill(a)
	var tint := Image.create(w, h, false, Image.FORMAT_RGBA8)
	tint.fill(b)
	# use the noise luminance as alpha mask for the second colour
	var data := g.get_data()
	var td := tint.get_data()
	for i in range(0, data.size(), 4):
		td[i + 3] = data[i]
	tint = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, td)
	out.blend_rect(tint, Rect2i(0, 0, w, h), Vector2i.ZERO)
	return out


func _map_image(cols: int, rows: int, px: int, i: int) -> Image:
	var pal := [[Color("#2b2d33"), Color("#55585f")], [Color("#3a2f25"), Color("#7a6248")], [Color("#1f3324"), Color("#4d7a45")]][i % 3] as Array
	var small := _noise_img(cols * 10, rows * 10, 100 + i, 0.03, pal[0], pal[1])
	small.resize(cols * px, rows * px, Image.INTERPOLATE_BILINEAR)
	# rooms
	for r in 5:
		var rw := _rng.randi_range(4, 9) * px
		var rh := _rng.randi_range(3, 7) * px
		var rx := _rng.randi_range(1, cols - 10) * px
		var ry := _rng.randi_range(1, rows - 8) * px
		small.fill_rect(Rect2i(rx - 6, ry - 6, rw + 12, rh + 12), Color("#15161a"))
		small.fill_rect(Rect2i(rx, ry, rw, rh), (pal[1] as Color).lightened(0.12 + 0.05 * r))
	for c in range(0, cols + 1):
		small.fill_rect(Rect2i(c * px, 0, 1, rows * px), Color(0, 0, 0, 1))
	for r in range(0, rows + 1):
		small.fill_rect(Rect2i(0, r * px, cols * px, 1), Color(0, 0, 0, 1))
	small.convert(Image.FORMAT_RGB8)
	return small


func _disc_alpha(img: Image, radius: float) -> void:
	var w := img.get_width()
	var h := img.get_height()
	var c := Vector2(w, h) * 0.5
	for y in h:
		for x in w:
			var d := Vector2(x + 0.5, y + 0.5).distance_to(c)
			if d > radius:
				var px := img.get_pixel(x, y)
				px.a = clampf(1.0 - (d - radius), 0.0, 1.0) * px.a
				img.set_pixel(x, y, px)


func _token(px: int, i: int) -> Image:
	var hue := fmod(0.07 + i * 0.137, 1.0)
	var img := _noise_img(px, px, 300 + i, 0.02, Color.from_hsv(hue, 0.55, 0.45), Color.from_hsv(hue, 0.4, 0.8))
	var ring := Color("#d9b566") if i < 5 else (Color("#b23b3b") if i < 11 else Color("#8f97a6"))
	var c := Vector2(px, px) * 0.5
	for y in px:
		for x in px:
			var d := Vector2(x + 0.5, y + 0.5).distance_to(c)
			if d > px * 0.43 and d <= px * 0.49:
				img.set_pixel(x, y, ring.darkened(0.25 * absf(d - px * 0.46) / (px * 0.03)))
			elif d < px * 0.2 and y < px * 0.5:
				img.set_pixel(x, y, Color.from_hsv(hue, 0.25, 0.92))
	_disc_alpha(img, px * 0.49)
	return img


func _object(w: int, h: int, i: int) -> Image:
	var hue := fmod(0.05 + i * 0.09, 1.0)
	var base := _noise_img(w, h, 500 + i, 0.05, Color.from_hsv(hue, 0.45, 0.35), Color.from_hsv(hue, 0.5, 0.65))
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var m := 14
	if i % 3 == 0:
		img.blit_rect(base, Rect2i(0, 0, w, h), Vector2i.ZERO)
		_disc_alpha(img, minf(w, h) * 0.5 - m)
	else:
		img.fill_rect(Rect2i(m - 4, m - 4, w - 2 * m + 8, h - 2 * m + 8), Color("#1b1410"))
		img.blit_rect(base, Rect2i(m, m, w - 2 * m, h - 2 * m), Vector2i(m, m))
		img.fill_rect(Rect2i(m + 10, m + 10, w - 2 * m - 20, 6), Color(1, 1, 1, 0.5))
	return img


func _texture(px: int, i: int) -> Image:
	var hue := fmod(0.02 + i * 0.11, 1.0)
	var img := _noise_img(px, px, 700 + i, 0.04 + 0.01 * (i % 4), Color.from_hsv(hue, 0.35, 0.3), Color.from_hsv(hue, 0.3, 0.7))
	img.convert(Image.FORMAT_RGB8)
	return img


func _portrait(w: int, h: int, i: int) -> Image:
	var hue := fmod(0.6 + i * 0.13, 1.0)
	var img := _noise_img(w, h, 900 + i, 0.01, Color.from_hsv(hue, 0.5, 0.2), Color.from_hsv(hue, 0.4, 0.5))
	img.fill_rect(Rect2i(w / 4, h / 2, w / 2, h / 2), Color.from_hsv(hue, 0.3, 0.3))
	img.fill_rect(Rect2i(w * 3 / 8, h / 5, w / 4, h / 3), Color("#d8b79a"))
	img.convert(Image.FORMAT_RGB8)
	return img


func _handout(w: int, h: int, i: int) -> Image:
	var img := _noise_img(w, h, 1100 + i, 0.008, Color("#d9c7a0"), Color("#efe2c2"))
	for line in 14:
		img.fill_rect(Rect2i(60, 110 + line * 44, w - 120 - (line * 37 + i * 50) % 220, 5), Color("#4a3a28"))
	img.fill_rect(Rect2i(60, 50, w / 2, 14), Color("#6b2a1e"))
	img.convert(Image.FORMAT_RGB8)
	return img


func _wav(seconds: float, freq: float) -> PackedByteArray:
	var rate := 11025
	var n := int(seconds * rate)
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var t := float(i) / rate
		var v := sin(TAU * freq * t) * 0.25 * minf(1.0, minf(t * 20.0, (seconds - t) * 20.0))
		data.encode_s16(i * 2, int(v * 32767.0))
	var out := PackedByteArray()
	out.append_array("RIFF".to_ascii_buffer())
	var hdr := PackedByteArray()
	hdr.resize(4)
	hdr.encode_u32(0, 36 + data.size())
	out.append_array(hdr)
	out.append_array("WAVEfmt ".to_ascii_buffer())
	var fmt := PackedByteArray()
	fmt.resize(20)
	fmt.encode_u32(0, 16)
	fmt.encode_u16(4, 1)
	fmt.encode_u16(6, 1)
	fmt.encode_u32(8, rate)
	fmt.encode_u32(12, rate * 2)
	fmt.encode_u16(16, 2)
	fmt.encode_u16(18, 16)
	out.append_array(fmt)
	out.append_array("data".to_ascii_buffer())
	hdr.encode_u32(0, data.size())
	out.append_array(hdr)
	out.append_array(data)
	return out


# ================================================================ click-through (runtime errors show as SCRIPT ERROR)

func _flows(browser: AssetBrowser) -> void:
	var detail := _view.get("_detail") as LibDetail
	# every rail entry, every sort order, favourites, search
	for r: Dictionary in _view.get("RAIL"):
		_view.call("open", {"kind": r["key"]})
		await _frames(3)
	for sort: Array in AssetBrowser.SORTS:
		browser.call("_on_sort", sort[1])
		await _frames(2)
	browser.set_favorites_only(true)
	await _frames(3)
	browser.set_favorites_only(false)
	browser.set_text(I18n.t("Torch"))
	await _frames(3)
	browser.set_text("")
	_view.call("open", {"kind": "all"})
	# one item of every kind through the detail pane + context menu + duplicate
	for kind in ["image", "token", "texture", "mapimage", "sound", "light", "composite", "creature", "map", "handout", "video"]:
		_select_kind(kind)
		await _frames(4)
		var ids := browser.selected_ids()
		if ids.size() != 1:
			print("SHOT DRIVER: flows: nothing selected for ", kind)
			continue
		var it := Library.get_item(ids[0])
		var body := detail.get("_body") as Control
		var room := (detail.get("_scroll") as Control).size.x - UI.s(12)
		if body.get_combined_minimum_size().x > room + 1.0:
			print("TEST FAIL: detail pane content of '%s' needs %d px, has %d" % [kind, int(body.get_combined_minimum_size().x), int(room)])
		_view.call("_on_context", it)
		await _frames(2)
		for c in get_window().get_children():
			if c is PopupMenu:
				(c as PopupMenu).hide()
		var before := Library.item_count()
		_view.call("_duplicate", ids[0])
		await get_tree().create_timer(0.3).timeout
		if Library.item_count() != before + 1:
			print("TEST FAIL: duplicate of ", kind, " did not add an item")
		var copy := browser.selected_ids()
		if copy.size() == 1 and copy[0] != ids[0]:
			Library.set_favorite(copy[0], true)
			Library.add_tags([copy[0]], ["Kopie"])
			await _frames(2)
			Library.delete_items([copy[0]])
			await _frames(3)
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	await _frames(6)
	for kind in ["image", "mapimage", "sound", "light", "composite", "creature", "map", "video"]:
		_select_kind(kind)
		await _frames(4)
		var body := detail.get("_body") as Control
		var room := (detail.get("_scroll") as Control).size.x - UI.s(12)
		if body.get_combined_minimum_size().x > room + 1.0:
			print("TEST FAIL: (min window) detail pane content of '%s' needs %d px, has %d" % [kind, int(body.get_combined_minimum_size().x), int(room)])
	# light form edits
	_select_kind("light")
	await _frames(4)
	for sb in detail.find_children("*", "SpinBox", true, false):
		(sb as SpinBox).value += 1.0
	for sl in detail.find_children("*", "HSlider", true, false):
		(sl as HSlider).value = (sl as HSlider).max_value
	await _frames(40)
	# video play / pause / leave while playing
	_select_kind("video")
	await _frames(6)
	detail.toggle_video()
	await _frames(20)
	detail.toggle_video()
	await _frames(4)
	detail.toggle_video()
	await _frames(6)
	_select_kind("sound")
	await _frames(4)
	if detail.is_video_playing():
		print("TEST FAIL: video keeps playing after the selection changed")
	# multi select + batch tag
	var some := Library.query_ids({"kind": "image", "limit": 5})
	detail.show_items(some)
	await _frames(3)
	Library.add_tags(Array(some), ["Stapel"])
	await _frames(3)
	Library.remove_tags(Array(some), ["Stapel"])
	# size extremes
	for sz in [48.0, 256.0, 60.0, 104.0]:
		browser.icon_size = sz
		await _frames(4)
	_view.call("_on_list_input", InputEventKey.new())
	print("SHOT DRIVER: flows done")
