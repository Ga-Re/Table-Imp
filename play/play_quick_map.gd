class_name PlayQuickMap
extends RefCounted
## Quick maps are ordinary library documents. The editor, Play, fog and the
## campaign exporter need no knowledge of the generator or the source sheets.
const CELL := 64
const SIZE := Vector2i(24, 16)
const ROOT := "res://assets/play/"
const SHEETS := ["wald", "schnee", "wueste", "herbst"]
const ROCK_TEXELS := 8
const FLOORS := ["stone_tiles", "wood_planks", "cave_floor"]
const WALLS := ["stone_wall", "dark_wall", "wood_wall"]

var dungeon := false
var style := 0
var preset := 0
var rooms := 4
var entrance_only := true
var party := true
var cells := {}
var entrance := Vector2i.ZERO
var biome: Dictionary = {}
var rock_walls := false
var _biome_select: OptionButton
var _rock_check: CheckBox
var _cave_seed := 0
var _serial := 0
var _areas := {}
var _room_number := 0
var _tool := 0
var _from := Vector2i(-1, -1)
var textures: Dictionary = {}
var _swatches: HBoxContainer
var _sheet: Image
var _sheet_name := ""
var _last_background: Image
var _background_key := ""
var _picture: TextureRect
var _preview: MapView
var _style: OptionButton
var _template: OptionButton
var _name: LineEdit
var _floor: Button
var _wall: Button


static func dialog(host: Node, underground: bool, done: Callable) -> void:
	var maker := PlayQuickMap.new()
	maker.dungeon = underground
	var content := maker._build()
	UI.dialog(host, I18n.t("Create dungeon") if underground else I18n.t("Create battle map"), content, func() -> void:
		var item := maker.create()
		if item.is_empty():
			App.toast(I18n.t("The map could not be saved."), "error")
			return
		var point := (Vector2(maker.entrance) + Vector2(0.5, 0.5)) * CELL if underground else Vector2(736, 800)
		done.call(item, point if maker.party else Vector2.INF), I18n.t("Create map"), 680)


## Change just the generated picture and paint palette. Preserve IDs, the
## terrain mask, walls, figures and the scene overlay. Never replace a shared
## or manually substituted background behind another editor's back.
static func adjust(editor: SceneEditorView) -> void:
	var mid := editor.scene.base_id
	var sid := editor.scene.scene_id()
	var settings: Dictionary = editor.doc.get("quick_map", {})
	if settings.is_empty() or editor.is_test_running():
		return
	if EdScene.scenes_using(mid).size() > 1:
		UI.alert(editor, I18n.t("Template and biome"), I18n.t("Several scenes use this map. Make a separate copy in the campaign before switching biomes."))
		return
	var maker := PlayQuickMap.new()
	maker.style = clampi(Store.i(settings.get("style")), 0, 3)
	maker.preset = clampi(Store.i(settings.get("preset")), 0, 3)
	maker.textures = (settings.get("textures", {}) as Dictionary).duplicate(true)
	maker.biome = (settings.get("biome", {}) as Dictionary).duplicate(true)
	var content := maker._build(true)
	UI.dialog(editor, I18n.t("Template and biome"), content, func() -> void:
		if editor.scene.scene_id() != sid or editor.scene.base_id != mid:
			return
		editor.save_sync()
		var base_editor := EdScenes.map_editor_for(mid)
		if base_editor != null:
			base_editor.save_sync()
		if editor.dirty or editor.fog_dirty or (base_editor != null and (base_editor.dirty or base_editor.fog_dirty)):
			App.toast(I18n.t("The map could not be saved."), "error")
			return
		if not maker.change_map(mid):
			App.toast(I18n.t("The map could not be saved."), "error")
			return
		if base_editor != null:
			base_editor.open_map(mid)
		editor.open_scene(sid), I18n.t("Apply"), 680)


