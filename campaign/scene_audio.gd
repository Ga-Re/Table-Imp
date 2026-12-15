class_name SceneAudioEditor
extends VBoxContainer
## "Music & ambience" tab of a scene: what the mixer in Play (PlayAudio) loads when the scene starts.
##   Music        scene.playlist   – music tracks, crossfaded one after another
##   Ambience     scene.ambience   – any number of layers playing AT THE SAME TIME (volume, on/off,
##                                   optional "random" = once every min..max seconds)
##   Soundboard   scene.soundboard – sounds on demand: pads in Play (keys 1–9), one-shot or loop
## Edits write into the scene document in place and are reported through `on_change(immediate)`;
## a scene that is running in Play picks them up live. Sounds can be previewed here (single sound,
## or the whole ambience mix); previews stop when the tab is left.

const SECTIONS := ["music", "ambience", "soundboard"]

var doc: Dictionary
var on_change: Callable                  # func(immediate: bool)

var _music_box: VBoxContainer
var _layer_box: VBoxContainer
var _pad_box: HFlowContainer
var _live: Control
var _mix_btn: Button
var _preview: AudioStreamPlayer
var _previewing := ""                    # asset id of the single-sound preview
var _preview_token := 0
var _mix: Array[AudioStreamPlayer] = []  # ambience mix preview, one player per enabled layer
var _mix_layers: Array = []              # the layer dictionaries the _mix players belong to
var _mix_token := 0
var _vol_labels: Dictionary = {}         # layer index -> Label


func setup(p_doc: Dictionary, p_on_change: Callable) -> SceneAudioEditor:
	doc = p_doc
	on_change = p_on_change
	for key in ["playlist", "ambience", "soundboard"]:
		if not (doc.get(key) is Array):
			doc[key] = []
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", UI.s(12))
	_preview = AudioStreamPlayer.new()
	_preview.finished.connect(func() -> void:
		_previewing = ""
		_later_refresh())
	add_child(_preview)

	_live = UI.panel(UI.hbox([UI.icon_rect("radio", 16, AppTheme.SUCCESS),
		UI.muted(tr("This scene is running in Play – changes take effect immediately."), true)], 8), "Inset")
	(_live.get_child(0) as HBoxContainer).get_child(1).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_live)

	_music_box = UI.vbox([], 4)
	var music := CampaignUi.card(tr("Music"), UI.vbox([
		UI.muted(tr("Played one after another with a crossfade."), true), _music_box], 8),
		[UI.button(tr("Add music"), "plus", _pick.bind("music"))], "music")
	_drop_target(music, "music")
	add_child(music)

	_layer_box = UI.vbox([], 8)
	_mix_btn = UI.button(tr("Preview mix"), "headphones", toggle_mix, "", tr("Listen to all enabled layers together"))
	_mix_btn.toggle_mode = true
	var layers := CampaignUi.card(tr("Ambience layers"), UI.vbox([
		UI.muted(tr("All enabled layers play at the same time when the scene starts – e.g. rain, fire and a tavern crowd."), true), _layer_box], 8),
		[_mix_btn, UI.button(tr("Add layer"), "plus", _pick.bind("ambience"))], "wind")
	_drop_target(layers, "ambience")
	add_child(layers)

	_pad_box = UI.flow([], 8)
	var pads := CampaignUi.card(tr("Soundboard"), UI.vbox([
		UI.muted(tr("Sounds on demand (door, thunder, scream). In Play they are pads – keys 1–9. Click a pad to listen, right-click for options."), true), _pad_box], 8),
		[UI.button(tr("Add pad"), "plus", _pick.bind("soundboard"))], "layout-grid")
	_drop_target(pads, "soundboard")
	add_child(pads)

	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			stop_audio())
	refresh()
	return self


## Number of sounds in all three sections (tab title / overview).
static func sound_count(scene: Dictionary) -> int:
	return (scene.get("playlist", []) as Array).size() + (scene.get("ambience", []) as Array).size() + (scene.get("soundboard", []) as Array).size()


## True if the scene uses the library item anywhere in its audio.
static func uses(scene: Dictionary, id: String) -> bool:
	if (scene.get("playlist", []) as Array).has(id) or (scene.get("soundboard", []) as Array).has(id):
		return true
	for l: Variant in scene.get("ambience", []):
		if l is Dictionary and str((l as Dictionary).get("asset_id", "")) == id:
			return true
	return false


