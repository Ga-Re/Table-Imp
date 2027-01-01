class_name MapToken
extends Node2D
## A token (Model.token()): image from the library or a colored disc with initials, sized in
## cells, disposition ring, name label, optional carried light, GM-only HP bar / conditions.
##
## Visibility: `hidden` tokens and tokens outside the players' current vision live on the GM
## layer (ghosted for the GM); everything else is on the shared layer.
##
## Token art (token art package): `asset_id` may be an ANIMATED picture (frames from Library.request_anim, swapped by
## MapView's animation clock through advance(), only when the frame index changes; frame 0 while animations are off).
## `art_crop` {x, y, zoom} (optional) shows the picture as a round crop of a portrait (CropDialog.uv_rect) with a ring
## in the disposition colour drawn ABOVE it by a child; it stays upright (the facing notch shows the rotation).
## Condition pictures (Conditions.def(key).art; its Compendium picture never shows here): one child per condition with a
## picture — "under" (aura behind the token), "over" (effect on top of the art), "badge" (small symbols in a row at the
## lower right edge, at most
## MAX_BADGES, then "+n"); opacity and size from the definition; players see a picture only when its `players` flag
## is set (visibility layer 1, else 2). Conditions without a picture keep the GM-only short-label pill.
##
## Node tree, bottom -> top:  [light, dv_light]  _under (behind the token's own drawing)  _sprite  _crop  _ring  _over
##                            _badges  _label  _gm  (_own_bar)  (_fx)
##
## With `life_fx` (Play) changes are shown as they happen: the hit point bar glides (HpMotion), the figure flashes, the
## number rises, condition symbols pop up and vanish (MapTokenFx, built at the first such moment).

## The art or a condition picture started / stopped animating (frames arrived later, art changed): MapView re-evaluates
## its animated set (no vision work).
signal anim_changed

const DISPOSITION_COLORS := {
	"friendly": Color("#4cc38a"), "neutral": Color("#f5c542"), "hostile": Color("#e5484d"),
}
## Longest side of animated token / condition frames in memory (the Library caps token and effect pictures at 384).
const ANIM_SIDE := 384
## Condition badges shown at the token's edge before "+n".
const MAX_BADGES := 4
## Side of a condition badge as a part of the token diameter (times the condition's size).
const BADGE_FRAC := 0.3
## Start of the badge row (left end of the first badge, on its centre line) as a part of the token RADIUS (x right,
## y down), and the gap between two badges as a part of the badge slot. See badge_rect().
const BADGE_ORIGIN := Vector2(0.45, 0.72)
const BADGE_GAP := 0.08
## Token keys that only change how a token LOOKS (MapView.update_token takes the light refresh path when nothing else
## changed: no vision, light or sound work).
const VISUAL_KEYS := ["conditions", "hp", "hp_max", "hp_temp", "ac", "asset_id", "art_crop", "art_own", "art_src", "color", "disposition", "name", "gm_note"]

var data: Dictionary = {}
var cell_px := 100.0
var light: MapLight
## Neutral shadow-casting light of a vision source in darkness (darkvision / own small radius),
## created by MapView.set_darkvision_light(); never counts as a light for the vision system.
var dv_light: MapLight
## Set by the vision system: can the players currently see this token?
var player_visible := true: set = set_player_visible
## Display options (set by MapView before setup).
var show_name := true
var show_hp := true
var show_conditions := true
## wave 10 (interact, D12): the token's fixed layer is hidden from the players (Play) — drawn semi-transparent for the
## GM like a hidden token (MapView sets it; the token is GM-only then, the TV does not draw it).
var layer_dim := false: set = set_layer_dim

## MapView: signature of the non-visual keys at the last full setup (see VISUAL_KEYS, layout_sig()).
var layout_key := 0
## Set by MapView before setup(): somebody is looking at the map, its pictures come first.
var urgent_art := false

var _asset := ""
var _art_key := ""                   # asset id + crop of the art shown
var _crop_data: Dictionary = {}      # normalized art_crop; {} = the whole picture (as before)
var _art_tex: Texture2D              # the still or the current animation frame ("" art -> null)
var _anim: AnimFrames                # held while shown (the Library never evicts frames in use)
var _anim_frame := -1
var _swaps := 0                      # animation texture swaps (tests: only when the frame index changes)
var _sprite: Sprite2D
var _crop: MapDrawNode
var _ring: MapDrawNode
var _under: Node2D
var _over: Node2D
var _badges: Node2D
var _label: MapDrawNode
var _gm: MapDrawNode
var _shown_rot := 0.0
var _cond_sig := ""
## Condition pictures: [{key, asset, placement, scale, opacity, players, overflow, node: Sprite2D, anim, frame}]
var _conds: Array[Dictionary] = []
var _more: Array[MapDrawNode] = []   # "+n" of the badge row (GM and / or players)
var _pills: Array[String] = []       # condition keys without a picture (GM pills)
var _cond_failed := {}               # review fix C: condition picture ids that did not load -> those keys are pills
var _cond_miss := {}                 # review fix C: id -> 1 still failed | 2 frames failed (animated: both must fail)

## Set by MapView before setup() (MapView.token_fx): hits, healing and conditions are shown as a movement.
var life_fx := false
var in_play := false                 # a map of Play: the players may see the bars of their own figures
var _fx: MapTokenFx
var _life := {}                      # what the token showed last: {id, hp, max, temp}
var _bar := {}                       # HpMotion record of the bar
var _own_bar: MapDrawNode            # the bar on the players' display (their own figures, setting HpMotion.TV_BARS)


