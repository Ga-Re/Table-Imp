class_name PlaySoundPanel
extends PlayPanel
## Dock tab "Sound": the GM's audio mixer (engine: PlayAudio). Always visible on top: what plays + "Fade all"
## (panic) + "Stop all". Animated sections: Music (deck + playlist), Ambience (any number of simultaneous
## layers), Soundboard (pads of the scene + global favourites, keys 1–9 while this tab is open),
## Map (positional emitters), Master, Library (search + drag source for pads / layers / playlist).
## Rebuilds are section-wise (signals of PlayAudio); volume drags never rebuild rows.

const FOLD_SETTING := "audio_folds"
## Pad grid columns adapt to the dock width: one column per PAD_MIN_W logical px (2..4).
const PAD_MIN_W := 130.0

var _audio: PlayAudio
var _now: Label
var _music_list: VBoxContainer
var _layer_list: VBoxContainer
var _pads_scene: GridContainer
var _pads_fav: GridContainer
var _pads_scene_empty: Label
var _pads_fav_empty: Label
var _lib: ItemList
var _lib_ids: PackedStringArray = []
var _search := ""
var _search_timer: Timer
var _meter_timer: Timer
var _meters: Dictionary = {}               # bus -> AudioMeter
var _refresh: Dictionary = {"static": [], "music": [], "layers": [], "pads": [], "mapsnd": []}  # section -> [Callable]
var _map_list: VBoxContainer               # mapprops: background sounds of the map
var _pads: Dictionary = {}                 # asset_id -> [AudioPad]
var _refresh_queued := false
var _dirty_sections: Dictionary = {}       # sections to rebuild once visible


