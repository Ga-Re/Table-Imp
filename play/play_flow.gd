class_name PlayFlow
extends Node
## Play's runtime of the scene's flow (scene editor, user decision 5): the scene's "when → then" triggers (scene.json
## `triggers`, SceneFlow) run while the scene is played. Child "Flow" of the Play autoload; it is the HOST of a
## SceneFlowRunner (scene_editor/scene_flow_runner.gd) and feeds it the events of the running scene:
##   * a figure ENTERS an area: MapView.token_moved (committed moves only) → SceneFlow.areas_entered on the token's level;
##     a figure that takes stairs (MapView.token_level_changed) enters the areas under it on its new level; the moves of
##     one frame are joined (one event per area: a player character wins over other figures) and handled as one batch
##     (one fight request for all of them);
##   * the initiative: combat starts (round 0 → n), a round is reached (also when the counter jumps), combat ends;
##   * the campaign calendar's time-of-day phase changes (CampaignCalendar.bus().phase_changed);
##   * the scene starts (its FIRST start only) and the GM's "Trigger now" buttons (manual events).
## Nothing is fed while Play loads / reloads a scene (Play._loading) or while this flow is suspended (a reset).
##
## Effects: read-aloud text → a card for the GM with "Show on the TV" · handout → Play.show_handout · music →
## Play.audio · sound → Play.play_sound / a sound source of the map · light / door / area → the live map (other levels:
## their data) · weather → Play.weather (the map's weather, without a map the old screen effect) · trap → a card with "Roll saving throws" (PlaySaves → the play view's save card) and "Roll damage" ·
## group appears → its figures are shown (+ combat when the group says so) · start combat → the play view's "Start a
## fight" window with the new figures ticked (during a fight they join the initiative at once) · GM note → a card.
## Mode "With confirmation" asks through a banner (confirms: "Never in this scene" / "Later" / "Trigger").
##
## The first start of a scene (Play._load_scene): the party stands on the scene's start points (★1 … in party_order;
## the rest next to the last star) instead of around the party marker, figures of groups hidden at the start are hidden,
## figures with "roll hit points" get rolled hit points. music_autostart starts the scene playlist; combat_music plays
## while a fight runs (the track that played before comes back when it ends; nothing / a paused track before → the
## combat music stops).
##
## state.json key "flow" (export_state / end_load): {fired: {trigger id: count}, never: [trigger ids], music_before?,
## combat_music?}
## — gone with "Reset scene" (state.json is deleted), so every trigger can fire again.
##
## UI (PlayFlowOverlay on the map, PlayFlowSection in the side panel) reads `confirms`, `cards`, `log_lines` and the
## trigger list and listens to `changed` / `ui_changed`.

## The trigger list, a trigger's state (fired / never / due / pending) or the scene changed (side panel section).
signal changed
## confirms / cards / log_lines changed (the banner stack on the map).
signal ui_changed
## A trigger wants a fight while none runs: the play view opens "Start a fight" with these figures ticked.
signal combat_requested(token_ids: PackedStringArray)

const LOG_MAX := 3
const LOG_SECONDS := 8.0
## Kind colour of triggers (scene editor previews) — a data colour.
const TRIGGER_COLOR := Color("#5b9dff")

var runner: SceneFlowRunner
## Open questions (mode "With confirmation"): [{trigger_id, title, detail, icon, token}]
var confirms: Array = []
## Cards for the GM: [{id, kind: "read_aloud" | "trap" | "note", trigger_id, title, text, fx, token}]
var cards: Array = []
## The last lines of what happened: [{text, icon, ms}] (newest last)
var log_lines: Array = []
## The track that played before the combat music took over ("" = none).
var music_before := ""
## The combat music took over at combat start (it stops / gives way at combat end).
var combat_music_on := false
## Figures of the last fight request (tests; the play view opens the window with them ticked).
var last_combat_request := PackedStringArray()
## A fight request no play view took yet (opened when the play view shows).
var pending_combat := PackedStringArray()

var _scene_id := ""
var _round := 0
var _suspended := false
var _event: Dictionary = {}
var _depth := 0
var _appeared: Array[String] = []
var _want_combat := false
var _enter_queue: Dictionary = {}   # area id -> {token, pc}
var _enter_queued := false
var _names: Dictionary = {}