func change_map(mid: String) -> bool:
	var doc := Library.load_doc(mid)
	var settings: Dictionary = doc.get("quick_map", {})
	if settings.is_empty() or EdScene.scenes_using(mid).size() > 1:
		return false
	for img: Dictionary in doc.get("images", []):
		if img.get("id") == settings.get("image") and img.get("asset_id") == settings.get("art"):
			var id := _import(background(), "%s-%d" % [SHEETS[style], preset], "map_image")
			if id.is_empty():
				return false
			img.asset_id = id
			doc.quick_assets = _palette()
			_set_ground(doc, img)
			return Library.save_doc(mid, doc)
	return false


func _set_ground(doc: Dictionary, img: Dictionary) -> void:
	doc.quick_map = {"style": style, "preset": preset, "image": img.id, "art": img.asset_id,
		"textures": textures.duplicate(true), "biome": biome.duplicate(true)}
	doc.terrain.enabled = true
	doc.terrain.base = Model.terrain_slot("")
	for i in 4:
		var slot := _source(LibBiomes.ROLES[i])
		if i >= doc.terrain.slots.size():
			doc.terrain.slots.append(slot)
		else:
			doc.terrain.slots[i] = slot


func _build(adjusting: bool = false) -> Control:
	_name = UI.line_edit()
	var options := UI.hbox()
	var box := UI.vbox([_name, options], 10)
	_name.visible = not adjusting
	if dungeon:
		_style = UI.option([I18n.t("Crypt"), I18n.t("Fortress"), I18n.t("Mine")])
		options.add_child(UI.expand(_style, true, false))
		options.add_child(UI.label(I18n.t("Rooms")))
		options.add_child(UI.spin(3, 6, 1, rooms, func(n: float) -> void:
			rooms = int(n)
			roll()
			_refresh()))
		options.add_child(UI.button(I18n.t("Roll again"), "dices", func() -> void:
			roll()
			_refresh()))
		var tool := UI.option([I18n.t("Room"), I18n.t("Corridor"), I18n.t("Carve away"), I18n.t("Draw rock wall")])
		_rock_check = UI.check(I18n.t("Rock walls"), false, func(on: bool) -> void:
			rock_walls = on
			if not on and _tool == 3:
				_tool = 0
				tool.select(0)
			_refresh())
		box.add_child(UI.hbox([UI.label(I18n.t("Biome")), _biome_options(), _rock_check]))
		_style.item_selected.connect(func(i: int) -> void:
			style = i
			textures.clear()
			_refresh())
		_preview = MapView.new()
		_preview.custom_minimum_size = UI.sv(580, 320)
		_preview.audio_active = false
		_preview.map_input.connect(_draw_rooms)
		_preview.resized.connect(_fit)
		box.add_child(_preview)
		_floor = UI.button("", "layers", _choose_texture.bind(false))
		_wall = UI.button("", "brick-wall", _choose_texture.bind(true))
		tool.item_selected.connect(func(i: int) -> void:
			_tool = i
			if i == 3:
				_rock_check.button_pressed = true)
		box.add_child(UI.hbox([tool, UI.spacer(), _floor, _wall]))
		box.add_child(UI.muted(I18n.t("Drag on the plan to edit. The star marks the entrance.")))
		roll()
	else:
		_template = UI.option([I18n.t("Crossroads"), I18n.t("River bridge"), I18n.t("Clearing"), I18n.t("Ruin")])
		_template.select(preset)
		_template.item_selected.connect(func(i: int) -> void:
			preset = i
			_refresh())
		options.add_child(UI.label(I18n.t("Template")))
		options.add_child(UI.expand(_template, true, false))
		options.add_child(UI.label(I18n.t("Biome")))
		options.add_child(_biome_options())
		_picture = TextureRect.new()
		_picture.custom_minimum_size = UI.sv(580, 344)
		_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		box.add_child(_picture)
		_swatches = UI.hbox()
		box.add_child(UI.hbox([UI.label(I18n.t("Terrain brush")), _swatches, UI.spacer(),
			UI.icon_button("rotate-ccw", I18n.t("Reset textures"), func() -> void:
				textures.clear()
				_refresh())]))
	var checks := UI.hbox([UI.check(I18n.t("Place the party"), true, func(on: bool) -> void: party = on)])
	if dungeon:
		checks.add_child(UI.check(I18n.t("Reveal only the entrance"), true, func(on: bool) -> void: entrance_only = on))
	checks.visible = not adjusting
	box.add_child(checks)
	box.tree_entered.connect(_refresh.call_deferred, CONNECT_ONE_SHOT)
	return box


