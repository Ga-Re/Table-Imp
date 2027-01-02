extends SeTool
## Music & sound (M) — the mood of the scene (scene.json, never the map: user decision 2 / package P2's note that
## overlay map_sounds are dropped): the scene music (scene.playlist, played one after another, "Start with the scene" =
## scene.music_autostart), the ambience layers (scene.ambience, Model.ambience_layer: on at the start, volume), the
## switch when combat starts (scene.combat_music, back to the scene music afterwards), the scene's own sound sources
## (placed with the asset tool) and the map's sound sources on / off at the start (a state of the map item). Every
## change is one undo step (SceneEditorView.edit_record / set_item_state). Sounds can be previewed here.
##
## Public (tests): add_track(id) -> bool, remove_track(i), move_track(i, dir), set_autostart(on), add_layer(id) -> bool,
## remove_layer(i), set_layer_enabled(i, on), set_layer_volume(i, v), set_combat_music(id), set_map_sound(id, on),
## place_sound_source() (the asset tool armed with a sound source), preview(id) / previewing.

var previewing := ""
var _player: AudioStreamPlayer
var _token := 0
var _vol_labels: Dictionary = {}


func panel_info() -> String:
	return I18n.t("Scene music, ambience and the switch when combat starts.")


func hint() -> String:
	return I18n.t("Music & sound – the mood of this scene · sound sources: click them on the map to switch them · Esc: done")


func chip() -> Dictionary:
	return {"title": I18n.t("Music & sound"), "text": I18n.t("Music and ambience of this scene · click a sound source: on / off at the start"), "color": AppTheme.ACCENT}


func deactivate() -> void:
	stop_preview()


## Doc edits (sound sources on / off): rebuild the panel (deferred).
func refresh_panel() -> void:
	se().rebuild_options.call_deferred()


static func _sound_name(id: String) -> String:
	return str(Library.get_item(id).get("name", id)) if not id.is_empty() else ""

# ================================================================ operations (one undo step each)

func add_track(sid: String) -> bool:
	if sid.is_empty() or (rec().get("playlist", []) as Array).has(sid):
		if not sid.is_empty():
			App.toast(I18n.tf("“%s” is already in the list.", [_sound_name(sid)]), "info")
		return false
	se().edit_record(I18n.t("Add music"), func(r: Dictionary) -> void:
		if not (r.get("playlist") is Array):
			r["playlist"] = []
		(r["playlist"] as Array).append(sid))
	return true


func remove_track(i: int) -> void:
	se().edit_record(I18n.t("Remove music"), func(r: Dictionary) -> void:
		var pl: Array = r.get("playlist", [])
		if i >= 0 and i < pl.size():
			pl.remove_at(i))


func move_track(i: int, dir: int) -> void:
	se().edit_record(I18n.t("Move music"), func(r: Dictionary) -> void:
		var pl: Array = r.get("playlist", [])
		var j := i + dir
		if i >= 0 and j >= 0 and i < pl.size() and j < pl.size():
			var v: Variant = pl[i]
			pl.remove_at(i)
			pl.insert(j, v))


func set_autostart(on: bool) -> void:
	se().set_record_value(I18n.t("Start the music with the scene"), "music_autostart", on)


func add_layer(sid: String) -> bool:
	if sid.is_empty():
		return false
	for l: Variant in rec().get("ambience", []):
		if l is Dictionary and str((l as Dictionary).get("asset_id", "")) == sid:
			App.toast(I18n.tf("“%s” is already an ambience layer.", [_sound_name(sid)]), "info")
			return false
	se().edit_record(I18n.t("Add ambience"), func(r: Dictionary) -> void:
		if not (r.get("ambience") is Array):
			r["ambience"] = []
		(r["ambience"] as Array).append(Model.ambience_layer(sid)))
	return true


func remove_layer(i: int) -> void:
	se().edit_record(I18n.t("Remove ambience"), func(r: Dictionary) -> void:
		var a: Array = r.get("ambience", [])
		if i >= 0 and i < a.size():
			a.remove_at(i))


func set_layer_enabled(i: int, on: bool) -> void:
	se().edit_record(I18n.t("Ambience on at the start"), func(r: Dictionary) -> void:
		var a: Array = r.get("ambience", [])
		if i >= 0 and i < a.size() and a[i] is Dictionary:
			(a[i] as Dictionary)["enabled"] = on)