func _ready() -> void:
	runner = SceneFlowRunner.new(self, [], {})
	runner.trigger_ran.connect(_on_trigger_ran)
	runner.state_changed.connect(func() -> void: changed.emit())
	Campaigns.changed.connect(_on_campaigns_changed)
	CampaignCalendar.bus().phase_changed.connect(_on_phase_changed)
	Play.map_reloaded.connect(func() -> void: _names = {})   # the scene editor renamed an area …

# ================================================================ scene binding (Play._load_scene / stop)

## A scene (re)loads: nothing fires until end_load(); the cards / questions of the previous load go.
func begin_load() -> void:
	_suspended = true
	_enter_queue.clear()
	pending_combat = PackedStringArray()   # a fight asked for in the scene before is not this scene's
	last_combat_request = PackedStringArray()
	confirms.clear()
	cards.clear()
	log_lines.clear()
	_names = {}
	if runner != null:
		runner.pending.clear()
		runner.due.clear()
	ui_changed.emit()


## The load finished (Play._loading is false again). state = state.json "flow" ({} = nothing fired yet); fresh = the
## scene's FIRST start (it starts its music, the "scene starts" event fires).
func end_load(state: Dictionary, fresh: bool) -> void:
	_scene_id = str(Play.active_scene().get("id", ""))
	_reload_triggers(false)
	runner.load_state(state)
	music_before = str(state.get("music_before", ""))
	combat_music_on = bool(state.get("combat_music", false))
	_round = Play.initiative.round_no
	_suspended = false
	if fresh and Play.is_running():
		_autostart_music()
		if not runner.triggers.is_empty():
			_handle({"type": "scene_start"})
	changed.emit()
	ui_changed.emit()


## Play stopped (or the scene was deleted while playing).
func unload() -> void:
	_scene_id = ""
	_suspended = false
	confirms.clear()
	cards.clear()
	log_lines.clear()
	music_before = ""
	combat_music_on = false
	pending_combat = PackedStringArray()
	last_combat_request = PackedStringArray()
	_enter_queue.clear()
	if runner != null:
		runner.triggers = []
		runner.load_state({})
	_names = {}
	changed.emit()
	ui_changed.emit()


func export_state() -> Dictionary:
	var st := runner.export_state() if runner != null else {"fired": {}, "never": []}
	if not music_before.is_empty():
		st["music_before"] = music_before
	if combat_music_on:
		st["combat_music"] = true
	return st


## While a step is taken back or done again nothing fires; afterwards the round is the one it is now.
func look_away(on: bool) -> void:
	_suspended = on
	if not on:
		_round = Play.initiative.round_no


## Which triggers have fired, as it was (PlayHistory). Questions that are open stay open.
func take_back(st: Dictionary) -> void:
	var asked := runner.pending.duplicate(true)
	var due := runner.due.duplicate(true)
	runner.load_state(st)
	runner.pending = asked
	runner.due = due
	music_before = str(st.get("music_before", ""))
	combat_music_on = bool(st.get("combat_music", false))
	changed.emit()


## The scene record as it is now (the scene editor saves into the same cached record).
func record() -> Dictionary:
	if _scene_id.is_empty():
		return Play.active_scene()
	var sc: Dictionary = Campaigns.find_scene(_scene_id)
	return sc if not sc.is_empty() else Play.active_scene()


func triggers() -> Array:
	return runner.triggers if runner != null else []


## Display names for the descriptions (areas, groups, lights, doors, sound sources, handouts, sounds).
func names() -> Dictionary:
	if _names.is_empty():
		_names = SceneFlow.names_from(record(), Play.active_map())
	return _names


func _active() -> bool:
	return Play.is_running() and not Play._loading and not _suspended and runner != null


func _reload_triggers(notify: bool = true) -> void:
	var list: Array = []
	for t: Variant in record().get("triggers", []):
		if t is Dictionary:
			list.append((t as Dictionary).duplicate(true))
	runner.triggers = SceneFlow.normalize_all(list)
	_names = {}
	# questions of triggers that are gone / switched off go too
	var keep: Array = []
	for c: Dictionary in confirms:
		var t := SceneFlow.find(runner.triggers, str(c["trigger_id"]))
		if not t.is_empty() and bool(t.get("enabled", true)):
			keep.append(c)
		else:
			runner.pending.erase(str(c["trigger_id"]))
	if keep.size() != confirms.size():
		confirms = keep
		ui_changed.emit()
	if notify:
		changed.emit()