func _biome_options() -> Control:
	var items: Array = [[I18n.t("Style defaults"), 0]] if dungeon else []
	if not dungeon:
		var styles := LibBiomes.styles()
		for i in styles.size():
			items.append([styles[i], i])
	var selected := 0 if dungeon else style
	var found := false
	for entry: Dictionary in LibBiomes.list_all():
		if entry == biome:
			selected = items.size()
			found = true
		items.append([entry.name + " · " + I18n.t("Library"), entry])
	if not biome.is_empty() and not found:
		selected = items.size()
		items.append([biome.name + " · " + I18n.t("Saved on map"), biome])
	_biome_select = UI.option(items, null, func(value: Variant) -> void:
		if value is Dictionary:
			use_biome(value)
		else:
			if not dungeon:
				style = int(value)
			use_biome({})
		_refresh())
	_biome_select.fit_to_longest_item = false
	_biome_select.clip_text = true
	_biome_select.select(selected)
	_biome_select.tooltip_text = I18n.t("Manage biomes in Library → Terrain & textures.")
	return UI.expand(_biome_select, true, false)


func use_biome(value: Dictionary) -> void:
	biome = value.duplicate(true)
	if not dungeon and not biome.is_empty():
		style = clampi(Store.i(biome.style), 0, SHEETS.size() - 1)
	textures.clear()


func _source(role: String) -> Dictionary:
	var fallback := ""
	var index := LibBiomes.ROLES.find(role)
	if index < 4:
		fallback = LibBiomes.GROUND[style][index]
	elif biome.is_empty():
		fallback = {"floor": FLOORS[style], "wall": WALLS[style], "rock": "rock"}[role]
	# Early quick maps stored a library item ID under the brush index.
	var override: Variant = textures.get(role, textures.get(str(index)))
	if override != null:
		var src: Dictionary = override if override is Dictionary else {"asset_id": override}
		return LibBiomes.source({"sources": {role: src}}, role, fallback)
	return LibBiomes.source(biome, role, fallback)


func _wall_role() -> String:
	return "rock" if rock_walls else "wall"


func _choose_texture(wall: bool) -> void:
	_pick_texture(_wall_role() if wall else "floor")


func _pick_texture(role: String) -> void:
	var picked := {}
	var palette := EdTexturePalette.create(LibBiomeEditor.CATEGORIES, LibBiomeEditor.BUILTINS, _source(role),
		func(src: Dictionary) -> void: picked.assign(src))
	palette.set_rows(4)
	UI.dialog(_name, I18n.t("Choose texture"), LibBiomeEditor.with_filter(palette, biome, true), func() -> void:
		if not picked.is_empty():
			textures[role] = picked
			_refresh(), I18n.t("Apply"), 570)


func _fit() -> void:
	_preview.fit.call_deferred(false)


func _refresh() -> void:
	if not is_instance_valid(_name):
		return
	_name.placeholder_text = _style.text if dungeon else "%s · %s" % [_template.text, biome.get("name", _biome_select.text)]
	if dungeon:
		_floor.text = EdTexturePalette.source_name(_source("floor")).left(19)
		_wall.text = EdTexturePalette.source_name(_source(_wall_role())).left(19)
		_wall.tooltip_text = I18n.t("Rock walls") if rock_walls else I18n.t("Masonry")
		var doc := dungeon_doc()
		doc.fog.enabled = false
		var star := Model.text_label()
		star.text = "★"
		star.pos = Store.arr(Vector2(entrance) * CELL)
		doc.labels.append(star)
		_preview.set_map(doc)
		if rock_walls:
			_preview.cave.set_image(rock_mask())
			_preview.refresh_cave_walls()
		_preview.set_gizmo_visible("regions", false)
		_preview.set_gizmo_visible("walls", false)
		_fit()
	else:
		_picture.texture = ImageTexture.create_from_image(background())
		_refresh_swatches()


