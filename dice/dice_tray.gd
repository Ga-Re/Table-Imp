class_name DiceTray
extends Control
## The dice tray: a compact drawer at the right edge of the main window, above every view.
## Hosted by app/main.gd (OVERLAYS hook), toggled with ⌘⇧D (Ctrl+Shift+D) or DiceTray.toggle().
## In Play it can be docked (pin, or drag its head to a side): its content then stands in a panel of the view
## (dock_into); everywhere else, and after its ×, it is the drawer.
## Formula field + quick dice + history. Each roll is "GM only" (hidden) or "Public" (shown on the
## player display through DiceHub.tv_requested → DiceTvOverlay).
##
## Static API (works without a tray instance; history lives in DiceHub):
##   DiceTray.roll(formula, opts) -> Dictionary        roll + record (+ TV if public) + open the tray
##   DiceTray.roll_payload(payload, mods) -> Dictionary roll a stat-block link payload (DiceText)
##   DiceTray.handle_meta(meta) -> bool                 RichTextLabel.meta_clicked handler for dice links
##   DiceTray.show_on_tv(result)                        reveal a roll on the player display
##   DiceTray.reroll(result) -> Dictionary              roll a recorded result again (same formula + options)
##   DiceTray.roll_saves(dc, ability, targets, opts) -> Dictionary   real saving throws (dicegap, wave 8)
##   DiceTray.ask_save(payload, mods) -> bool           open the save target picker in the tray
##   DiceTray.hub() -> DiceHub                          signals rolled / tv_requested / history_changed
##   DiceTray.toggle() / open_tray() / close_tray() / is_open()

const W := 344.0           # logical drawer width
const M := 12.0            # margin to the window edges
const MAX_CARDS := 40
const QUICK := [4, 6, 8, 10, 12, 20, 100]
const BTN_CHARS := 22      # longest damage-button caption (full formula in the tooltip)
const ROOM_H := 470.0      # least height of an extension's dice panel; with HISTORY_H more the history stands below it
const HISTORY_H := 190.0
const BD_CHARS := 600      # longest breakdown text in a card (the engine already shortens long dice lists)

static var _instance: DiceTray

var _holder: Control
var _panel: PanelContainer
var _formula: LineEdit
var _hint: Label
var _list: VBoxContainer
var _scroll: ScrollContainer
var _empty: Control
var _vis_gm: Button
var _vis_public: Button
var _tv_note: Label
var _cards: Dictionary = {}         # result id -> card
var _open := false
var _recall: Array[String] = []     # formulas typed (for ↑ / ↓)
var _recall_at := -1
var _picker: SavePicker               # dicegap (wave 8): save target picker (top of the scroll area)
var _picker_fold: Collapsible
var _stage := DiceStage.new()        # dice of an extension over the map or in _throw_box
var _throw_fold: Collapsible
var _ext_fold: Collapsible           # its settings (where, design) in the drawer
var _ext_slot: VBoxContainer
var _room: Control                    # panel an extension brings: it takes the place of the buttons and the history
var _room_slot: MarginContainer
var _own: Array[Control] = []         # what of the tray is hidden while there is one
var _back: Button                     # from the history back to the room
var _body: VBoxContainer
var _formula_row: HBoxContainer
var _in_front := true                 # the room (true) or the history in its place, while there is no space for both
var _pin: Button
var _shut: Button
var _head: Control
var _slot: Control                    # the panel of the view it stands in, null = the drawer
var _on_dock_wish := Callable()       # the view can dock it: the pin
var _on_drag := Callable()            # …and it can be dragged there by its head (InputEvent)
var _reveal := Callable()
var _undock := Callable()


static func hub() -> DiceHub:
	return DiceHub.get_hub()


static func instance() -> DiceTray:
	return _instance if _instance != null and is_instance_valid(_instance) else null

# ================================================================ static roll API

## "gm" | "public" — the tray's current choice (setting "dice_visibility").
static func default_visibility() -> String:
	var v := str(App.get_setting("dice_visibility", "gm"))
	return v if v == "public" else "gm"


## Roll and record. opts: everything DiceEngine.roll() takes (seed, rng, crit, mode, label, target) plus
## visibility ("gm" | "public"; default = tray setting), kind, who, damage (Array of formulas, attacks),
## versus (int: a DC shown without a verdict → result.versus; save links, whose saver's bonus is unknown),
## open (bool, default true: slide the tray in). Invalid formulas are not recorded (result.ok false).
## live (bool): the caller can wait. With a dice extension the dice are thrown first: the return value is only
## {ok: true, pending: true}, the result is recorded when they lie still and goes to `then` (Callable(result), only called then).
static func roll(formula: String, opts: Dictionary = {}) -> Dictionary:
	if bool(opts.get("live", false)) and DiceThrow.takes(formula, opts):
		var o := opts.duplicate()
		if not (str(o.get("visibility", "")) in ["gm", "public"]):
			o["visibility"] = default_visibility()          # as chosen at the click, not when the dice lie still
		var tray := instance()
		if tray != null and bool(o.get("open", true)):
			tray.open_tray(false)                             # before the throw: the dice keep clear of the drawer
		return DiceThrow.start(formula, o, func(r: Dictionary) -> void:
			_keep(r, o)
			if o.get("then") is Callable and (o["then"] as Callable).is_valid():
				(o["then"] as Callable).call(r))
	return _keep(DiceEngine.roll(formula, opts), opts)


## Record a rolled result with what the caller said about it.
static func _keep(res: Dictionary, opts: Dictionary) -> Dictionary:
	if not bool(res["ok"]):
		return res
	var vis := str(opts.get("visibility", ""))
	res["visibility"] = vis if vis in ["gm", "public"] else default_visibility()
	res["kind"] = str(opts.get("kind", "roll"))
	res["who"] = str(opts.get("who", ""))
	if opts.get("damage") is Array:
		res["damage"] = (opts["damage"] as Array).duplicate()
	if opts.has("payload"):
		res["payload"] = opts["payload"]
	for k: String in ["group", "no_tv"]:     # dicegap (wave 8): save groups
		if opts.has(k):
			res[k] = opts[k]
	if int(opts.get("versus", -1)) >= 0 and int(res.get("target", -1)) < 0:
		res["versus"] = int(opts["versus"])
		res["breakdown"] = str(res["breakdown"]) + " " + I18n.t("(vs DC %d)") % int(res["versus"])
	hub().record(res)
	var t := instance()
	if t != null and bool(opts.get("open", true)):
		t.open_tray(false)
	# not the rolls of phones and dialogs, unless their dice fell there: they would push away what is being chosen
	if t != null and t._room != null and (bool(opts.get("open", true)) or bool(opts.get("in_panel", false)) or bool(res.get("in_room", false))):
		if str(res.get("group", "")).is_empty():
			t._show_room(true)
			t._room.call("show_result", res)
	return res