func _on_campaigns_changed(kind: String, id: String) -> void:
	if kind == "scene" and id == _scene_id and not _scene_id.is_empty() and Play.is_running():
		_reload_triggers()

# ================================================================ the trigger list (side panel)

## "off" (switched off in the editor) | "never" (never in this scene) | "fired" (once, used up) | "pending" (a question
## is open) | "due" (by hand: its condition happened) | "ready".
func status_of(t: Dictionary) -> String:
	var id := str(t.get("id", ""))
	if not bool(t.get("enabled", true)):
		return "off"
	if runner.never.has(id):
		return "never"
	if bool(t.get("once", true)) and int(runner.fired.get(id, 0)) > 0:
		return "fired"
	if runner.pending.has(id):
		return "pending"
	if runner.due.has(id):
		return "due"
	return "ready"


## Has the trigger a button in play? (mode "By hand" or a "by hand" condition)
func has_button(t: Dictionary) -> bool:
	if str(t.get("mode", "")) == "manual":
		return true
	return (t.get("when", []) as Array).any(func(c: Variant) -> bool: return c is Dictionary and str((c as Dictionary).get("type", "")) == "manual")


## The GM's "Trigger now": runs the trigger at once (whatever its mode). False when it cannot fire.
func fire(trigger_id: String) -> bool:
	var t := SceneFlow.find(runner.triggers, trigger_id)
	if t.is_empty() or not runner.can_fire(t) or not Play.is_running():
		return false
	_drop_confirm(trigger_id)
	_handle({"type": "manual", "trigger_id": trigger_id})
	return true


## "Allow again": a used-up / silenced trigger can fire again in this scene.
func reset_trigger(trigger_id: String) -> void:
	runner.fired.erase(trigger_id)
	runner.never.erase(trigger_id)
	runner.due.erase(trigger_id)
	Play.mark_dirty()
	changed.emit()

# ================================================================ events

## MapView.token_moved of the live map (Play._on_token_moved).
func on_token_moved(id: String, from: Vector2, to: Vector2) -> void:
	if not _active() or not Play.has_map() or runner.triggers.is_empty():
		return
	var lid := MapLevels.token_level(Play.active_map(), id)
	_queue_entered(id, SceneFlow.areas_entered(Play.active_map(), lid, from, to))


## MapView.token_level_changed of the live map (a figure took stairs / was moved to another level): it enters the areas
## under it on its new level (whatever stood under it on the old one).
func on_token_level_changed(id: String, _from_level: String, to_level: String) -> void:
	if not _active() or not Play.has_map() or runner.triggers.is_empty():
		return
	var t := Play.find_token_any(id)
	if t.is_empty():
		return
	_queue_entered(id, SceneFlow.areas_at(Play.active_map(), to_level, Store.v2(t.get("pos"))))


## Queue "area entered" events of token `id` for the areas `entered` that triggers watch (flushed next frame, joined).
func _queue_entered(id: String, entered: Array[String]) -> void:
	var watched := SceneFlow.areas_with_triggers(runner.triggers)
	if watched.is_empty() or entered.is_empty():
		return
	var t := Play.find_token_any(id)
	if t.is_empty():
		return
	var pc := SceneFlow.PC_KINDS.has(str(t.get("kind", "pc")))
	for aid in entered:
		if not watched.has(aid):
			continue
		var cur: Variant = _enter_queue.get(aid)
		if cur == null or (pc and not bool((cur as Dictionary)["pc"])):
			_enter_queue[aid] = {"pc": pc, "token": {"id": id, "name": str(t.get("name", "")), "kind": str(t.get("kind", "pc")),
				"character_id": str(t.get("character_id", ""))}}
	if not _enter_queue.is_empty() and not _enter_queued:
		_enter_queued = true
		flush_events.call_deferred()


