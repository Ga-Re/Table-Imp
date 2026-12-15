class_name CalendarPlayLink
extends Node
## calgap-fix C3 — live weather sounds in Play while a scene runs (child of the CalendarBus, created by
## CampaignCalendar.bus(); costs nothing while idle: it only reacts to signals).
##
## PlaySky (play/) decides the weather sounds at scene start and when the weather STATE changes. This link adds what
## the calendar's live signals make possible, using PlaySky's public API only:
##   * the time of day changes the fitting sounds (bus().ambience_changed without a weather change, e.g. day → night:
##     birds → crickets): automatic mode swaps them (apply_weather_sounds), otherwise the matching sounds are offered
##     (offer_now) — only where the weather is heard;
##   * the shown level changes (MapView.level_changed): weather that is no longer heard (indoor level, level without
##     time of day) fades out (automatic mode) or "Stop old weather sounds" is offered (manual mode); back where it is
##     heard, automatic mode adds the matching sounds again, manual mode offers them.
## "Heard" = CampaignCalendar.weather_reaches(map) — the same rule PlaySky uses at scene start (no map, or an outdoor
## level that follows the time of day).
## The link steps aside by itself as soon as play/ connects its own handler (a PlaySky method) to
## bus().ambience_changed or bus().phase_changed, so it can never act twice.

var _heard := -1                 # -1 unknown, 0 / 1 = the weather was (not) heard on the shown level
var _view: Object = null         # MapView whose level_changed is connected
var _weather_batch: Dictionary = {}   # cid -> true while weather_changed and ambience_changed of one change arrive
var _queued := false
var _level_queued := false
var _sky_node: PlaySky = null    # PlaySky whose `changed` is connected (the GM's "Time of day" switch)


func _ready() -> void:
	var bus := get_parent() as CalendarBus
	if bus != null:
		bus.weather_changed.connect(_on_weather_changed)
		bus.ambience_changed.connect(_on_ambience_changed)
	var play := _play()
	if play != null and play.has_signal("scene_changed"):
		play.connect("scene_changed", _on_scene_changed)
		_on_scene_changed()


func _play() -> Node:
	var tree := get_tree()
	return tree.root.get_node_or_null("Play") if tree != null else null


func _sky() -> PlaySky:
	var p := _play()
	var s: Variant = p.get("sky") if p != null else null
	return s if s is PlaySky else null


## True when play/ handles the live signals itself (then this link does nothing).
func play_handles_live() -> bool:
	var bus := get_parent() as CalendarBus
	if bus == null:
		return false
	for sig: Signal in [bus.ambience_changed, bus.phase_changed]:
		for c: Dictionary in sig.get_connections():
			var cb: Callable = c.get("callable", Callable())
			if cb.get_object() is PlaySky:
				return true
	return false


## The running scene's campaign, its weather heard on the shown level? (-1 = nothing runs / no calendar)
func heard_now() -> int:
	var p := _play()
	var sky := _sky()
	if p == null or sky == null or not bool(p.call("is_running")) or sky.campaign_id.is_empty():
		return -1
	if not bool(p.call("has_map")):
		return 1
	return 1 if CampaignCalendar.weather_reaches(p.call("active_map")) else 0


func _on_scene_changed() -> void:
	# PlaySky checks the sounds at scene start itself; remember what is heard now and follow the live map's levels
	_heard = heard_now()
	var sky := _sky()
	if sky != null and sky != _sky_node:
		_sky_node = sky
		sky.changed.connect(_level_deferred)
	var p := _play()
	var v: Variant = p.get("view") if p != null else null
	if v is MapView and v != _view:
		if _view != null and is_instance_valid(_view) and (_view as MapView).level_changed.is_connected(_on_level_changed):
			(_view as MapView).level_changed.disconnect(_on_level_changed)
		_view = v
		(v as MapView).level_changed.connect(_on_level_changed)


func _on_weather_changed(cid: String, _before: Dictionary, _now: Dictionary) -> void:
	# a new weather (state / on-off) is handled by PlaySky itself (offer or automatic sounds)
	_weather_batch[cid] = true
	_clear_batch.call_deferred()


func _clear_batch() -> void:
	_weather_batch.clear()


func _on_ambience_changed(cid: String, _tags: Array) -> void:
	if _weather_batch.has(cid):
		_weather_batch.erase(cid)
		return
	var sky := _sky()
	if sky == null or cid != sky.campaign_id:
		return
	_recheck_deferred()


func _recheck_deferred() -> void:
	if _queued:
		return
	_queued = true
	(func() -> void:
		_queued = false
		recheck_time_of_day()).call_deferred()


func _on_level_changed(_level_id: String) -> void:
	_level_deferred()


## Level switch or PlaySky change (e.g. "Time of day" switched in Play): re-check after PlaySky is done.
func _level_deferred() -> void:
	if _level_queued:
		return
	_level_queued = true
	(func() -> void:
		_level_queued = false
		recheck_level()).call_deferred()


## Day ↔ night changed the fitting sounds: swap (automatic) or offer them (manual) where the weather is heard.
func recheck_time_of_day() -> void:
	var sky := _sky()
	if sky == null or play_handles_live() or heard_now() != 1:
		return
	var items := sky.suggestions()
	var stale := sky.stale_layers(items)
	if PlaySky.auto_sounds():
		if not items.is_empty() or not stale.is_empty():
			sky.apply_weather_sounds(items, stale)
		return
	if not items.is_empty() or not stale.is_empty():
		sky.offer_now()


## The shown level changed: weather sounds follow whether the weather is heard there. A GM peek at another level
## (PlayLevels.sounds_held: the party and the TV stay where they are) changes nothing.
func recheck_level() -> void:
	if PlayLevels.sounds_held():
		return
	var h := heard_now()
	var was := _heard
	_heard = h
	var sky := _sky()
	if sky == null or h < 0 or was < 0 or h == was or play_handles_live():
		return
	var w := sky.weather()
	if h == 1:
		# back where the weather is heard: its sounds again
		var items := sky.suggestions()
		var stale := sky.stale_layers(items)
		if PlaySky.auto_sounds():
			if not items.is_empty() or not stale.is_empty():
				sky.apply_weather_sounds(items, stale)
		elif not items.is_empty() or not stale.is_empty():
			sky.offer_now()
		return
	# not heard here (indoors / no time of day): the weather sounds stop (automatic) or are offered to stop
	var ids := weather_layers()
	if ids.is_empty():
		return
	if PlaySky.auto_sounds():
		sky.remove_sounds(ids)
		return
	sky.current_offer = {"label": I18n.t("%s – not heard on this level") % str(w.get("label", "")), "icon": str(w.get("icon", "cloud-rain")),
		"items": [], "stale": ids}
	sky.offer.emit(sky.current_offer)
	sky.changed.emit()


## Asset ids of the ambience layers added for the weather that are switched on (doc `enabled`: the GM's intention,
## also while the file is still loading or a random layer waits for its next turn).
func weather_layers() -> Array:
	var p := _play()
	var a: Variant = p.get("audio") if p != null else null
	var out: Array = []
	if not (a is PlayAudio):
		return out
	for l: AudioLayer in (a as PlayAudio).layers():
		if bool(l.doc.get("weather", false)) and bool(l.doc.get("enabled", true)):
			out.append(l.asset_id())
	return out
