class_name PlayLevels
extends RefCounted
## Levels (floors) in Play (wave 7, KEY levels, F3; wave 8 playgap). Static helpers around the live MapView of `Play`.
##
## * "Follow the party" (setting play_level_follow, default on): the shown level follows the party — a PC /
##   party-marker token taking stairs takes the view (and the TV) with it when it is the selected token or the party
##   now stands mostly on that level.
## * playgap (wave 8): when the GM looks at another level while the party is elsewhere ("peek"), the player display
##   KEEPS RENDERING THE PARTY'S LEVEL LIVE (PlayTvLevel: its own MapView with that level's fog, vision, lights, tokens
##   and map sounds; the GM's level never reaches the TV). Until wave 7 the TV was frozen on its last picture
##   instead; that workaround is gone. The option bar shows "TV: <level>" while the two differ. The peek ends when the
##   GM returns to the TV's level, switches "Follow party" off, or the scene changes / stops / resets / reloads.
##   playint-fix: during a peek the room keeps hearing the party level's map sounds (sounds_held()), and the session
##   log does not record the peek (PlayJournal).
## * "Manual": the TV shows whatever level the GM shows.
## * Fog / vision / lights / sounds exist per level only (MapView.set_level); state.json keeps every level
##   (MapView.export_state: level, levels, level_env) and fog files per level (MapLevels.level_file).

const SETTING_FOLLOW := "play_level_follow"

static var _sounds_held := false   # playint-fix: the room keeps hearing the party level's map sounds during a peek


static func follow() -> bool:
	return bool(App.get_setting(SETTING_FOLLOW, true))


static func set_follow(on: bool) -> void:
	App.set_setting(SETTING_FOLLOW, on)
	if on:
		var lvl := party_level()
		if not lvl.is_empty() and lvl != active():
			Play.get_view().set_level(lvl)   # following again: the view goes to the party
	else:
		_end_peek()


static func is_multi() -> bool:
	return Play.has_map() and MapLevels.is_multi(Play.active_map())


## Level shown in the GM view.
static func active() -> String:
	return MapLevels.active_id(Play.active_map()) if Play.has_map() else ""


## Level shown on the player display: the party's level during a peek, else the GM's level.
static func tv_level() -> String:
	var t := _tv()
	if t != null and t.is_active():
		return t.level_id
	return active()


## Level of the party: the selected PC / marker token's level, else the level with the most PC / marker
## tokens (ties: the shown level, else the lower one). "" without party tokens.
static func party_level() -> String:
	if not Play.has_map():
		return ""
	var doc := Play.active_map()
	var counts := {}
	for e in MapLevels.all_tokens(doc):
		var t: Dictionary = e["token"]
		if not (str(t.get("kind", "")) in ["pc", "marker"]) or bool(t.get("hidden", false)):
			continue
		if str(t.get("id", "")) == Play.selected_token:
			return str(e["level"])
		counts[e["level"]] = int(counts.get(e["level"], 0)) + 1
	var best := ""
	var best_n := 0
	for lid in MapLevels.ids(doc):
		var n := int(counts.get(lid, 0))
		if n > best_n or (n == best_n and n > 0 and lid == active()):
			best = lid
			best_n = n
	return best


## Show a level on the GM view. In follow mode a level without the party is a peek (the TV keeps showing the party's
## level, see header; on_level_changed decides for every path); otherwise the TV shows it too. _by_gm: kept for
## callers of wave 7 (a peek no longer depends on who switched).
static func show(level_id: String, _by_gm: bool = true) -> bool:
	if not Play.has_map() or level_id == active() or not MapLevels.has(Play.active_map(), level_id):
		return false
	return Play.get_view().set_level(level_id)


## First start of a scene: show the level of the party marker / PC tokens (the library map may have been
## saved while another level was edited).
static func show_start_level() -> void:
	if not is_multi():
		return
	var lvl := party_level()
	if lvl.is_empty():
		for e in MapLevels.all_tokens(Play.active_map()):
			if str((e["token"] as Dictionary).get("kind", "")) == "marker":
				lvl = str(e["level"])
				break
	if not lvl.is_empty() and lvl != active():
		Play.get_view().set_level(lvl)


## May the player display show the GM's current level? false in "follow the party" mode while the GM's level is not
## the party's level (then the TV shows the party's level through PlayTvLevel instead).
static func tv_may_show_level() -> bool:
	if not follow() or not is_multi():
		return true
	if is_peeking():
		return false
	var party := party_level()
	return party.is_empty() or party == active()