## Roll a stat-block link payload (see DiceText). mods: {adv, dis, crit, visibility, seed, rng, open, live, then}.
static func roll_payload(p: Dictionary, mods: Dictionary = {}) -> Dictionary:
	var kind := str(p.get("k", ""))
	var opts := {"kind": kind, "who": str(p.get("w", "")), "label": DiceText.describe(p), "payload": p}
	for k in ["visibility", "seed", "rng", "open", "live", "then", "in_panel"]:
		if mods.has(k):
			opts[k] = mods[k]
	var mode := ""
	if bool(mods.get("adv", false)) != bool(mods.get("dis", false)):
		mode = "adv" if bool(mods.get("adv", false)) else "dis"
	var formula := ""
	match kind:
		"attack", "check", "init":
			formula = "1d20%+d" % int(p.get("b", 0)) if int(p.get("b", 0)) != 0 else "1d20"
			opts["mode"] = mode
			if kind == "attack":
				opts["damage"] = p.get("d", []) if p.get("d") is Array else []
			elif kind == "check" and p.has("dc"):
				opts["versus"] = int(p["dc"])      # "DC 12 Wisdom (Perception) check": no verdict without the bonus
		"damage":
			formula = str(p.get("f", ""))
			if bool(mods.get("crit", false)):
				opts["crit"] = true
		"save":
			# dicegap (wave 8): with targets (mods.targets) these are real saving throws (each target's bonus)
			if mods.get("targets") is Array and not (mods["targets"] as Array).is_empty():
				var so := {"label": str(p.get("l", "")), "who": str(p.get("w", "")), "payload": p, "mode": mode,
					"half": bool(mods.get("half", p.get("h", false)))}
				if mods.has("damage"):
					so["damage"] = mods["damage"]
				elif p.get("d") is Array:
					so["damage"] = " + ".join(PackedStringArray(p["d"]))
				for k in ["visibility", "seed", "rng", "open"]:
					if mods.has(k):
						so[k] = mods[k]
				return roll_saves(int(p.get("dc", 10)), str(p.get("ab", "")), mods["targets"], so)
			# without targets the saver's bonus is unknown: the roll shows "vs DC 13" and never claims
			# success or failure (the tray offers the target picker instead: ask_save)
			formula = "1d20"
			opts["mode"] = mode
			opts["versus"] = int(p.get("dc", 10))
		"recharge":
			formula = "1d6"
			opts["target"] = int(p.get("min", 6))
		_:
			return {"ok": false, "error": I18n.t("Unknown roll.")}
	return roll(formula, opts)


## Roll the damage of a recorded attack (critical if the attack was a natural 20).
static func roll_damage(attack: Dictionary, formula: String, mods: Dictionary = {}) -> Dictionary:
	var crit := bool(attack.get("crit", false)) or bool(mods.get("crit", false))
	var p: Dictionary = attack.get("payload", {}) if attack.get("payload") is Dictionary else {}
	var label := (I18n.t("%s · damage") % DiceText.action_label(str(p.get("l", "")))) if not str(p.get("l", "")).is_empty() else I18n.t("Damage")
	var opts := {"kind": "damage", "who": str(attack.get("who", "")), "label": label, "crit": crit,
		"visibility": str(attack.get("visibility", default_visibility()))}
	for k in ["seed", "rng", "open", "live", "then", "in_panel"]:
		if mods.has(k):
			opts[k] = mods[k]
	return roll(formula, opts)


## RichTextLabel.meta_clicked handler: rolls dice links (modifier keys: ⇧ advantage, ⌥ disadvantage,
## ⌘ / Ctrl critical damage). Returns false for other links so callers can handle them.
static func handle_meta(meta: Variant) -> bool:
	var p := DiceText.payload(meta)
	if p.is_empty():
		return false
	var mods := current_mods()
	mods["live"] = true
	# dicegap (wave 8): a save link asks WHO saves (party / combatants / manual) instead of rolling a bare d20
	if str(p.get("k", "")) == "save" and ask_save(p, mods):
		return true
	roll_payload(p, mods)
	return true


## Open the save target picker in the tray for a save link payload ({k "save", dc, ab, l, w, d, h}).
## false when there is no tray (headless / no main window) — the caller then rolls the bare d20.
static func ask_save(p: Dictionary, mods: Dictionary = {}) -> bool:
	var t := instance()
	if t == null or not t.is_inside_tree():
		return false
	t.open_tray(false)
	t._show_picker(p, mods)
	return true


## Real saving throws (dicegap, wave 8). targets: [{name, bonus, id?, mode?, auto_fail?, reason?, hidden?, kind?}]
## (SaveTargets builds them; a plain {name, bonus} works too). opts: label (effect name), who (who forces the save),
## damage (formula String rolled ONCE for everybody, or int = a total already rolled), half (bool: half damage on
## a success — only for effects that say so), mode ("adv" | "dis" for everybody), visibility ("gm" | "public";
## hidden targets are always GM only), seed | rng, open (bool), payload.
## Records the damage roll (if any) and one "save" result per target, all with the same `group` id (one card in
## the tray, one line per target in the session log, ONE card on the player display for public groups).
## → {ok, error, group, damage (recorded damage result or {}), damage_total (−1 = none), saves: Array[Dictionary]
##    (DiceEngine.roll_saves entries: id, name, bonus, mode, roll, total, success, auto_fail, damage, result)}
static func roll_saves(dc: int, ability: String, targets: Array, opts: Dictionary = {}) -> Dictionary:
	var out := {"ok": false, "error": "", "group": "", "damage": {}, "damage_total": -1, "saves": []}
	if targets.is_empty():
		out["error"] = I18n.t("Select who makes the save.")
		return out
	dc = clampi(dc, 0, DiceEngine.MAX_CONST)
	var ab := SaveBonus.ability_key(ability)
	var vis := str(opts.get("visibility", ""))
	if not (vis in ["gm", "public"]):
		vis = default_visibility()
	var gid := "g%d_%d" % [int(Time.get_unix_time_from_system()), _group_seq + 1]
	_group_seq += 1
	var effect := str(opts.get("label", "")).strip_edges()
	var who := str(opts.get("who", ""))
	var rng: RandomNumberGenerator = DiceEngine._rng_for(opts)
	var request := {"dc": dc, "ability": ab, "targets": targets.duplicate(true), "opts": {}}
	for k in ["label", "who", "damage", "half", "mode", "visibility", "payload"]:
		if opts.has(k):
			request["opts"][k] = opts[k]
	var dmg_total := -1
	var dmg_v: Variant = opts.get("damage", null)
	if dmg_v is String and not str(dmg_v).strip_edges().is_empty():
		var dlabel := (I18n.t("%s · damage") % DiceText.action_label(effect)) if not effect.is_empty() else I18n.t("Damage")
		var d := roll(str(dmg_v), {"kind": "damage", "who": who, "label": dlabel, "visibility": vis, "open": false,
			"rng": rng, "group": gid, "no_tv": true})
		if not bool(d.get("ok", false)):
			out["error"] = str(d.get("error", ""))
			return out
		d["save_request"] = request
		out["damage"] = d
		dmg_total = int(d["total"])
	elif dmg_v is int or dmg_v is float:
		dmg_total = maxi(0, int(dmg_v))
	out["damage_total"] = dmg_total
	var eopts := {"rng": rng, "half": bool(opts.get("half", false))}
	if dmg_total >= 0:
		eopts["damage"] = dmg_total
	var gmode := str(opts.get("mode", ""))
	if gmode in ["adv", "dis"]:
		eopts["mode"] = gmode
	var entries := DiceEngine.roll_saves(dc, ab, targets, eopts)
	var tv_rows: Array = []
	for k in entries.size():
		var e: Dictionary = entries[k]
		var tg: Dictionary = targets[k] if k < targets.size() and targets[k] is Dictionary else {}
		var r: Dictionary = e["result"]
		var hidden := bool(tg.get("hidden", false))
		r["kind"] = "save"
		r["who"] = str(e["name"])
		r["label"] = save_label(ab, dc, bool(e["success"]), int(e["damage"]), bool(e["auto_fail"]), str(tg.get("reason", "")))
		r["visibility"] = "gm" if hidden else vis
		r["group"] = gid
		r["no_tv"] = true
		r["success"] = bool(e["success"])
		r["save_request"] = request
		r["save"] = {"name": str(e["name"]), "target_id": str(e["id"]), "bonus": int(e["bonus"]), "ability": ab, "dc": dc,
			"roll": int(e["roll"]), "total": int(e["total"]), "success": bool(e["success"]), "damage": int(e["damage"]),
			"auto_fail": bool(e["auto_fail"]), "reason": str(tg.get("reason", "")), "mode": str(e["mode"]), "hidden": hidden,
			"effect": effect, "forced_by": who, "half": bool(opts.get("half", false)), "evasion": bool(e.get("evasion", false))}
		if bool(e["auto_fail"]):
			r["breakdown"] = str(r["breakdown"]) + " " + I18n.t("(automatic failure: %s)") % I18n.t(str(tg.get("reason", "")))
		if bool(e.get("evasion", false)):
			r["breakdown"] = str(r["breakdown"]) + " " + I18n.t("(Evasion: no damage on a success, half on a failure)")
		var fm := str(tg.get("feature_mode", ""))
		if fm == "adv" and not (tg.get("features", []) as Array).is_empty():
			var names := PackedStringArray()
			for f: Variant in tg["features"]:
				if str(f) in ["Danger Sense", "Gnomish Cunning"]:
					names.append(I18n.t(str(f)))
			if not names.is_empty():
				r["breakdown"] = str(r["breakdown"]) + " " + I18n.t("(advantage: %s)") % ", ".join(names)
		if opts.has("payload"):
			r["payload"] = opts["payload"]
		hub().record(r)
		e.erase("result")
		e["record_id"] = str(r["id"])
		(out["saves"] as Array).append(e)
		if not hidden:
			tv_rows.append(r)
	out["ok"] = true
	out["group"] = gid
	if vis == "public" and not tv_rows.is_empty():
		_show_group_on_tv(gid)
	hub().history_changed.emit()
	var t := instance()
	if t != null and bool(opts.get("open", true)):
		t.open_tray(false)
	return out


