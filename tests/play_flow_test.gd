extends Node
## Scene editor P7 — Play runs the scene's flow (PlayFlow / PlayFlowStart / PlayFlowOverlay / PlayFlowSection, quick
## bar in play) — headless:
##   DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd -- res://tests/play_flow_test.gd
## A  first start: the party on the start points in party_order (the rest next to the last star, not at the party
##    marker), figures of hidden groups hidden, hp_roll figures rolled, music_autostart, "the scene starts" trigger
## B  a pc figure enters an area: auto trigger (read-aloud card + "Show on the TV", music), once; a trigger for "any
##    figure" that is not once fires on every entry; an enemy does not fire a pc-only area; moves while Play loads fire
##    nothing
## C  "With confirmation": the banner (title / detail as in the preview, EN + DE), Later asks again, Trigger runs it
##    (trap card: Roll saving throws → the save card, Roll damage), Never in this scene (no question any more)
## D  "By hand" + round reached: combat starts (combat-start trigger, combat music), round 3 marks the trigger due
##    (accent button in the side panel), its button runs it: hidden group appears and joins the running fight (one
##    initiative for the group), horn sound; combat ends: door, revealed area, map sound source, GM note, handout,
##    the music before the fight comes back
## E  time of day: the campaign's phase changes to night → light on (another campaign: nothing)
## F  group appears + start combat outside a fight: "Start a fight" opens with the new figures ticked; start combat alone
## G  fired / never are saved in state.json ("flow") and survive a restart (no new "scene starts", no second entry fire)
## H  "Reset scene" clears them (the initiative cleared by the reset is no "combat ends"), the party stands on the stars
## I  the quick bar in play: grid = this scene's grid switch (map file unchanged), snap / animation = view settings,
##    select / pan / fit, ⇧G keeps it in sync
## J  "Edit scene": Play saves, the scene editor opens the running scene and the TV holds its picture while it shows
## K  P8 fixes: combat music with nothing (or a paused track) before stops at combat end; a figure taking stairs enters
##    the areas under it on its new level; one move entering two "fight" areas asks once (one "Start a fight"; a
##    request while it is open joins the fight it starts); a stale "Start a fight" adds its figures to a running fight
##    without dropping anyone; a trap set off by the party marker: the selection / the party's characters save, not the
##    marker; a reload drops a pending fight request; the tool hint and the banner stack do not overlap (also 1099×680)
## (A) also: the rest of the party is placed next to the last star on this side of its walls (P8)

var failures := 0
var checks := 0
var mid := ""
var cid := ""
var sid := ""
var pv: PlayView
var _navs: Array = []
var _saves := 0
var _creature := ""
var _river := ""
var _tense := ""
var _combat := ""
var _horn := ""
var _chars := {}   # name -> id

const STAR1 := [250.0, 1050.0]
const STAR2 := [350.0, 1050.0]
const MARKER := [1850.0, 1350.0]
const IN_EAST := [1150.0, 350.0]
const OUT_EAST := [850.0, 950.0]
const IN_BRIDGE := [650.0, 750.0]
const OUT_BRIDGE := [650.0, 950.0]


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s (got %s, want %s)" % [msg, str(a), str(b)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _on_nav(id: String, args: Dictionary) -> void:
	_navs.append([id, args])


func _on_saves(_res: Dictionary) -> void:
	_saves += 1


func _rect(id: String, name: String, x0: float, y0: float, x1: float, y1: float) -> Dictionary:
	var r := Model.region(name)
	r["id"] = id
	r["points"] = [[x0, y0], [x1, y0], [x1, y1], [x0, y1]]
	return r


func _tok(id: String, name: String, group_id: String, pos: Array, extra: Dictionary = {}) -> Dictionary:
	var t := Model.token(name)
	t["id"] = id
	t["kind"] = "monster"
	t["disposition"] = "hostile"
	t["creature_id"] = _creature
	t["pos"] = pos
	t["hp"] = 11
	t["hp_max"] = 11
	t["group_id"] = group_id
	t["vision"] = {"enabled": false, "range": 0.0, "darkvision": 0.0}
	t.merge(extra, true)
	return t


func _trigger(id: String, name: String, mode: String, when: Array, then: Array, once: bool = true) -> Dictionary:
	return {"id": id, "name": name, "enabled": true, "mode": mode, "once": once, "when": when, "then": then}


func _flow() -> PlayFlow:
	return Play.flow


func _fired(id: String) -> int:
	return int(_flow().runner.fired.get(id, 0))


func _pc(name: String) -> Dictionary:
	for e: Dictionary in MapLevels.all_tokens(Play.active_map()):
		if str((e["token"] as Dictionary).get("character_id", "")) == str(_chars.get(name, "-")):
			return e["token"]
	return {}


func _move(id: String, pos: Array) -> void:
	Play.get_view().move_token(id, Vector2(pos[0], pos[1]))
	_flow().flush_events()


func _cards(kind: String) -> Array:
	return _flow().cards.filter(func(c: Dictionary) -> bool: return str(c["kind"]) == kind)


func _start() -> void:
	Play.start_scene(Campaigns.find_scene(sid))
	await frames(4)