static func _tv() -> PlayTvLevel:
	var t: Variant = Play.get("tv_level")
	return t if t is PlayTvLevel and is_instance_valid(t) else null


## The GM looks at another level than the TV shows (the TV renders the party's level by itself).
static func is_peeking() -> bool:
	var t := _tv()
	return t != null and t.is_active()


## Kept for callers of wave 7 (dice overlay, remote): the player display is never dark because of a peek any more
## (wave 7 showed a dark screen when the window was opened during a peek). Always false.
static func is_blind() -> bool:
	return false


## The MapView whose world the player display shows (the TV level's own view during a peek, else the live view).
static func tv_view() -> MapView:
	var t := _tv()
	if t != null and t.is_active():
		return t.view
	return Play.get_view()


## Start a peek: the TV gets its own MapView of `party` (its explored fog from the live view's memory) and the
## player window is attached to it.
static func _begin_peek(party: String) -> void:
	var t := _tv()
	if t == null or party.is_empty() or not Play.has_map():
		return
	if t.is_active() and t.level_id == party:
		return
	var main := Play.get_view()
	Play.hold_follow_view()   # playgap-fix: "Follow GM view" holds what the players see now (before the peek is active)
	if not t.start(party, main.level_fog_snapshot(party)):
		Play.release_follow_view()
		return
	# the room keeps hearing the party level (positional sounds through the TV's view, map sounds held)
	main.audio_active = false
	_sounds_held = true
	_attach_window()
	Play.tv_changed.emit()


## End a peek: the party level's explored fog goes back into the live view, the TV shows the GM's view again.
## keep_hold: a live reload ends the peek only for a moment — the held "Follow GM view" camera stays (playgap-fix).
static func _end_peek(keep_fog: bool = true, keep_hold: bool = false) -> void:
	var t := _tv()
	if t == null or not t.is_active():
		if not keep_hold:
			Play.release_follow_view()
		return
	t.stop(keep_fog)
	if not keep_hold:
		Play.release_follow_view()
	var main := Play.get_view()
	if main != null and Play.has_map():
		main.audio_active = bool(App.get_setting("play_map_sounds", true))
	_attach_window()
	if _sounds_held:
		# playint-fix: the map sounds follow the shown level again. Deferred: on_level_changed may reload them now.
		(func() -> void: _release_sounds()).call_deferred()
	Play.tv_changed.emit()


## Attach the player window to the view the TV must show now and put its camera where the TV mode wants it.
static func _attach_window() -> void:
	if Play.window == null or not is_instance_valid(Play.window):
		return
	var v := tv_view()
	if Play.window.view != v or not Play.window.has_map():
		Play.window.attach(v, Play.has_map())
	Play.apply_tv()


## Play._open_window: nothing to hold back any more (the window attaches to tv_view()). Kept for compatibility.
static func on_window_opened() -> void:
	_attach_window()


## Play.scene_changed (start / switch / reset / stop): a peek never outlives its scene (the scene was saved before,
## with the TV level's fog). A scene restored on a level without the party (saved during a peek) starts on the
## party's level in follow mode.
static func on_scene_changed() -> void:
	_end_peek(false)
	_sounds_held = false   # playint-fix: the scene load bound the map sounds of the shown level already
	if not tv_may_show_level():
		Play.get_view().set_level(party_level())


## Play.reload_map_live: the live document is replaced — the TV's view shares the old one. End without handing the
## fog back (Play saved it into the live view already) and return the level the TV showed ("" = none).
static func before_reload() -> String:
	var t := _tv()
	if t == null or not t.is_active():
		return ""
	var lid := t.level_id
	t.sync_fog()
	_end_peek(false, true)
	return lid


## After a live reload: peek again when the GM still looks at a level without the party.
static func after_reload() -> void:
	_sounds_held = false
	if follow() and is_multi():
		var party := party_level()
		if not party.is_empty() and party != active():
			_begin_peek(party)
	if not is_peeking():
		Play.release_follow_view()


## Hand the TV level's explored fog to the live view before the fog files are written (Play._save_fog).
static func sync_tv_fog() -> void:
	var t := _tv()
	if t != null:
		t.sync_fog()


## Remove every explored-fog file of a scene: fog.png and the per-level files (MapLevels.level_files) — reset,
## first start of a scene / changed map, so no level keeps the explored state of an earlier run.
static func remove_fog_files(fog_path: String) -> int:
	MapTasks.cancel_level_pngs(fog_path)
	var n := 0
	for f in MapLevels.level_files(fog_path):
		if DirAccess.remove_absolute(f) == OK:
			n += 1
	return n