## Rebuild all rows from the document.
func refresh() -> void:
	if not is_instance_valid(_music_box):
		return
	_live.visible = Play.is_running() and str(Play.active_scene().get("id", "")) == str(doc.get("id", ""))
	UI.clear(_music_box)
	_music_rows()
	UI.clear(_layer_box)
	_vol_labels.clear()
	_layer_rows()
	UI.clear(_pad_box)
	_pad_rows()
	_mix_btn.disabled = _enabled_layers().is_empty()
	if _mix_btn.disabled and not _mix.is_empty():
		_stop_mix()
	_mix_btn.set_pressed_no_signal(not _mix.is_empty())


func _later_refresh() -> void:
	if is_inside_tree():
		refresh.call_deferred()


func _changed(immediate: bool = true) -> void:
	if on_change.is_valid():
		on_change.call(immediate)

# ================================================================ adding

## section: "music" | "ambience" | "soundboard"
func _pick(section: String) -> void:
	var title: String = {"music": tr("Choose music"), "ambience": tr("Choose an ambience sound"), "soundboard": tr("Choose a sound for the soundboard")}[section]
	AssetPicker.pick(self, {"kind": "sound"}, func(item: Dictionary) -> void:
		add_sound(section, str(item.get("id", ""))), title)


## Add a library sound to a section. False if it is unknown or already there.
func add_sound(section: String, id: String) -> bool:
	if id.is_empty():
		return false
	var item := Library.get_item(id)
	var name := str(item.get("name", tr("Sound")))
	match section:
		"music":
			if (doc["playlist"] as Array).has(id):
				App.toast(tr("“%s” is already in the list.") % name, "info")
				return false
			(doc["playlist"] as Array).append(id)
		"ambience":
			for l: Variant in doc["ambience"]:
				if l is Dictionary and str((l as Dictionary).get("asset_id", "")) == id:
					App.toast(tr("“%s” is already an ambience layer.") % name, "info")
					return false
			(doc["ambience"] as Array).append(Model.ambience_layer(id))
		"soundboard":
			if (doc["soundboard"] as Array).has(id):
				App.toast(tr("“%s” is already on the soundboard.") % name, "info")
				return false
			(doc["soundboard"] as Array).append(id)
		_:
			return false
	_changed()
	_later_refresh()
	return true


## Move a playlist entry that is not music into another section (old scenes mixed everything).
func move_from_playlist(index: int, section: String) -> void:
	var list: Array = doc["playlist"]
	if index < 0 or index >= list.size():
		return
	var id := str(list[index])
	list.remove_at(index)
	if not add_sound(section, id):
		_changed()
		_later_refresh()


func _drop_target(c: Control, section: String) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_PASS
	c.set_drag_forwarding(Callable(),
		func(_at: Vector2, data: Variant) -> bool: return not drop_id(data).is_empty(),
		func(_at: Vector2, data: Variant) -> void: add_sound(section, drop_id(data)))


## Library sound id of a drag payload ({type: "library_item", kind: "sound"}), "" otherwise.
static func drop_id(data: Variant) -> String:
	if data is Dictionary and str((data as Dictionary).get("type", "")) == "library_item" and str((data as Dictionary).get("kind", "")) == "sound":
		return str((data as Dictionary).get("id", ""))
	return ""

# ================================================================ music

func _music_rows() -> void:
	var list: Array = doc["playlist"]
	if list.is_empty():
		_music_box.add_child(UI.muted(tr("No music yet. Add tracks from the library or drag sounds here."), true))
		return
	for n in list.size():
		var id := str(list[n])
		var item := Library.get_item(id)
		var row := _sound_row(id, item)
		if not item.is_empty() and PlayAudio.channel_for(item) != "music":
			var badge := CampaignUi.badge(tr("Not music"), AppTheme.WARNING)
			badge.tooltip_text = tr("This sound is not tagged as music in the library. Play uses it as an ambience layer or effect – move it there.")
			badge.mouse_filter = Control.MOUSE_FILTER_PASS
			row.add_child(badge)
			row.add_child(UI.icon_button("wind", tr("Move to the ambience layers"), move_from_playlist.bind(n, "ambience"), 15))
			row.add_child(UI.icon_button("layout-grid", tr("Move to the soundboard"), move_from_playlist.bind(n, "soundboard"), 15))
		row.add_child(CampaignUi.shift_buttons(n, list.size(), _shift.bind("playlist", n)))
		row.add_child(UI.icon_button("x", tr("Remove from the list"), _remove.bind("playlist", n), 15))
		_music_box.add_child(row)


