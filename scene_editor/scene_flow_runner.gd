class_name SceneFlowRunner
extends RefCounted
## Runs a scene's triggers (SceneFlow) against events, through a HOST object: Play (P7) and the scene editor's dry run /
## test figure (P6) are hosts. The runner owns the bookkeeping only — what fired how often, what the GM silenced for this
## scene ("never") and which questions are open — and never touches the tree itself.
##
## HOST (duck-typed; a missing method = that effect is skipped and reported in the result):
##   flow_read_aloud(text, trigger)       flow_handout(handout_id)        flow_music(sound_id)
##   flow_sound(sound_id)                 flow_map_sound(map_sound_id)  (optional; else flow_sound(map_sound_id))
##   flow_light(light_id, on)             flow_door(door_id, state)       flow_trap(fx, trigger, token)
##   flow_group_appears(group_id)         flow_start_combat(trigger)      flow_reveal_area(area_id)
##   flow_gm_note(text)                   flow_weather(kind, way, only_scene)
##   flow_confirm(trigger, token, on_yes: Callable, on_later: Callable, on_never: Callable)   # mode "confirm"
##   flow_due(trigger, token)             (optional) a manual-mode trigger's condition happened: highlight its button
##
## MODES: auto = runs at once; confirm = the host asks (on_yes runs it, on_later forgets the question — the next matching
## event asks again, on_never = never in this scene); manual = only a manual event runs it (its other conditions only
## mark it "due"). A manual event ({type: "manual", trigger_id}) always runs the trigger at once, whatever its mode.
##
##   var r := SceneFlowRunner.new(host, scene.triggers, state.flow)
##   r.handle(event) -> Array            # [{trigger_id, status: "ran" | "asked" | "due" | "pending", effects?}]
##   r.run_trigger(t, token, force) -> Array   # the effects' results [{type, ok}]
##   r.answer(trigger_id, "yes" | "later" | "never")
##   r.export_state() -> {fired, never}  r.load_state(d)  r.reset()

signal trigger_ran(trigger: Dictionary, results: Array)
signal confirm_requested(trigger: Dictionary, token: Dictionary)
signal state_changed

var host: Object = null
var triggers: Array = []
## {trigger id: how often it ran}
var fired: Dictionary = {}
## trigger ids the GM answered "never in this scene"
var never: Array = []
## open questions {trigger id: token} (mode confirm)
var pending: Dictionary = {}
## manual-mode triggers whose condition happened {trigger id: true}
var due: Dictionary = {}
## the effects that are running now (a re-entrant event from an effect, e.g. start_combat → combat_start, is handled
## after the current trigger finished)
var _depth := 0
var _queue: Array = []


func _init(host_obj: Object = null, trigger_list: Array = [], state: Dictionary = {}) -> void:
	host = host_obj
	triggers = trigger_list
	load_state(state)


## {fired, never} for state.json (Play) — the open questions and "due" marks are not saved.
func export_state() -> Dictionary:
	return {"fired": fired.duplicate(), "never": never.duplicate()}


func load_state(d: Dictionary) -> void:
	fired = {}
	never = []
	var f: Variant = d.get("fired", {})
	if f is Dictionary:
		for k: Variant in f:
			fired[str(k)] = int((f as Dictionary)[k])
	var n: Variant = d.get("never", [])
	if n is Array:
		for id: Variant in n:
			if not never.has(str(id)):
				never.append(str(id))
	pending.clear()
	due.clear()


## Forget everything (a reset scene, a new dry run).
func reset() -> void:
	fired.clear()
	never.clear()
	pending.clear()
	due.clear()
	_queue.clear()
	state_changed.emit()


func can_fire(t: Dictionary) -> bool:
	return SceneFlow.can_fire(t, fired, never)


## Effects are running right now (an event handed in meanwhile waits and is handled after them).
func busy() -> bool:
	return _depth > 0


## The triggers with a button in play: manual mode or a "by hand" condition (enabled, not used up / silenced).
func manual_triggers() -> Array:
	return triggers.filter(func(t: Variant) -> bool:
		if not (t is Dictionary) or not can_fire(t):
			return false
		if str((t as Dictionary).get("mode", "")) == "manual":
			return true
		return ((t as Dictionary).get("when", []) as Array).any(func(c: Variant) -> bool: return c is Dictionary and str((c as Dictionary).get("type", "")) == "manual"))


## Feed one event. Returns what happened per matching trigger: [{trigger_id, status, effects?}] — status "ran" (effects =
## the results), "asked" (a confirm question went to the host), "pending" (a question for it is still open), "due"
## (manual mode: its button is highlighted). While effects run, a new event waits and is handled right after (its
## results are not part of this return value).
func handle(event: Dictionary) -> Array:
	if _depth > 0:
		_queue.append(event)
		return []
	var out := _handle_now(event)
	while not _queue.is_empty():
		_handle_now(_queue.pop_front())
	return out