# ================================================================ MapView signals (connected by Play)

static func on_level_changed(_level_id: String) -> void:
	if not Play.has_map():
		return
	if not Play.selected_token.is_empty() and Play.get_view().find_item("token", Play.selected_token).is_empty():
		Play.set_selected("")
	var t := _tv()
	if t != null and t.is_active():
		if _level_id == t.level_id or not follow():
			_end_peek()                  # back on the TV's level (its fog comes back from the TV's view)
	elif follow() and is_multi() and not bool(Play.get("_loading")):
		# (while Play loads / reloads a map the restored level is checked afterwards: on_scene_changed / after_reload)
		var party := party_level()
		if not party.is_empty() and party != _level_id:
			_begin_peek(party)           # the GM went to a level without the party (any path)
	Play.apply_tv()                       # the level's grid (physical 1:1 zoom) may differ
	if is_peeking():
		# playint-fix: the room keeps hearing the party level's map sounds (a hidden level must not give itself away
		# by ear); _end_peek() lets them follow the shown level again
		_sounds_held = true
	else:
		_sounds_held = false
		_reload_sounds()                  # map sounds belong to the level
	Play.mark_dirty()
	Play.tokens_changed.emit()


static func _reload_sounds() -> void:
	if Play.audio != null and Play.audio.has_method("reload_map_sounds"):
		Play.audio.reload_map_sounds()


## playint-fix: end of a peek without a level switch (follow mode switched off, scene change): the map sounds
## of the shown level play again.
static func _release_sounds() -> void:
	if not _sounds_held or is_peeking():
		return
	_sounds_held = false
	if Play.has_map():
		_reload_sounds()


## The room hears the party level's map sounds while the GM peeks at another level (playint-fix).
static func sounds_held() -> bool:
	return _sounds_held


static func on_token_level_changed(token_id: String, from_level: String, to_level: String) -> void:
	if not Play.has_map():
		return
	Play.mark_dirty()
	var t := _tv()
	if t != null:
		t.token_level_changed(token_id, from_level, to_level)   # playgap: a token reached / left the TV's level
	if _group_move:
		return                           # move_group() decides once for all of them
	var doc := Play.active_map()
	var tok: Dictionary = {}
	for e in MapLevels.all_tokens(doc):
		if str((e["token"] as Dictionary).get("id", "")) == token_id:
			tok = e["token"]
	var party_token := str(tok.get("kind", "")) in ["pc", "marker"]
	var name := str(tok.get("name", ""))
	if follow() and party_token and from_level == active() and (Play.selected_token == token_id or party_level() == to_level):
		Play.get_view().set_level(to_level)
		Play.set_selected(token_id)
		if str(Play.tv.get("mode", "")) in ["physical", "free"]:
			Play.send_tv_view(Store.v2(tok.get("pos")))
	else:
		App.toast(I18n.t("%s went to “%s”.") % [name, MapLevels.level_name(doc, to_level)], "info")


static var _group_move := false


## Several figures of the shown level change to another one together (walk tool): places = [{id, pos}], the first one leads.
## The rule of a single figure (see on_token_level_changed), decided once: the view follows a party group, else one toast.
## Returns the ids that changed.
static func move_group(places: Array, to_level: String) -> PackedStringArray:
	var out := PackedStringArray()
	if not Play.has_map():
		return out
	var doc := Play.active_map()
	var from := active()
	var party := false
	var selected := false
	var name := ""
	var lead_pos := Vector2.ZERO
	_group_move = true
	for p: Dictionary in places:
		var id := str(p["id"])
		var tok := Play.find_token(id)
		if tok.is_empty() or not Play.get_view().move_token_to_level(id, to_level, p["pos"]):
			continue
		if out.is_empty():
			name = str(tok.get("name", ""))
			lead_pos = p["pos"]
		out.append(id)
		party = party or str(tok.get("kind", "")) in ["pc", "marker"]
		selected = selected or Play.is_token_selected(id)
	_group_move = false
	if out.is_empty():
		return out
	if follow() and party and (selected or party_level() == to_level) and from != to_level:
		Play.get_view().set_level(to_level)
		Play.select_tokens(Array(out), false, out[0])
		if str(Play.tv.get("mode", "")) in ["physical", "free"]:
			Play.send_tv_view(lead_pos)
	elif out.size() == 1:
		App.toast(I18n.t("%s went to “%s”.") % [name, MapLevels.level_name(doc, to_level)], "info")
	else:
		App.toast(I18n.t("%d figures went to “%s”.") % [out.size(), MapLevels.level_name(doc, to_level)], "info")
	return out

