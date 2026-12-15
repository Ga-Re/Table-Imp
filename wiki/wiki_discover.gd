class_name WikiDiscover
extends RefCounted
## Automatic discovery in Play (wiki stage 4): events that would make the players know a page ASK the GM first
## (Yes / No in Play, nothing changes without an answer). Events: a scene played at a place (the place known, the place
## it lies in a rumour), an NPC token the players see on the TV (known), a handout shown (a page itself known, pages it
## names a rumour), an NPC action used (known). Never downgrades; a "No" is not asked again while the scene runs.

const RANK := {"unknown": 0, "rumour": 1, "known": 2}

static var _bus: Bus
static var _pending: Array = []          # [{key, cid, page_id, title, state, why}]
static var _declined: Dictionary = {}    # key -> true (cleared when another scene starts)
static var _watching := false


class Bus extends RefCounted:
	signal changed


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
	return _bus


## Connect to Play (once; Play view calls it).
static func watch() -> void:
	if _watching:
		return
	_watching = true
	Play.scene_changed.connect(_on_scene)
	Play.handout_shown.connect(_on_handout)


## The questions waiting for an answer.
static func pending() -> Array:
	return _pending.duplicate()


## Ask whether the players of campaign `cid` should know the page (`state` rumour | known). why: shown in the
## question and written to the log with the answer.
static func propose(cid: String, page_id: String, state: String, why: String) -> void:
	if cid.is_empty() or page_id.is_empty() or not RANK.has(state):
		return
	var n := Notes.get_note(page_id)
	if n.is_empty() or not Wiki.is_page(n):
		return
	if int(RANK[Wiki.known(cid, page_id)]) >= int(RANK[state]):
		return
	var key := "%s|%s|%s" % [cid, page_id, state]
	if _declined.has(key):
		return
	for p: Dictionary in _pending:
		if str(p["cid"]) == cid and str(p["page_id"]) == page_id:
			if int(RANK[str(p["state"])]) < int(RANK[state]):
				p["state"] = state                   # the stronger one wins
				p["key"] = key
				p["why"] = why
				bus().changed.emit()
			return
	_pending.append({"key": key, "cid": cid, "page_id": page_id, "title": str(n["title"]), "state": state, "why": why})
	bus().changed.emit()


## The GM's answer. yes: the players know it now (logged with the reason).
static func answer(key: String, yes: bool) -> void:
	for i in _pending.size():
		var p: Dictionary = _pending[i]
		if str(p["key"]) != key:
			continue
		_pending.remove_at(i)
		if yes:
			if int(RANK[Wiki.known(str(p["cid"]), str(p["page_id"]))]) < int(RANK[str(p["state"])]):
				Wiki.set_known(str(p["cid"]), str(p["page_id"]), str(p["state"]), str(p["why"]))
		else:
			_declined[key] = true
		bus().changed.emit()
		return


## Forget all questions (Play stopped, tests).
static func clear() -> void:
	_pending.clear()
	_declined.clear()
	bus().changed.emit()

# ================================================================ events

## A scene starts: its place on the world map (and the place that one lies in).
static func _on_scene() -> void:
	_declined.clear()
	_pending = _pending.filter(func(p: Dictionary) -> bool: return Wiki.known(str(p["cid"]), str(p["page_id"])) == "unknown" or str(p["state"]) == "known")
	bus().changed.emit()
	if not Play.is_running():
		return
	var sc := Play.active_scene()
	scene_played(str(sc.get("campaign_id", "")), sc)


static func scene_played(cid: String, sc: Dictionary) -> void:
	var place_id := str(sc.get("place_id", ""))
	if cid.is_empty() or place_id.is_empty():
		return
	var p := Atlas.get_place(cid, place_id)
	var pid := str(p.get("page_id", ""))
	if pid.is_empty():
		return
	var page := Notes.get_note(pid)
	propose(cid, pid, "known", I18n.t("scene “%s” played there") % str(sc.get("title", "")))
	var parent := Wiki.parent_title(page)
	if not parent.is_empty():
		propose(cid, Wiki.find(Wiki.world_id_of(page), parent), "rumour", I18n.t("%s lies in it") % str(page["title"]))


## A handout on the TV: a wiki page shown is known, pages its text names are a rumour.
static func _on_handout(h: Dictionary) -> void:
	if not Play.is_running():
		return
	handout_shown(str(Play.active_scene().get("campaign_id", "")), h)


static func handout_shown(cid: String, h: Dictionary) -> void:
	if cid.is_empty() or h.get("atlas") is Dictionary:
		return
	var wid := str(Wiki.world_of(cid).get("id", ""))
	var note_id := str(h.get("note_id", ""))
	var shown := Notes.get_note(note_id) if not note_id.is_empty() else {}
	var why := I18n.t("handout “%s” shown") % str(h.get("title", shown.get("title", "")))
	if not shown.is_empty() and Wiki.is_page(shown) and Wiki.world_id_of(shown) == wid:
		propose(cid, note_id, "known", why)
	var text := "%s\n%s\n%s" % [str(h.get("text", "")), str(shown.get("body", "")), str(h.get("caption", ""))]
	if not str(h.get("asset_id", "")).is_empty():
		text += "\n" + str(Library.get_item(str(h["asset_id"])).get("name", ""))
	text = Wiki.strip_gm(text)
	for p: Dictionary in Wiki.pages(wid):
		if str(p["id"]) != note_id and WikiText.names(text, str(p["title"])):
			propose(cid, str(p["id"]), "rumour", why)


## An action of an NPC was used in Play.
static func action_used(npc_id: String, cid: String) -> void:
	var npc := NpcStore.get_npc(npc_id)
	if npc.is_empty() or not Play.is_running():
		return
	propose(cid, str(npc.get("page_id", "")), "known", I18n.t("action of %s used") % str(npc["name"]))


## NPC tokens the players see on the TV right now (Play view calls this now and then). without_tv: also when the player
## window is closed (tests).
static func check_tokens(without_tv: bool = false) -> void:
	if not Play.is_running() or not (without_tv or Play.is_player_window_open()):
		return
	var view := Play.get_view()
	if view == null:
		return
	var cid := str(Play.active_scene().get("campaign_id", ""))
	for t: Variant in Play.tokens():
		if not (t is Dictionary) or not str((t as Dictionary).get("kind", "")) in ["npc", "monster"]:
			continue
		if not view.token_seen_by_players(str(t.get("id", ""))):
			continue
		var npc := NpcActions.npc_of_token(t)
		if not npc.is_empty():
			propose(cid, str(npc.get("page_id", "")), "known", I18n.t("seen on the TV"))