## Walk tool: the first point on the line from → to where figure `id` enters an area whose trigger reacts to it (it runs or
## asks – a used-up, silenced or by-hand trigger and an open question do not stop anybody). {} = none, else {pos, area}.
## step: distance of the points looked at (map px).
func stop_point(id: String, from: Vector2, to: Vector2, step: float) -> Dictionary:
	if not _active() or not Play.has_map() or runner.triggers.is_empty():
		return {}
	var watched := SceneFlow.areas_with_triggers(runner.triggers)
	if watched.is_empty():
		return {}
	var token := {}
	var out := {}
	var n := maxi(1, ceili(from.distance_to(to) / maxf(1.0, step)))
	for r: Variant in Play.active_map().get("regions", []):
		var aid := str((r as Dictionary).get("id", "")) if r is Dictionary else ""
		if not watched.has(aid):
			continue
		var poly := SceneFlow.polygon_of(r)
		if poly.size() < 3 or Geometry2D.is_point_in_polygon(from, poly):
			continue
		for i in range(1, n + 1):
			var p := from.lerp(to, float(i) / n)
			if not Geometry2D.is_point_in_polygon(p, poly):
				continue
			if token.is_empty():
				var t := Play.find_token(id)
				token = {"id": id, "name": str(t.get("name", "")), "kind": str(t.get("kind", "pc")), "character_id": str(t.get("character_id", ""))}
			for tr: Dictionary in SceneFlow.matches(runner.triggers, {"type": "enter_area", "area_id": aid, "token": token}, runner.fired, runner.never):
				if str(tr.get("mode", "auto")) != "manual" and runner.can_fire(tr) and not runner.pending.has(str(tr.get("id", ""))):
					out = {"pos": p, "area": aid}
					n = i - 1            # an area entered earlier on the line wins
					break
			break
	return out


## Hand the queued "area entered" events to the runner now (the moves of one frame are joined; tests call it).
func flush_events() -> void:
	_enter_queued = false
	if not _active():
		_enter_queue.clear()
		return
	var q := _enter_queue
	_enter_queue = {}
	# one batch: the effects of every area share one "after the effects" (one fight request with all new figures)
	_begin()
	for aid: String in q:
		_handle({"type": "enter_area", "area_id": aid, "token": (q[aid] as Dictionary)["token"]})
	_end()


## Play._on_initiative_changed: combat starts / a round is reached / combat ends.
func on_initiative_changed() -> void:
	var now := Play.initiative.round_no
	if not _active():
		_round = now
		return
	var before := _round
	_round = now
	if before == now:
		return
	if before == 0 and now > 0:
		_combat_music(true)
		_handle({"type": "combat_start"})
		_handle({"type": "round", "round": now, "from": 0})
	elif before > 0 and now == 0:
		_combat_music(false)
		_handle({"type": "combat_end"})
	elif now > before:
		_handle({"type": "round", "round": now, "from": before})


func _on_phase_changed(cid: String, _before: String, now: String) -> void:
	if not _active() or cid != str(record().get("campaign_id", "")):
		return
	_handle({"type": "time", "phase": now})


func _handle(event: Dictionary) -> Array:
	_begin()
	_event = event
	var out := runner.handle(event)
	_end()
	return out


func _begin() -> void:
	_depth += 1
	if _depth == 1:
		_appeared.clear()
		_want_combat = false


func _end() -> void:
	_depth -= 1
	if _depth == 0:
		_after_effects()

# ================================================================ questions (mode "With confirmation")

## The GM's answer to a question: "yes" runs the trigger, "later" closes the question (the next matching event asks
## again), "never" silences the trigger in this scene.
func answer(trigger_id: String, choice: String) -> void:
	var t := SceneFlow.find(runner.triggers, trigger_id)
	_drop_confirm(trigger_id)
	_begin()
	runner.answer(trigger_id, choice)
	_end()
	var name := _name_of(t)
	match choice:
		"later":
			_log(I18n.t("“%s” postponed") % name, "clock")
		"never":
			_log(I18n.t("“%s” is off in this scene") % name, "eye-off")
			Play.mark_dirty()
	changed.emit()