func _init() -> void:
	_under = Node2D.new()
	_under.name = "CondUnder"
	_under.show_behind_parent = true      # auras go behind the disc / ring the token draws itself
	_under.use_parent_material = true
	add_child(_under)
	_sprite = Sprite2D.new()
	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_sprite.use_parent_material = true
	_sprite.visible = false
	add_child(_sprite)
	_crop = MapDrawNode.new()
	_crop.name = "Crop"
	_crop.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_crop.use_parent_material = true
	_crop.visible = false
	_crop.draw_fn = _draw_crop
	add_child(_crop)
	_ring = MapDrawNode.new()
	_ring.name = "Ring"
	_ring.use_parent_material = true
	_ring.visible = false
	_ring.draw_fn = _draw_ring
	add_child(_ring)
	_over = Node2D.new()
	_over.name = "CondOver"
	_over.use_parent_material = true
	add_child(_over)
	_badges = Node2D.new()
	_badges.name = "CondBadges"   # material: setup() (lit like the token's art; GM-only symbols are unshaded)
	add_child(_badges)
	_label = MapDrawNode.new()
	_label.material = MapView.unshaded_material()
	_label.draw_fn = _draw_label
	add_child(_label)
	_gm = MapDrawNode.new()
	_gm.material = MapView.unshaded_material()
	_gm.visibility_layer = 2
	_gm.draw_fn = _draw_gm
	add_child(_gm)


func setup(d: Dictionary, p_cell_px: float) -> void:
	data = d
	cell_px = p_cell_px
	position = Store.v2(d.get("pos", [0, 0]))
	layout_key = layout_sig(d)
	_sync_art()
	_fit_sprite()
	_sprite.rotation = deg_to_rad(get_rotation_deg())
	# the party's own tokens are always readable (never black in darkness); others are lit normally
	var k := str(d.get("kind", "pc"))
	material = MapView.unshaded_material() if (k == "pc" or k == "marker") else null
	# review fix C: badges the players see are lit like the token (a monster's symbols must not glow in the dark on the
	# TV); the party's are unshaded with it
	_badges.material = material
	# carried light
	var ld: Variant = d.get("light", {})
	var has_light := ld is Dictionary and not (ld as Dictionary).is_empty() and maxf(Store.f(ld.get("bright", 0.0)), Store.f(ld.get("dim", 0.0))) > 0.0
	if has_light:
		if light == null:
			light = MapLight.new()
			add_child(light)
			move_child(light, 0)
		var full: Dictionary = (ld as Dictionary).duplicate(true)
		full["id"] = "token:" + str(d.get("id", ""))
		var defaults := Model.light()
		defaults["bright"] = 0.0
		defaults["dim"] = 0.0
		light.setup(Model.fill(full, defaults), cell_px)
		light.rotation = deg_to_rad(get_rotation_deg())   # a carried cone (lantern) follows the facing
	elif light != null:
		light.queue_free()
		light = null
	_shown_rot = get_rotation_deg()
	_apply_visibility()
	_sync_conditions()
	_watch_life()
	_redraw_all()


## Light refresh after a change of VISUAL_KEYS only (conditions, HP, art, name, colour, disposition …): no light,
## position or visibility work. MapView.refresh_token_visuals() / update_token() pick it.
func refresh_visuals() -> void:
	_sync_art()
	_fit_sprite()
	_sync_conditions()
	_watch_life()
	_redraw_all()


## Re-read the condition definitions (ConditionStore changed). force: rebuild the picture nodes even when the set
## looks the same (a picture of the library changed).
func refresh_conditions(force: bool = false) -> void:
	if force:
		_cond_failed.clear()   # a picture changed: try the ones that failed again
		_cond_miss.clear()
	_sync_conditions(force)
	_gm.queue_redraw()


## Re-request the token image (the library asset changed).
func reload_asset() -> void:
	_asset = ""
	_art_key = ""
	_cond_failed.clear()
	_cond_miss.clear()
	setup(data, cell_px)


## Signature of the keys that matter beyond the look (position, size, vision, light, layer …): see VISUAL_KEYS.
static func layout_sig(d: Dictionary) -> int:
	var c := d.duplicate(false)
	for k: String in VISUAL_KEYS:
		c.erase(k)
	return c.hash()


## Does the token show `asset_id` (art or a condition picture)?
func uses_asset(asset_id: String) -> bool:
	return asset_id == _asset or uses_condition_asset(asset_id)


func uses_condition_asset(asset_id: String) -> bool:
	if _cond_failed.has(asset_id):
		return true
	for e in _conds:
		if str(e["asset"]) == asset_id:
			return true
	return false


func _redraw_all() -> void:
	queue_redraw()
	_label.queue_redraw()
	_gm.queue_redraw()
	_ring.queue_redraw()
	_crop.queue_redraw()
	if _own_bar != null:
		_own_bar.queue_redraw()


# ================================================================ hits, healing, conditions as a movement

