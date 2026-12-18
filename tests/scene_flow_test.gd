extends Node
## Scene editor P2: SceneFlow (the trigger model, descriptions, validation, areas, matching) and SceneFlowRunner (modes,
## once / never bookkeeping, host calls). Pure, headless:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/scene_flow_test.gd
## A  model: new_trigger (mode by condition), condition / effect templates, normalize / normalize_all, find,
##    areas_with_triggers / triggers_of_area, is_dice
## B  descriptions in English and German ("Falle: GES-Rettungswurf SG 12", "2W6 Wucht bei Misserfolg · halber Schaden bei
##    Erfolg", "Von Hand oder Runde 3 erreicht"), names_from a scene + composed map, label tables translated
## C  validate: what is missing / gone; a complete trigger has no problem
## D  areas_at / areas_entered on two levels
## E  matches: enter_area (player characters vs any figure), round (exact / passed), time, combat, scene start, manual
##    event (any mode), disabled / never / used up
## F  runner: auto runs the effects in order through the host; confirm asks (yes / later / never; one question at a
##    time); manual mode marks "due" and runs on its button; once; a host without a method; an event raised by an effect
##    waits for the current trigger; export / load state; force

var failures := 0
var checks := 0


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(MapOverlay.same(a, b), "%s (got %s, want %s)" % [msg, str(a), str(b)])


## A host that records every call (duck-typed like Play's and the editor's hosts).
class Host:
	extends RefCounted
	var seen: Array = []
	var runner: SceneFlowRunner = null
	var confirm_calls: Array = []
	var due_calls: Array = []

	func flow_read_aloud(text: String, _t: Dictionary) -> void:
		seen.append("read:" + text)

	func flow_handout(id: String) -> void:
		seen.append("handout:" + id)

	func flow_music(id: String) -> void:
		seen.append("music:" + id)

	func flow_sound(id: String) -> void:
		seen.append("sound:" + id)

	func flow_light(id: String, on: bool) -> void:
		seen.append("light:%s:%s" % [id, on])

	func flow_door(id: String, state: int) -> void:
		seen.append("door:%s:%d" % [id, state])

	func flow_trap(fx: Dictionary, _t: Dictionary, token: Dictionary) -> void:
		seen.append("trap:%d:%s" % [int(fx.get("dc", 0)), str(token.get("name", ""))])

	func flow_group_appears(id: String) -> void:
		seen.append("group:" + id)

	func flow_start_combat(_t: Dictionary) -> void:
		seen.append("combat")
		if runner != null:
			runner.handle({"type": "combat_start"})   # Play raises this event when combat starts

	func flow_reveal_area(id: String) -> void:
		seen.append("reveal:" + id)

	func flow_gm_note(text: String) -> void:
		seen.append("note:" + text)

	func flow_confirm(t: Dictionary, token: Dictionary, on_yes: Callable, on_later: Callable, on_never: Callable) -> void:
		confirm_calls.append({"id": str(t["id"]), "token": token, "yes": on_yes, "later": on_later, "never": on_never})

	func flow_due(t: Dictionary, _token: Dictionary) -> void:
		due_calls.append(str(t["id"]))


## A host that can only show text.
class TextHost:
	extends RefCounted
	var seen: Array = []

	func flow_read_aloud(text: String, _t: Dictionary) -> void:
		seen.append(text)


func run() -> void:
	I18n.setup("en")
	_a_model()
	_b_describe()
	_c_validate()
	_d_areas()
	_e_matches()
	_f_runner()
	I18n.setup("en")
	print("scene_flow_test: %d checks, %d failures" % [checks, failures])

# ---------------------------------------------------------------- fixtures

func _region(id: String, rect: Rect2, name := "") -> Dictionary:
	var r := Model.region(name if not name.is_empty() else id)
	r["id"] = id
	r["points"] = [[rect.position.x, rect.position.y], [rect.end.x, rect.position.y], [rect.end.x, rect.end.y], [rect.position.x, rect.end.y]]
	return r