static var _group_seq := 0


## Log / card text of one saver's result: "Dexterity save · DC 13: success, 14 damage".
static func save_label(ability: String, dc: int, success: bool, damage: int = -1, auto_fail: bool = false, reason: String = "") -> String:
	var abn := I18n.t(str(SaveBonus.ABILITY_NAMES.get(SaveBonus.ability_key(ability), "Saving throw")))
	var s := ""
	if auto_fail:
		s = I18n.t("%s save · DC %d: automatic failure (%s)") % [abn, dc, I18n.t(reason)]
	elif success:
		s = I18n.t("%s save · DC %d: success") % [abn, dc]
	else:
		s = I18n.t("%s save · DC %d: failure") % [abn, dc]
	if damage > 0:
		s += I18n.t(", %d damage") % damage
	elif damage == 0:
		s += I18n.t(", no damage")
	return s


## ONE player-display card for a save group (only the targets that are not hidden). Marks the members shown.
static func _show_group_on_tv(gid: String) -> bool:
	var members := hub().group_members(gid)
	var rows: Array = []
	var head: Dictionary = {}
	for r: Dictionary in members:
		if not r.has("save"):
			continue
		var sv: Dictionary = r["save"]
		if head.is_empty():
			head = sv
		if bool(sv.get("hidden", false)):
			continue
		rows.append({"name": sv["name"], "roll": sv["roll"], "total": sv["total"], "success": sv["success"], "damage": sv["damage"],
			"auto_fail": bool(sv.get("auto_fail", false))})
	if rows.is_empty():
		return false
	var abn := I18n.t(str(SaveBonus.ABILITY_NAMES.get(str(head.get("ability", "")), "Saving throw")))
	var title := "%s %d · %s" % [I18n.t("DC"), int(head.get("dc", 10)), I18n.t("%s save") % abn]
	if not str(head.get("effect", "")).is_empty():
		title = "%s · %s" % [DiceText.action_label(str(head["effect"])), title]
	var g := {"ok": true, "kind": "saves", "group": gid, "label": title, "who": str(head.get("forced_by", "")), "saves": rows,
		"terms": [], "total": 0, "visibility": "public"}
	hub().show_on_tv(g)
	for r: Dictionary in members:
		if not (r.has("save") and bool((r["save"] as Dictionary).get("hidden", false))):
			r["shown_on_tv"] = bool(g.get("shown_on_tv", false))
	return bool(g.get("shown_on_tv", false))


static func current_mods() -> Dictionary:
	return {"adv": Input.is_key_pressed(KEY_SHIFT), "dis": Input.is_key_pressed(KEY_ALT),
		"crit": Input.is_key_pressed(KEY_META) or Input.is_key_pressed(KEY_CTRL)}


## Reveal a roll on the player display. Without an open player display nothing is marked as shown and
## the GM gets a toast (no false claims).
static func show_on_tv(result: Dictionary) -> void:
	if not hub().tv_connected():
		App.toast(I18n.t("The player display is not open. Open it in Play to show rolls to the players."), "warning")
		return
	if not hub().tv_visible():
		# dicegap (wave 8): blackout / Ready / calibration cover the dice — say so instead of pretending
		App.toast(I18n.t("The player display is covered (blackout, Ready or calibration screen): the roll is not shown."), "warning")
		return
	if not str(result.get("group", "")).is_empty():
		_show_group_on_tv(str(result["group"]))
	else:
		hub().show_on_tv(result)
	hub().history_changed.emit()


## Roll a recorded result again with the same formula and options: un-doubled formula + crit flag,
## advantage mode, DC / target, label, damage formulas, visibility. Stat-block rolls re-roll their payload.
static func reroll(r: Dictionary, live: bool = false, in_panel: bool = false) -> Dictionary:
	if r.get("save_request") is Dictionary:
		# a save group: the same targets, DC, ability, damage and options again (dicegap, wave 8)
		var q: Dictionary = r["save_request"]
		var o: Dictionary = (q.get("opts", {}) as Dictionary).duplicate()
		o["open"] = false
		return roll_saves(int(q["dc"]), str(q["ability"]), q["targets"], o)
	var p: Variant = r.get("payload")
	if p is Dictionary and not (p as Dictionary).is_empty() and str(r.get("kind", "")) != "damage":
		return roll_payload(p, {"adv": r.get("mode") == "adv", "dis": r.get("mode") == "dis", "visibility": r.get("visibility", "gm"), "open": false, "live": live, "in_panel": in_panel})
	var opts := {"visibility": r.get("visibility", "gm"), "kind": r.get("kind", "roll"), "who": r.get("who", ""), "open": false, "live": live, "in_panel": in_panel,
		"crit": bool(r.get("critical_damage", false)), "mode": str(r.get("mode", "")), "target": int(r.get("target", -1))}
	if not str(r.get("label", "")).is_empty():
		opts["label"] = r["label"]
	if r.get("damage") is Array:
		opts["damage"] = r["damage"]
	if p is Dictionary and not (p as Dictionary).is_empty():
		opts["payload"] = p
	# result.formula is the input as typed (never the crit-doubled notation)
	return roll(str(r.get("formula", r.get("notation", ""))), opts)


## ⌘⇧D / Ctrl+Shift+D (echoes included, so a held key never reaches an editor's ⌘D duplicate).
static func is_shortcut(e: InputEventKey) -> bool:
	return e != null and e.pressed and e.keycode == KEY_D and (e.meta_pressed or e.ctrl_pressed) and e.shift_pressed and not e.alt_pressed


static func toggle() -> void:
	var t := instance()
	if t != null:
		if t._open and not t.is_docked():
			t.close_tray()
		else:
			t.open_tray(true)