func _drop_confirm(trigger_id: String) -> void:
	var n := confirms.size()
	confirms = confirms.filter(func(c: Dictionary) -> bool: return str(c["trigger_id"]) != trigger_id)
	if confirms.size() != n:
		ui_changed.emit()


## The question's headline: "Brom enters “Bridge middle” – trigger the trap “Rotten planks”?"
func confirm_title(t: Dictionary, token: Dictionary, event: Dictionary) -> String:
	var name := _name_of(t)
	if str(event.get("type", "")) == "enter_area":
		var area := str((names().get("areas", {}) as Dictionary).get(str(event.get("area_id", "")), I18n.t("Area")))
		var who := str(token.get("name", "")).strip_edges()
		if who.is_empty():
			who = I18n.t("A figure")
		if _has_trap(t):
			return I18n.t("%s enters “%s” – trigger the trap “%s”?") % [who, area, name]
		return I18n.t("%s enters “%s” – trigger “%s”?") % [who, area, name]
	if event.is_empty():
		return I18n.t("Trigger “%s”?") % name
	return I18n.t("%s – trigger “%s”?") % [SceneFlow.describe_event(event, names()), name]


## The muted second line: what the trigger does ("DEX saving throw DC 12 · 2d6 Bludgeoning on a failure · …").
func detail_of(t: Dictionary) -> String:
	var parts := PackedStringArray()
	for fx: Variant in t.get("then", []):
		if not (fx is Dictionary):
			continue
		var d := SceneFlow.describe_effect(fx, names())
		if str((fx as Dictionary).get("type", "")) == "trap":
			parts.append(I18n.t("%s saving throw DC %d") % [SceneFlow.save_label(str(fx.get("save", "dex"))), int(fx.get("dc", 0))])
			if not str(d["sub"]).is_empty():
				parts.append(str(d["sub"]))
		else:
			parts.append(str(d["label"]))
	var s := " · ".join(parts)
	return s if s.length() <= 180 else s.left(177) + "…"


static func _has_trap(t: Dictionary) -> bool:
	return (t.get("then", []) as Array).any(func(fx: Variant) -> bool: return fx is Dictionary and str((fx as Dictionary).get("type", "")) == "trap")


func _name_of(t: Dictionary) -> String:
	var n := str(t.get("name", "")).strip_edges()
	return n if not n.is_empty() else I18n.t("Trigger")

# ================================================================ cards / log

func card(card_id: String) -> Dictionary:
	for c: Dictionary in cards:
		if str(c["id"]) == card_id:
			return c
	return {}


func dismiss_card(card_id: String) -> void:
	var n := cards.size()
	cards = cards.filter(func(c: Dictionary) -> bool: return str(c["id"]) != card_id)
	if cards.size() != n:
		ui_changed.emit()


## "Show on the TV" of a read-aloud / note card: the players see the text only (the trigger's name is the GM's: no
## caption on the TV; "title" only names it in the GM's handout panel). Nothing without a text.
func show_card_on_tv(card_id: String) -> void:
	var c := card(card_id)
	if c.is_empty() or not Play.is_running() or str(c["text"]).strip_edges().is_empty():
		return
	Play.show_handout({"title": str(c["title"]), "caption": "", "text": str(c["text"])})
	_log(I18n.t("“%s” is shown on the TV") % str(c["title"]), "tv")


## "Roll saving throws" of a trap card: the figure that walked in (else the targeted / selected tokens) saves; the
## party marker is nobody who saves: then the selection, else the party's characters on the shown level. The result
## appears in the play view's save card (Play.saves_rolled) with "Apply damage". {} when nobody can save.
func roll_trap_saves(card_id: String) -> Dictionary:
	var c := card(card_id)
	if c.is_empty() or not Play.has_map():
		return {}
	var fx: Dictionary = c.get("fx", {})
	var ids := PackedStringArray()
	var tid := str((c.get("token", {}) as Dictionary).get("id", ""))
	var walked := Play.find_token(tid) if not tid.is_empty() else {}
	var marker := str(walked.get("kind", "")) == "marker"
	if not walked.is_empty() and not marker:
		ids.append(tid)
	if ids.is_empty():
		ids = PlaySaves.target_tokens()
	if ids.is_empty() and marker:
		for t: Variant in Play.tokens():
			if t is Dictionary and str((t as Dictionary).get("kind", "")) == "pc":
				ids.append(str((t as Dictionary).get("id", "")))
	if ids.is_empty():
		App.toast(I18n.t("Select who makes the save."), "info")
		return {}
	var dmg := _dice(str(fx.get("damage", "")))
	var payload := {"k": "save", "dc": int(fx.get("dc", 10)), "ab": str(fx.get("save", "dex")), "l": str(c["title"]),
		"d": [dmg] if not dmg.is_empty() else [], "h": bool(fx.get("half", true))}
	var res := PlaySaves.roll(payload, ids)
	if bool(res.get("ok", false)):
		Play.saves_rolled.emit(res)
	else:
		App.toast(str(res.get("error", "")), "warning")
	return res