## Icon, name, "category · duration", listen button.
func _sound_row(id: String, item: Dictionary) -> HBoxContainer:
	var playing := _previewing == id
	var name := UI.label(str(item.get("name", tr("Not found in the library"))))
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	CampaignUi.ellipsis(name)
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name.tooltip_text = name.text
	name.mouse_filter = Control.MOUSE_FILTER_PASS
	if item.is_empty():
		name.add_theme_color_override("font_color", AppTheme.FAINT)
	var row := UI.hbox([UI.icon_rect("audio-lines" if playing else "music", 16, AppTheme.ACCENT if playing else AppTheme.MUTED), name], 8)
	var meta := _meta_text(item)
	if not meta.is_empty():
		row.add_child(UI.muted(meta))
	var play := UI.icon_button("circle-stop" if playing else "play", tr("Stop") if playing else I18n.t("Listen##preview sound"), toggle_preview.bind(id), 16)
	play.disabled = item.is_empty()
	row.add_child(play)
	return row


static func _meta_text(item: Dictionary) -> String:
	var parts: Array = []
	var cat := str(item.get("category", ""))
	if not cat.is_empty():
		parts.append(I18n.t(str(SceneDetailPanel.SOUND_CATEGORY_LABELS[cat])) if SceneDetailPanel.SOUND_CATEGORY_LABELS.has(cat) else cat)
	var meta: Variant = item.get("meta", {})
	var dur := Store.f((meta as Dictionary).get("duration", 0.0)) if meta is Dictionary else 0.0
	if dur > 0.0:
		parts.append("%d:%02d" % [int(dur) / 60, int(dur) % 60])
	return " · ".join(PackedStringArray(parts))


func _shift(delta: int, key: String, index: int) -> void:
	if CampaignOps.shift_item(doc[key], index, delta):
		_changed()
		_later_refresh()


func _remove(key: String, index: int) -> void:
	var list: Array = doc[key]
	if index < 0 or index >= list.size():
		return
	var id := str(list[index]) if not (list[index] is Dictionary) else str((list[index] as Dictionary).get("asset_id", ""))
	if _previewing == id:
		_stop_preview()
	list.remove_at(index)
	if key == "ambience" and not _mix.is_empty():
		_start_mix()
	_changed()
	_later_refresh()

# ================================================================ ambience layers

func _layer_rows() -> void:
	var list: Array = doc["ambience"]
	if list.is_empty():
		_layer_box.add_child(UI.muted(tr("No ambience layers yet. Add as many as you like – they all play together."), true))
		return
	for n in list.size():
		var layer: Variant = list[n]
		if not (layer is Dictionary):
			continue
		Model.fill(layer, Model.ambience_layer())
		_layer_box.add_child(_layer_row(layer, n, list.size()))