## Volume 0..1 of an ambience layer (rapid slider steps merge into one step; the panel keeps the slider).
func set_layer_volume(i: int, v: float, quiet: bool = false) -> void:
	var fn := func(r: Dictionary) -> void:
		var a: Array = r.get("ambience", [])
		if i >= 0 and i < a.size() and a[i] is Dictionary:
			(a[i] as Dictionary)["volume"] = clampf(v, 0.0, 1.0)
	if quiet:
		se().edit_record_quiet(I18n.t("Ambience volume"), fn, "amb:vol:%d" % i)
	else:
		se().edit_record(I18n.t("Ambience volume"), fn, "amb:vol:%d" % i)


func set_combat_music(sid: String) -> void:
	se().set_record_value(I18n.t("Music when combat starts"), "combat_music", sid)


## A sound source of the MAP on / off at the start of this scene (its state).
func set_map_sound(sound_id: String, on: bool) -> bool:
	return se().set_item_state("sound", sound_id, "enabled", on)


## "Place a sound source": the asset tool with a sound source armed (a library sound first).
func place_sound_source() -> void:
	ed.set_tool("asset")
	var at := ed.get_tool("asset")
	if at != null and at.has_method("arm_sound"):
		at.call("arm_sound", "")

# ================================================================ preview

## Listen to a library sound (again = stop).
func preview(sid: String) -> void:
	if previewing == sid:
		stop_preview()
		return
	stop_preview()
	if sid.is_empty() or App.is_headless():
		return
	previewing = sid
	_token += 1
	var token := _token
	if _player == null or not is_instance_valid(_player):
		_player = AudioStreamPlayer.new()
		ed.add_child(_player)
		_player.finished.connect(func() -> void:
			previewing = ""
			se().rebuild_options.call_deferred())
	Library.request_audio(sid, func(stream: Variant) -> void:
		if token != _token or _player == null or not is_instance_valid(_player):
			return
		if not (stream is AudioStream):
			previewing = ""
			App.toast(I18n.t("The sound could not be loaded."), "warning")
			return
		_player.stream = stream
		_player.play())
	se().rebuild_options.call_deferred()


func stop_preview() -> void:
	_token += 1
	if _player != null and is_instance_valid(_player) and _player.playing:
		_player.stop()
	previewing = ""


## A click on a sound source of the map switches it on / off at the start (scene sound sources: select them).
func on_press(p: Vector2, _m: Dictionary) -> void:
	var hit := view.pick_first(p, ["sound"])
	if hit.is_empty():
		return
	var iid := str(hit["id"])
	if se().is_map_item("sound", iid):
		set_map_sound(iid, not bool(ed.find("sound", iid).get("enabled", true)))
	else:
		ed.select([hit])


func _play_button(sid: String) -> Button:
	var on := previewing == sid
	var b := UI.icon_button("square" if on else "play", I18n.t("Stop listening") if on else I18n.t("Listen##sound"), func() -> void: preview(sid), 14)
	b.name = "Listen_" + sid
	return b


func _pick(title: String, on_pick: Callable) -> void:
	AssetPicker.pick(ed, {"kind": "sound"}, func(item: Dictionary) -> void: on_pick.call(str(item.get("id", ""))), title)

# ================================================================ panel