## A composed map with two levels: "main" (east bank, bridge) and "up" (mill attic), a door, a light, a sound source.
func _doc() -> Dictionary:
	var d := Model.map("Bridge", 2000, 1500)
	MapOverlay.normalize(d)
	d["regions"] = [_region("east", Rect2(1000, 0, 1000, 1500), "East bank"), _region("bridge", Rect2(800, 600, 400, 300), "Bridge middle")]
	var door := Model.wall("door")
	door["id"] = "gate"
	door["name"] = "Mill gate"
	d["walls"] = [door]
	var l := Model.light()
	l["id"] = "lantern"
	l["name"] = "Bridge lantern"
	d["lights"] = [l]
	var s := Model.sound("river")
	s["id"] = "river"
	s["name"] = "River"
	d["sounds"] = [s]
	MapLevels.add(d, "Attic")
	var up := str(MapLevels.ids(d)[1])
	(MapLevels.data_of(d, up)["regions"] as Array).append(_region("attic", Rect2(0, 0, 300, 300), "Attic"))
	return d


func _scene() -> Dictionary:
	var sc := Model.scene("c1", "s1", "Ambush at the bridge")
	var g := Model.scene_group("Reinforcements", "enemies")
	g["id"] = "reinf"
	g["visible"] = false
	sc["groups"] = [g]
	var h := Model.handout("Letter")
	h["id"] = "letter"
	sc["handouts"] = [h]
	return sc


func _trap() -> Dictionary:
	var t := SceneFlow.new_trigger("Rotten planks", "enter_area")
	t["id"] = "planks"
	t["when"][0]["area_id"] = "bridge"
	t["then"] = [SceneFlow.new_effect("trap")]
	return t


func _horn() -> Dictionary:
	var t := SceneFlow.new_trigger("Horn", "manual")
	t["id"] = "horn"
	var r := SceneFlow.new_condition("round")
	r["round"] = 3
	(t["when"] as Array).append(r)
	var g := SceneFlow.new_effect("group_appears")
	g["group_id"] = "reinf"
	var snd := SceneFlow.new_effect("sound")
	snd["sound_id"] = "horn-snd"
	t["then"] = [g, SceneFlow.new_effect("start_combat"), snd]
	return t

# ---------------------------------------------------------------- A

func _a_model() -> void:
	eq(SceneFlow.new_trigger("x", "enter_area")["mode"], "confirm", "(A) entering an area asks first")
	eq(SceneFlow.new_trigger("x", "manual")["mode"], "manual", "(A) by hand = manual mode")
	eq(SceneFlow.new_trigger("x", "round")["mode"], "auto", "(A) a round runs at once")
	var t := SceneFlow.new_trigger("", "time")
	check(not str(t["id"]).is_empty() and str(t["name"]) == "New trigger" and bool(t["enabled"]) and bool(t["once"]), "(A) defaults: id, name, enabled, once")
	eq(t["when"], [{"type": "time", "phase": "night"}], "(A) the time condition template")
	eq(SceneFlow.new_trigger("x", "")["when"], [], "(A) no condition type = none yet")
	eq(SceneFlow.new_condition("enter_area"), {"type": "enter_area", "area_id": "", "who": "pc"}, "(A) enter_area template")
	var trap := SceneFlow.new_effect("trap")
	eq([trap["save"], trap["dc"], trap["damage"], trap["damage_type"], trap["half"], trap["detect_skill"], trap["detect_dc"]],
		["dex", 12, "2d6", "bludgeoning", true, "perception", 14], "(A) trap template")
	for type: String in SceneFlow.THEN_TYPES:
		eq(SceneFlow.new_effect(type)["type"], type, "(A) effect template %s" % type)
	# normalize: an old / hand-made trigger gets every key; junk entries go
	var raw := {"mode": "weird", "when": [{"type": "round"}, "junk"], "then": [{"type": "light", "light_id": "l"}, 5]}
	SceneFlow.normalize(raw)
	check(not str(raw["id"]).is_empty() and raw["mode"] == "auto" and raw["enabled"] == true and raw["once"] == true, "(A) normalize: id, mode, flags")
	eq(raw["when"], [{"type": "round", "round": 1}], "(A) normalize: condition filled, junk dropped")
	eq(raw["then"], [{"type": "light", "light_id": "l", "on": true}], "(A) normalize: effect filled, junk dropped")
	var list: Array = [_trap(), "x", _horn()]
	SceneFlow.normalize_all(list)
	eq(list.size(), 2, "(A) normalize_all drops non-dictionaries")
	eq(SceneFlow.find(list, "horn")["name"], "Horn", "(A) find")
	eq(SceneFlow.areas_with_triggers(list).keys(), ["bridge"], "(A) areas with triggers (lightning badges)")
	eq(SceneFlow.triggers_of_area(list, "bridge").size(), 1, "(A) triggers of an area")
	var copy: Array = [_trap(), _horn()]
	eq(SceneFlow.remap_refs(copy, {"reinf": "reinf2", "bridge": "bridge2"}), 2, "(A) remap_refs: two references")
	eq([copy[0]["when"][0]["area_id"], copy[1]["then"][0]["group_id"]], ["bridge2", "reinf2"], "(A) …point at the new ids")
	check(SceneFlow.is_dice("2d6") and SceneFlow.is_dice("1d8 + 2") and SceneFlow.is_dice("3") and SceneFlow.is_dice("2W6"), "(A) dice expressions")
	check(not SceneFlow.is_dice("lots") and not SceneFlow.is_dice("2d") and not SceneFlow.is_dice(""), "(A) no dice expressions")