## Make any control a roll button for a payload (click = roll with the current modifier keys).
static func make_clickable(c: Control, payload_d: Dictionary, tooltip: String = "") -> void:
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	c.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for ch in c.find_children("*", "Control", true, false):
		if (ch as Control).mouse_filter == Control.MOUSE_FILTER_STOP:
			(ch as Control).mouse_filter = Control.MOUSE_FILTER_PASS
		(ch as Control).mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	c.tooltip_text = (tooltip + "\n" if not tooltip.is_empty() else "") + I18n.t("Click to roll · ⇧ advantage · ⌥ disadvantage")
	c.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			roll_payload(payload_d, {"adv": mb.shift_pressed, "dis": mb.alt_pressed, "crit": mb.meta_pressed or mb.ctrl_pressed, "live": true})
			c.accept_event())

# ================================================================ build

func _ready() -> void:
	_instance = self
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_throw_box()
	add_child(UI.full_rect(_stage))
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 0)
	add_child(UI.full_rect(row))
	var gap := Control.new()
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(gap)
	_holder = Control.new()
	_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_holder.clip_contents = true
	_holder.visible = false
	_holder.custom_minimum_size.x = 0
	row.add_child(_holder)

	_panel = PanelContainer.new()
	_panel.anchor_top = 0
	_panel.anchor_bottom = 1
	_holder.add_child(_panel)
	_panel.add_child(_build_content())
	_body.resized.connect(_layout)
	_dress()
	StatusBar.follow(self, func(bar: float) -> void: _panel.offset_bottom = -UI.s(M) - bar)

	var h := hub()
	h.history_changed.connect(_sync)
	ExtDocks.bus().changed.connect(_on_dock)
	_on_dock("dice.source")
	_sync()
	_watch_player_window()


func _exit_tree() -> void:
	if _instance == self:
		_instance = null
	# integrate (wave 7): stop listening to Play once the tray left the tree (app exit / language rebuild)
	var play := get_node_or_null("/root/Play")
	if play != null and play.has_signal("tv_changed") and play.is_connected("tv_changed", _on_tv_changed):
		play.disconnect("tv_changed", _on_tv_changed)


func _build_content() -> Control:
	var title := UI.label(tr("Dice"), "H3")
	var group := ButtonGroup.new()
	_vis_gm = _vis_button(tr("GM only"), "eye-off", tr("Hidden roll: only you see it"), group, "gm")
	_vis_public = _vis_button(tr("Public"), "tv", tr("Shown on the player display (when it is open) with a short dice animation"), group, "public")
	_shut = UI.icon_button("x", "", _on_shut, 16)
	_shut.name = "Close"
	_pin = UI.icon_button("panel-right", tr("Dock as a panel of the view (or drag the head of this window to a side)"), func() -> void:
		if _on_dock_wish.is_valid():
			_on_dock_wish.call(), 16)
	_pin.name = "Pin"
	var head := UI.hbox([title, UI.spacer(), _vis_gm, _vis_public, UI.hbox([_pin, _shut], 0)], 6)
	head.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and _slot == null and _on_drag.is_valid():
			_holder.modulate.a = 0.4             # what lies below shows where it can go
			_on_drag.call(e))
	_head = head

	_formula = UI.line_edit(tr("e.g. 2d6+3, d20 adv, 4d6kh3"))
	_formula.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_formula.text_changed.connect(func(t: String) -> void:
		_update_hint()
		if _room != null:
			_room.call("take_formula", t))
	_formula.text_submitted.connect(func(_t: String) -> void: _roll_field())
	_formula.gui_input.connect(_on_formula_key)
	var go := UI.primary(tr("Roll"), "dices", _roll_field)
	_hint = UI.label("", "Small")
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_color_override("font_color", AppTheme.MUTED)

	var quick := HFlowContainer.new()
	quick.add_theme_constant_override("h_separation", UI.s(4))
	quick.add_theme_constant_override("v_separation", UI.s(4))
	for sides: int in QUICK:
		var label := "d%d" % sides
		var b := UI.button(label, "", Callable(), "", tr("Roll 1%s · ⇧-click adds it to the formula") % label)
		b.custom_minimum_size.x = UI.s(42)
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.gui_input.connect(_on_quick_input.bind(b, sides))
		quick.add_child(b)
	quick.add_child(UI.button(tr("Advantage"), "chevron-up", func() -> void: _roll_mode("adv"), "", tr("Roll the formula (or a d20) with advantage: two d20, keep the higher")))
	quick.add_child(UI.button(tr("Disadvantage"), "chevron-down", func() -> void: _roll_mode("dis"), "", tr("Roll the formula (or a d20) with disadvantage: two d20, keep the lower")))

	var clear := UI.icon_button("trash-2", tr("Clear history"), func() -> void: hub().clear(), 15)
	_back = UI.icon_button("x", tr("Back to the dice"), func() -> void:
		hide_picker()
		_show_room(true), 15)
	_back.name = "BackToDice"
	_back.visible = false
	var hist_head := UI.hbox([UI.label(tr("History"), "Small"), UI.spacer(), clear, _back], 4)

	_list = UI.vbox([], 8)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty = UI.muted(tr("No rolls yet. Type a formula, click a die, or click an attack or damage value in a stat block."), true)   # i18n-ok
	_list.add_child(_empty)
	# dicegap (wave 8): the save target picker folds open above the history (both scroll together, so a long
	# party never pushes the drawer past the window)
	_picker = SavePicker.new()
	_picker.submitted.connect(_on_picker_submitted)
	_picker.raw_d20.connect(func(pl: Dictionary, mods: Dictionary) -> void:
		hide_picker()
		roll_payload(pl, {"adv": mods.get("adv", false), "dis": mods.get("dis", false), "open": false, "live": true}))
	_picker.cancelled.connect(hide_picker)
	var pick_panel := PanelContainer.new()
	pick_panel.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8, AppTheme.ACCENT, 1.0, 10, 8))
	pick_panel.add_child(_picker)
	_picker_fold = UI.collapsible(pick_panel, false)
	var scroll_body := UI.vbox([_picker_fold, hist_head, _list], 8)
	scroll_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll = UI.scroll(scroll_body)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL

	_tv_note = UI.label("", "Small")
	_tv_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tv_note.add_theme_color_override("font_color", AppTheme.WARNING)
	_tv_note.visible = false
	var foot := UI.label(tr("⌘⇧D opens and closes the dice tray"), "Small")
	foot.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	foot.add_theme_color_override("font_color", AppTheme.FAINT)

	_apply_visibility_buttons()
	_update_hint()
	_room_slot = UI.margin(Control.new(), 0, 0, 0)
	UI.clear(_room_slot)
	_room_slot.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_room_slot.visible = false
	_room_slot.size_flags_stretch_ratio = 2.4
	_formula_row = UI.hbox([_formula, go], 6)
	var line := UI.sep()
	_own = [quick, _ext_fold, _throw_fold, line, foot]
	_body = UI.vbox([head, _formula_row, _hint, quick, _ext_fold, _throw_fold, line, _room_slot, _scroll, _tv_note, foot], 8)
	return _body

# ================================================================ thrown dice (extension in the dock "dice.source")

const THROW_H := 236.0


func _build_throw_box() -> void:
	var b := Control.new()
	b.custom_minimum_size = UI.sv(W - 30, THROW_H)
	b.clip_contents = true
	_throw_fold = UI.collapsible(b, false)
	_ext_slot = UI.vbox([], 6)
	_ext_fold = UI.collapsible(_ext_slot, false)
	_stage.box = b
	_stage.drawer_open = func() -> float: return float(UI.s(W + 4 + M)) if _open else 0.0
	_stage.on_box = func(show: bool) -> void:
		if show:
			open_tray(false)
		if _room != null:
			if show:
				_show_room(true)
			return
		_throw_fold.expanded = show