## Compare the hit points with what was shown last: the bar glides, MapTokenFx shows the rest. A token that is new here
## (or stands for another figure now) starts at rest.
func _watch_life() -> void:
	var hp := Store.i(data.get("hp", 0))
	var mx := Store.i(data.get("hp_max", 0))
	var temp := Store.i(data.get("hp_temp", 0))
	var part := HpMotion.part_of(hp, mx)
	var same := life_fx and HpMotion.alive() and str(_life.get("id", "")) == str(data.get("id", "")) and not _life.is_empty()
	if same and is_inside_tree():
		_bar = HpMotion.moved(_bar, part, HpMotion.on(HpMotion.GM_BAR))
		if HpMotion.busy(_bar):
			fx().run_bar()
		if int(_life["max"]) == mx and mx > 0:
			var change := hp + temp - int(_life["hp"]) - int(_life["temp"])
			if change != 0:
				fx().struck(change, change > 0 and temp > int(_life["temp"]))
	else:
		_bar = HpMotion.rest(part)
	_life = {"id": str(data.get("id", "")), "hp": hp, "max": mx, "temp": temp}
	_sync_own_bar()


## The node of the momentary effects (built when the first one is needed).
func fx() -> MapTokenFx:
	if _fx == null:
		_fx = MapTokenFx.new(self)
		add_child(_fx)
	return _fx


func redraw_bars() -> void:
	_gm.queue_redraw()
	if _own_bar != null:
		_own_bar.queue_redraw()


## A switch of Settings -> Play -> Hits and conditions changed.
func refresh_life() -> void:
	_sync_own_bar()
	redraw_bars()


func _sync_own_bar() -> void:
	var want := in_play and MapTokenFx.is_own(data) and HpMotion.on(HpMotion.TV_BARS)
	if want and _own_bar == null:
		_own_bar = MapDrawNode.new()
		_own_bar.name = "OwnBar"
		_own_bar.material = MapView.unshaded_material()
		_own_bar.visibility_layer = MapView.LAYER_PLAYER
		_own_bar.draw_fn = func(ci: MapDrawNode) -> void: _draw_bar(ci, -get_radius_px() - cell_px * 0.1)
		add_child(_own_bar)
	if _own_bar != null:
		_own_bar.visible = want


## The hit point bar above the token; returns its height (0 = the figure has none).
func _draw_bar(ci: MapDrawNode, y: float) -> float:
	if Store.i(data.get("hp_max", 0)) <= 0:
		return 0.0
	var w := maxf(cell_px * 0.7, get_radius_px() * 1.6)
	var h := maxf(4.0, cell_px * 0.09)
	var box := Rect2(-w * 0.5, y - h, w, h)
	ci.draw_style_box(_pill(Color(0.05, 0.05, 0.07, 0.85), h * 0.5), box.grow(h * 0.18))
	HpMotion.draw(ci, box, _bar, bar_color(HpMotion.shown(_bar)), Color(0.05, 0.05, 0.07, 0.0), HpMotion.on(HpMotion.GM_TRAIL))
	return h


static func bar_color(part: float) -> Color:
	return Color("#46a758") if part > 0.5 else (Color("#f5a524") if part > 0.25 else Color("#e5484d"))


## The sprite when the whole picture is shown (null = a disc or a round crop).
func whole_sprite() -> Sprite2D:
	return _sprite if _sprite.visible and _sprite.texture != null else null


## Facing in degrees (0 = up / north, clockwise), as stored in data.rotation.
func get_rotation_deg() -> float:
	return Store.f(data.get("rotation", 0.0))


## Visual rotation only (tweens, drags): art + facing notch, name / bars stay upright.
func show_rotation(deg: float) -> void:
	_sprite.rotation = deg_to_rad(deg)
	_shown_rot = deg
	if light != null:
		light.rotation = deg_to_rad(deg)
	queue_redraw()
	_ring.queue_redraw()


## interact-fix (wave 10): live preview of a token corner-handle drag (editor + Play): the token scales by k, only the
## art mirrors (flip -1 per axis) — the name, initials and bars stay readable. show_pose(1.0, Vector2i.ONE) ends it.
func show_pose(k: float, flip: Vector2i = Vector2i.ONE) -> void:
	scale = Vector2(k, k)
	_fit_sprite()
	if flip.x < 0:
		_sprite.scale.x = -_sprite.scale.x
	if flip.y < 0:
		_sprite.scale.y = -_sprite.scale.y
	_crop.scale = Vector2(_crop.scale.x * float(signi(flip.x)), _crop.scale.y * float(signi(flip.y)))
	queue_redraw()


## Darkvision / self light (MapView). radius_cells <= 0 removes it.
func set_darkvision_light(radius_cells: float) -> void:
	if radius_cells <= 0.0:
		if dv_light != null:
			dv_light.queue_free()
			dv_light = null
		return
	if dv_light == null:
		dv_light = MapLight.new()
		dv_light.counts_for_vision = false
		add_child(dv_light)
		move_child(dv_light, 0)
	var d := Model.light()
	d["id"] = "darkvision:" + str(data.get("id", ""))
	d["bright"] = radius_cells * 0.6
	d["dim"] = radius_cells
	d["color"] = "#b4bccb"
	d["intensity"] = 0.55
	d["anim"] = {"type": "none", "speed": 1.0, "intensity": 0.0}
	dv_light.setup(d, cell_px)
	dv_light.set_forced_off(is_hidden())


# ================================================================ art (static, animated, round crop)