## "Roll damage" of a trap card (the dice tray records it).
func roll_trap_damage(card_id: String) -> Dictionary:
	var c := card(card_id)
	if c.is_empty():
		return {}
	var dmg := _dice(str((c.get("fx", {}) as Dictionary).get("damage", "")))
	if dmg.is_empty():
		return {}
	return DiceTray.roll(dmg, {"label": str(c["title"])})


## Dice text in engine notation ("2W6" → "2d6"); "" when it is no dice expression.
static func _dice(text: String) -> String:
	var t := text.strip_edges()
	if t.is_empty() or not SceneFlow.is_dice(t):
		return ""
	return t.replace("W", "d").replace("w", "d")


func _card(kind: String, t: Dictionary, text: String, fx: Dictionary = {}, token: Dictionary = {}) -> Dictionary:
	var c := {"id": Store.new_id(), "kind": kind, "trigger_id": str(t.get("id", "")), "title": _name_of(t), "text": text,
		"fx": fx.duplicate(true), "token": token.duplicate(true)}
	cards.append(c)
	ui_changed.emit()
	return c


func _log(text: String, icon: String = "zap") -> void:
	log_lines.append({"text": text, "icon": icon, "ms": Time.get_ticks_msec()})
	while log_lines.size() > LOG_MAX:
		log_lines.pop_front()
	ui_changed.emit()


## The log lines younger than LOG_SECONDS (the banner stack shows these).
func recent_log() -> Array[Dictionary]:
	var now := Time.get_ticks_msec()
	var out: Array[Dictionary] = []
	for l: Dictionary in log_lines:
		if now - int(l["ms"]) < int(LOG_SECONDS * 1000.0):
			out.append(l)
	return out


func _on_trigger_ran(t: Dictionary, _results: Array) -> void:
	var labels := PackedStringArray()
	for fx: Variant in t.get("then", []):
		if fx is Dictionary:
			labels.append(str(SceneFlow.describe_effect(fx, names())["label"]))
	if labels.is_empty():
		_log(I18n.t("“%s” triggered") % _name_of(t))
	else:
		_log("%s: %s" % [_name_of(t), " · ".join(labels)])
	Play.mark_dirty()
	changed.emit()

# ================================================================ HOST (SceneFlowRunner)

func flow_confirm(t: Dictionary, token: Dictionary, _on_yes: Callable, _on_later: Callable, _on_never: Callable) -> void:
	var id := str(t.get("id", ""))
	confirms = confirms.filter(func(c: Dictionary) -> bool: return str(c["trigger_id"]) != id)
	confirms.append({"trigger_id": id, "title": confirm_title(t, token, _event), "detail": detail_of(t),
		"icon": "triangle-alert" if _has_trap(t) else "zap", "token": token.duplicate(true)})
	ui_changed.emit()
	changed.emit()


func flow_due(t: Dictionary, _token: Dictionary) -> void:
	_log(I18n.t("“%s” is due – trigger it in the side panel") % _name_of(t), "hand")
	changed.emit()


func flow_read_aloud(text: String, t: Dictionary) -> void:
	_card("read_aloud", t, text)


func flow_gm_note(text: String) -> void:
	_card("note", _trigger_with_note(text), text)