# ---------------------------------------------------------------- B

func _b_describe() -> void:
	var names := SceneFlow.names_from(_scene(), _doc())
	eq((names["areas"] as Dictionary).get("attic"), "Attic", "(B) names: areas of every level")
	eq((names["doors"] as Dictionary).get("gate"), "Mill gate", "(B) names: doors")
	eq((names["lights"] as Dictionary).get("lantern"), "Bridge lantern", "(B) names: lights")
	eq((names["map_sounds"] as Dictionary).get("river"), "River", "(B) names: sound sources")
	eq((names["groups"] as Dictionary).get("reinf"), "Reinforcements", "(B) names: groups")
	eq((names["handouts"] as Dictionary).get("letter"), "Letter", "(B) names: handouts")
	var trap := _trap()
	var horn := _horn()
	eq(SceneFlow.describe_when(trap, names), "A player character enters “Bridge middle”", "(B) en: enter area")
	eq(SceneFlow.describe_when(horn, names), "By hand or round 3 reached", "(B) en: two conditions")
	var fx := SceneFlow.describe_effect(trap["then"][0], names)
	eq(fx["label"], "Trap: DEX saving throw DC 12", "(B) en: trap label")
	eq(fx["sub"], "2d6 Bludgeoning on a failure · half damage on a success", "(B) en: trap damage")
	eq(fx["detect"], "Detect: Wisdom (Perception) DC 14", "(B) en: trap detection")
	eq(SceneFlow.describe_then(horn, names), "Group “Reinforcements” appears\nStart combat\nPlay sound “Sound”", "(B) en: effects (an unknown library sound)")
	var lt := SceneFlow.new_effect("light")
	lt["light_id"] = "lantern"
	eq(SceneFlow.describe_effect(lt, names)["label"], "Light “Bridge lantern” on", "(B) en: light")
	var dr := SceneFlow.new_effect("door")
	dr["door_id"] = "gate"
	dr["state"] = 2
	eq(SceneFlow.describe_effect(dr, names)["label"], "Lock door “Mill gate”", "(B) en: door")
	eq(SceneFlow.describe_effect(SceneFlow.new_effect("handout"), names)["label"], "Show handout “(not chosen)”", "(B) en: nothing chosen yet")
	var ra := SceneFlow.new_effect("read_aloud")
	ra["text"] = "The planks creak.\nSecond line"
	eq(SceneFlow.describe_effect(ra)["sub"], "The planks creak.", "(B) en: read-aloud excerpt = first line")
	eq(SceneFlow.describe_who(trap["when"][0]), "Counts: player characters · not NPCs or enemies", "(B) who counts")
	eq(SceneFlow.describe_event({"type": "enter_area", "area_id": "east", "token": {"name": "Ayla"}}, names), "Ayla enters “East bank”", "(B) event text")
	var night := SceneFlow.new_trigger("Lantern on", "time")
	# German
	I18n.setup("de")
	if I18n.language == "de":
		eq(SceneFlow.describe_when(horn, names), "Von Hand oder Runde 3 erreicht", "(B) de: two conditions")
		eq(SceneFlow.describe_when(trap, names), "Eine Spielfigur betritt „Bridge middle“", "(B) de: enter area")
		eq(SceneFlow.describe_when(night, names), "Nachtzeit beginnt", "(B) de: night")
		# P8: a condition after "oder" — articles and "Von" lower-case, nouns stay
		var two := {"when": [{"type": "combat_end"}, {"type": "enter_area", "area_id": "bridge", "who": "pc"}, {"type": "manual"}]}
		eq(SceneFlow.describe_when(two, names), "Kampfende oder eine Spielfigur betritt „Bridge middle“ oder von Hand", "(B) de P8: mid-sentence forms")
		eq(SceneFlow.mid_sentence("Runde 3 erreicht"), "Runde 3 erreicht", "(B) de P8: a noun keeps its capital")
		eq(SceneFlow.mid_sentence("Die Szene beginnt"), "die Szene beginnt", "(B) de P8: the article goes lower-case")
		var de := SceneFlow.describe_effect(trap["then"][0], names)
		eq(de["label"], "Falle: GES-Rettungswurf SG 12", "(B) de: trap label")
		eq(de["sub"], "2W6 Wucht bei Misserfolg · halber Schaden bei Erfolg", "(B) de: trap damage")
		eq(de["detect"], "Entdecken: Weisheit (Wahrnehmung) SG 14", "(B) de: detection")
		eq(SceneFlow.mode_label("confirm"), "Mit Bestätigung", "(B) de: mode label")
		eq(SceneFlow.mode_help("manual"), "Nur über den Knopf in der Spielansicht.", "(B) de: mode help")
		# every label table has German
		var keys := PackedStringArray()
		for tbl: Dictionary in [SceneFlow.MODE_LABELS, SceneFlow.MODE_HELP, SceneFlow.WHEN_LABELS, SceneFlow.THEN_LABELS,
				SceneFlow.PHASE_BEGINS, SceneFlow.PHASE_LABELS, SceneFlow.SAVE_LABELS, SceneFlow.ABILITY_NAMES, SceneFlow.DAMAGE_LABELS,
				SceneFlow.DOOR_STATES]:
			for k: Variant in tbl:
				keys.append(str(tbl[k]))
		for k: String in SceneFlow.DETECT_SKILLS:
			keys.append(str(SceneFlow.DETECT_SKILLS[k][0]))
		eq(I18n.missing("de", keys), PackedStringArray(), "(B) de: every label of the flow tables is translated")
	else:
		check(false, "(B) the German catalogs are not available")
	I18n.setup("en")
	# icons exist
	for tbl: Dictionary in [SceneFlow.WHEN_ICONS, SceneFlow.THEN_ICONS, SceneFlow.PHASE_ICONS]:
		for k: Variant in tbl:
			check(UI.has_icon(str(tbl[k])), "(B) icon %s exists" % str(tbl[k]))