## Load the art when asset_id / art_crop changed (a changed crop alone keeps the loaded picture).
func _sync_art() -> void:
	var id := str(data.get("asset_id", ""))
	var cv: Variant = data.get("art_crop")
	var crop: Dictionary = CropDialog.normalize(cv) if cv is Dictionary and not id.is_empty() else {}
	var key := id + "|" + (str(crop) if not crop.is_empty() else "")
	if key == _art_key:
		return
	_art_key = key
	_crop_data = crop
	if id == _asset and (_art_tex != null or _anim != null):
		_show_tex(_art_tex)          # only the crop changed: same picture, other mode
		_update_crop_nodes()
		_fit_sprite()
		queue_redraw()
		return
	var was_anim := has_art_animation()
	_asset = id
	_anim = null
	_anim_frame = -1
	_art_tex = null
	_sprite.texture = null
	_sprite.visible = false
	_update_crop_nodes()
	if not id.is_empty():
		var frames: AnimFrames = null
		if MapAssets.is_animated(id):
			frames = MapAssets.request_anim(id, ANIM_SIDE, self, &"_on_anim")
		if frames != null:
			_use_anim(frames)
		else:
			MapAssets.request_texture(id, self, &"_on_texture", false, urgent_art)   # the still (frame 0) until the frames arrive
	if was_anim != has_art_animation():
		anim_changed.emit()


func _on_texture(tex: Texture2D, id: String) -> void:
	if id != _asset or tex == null or _anim != null:
		return
	_show_tex(tex)


## The frames of an animated art arrived (null: not animated after all — the still stays).
func _on_anim(frames: AnimFrames, id: String) -> void:
	if id != _asset or frames == null or frames.frame_count() == 0 or frames == _anim:
		return
	var was_anim := has_art_animation()
	_use_anim(frames)
	if was_anim != has_art_animation():
		anim_changed.emit()


func _use_anim(frames: AnimFrames) -> void:
	_anim = frames
	_anim_frame = -1
	_set_art_frame(0)


func _set_art_frame(i: int) -> void:
	if _anim == null or i == _anim_frame or i < 0 or i >= _anim.frame_count():
		return
	_anim_frame = i
	_swaps += 1
	_show_tex(_anim.textures[i])


## Show a still / frame: on the sprite (whole picture) or in the round crop. The token's own drawing (disc / ring) is
## redrawn only when the art appears or goes, never per animation frame.
func _show_tex(tex: Texture2D) -> void:
	var had := _art_tex != null
	_art_tex = tex
	if not _crop_data.is_empty():
		_sprite.texture = null
		_sprite.visible = false
		_crop.queue_redraw()
	else:
		var refit := _sprite.texture == null or tex == null or _sprite.texture.get_size() != tex.get_size()
		_sprite.texture = tex
		_sprite.visible = tex != null
		if refit:
			_fit_sprite()
	if had != (tex != null):
		_update_crop_nodes()
		queue_redraw()


func _update_crop_nodes() -> void:
	var on := not _crop_data.is_empty() and _art_tex != null
	_crop.visible = on
	_ring.visible = on
	if on:
		_crop.queue_redraw()
		_ring.queue_redraw()


func _fit_sprite() -> void:
	# wave 10 (assets): mirrored token art (name and bars are drawn separately and stay readable)
	var fx := -1.0 if bool(data.get("flip_h", false)) else 1.0
	var fy := -1.0 if bool(data.get("flip_v", false)) else 1.0
	_crop.scale = Vector2(fx, fy)
	if _sprite.texture == null:
		return
	var size := _sprite.texture.get_size()
	var k := get_diameter_px() / maxf(1.0, maxf(size.x, size.y))
	_sprite.scale = Vector2(k * fx, k * fy)


## The art is shown as a round crop of a portrait (art_crop set and the picture loaded).
func is_cropped() -> bool:
	return not _crop_data.is_empty()


## The texture shown now (the still or the current frame; null = disc with initials).
func art_texture() -> Texture2D:
	return _art_tex


## Index of the art's frame shown now (-1 = not animated).
func art_frame() -> int:
	return _anim_frame if _anim != null else -1


## Colour of the portrait-crop ring: the disposition; none / unknown = the neutral ring colour.
func frame_color() -> Color:
	return DISPOSITION_COLORS.get(str(data.get("disposition", "")), DISPOSITION_COLORS["neutral"])


func _draw_crop(ci: MapDrawNode) -> void:
	if _art_tex == null or _crop_data.is_empty():
		return
	var r := get_radius_px()
	CropDialog.draw_round(ci, _art_tex, _crop_data, Vector2.ZERO, r - maxf(2.0, r * 0.09) * 0.5, 48)


## Ring + facing notch over the round crop (the token's own drawing is below the art).
func _draw_ring(ci: MapDrawNode) -> void:
	var r := get_radius_px()
	var ring_w := maxf(2.0, r * 0.09)
	ci.draw_arc(Vector2.ZERO, r - ring_w * 0.5, 0.0, TAU, 48, frame_color(), ring_w, true)
	_draw_notch(ci, r, ring_w)


func _draw_notch(ci: CanvasItem, r: float, ring_w: float) -> void:
	var rot := deg_to_rad(_shown_rot)
	if absf(rot) > 0.001:
		var dir := Vector2(cos(rot - PI * 0.5), sin(rot - PI * 0.5))
		ci.draw_line(dir * (r - ring_w * 2.0), dir * r, Color.WHITE, ring_w, true)

# ================================================================ animation (MapView's clock)

## The art (or a condition picture) has more than one frame loaded.
func has_animation() -> bool:
	return has_art_animation() or _cond_animated()


