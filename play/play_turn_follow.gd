class_name PlayTurnFollow
extends Node
## What happens on the GM's side when the next figure's turn begins (31 Dec 2026), whoever ended the last one (strip,
## Space, a phone, undo): its figure is selected, the map goes to it when it is not in sight (setting "play_follow_turn"),
## and what has to be thought of now is said once – a condition that ends, a death save (setting "play_turn_notes").
## note_of() is the same as a value in the status bar for as long as the turn lasts.

const FOLLOW := "play_follow_turn"
const NOTES := "play_turn_notes"
const EDGE := 0.1                        # a figure in the outer tenth of the free map does not count as in sight

var _pv: PlayView
var _turn := ""


func setup(pv: PlayView) -> PlayTurnFollow:
	_pv = pv
	name = "TurnFollow"
	_turn = _key()
	Play.initiative_changed.connect(_on_changed)
	Play.scene_changed.connect(func() -> void: _turn = _key())
	return self


func _key() -> String:
	var ini := Play.initiative
	return "%d:%s" % [ini.round_no, ini.current_id()] if Play.is_running() and ini.in_combat() else ""


func _on_changed() -> void:
	var key := _key()
	if key == _turn:
		return
	_turn = key
	if key.is_empty() or bool(Play._loading) or not _pv.is_visible_in_tree():
		return
	var c := Play.initiative.current()
	_go.call_deferred(str(c["id"]))
	if not Play.history.busy:
		_remind(c)


func _go(id: String) -> void:
	var c := Play.initiative.find(id)
	if c.is_empty() or str(c["token_id"]).is_empty() or not Play.has_map():
		return
	var t := Play.find_token(str(c["token_id"]))
	if t.is_empty():
		if bool(App.get_setting(FOLLOW, true)) and not _pv.tools.is_busy():
			PlayInitiativePanel.focus_token(c, true)         # it stands on another level
		return
	Play.set_selected(str(c["token_id"]))
	if bool(App.get_setting(FOLLOW, true)) and not _pv.tools.is_busy():
		bring(Store.v2(t.get("pos")))


## Moves the map only as far as needed to have `pos` in the middle of what is free of panels – not at all when it is in sight.
func bring(pos: Vector2) -> void:
	var v := Play.get_view()
	var free := _pv.free_map()
	var to := v.target_view()                # it may still be on its way to the figure before
	var at: Vector2 = (pos - to[0]) * to[1] + v.size * 0.5
	if free.grow_individual(-free.size.x * EDGE, -free.size.y * EDGE, -free.size.x * EDGE, -free.size.y * EDGE).has_point(at) and not _pv.is_covered(at):
		return
	v.set_view(pos - (free.get_center() - v.size * 0.5) / to[1], to[1], true)


func _remind(c: Dictionary) -> void:
	if not bool(App.get_setting(NOTES, true)):
		return
	var name := str(c["name"])
	var id := str(c["id"])
	if due(c):
		App.offer(tr("%s: a death save is due") % name, tr("Roll##death save"), func() -> void: RemoteApi.death_save(str(c["character_id"]), "roll", true), "warning")
		return
	var over := ending(c)
	if over.size() == 1:
		App.offer(tr("%s: %s ends now") % [name, PlayPanel.condition_label(over[0], c["conditions"])], tr("Remove"), func() -> void: _remove(id, over), "warning")
	elif over.size() > 1:
		App.offer(tr("%s: %d conditions end now") % [name, over.size()], tr("Remove"), func() -> void: _remove(id, over), "warning")


func _remove(id: String, conds: Array) -> void:
	for k: String in conds:
		if PlayInitiative.has_cond(Play.initiative.find(id), k):
			Play.initiative.toggle_condition(id, "Exhaustion" if k.begins_with("Exhaustion") else k)


## Has it a death save to make (not stable, not dead)?
static func due(c: Dictionary) -> bool:
	return PlayDeathRow.dying(c) and str(RemoteApi.death_view(Campaigns.get_character(str(c["character_id"]))).get("state", "")) == "dying"


## Conditions whose last round has begun.
static func ending(c: Dictionary) -> Array:
	var keys: Array = (c["conditions"] as Array).duplicate()
	if bool(c["concentration"]):
		keys.push_front("Concentration")
	return keys.filter(func(k: Variant) -> bool: return PlayInitiative.rounds_left(c, str(k)) == 0)


## For the status bar while a figure is up: {text, tip, urgent}; text "" = nothing to think of.
static func note_of(c: Dictionary) -> Dictionary:
	if c.is_empty():
		return {"text": "", "tip": "", "urgent": false}
	var parts := PlayInitiativePanel.cond_texts(c)
	var dying := due(c)
	if dying:
		parts.insert(0, I18n.t("Death save"))
	if parts.is_empty():
		return {"text": "", "tip": "", "urgent": false}
	var short := ", ".join(parts.slice(0, 2)) + (" +%d" % (parts.size() - 2) if parts.size() > 2 else "")
	return {"text": "%s: %s" % [c["name"], short], "tip": "%s\n%s" % [c["name"], "\n".join(parts)], "urgent": dying or not ending(c).is_empty()}