# ---------------------------------------------------------------- C

func _c_validate() -> void:
	var names := SceneFlow.names_from(_scene(), _doc())
	eq(SceneFlow.validate(_trap(), names), [], "(C) a complete trap trigger is fine")
	eq(SceneFlow.validate(_horn(), names), [], "(C) the horn trigger is fine")
	var empty := SceneFlow.new_trigger("x", "")
	eq(SceneFlow.validate(empty, names), ["It has no condition.", "It does nothing yet – add an effect."], "(C) nothing at all")
	var t := SceneFlow.new_trigger("x", "enter_area")
	var bad_light := SceneFlow.new_effect("light")
	bad_light["light_id"] = "gone"
	var bad_trap := SceneFlow.new_effect("trap")
	bad_trap["damage"] = "lots"
	bad_trap["dc"] = 0
	t["then"] = [SceneFlow.new_effect("read_aloud"), bad_light, bad_trap, SceneFlow.new_effect("group_appears")]
	var p := SceneFlow.validate(t, names)
	for want: String in ["Choose the area to enter.", "The read-aloud text is empty.", "The light no longer exists.",
			"The DC must be 1 or more.", "The damage is no dice roll (for example 2d6 + 1).", "Choose a group."]:
		check(p.has(want), "(C) problem “%s” (%s)" % [want, str(p)])
	t["when"][0]["area_id"] = "nowhere"
	check(SceneFlow.validate(t, names).has("The area of the condition no longer exists."), "(C) an area that is gone")
	check(not SceneFlow.validate(t, {}).has("The area of the condition no longer exists."), "(C) without names no id is checked")
	var r := SceneFlow.new_trigger("x", "round")
	r["when"][0]["round"] = 0
	r["then"] = [SceneFlow.new_effect("start_combat")]
	eq(SceneFlow.validate(r, names), ["The round must be 1 or more."], "(C) round 0")