func setup() -> void:
	_audio = Play.audio
	Play.scene_changed.connect(invalidate)
	Library.changed.connect(invalidate)
	_audio.changed.connect(_queue_refresh)
	_audio.layers_changed.connect(_section_changed.bind("layers"))
	_audio.pads_changed.connect(_section_changed.bind("pads"))
	_audio.playlist_changed.connect(_section_changed.bind("music"))
	_audio.map_sounds_changed.connect(_section_changed.bind("mapsnd"))   # mapprops
	_audio.board.fired.connect(_on_pad_fired)
	_meter_timer = Timer.new()
	_meter_timer.wait_time = 0.1
	_meter_timer.timeout.connect(_tick_meters)
	add_child(_meter_timer)
	_search_timer = Timer.new()
	_search_timer.one_shot = true
	_search_timer.wait_time = 0.2
	_search_timer.timeout.connect(_fill_library)
	add_child(_search_timer)

	# ---- always visible: now playing + panic
	_now = UI.label("", "Small")
	_now.clip_text = true
	_now.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_now.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_now.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var fade_all := UI.button(tr("Fade all"), "volume-x", func() -> void: _audio.panic(1.5), "", tr("Fade out music, ambience and pads (panic)"))
	var stop_all := UI.icon_button("circle-stop", tr("Stop all immediately"), func() -> void: _audio.panic(0.05), 16)
	add_child(UI.hbox([_now, fade_all, stop_all], 6))
	add_child(PlayWeatherOffer.new())       # package 2: the weather offer waits here (the tab shows a dot)

	var body := UI.vbox([], 10)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# right gutter so the vertical scrollbar never covers the rows
	var gutter := MarginContainer.new()
	gutter.add_theme_constant_override("margin_right", UI.s(10))
	gutter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gutter.add_child(body)
	var sc := UI.scroll(gutter)
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(sc)

	# ---- music
	var transport := _transport()
	var xfade := UI.spin(0, 10, 0.5, _audio.crossfade, func(v: float) -> void: _audio.set_crossfade(v), " s")
	xfade.tooltip_text = tr("Crossfade between tracks (also at a track's end)")
	_music_list = UI.vbox([], 2)
	_drop_target(_music_list, func(id: String) -> void:
		if not _audio.add_to_playlist(id):
			App.toast(tr("No scene running."), "info"))
	body.add_child(_fold("music", tr("Music"), UI.vbox([_strip(AudioBuses.MUSIC), transport, UI.form_row(tr("Crossfade"), xfade, 110), _music_list], 6)))

	# ---- ambience
	_layer_list = UI.vbox([], 6)
	_drop_target(_layer_list, func(id: String) -> void:
		if _audio.add_layer(id) < 0:
			App.toast(tr("No scene running."), "info"))
	var add_layer := UI.button(tr("Add layer …"), "plus", func() -> void:
		_pick(tr("Add an ambience layer"), func(id: String) -> void: _audio.add_layer(id)))
	var all_on := UI.icon_button("play", tr("Fade in all layers"), func() -> void: _audio.set_all_layers(true), 15)
	var all_off := UI.icon_button("square", tr("Fade out all layers"), func() -> void: _audio.set_all_layers(false), 15)
	var lfade := UI.spin(0, 10, 0.5, _audio.layer_fade, func(v: float) -> void: _audio.set_layer_fade(v), " s")
	lfade.tooltip_text = tr("Fade in / out time of the layers")
	lfade.custom_minimum_size.x = UI.s(80)
	add_layer.clip_text = true
	add_layer.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	add_layer.alignment = HORIZONTAL_ALIGNMENT_LEFT
	add_layer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_layer.tooltip_text = tr("Add layer …")
	var amb_tools := UI.hbox([add_layer, all_on, all_off, lfade], 4)
	body.add_child(_fold("ambience", tr("Ambience"), UI.vbox([_strip(AudioBuses.AMBIENCE), _layer_list, amb_tools], 6)))

	# ---- soundboard
	_pads_scene = _pad_grid(false)
	_pads_fav = _pad_grid(true)
	_pads_scene_empty = UI.muted(tr("Drop sounds here (or use “Add pad”). Pads belong to this scene."), true)
	_pads_fav_empty = UI.muted(tr("Favourites are available in every scene."), true)
	var add_pad := UI.button(tr("Add pad …"), "plus", func() -> void:
		_pick(tr("Add a pad to the scene"), func(id: String) -> void: _audio.add_pad(id, false)))
	var add_fav := UI.button(tr("Add favourite …"), "star", func() -> void:
		_pick(tr("Add a favourite pad"), func(id: String) -> void: _audio.add_pad(id, true)))
	var keys := UI.muted(tr("Keys 1–9 fire the first pads while this tab is open."), true)
	body.add_child(_fold("board", tr("Soundboard"), UI.vbox([
		_strip(AudioBuses.EFFECTS),
		UI.label(tr("SCENE"), "Small"), _pads_scene, _pads_scene_empty,
		UI.label(tr("FAVOURITES"), "Small"), _pads_fav, _pads_fav_empty,
		UI.flow([add_pad, add_fav], 6), keys], 6)))

	# ---- map emitters
	var map_sounds := UI.toggle(tr("Map sounds (positional)"), bool(App.get_setting("play_map_sounds", true)), func(on: bool) -> void: Play.set_map_sounds(on))
	map_sounds.tooltip_text = tr("Sounds placed on the map (e.g. torches), depending on the party's position")
	# mapprops: background sounds of the map (set in the map editor's "Map" tab), live volume / mute per entry
	_map_list = UI.vbox([], 6)
	body.add_child(_fold("map", tr("Map"), UI.vbox([_strip(AudioBuses.MAP), map_sounds, UI.label(tr("MAP SOUNDS (BACKGROUND)"), "Small"), _map_list], 6)))

	# ---- master
	body.add_child(_fold("master", tr("Master"), UI.vbox([_strip(AudioBuses.MASTER)], 6)))

	# ---- library
	_lib = ItemList.new()
	_lib.custom_minimum_size.y = UI.s(180)
	_lib.tooltip_text = tr("Double-click: play · right-click: more · drag onto pads, layers or the playlist")
	_lib.allow_rmb_select = true
	_lib.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_lib.item_activated.connect(func(i: int) -> void: Play.play_sound(_lib_ids[i]))
	_lib.item_clicked.connect(_on_lib_clicked)
	_lib.set_drag_forwarding(_lib_drag, Callable(), Callable())
	var search := UI.search_box(tr("Search sounds …"), func(t: String) -> void:
		_search = t
		_search_timer.start())
	body.add_child(_fold("library", tr("Library"), UI.vbox([search, _lib], 6)))