func run() -> void:
	await Library.wait_idle()
	I18n.setup("en")
	get_tree().root.size = Vector2i(1280, 760)
	get_tree().root.theme = AppTheme.build()
	App.navigate_requested.connect(_on_nav)
	Play.saves_rolled.connect(_on_saves)
	# ---- library: a creature with hit dice, music and sounds
	_creature = str(Library.create_item("creature", "Bandit", {"doc": {"name": "Bandit", "abilities": {"dex": 14},
		"hp": 11, "ac": 12, "hit_dice": "2d4+100"}})["id"])
	_river = str(Library.create_item("sound", "River (day)", {"category": "music"})["id"])
	_tense = str(Library.create_item("sound", "Tension", {"category": "music"})["id"])
	_combat = str(Library.create_item("sound", "Combat – bandits", {"category": "music"})["id"])
	_horn = str(Library.create_item("sound", "Horn", {"category": "sfx"})["id"])
	# ---- the map file: a lantern (off), the mill gate (closed door), a bell (manual sound source, off)
	var doc := Model.map("River crossing", 2000, 1500)
	var lamp := Model.light()
	lamp["id"] = "lantern"
	lamp["name"] = "Bridge lantern"
	lamp["pos"] = [600.0, 550.0]
	lamp["enabled"] = false
	doc["lights"] = [lamp]
	var gate := Model.wall()
	gate["id"] = "gate"
	gate["name"] = "Mill gate"
	gate["points"] = [[1600.0, 900.0], [1700.0, 900.0]]
	gate["door"] = Model.DOOR_DOOR
	gate["door_state"] = Model.DOOR_CLOSED
	# P8: a pocket of move walls on the right of ★2 — the rest of the party must not land behind them
	var pocket: Array = []
	for seg: Array in [[[400.0, 1000.0], [400.0, 1100.0]], [[330.0, 1000.0], [400.0, 1000.0]], [[330.0, 1100.0], [400.0, 1100.0]]]:
		var w := Model.wall()
		w["points"] = seg
		pocket.append(w)
	doc["walls"] = [gate] + pocket
	var bell := Model.sound("")
	bell["id"] = "bell"
	bell["name"] = "Bell"
	bell["pos"] = [1000.0, 1200.0]
	bell["trigger"] = "manual"
	bell["enabled"] = false
	doc["sounds"] = [bell]
	var marker := Model.token("Party")
	marker["id"] = "marker"
	marker["kind"] = "marker"
	marker["pos"] = MARKER
	doc["tokens"] = [marker]
	mid = str(Library.create_item("map", "River crossing", {"doc": doc})["id"])
	Library.flush()
	var h0 := FileAccess.get_md5(Library.doc_path(mid))
	# ---- campaign: three characters, a scene set up in the scene editor
	var c := Campaigns.create_campaign("Curse of Greywatch")
	cid = str(c["id"])
	for nm in ["Brom", "Lysa", "Kael"]:
		var ch := Model.character(nm)
		Campaigns.save_character(ch)
		(c["character_ids"] as Array).append(ch["id"])
		_chars[nm] = str(ch["id"])
	Campaigns.save_campaign(c)
	var se := Campaigns.create_session(cid, "Session 4")
	var sc := Campaigns.create_scene(cid, str(se["id"]), "Ambush at the bridge")
	sc["map_id"] = mid
	sid = str(sc["id"])
	var gb := Model.scene_group("Bandits at the bank")
	gb["id"] = "g_bank"
	var gr := Model.scene_group("Reinforcements")
	gr["id"] = "g_reinf"
	gr["visible"] = false
	var ga := Model.scene_group("Ambushers")
	ga["id"] = "g_ambush"
	ga["visible"] = false
	ga["combat_on_appear"] = true
	sc["groups"] = [gb, gr, ga]
	sc["start_points"] = [Model.start_point(Vector2(STAR1[0], STAR1[1])), Model.start_point(Vector2(STAR2[0], STAR2[1]))]
	sc["party_order"] = [_chars["Lysa"], _chars["Brom"]]
	var handout := Model.handout("Map of the camp")
	handout["id"] = "h_camp"
	sc["handouts"] = [handout]
	sc["playlist"] = [_river]
	sc["music_autostart"] = true
	sc["combat_music"] = _combat
	sc["triggers"] = [
		_trigger("t_open", "Opening", "auto", [{"type": "scene_start"}], [{"type": "gm_note", "text": "Welcome to the bridge"}]),
		_trigger("t_arrival", "Arrival at the east bank", "auto", [{"type": "enter_area", "area_id": "east", "who": "pc"}],
			[{"type": "read_aloud", "text": "The river roars."}, {"type": "music", "sound_id": _tense}]),
		_trigger("t_splash", "Splash", "auto", [{"type": "enter_area", "area_id": "east", "who": "any"}],
			[{"type": "sound", "sound_id": _horn, "map_sound_id": ""}], false),
		_trigger("t_planks", "Rotten planks", "confirm", [{"type": "enter_area", "area_id": "bridge", "who": "pc"}],
			[{"type": "trap", "save": "dex", "dc": 12, "damage": "2d6", "damage_type": "bludgeoning", "half": true,
				"detect_skill": "perception", "detect_dc": 14}]),
		_trigger("t_horn", "Horn", "manual", [{"type": "manual"}, {"type": "round", "round": 3}],
			[{"type": "group_appears", "group_id": "g_reinf"}, {"type": "start_combat"}, {"type": "sound", "sound_id": _horn, "map_sound_id": ""}]),
		_trigger("t_battle", "Battle cry", "auto", [{"type": "combat_start"}], [{"type": "read_aloud", "text": "Battle!"}]),
		_trigger("t_over", "After the fight", "auto", [{"type": "combat_end"}], [
			{"type": "door", "door_id": "gate", "state": 1}, {"type": "reveal_area", "area_id": "cellar"},
			{"type": "sound", "sound_id": "", "map_sound_id": "bell"}, {"type": "gm_note", "text": "Loot the camp"},
			{"type": "handout", "handout_id": "h_camp"}]),
		_trigger("t_lantern", "Lantern on", "auto", [{"type": "time", "phase": "night"}], [{"type": "light", "light_id": "lantern", "on": true}]),
		_trigger("t_ambush", "Ambush", "manual", [{"type": "manual"}], [{"type": "group_appears", "group_id": "g_ambush"}]),
		_trigger("t_fight", "Fight", "manual", [{"type": "manual"}], [{"type": "start_combat"}]),
	]
	Campaigns.save_scene(sc)
	# the scene's own figures and areas live in its overlay (as the scene editor writes them)
	var sdir := Campaigns.scene_dir(sc)
	var comp := MapOverlay.compose(Library.load_doc(mid), sdir, mid)
	var d: Dictionary = comp["doc"]
	(d["regions"] as Array).append_array([_rect("east", "East bank", 1000, 200, 1400, 600),
		_rect("bridge", "Bridge middle", 500, 600, 700, 800), _rect("cellar", "Cellar", 1600, 1000, 1900, 1300)])
	(d["tokens"] as Array).append_array([
		_tok("b1", "Bandit 1", "g_bank", [850.0, 350.0], {"hp_roll": true}),
		_tok("b2", "Bandit 2", "g_bank", [850.0, 450.0]),
		_tok("r1", "Thug 1", "g_reinf", [150.0, 150.0]),
		_tok("r2", "Thug 2", "g_reinf", [250.0, 150.0]),
		_tok("a1", "Ambusher", "g_ambush", [1750.0, 250.0]),
	])
	MapOverlay.save_file(sdir, MapOverlay.diff(comp["base"], d, {"scene_dir": sdir, "base_id": mid,
		"base_sig": MapOverlay.file_sig(Library.doc_path(mid))}))

	await _start()
	pv = PlayView.new()
	pv.size = Vector2(1280, 760)
	add_child(pv)
	await frames(6)
	await _test_a()
	await _test_b()
	await _test_c()
	await _test_d()
	await _test_e()
	await _test_f()
	await _test_g()
	await _test_h()
	await _test_i(h0)
	await _test_k()
	await _test_j()
	eq(FileAccess.get_md5(Library.doc_path(mid)), h0, "the map file was never written")
	pv.queue_free()
	Play.stop()
	get_tree().root.theme = null
	await frames(2)
	print("play_flow_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ================================================================ A first start

func _test_a() -> void:
	check(Play.is_running() and Play.has_map(), "(A) the scene runs")
	var lysa := _pc("Lysa")
	var brom := _pc("Brom")
	var kael := _pc("Kael")
	check(not lysa.is_empty() and not brom.is_empty() and not kael.is_empty(), "(A) every character got a token")
	eq(Store.v2(lysa.get("pos")), Vector2(STAR1[0], STAR1[1]), "(A) Lysa (party_order 1) stands on ★1")
	eq(Store.v2(brom.get("pos")), Vector2(STAR2[0], STAR2[1]), "(A) Brom (party_order 2) stands on ★2")
	var kp := Store.v2(kael.get("pos"))
	check(kp.distance_to(Vector2(STAR2[0], STAR2[1])) > 50.0 and kp.distance_to(Vector2(STAR2[0], STAR2[1])) < 250.0
		and kp.distance_to(Vector2(STAR1[0], STAR1[1])) > 50.0, "(A) Kael (the rest) stands next to the last star (%s)" % str(kp))
	check(kp.distance_to(Vector2(MARKER[0], MARKER[1])) > 500.0, "(A) nobody stands at the party marker")
	check(is_equal_approx(kp.x, 250.0), "(A) P8: Kael is not placed behind the walls right of ★2 (%s)" % str(kp))
	check(bool(Play.find_token("r1").get("hidden", false)) and bool(Play.find_token("r2").get("hidden", false)),
		"(A) the hidden group's figures are hidden")
	check(bool(Play.find_token("a1").get("hidden", false)), "(A) the ambushers are hidden")
	check(not bool(Play.find_token("b1").get("hidden", false)), "(A) the visible group's figures are visible")
	var hp := int(Play.find_token("b1").get("hp", 0))
	check(hp >= 102 and hp <= 108 and int(Play.find_token("b1").get("hp_max", 0)) == hp, "(A) hp_roll: hit points rolled from 2d4+100 (%d)" % hp)
	eq(int(Play.find_token("b2").get("hp", 0)), 11, "(A) without hp_roll the hit points stay")
	eq(Play.audio.music.current(), _river, "(A) music_autostart: the scene's playlist plays")
	eq(_fired("t_open"), 1, "(A) the scene start trigger fired once")
	check(_cards("note").any(func(c: Dictionary) -> bool: return str(c["text"]) == "Welcome to the bridge"), "(A) its GM note card is shown")
	check(Play.export_state().get("flow") is Dictionary, "(A) the play state has a flow section")
	# the side panel section lists the triggers
	var panel: Node = pv.find_children("*", "PlayInitiativePanel", true, false)[0]
	var sec: PlayFlowSection = panel.find_child("FlowSection", true, false)
	await frames(2)
	check(sec != null and sec.visible, "(A) the initiative tab shows “Triggers of this scene”")
	check(sec != null and sec.find_child("FlowRow_t_horn", true, false) != null and sec.find_child("Fire_t_horn", true, false) != null,
		"(A) a manual trigger has its row and button")
	check(sec != null and sec.find_child("Fire_t_lantern", true, false) == null and sec.find_child("FlowRow_t_lantern", true, false) != null,
		"(A) an automatic trigger has a row without a button")
	var fire_open: Button = sec.find_child("Fire_t_horn", true, false) if sec != null else null
	check(fire_open != null and fire_open.text == "Trigger now" and not fire_open.disabled, "(A) the button says “Trigger now”")

# ================================================================ B area entered

func _test_b() -> void:
	var brom := str(_pc("Brom").get("id", ""))
	_move(brom, IN_EAST)
	eq(_fired("t_arrival"), 1, "(B) a pc entering the area fires the automatic trigger")
	eq(_fired("t_splash"), 1, "(B) the 'any figure' trigger fired too")
	var ra := _cards("read_aloud")
	check(ra.size() == 1 and str(ra[0]["text"]) == "The river roars." and str(ra[0]["title"]) == "Arrival at the east bank",
		"(B) the read-aloud card for the GM")
	eq(Play.audio.music.current(), _tense, "(B) the music effect plays")
	check(_flow().log_lines.any(func(l: Dictionary) -> bool: return str(l["text"]).begins_with("Arrival at the east bank:")), "(B) a log line")
	await frames(2)
	var card: Control = pv.flow_overlay().find_child("Card_" + str(ra[0]["id"]), true, false)
	check(card != null, "(B) the card is on the map")
	var tv: Button = card.find_child("ShowOnTv", true, false) if card != null else null
	check(tv != null, "(B) it has “Show on the TV”")
	if tv != null:
		tv.pressed.emit()
	eq(str(Play.current_handout().get("text", "")), "The river roars.", "(B) Show on the TV shows the read-aloud text to the players")
	eq(str(Play.current_handout().get("caption", "-")), "", "(B) P8: … without the trigger's name as the TV caption")
	eq(str(Play.current_handout().get("title", "")), "Arrival at the east bank", "(B) … the GM's handout panel still names it")
	var close: Button = card.find_child("CloseCard", true, false) if card != null else null
	if close != null:
		close.pressed.emit()
	eq(_cards("read_aloud").size(), 0, "(B) × closes the card")
	# P8: a read-aloud card without text has nothing to show
	_flow().flow_read_aloud("", {"id": "t_empty", "name": "Secret plan"})
	var ec: Dictionary = _flow().cards.back()
	await frames(2)
	var enode: Control = pv.flow_overlay().find_child("Card_" + str(ec["id"]), true, false)
	var etv: Button = enode.find_child("ShowOnTv", true, false) if enode != null else null
	check(etv != null and etv.disabled, "(B) P8: an empty read-aloud card's “Show on the TV” is disabled")
	Play.clear_handout()
	_flow().show_card_on_tv(str(ec["id"]))
	check(Play.current_handout().is_empty(), "(B) P8: an empty card shows nothing on the TV (not the trigger's name)")
	_flow().dismiss_card(str(ec["id"]))
	# once: out and in again fires nothing; "any" (not once) fires again
	_move(brom, OUT_EAST)
	_move(brom, IN_EAST)
	eq(_fired("t_arrival"), 1, "(B) a once-trigger fires only once")
	eq(_fired("t_splash"), 2, "(B) a trigger that is not once fires again")
	# an enemy entering: "any" yes, a pc-only area no
	_move("b2", IN_EAST)
	eq(_fired("t_splash"), 3, "(B) an enemy fires an 'any figure' area")
	_move("b2", IN_BRIDGE)
	check(_flow().confirms.is_empty(), "(B) an enemy does not fire a pc-only area")
	_move("b2", [850.0, 450.0])
	# moves of one frame: one event per area
	_move(brom, OUT_EAST)
	var kael := str(_pc("Kael").get("id", ""))
	Play.get_view().move_token(brom, Vector2(1200, 400))
	Play.get_view().move_token(kael, Vector2(1300, 400))
	_flow().flush_events()
	eq(_fired("t_splash"), 4, "(B) two figures entering together fire one event")
	_move(kael, OUT_EAST)
	# nothing while Play loads
	_move(brom, OUT_EAST)
	Play._loading = true
	Play.get_view().move_token(brom, Vector2(IN_EAST[0], IN_EAST[1]))
	_flow().flush_events()
	Play._loading = false
	eq(_fired("t_splash"), 4, "(B) a move while Play loads fires nothing")
	_move(brom, OUT_EAST)

# ================================================================ C with confirmation

func _test_c() -> void:
	var lysa := str(_pc("Lysa").get("id", ""))
	_move(lysa, IN_BRIDGE)
	eq(_flow().confirms.size(), 1, "(C) entering the bridge asks")
	eq(_fired("t_planks"), 0, "(C) nothing ran yet")
	var q: Dictionary = _flow().confirms[0] if not _flow().confirms.is_empty() else {}
	eq(str(q.get("title", "")), "Lysa enters “Bridge middle” – trigger the trap “Rotten planks”?", "(C) the question as in the preview")
	check(str(q.get("detail", "")).begins_with("DEX saving throw DC 12 · 2d6 Bludgeoning on a failure"), "(C) its detail line (%s)" % str(q.get("detail", "")))
	eq(_flow().status_of(SceneFlow.find(_flow().triggers(), "t_planks")), "pending", "(C) the trigger waits for the answer")
	I18n.setup("de")
	eq(_flow().confirm_title(SceneFlow.find(_flow().triggers(), "t_planks"), {"name": "Brom"}, {"type": "enter_area", "area_id": "bridge"}),
		"Brom betritt „Bridge middle“ – Falle „Rotten planks“ auslösen?", "(C) German question")
	check(_flow().detail_of(SceneFlow.find(_flow().triggers(), "t_planks")).begins_with("GES-Rettungswurf SG 12 · 2W6 Wucht bei Misserfolg"),
		"(C) German detail (%s)" % _flow().detail_of(SceneFlow.find(_flow().triggers(), "t_planks")))
	I18n.setup("en")
	await frames(2)
	var box: Control = pv.flow_overlay().find_child("Confirm_t_planks", true, false)
	check(box != null, "(C) the banner is on the map")
	for n in ["Never", "Later", "Fire"]:
		check(box != null and box.find_child(n, true, false) != null, "(C) banner button %s" % n)
	var later: Button = box.find_child("Later", true, false) if box != null else null
	if later != null:
		later.pressed.emit()
	check(_flow().confirms.is_empty() and _fired("t_planks") == 0, "(C) Later closes the question, nothing ran")
	check(_flow().log_lines.any(func(l: Dictionary) -> bool: return str(l["text"]) == "“Rotten planks” postponed"), "(C) Later is logged")
	_move(lysa, OUT_BRIDGE)
	_move(lysa, IN_BRIDGE)
	eq(_flow().confirms.size(), 1, "(C) the next entry asks again")
	await frames(2)
	box = pv.flow_overlay().find_child("Confirm_t_planks", true, false)
	var fire: Button = box.find_child("Fire", true, false) if box != null else null
	if fire != null:
		fire.pressed.emit()
	eq(_fired("t_planks"), 1, "(C) Trigger runs it")
	var traps := _cards("trap")
	check(traps.size() == 1, "(C) the trap card")
	if traps.size() == 1:
		var tc: Dictionary = traps[0]
		check(str(tc["text"]).contains("DEX saving throw DC 12") and str(tc["text"]).contains("Detect: Wisdom (Perception) DC 14"), "(C) the card's lines")
		eq(str((tc["token"] as Dictionary).get("name", "")), "Lysa", "(C) the card knows who walked in")
		await frames(2)
		var cnode: Control = pv.flow_overlay().find_child("Card_" + str(tc["id"]), true, false)
		check(cnode != null and cnode.find_child("RollSaves", true, false) != null and cnode.find_child("RollDamage", true, false) != null,
			"(C) Roll saving throws / Roll damage buttons")
		var before := _saves
		var res := _flow().roll_trap_saves(str(tc["id"]))
		check(bool(res.get("ok", false)) and _saves == before + 1, "(C) Roll saving throws → the play view's save card")
		check((res.get("token_ids", PackedStringArray()) as PackedStringArray).has(lysa), "(C) Lysa saves")
		var dmg := _flow().roll_trap_damage(str(tc["id"]))
		check(bool(dmg.get("ok", false)) and int(dmg.get("total", 0)) >= 2 and int(dmg.get("total", 0)) <= 12, "(C) Roll damage rolls 2d6")
		_flow().dismiss_card(str(tc["id"]))
	# never
	_flow().reset_trigger("t_planks")
	eq(_fired("t_planks"), 0, "(C) Allow again")
	_move(lysa, OUT_BRIDGE)
	_move(lysa, IN_BRIDGE)
	eq(_flow().confirms.size(), 1, "(C) asks again after Allow again")
	_flow().answer("t_planks", "never")
	check(_flow().runner.never.has("t_planks") and _fired("t_planks") == 0, "(C) Never in this scene")
	eq(_flow().status_of(SceneFlow.find(_flow().triggers(), "t_planks")), "never", "(C) status never")
	_move(lysa, OUT_BRIDGE)
	_move(lysa, IN_BRIDGE)
	check(_flow().confirms.is_empty(), "(C) never asks again")
	_move(lysa, OUT_BRIDGE)

# ================================================================ D by hand, rounds, combat start / end

func _test_d() -> void:
	var ini := Play.initiative
	Play.add_party_to_initiative()
	ini.start()
	eq(_fired("t_battle"), 1, "(D) combat starts → the combat-start trigger")
	eq(Play.audio.music.current(), _combat, "(D) combat music takes over")
	eq(_flow().music_before, _tense, "(D) the track before is remembered")
	eq(_flow().status_of(SceneFlow.find(_flow().triggers(), "t_horn")), "ready", "(D) round 1: the horn is not due yet")
	var guard := 0
	while ini.round_no < 3 and guard < 30:
		ini.next_turn()
		guard += 1
	eq(ini.round_no, 3, "(D) round 3 reached")
	eq(_flow().status_of(SceneFlow.find(_flow().triggers(), "t_horn")), "due", "(D) a manual trigger's round condition marks it due")
	eq(_fired("t_horn"), 0, "(D) … but does not run it")
	var panel: Node = pv.find_children("*", "PlayInitiativePanel", true, false)[0]
	await frames(3)
	var btn: Button = panel.find_child("Fire_t_horn", true, false)
	check(btn != null and btn.theme_type_variation == "Primary", "(D) the due trigger's button is accented")
	if btn != null:
		btn.pressed.emit()
	eq(_fired("t_horn"), 1, "(D) its button runs it")
	check(not bool(Play.find_token("r1").get("hidden", true)) and not bool(Play.find_token("r2").get("hidden", true)), "(D) group appears: its figures are shown")
	var c1 := ini.find_by_token("r1")
	var c2 := ini.find_by_token("r2")
	check(not c1.is_empty() and not c2.is_empty(), "(D) in a running fight they join the initiative")
	check(not c1.is_empty() and not c2.is_empty() and is_equal_approx(float(c1["init"]), float(c2["init"])), "(D) one initiative for the group")
	eq(ini.round_no, 3, "(D) the fight goes on")
	await frames(3)
	btn = panel.find_child("Fire_t_horn", true, false)
	check(btn != null and btn.disabled and btn.text == "Triggered", "(D) used up: “Triggered”")
	# combat ends
	ini.stop()
	eq(_fired("t_over"), 1, "(D) combat ends → its trigger")
	eq(Play.get_view().get_door_state("gate"), Model.DOOR_OPEN, "(D) door effect: the gate is open")
	check(bool(Play.get_view().find_item("region", "cellar").get("revealed", false)), "(D) reveal area: the cellar is revealed")
	check(bool(Play.get_view().find_item("sound", "bell").get("enabled", false)), "(D) map sound source switched on")
	check(_cards("note").any(func(c: Dictionary) -> bool: return str(c["text"]) == "Loot the camp" and str(c["title"]) == "After the fight"), "(D) GM note card")
	eq(str(Play.current_handout().get("id", "")), "h_camp", "(D) handout shown")
	eq(Play.audio.music.current(), _tense, "(D) the music before the fight comes back")
	eq(_flow().music_before, "", "(D) … and is forgotten")

# ================================================================ E time of day

func _test_e() -> void:
	check(not bool(Play.get_view().find_item("light", "lantern").get("enabled", true)), "(E) the lantern is off")
	CampaignCalendar.bus().phase_changed.emit("another-campaign", "dusk", "night")
	check(not bool(Play.get_view().find_item("light", "lantern").get("enabled", true)), "(E) another campaign's night changes nothing")
	CampaignCalendar.bus().phase_changed.emit(cid, "dusk", "night")
	check(bool(Play.get_view().find_item("light", "lantern").get("enabled", false)), "(E) night begins → the lantern is on")
	eq(_fired("t_lantern"), 1, "(E) the time trigger fired")

# ================================================================ F group appears / start combat outside a fight

func _dialogs() -> Array:
	return get_tree().root.find_children("*", "ConfirmationDialog", true, false).filter(
		func(n: Node) -> bool: return (n as Window).visible and not n.is_queued_for_deletion())


func _close_dialogs() -> void:
	for dlg: Window in _dialogs():
		dlg.hide()
		dlg.queue_free()
	await frames(2)


func _test_f() -> void:
	await _close_dialogs()
	check(not Play.initiative.in_combat(), "(F) no fight runs")
	check(_flow().fire("t_ambush"), "(F) Trigger now")
	check(not bool(Play.find_token("a1").get("hidden", true)), "(F) the ambushers appear")
	eq(Array(_flow().last_combat_request), ["a1"], "(F) combat_on_appear asks for a fight with them")
	await frames(2)
	var ds := _dialogs()
	check(ds.size() == 1 and (ds[0] as Window).title == "Start a fight", "(F) “Start a fight” opens (%d)" % ds.size())
	if ds.size() == 1:
		var boxes: Array = (ds[0] as Node).find_children("*", "CheckBox", true, false).filter(func(b: Node) -> bool: return (b as CheckBox).text == "Ambusher")
		check(boxes.size() == 1 and (boxes[0] as CheckBox).button_pressed, "(F) the new figure is ticked")
	await _close_dialogs()
	check(_flow().fire("t_fight"), "(F) Start combat alone")
	await frames(2)
	eq(_dialogs().size(), 1, "(F) “Start a fight” opens for it too")
	eq(_flow().pending_combat.size(), 0, "(F) the play view took the request")
	await _close_dialogs()
	check(not _flow().fire("t_fight"), "(F) a used-up trigger cannot fire again")

# ================================================================ G persistence

func _test_g() -> void:
	Play.save_now()
	var st: Variant = Store.read_json(Play.state_path(), {})
	var fl: Dictionary = (st as Dictionary).get("flow", {}) if st is Dictionary else {}
	check(fl.get("fired") is Dictionary and (fl["fired"] as Dictionary).has("t_arrival") and (fl["fired"] as Dictionary).has("t_horn"),
		"(G) state.json flow.fired")
	check(fl.get("never") is Array and (fl["never"] as Array).has("t_planks"), "(G) state.json flow.never")
	Play.stop()
	await frames(2)
	check(_flow().triggers().is_empty(), "(G) stopped: no triggers")
	await _start()
	eq(_fired("t_arrival"), 1, "(G) restart: fired state restored")
	check(_flow().runner.never.has("t_planks"), "(G) restart: never restored")
	eq(_fired("t_open"), 1, "(G) restart is no new scene start")
	var brom := str(_pc("Brom").get("id", ""))
	_move(brom, OUT_EAST)
	_move(brom, IN_EAST)
	eq(_fired("t_arrival"), 1, "(G) a once-trigger stays used up after the restart")
	_move(brom, OUT_EAST)

# ================================================================ H reset

func _test_h() -> void:
	Play.add_party_to_initiative()
	Play.initiative.start()
	check(Play.initiative.in_combat(), "(H) a fight runs before the reset")
	var over := _fired("t_over")
	check(over >= 1, "(H) the combat-end trigger had fired")
	Play.reset_scene()
	await frames(2)
	eq(_flow().runner.fired.keys(), ["t_open"], "(H) reset: only the new scene start fired (no “combat ends” from the reset)")
	check(_flow().runner.never.is_empty(), "(H) reset: never cleared")
	eq(Store.v2(_pc("Lysa").get("pos")), Vector2(STAR1[0], STAR1[1]), "(H) reset: Lysa on ★1 again")
	check(bool(Play.find_token("r1").get("hidden", false)), "(H) reset: the hidden group is hidden again")
	var lysa := str(_pc("Lysa").get("id", ""))
	_move(lysa, IN_BRIDGE)
	eq(_flow().confirms.size(), 1, "(H) reset: the silenced trap asks again")
	_flow().answer("t_planks", "later")
	_move(lysa, OUT_BRIDGE)
	var brom := str(_pc("Brom").get("id", ""))
	_move(brom, IN_EAST)
	eq(_fired("t_arrival"), 1, "(H) reset: the arrival fires again")
	_move(brom, OUT_EAST)

# ================================================================ I quick bar

func _test_i(h0: String) -> void:
	var qb: QuickBar = pv.quick_bar()
	check(qb != null and qb.visible and qb.get_parent() != null, "(I) the quick bar is on the play map")
	var v := Play.get_view()
	check(Play.items.grid_shown(), "(I) the grid shows")
	qb.press("grid")
	check(not Play.items.grid_shown(), "(I) Grid off: this scene's grid is hidden")
	eq(Play.items.grid_over.get("visible", null), false, "(I) … as the scene's grid switch")
	check(bool(Play.active_map()["grid"].get("visible", false)), "(I) the map's own grid setting is untouched")
	eq(FileAccess.get_md5(Library.doc_path(mid)), h0, "(I) the map file is untouched")
	qb.press("grid")
	check(Play.items.grid_shown() and Play.items.grid_over.is_empty(), "(I) Grid on again")
	qb.press("snap")
	check(not pv.tools.snap_on and not bool(App.get_setting("play_qb_snap", true)), "(I) Snap off: view setting play_qb_snap")
	qb.press("snap")
	check(pv.tools.snap_on, "(I) Snap on again")
	qb.press("anim")
	check(not v.animations_enabled and not bool(App.get_setting("play_qb_anim", true)), "(I) Animation off (view only)")
	qb.press("anim")
	check(v.animations_enabled, "(I) Animation on again")
	qb.press("pan")
	check(v.pan_mode and qb.get_state()["mode"] == "pan", "(I) Pan mode")
	pv.tools.set_tool("measure")
	check(not v.pan_mode, "(I) choosing a tool ends pan mode")
	qb.press("select")
	check(not v.pan_mode and pv.tools.tool == "select" and qb.get_state()["mode"] == "select", "(I) Select")
	qb.press("fit")
	check(true, "(I) Fit runs")
	# ⇧G keeps the bar in sync
	var k := InputEventKey.new()
	k.keycode = KEY_G
	k.shift_pressed = true
	k.pressed = true
	pv.call("_unhandled_key_input", k)
	check(not Play.items.grid_shown() and not bool(qb.get_state()["grid"]), "(I) ⇧G: the bar follows")
	pv.call("_unhandled_key_input", k)
	check(Play.items.grid_shown() and bool(qb.get_state()["grid"]), "(I) ⇧G again")
	var ov: Control = pv.flow_overlay()
	# gate P7: the stack stands in a scroll frame (FlowScroll) so a low map never lets it grow over the top bar
	check(ov != null and ov.get_parent() != null and ov.get_parent().get_parent() == qb.get_parent(), "(I) the flow banners sit on the same map as the bar")
	# a question on the map: inside the map, above the quick bar
	var lysa := str(_pc("Lysa").get("id", ""))
	_move(lysa, IN_BRIDGE)
	await frames(4)
	var host: Control = qb.get_parent()
	var box: Control = ov.find_child("Confirm_t_planks", true, false)
	check(box != null, "(I) the question is shown")
	if box != null:
		var hr := host.get_global_rect()
		var br := box.get_global_rect()
		check(br.position.x >= hr.position.x - 1.0 and br.end.x <= hr.end.x + 1.0, "(I) the banner fits the map's width (%s in %s)" % [br, hr])
		check(br.end.y <= qb.get_global_rect().position.y + 1.0, "(I) the banner stands above the quick bar (%s / %s)" % [br, qb.get_global_rect()])
	# gate P7: a low map (smallest window) with many cards — the stack scrolls inside the map, the question stays in sight
	var keep_size := pv.size
	for i in 4:
		_flow().flow_read_aloud("A long read-aloud text. ".repeat(30), {"id": "t_x%d" % i, "name": "Text %d" % i})
	pv.size = Vector2(1043, 600)
	await frames(8)
	var fr := (ov.get_parent() as Control).get_global_rect()
	var hr2 := host.get_global_rect()
	check(fr.position.y >= hr2.position.y - 1.0 and fr.end.y <= qb.get_global_rect().position.y + 1.0,
		"(I) a low map: the banner stack stays between the map's top and the quick bar (%s in %s)" % [fr, hr2])
	box = ov.find_child("Confirm_t_planks", true, false)
	check(box != null and fr.encloses(box.get_global_rect().grow(-1.0)), "(I) a low map: the question is in sight (%s / %s)" % [box.get_global_rect() if box != null else Rect2(), fr])
	for c: Dictionary in _flow().cards.duplicate():
		_flow().dismiss_card(str(c["id"]))
	pv.size = keep_size
	await frames(4)
	_flow().answer("t_planks", "later")
	_move(lysa, OUT_BRIDGE)

# ================================================================ K P8 fixes

func _test_k() -> void:
	await _close_dialogs()
	var ini := Play.initiative
	var lysa := str(_pc("Lysa").get("id", ""))
	var brom := str(_pc("Brom").get("id", ""))
	# ---- combat music: nothing before → it stops at combat end; a paused track before → it stops too
	Play.audio.music.stop()
	Play.add_party_to_initiative()
	ini.start()
	eq(Play.audio.music.current(), _combat, "(K) combat music plays (nothing played before)")
	check(_flow().combat_music_on and bool(_flow().export_state().get("combat_music", false)), "(K) the take-over is saved in the flow state")
	ini.stop()
	eq(Play.audio.music.current(), "", "(K) combat ends: the combat music stops (nothing played before)")
	check(not _flow().combat_music_on and not _flow().export_state().has("combat_music"), "(K) … and the take-over is over")
	Play.audio.play_music(_river)
	Play.audio.music.set_paused(true)
	Play.add_party_to_initiative()
	ini.start()
	eq(Play.audio.music.current(), _combat, "(K) combat music takes over from a paused track")
	ini.stop()
	eq(Play.audio.music.current(), "", "(K) a paused track before: the combat music stops at the end")
	await _close_dialogs()
	# ---- a figure taking stairs lands inside an area: it enters it (MapView.token_level_changed → the flow)
	var before := _fired("t_splash")
	(Play.find_token(brom) as Dictionary)["pos"] = Store.arr(Vector2(IN_EAST[0], IN_EAST[1]))
	Play.get_view().token_level_changed.emit(brom, "upstairs", MapLevels.active_id(Play.active_map()))
	_flow().flush_events()
	eq(_fired("t_splash"), before + 1, "(K) a figure arriving by stairs inside an area enters it")
	_move(brom, OUT_EAST)
	# ---- one move into two areas whose triggers want a fight: one request, one window
	var keep_tr: Array = _flow().runner.triggers
	_flow().runner.triggers = SceneFlow.normalize_all([
		_trigger("k_a", "Wolves", "auto", [{"type": "enter_area", "area_id": "east", "who": "any"}], [{"type": "start_combat"}], false),
		_trigger("k_b", "Goblins", "auto", [{"type": "enter_area", "area_id": "bridge", "who": "any"}],
			[{"type": "group_appears", "group_id": "g_ambush"}, {"type": "start_combat"}], false)])
	var reqs := [0]
	var count := func(_ids: PackedStringArray) -> void: reqs[0] += 1
	_flow().combat_requested.connect(count)
	Play.get_view().move_token("b1", Vector2(IN_EAST[0], IN_EAST[1]))
	Play.get_view().move_token("b2", Vector2(IN_BRIDGE[0], IN_BRIDGE[1]))
	_flow().flush_events()
	eq(reqs[0], 1, "(K) one move into two fight areas asks for one fight")
	eq(Array(_flow().last_combat_request), ["a1"], "(K) … with the figures that appeared")
	await frames(2)
	eq(_dialogs().size(), 1, "(K) one “Start a fight” window")
	_move("b1", [850.0, 350.0])
	_move("b1", IN_EAST)
	eq(reqs[0], 2, "(K) another request while the window is open")
	await frames(2)
	eq(_dialogs().size(), 1, "(K) … opens no second window")
	# ---- a stale "Start a fight": a fight started meanwhile — its ticked figures join, nobody is dropped
	var dlg: ConfirmationDialog = _dialogs()[0] if not _dialogs().is_empty() else null
	Play.add_party_to_initiative()
	ini.start()
	var n := ini.combatants.size()
	var had: Array = ini.combatants.map(func(c: Dictionary) -> String: return str(c["id"]))
	check(n >= 3 and ini.find_by_token("a1").is_empty(), "(K) a fight runs without the ambusher (%d)" % n)
	check(dlg != null, "(K) the window is still open")
	if dlg != null:
		dlg.confirmed.emit()
	await frames(2)
	check(ini.in_combat() and had.all(func(id: String) -> bool: return not ini.find(id).is_empty()),
		"(K) the stale window drops nobody (%d → %d)" % [n, ini.combatants.size()])
	check(not ini.find_by_token("a1").is_empty(), "(K) … its ticked figure joins the running fight")
	ini.stop()
	_flow().combat_requested.disconnect(count)
	await _close_dialogs()
	_move("b1", [850.0, 350.0])
	_move("b2", [850.0, 450.0])
	_flow().runner.triggers = keep_tr
	# ---- a trap set off by the party marker: not the marker saves
	check(not Play.find_token("marker").is_empty(), "(K) the party marker is on the map")
	Play.set_selected("")
	var tc := _flow()._card("trap", {"id": "t_planks", "name": "Rotten planks"}, "DEX saving throw DC 12", {"save": "dex", "dc": 12,
		"damage": "2d6", "half": true}, {"id": "marker", "name": "Party", "kind": "marker"})
	var res := _flow().roll_trap_saves(str(tc["id"]))
	var ids: PackedStringArray = res.get("token_ids", PackedStringArray())
	check(not ids.has("marker"), "(K) the party marker does not save (%s)" % str(ids))
	check(ids.size() == 3 and ids.has(lysa) and ids.has(brom), "(K) … the party's characters do (%s)" % str(ids))
	Play.set_selected(lysa)
	res = _flow().roll_trap_saves(str(tc["id"]))
	eq(Array(res.get("token_ids", PackedStringArray())), [lysa], "(K) … or the selected token")
	Play.set_selected("")
	_flow().dismiss_card(str(tc["id"]))
	# ---- a reload drops a fight request of the scene before
	_flow().pending_combat = PackedStringArray(["ghost"])
	_flow().last_combat_request = PackedStringArray(["ghost"])
	var st := _flow().export_state()
	_flow().begin_load()
	check(_flow().pending_combat.is_empty() and _flow().last_combat_request.is_empty(), "(K) a (re)load drops a pending fight request")
	_flow().end_load(st, false)
	# ---- the tool hint (bottom left) and the banner stack do not overlap
	pv.tools.set_tool("select")
	var hp := (pv.get("_hint") as Label).get_meta("panel") as Control
	_flow().flow_read_aloud("A read-aloud text for the hint check.", {"id": "t_hint", "name": "Hint check"})
	var keep_size := pv.size
	for sz: Vector2 in [Vector2(1280, 760), Vector2(1099, 680), Vector2(1043, 600)]:
		pv.size = sz
		await frames(8)
		var fr := (pv.flow_overlay().get_parent() as Control).get_global_rect()
		var hr := hp.get_global_rect()
		check(hp.is_visible_in_tree() and not (pv.get("_hint") as Label).text.is_empty(), "(K) the tool hint shows at %s" % str(sz))
		check(not fr.intersects(hr), "(K) the banner stack does not cover the tool hint at %s (%s / %s)" % [str(sz), fr, hr])
		var host := (pv.quick_bar().get_parent() as Control).get_global_rect()
		check(fr.position.y >= host.position.y - 1.0, "(K) … and stays inside the map at %s" % str(sz))
	for c: Dictionary in _flow().cards.duplicate():
		_flow().dismiss_card(str(c["id"]))
	pv.size = keep_size
	await frames(4)

# ================================================================ J edit scene

func _test_j() -> void:
	_navs.clear()
	pv.call("edit_scene")
	check(_navs.any(func(n: Array) -> bool: return str(n[0]) == "scene_editor" and str((n[1] as Dictionary).get("scene_id", "")) == sid),
		"(J) Edit scene opens the scene editor on the running scene")
	check(FileAccess.file_exists(Play.state_path()), "(J) Play saved first")
	var scr := load("res://scene_editor/scene_editor_view.gd") as GDScript
	check(scr != null and scr.can_instantiate(), "(J) the scene editor view loads")
	if scr == null or not scr.can_instantiate():
		return
	var ed: MapEditorView = scr.new()
	add_child(ed)
	await frames(3)
	ed.call("open", {"scene_id": sid})
	await frames(3)
	check(Play.is_running(), "(J) play keeps running")
	check(Play.is_tv_held("scene_edit"), "(J) the TV holds its picture while the scene is edited")
	ed.visible = false
	await frames(2)
	check(not Play.is_tv_held("scene_edit"), "(J) the editor hidden: the hold ends")
	ed.queue_free()
	await frames(2)