## An extension that throws dice came or went: its settings for this panel.
func _on_dock(name: String) -> void:
	if name != "dice.source" or _ext_slot == null:
		return
	UI.clear(_ext_slot)
	var m := Extensions.manifest_at(name)
	_set_room(DiceThrow.source().call("panel", _room_host(m)) if DiceThrow.has_panel() else null)
	if _room != null:
		return
	var rows := ExtSettings.rows(m, true) if not m.is_empty() else []
	for r: Array in rows:
		_ext_slot.add_child(UI.form_row(str(r[0]), r[1], 92))
	_ext_fold.expanded = not rows.is_empty()


## The panel of the extension fills the tray; the formula field goes into it, the hint stands below. null: the tray as it always was.
func _set_room(room: Control) -> void:
	if _formula.get_parent() != _formula_row:
		_formula.reparent(_formula_row, false)
		_formula_row.move_child(_formula, 0)
	if _room != null:
		_room.queue_free()
	_room = room
	for c in _own:
		c.visible = room == null
	_body.move_child(_hint, 2)
	if room != null:
		_body.move_child(_hint, _room_slot.get_index())       # right below it
		_room_slot.add_child(room)
	_formula_row.visible = _formula.get_parent() == _formula_row
	_show_room(room != null)
	_update_hint()


## The room, or the history with the saving throws in its place.
func _show_room(on: bool) -> void:
	_in_front = on
	_layout()


## In a high window the history stands below the room.
func _layout() -> void:
	if _body == null or _scroll == null:
		return
	var both := _room != null and _free_height() >= UI.s(ROOM_H + HISTORY_H)
	if both and not is_picker_open():
		_in_front = true
	_room_slot.visible = _room != null and _in_front
	_scroll.visible = _room == null or both or not _in_front
	_back.visible = _room != null and not _in_front
	if _room != null and _room.has_method("history_below"):
		_room.call("history_below", both)


## What the room and the history have to share.
func _free_height() -> float:
	var gap := float(_body.get_theme_constant("separation"))
	var out := _body.size.y + gap
	for c: Control in _body.get_children():
		if c.visible and c != _room_slot and c != _scroll:
			out -= c.get_combined_minimum_size().y + gap
	return out - gap


func _room_host(m: Dictionary) -> Dictionary:
	return {
		"roll": func(f: String) -> void: _roll_in_room(f),
		"again": func(r: Dictionary) -> void: reroll(r, true, true),
		"dice": DiceThrow.dice_of,
		"actions": _room_actions,
		"note": func(r: Dictionary) -> String:
			var o := _outcome(r)
			return str(o[0]) if not o.is_empty() else "",
		"history": func() -> void: _show_room(false),
		"settings": func() -> Array: return ExtSettings.rows(m).filter(func(x: Array) -> bool: return (x[1] as Control).name != "Ext_design"),
		"set": func(key: String, v: Variant) -> void: ExtSettings.set_value(m, key, v),
		"formula": func(t: String) -> void:
			_formula.text = t
			_update_hint(),
		"field": _formula,
		"about": func(t: String) -> String:
			var st := DiceEngine.stats(t)
			return stats_text(st) if bool(st["ok"]) else "",
		"leave": func() -> void: _stage.go_now(),
		"close": close_tray,
	}


func _roll_in_room(f: String) -> void:
	var res := roll(f, {"open": false, "live": true, "in_panel": true})
	if bool(res["ok"]):
		_remember(f)


## What can be done with a result in the room: the same as on its card.
func _room_actions(r: Dictionary) -> Array:
	var out: Array = []
	var crit := bool(r.get("crit", false))
	if r.get("damage") is Array:
		for f: Variant in (r["damage"] as Array).slice(0, 3):
			var fs := str(f)
			out.append(["%s %s" % [tr("Critical damage") if crit else tr("Damage"), _short(fs)] if out.is_empty() else "+ " + _short(fs), "swords", func() -> void:
				roll_damage(r, fs, {"open": false, "live": true, "in_panel": true})])
	if str(r.get("visibility", "gm")) != "public" or not bool(r.get("shown_on_tv", false)):
		if hub().tv_connected():
			out.append([tr("Show to the players"), "tv", func() -> void: show_on_tv(r)])
	return out


func _vis_button(text: String, icon_name: String, tip: String, group: ButtonGroup, value: String) -> Button:
	var b := UI.chip(text, false)
	b.icon = UI.icon(icon_name, 14)
	b.button_group = group
	b.tooltip_text = tip
	b.toggled.connect(func(on: bool) -> void:
		if on:
			App.set_setting("dice_visibility", value)
			_update_tv_note())
	return b


func _apply_visibility_buttons() -> void:
	var pub := default_visibility() == "public"
	_vis_public.set_pressed_no_signal(pub)
	_vis_gm.set_pressed_no_signal(not pub)
	_update_tv_note()


func _update_tv_note() -> void:
	if _tv_note == null:
		return
	var text := ""
	if default_visibility() == "public":
		if not hub().tv_connected():
			text = tr("The player display is not open: public rolls are only listed here until you open it in Play.")
		elif not hub().tv_visible():
			# dicegap (wave 8): blackout / Ready / calibration cover the dice overlay
			text = tr("The player display is covered (blackout, Ready or calibration screen): public rolls are only listed here.")
	_tv_note.text = text
	_tv_note.visible = not text.is_empty()

# ================================================================ save target picker (dicegap, wave 8)

func _show_picker(p: Dictionary, mods: Dictionary = {}) -> void:
	_picker.setup(p, mods)
	_picker_fold.expanded = true
	_show_room(false)
	_scroll.scroll_vertical = 0


func hide_picker() -> void:
	if _picker_fold != null:
		_picker_fold.expanded = false
		_layout()


func is_picker_open() -> bool:
	return _picker_fold != null and _picker_fold.expanded


## The picker itself (tests / Play integration: picker().setup(payload) + picker().selected_targets()).
func picker() -> SavePicker:
	return _picker


func _on_picker_submitted(dc: int, ability: String, targets: Array, opts: Dictionary) -> void:
	var o := opts.duplicate()
	o["open"] = false      # advantage / disadvantage are already in each target (picker: click modifiers + conditions)
	var res := roll_saves(dc, ability, targets, o)
	if not bool(res["ok"]):
		App.toast(str(res["error"]), "warning")
		return
	hide_picker()

# ================================================================ player display hosting

## The player window (play/) does not host the dice overlay itself yet, so the tray attaches one to it
## whenever Play opens its window (Play.tv_changed). Idempotent: an overlay play/ adds itself is reused.
func _watch_player_window() -> void:
	var play := get_node_or_null("/root/Play")
	if play == null or not play.has_signal("tv_changed"):
		return
	if not play.is_connected("tv_changed", _on_tv_changed):
		play.connect("tv_changed", _on_tv_changed)
	_on_tv_changed()


func _on_tv_changed() -> void:
	if not is_inside_tree():
		return
	var play := get_node_or_null("/root/Play")
	var w: Variant = play.get("window") if play != null else null
	if w is Window and is_instance_valid(w):
		DiceTvOverlay.host_in(w)
	# a closing window is freed at the end of the frame: re-check the connection afterwards
	if is_inside_tree():
		await get_tree().process_frame
	if is_inside_tree():
		_sync()

# ================================================================ open / close

func is_open() -> bool:
	return _slot.is_visible_in_tree() if _slot != null else _open


func is_docked() -> bool:
	return _slot != null


## Shown where it is: the docked panel comes to the front, the drawer slides out.
func open_tray(focus: bool = true) -> void:
	if _slot != null:
		_apply_visibility_buttons()
		if not is_open() and _reveal.is_valid():
			_reveal.call()
	elif not _open:
		_open = true
		_apply_visibility_buttons()
		UI.slide(_holder, true, W + 4 + M)
	if focus and _room != null and _room.has_method("take_focus"):
		_room.call("take_focus")
	elif focus and _formula != null:
		_formula.grab_focus()
		_formula.select_all()


