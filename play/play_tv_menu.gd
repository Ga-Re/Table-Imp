class_name PlayTvMenu
extends RefCounted
## Everything about the player display behind its one button (PlayTvButton). content() builds the window's content
## (tests use it without a popup):
##   status card   what the players see right now, present / update, open / close
##   during play   three large switches (pause, black, freeze), changes at once, the players' pairing codes
##   in Play       the way to the panel "Player display" (PlayTvPanel), where everything else is set
##   elsewhere     (scene editor, start of Play) the settings themselves: pause picture, control picture, screen, view,
##                 rotation, calibration, preview window
## state() is the one-word state the button and the panel show too. The parts are shared with the panel.

const WIDTH_PX := 380
const BIG_H_PX := 66
const ROT_PX := 58
const PAUSE_PIC_PX := 54

## [key, English label, colour name]. The first that applies is the state.
const STATES := [["off", "Off##display"], ["black", "Black##display"], ["paused", "Paused##display"], ["codes", "Codes##display"],
	["frozen", "Frozen##display"], ["shared", "Presented"], ["live", "Live##display"]]
## What the players see in each state.
const HINTS := {
	"off": "The player display is closed – the players see nothing yet.",
	"black": "The players see a black screen.",
	"paused": "The players see the pause screen until you start.",
	"codes": "The players see the codes for their phones over the picture.",
	"frozen": "The players keep the last picture while you set things up.",
	"live": "The players see the map live.",
	"shared": "The players keep the last presentation until you update it.",
}


## The window as a popup below `anchor`, only as high as its content. o: {playing, panel} of PlayTvButton.
static func open(anchor: Control, o: Dictionary = {}) -> PopupPanel:
	var pop := PopupPanel.new()
	pop.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 12.0, AppTheme.BORDER, 1.0, 14.0, 14.0))
	var box := VBoxContainer.new()
	pop.add_child(box)
	var host := UI._host(anchor)    # the button may be built anew while the window is open
	var queued := [false]       # one rebuild per frame, however many changes are told
	var fill := func() -> void:
		queued[0] = false
		if not is_instance_valid(box) or not is_instance_valid(pop):
			return
		UI.clear(box)
		# dialogs (picture picker, calibration) belong to the Play view's window: this popup closes when they open
		var part := o.duplicate()
		if part.get("panel", Callable()).is_valid():
			part["panel"] = func() -> void:
				pop.hide()
				(o["panel"] as Callable).call()
		box.add_child(content(host, part))
		pop.reset_size()
	fill.call()
	var refill := func() -> void:
		if not queued[0]:
			queued[0] = true
			fill.call_deferred()
	Play.tv_changed.connect(refill)
	Play.state_changed.connect(refill)
	Play.presentation.changed.connect(refill)
	pop.popup_hide.connect(func() -> void:
		Play.tv_changed.disconnect(refill)
		Play.state_changed.disconnect(refill)
		Play.presentation.changed.disconnect(refill)
		pop.queue_free())
	host.add_child(pop)
	var at := Vector2i(anchor.get_screen_position() + Vector2(0, anchor.size.y + UI.s(4)))
	# Wrapped texts know their height only once they have their width: measured too early the window would be many
	# screens high and the system would push it off the screen. So it is never higher than the room below the button,
	# and whenever the content's size settles it is fitted again and put back under the button.
	var screen := DisplayServer.screen_get_usable_rect(DisplayServer.window_get_current_screen(anchor.get_window().get_window_id()))
	pop.max_size = Vector2i(maxi(UI.s(WIDTH_PX) * 2, 400), maxi(200, screen.end.y - at.y - UI.s(8)))
	var fit := func() -> void:
		if is_instance_valid(pop) and pop.visible:
			pop.reset_size()
			# a button near the right edge: the window ends at the screen's edge instead of running out of it
			pop.position = Vector2i(clampi(at.x, screen.position.x + UI.s(8), maxi(screen.position.x + UI.s(8), screen.end.x - pop.size.x - UI.s(8))), at.y)
	var fit_queued := [false]
	box.minimum_size_changed.connect(func() -> void:
		if not fit_queued[0]:
			fit_queued[0] = true
			(func() -> void:
				fit_queued[0] = false
				fit.call()).call_deferred())
	pop.popup(Rect2i(at, Vector2i.ZERO))
	fit.call_deferred()
	return pop