func build_options(box: VBoxContainer) -> void:
	_vol_labels = {}
	# ---- scene music
	var pl: Array = rec().get("playlist", [])
	var add_m := UI.button(I18n.t("+ Music"), "", func() -> void: _pick(I18n.t("Choose music"), add_track), "Flat")
	add_m.name = "AddMusic"
	var s1 := section(box, I18n.t("Scene music"), str(pl.size()), [add_m])
	s1.name = "SceneMusic"
	if pl.is_empty():
		note(s1, I18n.t("No music yet – it plays one track after another with a crossfade."))
	for i in pl.size():
		var sid := str(pl[i])
		var up := UI.icon_button("arrow-up", I18n.t("Earlier"), func() -> void: move_track(i, -1), 14)
		up.disabled = i == 0
		var rm := UI.icon_button("x", I18n.t("Remove"), func() -> void: remove_track(i), 14)
		rm.name = "RemoveTrack_%d" % i
		var r := row(s1, "music", _sound_name(sid), "", [_play_button(sid), up, rm])
		r.name = "Track_%d" % i
	var auto := UI.check(I18n.t("Start with the scene"), bool(rec().get("music_autostart", false)), set_autostart)
	auto.name = "Autostart"
	auto.tooltip_text = I18n.t("On: the scene music starts when the scene is started in play. Off: you start it by hand.")
	s1.add_child(auto)
	# ---- ambience
	var amb: Array = rec().get("ambience", [])
	var add_a := UI.button(I18n.t("+ Ambience"), "", func() -> void: _pick(I18n.t("Choose an ambience sound"), add_layer), "Flat")
	add_a.name = "AddAmbience"
	var s2 := section(box, I18n.t("Ambience"), str(amb.size()), [add_a])
	s2.name = "Ambience"
	if amb.is_empty():
		note(s2, I18n.t("Layers that play at the same time: river, wind, a crowd …"))
	for i in amb.size():
		if not (amb[i] is Dictionary):
			continue
		var l: Dictionary = amb[i]
		var sid := str(l.get("asset_id", ""))
		var en := UI.check("", bool(l.get("enabled", true)), func(on: bool) -> void: set_layer_enabled(i, on))
		en.name = "LayerOn_%d" % i
		en.tooltip_text = I18n.t("On: plays from the start. Off: you switch it on in play.")
		var rm := UI.icon_button("x", I18n.t("Remove"), func() -> void: remove_layer(i), 14)
		rm.name = "RemoveLayer_%d" % i
		var r := row(s2, "volume-2", _sound_name(sid), I18n.t("on at the start") if bool(l.get("enabled", true)) else I18n.t("off at the start"), [en, _play_button(sid), rm])
		r.name = "Layer_%d" % i
		var pct := UI.label("%d %%" % roundi(Store.f(l.get("volume", 0.8), 0.8) * 100.0), "Small")
		pct.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		pct.custom_minimum_size.x = UI.s(40)
		_vol_labels[i] = pct
		var sl := UI.slider(0.0, 1.0, 0.01, Store.f(l.get("volume", 0.8), 0.8), func(v: float) -> void:
			pct.text = "%d %%" % roundi(v * 100.0)
			set_layer_volume(i, v, true))
		sl.name = "LayerVolume_%d" % i
		s2.add_child(UI.margin(UI.hbox([sl, pct], 6), 0, 24, 0))
	# ---- combat
	var cm := str(rec().get("combat_music", ""))
	var s3 := section(box, I18n.t("When combat starts"))
	s3.name = "CombatMusic"
	var items: Array = [[I18n.t("The music stays"), ""]]
	var flow := get_tool_flow()
	if flow != null:
		items.append_array(flow.call("sound_items", true, cm))
	var o := UI.option(items, cm, func(v: Variant) -> void: set_combat_music(str(v)))
	o.name = "CombatMusicPick"
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	o.clip_text = true
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pick := UI.icon_button("library", I18n.t("Choose from the library …"), func() -> void: _pick(I18n.t("Choose music"), set_combat_music), 15)
	s3.add_child(UI.hbox([o, pick] + ([_play_button(cm)] if not cm.is_empty() else []), 4))
	note(s3, I18n.tf("Switches to “%s”; after the combat back to the scene music.", [_sound_name(cm)]) if not cm.is_empty() else I18n.t("The music stays as it is."))
	# ---- sound sources
	var s4 := section(box, I18n.t("Sound sources"))
	s4.name = "SoundSources"
	var own := scene_items_of("sounds")
	var place := UI.button(I18n.t("Place a sound source"), "volume-2", place_sound_source, "Flat", I18n.t("A sound source only of this scene (assets tool)"))
	place.name = "PlaceSoundSource"
	s4.add_child(place)
	for e in own:
		var it: Dictionary = e["item"]
		var iid := str(it.get("id", ""))
		row(s4, "volume-2", EdInspector.title_of("sound", it), I18n.tf("scene asset · %s", [_sound_name(str(it.get("asset_id", "")))]),
			[UI.button(I18n.t("Show##map"), "", func() -> void: show_item("sound", iid), "Flat")])
	var map_s := items_of("sounds").filter(func(e: Dictionary) -> bool:
		return se().is_map_item("sound", str((e["item"] as Dictionary).get("id", "")), str(e["level"])) and str(e["level"]) == MapLevels.active_id(doc()))
	for e in map_s:
		var it: Dictionary = e["item"]
		var iid := str(it.get("id", ""))
		var seg := segmented([[I18n.t("On"), true], [I18n.t("Off"), false]], bool(it.get("enabled", true)), func(v: Variant) -> void: set_map_sound(iid, bool(v)), "MapSound_" + iid)
		seg.custom_minimum_size.x = UI.s(110)
		row(s4, "lock", EdInspector.title_of("sound", it), I18n.t("of the map · at the start"), [seg], COL_STATE)
	if own.is_empty() and map_s.is_empty():
		note(s4, I18n.t("No sound sources yet. They play where they stand on the map – the players hear them near."))
	note(box, I18n.t("Music and ambience belong to the scene: the map's own background sounds are set in the map editor."))


func get_tool_flow() -> EdTool:
	return ed.get_tool("flow")