func has_art_animation() -> bool:
	return _anim != null and _anim.frame_count() > 1


## MapView: animate this token now (it has frames and is shown).
func is_animated() -> bool:
	return has_animation() and is_visible_in_tree()


## Show the frames at time t (seconds of MapView's clock); textures change only when a frame index changes.
func advance(t: float) -> void:
	if has_art_animation():
		_set_art_frame(_anim.frame_at(t))
	for e in _conds:
		var f: AnimFrames = e["anim"]
		if f != null and f.frame_count() > 1:
			_set_cond_frame(e, f.frame_at(t))


## Animations off (quick bar): every animated picture shows its first frame.
func show_still() -> void:
	_set_art_frame(0)
	for e in _conds:
		if e["anim"] != null:
			_set_cond_frame(e, 0)

# ================================================================ condition pictures

## Rebuild the condition picture nodes when the set of pictures changed (or force), lay them out, collect the pills.
func _sync_conditions(force: bool = false) -> void:
	var want: Array[Dictionary] = []
	var pills: Array[String] = []
	var seen := {}
	var conds: Variant = data.get("conditions", [])
	if conds is Array:
		for c: Variant in conds:
			if c == null:
				continue
			var k := str(c).strip_edges()
			if k.is_empty():
				continue
			var d := MapAssets.condition_def(k)
			# a condition has two pictures, each optional: the effect (over the token or an aura below it) and the
			# symbol at its edge (its own picture, or the Compendium picture when the condition says so)
			var art: Dictionary = d["art"] if d.get("art") is Dictionary else {}
			var badge: Dictionary = d["badge"] if d.get("badge") is Dictionary else {}
			var place := str(art.get("placement", "over"))
			var layers: Array = [[str(art.get("asset_id", "")), place if place in ["over", "under"] else "over", art],
				[Conditions.badge_asset(d), "badge", badge]]
			# review fix C: no picture for an own condition the world hides or deleted, nor when its picture did not
			# load — the GM keeps the pill then; one pill per key
			var off := not bool(d.get("builtin", false)) and (bool(d.get("hidden", false)) or bool(d.get("removed", false)))
			var shown: Array = []
			for l: Array in layers:
				var aid := str(l[0])
				if not (aid.is_empty() or off or _cond_failed.has(aid) or not MapAssets.exists(aid)):
					shown.append(l)
			if shown.is_empty():
				if not pills.has(k):
					pills.append(k)
				continue
			var dk := str(d.get("key", k))
			if seen.has(dk):
				continue
			seen[dk] = true
			for l: Array in shown:
				var set_: Dictionary = l[2]
				want.append({
					"key": dk, "asset": str(l[0]), "placement": str(l[1]),
					"scale": clampf(Store.f(set_.get("scale", 1.0), 1.0), 0.25, 3.0),
					"opacity": clampf(Store.f(set_.get("opacity", 1.0), 1.0), 0.0, 1.0),
					"players": bool(d.get("players", true)),
				})
	var moving := life_fx and HpMotion.alive() and is_inside_tree() and str(_life.get("id", "")) == str(data.get("id", "")) and not _life.is_empty()
	if moving and pills != _pills:
		fx().pills_changed(_pills, pills)
	_pills = pills
	var sig := str(want)
	if force or sig != _cond_sig:
		_cond_sig = sig
		_build_conditions(want, moving)
	_layout_conditions()


func _build_conditions(want: Array[Dictionary], moving: bool = false) -> void:
	var was_anim := _cond_animated()
	var stay := {}
	for e in want:
		stay[_cond_id(e)] = true
	var before := {}                     # what was shown: a symbol that stays keeps its picture and moves over
	for e in _conds:
		var s: Sprite2D = e["node"]
		if s.visible and not bool(e["overflow"]):
			before[_cond_id(e)] = {"asset": e["asset"], "texture": s.texture, "pos": s.position}
			if moving and not stay.has(_cond_id(e)):
				fx().vanish(e)           # frees it when it is gone
				continue
		_free_node(s)
	for m in _more:
		_free_node(m)
	_conds.clear()
	_more.clear()
	# badges: the ones players see first, so the TV's row has no gaps; then at most MAX_BADGES, then "+n"
	var badges: Array[Dictionary] = []
	for e in want:
		if e["placement"] == "badge" and e["players"]:
			badges.append(e)
	for e in want:
		if e["placement"] == "badge" and not e["players"]:
			badges.append(e)
	var order: Array[Dictionary] = []
	for e in want:
		if e["placement"] != "badge":
			order.append(e)
	order.append_array(badges)
	var bi := 0
	for e in order:
		var s := Sprite2D.new()
		s.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		s.use_parent_material = true
		s.visibility_layer = MapView.LAYER_ALL if e["players"] else MapView.LAYER_GM
		if not e["players"] and e["placement"] == "badge":
			_gm_unshaded(s)   # review fix C: GM-only symbols stay readable in darkness (GM layer: no leak)
		s.self_modulate = Color(1, 1, 1, float(e["opacity"]))
		s.visible = false
		s.set_meta("condition", e["key"])
		e["node"] = s
		e["anim"] = null
		e["frame"] = -1
		e["overflow"] = false
		match str(e["placement"]):
			"under":
				_under.add_child(s)
			"badge":
				e["overflow"] = bi >= MAX_BADGES
				bi += 1
				_badges.add_child(s)
			_:
				_over.add_child(s)
		_conds.append(e)
		var old: Dictionary = before.get(_cond_id(e), {})
		if old.get("asset", "") == e["asset"] and old.get("texture") != null and not bool(e["overflow"]):
			s.texture = old["texture"]
			s.visible = true
		if moving:
			if old.is_empty():
				e["pop"] = true          # when its picture is there
			elif e["placement"] == "badge":
				e["slide"] = old["pos"]
	_add_more_labels(badges)
	for e in _conds:
		if bool(e["overflow"]):
			continue
		var aid := str(e["asset"])
		var frames: AnimFrames = null
		if MapAssets.is_animated(aid):
			frames = MapAssets.request_anim(aid, ANIM_SIDE, self, &"_on_cond_anim")
		if frames != null and frames.frame_count() > 0:
			_cond_use_anim(e, frames)
		else:
			MapAssets.request_texture(aid, self, &"_on_cond_texture", false, urgent_art)
	if was_anim != _cond_animated():
		anim_changed.emit()


