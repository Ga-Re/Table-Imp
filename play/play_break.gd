class_name PlayBreak
extends Node
## Break with a clock (31 Dec 2026), child of the Play autoload (Play.recess): the players see the pause screen with the
## time that is left, the GM the same in the display menu, the panel "Display" and the status bar, and a message when it is
## over. Taking the pause screen away ends the clock.

signal changed                           # every second, and at the start and end

const MINUTES: Array[int] = [5, 10, 15, 20, 30]

var ends_at := 0.0                       # unix time, 0 = no break with a clock
var length := 0.0                        # seconds in all, for the ring
var _told := false
var _timer := Timer.new()


func _ready() -> void:
	_timer.wait_time = 1.0
	_timer.timeout.connect(_tick)
	add_child(_timer)
	Play.tv_changed.connect(func() -> void:
		if running() and not bool(Play.tv["ready"]):
			_end())


func running() -> bool:
	return ends_at > 0.0


func start(minutes: float) -> void:
	length = minutes * 60.0
	ends_at = Time.get_unix_time_from_system() + length
	_told = false
	_timer.start()
	Play.set_ready_screen(true)
	changed.emit()


## More time; also when it was over already.
func add(minutes: float) -> void:
	if not running():
		return
	var now := Time.get_unix_time_from_system()
	length = (length if left() > 0 else 0.0) + minutes * 60.0
	ends_at = maxf(ends_at, now) + minutes * 60.0
	_told = false
	_tick()


## The players see the picture again.
func stop() -> void:
	_end()
	Play.set_ready_screen(false)


func _end() -> void:
	ends_at = 0.0
	_timer.stop()
	changed.emit()


## Seconds, 0 when it is over.
func left() -> int:
	return maxi(0, ceili(ends_at - Time.get_unix_time_from_system())) if running() else 0


func _tick() -> void:
	if left() == 0 and not _told:
		_told = true
		App.offer(I18n.t("The break is over."), I18n.t("Play on"), stop, "warning")
		if not App.is_headless():
			DisplayServer.window_request_attention()
	changed.emit()


static func clock(secs: int) -> String:
	return "%d:%02d" % [secs / 60, secs % 60]


## "20:45"
func until() -> String:
	var bias := int(Time.get_time_zone_from_system()["bias"]) * 60
	return Time.get_time_string_from_unix_time(int(ends_at) + bias).left(5)


## The row in the display menu and the panel "Display".
class Row:
	extends VBoxContainer
	var _time: Label

	func _init() -> void:
		name = "BreakRow"
		add_theme_constant_override("separation", UI.s(6))
		var b := Play.recess
		var icon := UI.icon_rect("timer", 18, AppTheme.MUTED)
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var title := UI.label(I18n.t("Break with a clock"))
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if not b.running():
			var words := UI.vbox([title, UI.muted(I18n.t("The players see how long it still lasts."), true)], 1)
			words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			add_child(UI.hbox([icon, words], 10))
			var picks := UI.hbox([], 6)
			for m in PlayBreak.MINUTES:
				var p := UI.button(str(m), "", func() -> void: b.start(m), "", I18n.t("%d minutes break") % m)
				p.name = "Min%d" % m
				p.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				picks.add_child(p)
			var unit := UI.muted(I18n.t("min##break"))
			unit.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			picks.add_child(unit)
			add_child(picks)
			return
		_time = UI.label("")
		_time.name = "Left"
		_time.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		add_child(UI.hbox([icon, title, _time], 10))
		var on := UI.button(I18n.t("Play on"), "play", b.stop, "Primary")
		on.name = "PlayOn"
		on.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var more := UI.button(I18n.t("+5 min"), "", b.add.bind(5.0), "", I18n.t("Five more minutes"))
		more.name = "More"
		add_child(UI.hbox([more, on], 6))
		_show()

	func _enter_tree() -> void:
		Play.recess.changed.connect(_show)

	func _exit_tree() -> void:
		Play.recess.changed.disconnect(_show)

	func _show() -> void:
		if _time != null and Play.recess.running():
			var n := Play.recess.left()
			_time.text = I18n.t("%s left · until %s") % [PlayBreak.clock(n), Play.recess.until()] if n > 0 else I18n.t("It is over")
			_time.add_theme_color_override("font_color", AppTheme.WARNING if n <= 60 else AppTheme.TEXT)
