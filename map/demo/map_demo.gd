extends Control
## Manual demo / visual test of the map engine: a procedurally generated dungeon (stone floor
## texture, three rooms, doors, torches, two PCs with vision, monsters, fog of war).
##
##   Pfeiltasten  aktiven Token bewegen (Wände blockieren)      Tab   Token wechseln
##   T            nächste Tür öffnen/schließen (oder Tür-Symbol anklicken)
##   F Nebel an/aus · R Nebel zurücksetzen · L Dunkelheit · P Spieleransicht · H Karte einpassen
##   Maus: Token ziehen, Rad = Zoom, rechte/mittlere Taste = verschieben
##
## Also used by tests: MapDemo.build_doc() returns the non-trivial sample document.

const FLOOR_ID := "demo-floor"
const TORCH_ID := "demo-torch"
const CRATE_ID := "demo-crate"
const FIRE_ID := "demo-fire"
const TOKEN_ID_PREFIX := "demo_"

var view: MapView
var doc: Dictionary
var active := ""
var _drag := ""
var _help: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	doc = build_doc()
	view = MapView.new()
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(view)
	view.set_map(doc)
	view.map_input.connect(_on_map_input)
	active = str(doc["tokens"][0]["id"])
	_help = Label.new()
	_help.position = UI.sv(14, 10)
	_help.add_theme_color_override("font_outline_color", Color.BLACK)
	_help.add_theme_constant_override("outline_size", UI.s(5))
	_help.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_help)
	_update_help()
	view.grab_focus.call_deferred()


func _update_help() -> void:
	var t := view.find_item("token", active)
	_help.text = tr("Active: %s  ·  arrows move · Tab switch · T door · F fog · R reset · L darkness · P player view%s · H fit") % [
		str(t.get("name", "")), tr(" (ON)") if view.is_player_preview() else ""]


func _on_map_input(e: InputEvent, map_pos: Vector2) -> void:
	if e is InputEventKey and (e as InputEventKey).pressed:
		_on_key(e as InputEventKey)
	elif e is InputEventMouseButton and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		if (e as InputEventMouseButton).pressed:
			var door := view.door_at(map_pos)
			if not door.is_empty():
				view.toggle_door(door)
				return
			var tok := view.token_at(map_pos)
			if not tok.is_empty() and view.begin_token_drag(tok):
				_drag = tok
				active = tok
				_update_help()
		elif not _drag.is_empty():
			view.end_token_drag(_drag, true, true)
			_drag = ""
	elif e is InputEventMouseMotion and not _drag.is_empty():
		view.drag_token(_drag, map_pos)


func _on_key(k: InputEventKey) -> void:
	var step := Vector2.ZERO
	match k.keycode:
		KEY_LEFT: step = Vector2.LEFT
		KEY_RIGHT: step = Vector2.RIGHT
		KEY_UP: step = Vector2.UP
		KEY_DOWN: step = Vector2.DOWN
		KEY_TAB:
			var ids: Array = []
			for t in doc["tokens"]:
				if str(t["kind"]) == "pc":
					ids.append(str(t["id"]))
			active = ids[(ids.find(active) + 1) % ids.size()]
		KEY_T:
			var pos := Store.v2(view.find_item("token", active).get("pos", [0, 0]))
			var best := ""
			var best_d := INF
			for w in doc["walls"]:
				if int(w["door"]) != Model.DOOR_NONE:
					var d := MapGeo.polygon_centroid(Store.points(w["points"])).distance_to(pos)
					if d < best_d:
						best_d = d
						best = str(w["id"])
			if not best.is_empty():
				view.toggle_door(best, true)
		KEY_F:
			view.set_fog_enabled(not view.fog.enabled)
		KEY_R:
			view.fog_reset()
		KEY_L:
			var env: Dictionary = doc["environment"]
			env["darkness"] = 0.0 if float(env["darkness"]) > 0.0 else 0.85
			view.update_environment()
		KEY_P:
			view.set_player_preview(not view.is_player_preview())
		KEY_H:
			view.fit()
	if step != Vector2.ZERO:
		var from := Store.v2(view.find_item("token", active).get("pos", [0, 0]))
		var to := from + step * view.get_cell_px()
		if not view.is_move_blocked(from, to):
			view.move_token(active, to, true)
	_update_help()
	accept_event()

# ================================================================ sample content