## {key, text (translated), color}: what the player display does right now.
static func state() -> Dictionary:
	var key := "live"
	if not Play.is_player_window_open():
		key = "off"
	elif bool(Play.tv["blackout"]):
		key = "black"
	elif bool(Play.tv["ready"]):
		key = "paused"
	elif Play.tv_qr:
		key = "codes"
	elif bool(Play.tv["freeze"]):
		key = "frozen"
	elif Play.presentation.enabled:
		key = "black" if Play.presentation.picture.is_empty() else ("live" if Play.presentation.is_live() else "shared")
	var col: Color = {"off": AppTheme.FAINT, "black": AppTheme.DANGER, "paused": AppTheme.WARNING, "codes": AppTheme.INFO,
		"frozen": AppTheme.INFO, "shared": AppTheme.SUCCESS, "live": AppTheme.SUCCESS}[key]
	for st: Array in STATES:
		if st[0] == key:
			return {"key": key, "text": I18n.t(str(st[1])), "color": col}
	return {}


## o: {playing: a running scene is in front, panel: opens the panel with the settings}. Without a panel they follow here.
static func content(owner: Node, o: Dictionary = {}) -> Control:
	var playing := bool(o.get("playing", false))
	var box := UI.vbox([_status_card(playing), _heading(I18n.t("During play")), play_row(), PlayBreak.Row.new()], 10)
	if playing:
		box.add_child(live_row())
	box.add_child(codes_row())
	var panel: Callable = o.get("panel", Callable())
	if panel.is_valid():
		var all := UI.button(I18n.t("All settings of the display"), "sliders-horizontal", panel)
		all.name = "AllSettings"
		all.tooltip_text = I18n.t("Opens the panel “Display”: picture of the players, screen, view, overlays, phones")
		box.add_child(all)
	else:
		box.add_child(pause_picture_row(owner))
		box.add_child(monitor_row())
		box.add_child(_heading(I18n.t("Setup##display")))
		box.add_child(_setup(owner))
	box.custom_minimum_size.x = UI.s(WIDTH_PX)
	return box


## What the GM can do next for the players: "Present", "Update display" or "" (they see the scene already).
static func next_step(playing: bool) -> String:
	if not playing or not Play.is_running() or Play.presentation.is_live():
		return ""
	var same: bool = Play.presentation.picture.get("id") == Play.active_scene().get("id")
	return I18n.t("Update display") if same else I18n.t("Present")

# ================================================================ status card

static func _status_card(playing: bool) -> Control:
	var open := Play.is_player_window_open()
	var st := state()
	var dot := Dot.new()
	dot.name = "StateDot"
	dot.color = st["color"]
	dot.custom_minimum_size = UI.sv(12, 12)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var title := UI.h3(PlayTvButton.seen(str(Play.active_scene().get("id", ""))) if playing else str(st["text"]))
	title.name = "State"
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var l := Play.tv_logical_size()
	var where := ""
	for s in Play.screens():
		if int(s["index"]) == Play.chosen_screen():
			where = str(s["label"])
	var sub := UI.muted("%s\n%s" % [str(HINTS_T(st["key"])), I18n.t("%d × %d px") % [int(l.x), int(l.y)] if open else where], true)
	sub.name = "StateHint"
	sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var toggle := UI.button(I18n.t("Close player display") if open else I18n.t("Open player display"), "x" if open else "cast",
		func() -> void: toggle_window(), "" if open or not next_step(playing).is_empty() else "Primary")
	toggle.name = "Toggle"
	toggle.custom_minimum_size.y = UI.s(36)
	var rows: Array = [UI.hbox([dot, title], 8), sub]
	if not next_step(playing).is_empty():
		var go := UI.primary(next_step(playing), "cast", Play.presentation.publish)
		go.name = "Present"
		go.custom_minimum_size.y = UI.s(36)
		go.disabled = Play.presentation.pending
		rows.append(go)
	rows.append(toggle)
	var card := UI.panel(UI.vbox(rows, 8), "Inset")
	card.name = "Status"
	return card