func _handle_now(event: Dictionary) -> Array:
	var out: Array = []
	var token: Dictionary = event.get("token", {}) if event.get("token") is Dictionary else {}
	var manual := str(event.get("type", "")) == "manual"
	for t: Dictionary in SceneFlow.matches(triggers, event, fired, never):
		var id := str(t.get("id", ""))
		if not can_fire(t):
			continue   # an earlier trigger of this event used it up (cannot happen today; safe)
		if manual:
			pending.erase(id)
			due.erase(id)
			out.append({"trigger_id": id, "status": "ran", "effects": run_trigger(t, token)})
			continue
		match str(t.get("mode", "auto")):
			"manual":
				if not due.has(id):
					due[id] = true
					if host != null and host.has_method("flow_due"):
						host.call("flow_due", t, token)
					state_changed.emit()
				out.append({"trigger_id": id, "status": "due"})
			"confirm":
				if pending.has(id):
					out.append({"trigger_id": id, "status": "pending"})
					continue
				pending[id] = token
				out.append({"trigger_id": id, "status": "asked"})
				confirm_requested.emit(t, token)
				if host != null and host.has_method("flow_confirm"):
					host.call("flow_confirm", t, token, answer.bind(id, "yes"), answer.bind(id, "later"), answer.bind(id, "never"))
			_:
				out.append({"trigger_id": id, "status": "ran", "effects": run_trigger(t, token)})
	return out


## The GM's answer to a confirm question: "yes" runs the trigger now, "later" closes the question (the next matching
## event asks again), "never" silences it for this scene. Returns the effects' results ("yes"), else [].
func answer(trigger_id: String, choice: String) -> Array:
	var token: Dictionary = pending.get(trigger_id, {}) if pending.get(trigger_id) is Dictionary else {}
	pending.erase(trigger_id)
	var t := SceneFlow.find(triggers, trigger_id)
	match choice:
		"yes":
			if not t.is_empty() and can_fire(t):
				return run_trigger(t, token)
		"never":
			if not never.has(trigger_id):
				never.append(trigger_id)
			due.erase(trigger_id)
			state_changed.emit()
		_:
			state_changed.emit()
	return []


## Run a trigger's effects now (in order) and count it as fired. force = also when it is disabled, silenced or used up
## (the editor's "Test now"). Returns [{type, ok}] — ok false = the host has no method for that effect.
func run_trigger(t: Dictionary, token: Dictionary = {}, force: bool = false) -> Array:
	var results: Array = []
	if t.is_empty() or (not force and not can_fire(t)):
		return results
	var id := str(t.get("id", ""))
	fired[id] = int(fired.get(id, 0)) + 1
	due.erase(id)
	_depth += 1
	for fx: Variant in t.get("then", []):
		if fx is Dictionary:
			results.append({"type": str((fx as Dictionary).get("type", "")), "ok": run_effect(fx, t, token)})
	_depth -= 1
	state_changed.emit()
	trigger_ran.emit(t, results)
	if _depth == 0:
		while not _queue.is_empty():
			_handle_now(_queue.pop_front())
	return results


## One effect through the host. False when the host cannot do it (or the effect type is unknown).
func run_effect(fx: Dictionary, t: Dictionary = {}, token: Dictionary = {}) -> bool:
	match str(fx.get("type", "")):
		"read_aloud":
			return _call("flow_read_aloud", [str(fx.get("text", "")), t])
		"handout":
			return _call("flow_handout", [str(fx.get("handout_id", ""))])
		"music":
			return _call("flow_music", [str(fx.get("sound_id", ""))])
		"sound":
			var sid := str(fx.get("sound_id", ""))
			if not sid.is_empty():
				return _call("flow_sound", [sid])
			var mid := str(fx.get("map_sound_id", ""))
			if mid.is_empty():
				return false
			if host != null and host.has_method("flow_map_sound"):
				return _call("flow_map_sound", [mid])
			return _call("flow_sound", [mid])
		"light":
			return _call("flow_light", [str(fx.get("light_id", "")), bool(fx.get("on", true))])
		"door":
			return _call("flow_door", [str(fx.get("door_id", "")), clampi(int(fx.get("state", 1)), 0, 2)])
		"trap":
			return _call("flow_trap", [fx, t, token])
		"group_appears":
			return _call("flow_group_appears", [str(fx.get("group_id", ""))])
		"start_combat":
			return _call("flow_start_combat", [t])
		"reveal_area":
			return _call("flow_reveal_area", [str(fx.get("area_id", ""))])
		"gm_note":
			return _call("flow_gm_note", [str(fx.get("text", ""))])
		"weather":
			return _call("flow_weather", [str(fx.get("kind", "")), str(fx.get("way", "slow")), bool(fx.get("only_scene", false))])
		"room_light":
			return _call("flow_room_light", [fx])
	return false


func _call(method: String, args: Array) -> bool:
	if host == null or not is_instance_valid(host) or not host.has_method(method):
		return false
	host.callv(method, args)
	return true