func rebuild() -> void:
	_rebuild_music()
	_rebuild_layers()
	_rebuild_map_sounds()
	_rebuild_pads()
	_fill_library()
	_dirty_sections.clear()
	_do_refresh()

# ================================================================ sections

func _fold(key: String, title: String, content: Control) -> Control:
	var states: Variant = App.get_setting(FOLD_SETTING, {})
	var open := bool((states as Dictionary).get(key, key != "library")) if states is Dictionary else key != "library"
	return UI.fold(title, content, open, func(on: bool) -> void:
		var d: Dictionary = {}
		var raw: Variant = App.get_setting(FOLD_SETTING, {})
		if raw is Dictionary:
			d = (raw as Dictionary).duplicate()
		d[key] = on
		App.set_setting(FOLD_SETTING, d))


## Channel strip: icon, volume slider, mute, meter.
func _strip(bus: StringName) -> Control:
	var vol := UI.slider(0, 1, 0.01, _audio.bus_volume(bus), func(v: float) -> void: _audio.set_bus_volume(bus, v))
	vol.tooltip_text = tr("%s volume") % AudioBuses.label(bus)
	var mute := UI.tool_button("volume-x", tr("Mute"), null, func(on: bool) -> void: _audio.set_bus_muted(bus, on))
	mute.icon = UI.icon("volume-x", 15)
	mute.set_pressed_no_signal(_audio.is_bus_muted(bus))
	var meter := AudioMeter.new()
	_meters[bus] = meter
	_refresh["static"].append(func() -> void:
		mute.set_pressed_no_signal(_audio.is_bus_muted(bus))
		vol.set_value_no_signal(_audio.bus_volume(bus)))
	var row := UI.hbox([UI.icon_rect(AudioBuses.icon_name(bus), 15, AppTheme.MUTED), vol, meter, mute], 6)
	row.tooltip_text = AudioBuses.label(bus)
	return row


func _transport() -> Control:
	var m := _audio.music
	var prev := UI.icon_button("skip-back", tr("Previous track"), func() -> void: _audio.music_prev(), 16)
	var play := UI.icon_button("play", tr("Play / pause"), func() -> void:
		if m.current().is_empty():
			var q := m.queue()
			if q.is_empty():
				App.toast(tr("The scene playlist has no music. Drop or add music tracks first."), "info")
			else:
				_audio.play_music(q[0])
		else:
			m.set_paused(not m.is_paused()), 16)
	var stop := UI.icon_button("square", tr("Stop (fade out)"), func() -> void: m.stop(), 16)
	var next := UI.icon_button("skip-forward", tr("Next track"), func() -> void: _audio.music_next(), 16)
	var shuffle := UI.tool_button("shuffle", tr("Shuffle"), null, func(on: bool) -> void: _audio.set_shuffle(on))
	shuffle.icon = UI.icon("shuffle", 15)
	var repeat := UI.button("", "repeat", func() -> void: _audio.cycle_repeat(), "Flat")
	var title := PlayPanel.title_label("")
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_refresh["static"].append(func() -> void:
		var id := m.current()
		title.text = _name(id) if not id.is_empty() else tr("No music playing")
		title.add_theme_color_override("font_color", AppTheme.ACCENT if m.is_playing() else (AppTheme.TEXT if not id.is_empty() else AppTheme.MUTED))
		play.icon = UI.icon("pause" if m.is_playing() else "play", 16)
		stop.disabled = id.is_empty()
		shuffle.set_pressed_no_signal(m.shuffle)
		repeat.icon = UI.icon("repeat", 15, AppTheme.MUTED if m.repeat == "off" else AppTheme.ACCENT)
		repeat.text = "1" if m.repeat == "one" else ""
		repeat.tooltip_text = tr(str(AudioMusic.REPEAT_LABELS[m.repeat])) + " · " + tr("click to change"))
	return UI.vbox([title, UI.hbox([prev, play, stop, next, UI.spacer(), shuffle, repeat], 2)], 2)