func _refresh_swatches() -> void:
	UI.clear(_swatches)
	var roles := LibBiomes.role_names()
	for i in 4:
		var role: String = LibBiomes.ROLES[i]
		var src := _source(role)
		var tile := TextureRect.new()
		tile.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tile.texture = EdTexturePalette.swatch(src, EdTexturePalette.icon_to.bind(tile))
		tile.custom_minimum_size = UI.sv(32, 24)
		var tip := "%s · %s" % [roles[i], EdTexturePalette.source_name(src)]
		_swatches.add_child(CampaignUi.click_card(tile, _pick_texture.bind(role), 0, 0, tip))


static func art(file: String) -> Image:
	return AppAssets.image(ROOT + file)


func background() -> Image:
	var source := str(SHEETS[style])
	if source != _sheet_name:
		_sheet = art(source + ".jpg")
		_sheet_name = source
	@warning_ignore("integer_division")
	var tile := _sheet.get_size() / 2
	var rect := Rect2i(Vector2i(preset % 2, preset >> 1) * tile, tile)
	var custom_ground := not biome.is_empty() or textures.has("ground")
	var custom_road := preset < 2 and (not biome.is_empty() or textures.has("road"))
	if not custom_ground and not custom_road:
		return _sheet.get_region(rect)
	var ground := _source("ground") if custom_ground else {}
	var road := _source("road") if custom_road else {}
	var overlay := {}
	if preset in [1, 3]:
		var role := "water" if preset == 1 else "rock"
		var custom: Dictionary = biome.get("sources", {}).get(role, {})
		if not custom.is_empty():
			overlay = _source(role)
			if not str(custom.get("asset_id", "")).is_empty() and overlay.asset_id.is_empty():
				overlay = {}
	var key := str([style, preset, ground, road, overlay])
	if _background_key != key:
		_last_background = _sheet.get_region(rect)
		_apply_textures(_last_background, ground, road, overlay)
		_background_key = key
	return _last_background


## Bake only the playable ground into the generated image. Keep the illustrated
## borders, water and bridge, and leave the editor's paint mask untouched.
func _apply_textures(img: Image, ground: Dictionary, road: Dictionary, overlay: Dictionary = {}) -> void:
	var detail := _tile(overlay)
	var land := _tile(ground)
	var path := _tile(road, true)
	var half := Vector2(img.get_size()) * 0.5
	var noise := FastNoiseLite.new()
	noise.frequency = 0.028
	for y in img.get_height():
		var dy := absf(y - half.y)
		for x in img.get_width():
			var dx := absf(x - half.x)
			var radius := Vector2(dx, dy * 1.24).length()
			var distance := minf(dx, dy) if preset == 0 else dy
			if detail != null and ((preset == 1 and dx < 90 and dy > 52) or (preset == 3 and radius > 175 and radius < 300)):
				var edge := smoothstep(90, 45, dx) * smoothstep(52, 86, dy) if preset == 1 else smoothstep(175, 215, radius) * smoothstep(300, 240, radius)
				var pattern := detail.get_pixel(x % detail.get_width(), y % detail.get_height())
				img.set_pixel(x, y, img.get_pixel(x, y).lerp(pattern, edge * pattern.a * 0.62))
			if preset == 1 and dx < 90.0:
				continue
			if radius > 320.0 and (preset >= 2 or distance > 78.0):
				continue
			var jitter := noise.get_noise_2d(x, y) * 22.0
			var fade := 1.0 - smoothstep(190.0, 306.0, radius + jitter)
			var track := 0.0
			if preset < 2:
				track = 1.0 - smoothstep(33.0, 67.0, distance + jitter)
				fade = maxf(fade, track)
			if preset == 1:
				fade *= smoothstep(92.0, 155.0, dx + jitter)
			elif preset == 3:
				fade *= 1.0 - smoothstep(130.0, 186.0, radius + jitter)
			var original := img.get_pixel(x, y)
			var c := original
			if land != null:
				var sample := land.get_pixel(x % land.get_width(), y % land.get_height())
				c = c.lerp(sample, sample.a * (1.0 - track))
			if path != null and track > 0.0:
				var u := x % path.get_width()
				var v := y % path.get_height()
				if path.get_width() != path.get_height():
					# Path strips run horizontally. Follow the nearer branch of the crossing.
					u = (y if preset == 0 and dx < dy else x) % path.get_width()
					var offset := x - half.x if preset == 0 and dx < dy else y - half.y
					v = clampi(int(path.get_height() * (0.5 + offset / 136.0)), 0, path.get_height() - 1)
				var sample := path.get_pixel(u, v)
				c = c.lerp(sample, sample.a * track)
			img.set_pixel(x, y, original.lerp(c, fade * (0.44 if preset == 3 else 0.74)))


