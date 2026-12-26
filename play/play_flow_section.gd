class_name PlayFlowSection
extends VBoxContainer
## "Triggers of this scene" in the play view's side panel (scene editor P7, preview "Play": under the initiative; also
## in the Scene tab): one row per trigger of the running scene —
##   ◉ Horn                       [Trigger now]      a trigger with a button (mode "By hand" or a "by hand" condition):
##     By hand or round 3 reached                    the button fires it at once; "Triggered" once it is used up
##   ○ Lantern on                                    the others: their mode and condition; "Triggered" / "Off in this
##     Automatic · Night begins                      scene" with "Allow again"
## A trigger whose condition happened while it waits for its button ("due") has the accented button. Hidden when the
## scene has no triggers. Node names (tests): FlowSection, FlowRow_<id> (Fire_<id>, Status_<id>, Again_<id>).

var _box: VBoxContainer
var _queued := false
## true = the fight tab: no card, the head folds the rows (setting play_fight_triggers) and many rows scroll.
var foldable := false
const FOLD_MAX_H := 150.0


func _ready() -> void:
	name = "FlowSection"
	add_theme_constant_override("separation", UI.s(8))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Play.flow.changed.connect(_queue)
	Play.scene_changed.connect(_queue)
	Play.state_changed.connect(_queue)
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree():
			_queue())
	rebuild()


func _queue() -> void:
	if not _queued:
		_queued = true
		_flush.call_deferred()


func _flush() -> void:
	_queued = false
	rebuild()


func rebuild() -> void:
	UI.clear(self)
	var f: PlayFlow = Play.flow
	var list: Array = f.triggers() if f != null and Play.is_running() else []
	visible = not list.is_empty()
	if list.is_empty():
		return
	var head := UI.label(tr("Triggers of this scene").to_upper(), "Small")
	head.add_theme_color_override("font_color", AppTheme.MUTED)
	_box = UI.vbox([] if foldable else [head], 10)
	for t: Variant in list:
		if t is Dictionary:
			_box.add_child(_row(t))
	if foldable:
		head.free()
		_add_fold(list.size())
		return
	var p := UI.panel(UI.margin(_box, 0, 12, 10), "Card")
	p.name = "FlowCard"
	add_child(p)


func _add_fold(count: int) -> void:
	var open := bool(App.get_setting("play_fight_triggers", true))
	var head := UI.button("%s  %d" % [tr("Triggers of this scene"), count], "chevron-down" if open else "chevron-right", func() -> void:
		App.set_setting("play_fight_triggers", not open)
		rebuild.call_deferred(), "Flat")
	head.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	head.name = "FlowFold"
	head.alignment = HORIZONTAL_ALIGNMENT_LEFT
	add_child(UI.vbox([UI.sep(), head], 2))
	if not open:
		_box.queue_free()
		return
	var sc := UI.scroll(_box)
	sc.size_flags_vertical = Control.SIZE_FILL
	add_child(sc)
	sc.custom_minimum_size.y = minf(_box.get_combined_minimum_size().y, UI.s(FOLD_MAX_H))


func _row(t: Dictionary) -> Control:
	var f: PlayFlow = Play.flow
	var id := str(t.get("id", ""))
	var st := f.status_of(t)
	var button := f.has_button(t)
	var names := f.names()
	var title := UI.label(str(t.get("name", "")).strip_edges() if not str(t.get("name", "")).strip_edges().is_empty() else tr("Trigger"))
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var when := SceneFlow.describe_when(t, names)
	var sub_text := when if button else "%s · %s" % [SceneFlow.mode_label(str(t.get("mode", "auto"))), when]
	var sub := UI.label(sub_text, "Small")
	sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	sub.add_theme_color_override("font_color", AppTheme.MUTED)
	sub.clip_text = true
	sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var col := UI.vbox([title, sub], 0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var live := st in ["ready", "due", "pending"]
	if not live:
		title.modulate.a = 0.6
	var row := UI.hbox([_Badge.new(str(SceneFlow.WHEN_ICONS.get("manual" if button else _first_when(t), "zap")), button and live), col], 10)
	row.name = "FlowRow_" + id
	row.tooltip_text = SceneFlow.describe_then(t, names)
	if button:
		var fire := UI.button(tr("Trigger now") if live or st == "off" else tr("Triggered"), "zap" if live else "check",
			func() -> void: f.fire(id), "Primary" if st == "due" else "")
		fire.name = "Fire_" + id
		fire.disabled = not live
		fire.tooltip_text = tr("Runs the trigger now: %s") % SceneFlow.describe_then(t, names).replace("\n", " · ")
		fire.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if st == "off":
			fire.tooltip_text = tr("Switched off in the scene editor")
		row.add_child(fire)
	elif st != "ready":
		var label := {"fired": tr("Triggered"), "never": tr("Off in this scene"), "pending": tr("Asks you"), "due": tr("Due"),
			"off": tr("Switched off")}
		var chip := UI.label(str(label.get(st, "")), "Small")
		chip.name = "Status_" + id
		chip.add_theme_color_override("font_color", AppTheme.ACCENT if st == "pending" else AppTheme.MUTED)
		chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(chip)
	if st in ["fired", "never"]:
		var again := UI.icon_button("rotate-ccw", tr("Allow again in this scene"), func() -> void: f.reset_trigger(id), 14)
		again.name = "Again_" + id
		again.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(again)
	return row


static func _first_when(t: Dictionary) -> String:
	for c: Variant in t.get("when", []):
		if c is Dictionary:
			return str((c as Dictionary).get("type", ""))
	return ""


## The round mark of a row: the trigger colour filled (it has a live button) or a faint ring, with the condition's icon.
class _Badge extends Control:
	var _icon := ""
	var _on := false

	func _init(icon: String, on: bool) -> void:
		_icon = icon
		_on = on
		custom_minimum_size = UI.sv(26, 26)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5 - 1.0
		if _on:
			draw_circle(c, r, PlayFlow.TRIGGER_COLOR, true, -1.0, true)
		else:
			draw_arc(c, r, 0.0, TAU, 40, AppTheme.FAINT, 1.0, true)
		var col := AppTheme.readable_on(PlayFlow.TRIGGER_COLOR) if _on else AppTheme.MUTED
		var tex := UI.icon(_icon, 14.0, col)
		if tex != null:
			draw_texture(tex, c - tex.get_size() * 0.5)