func _rebuild_music() -> void:
	_refresh["music"] = []
	UI.clear(_music_list)
	if not Play.is_running():
		_music_list.add_child(UI.muted(tr("No scene running."), true))
		return
	var ids := _audio.playlist_ids()
	if ids.is_empty():
		_music_list.add_child(UI.muted(tr("The scene playlist is empty. Drop sounds here or right-click a library sound."), true))
		return
	for i in ids.size():
		_music_list.add_child(_playlist_row(ids[i], i, ids.size()))


func _playlist_row(id: String, i: int, n: int) -> Control:
	var item: Dictionary = Library.get_item(id)
	var ch := PlayAudio.channel_for(item)
	var btn := UI.icon_button("play", "", Callable(), 14)
	btn.disabled = item.is_empty()
	btn.pressed.connect(func() -> void:
		if ch == "music":
			if _audio.music.current() == id and _audio.music.is_playing():
				_audio.music.stop()
			else:
				_audio.play_music(id)
		elif ch == "ambience":
			var li := _audio.find_layer(id)
			if li >= 0:
				_audio.set_layer_enabled(li, not _audio.layer(li).is_active())
			else:
				_audio.add_layer(id)
		else:
			_audio.play_sfx(id))
	var name := PlayPanel.title_label(str(item.get("name", tr("(missing)"))))
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var badge := UI.label(PlayAudio.channel_label(ch), "Small")
	var up := UI.icon_button("chevron-up", tr("Move up"), func() -> void: _audio.move_in_playlist(id, -1), 12)
	up.disabled = i == 0
	var down := UI.icon_button("chevron-down", tr("Move down"), func() -> void: _audio.move_in_playlist(id, 1), 12)
	down.disabled = i == n - 1
	var remove := UI.icon_button("x", tr("Remove from the playlist"), func() -> void: _audio.remove_from_playlist(id), 12)
	_refresh["music"].append(func() -> void:
		var on := false
		if ch == "music":
			on = _audio.music.current() == id and _audio.music.is_playing()
		elif ch == "ambience":
			var li := _audio.find_layer(id)
			on = li >= 0 and _audio.layer(li).is_active()
		btn.icon = UI.icon("square" if on else "play", 14)
		btn.tooltip_text = I18n.t("Stop##sound") if on else (tr("Add as ambience layer") if ch == "ambience" and _audio.find_layer(id) < 0 else I18n.t("Play##sound"))
		name.add_theme_color_override("font_color", AppTheme.ACCENT if on else AppTheme.TEXT))
	return UI.hbox([btn, name, badge, up, down, remove], 2)


func _rebuild_layers() -> void:
	_refresh["layers"] = []
	UI.clear(_layer_list)
	if not Play.is_running():
		_layer_list.add_child(UI.muted(tr("No scene running."), true))
		return
	if _audio.layer_count() == 0:
		_layer_list.add_child(UI.muted(tr("No ambience layers. Add rain, a tavern and a fire – they all play at the same time."), true))
		return
	for i in _audio.layer_count():
		_layer_list.add_child(_layer_row(i))