## "+n" after MAX_BADGES badges: the GM counts all hidden ones, the players only the ones they would see. One label
## for everyone when both counts agree, else a GM-only and a players-only label.
func _add_more_labels(badges: Array[Dictionary]) -> void:
	var total := badges.size()
	if total <= MAX_BADGES:
		return
	var seen_by_players := 0
	for e in badges:
		if e["players"]:
			seen_by_players += 1
	var gm_more := total - MAX_BADGES
	var pl_more := maxi(0, seen_by_players - MAX_BADGES)
	if gm_more == pl_more:
		_more.append(_more_label(gm_more, MapView.LAYER_ALL))
		return
	_more.append(_more_label(gm_more, MapView.LAYER_GM))
	if pl_more > 0:
		_more.append(_more_label(pl_more, MapView.LAYER_PLAYER))


func _more_label(n: int, layer: int) -> MapDrawNode:
	var m := MapDrawNode.new()
	m.use_parent_material = true
	m.visibility_layer = layer
	if layer == MapView.LAYER_GM:
		_gm_unshaded(m)
	m.set_meta("count", n)
	m.draw_fn = _draw_more
	_badges.add_child(m)
	return m


## Review fix C: a GM-only part of the badge row keeps its own unshaded material.
static func _gm_unshaded(ci: CanvasItem) -> void:
	ci.use_parent_material = false
	ci.material = MapView.unshaded_material()


## The single source of the badge size and place (the map and the condition panel's preview): the rectangle of the
## FIRST badge of a token of `diameter` px for a condition of size `scale` (1 = 100 %), relative to the token centre.
## The next badge starts BADGE_GAP x slot to the right of it.
static func badge_rect(diameter: float, scale: float = 1.0) -> Rect2:
	var r := diameter * 0.5
	var b := diameter * BADGE_FRAC * scale
	return Rect2(r * BADGE_ORIGIN.x, r * BADGE_ORIGIN.y - b * 0.5, b, b)


