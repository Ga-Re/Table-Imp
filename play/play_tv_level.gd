class_name PlayTvLevel
extends Node
## playgap (wave 8): the player display keeps showing the PARTY's level live while the GM looks at another level
## ("peek"). Child of the `Play` autoload (`Play.tv_level`), driven by PlayLevels.
##
## Until wave 7 the GM view and the TV shared one map world, so a GM peek had to FREEZE the TV on its last picture.
## Now a second MapView (`view`) renders the TV's level for the player window only, while the peek lasts:
## * its document is built from the live map (Play.active_map()): the shared keys (size, layers, fog settings) and
##   the TV level's content BY REFERENCE (MapLevels.data_of) — tokens, walls, doors, lights, environment … are the
##   very dictionaries Play saves, so everything Play writes into that level (HP / conditions from the initiative,
##   tokens arriving by the stairs, the calendar's light) reaches the TV, and nothing has to be copied back;
## * fog / vision / lights / map sounds exist only for that level in this world: the GM's level never enters it
##   (no fog leak — pixel test tests/playgap_tv_pixel_shot.gd); its explored fog starts from the live MapView's mask of
##   that level (MapView.level_fog_snapshot) and goes back into it at the end of the peek and before every fog save
##   (MapView.set_level_fog), so the party's exploration during a peek is never lost;
## * the MapView is parked invisibly (its own GM picture is never rendered); only the player window's viewport draws
##   its world. Only the two needed levels render: the GM's level in the GM view, the party's level on the TV.
## Nothing exists while the TV shows the GM's level (no cost when idle).

signal changed

## MapView rendering the TV's level during a peek (null otherwise).
var view: MapView
## Level shown on the TV during a peek ("" otherwise).
var level_id := ""

var _doc: Dictionary = {}


func _play() -> Node:
	return get_parent()


func is_active() -> bool:
	return view != null and is_instance_valid(view)


## Build the TV's own MapView for `lid` of the live map. fog_snap: the level's explored fog (MapFog.snapshot()), {}
## = load the level's fog file. Returns false without a map / for an unknown level.
func start(lid: String, fog_snap: Dictionary = {}) -> bool:
	var p := _play()
	if p == null or not bool(p.call("has_map")):
		return false
	var live: Dictionary = p.call("active_map")
	if not MapLevels.has(live, lid):
		return false
	if is_active():
		stop(false)
	level_id = lid
	_doc = build_doc(live, lid)
	view = MapView.new()
	view.name = "TvLevelMap"
	view.visible = false
	view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var holder: Node = p.call("view_holder")
	holder.add_child(view)
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.token_fx = true
	view.wrap_item = p.call("shown_picture_item")   # fitplay-fix: a held picture scene keeps its held grid crossing
	view.set_map(_doc, false)
	# layersplay (wave 9): the scene items of the party's level + the scene-only layer switches (GM-only bands)
	var items: Variant = p.get("items")
	if items is PlayItems:
		(items as PlayItems).apply_to(view)
	var main: MapView = p.call("get_view")
	view.audio_active = main.audio_active if main != null else false
	# review fix C: the quick bar's animation switch holds for the TV's level view too (token art, condition pictures,
	# water, video)
	view.set_animations_enabled(main.animations_enabled if main != null else bool(App.get_setting("play_qb_anim", true)))
	GfxSettings.adopt(view, GfxSettings.ROLE_LEVEL)      # the shadow budget of Settings → Graphics & performance
	if not fog_snap.is_empty():
		view.fog.restore(fog_snap)             # the mask the GM view had in memory (newer than the file)
	else:
		var fog_base := str(p.call("fog_path"))
		if not fog_base.is_empty():
			# a level not visited in this session: its own file (MapLevels.level_file of the mirror's only level)
			view.fog.load_png(MapLevels.level_file(fog_base, lid), main.get_map_size() if main != null else Vector2.ZERO)
	view.vision_changed.connect(_on_vision_changed)
	changed.emit()
	return true


## The TV's own document: shared keys + the level's content by reference (see header).
static func build_doc(live: Dictionary, lid: String) -> Dictionary:
	var data := MapLevels.data_of(live, lid)
	var doc := {}
	for key in MapLevels.SHARED_KEYS:
		if live.has(key):
			doc[key] = live[key]
	for key in MapLevels.LEVEL_KEYS:
		if data.has(key):
			doc[key] = data[key]
	var src := MapLevels.find(live, lid)
	var entry := {"id": lid, "name": str(src.get("name", "")), "elevation": src.get("elevation", 0.0), "outdoor": bool(src.get("outdoor", true)), "data": {}}
	doc["levels"] = [entry]
	doc["active_level"] = lid
	return doc


## End the TV's own level. keep_fog: hand its explored fog back to the live MapView first. Returns the snapshot.
func stop(keep_fog: bool = true) -> Dictionary:
	var snap: Dictionary = {}
	if not is_active():
		view = null
		level_id = ""
		return snap
	var p := _play()
	if keep_fog:
		snap = view.fog.snapshot()
		sync_fog()
	var w: Variant = p.get("window") if p != null else null
	if w is PlayWindow and is_instance_valid(w) and (w as PlayWindow).view == view:
		(w as PlayWindow).detach()
	var v := view
	view = null
	level_id = ""
	_doc = {}
	if v.get_parent() != null:
		v.get_parent().remove_child(v)
	v.queue_free()
	changed.emit()
	return snap


## Hand the TV level's explored fog to the live MapView (before saving the fog files / at the end of a peek).
func sync_fog() -> void:
	if not is_active():
		return
	var p := _play()
	var main: MapView = p.call("get_view") if p != null else null
	if main == null:
		return
	var snap := view.fog.snapshot()
	if not snap.is_empty():
		main.set_level_fog(level_id, snap)


func _on_vision_changed() -> void:
	var p := _play()
	if p != null:
		p.call("mark_fog_dirty")

# ================================================================ changes Play makes to the TV's level

## A token dictionary of the TV's level changed (HP, conditions, hidden …) or arrived / left (stairs).
func token_changed(token_id: String) -> void:
	if not is_active():
		return
	if view.find_item("token", token_id).is_empty():
		view.remove_item("token", token_id)
	else:
		view.update_token(token_id)


## The live MapView moved a token between levels (MapView.token_level_changed).
func token_level_changed(token_id: String, from_level: String, to_level: String) -> void:
	if not is_active():
		return
	if to_level == level_id or from_level == level_id:
		token_changed(token_id)


## The TV level's environment dictionary changed (calendar light, Play's light controls).
func environment_changed() -> void:
	if is_active():
		view.update_environment()


## The shared fog settings (enabled / mode) changed.
func fog_settings_changed() -> void:
	if is_active():
		view.update_fog_settings()


## Positional map sounds master switch.
func set_audio_active(on: bool) -> void:
	if is_active():
		view.audio_active = on