func _layer_row(i: int) -> Control:
	var l := _audio.layer(i)
	var on := UI.toggle("", l.is_active(), func(v: bool) -> void: _audio.set_layer_enabled(i, v))
	on.tooltip_text = tr("Layer on / off (fades)")
	var name := PlayPanel.title_label(_name(l.asset_id()))
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var rnd := UI.tool_button("dices", tr("Random: play once every few seconds instead of looping (thunder, howls)"), null, func(v: bool) -> void: _audio.set_layer_random(i, v))
	rnd.icon = UI.icon("dices", 15)
	rnd.set_pressed_no_signal(l.is_random())
	var up := UI.icon_button("chevron-up", tr("Move up"), func() -> void: _audio.move_layer(i, -1), 12)
	up.disabled = i == 0
	var remove := UI.icon_button("x", I18n.t("Remove layer##sound"), func() -> void: _audio.remove_layer(i), 12)
	var vol := UI.slider(0, 1, 0.01, l.volume(), func(v: float) -> void: _audio.set_layer_volume(i, v))
	vol.tooltip_text = tr("Layer volume")
	# random interval (animated fold)
	var iv := l.interval()
	var mn := UI.spin(AudioLayer.MIN_INTERVAL, 3600, 1, iv.x, func(v: float) -> void: _audio.set_layer_random(i, true, v, -1.0), " s")
	var mx := UI.spin(AudioLayer.MIN_INTERVAL, 3600, 1, iv.y, func(v: float) -> void: _audio.set_layer_random(i, true, -1.0, v), " s")
	mn.custom_minimum_size.x = UI.s(66)
	mx.custom_minimum_size.x = UI.s(66)
	var now := UI.icon_button("zap", tr("Play once now"), func() -> void: l.trigger_now(), 14)
	var next := UI.label("", "Small")
	next.tooltip_text = tr("Time until the next random play")
	next.mouse_filter = Control.MOUSE_FILTER_PASS
	next.clip_text = true
	next.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	next.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var rrow := UI.hbox([UI.label(tr("Every"), "Small"), mn, UI.label("–", "Small"), mx, now, next], 4)
	var fold := UI.collapsible(rrow, l.is_random())
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8.0, AppTheme.BORDER, 1.0, 8.0, 6.0))
	p.add_child(UI.vbox([UI.hbox([on, name, rnd, up, remove], 2), vol, fold], 2))
	var last := {"active": null}
	_refresh["layers"].append(func() -> void:
		if not is_instance_valid(l):
			return
		var t := l.time_to_next()
		next.text = tr("in %d s") % int(ceil(t)) if t > 0.0 else ""
		if last["active"] == l.is_active() and fold.is_expanded() == l.is_random():
			return
		last["active"] = l.is_active()
		on.set_pressed_no_signal(l.is_active())
		rnd.set_pressed_no_signal(l.is_random())
		if fold.is_expanded() != l.is_random():
			fold.expanded = l.is_random()
		name.add_theme_color_override("font_color", AppTheme.ACCENT if l.is_active() else AppTheme.TEXT))
	return p


func _pad_grid(favourite: bool) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 3
	g.resized.connect(func() -> void:
		var cols := clampi(int(g.size.x / UI.s(PAD_MIN_W)), 2, 4)
		if g.columns != cols:
			g.columns = cols)
	g.add_theme_constant_override("h_separation", UI.s(4))
	g.add_theme_constant_override("v_separation", UI.s(4))
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return g


func _rebuild_pads() -> void:
	_refresh["pads"] = []
	_pads.clear()
	UI.clear(_pads_scene)
	UI.clear(_pads_fav)
	var keys := _audio.all_pads()
	var scene := _audio.scene_pads()
	for i in scene.size():
		_pads_scene.add_child(_pad(scene[i], false, i, keys.find(scene[i]) + 1))
	var favs := _audio.favourites()
	for i in favs.size():
		var k := keys.find(favs[i]) + 1 if not scene.has(favs[i]) else 0
		_pads_fav.add_child(_pad(favs[i], true, i, k))
	_pads_scene_empty.text = tr("No scene running.") if not Play.is_running() else tr("Drop sounds here (or use “Add pad”). Pads belong to this scene.")
	_pads_scene_empty.visible = scene.is_empty()
	_pads_fav_empty.visible = favs.is_empty()
	_pads_scene.visible = not scene.is_empty()
	_pads_fav.visible = not favs.is_empty()
	# empty grids still accept drops through their hint labels
	_drop_target(_pads_scene_empty, func(id: String) -> void:
		if not _audio.add_pad(id, false):
			App.toast(tr("No scene running."), "info"))
	_drop_target(_pads_fav_empty, func(id: String) -> void: _audio.add_pad(id, true))
	_drop_target(_pads_scene, func(id: String) -> void: _audio.add_pad(id, false))
	_drop_target(_pads_fav, func(id: String) -> void: _audio.add_pad(id, true))