func _draw_more(ci: MapDrawNode) -> void:
	var slot := get_diameter_px() * BADGE_FRAC
	var font := ThemeDB.fallback_font
	var fs := maxi(6, int(slot * 0.5))
	var text := "+%d" % int(ci.get_meta("count", 0))
	var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var h := slot * 0.72
	var box := Rect2(0.0, -h * 0.5, ts.x + fs * 0.6, h)
	ci.draw_style_box(_pill(Color(0.05, 0.05, 0.07, 0.8), h * 0.5), box)
	ci.draw_string(font, Vector2(fs * 0.3, font.get_ascent(fs) - (font.get_ascent(fs) + font.get_descent(fs)) * 0.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)


## Size and place the condition pictures: under / over centred (size x the token diameter), badges in a row from the
## lower right edge.
func _layout_conditions() -> void:
	var dia := get_diameter_px()
	var slot := dia * BADGE_FRAC
	var first := badge_rect(dia)
	var x := first.position.x
	var y := first.get_center().y
	for e in _conds:
		var s: Sprite2D = e["node"]
		var side := 1.0
		if s.texture != null:
			side = maxf(1.0, maxf(s.texture.get_width(), s.texture.get_height()))
		if e["placement"] == "badge":
			if bool(e["overflow"]):
				s.visible = false
				continue
			var b := badge_rect(dia, float(e["scale"])).size.x
			s.scale = Vector2.ONE * (b / side)
			s.position = Vector2(x + b * 0.5, y)
			x += b + slot * BADGE_GAP
		else:
			s.scale = Vector2.ONE * (dia * float(e["scale"]) / side)
			s.position = Vector2.ZERO
	for m in _more:
		m.position = Vector2(x, y)
		m.queue_redraw()
	if _fx != null:
		_fx.relayout()
	for e in _conds:
		if not (e["node"] as Sprite2D).visible:
			continue
		if e.has("pop"):
			e.erase("pop")
			fx().pop(e)
		elif e.has("slide"):
			var from: Vector2 = e["slide"]
			e.erase("slide")
			fx().slide(e, from)


static func _cond_id(e: Dictionary) -> String:
	return "%s|%s" % [e["key"], e["placement"]]


func _on_cond_texture(tex: Texture2D, id: String) -> void:
	if tex == null:
		_cond_missing(id, 1)
		return
	var hit := false
	for e in _conds:
		if str(e["asset"]) == id and e["anim"] == null and not bool(e["overflow"]):
			var s: Sprite2D = e["node"]
			s.texture = tex
			s.visible = true
			hit = true
	if hit:
		_layout_conditions()


func _on_cond_anim(frames: AnimFrames, id: String) -> void:
	if frames == null or frames.frame_count() == 0:
		_cond_missing(id, 2)   # the still (requested too) shows, or, if it fails as well, the pill comes back
		return
	var was_anim := _cond_animated()
	var hit := false
	for e in _conds:
		if str(e["asset"]) == id and e["anim"] != frames and not bool(e["overflow"]):
			_cond_use_anim(e, frames)
			hit = true
	if hit:
		_layout_conditions()
	if was_anim != _cond_animated():
		anim_changed.emit()


## Review fix C: the picture `id` did not load (file gone, damaged, not a picture): its conditions show as GM pills
## again (until the picture changes: reload_asset / refresh_conditions(true)). A condition whose frames did arrive keeps
## its picture.
func _cond_missing(id: String, what: int) -> void:
	var m := int(_cond_miss.get(id, 0)) | what
	_cond_miss[id] = m
	if MapAssets.is_animated(id) and m != 3:
		return   # an animated picture: its frames (or its still) may still come
	_cond_load_failed(id)


func _cond_load_failed(id: String) -> void:
	_cond_miss.erase(id)
	var lost := false
	for e in _conds:
		if str(e["asset"]) == id and e["anim"] == null:
			lost = true
	if not lost:
		return
	_cond_failed[id] = true
	_sync_conditions()
	_gm.queue_redraw()


func _cond_use_anim(e: Dictionary, frames: AnimFrames) -> void:
	e["anim"] = frames
	e["frame"] = -1
	_set_cond_frame(e, 0)
	(e["node"] as Sprite2D).visible = true


func _set_cond_frame(e: Dictionary, i: int) -> void:
	var f: AnimFrames = e["anim"]
	if f == null or i == int(e["frame"]) or i < 0 or i >= f.frame_count():
		return
	e["frame"] = i
	_swaps += 1
	(e["node"] as Sprite2D).texture = f.textures[i]


func _cond_animated() -> bool:
	for e in _conds:
		var f: AnimFrames = e["anim"]
		if f != null and f.frame_count() > 1:
			return true
	return false


## The condition picture nodes (tests, tools): [{key, placement, players, overflow, node}].
func condition_nodes() -> Array[Dictionary]:
	return _conds


## "+n" labels of the badge row (tests).
func badge_more_nodes() -> Array[MapDrawNode]:
	return _more


## Condition keys shown as GM pills (no picture) and their pill texts.
func pill_keys() -> Array[String]:
	return _pills


func pill_labels() -> Array[String]:
	var out: Array[String] = []
	for k in _pills:
		out.append(MapAssets.condition_short(k))
	return out


func _free_node(n: Node) -> void:
	if is_instance_valid(n):
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.queue_free()


func get_diameter_px() -> float:
	return maxf(0.1, Store.f(data.get("size", 1.0), 1.0)) * cell_px


func get_radius_px() -> float:
	return get_diameter_px() * 0.5


func is_hidden() -> bool:
	return bool(data.get("hidden", false))


## pc / marker tokens with vision enabled reveal fog.
func is_vision_source() -> bool:
	var k := str(data.get("kind", "pc"))
	if (k != "pc" and k != "marker") or is_hidden():
		return false
	var v: Variant = data.get("vision", {})
	return v is Dictionary and bool((v as Dictionary).get("enabled", true))


## pc / marker tokens are the listeners of positional sounds.
func is_listener() -> bool:
	var k := str(data.get("kind", "pc"))
	return (k == "pc" or k == "marker") and not is_hidden()


func contains(map_pos: Vector2) -> bool:
	return map_pos.distance_to(position) <= get_radius_px()


func set_layer_dim(on: bool) -> void:
	if layer_dim != on:
		layer_dim = on
		_apply_visibility()


func set_player_visible(on: bool) -> void:
	if player_visible != on:
		player_visible = on
		_apply_visibility()


func _apply_visibility() -> void:
	var hidden := is_hidden()
	var gm_only := hidden or not player_visible
	visibility_layer = 2 if gm_only else 1
	modulate = Color(1, 1, 1, MapView.GM_HIDDEN_ALPHA) if hidden or layer_dim else Color.WHITE
	if light != null:
		light.set_forced_off(hidden)
		# a light carried by a token the players cannot see must not glow on the TV (it would
		# show where an unseen monster is and how it moves); it still counts for vision, so a
		# torch-bearer stepping into the party's line of sight in the dark becomes visible
		light.set_render_off(not hidden and not player_visible)
	if dv_light != null:
		dv_light.set_forced_off(hidden)
	_gm.queue_redraw()


func initials() -> String:
	var out := ""
	for word in str(data.get("name", "")).split(" ", false):
		out += word.substr(0, 1).to_upper()
		if out.length() >= 2:
			break
	return out if not out.is_empty() else "?"


func _ring_color() -> Color:
	return DISPOSITION_COLORS.get(str(data.get("disposition", "friendly")), DISPOSITION_COLORS["neutral"])


func _draw() -> void:
	var r := get_radius_px()
	var ring_w := maxf(2.0, r * 0.09)
	var col := Store.color(data.get("color", "#e0a84a"), Color("#e0a84a"))
	if _art_tex != null and not _crop_data.is_empty():
		# round portrait crop: a dark backing for transparent portraits; ring + notch are drawn ABOVE it (_ring)
		draw_circle(Vector2.ZERO, r - ring_w * 0.5, Color(0.08, 0.08, 0.1))
		return
	if _art_tex == null:
		draw_circle(Vector2.ZERO, r - ring_w * 0.5, col.darkened(0.25))
		draw_circle(Vector2.ZERO, r * 0.78, col)
		var font := ThemeDB.fallback_font
		var fs := maxi(6, int(r * 0.8))
		var text := initials()
		var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var text_col := Color(0.08, 0.08, 0.1) if col.get_luminance() > 0.45 else Color(0.96, 0.96, 0.98)
		draw_string(font, Vector2(-ts.x * 0.5, font.get_ascent(fs) - (font.get_ascent(fs) + font.get_descent(fs)) * 0.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, text_col)
		if str(data.get("kind", "pc")) == "marker":
			draw_arc(Vector2.ZERO, r * 0.55, 0.0, TAU, 32, Color(text_col, 0.5), maxf(1.0, r * 0.05), true)
	draw_arc(Vector2.ZERO, r - ring_w * 0.5, 0.0, TAU, 48, _ring_color(), ring_w, true)
	_draw_notch(self, r, ring_w)   # facing notch


func _draw_label(ci: MapDrawNode) -> void:
	if not show_name:
		return
	var text := str(data.get("name", ""))
	if text.is_empty():
		return
	# players only read the names of their own characters; everything else is GM information
	var k := str(data.get("kind", "pc"))
	ci.visibility_layer = 1 if (k == "pc" or k == "marker") else 2
	var font := ThemeDB.fallback_font
	var fs := clampi(int(cell_px * 0.2), 9, 64)
	var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pos := Vector2(-ts.x * 0.5, get_radius_px() + fs * 0.25 + font.get_ascent(fs))
	var bg := Rect2(pos.x - fs * 0.35, pos.y - font.get_ascent(fs) - fs * 0.08, ts.x + fs * 0.7, ts.y + fs * 0.16)
	ci.draw_style_box(_pill(Color(0.05, 0.05, 0.07, 0.72), bg.size.y * 0.5), bg)
	ci.draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.96, 0.96, 0.98))