## The drawer slides away; a docked panel stays (× undocks it).
func close_tray() -> void:
	if _formula != null and _formula.has_focus():
		_formula.release_focus()
	if not _open or _slot != null:
		return
	_open = false
	UI.slide(_holder, false, W + 4 + M)


func _on_shut() -> void:
	if _slot != null and _undock.is_valid():
		_undock.call()
	else:
		close_tray()


## The view on screen can take the tray as a panel: `wish` docks it, `drag` starts moving it (InputEvent). Invalid
## callables: it cannot.
func dockable(wish: Callable, drag: Callable) -> void:
	_on_dock_wish = wish
	_on_drag = drag
	_dress()


## Into a panel of the view (null: back into the drawer, closed). reveal: brings that panel to the front, undock: ends it.
func dock_into(slot: Control, reveal := Callable(), undock := Callable()) -> void:
	_reveal = reveal
	_undock = undock
	if slot == _slot or _body == null:
		return
	_slot = slot
	_open = false
	_holder.visible = false
	_holder.custom_minimum_size.x = 0.0
	if _body.get_parent() != null:
		_body.get_parent().remove_child(_body)
	(slot if slot != null else _panel).add_child(_body)
	_dress()
	_layout()


## main.gd: another view is open.
func view_changed(id: String) -> void:
	if id != "play":
		_stage.leave_map()


func _dress() -> void:
	if _panel == null:
		return
	var sb := AppTheme.sb(AppTheme.SURFACE, 10, AppTheme.BORDER, 1, 14, 12)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = UI.s(14)
	_panel.add_theme_stylebox_override("panel", sb)
	_panel.offset_left = UI.s(4)
	_panel.offset_right = UI.s(4 + W)
	_panel.offset_top = UI.s(M)
	_panel.offset_bottom = -UI.s(M) - StatusBar.height()
	_pin.visible = _slot == null and _on_dock_wish.is_valid()
	_shut.tooltip_text = tr("Undock: the dice slide out over the view again") if _slot != null else tr("Close (⌘⇧D)")
	_head.mouse_default_cursor_shape = Control.CURSOR_MOVE if _slot == null and _on_drag.is_valid() else Control.CURSOR_ARROW


## _input runs before GUI dispatch and before every view's _unhandled_key_input, so the map editor, the asset
## editor and the campaign tree (⌘D = duplicate, also with ⇧) never see ⌘⇧D.
func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and not event.pressed and _holder != null and _holder.modulate.a < 1.0:
		_holder.modulate.a = 1.0                 # dragged by its head and let go
	var e := KeyMap.read("", event)
	if e == null or not App.configured or not is_shortcut(e):
		return
	if not e.echo:
		toggle()
	get_viewport().set_input_as_handled()

# ================================================================ rolling from the tray

func _roll_field() -> void:
	var f := _formula.text.strip_edges()
	if f.is_empty():
		f = "1d20"
	var res := roll(f, {"open": false, "live": true, "in_panel": true})
	if not bool(res["ok"]):
		_hint.text = str(res["error"])
		_hint.visible = true
		_hint.add_theme_color_override("font_color", AppTheme.DANGER)
		return
	_remember(f)
	_formula.select_all()


## Advantage / disadvantage buttons: the formula (empty = 1d20) must contain a d20 — a damage formula
## gives an error instead of an invented d20 merged into it.
func _roll_mode(mode: String) -> void:
	var f := _formula.text.strip_edges()
	if f.is_empty():
		f = "1d20"
	var res := roll(f, {"mode": mode, "open": false, "live": true})
	if not bool(res["ok"]):
		_hint.text = str(res["error"])
		_hint.visible = true
		_hint.add_theme_color_override("font_color", AppTheme.DANGER)
		return
	if f != "1d20":
		_remember(f)


func _on_quick_input(e: InputEvent, b: Button, sides: int) -> void:
	var mb := e as InputEventMouseButton
	if mb == null or not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	b.accept_event()
	var die := "d%d" % sides
	if mb.shift_pressed:
		var t := _formula.text.strip_edges()
		_formula.text = (t + "+1" + die) if not t.is_empty() else "1" + die
		_formula.caret_column = _formula.text.length()
		_update_hint()
		return
	roll("1" + die, {"open": false, "live": true})


func _remember(f: String) -> void:
	_recall.erase(f)
	_recall.append(f)
	while _recall.size() > 30:
		_recall.pop_front()
	_recall_at = -1


func _on_formula_key(e: InputEvent) -> void:
	var k := e as InputEventKey
	if k == null or not k.pressed:
		return
	match k.keycode:
		KEY_ESCAPE:
			close_tray()
			_formula.accept_event()
		KEY_UP, KEY_DOWN:
			if _recall.is_empty():
				return
			if _recall_at < 0:
				_recall_at = _recall.size()
			_recall_at = clampi(_recall_at + (-1 if k.keycode == KEY_UP else 1), 0, _recall.size() - 1)
			_formula.text = _recall[_recall_at]
			_formula.caret_column = _formula.text.length()
			_update_hint()
			_formula.accept_event()


func _update_hint() -> void:
	if _hint == null:
		return
	_hint.add_theme_color_override("font_color", AppTheme.MUTED)
	_hint.visible = _room == null
	var f := _formula.text.strip_edges()
	if f.is_empty():
		_hint.text = tr("Enter rolls 1d20. Also: 4d6kh3, 2d20kl1, 3d6!, 3d6!!, 2d6r1, 1d20cs>=19, (2d6+3)*2, 8d6/2, 1d8[fire]+2, dF, d%, “vs 15”.")
		return
	var st := DiceEngine.stats(f)
	if not bool(st["ok"]):
		_hint.text = DiceEngine.validate(f)
		_hint.visible = true
		_hint.add_theme_color_override("font_color", AppTheme.DANGER)
		return
	_hint.text = stats_text(st)


## "Range 5–15 · average 10" (exact average; omitted when unknown, open ends for exploding dice).
static func stats_text(st: Dictionary) -> String:
	var lo := int(st["min"])
	var hi := int(st["max"])
	var omin := bool(st.get("open_min", false))
	var omax := bool(st.get("open_max", false))
	var parts := PackedStringArray()
	if omin and omax:
		parts.append(I18n.t("No upper or lower limit (exploding dice)"))
	elif omax:
		parts.append(I18n.t("Minimum %d, no maximum (exploding dice)") % lo)
	elif omin:
		parts.append(I18n.t("Maximum %d, no minimum (exploding dice)") % hi)
	elif lo < 0 or hi < 0:
		# dicegap-fix: "−10 – −1" instead of the hard to read "-10–-1"
		parts.append(I18n.t("Range %s – %s") % [_minus(lo), _minus(hi)])
	else:
		parts.append(I18n.t("Range %d–%d") % [lo, hi])
	if bool(st.get("avg_known", true)):
		var a := float(st["avg"])
		var num := String.num(a, 2 if absf(a) < 100.0 else 1)
		if num.contains("."):
			num = num.rstrip("0").trim_suffix(".")
		if I18n.language == "de":
			num = num.replace(".", ",")
		if num.begins_with("-"):
			num = "−" + num.substr(1)          # a real minus sign, like the range
		parts.append(I18n.t("average %s") % num)
	else:
		# dicegap (wave 8): say why instead of silently leaving the average out (exact only within the budget)
		parts.append(I18n.t("average not computed (too many combinations)"))
	return " · ".join(parts)

## An integer with a real minus sign (U+2212).
static func _minus(v: int) -> String:
	return ("−%d" % -v) if v < 0 else str(v)

# ================================================================ history cards