func _layer_row(layer: Dictionary, index: int, count: int) -> Control:
	var id := str(layer["asset_id"])
	var item := Library.get_item(id)
	var head := _sound_row(id, item)
	# checkbox-fix (wave 12, N9): a plain setting → the app's box (green circles = checklists only)
	var on := UI.check("", bool(layer["enabled"]), func(v: bool) -> void:
		set_layer_enabled(index, v))
	on.tooltip_text = tr("On: starts with the scene. Off: stays silent until you switch it on in Play.")
	head.add_child(on)
	head.move_child(on, 0)
	var random := CampaignUi.chip(tr("Random"), bool(layer["random"]), func(v: bool) -> void:
		set_layer_random(index, v))
	random.tooltip_text = tr("Instead of looping, play the sound once every few seconds (thunder, distant howls)")
	head.add_child(random)
	head.add_child(CampaignUi.shift_buttons(index, count, _shift.bind("ambience", index)))
	head.add_child(UI.icon_button("x", tr("Remove layer"), _remove.bind("ambience", index), 15))

	var pct := UI.muted("%d %%" % roundi(Store.f(layer["volume"]) * 100.0))
	pct.custom_minimum_size.x = UI.s(44)
	pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_vol_labels[index] = pct
	var slider := UI.slider(0.0, 1.0, 0.01, Store.f(layer["volume"]), func(v: float) -> void:
		set_layer_volume(index, v, false))
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.tooltip_text = tr("Volume of this layer")
	slider.drag_ended.connect(func(_changed_value: bool) -> void: _changed())
	var vol := UI.hbox([UI.icon_rect("volume-2", 15, AppTheme.MUTED), slider, pct], 8)

	var lo := UI.spin(2, 600, 1, Store.f(layer["interval_min"]), func(v: float) -> void:
		set_layer_interval(index, v, -1.0), " s")
	var hi := UI.spin(2, 600, 1, Store.f(layer["interval_max"]), func(v: float) -> void:
		set_layer_interval(index, -1.0, v), " s")
	var every := UI.muted(tr("Every"))
	var interval := UI.flow([every, lo, UI.muted("–"), hi], 6)
	interval.tooltip_text = tr("Random pause between two plays")
	var fold := UI.collapsible(UI.margin(interval, 0, 0, 2), bool(layer["random"]))
	fold.name = "RandomRow"
	var box := UI.vbox([head, vol, fold], 4)
	if not bool(layer["enabled"]):
		box.modulate.a = 0.6
	var p := UI.panel(box, "Inset")
	p.set_meta("layer_index", index)
	return p


func set_layer_enabled(index: int, on: bool) -> void:
	var l := _layer(index)
	if l.is_empty():
		return
	l["enabled"] = on
	_changed()
	if not _mix.is_empty():
		_start_mix()
	_later_refresh()


func set_layer_volume(index: int, v: float, immediate: bool = true) -> void:
	var l := _layer(index)
	if l.is_empty():
		return
	l["volume"] = clampf(v, 0.0, 1.0)
	var pct: Variant = _vol_labels.get(index)
	if is_instance_valid(pct):
		(pct as Label).text = "%d %%" % roundi(float(l["volume"]) * 100.0)
	for n in _mix_layers.size():
		if is_same(_mix_layers[n], l) and n < _mix.size() and is_instance_valid(_mix[n]):
			_mix[n].volume_db = linear_to_db(maxf(float(l["volume"]), 0.0001))
	_changed(immediate)


func set_layer_random(index: int, on: bool) -> void:
	var l := _layer(index)
	if l.is_empty():
		return
	l["random"] = on
	_changed()
	# animate the interval row instead of rebuilding
	for c in _layer_box.get_children():
		if int(c.get_meta("layer_index", -1)) == index:
			var fold := c.find_child("RandomRow", true, false) as Collapsible
			if fold != null:
				fold.expanded = on
			return


func set_layer_interval(index: int, lo: float, hi: float) -> void:
	var l := _layer(index)
	if l.is_empty():
		return
	if lo >= 0.0:
		l["interval_min"] = lo
		if float(l["interval_max"]) < lo:
			l["interval_max"] = lo
	if hi >= 0.0:
		l["interval_max"] = hi
		if float(l["interval_min"]) > hi:
			l["interval_min"] = hi
	_changed(false)


func _layer(index: int) -> Dictionary:
	var list: Array = doc["ambience"]
	if index < 0 or index >= list.size() or not (list[index] is Dictionary):
		return {}
	return list[index]


func _enabled_layers() -> Array:
	var out: Array = []
	for l: Variant in doc["ambience"]:
		if l is Dictionary and bool((l as Dictionary).get("enabled", true)) and not str((l as Dictionary).get("asset_id", "")).is_empty():
			out.append(l)
	return out

# ================================================================ soundboard

func _pad_rows() -> void:
	var list: Array = doc["soundboard"]
	if list.is_empty():
		_pad_box.add_child(UI.muted(tr("No pads yet."), true))
		return
	for n in list.size():
		_pad_box.add_child(_pad(str(list[n]), n))