func flow_trap(fx: Dictionary, t: Dictionary, token: Dictionary) -> void:
	var lines := PackedStringArray()
	var d := SceneFlow.describe_effect(fx, names())
	lines.append(I18n.t("%s saving throw DC %d") % [SceneFlow.save_label(str(fx.get("save", "dex"))), int(fx.get("dc", 0))])
	if not str(d["sub"]).is_empty():
		lines.append(str(d["sub"]))
	if not str(d["detect"]).is_empty():
		lines.append(str(d["detect"]))
	_card("trap", t, "\n".join(lines), fx, token)


func flow_handout(handout_id: String) -> void:
	for h: Variant in record().get("handouts", []):
		if h is Dictionary and str((h as Dictionary).get("id", "")) == handout_id:
			Play.show_handout(h)
			return
	App.toast(I18n.t("The handout of this trigger no longer exists."), "warning")


func flow_music(sound_id: String) -> void:
	if sound_id.is_empty() or not Library.has_item(sound_id):
		App.toast(I18n.t("The sound could not be loaded."), "warning")
		return
	Play.audio.play_music(sound_id)


func flow_sound(sound_id: String) -> void:
	if sound_id.is_empty():
		return
	Play.play_sound(sound_id)


func flow_weather(kind: String, way: String, only_scene: bool) -> void:
	Play.weather.change(kind, way, only_scene)


## The lights in the room (extension); without it nothing happens.
func flow_room_light(fx: Dictionary) -> void:
	var o := ExtDocks.at("room.light")
	if o != null:
		o.call("run", fx)


## A sound source of the map: on (a "manual" one starts playing).
func flow_map_sound(map_sound_id: String) -> void:
	if _on_view("sound", map_sound_id):
		var d := Play.get_view().find_item("sound", map_sound_id)
		if not bool(d.get("enabled", true)):
			Play.run_item_action("sound", map_sound_id, "on")
		if str(d.get("trigger", "")) == "manual":
			Play.run_item_action("sound", map_sound_id, "play")
		return
	var it := _level_item("sounds", map_sound_id)
	if not it.is_empty():
		it["enabled"] = true
		Play.mark_dirty()


func flow_light(light_id: String, on: bool) -> void:
	if _on_view("light", light_id):
		Play.run_item_action("light", light_id, "on" if on else "off")
		return
	var it := _level_item("lights", light_id)
	if not it.is_empty():
		it["enabled"] = on
		Play.mark_fog_dirty()


func flow_door(door_id: String, state: int) -> void:
	if _on_view("wall", door_id):
		Play.run_item_action("wall", door_id, ["close", "open", "lock"][clampi(state, 0, 2)])
		return
	var it := _level_item("walls", door_id)
	if not it.is_empty() and int(it.get("door", 0)) != Model.DOOR_NONE:
		it["door_state"] = clampi(state, 0, 2)
		Play.mark_fog_dirty()


func flow_reveal_area(area_id: String) -> void:
	if _on_view("region", area_id):
		Play.run_item_action("region", area_id, "reveal")
		Play.mark_fog_dirty()
		return
	var it := _level_item("regions", area_id)
	if not it.is_empty():
		it["revealed"] = true
		Play.mark_dirty()


## The group's figures (every level) are shown to the players; the group may start a fight (combat_on_appear).
func flow_group_appears(group_id: String) -> void:
	if not Play.has_map() or group_id.is_empty():
		return
	var shown := MapLevels.active_id(Play.active_map())
	for e: Dictionary in MapLevels.all_tokens(Play.active_map()):
		var tk: Dictionary = e["token"]
		if str(tk.get("group_id", "")) != group_id:
			continue
		var tid := str(tk.get("id", ""))
		if not _appeared.has(tid):
			_appeared.append(tid)
		if not bool(tk.get("hidden", false)):
			continue
		if str(e["level"]) == shown:
			Play.set_token_hidden(tid, false)
		else:
			tk["hidden"] = false
			var c := Play.initiative.find_by_token(tid)
			if not c.is_empty():
				c["hidden"] = false
			Play.tv_level.token_changed(tid)
			Play.mark_dirty()
	if bool(_group(group_id).get("combat_on_appear", false)):
		_want_combat = true
	Play.tokens_changed.emit()


func flow_start_combat(_t: Dictionary) -> void:
	_want_combat = true


func _group(gid: String) -> Dictionary:
	for g: Variant in record().get("groups", []):
		if g is Dictionary and str((g as Dictionary).get("id", "")) == gid:
			return g
	return {}