func _sync() -> void:
	if _list == null:
		return
	var hist := hub().history
	# one card per roll — or per save group (dicegap, wave 8: damage + every saver of one roll_saves call)
	var want: Array[Dictionary] = []
	var seen_groups := {}
	for k in range(hist.size() - 1, -1, -1):
		if want.size() >= MAX_CARDS:
			break
		var r: Dictionary = hist[k]
		var gid := str(r.get("group", ""))
		if gid.is_empty():
			want.append({"key": str(r["id"]), "r": r})
		elif not seen_groups.has(gid):
			seen_groups[gid] = true
			want.append({"key": "g:" + gid, "r": r, "members": hub().group_members(gid)})
	var keep := {}
	for it: Dictionary in want:
		keep[str(it["key"])] = true
	for id: String in _cards.keys():
		if not keep.has(id):
			(_cards[id] as Control).queue_free()
			_cards.erase(id)
	var pos := 0
	for it: Dictionary in want:
		var id := str(it["key"])
		var r: Dictionary = it["r"]
		var stamp := "%s|%s" % [r.get("shown_on_tv", false), r.get("visibility", "")]
		if it.has("members"):
			var parts := PackedStringArray()
			for mr: Dictionary in it["members"]:
				parts.append("%s|%s|%s" % [mr.get("id", ""), mr.get("shown_on_tv", false), mr.get("visibility", "")])
			stamp = ",".join(parts)
		var card: Control = _cards.get(id)
		if card != null and str(card.get_meta("stamp", "")) != stamp:
			card.queue_free()
			_list.remove_child(card)
			card = null
		if card == null:
			card = _group_card(it["members"]) if it.has("members") else _card(r)
			card.set_meta("stamp", stamp)
			_cards[id] = card
			_list.add_child(card)
			if pos == 0 and not App.is_headless() and float(r.get("time", 0.0)) > Time.get_unix_time_from_system() - 1.0:
				card.modulate.a = 0.0
				App.keep_smooth(0.3)         # a roll of a phone comes without input here
				card.create_tween().tween_property(card, "modulate:a", 1.0, 0.2)
		_list.move_child(card, pos)
		pos += 1
	_empty.visible = want.is_empty()
	_list.move_child(_empty, _list.get_child_count() - 1)
	if pos > 0:
		_scroll.scroll_vertical = 0
	_update_tv_note()


func _card(r: Dictionary) -> Control:
	var crit := bool(r.get("crit", false))
	var fumble := bool(r.get("fumble", false))
	var accent := AppTheme.SUCCESS if crit else (AppTheme.DANGER if fumble else AppTheme.BORDER)
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8, accent, 1.0 if (crit or fumble) else 0.0, 10, 8))

	var title_text := str(r.get("label", ""))
	if title_text.is_empty():
		title_text = str(r.get("formula", ""))
	var who := str(r.get("who", ""))
	var title := UI.label(title_text, "")
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.tooltip_text = title_text
	var pub := str(r.get("visibility", "gm")) == "public"
	var vis := UI.icon_rect("tv" if pub else "eye-off", 14, AppTheme.ACCENT if pub else AppTheme.FAINT)
	vis.tooltip_text = tr("Public roll") if pub else tr("GM only")
	vis.mouse_filter = Control.MOUSE_FILTER_STOP
	var time := UI.label(Time.get_time_string_from_unix_time(int(float(r.get("time", 0.0)) + _tz_bias())).substr(0, 5), "Small")
	time.add_theme_color_override("font_color", AppTheme.FAINT)
	var top := UI.hbox([title, vis, time], 6)
	var rows: Array = []
	if not who.is_empty():
		var w := UI.label(who, "Small")
		w.add_theme_color_override("font_color", AppTheme.MUTED)
		w.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		rows.append(w)
	rows.push_front(top)

	var total := UI.label(str(int(r.get("total", 0))), "H1")
	total.add_theme_color_override("font_color", AppTheme.SUCCESS if crit else (AppTheme.DANGER if fumble else AppTheme.TEXT))
	total.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	rows.append(UI.hbox([_dice_flow(r), total], 8))

	var bd_text := str(r.get("breakdown", ""))
	if bd_text.length() > BD_CHARS:
		bd_text = bd_text.substr(0, BD_CHARS) + " …"
	var bd := UI.label(bd_text, "Small")
	bd.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bd.add_theme_color_override("font_color", AppTheme.MUTED)
	bd.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	rows.append(bd)

	if int(r.get("app_dice", 0)) > 0:
		var ad := UI.label(tr("%d of the dice did not lie flat: rolled by the app") % int(r["app_dice"]), "Small")
		ad.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		ad.add_theme_color_override("font_color", AppTheme.FAINT)
		rows.append(ad)

	var outcome := _outcome(r)
	if not outcome.is_empty():
		var o := UI.label(outcome[0], "Small")
		o.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		o.add_theme_color_override("font_color", outcome[1])
		rows.append(o)

	# damage buttons wrap (HFlow) and are shortened, so the card never widens the drawer past W
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", UI.s(4))
	flow.add_theme_constant_override("v_separation", UI.s(2))
	if r.get("damage") is Array:
		var n := 0
		for f: Variant in r["damage"]:
			if n >= 3:
				break
			var fs := str(f)
			var label := (tr("Critical damage") if crit else tr("Damage")) if n == 0 else "+ " + _short(fs)
			var b := UI.button(_fit(label), "swords" if n == 0 else "", func() -> void: roll_damage(r, fs, {"open": false, "live": true}), "Flat",
				(tr("Roll %s (critical hit: dice doubled)") if crit else tr("Roll %s")) % fs)
			b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			flow.add_child(b)
			n += 1
	var icons := UI.hbox([], 2)
	if not pub or not bool(r.get("shown_on_tv", false)):
		icons.add_child(UI.icon_button("tv", tr("Show on the player display"), func() -> void: show_on_tv(r), 15))
	icons.add_child(UI.icon_button("rotate-ccw", tr("Roll again"), func() -> void: reroll(r, true), 15))
	icons.size_flags_vertical = Control.SIZE_SHRINK_END
	rows.append(UI.hbox([flow, icons], 4))
	p.add_child(UI.vbox(rows, 4))
	return p


