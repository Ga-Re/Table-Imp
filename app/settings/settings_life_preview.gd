class_name SettingsLifePreview
extends HBoxContainer
## Settings → Play → Hits and conditions: a figure of the players and an enemy that are hit, healed and poisoned again and
## again, once as the GM sees them and once as the players' display shows them. The same tokens as on the maps
## (MapToken), so every switch shows what it does at once.

const BEAT := 1.7
const CELL := 62.0
## Beat by beat: [figure, hit points, conditions]
const STORY := [[0, -9, []], [1, -5, []], [0, 0, ["poisoned"]], [0, 6, ["poisoned"]], [1, -4, []], [0, 0, []], [1, 9, []], [0, 3, []]]

const ROUND := "shader_type canvas_item;
uniform vec2 size = vec2(100.0);
uniform float radius = 10.0;
void fragment() {
	vec2 q = abs(UV * size - size * 0.5) - size * 0.5 + radius;
	COLOR.a *= 1.0 - smoothstep(-0.8, 0.8, length(max(q, 0.0)) - radius);
}"

var _sides: Array[Dictionary] = []           # {view, tokens: [MapToken, MapToken]}
var _docs: Array[Dictionary] = []
var _step := 0
var _clock := Timer.new()


func _init() -> void:
	add_theme_constant_override("separation", UI.s(12))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	_docs = [_figure("Mira", "pc", 24, "friendly", "#5b8dd9"), _figure(tr("Goblin"), "monster", 15, "hostile", "#7f9b4a")]
	_docs[1].merge(ArtPacks.token_of({"name_en": "Goblin", "type": "humanoid"}), true)
	_add_side(tr("What you see"), MapView.LAYER_ALL | MapView.LAYER_GM)
	_add_side(tr("What the players see"), MapView.LAYER_ALL | MapView.LAYER_PLAYER)
	_clock.wait_time = BEAT
	_clock.timeout.connect(beat)
	add_child(_clock)
	visibility_changed.connect(_run)
	App.setting_changed.connect(func(key: String) -> void:
		if key.begins_with("fx_"):
			for s in _sides:
				for t: MapToken in s["tokens"]:
					t.refresh_life())
	_run()


func _run() -> void:
	if is_visible_in_tree():
		_clock.start()
	else:
		_clock.stop()


func _figure(name: String, kind: String, hp: int, side: String, color: String) -> Dictionary:
	var d := Model.token(name)
	d.merge({"id": "demo_" + kind, "kind": kind, "hp": hp, "hp_max": hp, "disposition": side, "color": color, "conditions": []}, true)
	return d


func _add_side(title: String, mask: int) -> void:
	var view := SubViewport.new()
	view.world_2d = World2D.new()
	view.canvas_cull_mask = mask
	view.render_target_update_mode = SubViewport.UPDATE_WHEN_PARENT_VISIBLE
	var ground := TextureRect.new()
	ground.texture = SettingsArt.surface("terrain/grass")
	ground.stretch_mode = TextureRect.STRETCH_TILE
	ground.modulate = Color(0.62, 0.62, 0.62)
	ground.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.add_child(ground)
	var root := Node2D.new()
	view.add_child(root)
	var box := SubViewportContainer.new()
	box.stretch = true
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.custom_minimum_size = UI.sv(200, 172)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(view)
	var round := ShaderMaterial.new()            # round corners like the other pictures of the settings
	round.shader = Shader.new()
	round.shader.code = ROUND
	round.set_shader_parameter("radius", UI.s(10))
	box.material = round
	box.resized.connect(func() -> void:
		root.position = Vector2(box.size.x * 0.5, box.size.y * 0.64)
		round.set_shader_parameter("size", box.size))
	var tokens: Array[MapToken] = []
	for i in _docs.size():
		var t := MapToken.new()
		t.in_play = true
		t.life_fx = true
		root.add_child(t)
		_docs[i]["pos"] = [(float(i) - 0.5) * UI.s(CELL) * 1.35, 0.0]
		t.setup(_docs[i], UI.s(CELL))
		tokens.append(t)
	_sides.append({"view": view, "tokens": tokens})
	var l := UI.label(title, "Small")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var side := UI.vbox([box, l], 6)
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(side)


## The next thing that happens to one of the two.
func beat() -> void:
	var s: Array = STORY[_step % STORY.size()]
	_step += 1
	var d := _docs[int(s[0])]
	d["hp"] = clampi(int(d["hp"]) + int(s[1]), 1, int(d["hp_max"]))
	d["conditions"] = (s[2] as Array).duplicate()
	for side in _sides:
		(side["tokens"][int(s[0])] as MapToken).refresh_visuals()