func _on_view(kind: String, id: String) -> bool:
	return Play.has_map() and not id.is_empty() and not Play.get_view().find_item(kind, id).is_empty()


## An item of another (not shown) level of the running map ({} = none).
func _level_item(key: String, id: String) -> Dictionary:
	if not Play.has_map() or id.is_empty():
		return {}
	var doc := Play.active_map()
	for lid in MapLevels.ids(doc):
		if lid == MapLevels.active_id(doc):
			continue
		for it: Variant in MapLevels.data_of(doc, lid).get(key, []):
			if it is Dictionary and str((it as Dictionary).get("id", "")) == id:
				return it
	return {}


## The trigger a GM note effect belongs to (the runner hands over only the text): the first one with that note.
func _trigger_with_note(text: String) -> Dictionary:
	for t: Variant in runner.triggers:
		if not (t is Dictionary):
			continue
		for fx: Variant in (t as Dictionary).get("then", []):
			if fx is Dictionary and str((fx as Dictionary).get("type", "")) == "gm_note" and str((fx as Dictionary).get("text", "")) == text:
				return t
	return {}

# ================================================================ after the effects: a fight

func _after_effects() -> void:
	if not _want_combat:
		return
	_want_combat = false
	var ids := PackedStringArray()
	for id in _appeared:
		var t := Play.find_token_any(id)
		if t.is_empty() or str(t.get("kind", "")) in ["pc", "marker"]:
			continue
		ids.append(id)
	if Play.initiative.in_combat():
		var n := join_combat(ids)
		if n > 0:
			_log(I18n.t("%d figures join the fight") % n if n != 1 else I18n.t("1 figure joins the fight"), "swords")
		return
	last_combat_request = ids
	pending_combat = ids
	combat_requested.emit(ids)


## Figures that appear during a fight join the initiative (rolled; a group with "roll initiative together" shares one
## roll). Returns how many joined.
func join_combat(ids: PackedStringArray) -> int:
	var ini: PlayInitiative = Play.initiative
	var shared := {}
	var n := 0
	for id in ids:
		var t := Play.find_token_any(id)
		if t.is_empty() or not ini.find_by_token(id).is_empty():
			continue
		var bonus := CombatStart.creature_bonus(t)
		var gid := str(t.get("group_id", ""))
		var roll: Dictionary = {}
		if not gid.is_empty() and bool(_group(gid).get("init_together", true)):
			if not shared.has(gid):
				shared[gid] = ini.roll_d20(bonus)
			roll = shared[gid]
		ini.add(CombatStart.token_combatant(t, bonus, roll))
		n += 1
	return n


## The play view took the fight request (it opened "Start a fight").
func take_combat_request() -> PackedStringArray:
	var ids := pending_combat
	pending_combat = PackedStringArray()
	return ids

# ================================================================ music

func _autostart_music() -> void:
	var rec := record()
	if not bool(rec.get("music_autostart", false)):
		return
	for id: Variant in rec.get("playlist", []):
		if Library.has_item(str(id)):
			if Play.audio.music.current() != str(id):
				Play.audio.play_music(str(id))
			return


## Combat starts: the scene's combat music takes over (the track that played before is remembered); combat ends while
## the combat music still plays: that track comes back — no track before (nothing / a paused one) → the music stops.
func _combat_music(start: bool) -> void:
	var cm := str(record().get("combat_music", ""))
	if start:
		if cm.is_empty() or not Library.has_item(cm):
			return
		var cur := Play.audio.music.current()
		if cur == cm:
			return   # the GM plays it already: it is not the flow's to stop
		music_before = cur if Play.audio.music.is_playing() else ""
		combat_music_on = true
		Play.audio.play_music(cm)
		_log(I18n.t("Combat music “%s”") % str(Library.get_item(cm).get("name", "")), "music")
	else:
		if not combat_music_on:
			return
		if not cm.is_empty() and Play.audio.music.current() == cm:
			if not music_before.is_empty() and Library.has_item(music_before):
				Play.audio.play_music(music_before)
			else:
				Play.audio.music.stop()
		combat_music_on = false
		music_before = ""
	Play.mark_dirty()