func _pad(id: String, favourite: bool, i: int, key: int) -> AudioPad:
	var pad := AudioPad.new(id, favourite, i, key if key <= 9 else 0)
	pad.pressed.connect(func() -> void: _audio.trigger_pad(id))
	pad.menu_requested.connect(_pad_menu)
	pad.dropped.connect(func(drop_id: String, fav: bool, at: int) -> void: _audio.add_pad(drop_id, fav, at))
	if not _pads.has(id):
		_pads[id] = []
	(_pads[id] as Array).append(pad)
	_refresh["pads"].append(func() -> void:
		if is_instance_valid(pad):
			pad.refresh(_audio.board.is_loop_on(id) or _audio.board.is_sounding(id)))
	return pad


func _pad_menu(pad: AudioPad) -> void:
	var id := pad.asset_id
	var loop := AudioBoard.pad_mode(id) == "loop"
	var items: Array = [
		[tr("Play as one-shot"), "zap", func() -> void: _audio.set_pad_mode(id, "oneshot")] if loop else [tr("Play as loop"), "repeat", func() -> void: _audio.set_pad_mode(id, "loop")],
		null,
	]
	if pad.favourite:
		items.append([tr("Add to this scene"), "plus", func() -> void: _audio.add_pad(id, false)])
		items.append([tr("Remove from favourites"), "x", func() -> void: _audio.remove_pad(id, true)])
	else:
		if not _audio.is_favourite(id):
			items.append([tr("Add to favourites"), "star", func() -> void: _audio.add_pad(id, true)])
		items.append([tr("Remove pad"), "x", func() -> void: _audio.remove_pad(id, false)])
	UI.context_menu(self, items)


func _on_pad_fired(id: String) -> void:
	for pad in _pads.get(id, []):
		if is_instance_valid(pad):
			(pad as AudioPad).flash()
	_queue_refresh()

# ================================================================ library

func _fill_library() -> void:
	if _lib == null:
		return
	_lib.clear()
	_lib_ids = PackedStringArray()
	var f := {"kind": "sound", "sort": "name", "limit": 300}
	if not _search.strip_edges().is_empty():
		f["text"] = _search.strip_edges()
	for it in Library.query(f):
		var ch := PlayAudio.channel_for(it)
		_lib.add_item(str(it.get("name", "")), UI.icon("music" if ch == "music" else ("audio-lines" if ch == "ambience" else "zap"), 14, AppTheme.MUTED))
		_lib_ids.append(str(it.get("id", "")))


func _on_lib_clicked(i: int, _pos: Vector2, button: int) -> void:
	if button != MOUSE_BUTTON_RIGHT:
		return
	var id := _lib_ids[i]
	UI.context_menu(self, [
		[I18n.t("Play##sound"), "play", func() -> void: Play.play_sound(id)],
		[tr("Play as music"), "music", func() -> void: _audio.play_music(id)],
		[tr("Play once"), "zap", func() -> void: _audio.play_sfx(id)],
		null,
		[tr("Add to the scene playlist"), "list-plus", func() -> void: _audio.add_to_playlist(id)],
		[tr("Add as ambience layer"), "audio-lines", func() -> void: _audio.add_layer(id)],
		[tr("Add pad to this scene"), "plus", func() -> void: _audio.add_pad(id, false)],
		[tr("Add to favourites"), "star", func() -> void: _audio.add_pad(id, true)],
	])