## Registers the in-memory demo assets (idempotent) and returns a fresh sample map document.
static func build_doc() -> Dictionary:
	_register_assets()
	var doc := Model.map(I18n.t("Demo vault"), 3000, 2000)
	doc["environment"]["darkness"] = 0.85
	doc["environment"]["global_light"] = false
	doc["environment"]["background"] = "#16161a"
	doc["grid"]["opacity"] = 0.35
	var img := Model.map_image(FLOOR_ID)
	img["scale"] = 2.0
	doc["images"].append(img)

	# rooms A (top left), B (top right), C (bottom left) + two corridors
	_wall(doc, "solid", [[1200, 600], [1200, 300], [300, 300], [300, 1000], [700, 1000]])
	_wall(doc, "solid", [[800, 1000], [1200, 1000], [1200, 700]])
	_wall(doc, "door", [[1200, 600], [1200, 700]])
	_wall(doc, "solid", [[1200, 600], [1500, 600]])
	_wall(doc, "solid", [[1200, 700], [1500, 700]])
	_wall(doc, "solid", [[1500, 600], [1500, 300], [2600, 300], [2600, 1000], [1500, 1000], [1500, 700]])
	var open_door := _wall(doc, "door", [[700, 1000], [800, 1000]])
	open_door["door_state"] = Model.DOOR_OPEN
	_wall(doc, "solid", [[700, 1000], [700, 1200]])
	_wall(doc, "solid", [[800, 1000], [800, 1200]])
	_wall(doc, "solid", [[700, 1200], [300, 1200], [300, 1800], [1400, 1800], [1400, 1200], [800, 1200]])
	_wall(doc, "terrain", [[2000, 500], [2200, 500], [2200, 700], [2000, 700]])["closed"] = true
	_wall(doc, "window", [[1700, 300], [1900, 300]])
	var secret := _wall(doc, "secret", [[2600, 600], [2600, 700]])
	secret["door_state"] = Model.DOOR_LOCKED

	for p: Array in [[350, 350], [1150, 950], [350, 1750]]:
		var torch := Model.map_object(TORCH_ID)
		torch["pos"] = p
		torch["name"] = I18n.t("Torch")
		doc["objects"].append(torch)
	var crate := Model.map_object(CRATE_ID)
	crate["pos"] = [950, 450]
	crate["scale"] = 4.0
	crate["blocks_light"] = true
	crate["rotation"] = 15.0
	doc["objects"].append(crate)

	var magic := Model.light()
	magic["pos"] = [2300, 500]
	magic["color"] = "#7fb8ff"
	magic["bright"] = 3.0
	magic["dim"] = 6.0
	magic["anim"] = {"type": "magic", "speed": 1.0, "intensity": 0.6}
	magic["name"] = I18n.t("Crystal")
	doc["lights"].append(magic)
	var candle := Model.light()
	candle["pos"] = [1250, 1500]
	candle["bright"] = 1.5
	candle["dim"] = 3.5
	candle["anim"] = {"type": "candle", "speed": 1.0, "intensity": 0.6}
	doc["lights"].append(candle)
	var cone := Model.light()
	cone["pos"] = [1250, 650]
	cone["angle"] = 70.0
	cone["rotation"] = 0.0
	cone["bright"] = 3.0
	cone["dim"] = 5.0
	cone["color"] = "#fff2c9"
	doc["lights"].append(cone)

	var fire := Model.sound(FIRE_ID)
	fire["pos"] = [350, 350]
	fire["radius"] = 6.0
	fire["name"] = I18n.t("Crackling fire")
	doc["sounds"].append(fire)

	_token(doc, "aria", I18n.t("Aria Stormblade"), "pc", [600, 650], "#4c9be8", {"enabled": true, "range": 0.0, "darkvision": 0.0})
	var dwarf := _token(doc, "borin", "Borin", "pc", [700, 750], "#e0a84a", {"enabled": true, "range": 0.0, "darkvision": 12.0})
	dwarf["light"] = {"bright": 2.0, "dim": 4.0, "color": "#ffd9a0", "anim": {"type": "torch", "speed": 1.0, "intensity": 0.4}}
	var ogre := _token(doc, "ogre", I18n.t("Ogre"), "monster", [2200, 850], "#b3423a", {"enabled": false})
	ogre["size"] = 2.0
	ogre["disposition"] = "hostile"
	ogre["hp"] = 41
	ogre["hp_max"] = 59
	ogre["conditions"] = ["Poisoned"]
	var gob := _token(doc, "goblin", "Goblin", "monster", [950, 1550], "#6f9a3a", {"enabled": false})
	gob["disposition"] = "hostile"
	gob["hp"] = 7
	gob["hp_max"] = 7
	var spy := _token(doc, "spy", I18n.t("Spy"), "npc", [450, 900], "#9a9a9a", {"enabled": false})
	spy["hidden"] = true
	spy["disposition"] = "neutral"

	var region := Model.region(I18n.t("Crystal hall"))
	region["points"] = [[1500, 300], [2600, 300], [2600, 1000], [1500, 1000]]
	doc["regions"].append(region)
	var note := Model.map_note(I18n.t("Trap!"))
	note["pos"] = [1350, 650]
	doc["notes"].append(note)
	var text := Model.drawing("text")
	text["points"] = [[330, 220]]
	text["text"] = I18n.t("Demo vault")
	text["font_size"] = 48
	text["gm_only"] = true
	doc["drawings"].append(text)
	var ell := Model.drawing("ellipse")
	ell["points"] = [[450, 1350], [750, 1600]]
	ell["stroke"] = "#c33b3b"
	ell["fill"] = "#c33b3b30"
	doc["drawings"].append(ell)
	return doc