static func _tile(src: Dictionary, road: bool = false) -> Image:
	if src.is_empty():
		return null
	var img: Image
	if not src.asset_id.is_empty():
		img = LibImport.load_image(Library.file_path(src.asset_id))
	if img == null or img.is_empty():
		img = MapTextures.image(src.builtin)
	var edge := clampi(roundi(MapTextures.tile_cells(src) * CELL * 0.5), 16, 768)
	if road and img.get_width() >= 2 * img.get_height():
		img.resize(mini(768, roundi(120.0 * img.get_width() / img.get_height())), 120, Image.INTERPOLATE_BILINEAR)
	else:
		img.resize(edge, edge, Image.INTERPOLATE_BILINEAR)
	return img


func roll() -> void:
	_cave_seed = randi()
	cells.clear()
	_serial = 0
	_areas.clear()
	_room_number = 0
	var centers := {}
	for n in rooms:
		var edges: Array = []
		for sector: Vector2i in centers:
			for dir: Vector2i in [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
				var next := sector + dir
				if Rect2i(0, 0, 3, 2).has_point(next) and not centers.has(next):
					edges.append([next, centers[sector]])
		var edge: Array = [Vector2i(0, randi_range(0, 1))] if n == 0 else edges.pick_random()
		var a: Vector2i = edge[0] * 8 + Vector2i.ONE
		var b := a + Vector2i(randi_range(4, 5), randi_range(3, 5))
		var mid := Vector2i((Vector2(a) + Vector2(b)) * 0.5)
		centers[edge[0]] = mid
		carve(a, b, 0)
		if n == 0:
			entrance = mid
		else:
			carve(edge[1], mid, 1)


func carve(a: Vector2i, b: Vector2i, tool: int) -> void:
	if tool == 3:
		rock_walls = true
		var distance := maxi(absi(a.x - b.x), absi(a.y - b.y))
		for step in distance + 1:
			var p := Vector2i(Vector2(a).lerp(Vector2(b), float(step) / maxi(1, distance)).round())
			if p != entrance:
				cells.erase(p)
		return
	_serial += 1
	if tool == 1:
		_areas[_serial] = I18n.t("Corridor")
	elif tool == 0:
		_room_number += 1
		_areas[_serial] = "%s %d" % [I18n.t("Room"), _room_number]
	for y in range(mini(a.y, b.y), maxi(a.y, b.y) + 1):
		for x in range(mini(a.x, b.x), maxi(a.x, b.x) + 1):
			var p := Vector2i(x, y)
			if tool == 2:
				if p != entrance:
					cells.erase(p)
			elif not cells.has(p) and (tool == 0 or y == a.y or x == b.x):
				cells[p] = _serial


func _draw_rooms(e: InputEvent, p: Vector2) -> void:
	if not e is InputEventMouseButton or e.button_index != MOUSE_BUTTON_LEFT:
		return
	var at := Vector2i((p / CELL).floor()).clamp(Vector2i.ZERO, SIZE - Vector2i.ONE)
	if e.pressed:
		_from = at
	elif _from.x >= 0:
		carve(_from, at, _tool)
		_from.x = -1
		_refresh()


## Interpolate cell coverage and perturb only the edge. The entrance and every
## corridor centre stay open. The same seed is used for preview and the PNG.
func rock_mask() -> Image:
	var mask := Image.create_empty(SIZE.x, SIZE.y, false, Image.FORMAT_L8)
	for p: Vector2i in cells:
		mask.set_pixelv(p, Color.WHITE)
	mask.resize(SIZE.x * ROCK_TEXELS, SIZE.y * ROCK_TEXELS, Image.INTERPOLATE_BILINEAR)
	var noise := FastNoiseLite.new()
	noise.seed = _cave_seed
	noise.frequency = 0.13
	for y in mask.get_height():
		for x in mask.get_width():
			var coverage := mask.get_pixel(x, y).r
			if coverage > 0.0 and coverage < 1.0:
				var open := coverage > 0.46 + noise.get_noise_2d(x, y) * 0.26
				mask.set_pixel(x, y, Color.WHITE if open else Color.BLACK)
	return mask


## Partition the floor into rectangles without covering holes. Room reveals use
## the exact same rectangles. Only exterior edges become blocking walls.
func dungeon_doc() -> Dictionary:
	var doc := Model.map("", SIZE.x * CELL, SIZE.y * CELL)
	doc.grid.px = CELL
	doc.fog.enabled = entrance_only
	doc.fog.mode = "manual"
	var ground := _source("floor")
	var surface := _source(_wall_role())
	if rock_walls:
		doc.cave.enabled = true
		doc.cave.solid = true
		doc.cave.texel = ROCK_TEXELS
		doc.cave.floor = ground
		doc.cave.rock = surface
	var unbuilt := cells.duplicate()
	var groups := {}
	for y in SIZE.y:
		for x in SIZE.x:
			var p := Vector2i(x, y)
			if not unbuilt.has(p):
				continue
			var key: int = cells[p]
			if not groups.has(key):
				groups[key] = Store.new_id()
			var w := 1
			while unbuilt.get(p + Vector2i(w, 0)) == key:
				w += 1
			var h := 0
			while true:
				var complete := true
				for i in w:
					if unbuilt.get(p + Vector2i(i, h)) != key:
						complete = false
						break
				if not complete:
					break
				for i in w:
					unbuilt.erase(p + Vector2i(i, h))
				h += 1
			var rect := Rect2(Vector2(p * CELL), Vector2(w, h) * CELL)
			if not rock_walls:
				var floor_tile := Model.pattern_shape(ground.asset_id)
				floor_tile.builtin = ground.builtin
				floor_tile.points = [Store.arr(rect.position), Store.arr(rect.end)]
				doc.shapes.append(floor_tile)
			var area := Model.region(_areas[key])
			area.group = groups[key]
			area.revealed = not entrance_only or cells.get(entrance) == key
			for corner in MapGeo.rect_polygon(rect):
				area.points.append(Store.arr(corner))
			doc.regions.append(area)
	if rock_walls:
		return doc  # MapCave derives blocking walls directly from the mask.
	for p: Vector2i in cells:
		for dir: Vector2i in [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
			var step := Vector2i(abs(dir.y), abs(dir.x))
			if cells.has(p + dir) or _same_edge(p - step, p, dir):
				continue
			var length := 1
			while _same_edge(p + step * length, p, dir):
				length += 1
			var a := p + dir.max(Vector2i.ZERO)
			var wall := Model.wall()
			wall.group = groups[cells[p]]
			wall.points = [Store.arr(Vector2(a * CELL)), Store.arr(Vector2((a + step * length) * CELL))]
			doc.walls.append(wall)
			var rim := Model.path(surface.asset_id)
			rim.builtin = surface.builtin
			rim.points = wall.points.duplicate(true)
			rim.width = 0.26
			doc.paths.append(rim)
	return doc


func _same_edge(at: Vector2i, origin: Vector2i, direction: Vector2i) -> bool:
	return cells.get(at) == cells[origin] and not cells.has(at + direction)


func _import(img: Image, label: String, category: String) -> String:
	var path := App.cache_dir("quick_maps").path_join(Store.safe_filename(label) + ".png")
	if img.save_png(path) != OK:
		return ""
	var item := Library.import_file(path, {"kind": "image", "category": category, "silent": true})
	return str(item.get("id", ""))


func _palette() -> Array:
	var sheet := art("verlies.png" if dungeon else "natur.png")
	var result := []
	for id: String in biome.get("members", []):
		if Library.folders.cat_of(id) in ["image", "token", "composite"]:
			result.append(id)
	var labels := [[I18n.t("Oak"), I18n.t("Mossy rock"), I18n.t("Fern"), I18n.t("Log")],
		[I18n.t("Spruce"), I18n.t("Snowy rock"), I18n.t("Ice crystal"), I18n.t("Log")],
		[I18n.t("Palm"), I18n.t("Sandstone"), I18n.t("Cactus"), I18n.t("Skull")],
		[I18n.t("Maple"), I18n.t("Rock"), I18n.t("Bush"), I18n.t("Stump")]]
	if dungeon:
		labels = [[I18n.t("Sarcophagus"), I18n.t("Pillar"), I18n.t("Altar"), I18n.t("Bones")],
			[I18n.t("Table"), I18n.t("Barrels"), I18n.t("Carpet"), I18n.t("Gold")],
			[I18n.t("Crystals"), I18n.t("Rubble"), I18n.t("Mine cart"), I18n.t("Ladder")]]
	for n in 4:
		var cell := Vector2(sheet.get_size()) / 4.0
		var img := sheet.get_region(Rect2i(Vector2i(Vector2(n, style) * cell), Vector2i(cell)))
		var id := _import(img.get_region(img.get_used_rect()), labels[style][n], "object")
		if not id.is_empty() and not result.has(id):
			result.append(id)
	return result


func create() -> Dictionary:
	var title := _name.text.strip_edges() if is_instance_valid(_name) else ""
	if title.is_empty():
		title = _name.placeholder_text if is_instance_valid(_name) else I18n.t("Quick map")
	var doc: Dictionary
	if dungeon:
		doc = dungeon_doc()
	else:
		doc = Model.map(title, SIZE.x * CELL, SIZE.y * CELL)
		doc.fog.enabled = false
		doc.grid.px = CELL
		var id := _import(background(), "%s-%d" % [SHEETS[style], preset], "map_image")
		if id.is_empty():
			return {}
		var img := Model.map_image(id)
		img.scale = 2.0
		img.background = true
		doc.images.append(img)
		_set_ground(doc, img)
	doc.name = title
	doc.quick_assets = _palette()
	if dungeon and not doc.quick_assets.is_empty():
		var decorated := {}
		for p: Vector2i in cells:
			var key: int = cells[p]
			if decorated.has(key) or not cells.has(p + Vector2i.ONE) or cells[p + Vector2i.ONE] != key:
				continue
			decorated[key] = true
			var prop := Model.map_object(doc.quick_assets[key % doc.quick_assets.size()])
			prop.pos = Store.arr((Vector2(p) + Vector2(0.8, 0.8)) * CELL)
			prop.scale = 0.45
			doc.objects.append(prop)
	var it := Library.create_item("map", title, {"doc": doc, "tags": ["battlemap"]})
	if it.is_empty() or Library.load_doc(it.id).is_empty():
		return {}
	if dungeon and rock_walls:
		var path := Library.doc_path(it.id).get_basename() + ".cave.png"
		doc.cave.file = MapMaskLayer.relative_path(path)
		if not Store.write_bytes(path, rock_mask().save_png_to_buffer()) or not Library.save_doc(it.id, doc):
			Library.delete_item(it.id)
			return {}
	if dungeon and entrance_only:
		var k := int(CELL * MapFog.MASK_SCALE)
		var mask := Image.create_empty(SIZE.x * k, SIZE.y * k, false, Image.FORMAT_RGB8)
		mask.fill(Color.BLACK)
		for p: Vector2i in cells:
			if cells[p] == cells[entrance]:
				mask.fill_rect(Rect2i(p * k, Vector2i.ONE * k), Color.GREEN)
		if not Store.write_bytes(Library.doc_path(it.id).get_basename() + ".fog.png", mask.save_png_to_buffer()):
			Library.delete_item(it.id)
			return {}
	Library.refresh_map_thumbnail(it.id)
	return it