# ---------------------------------------------------------------- D

func _d_areas() -> void:
	var d := _doc()
	var up := str(MapLevels.ids(d)[1])
	eq(SceneFlow.areas_at(d, "", Vector2(900, 700)), ["bridge"], "(D) the bridge (west of the bank)")
	eq(SceneFlow.areas_at(d, "main", Vector2(1100, 700)), ["east", "bridge"], "(D) two areas overlap, map order")
	eq(SceneFlow.areas_at(d, "", Vector2(100, 100)), [], "(D) nothing on the active level at the attic's spot")
	eq(SceneFlow.areas_at(d, up, Vector2(100, 100)), ["attic"], "(D) the attic on the other level")
	eq(SceneFlow.areas_entered(d, "", Vector2(900, 700), Vector2(1100, 700)), ["east"], "(D) entering the east bank only")
	eq(SceneFlow.areas_entered(d, "", Vector2(1100, 700), Vector2(1500, 700)), [], "(D) moving inside an area enters nothing")
	eq(SceneFlow.areas_at({}, "", Vector2.ZERO), [], "(D) no document")

# ---------------------------------------------------------------- E

func _e_matches() -> void:
	var trap := _trap()
	var any := SceneFlow.new_trigger("anyone", "enter_area")
	any["id"] = "any"
	any["when"][0]["area_id"] = "bridge"
	any["when"][0]["who"] = "any"
	var horn := _horn()
	var night := SceneFlow.new_trigger("Lantern on", "time")
	night["id"] = "night"
	var end := SceneFlow.new_trigger("After", "combat_end")
	end["id"] = "end"
	var start := SceneFlow.new_trigger("Start", "scene_start")
	start["id"] = "start"
	var list: Array = [trap, any, horn, night, end, start]
	var ids := func(a: Array) -> Array: return a.map(func(t: Dictionary) -> String: return str(t["id"]))
	eq(ids.call(SceneFlow.matches(list, {"type": "enter_area", "area_id": "bridge", "token": {"kind": "pc"}})), ["planks", "any"], "(E) a PC enters the bridge")
	eq(ids.call(SceneFlow.matches(list, {"type": "enter_area", "area_id": "bridge", "token": {"kind": "marker"}})), ["planks", "any"], "(E) the party marker counts as the party")
	eq(ids.call(SceneFlow.matches(list, {"type": "enter_area", "area_id": "bridge", "token": {"kind": "monster"}})), ["any"], "(E) an enemy only fires “any figure”")
	eq(ids.call(SceneFlow.matches(list, {"type": "enter_area", "area_id": "east", "token": {"kind": "pc"}})), [], "(E) another area")
	eq(ids.call(SceneFlow.matches(list, {"type": "round", "round": 3})), ["horn"], "(E) round 3")
	eq(ids.call(SceneFlow.matches(list, {"type": "round", "round": 4})), [], "(E) round 4 without from")
	eq(ids.call(SceneFlow.matches(list, {"type": "round", "round": 5, "from": 2})), ["horn"], "(E) the counter jumped past 3")
	eq(ids.call(SceneFlow.matches(list, {"type": "round", "round": 5, "from": 4})), [], "(E) already past 3")
	eq(ids.call(SceneFlow.matches(list, {"type": "time", "phase": "night"})), ["night"], "(E) night")
	eq(ids.call(SceneFlow.matches(list, {"type": "time", "phase": "day"})), [], "(E) day")
	eq(ids.call(SceneFlow.matches(list, {"type": "combat_end"})), ["end"], "(E) combat end")
	eq(ids.call(SceneFlow.matches(list, {"type": "scene_start"})), ["start"], "(E) scene start")
	eq(ids.call(SceneFlow.matches(list, {"type": "manual"})), [], "(E) a manual event without a trigger id")
	eq(ids.call(SceneFlow.matches(list, {"type": "manual", "trigger_id": "planks"})), ["planks"], "(E) a manual event runs any trigger by id")
	eq(ids.call(SceneFlow.matches(list, {"type": "enter_area", "area_id": "bridge", "token": {"kind": "pc"}}, {"planks": 1})), ["any"], "(E) a once-trigger that fired is used up")
	eq(ids.call(SceneFlow.matches(list, {"type": "manual", "trigger_id": "planks"}, {"planks": 1})), [], "(E) …also for its button")
	trap["once"] = false
	eq(ids.call(SceneFlow.matches(list, {"type": "enter_area", "area_id": "bridge", "token": {"kind": "pc"}}, {"planks": 3})), ["planks", "any"], "(E) not once: fires again")
	eq(ids.call(SceneFlow.matches(list, {"type": "enter_area", "area_id": "bridge", "token": {"kind": "pc"}}, {}, ["planks"])), ["any"], "(E) never in this scene")
	any["enabled"] = false
	eq(ids.call(SceneFlow.matches(list, {"type": "enter_area", "area_id": "bridge", "token": {"kind": "monster"}})), [], "(E) disabled")