## The translated sentence of a state.
static func HINTS_T(key: Variant) -> String:
	return I18n.t(str(HINTS.get(str(key), "")))

# ================================================================ during play

static func play_row() -> Control:
	var open := Play.is_player_window_open()
	var row := UI.hbox([], 8)
	row.name = "PlayRow"
	row.add_child(_big("Pause", "hourglass", I18n.t("Pause##display"), bool(Play.tv["ready"]), func(on: bool) -> void: Play.set_ready_screen(on)))
	row.add_child(_big("Black", "eclipse", I18n.t("Black (B)##display"), bool(Play.tv["blackout"]), func(on: bool) -> void: Play.set_blackout(on, str(Play.tv["blackout_text"]))))
	var freeze := _big("Freeze", "snowflake", I18n.t("Freeze (F)##display"), bool(Play.tv["freeze"]), func(on: bool) -> void: Play.set_freeze(on))
	freeze.disabled = not open        # nothing to freeze without a display
	row.add_child(freeze)
	return row


## A large switch: icon above its word, lit while it is on.
static func _big(node_name: String, icon_name: String, text: String, on: bool, cb: Callable) -> Button:
	var b := Button.new()
	b.name = node_name
	b.text = text
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.icon = UI.icon(icon_name, 22)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
	b.toggle_mode = true
	b.button_pressed = on
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size.y = UI.s(BIG_H_PX)
	b.clip_text = true
	var lit := AppTheme.sb(Color(AppTheme.ACCENT, 0.2), 8.0, AppTheme.ACCENT, 1.5, 6.0, 8.0)
	b.add_theme_stylebox_override("pressed", lit)
	b.add_theme_stylebox_override("hover_pressed", lit)
	for c: String in ["font_pressed_color", "font_hover_pressed_color", "icon_pressed_color", "icon_hover_pressed_color"]:
		b.add_theme_color_override(c, AppTheme.ACCENT)
	b.toggled.connect(cb)
	return b


## Changes of the presented scene at once, or only when the GM updates the display.
static func live_row() -> Control:
	var live := UI.toggle("", PlayPresentation.wants_live(), func(on: bool) -> void: Play.presentation.set_live(on))
	live.name = "Live"
	var row := _row("cast", I18n.t("Show changes at once"), I18n.t("Off: the players keep the picture until you update it."), live)
	row.name = "LiveRow"
	return row


## The players' codes: a row with its explanation in plain sight.
static func codes_row() -> Control:
	var open := Play.is_player_window_open()
	var codes: Array = Play.player_codes()
	var qr := UI.toggle("", Play.tv_qr, func(on: bool) -> void: Play.set_qr_screen(on))
	qr.name = "Codes"
	qr.disabled = not open or codes.is_empty()
	var hint := I18n.t("The party code and one code per character, in a band over the picture.")
	if codes.is_empty():
		hint = I18n.t("Switch on “Tablet remote & player phones” in the panel “Display” first.")
	elif not open:
		hint = I18n.t("Open the player display first.")
	var row := _row("scan", I18n.t("Show the players' codes"), hint, qr)
	row.name = "CodesRow"
	return row


## The picture of this pause or of the next one: the field opens the choice, the button beside it takes another one.
static func pause_picture_row(owner: Node) -> Control:
	var id := Play.pause.picture()
	var well := AnimThumb.well_button(PAUSE_PIC_PX, I18n.t("Choose pause pictures, clock and sound"), func() -> void: PauseDialog.open(owner))
	well.name = "PausePicture"
	var thumb: AnimThumb = well.get_meta("thumb")
	thumb.cover = true
	thumb.show_asset(id)
	var other := UI.icon_button("shuffle", I18n.t("Another picture"), Play.pause.shuffle, 16)
	other.name = "OtherPausePicture"
	other.disabled = PausePics.another("", [PausePics.key_of(id)]) in ["", id]
	other.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var edit := UI.icon_button("sliders-horizontal", I18n.t("Choose pause pictures, clock and sound"), func() -> void: PauseDialog.open(owner), 16)
	edit.name = "PausePictures"
	edit.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var name_label := UI.label(PausePics.title(id) if not id.is_empty() else I18n.t("Without a picture"))
	name_label.name = "PausePictureName"
	name_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var pic_text := UI.vbox([name_label, UI.muted(I18n.t("Picture of this pause") if bool(Play.tv["ready"]) else I18n.t("Picture of the next pause"), true)], 1)
	pic_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pic_text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var row := UI.hbox([well, pic_text, other, edit], 8)
	row.name = "PausePictureRow"
	return row