func _lib_drag(at: Vector2) -> Variant:
	var i := _lib.get_item_at_position(at, true)
	if i < 0 or i >= _lib_ids.size():
		return null
	var id := _lib_ids[i]
	var it: Dictionary = Library.get_item(id)
	DragCard.put(_lib, str(it.get("name", "")), "volume-2")
	return {"type": "library_item", "id": id, "ids": [id], "kind": "sound", "category": str(it.get("category", ""))}

# ================================================================ helpers

## Make a control accept sound drops (library items / pads); on_drop(asset_id).
func _drop_target(c: Control, on_drop: Callable) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_PASS if c is Container else Control.MOUSE_FILTER_STOP
	c.set_drag_forwarding(Callable(),
		func(_at: Vector2, data: Variant) -> bool: return AudioPad.drop_id(data) != "",
		func(_at: Vector2, data: Variant) -> void: on_drop.call(AudioPad.drop_id(data)))


func _pick(title: String, on_pick: Callable) -> void:
	if not Play.is_running():
		App.toast(tr("No scene running."), "info")
		return
	AssetPicker.pick(self, {"kind": "sound"}, func(item: Dictionary) -> void: on_pick.call(str(item.get("id", ""))), title)


func _name(id: String) -> String:
	return str(Library.get_item(id).get("name", tr("(missing)")))


func _section_changed(section: String) -> void:
	_dirty_sections[section] = true
	if not is_visible_in_tree():
		invalidate()
		return
	_queue_refresh()


func _queue_refresh() -> void:
	if _refresh_queued or _now == null or not is_visible_in_tree():
		return
	_refresh_queued = true
	_do_refresh.call_deferred()


## Light refresh: rebuild only sections whose structure changed, then update states in place.
func _do_refresh() -> void:
	_refresh_queued = false
	if _dirty_sections.has("music"):
		_rebuild_music()
	if _dirty_sections.has("layers"):
		_rebuild_layers()
	if _dirty_sections.has("pads"):
		_rebuild_pads()
	if _dirty_sections.has("mapsnd"):
		_rebuild_map_sounds()
	_dirty_sections.clear()
	for key: String in _refresh:
		for fn: Callable in _refresh[key]:
			if fn.is_valid():
				fn.call()
	_update_now()
	_start_meters()


func _update_now() -> void:
	var parts := PackedStringArray()
	if not _audio.music.current().is_empty():
		parts.append("♪ " + _name(_audio.music.current()))
	var n := 0
	for l in _audio.layers():
		if l.is_active():
			n += 1
	if n > 0:
		parts.append(tr("%d ambience layer(s)") % n)
	var loops := _audio.board.active_loops().size()
	if loops > 0:
		parts.append(tr("%d loop(s)") % loops)
	var ms := 0
	for m in _audio.map_sounds():
		if m.is_active():
			ms += 1
	if ms > 0:
		parts.append(tr("%d map sound(s)") % ms)
	_now.text = " · ".join(parts) if not parts.is_empty() else tr("Silence")
	_now.add_theme_color_override("font_color", AppTheme.ACCENT if not parts.is_empty() else AppTheme.MUTED)


func _start_meters() -> void:
	if _meter_timer != null and not _meter_timer.is_inside_tree():
		if is_inside_tree():
			_start_meters.call_deferred()      # the panel is just being moved: its children come into the tree after it
	elif _meter_timer != null and is_visible_in_tree() and _meter_timer.is_stopped() and not App.is_headless():
		_meter_timer.start()


## ~10 Hz while visible and something sounds: meters + "next in" labels; stops itself when silent.
func _tick_meters() -> void:
	if not is_visible_in_tree():
		_meter_timer.stop()
		return
	var any := false
	for bus: StringName in _meters:
		var m: AudioMeter = _meters[bus]
		m.level = _audio.bus_peak(bus)
		any = any or m.level > 0.0
	for fn: Callable in _refresh["layers"]:
		if fn.is_valid():
			fn.call()
	for fn: Callable in _refresh["pads"]:
		if fn.is_valid():
			fn.call()
	if not any and not _audio.is_anything_playing() and not (Play.has_map() and Play.get_view().audio_active):
		_meter_timer.stop()