func _draw_gm(ci: MapDrawNode) -> void:
	var r := get_radius_px()
	var font := ThemeDB.fallback_font
	var y := -r - cell_px * 0.1
	if show_hp:
		var h := _draw_bar(ci, y)
		if h > 0.0:
			y -= h + cell_px * 0.06
	# token art package: pills only for conditions without a picture, labelled by the catalogue (translated / own name)
	var shown: Array[Dictionary] = []
	if show_conditions:
		if _fx != null:
			shown = _fx.pills_shown(_pills)
		else:
			for c in _pills:
				shown.append({"key": c, "size": 1.0})
	if not shown.is_empty():
		var fs := clampi(int(cell_px * 0.15), 8, 48)
		var more := maxi(0, shown.size() - 4)
		shown.resize(mini(4, shown.size()))
		if more > 0:
			shown.append({"key": "", "size": 1.0})
		var gap := fs * 0.3
		var total := -gap
		for p in shown:
			p["text"] = MapAssets.condition_short(str(p["key"])) if not str(p["key"]).is_empty() else "+%d" % more
			p["w"] = font.get_string_size(str(p["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + fs * 0.7
			total += (float(p["w"]) + gap) * minf(1.0, float(p["size"]))
		var x := -total * 0.5
		var ph := fs * 1.35
		for p in shown:
			var k := maxf(0.01, float(p["size"]))
			var w := float(p["w"])
			var a := minf(1.0, k * 1.4)
			var room := (w + gap) * minf(1.0, k)
			ci.draw_set_transform(Vector2(x + (room - gap) * 0.5, y - ph * 0.5), 0.0, Vector2(k, k))
			ci.draw_style_box(_pill(Color(Color("#7c3aed"), a), ph * 0.5), Rect2(-w * 0.5, -ph * 0.5, w, ph))
			ci.draw_string(font, Vector2(-w * 0.5 + fs * 0.35, (font.get_ascent(fs) - font.get_descent(fs)) * 0.5), str(p["text"]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, a))
			x += room
		ci.draw_set_transform(Vector2.ZERO)
	if is_hidden():
		var icon := UI.icon("eye-off", 16.0)
		if icon != null:
			var s := maxf(12.0, cell_px * 0.3)
			ci.draw_texture_rect(icon, Rect2(Vector2(r * 0.55, -r * 0.95) - Vector2(s, s) * 0.5, Vector2(s, s)), false)
	elif not player_visible:
		ci.draw_arc(Vector2.ZERO, r + maxf(2.0, r * 0.08), 0.0, TAU, 40, Color(0.6, 0.75, 1.0, 0.55), maxf(1.5, r * 0.05), true)
	# carried light that is not rendered for the players: show its reach to the GM only
	if light != null and light.is_render_off():
		var lr := light.get_radius_px()
		var lc := Store.color(light.data.get("color", "#ffb561"), Color("#ffb561"))
		ci.draw_circle(Vector2.ZERO, lr, Color(lc, 0.06))
		ci.draw_arc(Vector2.ZERO, lr, 0.0, TAU, 64, Color(lc, 0.45), maxf(1.5, cell_px * 0.025), true)


static func _pill(col: Color, radius: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(int(radius))
	sb.anti_aliasing = true
	return sb