# ================================================================ UI (option bar of the play view)

## Level picker + "Follow the party" toggle + "TV: <level>" for the play view's option bar. Hidden for single-level
## maps.
static func build_bar() -> Control:
	var opt := OptionButton.new()
	opt.focus_mode = Control.FOCUS_NONE
	opt.fit_to_longest_item = false
	opt.clip_text = true
	opt.custom_minimum_size.x = UI.s(130)
	opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	opt.tooltip_text = I18n.t("Level shown to you")
	var fol := UI.button(I18n.t("Follow party"), "footprints", Callable(), "", I18n.t("The shown level follows the party when it takes stairs. While you look at another level, the player display keeps showing the party's level live."))
	fol.toggle_mode = true
	# playgap: which level the players see right now (accent while it differs from yours)
	var tv_icon := UI.icon_rect("tv", 14, AppTheme.MUTED)
	var tv_lbl := UI.label("", "Small")
	tv_lbl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	# (no clip_text: a clipped label in an HBox has no minimum width and showed nothing; long names are shortened below)
	var tv_chip := PanelContainer.new()
	tv_chip.name = "TvLevel"
	tv_chip.add_child(UI.hbox([tv_icon, tv_lbl], 4))
	tv_chip.mouse_filter = Control.MOUSE_FILTER_PASS
	var box := UI.hbox([UI.icon_rect("layers", 16, AppTheme.MUTED), opt, fol, tv_chip], 6)
	box.name = "Levels"
	box.set_meta("tv_label", tv_lbl)
	var sync := func() -> void:
		if not is_instance_valid(opt) or not is_instance_valid(box):
			return
		var multi := is_multi()
		box.visible = multi
		if not multi:
			return
		var doc := Play.active_map()
		opt.clear()
		var levels := MapLevels.list(doc)
		var party := party_level()
		for i in range(levels.size() - 1, -1, -1):
			var lid := str((levels[i] as Dictionary).get("id", ""))
			var txt := MapLevels.level_name(doc, lid)
			if lid == party:
				txt += "  ●"
			opt.add_item(txt)
			opt.set_item_metadata(opt.item_count - 1, lid)
			if lid == active():
				opt.select(opt.item_count - 1)
		fol.set_pressed_no_signal(follow())
		var peek := is_peeking()
		var tv_name := MapLevels.level_name(doc, tv_level())
		tv_lbl.text = I18n.t("TV: %s") % (tv_name if tv_name.length() <= 18 else tv_name.left(17) + "…")
		tv_lbl.add_theme_color_override("font_color", AppTheme.ACCENT if peek else AppTheme.MUTED)
		tv_icon.modulate = AppTheme.ACCENT if peek else Color.WHITE
		tv_chip.add_theme_stylebox_override("panel", AppTheme.sb(Color(AppTheme.ACCENT, 0.14) if peek else Color(0, 0, 0, 0), 6, AppTheme.ACCENT if peek else Color(0, 0, 0, 0), 1 if peek else 0, 6, 2))
		var tip := I18n.t("The player display shows “%s”.") % tv_name
		if peek:
			tip += "\n" + I18n.t("You are looking at another level: the players keep seeing the party's level live, with its own fog of war.")
			if str(Play.tv.get("mode", "")) == "follow":
				tip += "\n" + I18n.t("“Follow GM view” holds the players' view until you are back on their level.")
		tv_chip.tooltip_text = tip
		tv_lbl.tooltip_text = tip
	opt.item_selected.connect(func(i: int) -> void: show(str(opt.get_item_metadata(i))))
	fol.toggled.connect(func(on: bool) -> void:
		set_follow(on)
		sync.call())
	var on_level := func(_l: String) -> void: sync.call()
	Play.scene_changed.connect(sync)
	Play.tokens_changed.connect(sync)
	Play.tv_changed.connect(sync)
	Play.get_view().level_changed.connect(on_level)
	box.tree_exiting.connect(func() -> void:
		for sig: Signal in [Play.scene_changed, Play.tokens_changed, Play.tv_changed]:
			if sig.is_connected(sync):
				sig.disconnect(sync)
		var v := Play.get_view()
		if v != null and v.level_changed.is_connected(on_level):
			v.level_changed.disconnect(on_level))
	sync.call()
	return box