static func monitor_row() -> Control:
	var mon := UI.toggle("", PlayMonitor.is_open(), func(_on: bool) -> void: PlayMonitor.toggle())
	mon.name = "Monitor"
	var row := _row("monitor", I18n.t("Control picture for you"), I18n.t("What the players see, on one of your own screens."), mon)
	row.name = "MonitorRow"
	return row


static func _row(icon_name: String, text: String, hint: String, control: Control) -> HBoxContainer:
	var ic := UI.icon_rect(icon_name, 18, AppTheme.MUTED)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var words := UI.vbox([UI.label(text), UI.muted(hint, true)], 1)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return UI.hbox([ic, words, control], 10)

# ================================================================ setup

static func _setup(owner: Node) -> Control:
	var screens: Array = []
	for s in Play.screens():
		screens.append([s["label"], s["index"]])
	var screen := UI.option(screens, Play.chosen_screen(), func(v: Variant) -> void: Play.set_chosen_screen(int(v)))
	screen.name = "Screen"
	screen.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	screen.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	screen.clip_text = true
	var mode := UI.option(PlayPanel.localized(Play.TV_MODES), Play.tv["mode"], func(v: Variant) -> void: Play.set_tv_mode(str(v)))
	mode.name = "View"
	mode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode.clip_text = true
	var res := resolution_option()
	res.name = "Resolution"
	var res_hint := UI.muted(resolution_hint(), true)
	res_hint.name = "ResolutionHint"
	res_hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var calib := UI.button(I18n.t("Calibrate …"), "ruler", func() -> void: PlayCalibrationQuick.open(owner))
	calib.name = "Calibrate"
	calib.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var preview := UI.button(I18n.t("Preview window"), "monitor", func() -> void:
		if Play.is_player_window_open():
			Play.close_player_window()
		Play.open_player_preview(Vector2i(UI.s(800), UI.s(450))))
	preview.name = "Preview"
	preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var w := 84
	return UI.vbox([
		UI.form_row(I18n.t("Screen##display"), screen, w),
		UI.form_row(I18n.t("View##tv"), mode, w),
		UI.form_row(I18n.t("Rotation##display"), rotation_row(), w),
		UI.form_row(I18n.t("Resolution##display"), UI.vbox([res, res_hint], 4), w),
		UI.form_row(I18n.t("Control picture"), monitor_place(), w),
		UI.hbox([calib, preview], 8),
		UI.muted(I18n.t("Calibrate: one map cell gets its real size. Preview window: the display on this screen, for testing or a single monitor."), true),
	], 8)


## Which way is up for the players, as small screens.
static func rotation_row() -> HBoxContainer:
	var rot := UI.hbox([], 6)
	rot.name = "Rotation"
	var group := ButtonGroup.new()
	for deg: int in [0, 90, 180, 270]:
		var b := RotTile.new()
		b.name = "Rot_%d" % deg
		b.deg = deg
		b.button_group = group
		b.button_pressed = deg == Store.i(Play.tv["rotation"])
		b.pressed.connect(func() -> void: Play.set_tv_rotation(deg))
		rot.add_child(b)
	return rot


## Where the GM's control picture opens and which way up.
static func monitor_place() -> Control:
	var place := UI.option(PlayMonitor.places(), PlayMonitor.where(), func(v: Variant) -> void: PlayMonitor.set_where(v))
	place.name = "MonitorPlace"
	place.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	place.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	place.clip_text = true
	var as_tv := UI.check(I18n.t("Turned as on the display"), not PlayMonitor.upright(), func(on: bool) -> void: PlayMonitor.set_upright(not on))
	as_tv.name = "MonitorAsDisplay"
	as_tv.tooltip_text = I18n.t("Off: a turned display is shown the right way up for you.")
	return UI.vbox([place, as_tv], 4)