## One card for a save group: title (DC · ability save), effect + who forces it, the damage roll, then one row
## per saver: name · d20 + bonus · total · success / failure · damage taken. (dicegap, wave 8)
func _group_card(members: Array) -> Control:
	var saves: Array = []
	var dmg: Dictionary = {}
	for r: Dictionary in members:
		if r.has("save"):
			saves.append(r)
		elif str(r.get("kind", "")) == "damage":
			dmg = r
	var head: Dictionary = (saves[0]["save"] if not saves.is_empty() else {}) as Dictionary
	var first: Dictionary = members[0] if not members.is_empty() else {}
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 8, AppTheme.BORDER, 0.0, 10, 8))
	var abn := I18n.t(str(SaveBonus.ABILITY_NAMES.get(str(head.get("ability", "")), "Saving throw")))
	var title := UI.label(tr("%s save · DC %d") % [abn, int(head.get("dc", 0))], "")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var any_public := false
	var all_shown := true
	for r: Dictionary in saves:
		if str(r.get("visibility", "gm")) == "public":
			any_public = true
			all_shown = all_shown and bool(r.get("shown_on_tv", false))
	var vis := UI.icon_rect("tv" if any_public else "eye-off", 14, AppTheme.ACCENT if any_public else AppTheme.FAINT)
	vis.tooltip_text = tr("Public roll") if any_public else tr("GM only")
	vis.mouse_filter = Control.MOUSE_FILTER_STOP
	var time := UI.label(Time.get_time_string_from_unix_time(int(float(first.get("time", 0.0)) + _tz_bias())).substr(0, 5), "Small")
	time.add_theme_color_override("font_color", AppTheme.FAINT)
	var rows: Array = [UI.hbox([UI.icon_rect("shield", 14, AppTheme.ACCENT), title, vis, time], 6)]
	var sub := PackedStringArray()
	if not str(head.get("effect", "")).is_empty():
		sub.append(DiceText.action_label(str(head["effect"])))
	if not str(head.get("forced_by", "")).is_empty():
		sub.append(str(head["forced_by"]))
	if not sub.is_empty():
		var w := UI.label(" · ".join(sub), "Small")
		w.add_theme_color_override("font_color", AppTheme.MUTED)
		w.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		w.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		rows.append(w)
	if not dmg.is_empty():
		var dt := tr("Damage %s") % str(dmg.get("breakdown", ""))
		if bool(head.get("half", false)):
			dt += " · " + tr("half on a success")
		var dl := UI.label(dt, "Small")
		dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		dl.add_theme_color_override("font_color", AppTheme.MUTED)
		dl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		rows.append(dl)
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", UI.s(8))
	grid.add_theme_constant_override("v_separation", UI.s(3))
	for r: Dictionary in saves:
		var sv: Dictionary = r["save"]
		var nm := UI.label(str(sv["name"]), "")
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nm.clip_text = true
		nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		nm.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		nm.tooltip_text = str(r.get("breakdown", ""))
		if bool(sv.get("hidden", false)):
			nm.text += " " + tr("(hidden)")
		var mode := str(sv.get("mode", ""))
		var roll_txt := "%d%s" % [int(sv["roll"]), ("%+d" % int(sv["bonus"])) if int(sv["bonus"]) != 0 else ""]
		if mode == "adv":
			roll_txt += " ▲"
		elif mode == "dis":
			roll_txt += " ▼"
		var rl := UI.label(roll_txt, "Small")
		rl.add_theme_color_override("font_color", AppTheme.MUTED)
		rl.tooltip_text = str(r.get("breakdown", ""))
		rl.mouse_filter = Control.MOUSE_FILTER_STOP
		var ok := bool(sv["success"])
		var verdict := tr("fails") if bool(sv.get("auto_fail", false)) else str(int(sv["total"]))
		var tot := UI.label(verdict, "")
		tot.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		tot.add_theme_color_override("font_color", AppTheme.SUCCESS if ok else AppTheme.DANGER)
		tot.tooltip_text = (tr("Success") if ok else tr("Failure")) + (" · " + I18n.t(str(sv.get("reason", ""))) if bool(sv.get("auto_fail", false)) else "")
		tot.mouse_filter = Control.MOUSE_FILTER_STOP
		var dmg_txt := ""
		if int(sv.get("damage", -1)) >= 0:
			dmg_txt = tr("−%d HP") % int(sv["damage"]) if int(sv["damage"]) > 0 else tr("no damage")
		else:
			dmg_txt = tr("Success") if ok else tr("Failure")
		var dl2 := UI.label(dmg_txt, "Small")
		dl2.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		dl2.add_theme_color_override("font_color", AppTheme.TEXT if int(sv.get("damage", -1)) > 0 else (AppTheme.SUCCESS if ok else AppTheme.DANGER))
		for c: Control in [nm, rl, tot, dl2]:
			grid.add_child(c)
	rows.append(grid)
	var icons := UI.hbox([UI.spacer()], 2)
	if not (any_public and all_shown):
		icons.add_child(UI.icon_button("tv", tr("Show on the player display"), func() -> void: show_on_tv(first), 15))
	icons.add_child(UI.icon_button("rotate-ccw", tr("Roll again"), func() -> void: reroll(first), 15))
	rows.append(icons)
	p.add_child(UI.vbox(rows, 4))
	return p


func _short(f: String) -> String:
	var i := f.find("[")
	return f if i < 0 else "%s %s" % [f.substr(0, i), f.substr(i + 1).trim_suffix("]")]


static func _fit(text: String) -> String:
	return text if text.length() <= BTN_CHARS else text.substr(0, BTN_CHARS - 1).strip_edges() + "…"


func _tz_bias() -> int:
	return int(Time.get_time_zone_from_system().get("bias", 0)) * 60


## [text, color] for crits, fumbles, DCs, recharges (empty: nothing to say).
func _outcome(r: Dictionary) -> Array:
	var kind := str(r.get("kind", ""))
	if kind == "recharge":
		return [tr("Recharged!"), AppTheme.SUCCESS] if r["success"] else [tr("Not recharged"), AppTheme.MUTED]
	if int(r.get("target", -1)) >= 0:
		return [(tr("DC %d: success") if r["success"] else tr("DC %d: failure")) % int(r["target"]), AppTheme.SUCCESS if r["success"] else AppTheme.DANGER]
	if int(r.get("versus", -1)) >= 0:
		if kind == "check":
			return [tr("vs DC %d: add the bonus of whoever makes the check") % int(r["versus"]), AppTheme.MUTED]
		return [tr("vs DC %d: add the saving creature's bonus to compare") % int(r["versus"]), AppTheme.MUTED]
	if bool(r.get("critical_damage", false)):
		return [tr("Critical hit: damage dice doubled"), AppTheme.SUCCESS]
	if bool(r.get("crit", false)):
		return [DiceEngine.crit_text(r), AppTheme.SUCCESS]      # worded from the face (cs / cf ranges, dicegap-fix)
	if bool(r.get("fumble", false)):
		return [DiceEngine.crit_text(r), AppTheme.DANGER]
	if str(r.get("mode", "")) == "adv":
		return [tr("With advantage"), AppTheme.MUTED]
	if str(r.get("mode", "")) == "dis":
		return [tr("With disadvantage"), AppTheme.MUTED]
	return []


## Small die chips: kept dice bright, dropped / rerolled dice faint; max. 24 shown.
func _dice_flow(r: Dictionary) -> Control:
	var fl := HFlowContainer.new()
	fl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fl.add_theme_constant_override("h_separation", UI.s(3))
	fl.add_theme_constant_override("v_separation", UI.s(3))
	var shown := 0
	var more := 0
	for t: Dictionary in r.get("terms", []):
		if t["kind"] != "dice":
			continue
		var sides := int(t["sides"])
		for d: Dictionary in t["dice"]:
			if shown >= 24:
				more += 1
				continue
			shown += 1
			var v := int(d["value"])
			var col := AppTheme.SURFACE3
			var border := Color.TRANSPARENT
			if bool(d.get("crit", false)):          # engine flags: d20 or a cs / cf crit range (wave 8)
				border = AppTheme.SUCCESS
			elif bool(d.get("fumble", false)):
				border = AppTheme.DANGER
			elif bool(d["exploded"]) or DiceThrow.mark_of(t, d) == "kept":     # the die that counts (advantage, 4d6kh3)
				border = AppTheme.ACCENT
			var l := UI.label(DiceEngine._face(v, sides), "Small")
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			var chip := PanelContainer.new()
			chip.add_theme_stylebox_override("panel", AppTheme.sb(col, 5, border, 1.0 if border.a > 0 else 0.0, 6, 1))
			chip.custom_minimum_size.x = UI.s(26)
			chip.add_child(l)
			chip.tooltip_text = "d%s" % ("F" if sides == 0 else str(sides))
			if not bool(d["kept"]):
				chip.modulate.a = 0.35
				chip.tooltip_text += " · " + (tr("rerolled") if bool(d["rerolled"]) else tr("dropped"))
			elif bool(d["exploded"]):
				chip.tooltip_text += " · " + tr("exploded")
			chip.mouse_filter = Control.MOUSE_FILTER_PASS
			fl.add_child(chip)
	if more > 0:
		fl.add_child(UI.label("+%d" % more, "Small"))
	return fl