# ---------------------------------------------------------------- F

func _f_runner() -> void:
	var host := Host.new()
	var trap := _trap()
	trap["mode"] = "auto"
	var read := SceneFlow.new_trigger("Arrival", "enter_area")
	read["id"] = "arrival"
	read["when"][0]["area_id"] = "east"
	var ra := SceneFlow.new_effect("read_aloud")
	ra["text"] = "Mira waves."
	var mu := SceneFlow.new_effect("music")
	mu["sound_id"] = "tension"
	read["then"] = [ra, mu]
	var horn := _horn()
	var lantern := SceneFlow.new_trigger("Lantern on", "time")
	lantern["id"] = "lantern"
	var lt := SceneFlow.new_effect("light")
	lt["light_id"] = "lantern"
	lantern["then"] = [lt]
	lantern["once"] = false
	var after := SceneFlow.new_trigger("Fight starts", "combat_start")
	after["id"] = "after"
	var note := SceneFlow.new_effect("gm_note")
	note["text"] = "They flee at half HP."
	after["then"] = [note]
	var triggers: Array = [trap, read, horn, lantern, after]
	var r := SceneFlowRunner.new(host, triggers)
	host.runner = r
	var pc := {"kind": "pc", "name": "Ayla"}
	# auto
	var res := r.handle({"type": "enter_area", "area_id": "bridge", "token": pc})
	eq(res.size(), 1, "(F) auto: one trigger")
	eq(str(res[0]["status"]), "ran", "(F) auto: ran")
	eq(host.seen, ["trap:12:Ayla"], "(F) auto: the trap went to the host with the token")
	eq(r.fired, {"planks": 1}, "(F) auto: counted")
	eq(r.handle({"type": "enter_area", "area_id": "bridge", "token": pc}), [], "(F) once: not again")
	# confirm: yes
	res = r.handle({"type": "enter_area", "area_id": "east", "token": pc})
	eq(str(res[0]["status"]), "asked", "(F) confirm: asked")
	eq(host.confirm_calls.size(), 1, "(F) confirm: the host asks")
	eq(str(r.handle({"type": "enter_area", "area_id": "east", "token": pc})[0]["status"]), "pending", "(F) confirm: one question at a time")
	eq(host.confirm_calls.size(), 1, "(F) …no second question")
	(host.confirm_calls[0]["later"] as Callable).call()
	check(r.pending.is_empty() and not r.fired.has("arrival"), "(F) later: nothing ran, the question is closed")
	r.handle({"type": "enter_area", "area_id": "east", "token": pc})
	eq(host.confirm_calls.size(), 2, "(F) later: the next entry asks again")
	(host.confirm_calls[1]["yes"] as Callable).call()
	eq(host.seen.slice(1), ["read:Mira waves.", "music:tension"], "(F) yes: the effects in order")
	eq(int(r.fired.get("arrival", 0)), 1, "(F) yes: counted")
	# confirm: never
	read["once"] = false
	r.handle({"type": "enter_area", "area_id": "east", "token": pc})
	(host.confirm_calls[2]["never"] as Callable).call()
	check(r.never.has("arrival"), "(F) never: silenced for this scene")
	eq(r.handle({"type": "enter_area", "area_id": "east", "token": pc}), [], "(F) never: no more questions")
	# manual mode: its condition only marks it due; the button runs it; an effect's event waits for the trigger
	host.seen.clear()
	res = r.handle({"type": "round", "round": 3})
	eq(str(res[0]["status"]), "due", "(F) manual mode: round 3 marks it due")
	check(r.due.has("horn") and host.due_calls == ["horn"], "(F) …the host highlights its button")
	eq(host.seen, [], "(F) …and nothing ran")
	eq(r.manual_triggers().map(func(t: Dictionary) -> String: return str(t["id"])), ["horn"], "(F) the triggers with a button")
	res = r.handle({"type": "manual", "trigger_id": "horn"})
	eq(str(res[0]["status"]), "ran", "(F) the button runs it")
	eq(host.seen, ["group:reinf", "combat", "sound:horn-snd", "note:They flee at half HP."], "(F) combat_start raised by an effect runs after the trigger's effects")
	check(not r.due.has("horn") and int(r.fired.get("after", 0)) == 1, "(F) bookkeeping after the button")
	eq(r.manual_triggers(), [], "(F) a used-up trigger has no button any more")
	# not once: runs every time
	r.handle({"type": "time", "phase": "night"})
	r.handle({"type": "time", "phase": "night"})
	eq(int(r.fired.get("lantern", 0)), 2, "(F) not once: twice")
	# state
	var st := r.export_state()
	eq(st, {"fired": {"planks": 1, "arrival": 1, "horn": 1, "after": 1, "lantern": 2}, "never": ["arrival"]}, "(F) export_state")
	var r2 := SceneFlowRunner.new(host, triggers, JSON.parse_string(JSON.stringify(st)))
	eq(r2.export_state(), st, "(F) load_state after a JSON round trip")
	eq(r2.handle({"type": "enter_area", "area_id": "bridge", "token": pc}), [], "(F) the loaded state keeps the trap used up")
	r2.reset()
	eq(r2.export_state(), {"fired": {}, "never": []}, "(F) reset")
	# force (the editor's "Test now") and a host without methods
	var r3 := SceneFlowRunner.new(TextHost.new(), triggers, st)
	var out := r3.run_trigger(read, {}, true)
	eq(out, [{"type": "read_aloud", "ok": true}, {"type": "music", "ok": false}], "(F) force runs a silenced trigger; a missing host method = ok false")
	eq(r3.run_trigger(read), [], "(F) without force a silenced trigger does not run")
	var r4 := SceneFlowRunner.new(null, triggers)
	eq(r4.handle({"type": "enter_area", "area_id": "east", "token": pc})[0]["status"], "asked", "(F) without a host the question stays open")
	eq(r4.answer("arrival", "yes"), [{"type": "read_aloud", "ok": false}, {"type": "music", "ok": false}], "(F) answer(yes) runs it")
	var disabled := SceneFlow.new_trigger("off", "scene_start")
	disabled["enabled"] = false
	var r5 := SceneFlowRunner.new(host, [disabled])
	eq(r5.handle({"type": "scene_start"}), [], "(F) a disabled trigger never runs")
