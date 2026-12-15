class_name DiceHub
extends RefCounted
## Process-wide roll history + signals (one instance: DiceHub.get_hub(), also DiceTray.hub()).
## Survives the main-scene rebuild of a language switch. No persistence: the session log (journal/)
## subscribes to `rolled` and keeps what it needs.
##
## Signals other modules can use:
##   rolled(result)            every recorded roll (GM-only ones too: check result.visibility)
##   tv_requested(result)      a roll should appear on the player display (DiceTvOverlay listens)
##   history_changed()         history list changed (new roll, cleared, entry updated)
##
## Recorded results are DiceEngine results plus:
##   id (String), time (unix float), visibility ("gm" | "public"), kind ("roll" | "attack" | "damage" |
##   "save" | "check" | "init" | "recharge"), who (creature name or ""), damage (Array of formulas for attack
##   rolls), shown_on_tv (bool), versus (int, optional: DC of a stat-block save link — shown as "vs DC N"
##   without a verdict, because the saver's bonus is unknown; target stays -1).
##   dicegap (wave 8): group (String: rolls of one DiceTray.roll_saves call — the effect's damage + one save per
##   target), save ({name, target_id, bonus, ability, dc, roll, success, damage, auto_fail, reason, mode, hidden}),
##   save_request (what "Roll again" needs), no_tv (bool: record() does not send it to the TV — a save group
##   is shown as ONE card instead).

signal rolled(result: Dictionary)
signal tv_requested(result: Dictionary)
signal history_changed

const MAX_HISTORY := 100

static var _hub: DiceHub

var history: Array[Dictionary] = []     # newest last
var _seq := 0


static func get_hub() -> DiceHub:
	if _hub == null:
		_hub = DiceHub.new()
	return _hub


## Store a result (adds id/time/visibility defaults), emit `rolled`, and send it to the TV if public.
func record(res: Dictionary) -> Dictionary:
	_seq += 1
	res["id"] = "r%d_%d" % [int(Time.get_unix_time_from_system()), _seq]
	res["time"] = Time.get_unix_time_from_system()
	if not res.has("visibility"):
		res["visibility"] = "gm"
	if not res.has("kind"):
		res["kind"] = "roll"
	if not res.has("who"):
		res["who"] = ""
	res["shown_on_tv"] = false
	history.append(res)
	while history.size() > MAX_HISTORY:
		history.pop_front()
	rolled.emit(res)
	_reword_log_crit(res)
	if res["visibility"] == "public" and bool(res.get("ok", false)) and not bool(res.get("no_tv", false)):
		show_on_tv(res)
	history_changed.emit()
	return res


## Journal keys SessionLog.dice_text uses for every crit / fumble (journal/i18n_de.gd translates them).
const _LOG_CRIT_KEYS := {"crit": "natural 20##log", "fumble": "natural 1##log"}


## dicegap-fix round 2: the session log (journal/ `SessionLog.dice_text`, logged from `rolled`) words EVERY crit as
## "(natural 20)" and every fumble as "(natural 1)". A crit range (1d20cs>=19 rolled 19), a fumble range (cf<=3 rolled
## 3) or a non-d20 group (1d12cs>=11 rolled 11) rolls other faces, and public entries reach the players' export. Right
## after `rolled`, the entry just logged for this roll gets DiceEngine.crit_text(res, true) ("critical, natural 19",
## "fumble, natural 3") through SessionLog's public update_entry. Returns true when an entry was reworded. A no-op when
## the words are already right (a real 20 / 1, or once journal/ words the line with crit_text itself), when no session
## is live, or without journal/.
func _reword_log_crit(res: Dictionary) -> bool:
	var crit := bool(res.get("crit", false))
	if not crit and not bool(res.get("fumble", false)):
		return false
	var right := DiceEngine.crit_text(res, true)
	var wrong := I18n.t(str(_LOG_CRIT_KEYS["crit" if crit else "fumble"]))
	if right.is_empty() or right == wrong:
		return false
	var tree := Engine.get_main_loop() as SceneTree
	var slog: Node = tree.root.get_node_or_null("SessionLog") if tree != null else null
	if slog == null or not slog.has_method("live") or not slog.has_method("entries") or not slog.has_method("update_entry"):
		return false
	var live: Variant = slog.call("live")
	if not (live is Dictionary) or (live as Dictionary).is_empty():
		return false
	var cid := str(live.get("campaign_id", ""))
	var sid := str(live.get("session_id", ""))
	var arr: Variant = slog.call("entries", cid, sid)
	if not (arr is Array):
		return false
	var list: Array = arr
	var rid := str(res.get("id", ""))
	for i in range(list.size() - 1, maxi(-1, list.size() - 41), -1):
		var e: Variant = list[i]
		if not (e is Dictionary):
			continue
		var refs: Variant = (e as Dictionary).get("refs", {})
		if not (refs is Dictionary) or str((refs as Dictionary).get("roll", "")) != rid:
			continue
		var text := str((e as Dictionary).get("text", ""))
		# dice_text puts the crit word last in "( … )": replace exactly that one ("natural 1" ≠ a label's "natural 12")
		var at := text.rfind(wrong + ")")
		if at < 0 or text.contains(right):
			return false
		var fixed := text.substr(0, at) + right + text.substr(at + wrong.length())
		return bool(slog.call("update_entry", cid, sid, str((e as Dictionary).get("id", "")), {"text": fixed}))
	return false


## Ask the player display to show the roll (also used to reveal a GM-only roll afterwards).
## shown_on_tv is only set when a display is listening, so the tray can offer "Show on the player
## display" again once the window is open.
func show_on_tv(res: Dictionary) -> void:
	res["shown_on_tv"] = tv_visible()
	tv_requested.emit(res)


## True when a player-display overlay is listening (the TV window is open).
func tv_connected() -> bool:
	return not tv_requested.get_connections().is_empty()


## True when a listening overlay can actually be seen: not covered by the blackout, the "Ready" screen,
## the calibration screen or a blind level peek (DiceTvOverlay.is_covered()). dicegap (wave 8).
func tv_visible() -> bool:
	for c: Dictionary in tv_requested.get_connections():
		var obj: Object = (c["callable"] as Callable).get_object()
		if obj == null or not obj.has_method("is_covered") or not bool(obj.call("is_covered")):
			return true
	return false


## All recorded results of one save group (DiceTray.roll_saves), oldest first.
func group_members(group: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if group.is_empty():
		return out
	for r: Dictionary in history:
		if str(r.get("group", "")) == group:
			out.append(r)
	return out


func find(id: String) -> Dictionary:
	for r: Dictionary in history:
		if str(r.get("id", "")) == id:
			return r
	return {}


func clear() -> void:
	history.clear()
	history_changed.emit()