## The choice of the map's inner resolution for the chosen display (PlayRenderScale; also in the panel).
static func resolution_option() -> OptionButton:
	var o := UI.option(PlayPanel.localized(PlayRenderScale.CHOICES), resolution_value(), func(v: Variant) -> void: Play.set_tv_render_choice(float(v)))
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.clip_text = true
	o.tooltip_text = I18n.t("Pixels the players' map is drawn in. Texts, dice and handouts always use every pixel of the display.")
	return o


## The saved choice as one of the option's values (a factor from an edited settings file: the nearest one).
static func resolution_value() -> float:
	var choice := Play.tv_render_choice()
	var best := 0.0
	for c: Array in PlayRenderScale.CHOICES:
		if absf(float(c[1]) - choice) < absf(best - choice):
			best = float(c[1])
	return best


## What the choice means on this display, in one sentence.
static func resolution_hint() -> String:
	var s := Play.tv_render_size()
	var choice := Play.tv_render_choice()
	var f := Play.tv_render_scale()
	if choice == PlayRenderScale.AUTO and f < 1.0:
		return I18n.t("Map in %d × %d px: the pixels this screen really has. The picture stays the same and is drawn much faster.") % [s.x, s.y]
	if f >= 1.0:
		return I18n.t("Map in %d × %d px: every pixel of the display. Fewer pixels make a large display faster.") % [s.x, s.y]
	return I18n.t("Map in %d × %d px. The map gets softer; texts, dice and handouts stay sharp.") % [s.x, s.y]


static func _heading(text: String) -> Label:
	var l := UI.muted(text.to_upper())
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_font_size_override("font_size", int(UI.s(11)))
	l.add_theme_color_override("font_color", AppTheme.FAINT)
	return l


## Open the display on the chosen screen, or close it (one screen only: as a preview window).
static func toggle_window() -> void:
	if Play.is_player_window_open():
		Play.close_player_window()
	elif Play.screen_count() < 2 and Play.window_mode() != "window":
		Play.open_player_preview(Vector2i(UI.s(800), UI.s(450)))
		App.toast(I18n.t("Only one screen detected – the player display runs as a preview window."), "info")
	else:
		Play.open_player_window()


## The coloured state light.
class Dot extends Control:
	var color := Color.WHITE:
		set(v):
			color = v
			queue_redraw()

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := minf(size.x, size.y) * 0.5
		draw_circle(size * 0.5, r, Color(color, 0.25))
		draw_circle(size * 0.5, r * 0.62, color)


## One rotation as a small screen, the same shape on every tile; the arrow shows which way is up for the players.
class RotTile extends Button:
	var deg := 0

	func _init() -> void:
		toggle_mode = true
		focus_mode = Control.FOCUS_NONE
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		theme_type_variation = "Tool"
		custom_minimum_size = UI.sv(PlayTvMenu.ROT_PX, PlayTvMenu.ROT_PX)
		auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED

	func _ready() -> void:
		tooltip_text = "%d°" % deg

	func _draw() -> void:
		var col := AppTheme.ACCENT if button_pressed else AppTheme.MUTED
		var f := get_theme_default_font()
		var fs := int(UI.s(11))
		var label_h := f.get_height(fs)
		var room := Rect2(0, UI.s(5), size.x, size.y - label_h - UI.s(9))
		var c := room.get_center()
		var long := minf(room.size.x - UI.s(14), room.size.y * 16.0 / 9.0)
		var short := long * 9.0 / 16.0
		# always the same screen: the TV does not turn, only the picture on it does
		var s := Vector2(long, short)
		var r := Rect2(c - s * 0.5, s)
		draw_rect(r, Color(col, 0.14))
		draw_rect(r, col, false, maxf(1.0, UI.s(1.5)))
		# arrow towards the picture's top
		var up := Vector2.UP.rotated(deg_to_rad(float(deg)))
		var side := Vector2(-up.y, up.x)
		var a := minf(s.x, s.y) * 0.3
		draw_colored_polygon(PackedVector2Array([c + up * a, c - up * a * 0.6 + side * a * 0.75, c - up * a * 0.6 - side * a * 0.75]), col)
		var text := "%d°" % deg
		var w := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(f, Vector2((size.x - w) * 0.5, size.y - UI.s(4) - f.get_descent(fs)), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