static func _wall(doc: Dictionary, preset: String, pts: Array) -> Dictionary:
	var w := Model.wall(preset)
	w["points"] = pts
	doc["walls"].append(w)
	return w


## Demo tokens carry stable ids (TOKEN_ID_PREFIX + key: aria, borin, ogre, goblin, spy) — their
## names are created in the active language, so look them up by id, never by name.
static func _token(doc: Dictionary, key: String, name: String, kind: String, pos: Array, color: String, vision: Dictionary) -> Dictionary:
	var t := Model.token(name)
	t["id"] = TOKEN_ID_PREFIX + key
	t["kind"] = kind
	t["pos"] = pos
	t["color"] = color
	t["vision"] = Model.fill(vision, {"enabled": true, "range": 0.0, "darkvision": 0.0})
	doc["tokens"].append(t)
	return t


static func _register_assets() -> void:
	if MapAssets.exists(FLOOR_ID):
		return
	MapAssets.register_texture(FLOOR_ID, ImageTexture.create_from_image(_floor_image()))
	MapAssets.register_texture(CRATE_ID, ImageTexture.create_from_image(_crate_image()))
	var torch := Model.composite(I18n.t("Torch"))
	var l := Model.component("light")
	l["light"]["bright"] = 3.0
	l["light"]["dim"] = 6.0
	var fire := Model.component("particles")
	fire["particles"]["size"] = 0.3
	var sparks := Model.component("particles")
	sparks["particles"]["preset"] = "sparks"
	sparks["particles"]["amount"] = 8
	sparks["particles"]["size"] = 0.2
	torch["components"] = [l, fire, sparks]
	MapAssets.register_composite(TORCH_ID, torch)
	MapAssets.register_audio(FIRE_ID, _crackle())


# 1500 x 1000 stone floor (drawn at scale 2): rock outside, flagstones inside rooms and corridors
static func _floor_image() -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var tile := Image.create(100, 100, false, Image.FORMAT_RGB8)
	var rock := Image.create(100, 100, false, Image.FORMAT_RGB8)
	var noise := FastNoiseLite.new()
	noise.frequency = 0.06
	for y in 100:
		for x in 100:
			var n := noise.get_noise_2d(x, y) * 0.5 + 0.5
			var edge := minf(minf(x % 50, 49 - x % 50), minf(y % 50, 49 - y % 50))
			var v := 0.42 + 0.16 * n + rng.randf() * 0.04
			if edge < 2.0:
				v *= 0.55
			tile.set_pixel(x, y, Color(v * 1.02, v, v * 0.92))
			var r := 0.1 + 0.07 * n + rng.randf() * 0.02
			rock.set_pixel(x, y, Color(r, r, r * 1.1))
	var img := Image.create(1500, 1000, false, Image.FORMAT_RGB8)
	for y in 10:
		for x in 15:
			img.blit_rect(rock, Rect2i(0, 0, 100, 100), Vector2i(x * 100, y * 100))
	# floor rects in half-resolution px
	for r: Rect2i in [Rect2i(150, 150, 450, 350), Rect2i(750, 150, 550, 350), Rect2i(150, 600, 550, 300), Rect2i(600, 300, 150, 50), Rect2i(350, 500, 50, 100)]:
		var y2 := r.position.y
		while y2 < r.end.y:
			var x2 := r.position.x
			while x2 < r.end.x:
				var w := mini(100 - x2 % 100, r.end.x - x2)
				var h := mini(100 - y2 % 100, r.end.y - y2)
				img.blit_rect(tile, Rect2i(x2 % 100, y2 % 100, w, h), Vector2i(x2, y2))
				x2 += w
			y2 += mini(100 - y2 % 100, r.end.y - y2)
	img.generate_mipmaps()
	return img


static func _crate_image() -> Image:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color("#7a5230"))
	for i in 64:
		for t in 3:
			img.set_pixel(i, t, Color("#3d2815"))
			img.set_pixel(i, 63 - t, Color("#3d2815"))
			img.set_pixel(t, i, Color("#3d2815"))
			img.set_pixel(63 - t, i, Color("#3d2815"))
			img.set_pixel(i, clampi(i + t - 1, 0, 63), Color("#553a20"))
	img.generate_mipmaps()
	return img


# one second of soft crackling noise, looped
static func _crackle() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var n := 22050
	var data := PackedByteArray()
	data.resize(n)
	var low := 0.0
	var pop := 0.0
	for i in n:
		low = low * 0.9 + rng.randf_range(-1.0, 1.0) * 0.1
		if rng.randf() < 0.0012:
			pop = rng.randf_range(0.4, 1.0)
		pop *= 0.985
		var v := clampf(low * 0.9 + rng.randf_range(-1.0, 1.0) * pop * 0.5, -1.0, 1.0)
		data[i] = int(v * 100.0) & 0xff
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_8_BITS
	s.mix_rate = n
	s.data = data
	s.loop_mode = AudioStreamWAV.LOOP_FORWARD
	s.loop_end = n
	return s