func _on_visibility() -> void:
	super._on_visibility()
	if is_visible_in_tree():
		_start_meters()


## Keys 1–9 (also numpad) fire the first nine pads while this tab is open and no text field has focus.
func _unhandled_key_input(event: InputEvent) -> void:
	var e := event as InputEventKey
	if e == null or not e.pressed or e.echo or not is_visible_in_tree():
		return
	if e.meta_pressed or e.ctrl_pressed or e.alt_pressed or e.shift_pressed:
		return
	var f := get_viewport().gui_get_focus_owner()
	if f is LineEdit or f is TextEdit or f is SpinBox:
		return
	var n := 0
	if e.keycode >= KEY_1 and e.keycode <= KEY_9:
		n = e.keycode - KEY_1 + 1
	elif e.keycode >= KEY_KP_1 and e.keycode <= KEY_KP_9:
		n = e.keycode - KEY_KP_1 + 1
	if n == 0:
		return
	var id := _audio.pad_for_key(n)
	if id.is_empty():
		return
	_audio.trigger_pad(id)
	get_viewport().set_input_as_handled()

# ================================================================ map sounds (mapprops, wave 7)

func _rebuild_map_sounds() -> void:
	_refresh["mapsnd"] = []
	UI.clear(_map_list)
	if not Play.is_running():
		_map_list.add_child(UI.muted(tr("No scene running."), true))
		return
	if _audio.map_sound_count() == 0:
		var hint := UI.muted(tr("This map has no background sounds. Add them in the map editor: Map settings › Background sounds."), true) if Play.has_map() else UI.muted(tr("The scene has no map."), true)
		_map_list.add_child(hint)
		return
	for i in _audio.map_sound_count():
		_map_list.add_child(_map_sound_row(i))


## One map sound: on / off (fades), name, mute, live volume (the map document is not changed).
func _map_sound_row(i: int) -> Control:
	var ms := _audio.map_sound(i)
	var on := UI.toggle("", ms.is_active(), func(v: bool) -> void: _audio.set_map_sound_on(i, v))
	on.tooltip_text = tr("Map sound on / off (fades)")
	var name := PlayPanel.title_label(_name(ms.asset_id()))
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var badge := UI.icon_rect("dices" if ms.is_random() else ("repeat" if ms.is_loop() else "play"), 13, AppTheme.MUTED)
	badge.tooltip_text = tr("Random interval") if ms.is_random() else (tr("Loop") if ms.is_loop() else tr("Plays once"))
	badge.mouse_filter = Control.MOUSE_FILTER_PASS
	var mute := UI.tool_button("volume-x", tr("Mute"), null, func(v: bool) -> void: _audio.set_map_sound_muted(i, v))
	mute.icon = UI.icon("volume-x", 14)
	mute.set_pressed_no_signal(ms.is_muted())
	var vol := UI.slider(0, 1, 0.01, ms.mixer_volume(), func(v: float) -> void: _audio.set_map_sound_volume(i, v))
	vol.tooltip_text = tr("Volume of this map sound (this scene only)")
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8.0, AppTheme.BORDER, 1.0, 8.0, 6.0))
	p.add_child(UI.vbox([UI.hbox([on, name, badge, mute], 4), vol], 2))
	var last := {"active": null, "muted": null}
	_refresh["mapsnd"].append(func() -> void:
		if not is_instance_valid(ms):
			return
		if last["active"] == ms.is_active() and last["muted"] == ms.is_muted():
			return
		last["active"] = ms.is_active()
		last["muted"] = ms.is_muted()
		on.set_pressed_no_signal(ms.is_active())
		mute.set_pressed_no_signal(ms.is_muted())
		name.add_theme_color_override("font_color", AppTheme.MUTED if ms.is_muted() else (AppTheme.ACCENT if ms.is_active() else AppTheme.TEXT)))
	return p