func _pad(id: String, index: int) -> Control:
	var item := Library.get_item(id)
	var loop := AudioBoard.pad_mode(id) == "loop"
	var playing := _previewing == id
	var b := Button.new()
	b.text = str(item.get("name", tr("Not found in the library")))
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.icon = UI.icon("circle-stop" if playing else ("repeat" if loop else "zap"), 16, AppTheme.ACCENT if playing else AppTheme.MUTED)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.custom_minimum_size = UI.sv(168, 44)
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var key := tr("key %d") % (index + 1) if index < 9 else ""
	b.tooltip_text = "%s\n%s%s" % [b.text, tr("Loop (on / off)") if loop else tr("One-shot"), (" · " + key) if not key.is_empty() else ""]
	b.disabled = item.is_empty()
	b.pressed.connect(toggle_preview.bind(id))
	b.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			UI.context_menu(self, pad_menu(index)))
	var num := UI.label(str(index + 1) if index < 9 else "", "Small")
	num.add_theme_color_override("font_color", AppTheme.FAINT)
	num.mouse_filter = Control.MOUSE_FILTER_IGNORE
	num.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	num.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	b.add_child(num)
	num.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	num.offset_right = -UI.s(6)
	num.offset_top = UI.s(1)
	return b


## Context menu of a pad (exposed for tests).
func pad_menu(index: int) -> Array:
	var list: Array = doc["soundboard"]
	if index < 0 or index >= list.size():
		return []
	var id := str(list[index])
	var loop := AudioBoard.pad_mode(id) == "loop"
	var items: Array = [
		[I18n.t("Listen##preview sound"), "play", toggle_preview.bind(id)],
		[tr("Play as one-shot") if loop else tr("Play as loop (on / off)"), "zap" if loop else "repeat", set_pad_mode.bind(id, "oneshot" if loop else "loop")],
		null,
	]
	if index > 0:
		items.append([tr("Move left"), "arrow-left", _shift.bind(-1, "soundboard", index)])
	if index < list.size() - 1:
		items.append([tr("Move right"), "arrow-right", _shift.bind(1, "soundboard", index)])
	items.append([tr("Remove pad"), "trash-2", _remove.bind("soundboard", index)])
	return items


## The one-shot / loop mode is global per sound (same as the pads in Play).
func set_pad_mode(id: String, mode: String) -> void:
	AudioBoard.set_pad_mode(id, mode)
	_later_refresh()

# ================================================================ preview

## Listen to one sound (stops the previous one); again = stop.
func toggle_preview(id: String) -> void:
	if _previewing == id:
		_stop_preview()
		return
	_stop_preview()
	_previewing = id
	_preview_token += 1
	var token := _preview_token
	Library.request_audio(id, func(stream: Variant) -> void:
		if token != _preview_token or not is_instance_valid(_preview):
			return
		if not (stream is AudioStream):
			_previewing = ""
			App.toast(tr("The sound could not be loaded."), "warning")
			_later_refresh()
			return
		_preview.stream = stream
		_preview.play())
	_later_refresh()


func is_previewing() -> String:
	return _previewing


func _stop_preview() -> void:
	_preview_token += 1
	if is_instance_valid(_preview) and _preview.playing:
		_preview.stop()
	if not _previewing.is_empty():
		_previewing = ""
		_later_refresh()


## Play / stop all enabled ambience layers together at their volumes.
func toggle_mix() -> void:
	if _mix.is_empty():
		_start_mix()
	else:
		_stop_mix()
	if is_instance_valid(_mix_btn):
		_mix_btn.set_pressed_no_signal(not _mix.is_empty())


func is_mixing() -> bool:
	return not _mix.is_empty()


func _start_mix() -> void:
	_stop_mix()
	var layers := _enabled_layers()
	if layers.is_empty():
		return
	_mix_token += 1
	var token := _mix_token
	for l: Dictionary in layers:
		var p := AudioStreamPlayer.new()
		p.volume_db = linear_to_db(maxf(float(l.get("volume", 0.8)), 0.0001))
		add_child(p)
		_mix.append(p)
		_mix_layers.append(l)
		var looping := not bool(l.get("random", false))
		if looping:
			p.finished.connect(p.play)
		Library.request_audio(str(l["asset_id"]), func(stream: Variant) -> void:
			if token != _mix_token or not is_instance_valid(p) or not (stream is AudioStream):
				return
			p.stream = stream
			p.play())


func _stop_mix() -> void:
	_mix_token += 1
	for p in _mix:
		if is_instance_valid(p):
			p.stop()
			p.queue_free()
	_mix.clear()
	_mix_layers.clear()
	if is_instance_valid(_mix_btn):
		_mix_btn.set_pressed_no_signal(false)


func stop_audio() -> void:
	_stop_preview()
	_stop_mix()


func _exit_tree() -> void:
	stop_audio()
