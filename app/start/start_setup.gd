class_name StartSetup
extends Control
## Guided setup of the first world and campaign, shown over the start screen (app/views/dashboard_view.gd):
##   which picture style (ArtPacks; only while none was chosen and the list can be loaded) →
##   how to begin (own world | import a package) → world (name, mood, world map) → rules & time (system, calendar,
##   today's date) → campaign (name, pitch, cover) → group (player names, first session) → done (next steps).
## Only the two names are required; "Skip the rest & create" takes the defaults. Opens by itself at the very first start
## (no world, no campaign, should_open()), else from the button "Guided setup" of the empty start screen. "Continue
## later" keeps everything typed in the setting "setup_draft".
## The world gets the campaign's calendar and the mood's colour ("accent", StartData.accent_of); the players become
## players of the campaign; a date makes the first session. Afterwards the start screen shows the list "Next steps"
## (StartData.checklist, setting "setup_checklist") until everything is done or it is closed.
##   var s := StartSetup.new(); s.backdrop = start_map; s.closed.connect(…); add_child(UI.full_rect(s))

## cid of the campaign made, "" when the setup was left without one.
signal closed(cid: String)

const STEPS := ["World", "Rules & time", "Campaign", "Group"]
## Mood -> [English label, colour]; the colour becomes the accent of the world and the campaign.
const MOODS := [["classic", "Classic fantasy", "#a5d495"], ["dark", "Dark & gothic", "#bfaeff"],
	["sea", "Seafaring & islands", "#7fcadb"], ["ash", "Volcanoes & ash", "#eb9a5f"]]
## Calendar templates offered (CalendarDef.TEMPLATES) -> [English label, English sub text].
const CALENDARS := [["gregorian", "Like our calendar", "12 months, 7-day week"], ["lunar", "Thirteen moons", "28 days each, can be changed later"],
	["seasons", "Four seasons", "90 days each, can be changed later"], ["days", "No calendar", "Only count the days"]]
const WORLD_NAMES := ["Ardmoor", "Veyra", "Kaldrun", "Mirethal", "Aschland", "Sylvaris", "Torvhal", "Eldmark", "Nebelreich"]
const CAMP_NAMES := ["The Ashes of Grauenfels", "Salt and Silver", "The Silent Crown", "Beneath the Misty Wood",
	"The Oath of Kaldrun", "The Last Beacon", "The Drowned Abbey"]
const FORM_W := 600.0
const PREVIEW_W := 380.0
const RAIL_W := 220.0
## In a window narrower than the steps need side by side (logical px; the smallest window is 1100 × 680): the list of
## steps shows only its numbered dots (the name in the tooltip), the preview is narrower, the form takes what is left.
const NARROW_RAIL_W := 54.0
const NARROW_PREVIEW_W := 300.0
const MIN_FORM_W := 420.0
## Below this height (logical px) the setup is laid out tighter (smaller margins, the first screen lower).
const COMPACT_H := 760.0
## Below this height (logical px) the preview beside the steps scrolls (its scroll bar needs room beside it).
const PREVIEW_SCROLL_H := 820.0
## Side margins (logical px).
const SIDE := 56.0
## Room kept for a scroll bar that appears (logical px).
const SCROLL_ROOM := 20.0

## The start screen's map layer: the setup shows the chosen world map (or cover) blurred on it. May be null.
var backdrop: StartMap

var _st := {}                         # see _fresh()
var _root: VBoxContainer
var _frame_m: MarginContainer          # margins around _root
var _page: Control
var _preview: VBoxContainer
var _rail: VBoxContainer
var _bar: ColorRect
var _bar_back: Control
var _err: Label
var _note: Label
var _start_value: Callable
var _thumbs: Dictionary = {}          # library id -> Texture2D
var _shown_bg := ""
var _bar_tween: Tween
var _styles: Array = []               # the picture styles on offer (first screen)
var _style_busy := false
var _style_note := ""
var _bar_from := 0                    # steps the bar showed before the step changed
var _narrow := false                  # window narrower than the steps need side by side (see NARROW_RAIL_W)
var _compact := false                 # low window (COMPACT_H)
var _fit_queued := false
var _form: Control                    # the steps' form column (its width follows a narrow window, _resize_columns)
var _done_cols: Array = []            # the last screen: [text column, its paragraph, "Next steps"] (the same)


static func _fresh() -> Dictionary:
	return {"screen": "path", "reached": 0, "world": "", "mood": "classic", "map": "", "system": "dnd5e-2024",
		"calendar": "gregorian", "start": -1, "camp": "", "pitch": "", "cover": "", "players": [], "session": "", "roll": 0}


## At the very first start: no campaign, no world with content, the setup neither finished, skipped nor put off.
static func should_open() -> bool:
	if bool(App.get_setting("setup_done", false)) or not (App.get_setting("setup_draft", {}) as Dictionary).is_empty():
		return false
	return Campaigns.list_campaigns().is_empty() and StartData.worlds().is_empty()


static func has_draft() -> bool:
	var d: Variant = App.get_setting("setup_draft", {})
	return d is Dictionary and not (d as Dictionary).is_empty()


func _ready() -> void:
	_st = _fresh()
	var d: Variant = App.get_setting("setup_draft", {})
	if d is Dictionary and not (d as Dictionary).is_empty():
		for k: String in (d as Dictionary):
			if _st.has(k):
				_st[k] = d[k]
	if str(_st["screen"]) == "path" and ArtPacks.global_choice().is_empty() and ArtPacks.can_ask():
		_st["screen"] = "style"
	mouse_filter = Control.MOUSE_FILTER_STOP
	_root = UI.vbox([], 0)
	_frame_m = UI.margin(_root, 0, SIDE, 26)
	add_child(UI.full_rect(_frame_m))
	_fit_flags()
	_render()
	if str(_st["screen"]) == "style":
		_load_styles()
	resized.connect(func() -> void:
		if not _fit_queued:
			_fit_queued = true
			_refit.call_deferred())


## The layout for the size now; true when it changed.
func _fit_flags() -> bool:
	var logical := size / maxf(UI.scale, 0.01)
	if logical.x <= 0.0 or logical.y <= 0.0:
		return false
	var narrow := logical.x < _full_w(logical.y < PREVIEW_SCROLL_H)
	var compact := logical.y < COMPACT_H
	if narrow == _narrow and compact == _compact:
		return false
	_narrow = narrow
	_compact = compact
	return true


## Logical width the steps need side by side (list of steps, form, preview; with room for its scroll bar).
static func _full_w(scrolls: bool) -> float:
	return RAIL_W + FORM_W + PREVIEW_W + 2.0 * 48.0 + 2.0 * SIDE + (SCROLL_ROOM if scrolls else 0.0)


func _refit() -> void:
	_fit_queued = false
	if _fit_flags():
		_bar_from = maxi(_step_index() + 1, 0)       # the bar stays where it is
		_render()
	else:
		_resize_columns()


## A narrow window that changed its width: the form (or the last screen's text column) takes the width it leaves now,
## in place (the page is not built again, so neither the bar nor the focus moves).
func _resize_columns() -> void:
	if _form != null and is_instance_valid(_form):
		_form.custom_minimum_size.x = UI.s(_form_w())
	if _done_cols.size() == 3 and _done_cols.all(func(c: Variant) -> bool: return is_instance_valid(c)):
		var left_w := _done_left_w(_done_cols[2] as Control)
		(_done_cols[1] as Control).custom_minimum_size.x = UI.s(minf(520.0, left_w))
		(_done_cols[0] as Control).custom_minimum_size.x = UI.s(left_w)


## Logical width of the steps' form: FORM_W, in a narrow window what the list of steps and the preview leave.
func _form_w() -> float:
	if not _narrow:
		return FORM_W
	var room := size.x / maxf(UI.scale, 0.01) - 2.0 * SIDE
	return clampf(room - NARROW_RAIL_W - _preview_w() - 2.0 * _wizard_sep() - SCROLL_ROOM, MIN_FORM_W, FORM_W)


func _wizard_sep() -> float:
	return 32.0 if _narrow else 48.0


## Logical width of the last screen's text column: 560, in a narrow window what "Next steps" (list) leaves.
func _done_left_w(list: Control) -> float:
	if not _narrow:
		return 560.0
	var room := size.x / maxf(UI.scale, 0.01) - 2.0 * SIDE - SCROLL_ROOM
	return clampf(room - list.get_combined_minimum_size().x / UI.scale - _done_sep(), 320.0, 560.0)


func _done_sep() -> float:
	return 32.0 if _narrow else 56.0


## A screen that scrolls when the window is too small for it; in a big one it fills the room as before.
func _scrolling(c: Control) -> ScrollContainer:
	var sc := UI.scroll(c)
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.follow_focus = true
	return sc


func state() -> Dictionary:
	return _st


func accent() -> Color:
	for m: Array in MOODS:
		if m[0] == _st["mood"]:
			return Color(str(m[2]))
	return AppTheme.ACCENT

# ================================================================ screens

func _render() -> void:
	for m: String in ["margin_top", "margin_bottom"]:
		_frame_m.add_theme_constant_override(m, UI.s(16 if _compact else 26))
	UI.clear(_root)
	_err = null
	_page = null
	_preview = null
	_form = null
	_done_cols = []
	_root.add_child(_top_bar())
	var body: Control
	match str(_st["screen"]):
		"style":
			body = _screen_style()
		"path":
			body = _screen_path()
		"done":
			body = _screen_done()
		_:
			body = _screen_wizard()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_root.add_child(body)
	_fade_in(body, 14.0)
	_update_backdrop()


func _top_bar() -> Control:
	var name_l := UI.label("Table Imp", "H2")
	name_l.uppercase = true
	name_l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var row := UI.hbox([AppIcon.rect(28), name_l], 10)
	var i := _step_index()
	if i >= 0:
		var where := UI.label(tr("Setup · step %d of %d") % [i + 1, STEPS.size()], "Muted")
		where.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		row.add_child(UI.margin(where, 0, 12, 0))
	row.add_child(UI.spacer())
	if i >= 0:
		row.add_child(UI.button(tr("Continue later"), "", _later, "Flat", tr("Everything typed is kept; the start screen offers to continue")))
	elif _st["screen"] in ["style", "path"]:
		row.add_child(UI.button(tr("Skip – start empty"), "", _skip_all, "Flat", tr("The setup stays available on the start screen")))
	var col := UI.vbox([row], 14)
	if i >= 0:
		_bar_back = Control.new()
		_bar_back.custom_minimum_size.y = UI.s(3)
		var back := ColorRect.new()
		back.color = Color(AppTheme.TEXT, 0.14)
		_bar_back.add_child(UI.full_rect(back))
		_bar = ColorRect.new()
		_bar.color = accent()
		_bar_back.add_child(_bar)
		_bar_back.resized.connect(func() -> void: _size_bar(_bar.size.x <= 0.0))
		col.add_child(_bar_back)
	return col


## The progress bar grows to the step (animated when the step changes; from the width of the step before).
func _size_bar(animate: bool) -> void:
	if _bar == null or not is_instance_valid(_bar) or _bar_back.size.x <= 0.0:
		return
	var w := _bar_back.size.x * float(_step_index() + 1) / STEPS.size()
	_bar.position = Vector2.ZERO
	_bar.size.y = _bar_back.size.y
	if _bar_tween != null and _bar_tween.is_valid():
		if not animate:
			return                            # resized while growing: the tween ends at the right width anyway
		_bar_tween.kill()
	if animate and motion():
		_bar.size.x = _bar_back.size.x * float(_bar_from) / STEPS.size()
		_bar_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_bar_tween.tween_property(_bar, "size:x", w, 0.45)
	else:
		_bar.size.x = w


func _step_index() -> int:
	return ["world", "rules", "camp", "group"].find(str(_st["screen"]))


## Which pictures the app shows where the GM gave none: a style from the marketplace, downloaded at once, or plain symbols.
func _screen_style() -> Control:
	var col := UI.vbox([], 12 if _compact else 18)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	var eyebrow := UI.label(tr("Welcome to Table Imp"), "Bold")
	eyebrow.uppercase = true
	eyebrow.add_theme_color_override("font_color", StartLook.eyebrow())
	var text := _para(tr("It fills campaigns, compendium and wiki with pictures until you add your own. Styles grow with updates and can be mixed or changed later in the settings."))
	for l: Label in [eyebrow, _title(tr("Which picture style do you like?"), 40 if _compact else 50), text]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(l)
	text.custom_minimum_size.x = UI.s(680)
	text.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var cards := UI.flow([], 20)
	cards.name = "Styles"
	cards.alignment = FlowContainer.ALIGNMENT_CENTER
	var offers: Array = _styles.duplicate()
	offers.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["id"]) == "painted" and str(b["id"]) != "painted")
	for e: Dictionary in offers:
		cards.add_child(_style_card(str(e["id"]), ArtPacks.offer_text(e, "name"), ArtPacks.offer_text(e, "description"), e))
	if not offers.is_empty():
		cards.add_child(_style_card(ArtPacks.BASIC, ArtPacks.title(ArtPacks.BASIC), ArtPacks.description(ArtPacks.BASIC), {}))
	cards.custom_minimum_size.x = minf(UI.s(1080), maxf(UI.s(340), size.x - UI.s(2.0 * SIDE + SCROLL_ROOM)))
	col.add_child(UI.margin(cards, 0, 0, 8 if _compact else 18))
	_note = UI.label(tr("Loading the picture styles …") if offers.is_empty() else _style_note, "Muted")
	_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(_note)
	var center := CenterContainer.new()
	center.add_child(col)
	return _scrolling(center)


func _load_styles() -> void:
	_styles = await ArtPacks.available()
	if not is_instance_valid(self) or not is_inside_tree() or str(_st["screen"]) != "style":
		return
	if _styles.is_empty():
		_st["screen"] = "path"               # no internet: the marketplace offers the styles later
	_render()


func _style_card(id: String, title: String, text: String, offer: Dictionary) -> Button:
	var b := Button.new()
	b.name = "Style_" + id
	b.custom_minimum_size = UI.sv(340, 316 if _compact else 336)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = title
	_style(b, Color(AppTheme.ground(0.3), 0.88), Color(AppTheme.TEXT, 0.2), AppTheme.ACCENT, 14)
	StartLook.card_button(b, AppTheme.ACCENT, false)
	var pic := TextureRect.new()
	pic.custom_minimum_size = UI.sv(300, 168)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	SoftEdge.round_off(pic, UI.s(8))
	_style_picture(pic, id, offer)
	var size_text := tr("No download") if offer.is_empty() else tr("%d pictures") % Store.i(offer.get("pictures", 0)) + " · " + Store.human_size(float(Store.i(offer.get("size", 0))))
	var v := UI.vbox([pic, _heading(title, 22), _para(text, 15), UI.spacer(), UI.label(size_text, "Small")], 8)
	for c in [v] + v.find_children("*", "Control", true, false):
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(UI.margin(v, 18)))
	b.disabled = _style_busy
	b.pressed.connect(_take_style.bind(id, title, offer))
	_hover_lift(b)
	return b


func _style_picture(pic: TextureRect, id: String, offer: Dictionary) -> void:
	var tex := await ArtPacks.preview(id, offer)
	if is_instance_valid(pic):
		pic.texture = tex


func _take_style(id: String, title: String, offer: Dictionary) -> void:
	if not offer.is_empty() and not ArtPacks.is_installed(id):
		_style_busy = true
		_style_note = tr("Loading “%s” …") % title
		_render()
		var r := await ArtPacks.download(offer)
		_style_busy = false
		_style_note = ""
		if not is_instance_valid(self) or not is_inside_tree():
			return
		if not bool(r["ok"]):
			_style_note = I18n.t(str(r["error"]))
			_render()
			return
	ArtPacks.choose(ArtPacks.ALL, id)
	_st["screen"] = "path"
	_render()


func _screen_path() -> Control:
	var col := UI.vbox([], 12 if _compact else 18)
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	var eyebrow := UI.label(tr("Welcome to Table Imp"), "Bold")
	eyebrow.uppercase = true
	eyebrow.add_theme_color_override("font_color", StartLook.eyebrow())
	var title := _title(tr("How do you want to begin?"), 40 if _compact else 50)
	var text := _para(tr("In four short steps your world and campaign are ready. Everything can be changed later – nothing here is final."))
	for l: Label in [eyebrow, title, text]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		col.add_child(l)
	text.custom_minimum_size.x = UI.s(620)
	text.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var cards := UI.hbox([
		_path_card("globe", AppTheme.ACCENT, tr("Own world"), tr("Step by step: world, rules, first campaign and group. Takes about two minutes."),
			tr("Start setup"), true, func() -> void: _go_step(0)),
		_path_card("package", AppTheme.INFO, tr("Import an adventure"), tr("A ready adventure or a world as a package (.timp) – with wiki, maps and scenes."),
			tr("Choose package"), false, _import),
	], 20)
	cards.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_child(UI.margin(cards, 0, 0, 8 if _compact else 18))
	_note = UI.label("", "Muted")
	_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(_note)
	var center := CenterContainer.new()
	center.add_child(col)
	return _scrolling(center)


func _path_card(icon_name: String, tint: Color, title: String, text: String, cta: String, recommended: bool, cb: Callable) -> Button:
	var b := Button.new()
	b.custom_minimum_size = UI.sv(340, 250)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = title
	_style(b, Color(AppTheme.ground(0.3), 0.88), Color(tint, 0.55) if recommended else Color(AppTheme.TEXT, 0.2), tint, 14)
	StartLook.card_button(b, tint, recommended)        # the design's card frame, where it has one
	var disc := PanelContainer.new()
	disc.add_theme_stylebox_override("panel", _box(tint, Color.TRANSPARENT, 12, 0))
	disc.custom_minimum_size = UI.sv(48, 48)
	var ic := UI.icon_rect(icon_name, 24, StartLook.on(tint))
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	disc.add_child(ic)
	var head := UI.hbox([_heading(title, 22)], 10)
	if recommended:
		head.add_child(_pill(tr("Recommended"), StartLook.eyebrow()))
	var body := _para(text, 15)
	var cta_l := UI.label(cta + "  →", "Bold")
	var v := UI.vbox([UI.hbox([disc, UI.spacer()]), head, body, UI.spacer(), cta_l], 14)
	for c in [v] + v.find_children("*", "Control", true, false):
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(UI.margin(v, 26)))
	b.pressed.connect(cb)
	_hover_lift(b)
	return b


func _screen_wizard() -> Control:
	_rail = UI.vbox([], 6)
	var rail_w := NARROW_RAIL_W if _narrow else RAIL_W
	var sep := _wizard_sep()
	_rail.custom_minimum_size.x = UI.s(rail_w)
	_fill_rail()
	var form := UI.vbox([], 26)
	form.custom_minimum_size.x = UI.s(_form_w())
	_form = form
	_page = _step_page()
	var scroll := UI.scroll(UI.margin(_page, 0, 4, 4))
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	form.add_child(scroll)
	_err = UI.label("", "")
	_err.add_theme_color_override("font_color", AppTheme.DANGER)
	_err.visible = false
	form.add_child(_err)
	form.add_child(_footer())
	_preview = UI.vbox([], 14)
	_preview.custom_minimum_size.x = UI.s(_preview_w())
	_fill_preview()
	# the preview scrolls by itself in a low window (it is taller than the form needs)
	var side := ScrollContainer.new()
	side.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side.add_child(_preview)
	var row := UI.hbox([_rail, form, side], 40)
	row.add_theme_constant_override("separation", UI.s(sep))
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	return UI.margin(row, 0, 0, 16 if _compact else 30)


## Global rects of what the setup shows: the top bar and, by screen, the first screen's column, the step list, form and
## preview, or the last screen's text column and "Next steps". The map behind draws no pin or label there (StartMap.avoid,
## set by the start screen), at every window size.
func content_rects() -> Array[Rect2]:
	var parts: Array = []
	if _root != null and _root.get_child_count() > 0:
		parts.append(_root.get_child(0))
	match str(_st.get("screen", "")):
		"done":
			if _done_cols.size() >= 3:
				parts.append_array([_done_cols[0], _done_cols[2]])
		"path":
			if _note != null and is_instance_valid(_note):
				parts.append(_note.get_parent())
		_:
			parts.append_array([_rail, _form])
			if _preview != null and is_instance_valid(_preview):
				parts.append(_preview.get_parent())
	var out: Array[Rect2] = []
	for c: Variant in parts:
		if c != null and is_instance_valid(c) and c is Control and (c as Control).is_visible_in_tree():
			var r := (c as Control).get_global_rect()
			if r.has_area():
				out.append(r)
	return out


func _preview_w() -> float:
	return NARROW_PREVIEW_W if _narrow else PREVIEW_W


func _fill_rail() -> void:
	UI.clear(_rail)
	var i := _step_index()
	var reached := int(_st["reached"])
	var subs := [str(_st["world"]).strip_edges() if not str(_st["world"]).strip_edges().is_empty() else tr("Name, mood, map"),
		"%s · %s" % [_system_label(), tr(_calendar_def()[1])],
		str(_st["camp"]).strip_edges() if not str(_st["camp"]).strip_edges().is_empty() else tr("Name, pitch, cover"),
		tr("%d players") % (_st["players"] as Array).size() if not (_st["players"] as Array).is_empty() else tr("Optional")]
	for k in STEPS.size():
		var cur := k == i
		var done := k < reached and not cur or k < i
		var locked := k > reached
		var b := Button.new()
		b.flat = true
		b.disabled = locked
		b.custom_minimum_size.y = UI.s(58)
		b.mouse_default_cursor_shape = Control.CURSOR_ARROW if locked else Control.CURSOR_POINTING_HAND
		_style(b, Color(AppTheme.TEXT, 0.1) if cur else Color.TRANSPARENT, Color.TRANSPARENT, Color.TRANSPARENT, 10)
		var dot := PanelContainer.new()
		dot.custom_minimum_size = UI.sv(30, 30)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dot.add_theme_stylebox_override("panel", _box(accent() if done else (AppTheme.TEXT if cur else Color.TRANSPARENT),
			accent() if done else (AppTheme.TEXT if cur else AppTheme.FAINT), 15, 1))
		var inner: Control
		if done:
			inner = UI.icon_rect("check", 14, StartLook.on(accent()))
		else:
			var n := UI.label(str(k + 1), "Bold")
			n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			n.add_theme_color_override("font_color", StartLook.on(AppTheme.TEXT) if cur else AppTheme.MUTED)
			inner = n
		inner.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		inner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dot.add_child(inner)
		var h := UI.hbox([dot], 14)
		h.alignment = BoxContainer.ALIGNMENT_BEGIN
		if _narrow:
			# a narrow window: only the numbered dot, the step's name and what was chosen in the tooltip
			b.tooltip_text = "%s · %s" % [tr(STEPS[k]), str(subs[k])]
			h.alignment = BoxContainer.ALIGNMENT_CENTER
		else:
			var t := UI.label(tr(STEPS[k]), "Bold")
			t.add_theme_color_override("font_color", AppTheme.FAINT if locked else AppTheme.TEXT)
			var sub := UI.label(str(subs[k]), "Small")
			sub.add_theme_color_override("font_color", AppTheme.MUTED)
			sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			sub.clip_text = true
			sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			sub.custom_minimum_size.x = UI.s(150)
			var v := UI.vbox([t, sub], 2)
			v.alignment = BoxContainer.ALIGNMENT_CENTER
			h.add_child(v)
		for c in [h] + h.find_children("*", "Control", true, false):
			(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(UI.full_rect(UI.margin(h, 0, 0 if _narrow else 12, 0)))
		var idx := k
		b.pressed.connect(func() -> void: _go_step(idx))
		_rail.add_child(b)


func _footer() -> Control:
	var i := _step_index()
	var row := UI.hbox([], 12)
	if i > 0:
		row.add_child(_big(UI.button(tr("Back"), "arrow-left", func() -> void: _go_step(i - 1), "Flat")))
	row.add_child(UI.spacer())
	if i >= 1 and i < STEPS.size() - 1:
		row.add_child(_big(UI.button(tr("Skip the rest & create"), "", _skip_rest, "Flat", tr("The remaining steps with the defaults – everything can be changed later"))))
	var last := i == STEPS.size() - 1
	row.add_child(_big(UI.primary(tr("Create world & campaign") if last else tr("Next"), "check" if last else "arrow-right", _next)))
	var line := ColorRect.new()
	line.color = Color(AppTheme.TEXT, 0.14)
	line.custom_minimum_size.y = maxi(1, UI.s(1))
	var hint := UI.label(tr("Enter goes on · Continue later keeps everything"), "Small")
	hint.add_theme_color_override("font_color", AppTheme.MUTED)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return UI.vbox([line, row, hint], 12)


func _step_page() -> Control:
	match str(_st["screen"]):
		"world":
			return _page_world()
		"rules":
			return _page_rules()
		"camp":
			return _page_camp()
	return _page_group()

# ---------------------------------------------------------------- the four steps

func _page_world() -> Control:
	var name_e := UI.line_edit(tr("e.g. “Ardmoor”"), str(_st["world"]), func(t: String) -> void:
		_st["world"] = t
		_clear_error()
		_refresh_side())
	name_e.name = "WorldName"
	name_e.text_submitted.connect(func(_t: String) -> void: _next())
	name_e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_grab.call_deferred(name_e)
	var moods := UI.grid(2, [])
	moods.add_theme_constant_override("h_separation", UI.s(10))
	moods.add_theme_constant_override("v_separation", UI.s(10))
	for m: Array in MOODS:
		var id := str(m[0])
		var t := _tile(tr(str(m[1])), "", _st["mood"] == id, func() -> void:
			_st["mood"] = id
			_rerender_page(), Color(str(m[2])))
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		moods.add_child(t)
	var map_row := UI.hbox([], 10)
	var set_map := func(item: Dictionary) -> void:
		_st["map"] = str(item.get("id", ""))
		_rerender_page.call_deferred()
	AssetPicker.drop_on(map_row, {"kind": "map"}, set_map)
	if not str(_st["map"]).is_empty():
		map_row.add_child(CampaignUi.thumb(str(_st["map"]), 120, 72, "map"))
	map_row.add_child(UI.button(tr("Choose map …") if str(_st["map"]).is_empty() else tr("Change"), "map", func() -> void:
		AssetPicker.pick_map(self, set_map, tr("Choose world map"))))
	if not str(_st["map"]).is_empty():
		map_row.add_child(UI.icon_button("x", tr("No world map"), func() -> void:
			_st["map"] = ""
			_rerender_page(), 15))
	return UI.vbox([
		_page_head(tr("Your world"), tr("The world holds the wiki, the world maps and the calendar. Several campaigns can play in it.")),
		_field(tr("Name of the world"), "", UI.hbox([UI.expand(name_e, true, false), _dice(func() -> void: _roll(WORLD_NAMES, "world", name_e))], 8)),
		_field(tr("Mood"), tr("colours the start screen and the accents"), moods),
		_field(tr("World map"), tr("optional – the start screen wanders over it"), UI.vbox([map_row,
			UI.muted(tr("A picture or a map file. Places can be marked on it later."), true)], 8)),
	], 26)


func _page_rules() -> Control:
	var systems := UI.grid(2, [])
	systems.add_theme_constant_override("h_separation", UI.s(10))
	systems.add_theme_constant_override("v_separation", UI.s(10))
	for p: Array in CampaignOps.SYSTEMS:
		var id := str(p[1])
		var t := _tile(tr(str(p[0])), tr("Rules helper and compendium") if id.begins_with("dnd5e") else "", _st["system"] == id, func() -> void:
			_st["system"] = id
			_rerender_page())
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		systems.add_child(t)
	var cals := UI.grid(2, [])
	cals.add_theme_constant_override("h_separation", UI.s(10))
	cals.add_theme_constant_override("v_separation", UI.s(10))
	for c: Array in CALENDARS:
		var id := str(c[0])
		var t := _tile(tr(str(c[1])), tr(str(c[2])), _st["calendar"] == id, func() -> void:
			_st["calendar"] = id
			_st["start"] = -1
			_rerender_page())
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cals.add_child(t)
	var def := _definition()
	var start := int(_st["start"]) if int(_st["start"]) >= 0 else CalendarDef.default_start(def)
	var f := CalendarUi.date_fields(def, start, false)
	_start_value = f["value"]
	var keep := func() -> void: _st["start"] = int(_start_value.call())
	for c in (f["control"] as Control).find_children("*", "", true, false):
		if c is SpinBox:
			(c as SpinBox).value_changed.connect(func(_v: float) -> void: keep.call())
		elif c is OptionButton:
			(c as OptionButton).item_selected.connect(func(_i: int) -> void: keep.call())
	var world := str(_st["world"]).strip_edges()
	return UI.vbox([
		_page_head(tr("Rules & time"), tr("Preselected is what most groups use. If it fits, just go on.")),
		_field(tr("Rule system"), tr("applies to the campaign"), systems),
		_field(tr("Calendar"), tr("applies to the whole world %s") % world, cals),
		_field(tr("Today in the world is …"), "", f["control"]),
	], 26)


func _page_camp() -> Control:
	var name_e := UI.line_edit(tr("e.g. “The Ashes of Grauenfels”"), str(_st["camp"]), func(t: String) -> void:
		_st["camp"] = t
		_clear_error()
		_refresh_side())
	name_e.name = "CampaignName"
	name_e.text_submitted.connect(func(_t: String) -> void: _next())
	name_e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_grab.call_deferred(name_e)
	var pitch := UI.text_edit(str(_st["pitch"]), tr("Shown as the recap on the start screen."), 96, func() -> void: pass)
	pitch.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	pitch.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	pitch.text_changed.connect(func() -> void:
		_st["pitch"] = pitch.text
		_refresh_side())
	var cover_row := UI.hbox([], 10)
	var set_cover := func(item: Dictionary) -> void:
		_st["cover"] = str(item.get("id", ""))
		_rerender_page.call_deferred()
	AssetPicker.drop_on(cover_row, {"kind": "image"}, set_cover)
	if not str(_st["cover"]).is_empty():
		cover_row.add_child(CampaignUi.thumb(str(_st["cover"]), 120, 72, "image"))
	cover_row.add_child(UI.button(tr("Choose cover image") if str(_st["cover"]).is_empty() else tr("Change"), "image-plus", func() -> void:
		AssetPicker.pick(self, {"kind": "image"}, set_cover, tr("Choose cover image"))))
	cover_row.add_child(UI.button(tr("Theme pictures"), "mountain", func() -> void: ThemePictures.choose(self, set_cover)))
	if not str(_st["cover"]).is_empty():
		cover_row.add_child(UI.icon_button("x", tr("Remove cover image"), func() -> void:
			_st["cover"] = ""
			_rerender_page(), 15))
	return UI.vbox([
		_page_head(tr("The first campaign"), tr("It plays in %s and holds your sessions, scenes and the group.") % _world_name()),
		_field(tr("Name of the campaign"), "", UI.hbox([UI.expand(name_e, true, false), _dice(func() -> void: _roll(CAMP_NAMES, "camp", name_e))], 8)),
		_field(tr("What is it about?"), tr("one or two sentences, optional"), pitch),
		_field(tr("Cover image"), tr("optional – without one the world map or the design is shown"), cover_row),
	], 26)


func _page_group() -> Control:
	var add_e := UI.line_edit(tr("e.g. “Kael” – Enter adds"), "")
	add_e.name = "PlayerName"
	add_e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var chips := UI.flow([], 10)
	var add := func() -> void:
		var n := add_e.text.strip_edges()
		if n.is_empty():
			return
		(_st["players"] as Array).append(n)
		add_e.text = ""
		_fill_players(chips)
		_refresh_side()
	add_e.text_submitted.connect(func(t: String) -> void:
		if t.strip_edges().is_empty():
			_next()
		else:
			add.call())
	_grab.call_deferred(add_e)
	_fill_players(chips)
	var date_e := UI.line_edit(tr("e.g. 24.12.2026"), str(_st["session"]), func(t: String) -> void:
		_st["session"] = t
		_clear_error()
		_refresh_side())
	date_e.name = "SessionDate"
	date_e.custom_minimum_size.x = UI.s(240)
	date_e.text_submitted.connect(func(_t: String) -> void: _next())
	return UI.vbox([
		_page_head(tr("Who is playing?"), tr("Just the names of the players. Contact, notes and characters follow later under “Players” on the start screen – you can also leave this step empty.")),
		_field(tr("Add a name"), "", UI.hbox([UI.expand(add_e, true, false), _big(UI.button(tr("Add"), "plus", add))], 8)),
		chips,
		_field(tr("First session"), tr("optional – shown as “Next session”"), UI.hbox([date_e, UI.spacer()])),
	], 26)


func _fill_players(box: Control) -> void:
	UI.clear(box)
	var list: Array = _st["players"]
	if list.is_empty():
		box.add_child(UI.muted(tr("Nobody yet – that is fine.")))
		return
	for k in list.size():
		var idx := k
		var nm := str(list[k])
		var disc := _disc(nm.left(1).to_upper(), Color(StartData.PARTY_COLORS[k % StartData.PARTY_COLORS.size()]), 32)
		var l := UI.label(nm)
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var x := UI.icon_button("x", tr("Remove %s") % nm, func() -> void:
			(_st["players"] as Array).remove_at(idx)
			_fill_players(box)
			_refresh_side(), 14)
		var p := PanelContainer.new()
		p.add_theme_stylebox_override("panel", StartLook.panel(_box(Color(AppTheme.ground(0.3), 0.9), AppTheme.BORDER, 22, 1), "chip", "", true))
		p.add_child(UI.margin(UI.hbox([disc, l, x], 10), 0, 6, 6))
		box.add_child(p)
		_fade_in(p, 0.0)

# ---------------------------------------------------------------- preview

func _refresh_side() -> void:
	if _preview != null and is_instance_valid(_preview):
		_fill_preview()
	if _rail != null and is_instance_valid(_rail):
		_fill_rail()


func _fill_preview() -> void:
	UI.clear(_preview)
	var head := UI.label(tr("Preview · how it appears on the start screen"), "Small")
	head.uppercase = true
	head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART       # one line at the normal width, two in a narrow window
	head.add_theme_color_override("font_color", AppTheme.MUTED)
	_preview.add_child(head)
	var ac := accent()
	var camp := str(_st["camp"]).strip_edges()
	var title := camp if not camp.is_empty() else tr("Your campaign")
	# the title area
	var hero := PanelContainer.new()
	hero.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
	hero.custom_minimum_size = UI.sv(_preview_w(), 220)
	hero.add_theme_stylebox_override("panel", _box(AppTheme.ground(0.35), Color(AppTheme.TEXT, 0.18), 14, 1))
	var holder := Control.new()
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hero.add_child(holder)
	var pic := TextureRect.new()
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	pic.modulate = Color(1, 1, 1, 0.75)
	holder.add_child(UI.full_rect(pic))
	_picture(pic, str(_st["map"]) if not str(_st["map"]).is_empty() else str(_st["cover"]))
	var shade := ColorRect.new()
	shade.color = Color(AppTheme.ground(0.45), 0.55)
	holder.add_child(UI.full_rect(shade))
	var eyebrow := UI.label("%s · %s" % [_world_name(true), _system_label()], "Bold")
	eyebrow.uppercase = true
	eyebrow.add_theme_font_size_override("font_size", UI.s(11))
	eyebrow.add_theme_color_override("font_color", AppTheme.ink(ac))
	var t := _heading(title, 26)
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var pitch := str(_st["pitch"]).strip_edges()
	var line := UI.label(Markdown.summary(pitch, 110) if not pitch.is_empty() else tr("Session 1 · not played yet"), "Small")
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	line.add_theme_color_override("font_color", AppTheme.TEXT.darkened(0.15))
	var play := _pill(tr("Continue playing"), AppTheme.TEXT)
	var discs := UI.hbox([], -4)
	var list: Array = _st["players"]
	for k in mini(list.size(), 5):
		discs.add_child(_disc(str(list[k]).left(1).to_upper(), Color(StartData.PARTY_COLORS[k % StartData.PARTY_COLORS.size()]), 24))
	var v := UI.vbox([eyebrow, t, line, UI.spacer(), UI.hbox([play, discs], 10)], 6)
	for c in [eyebrow, t, line]:
		(c as Label).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	holder.add_child(UI.full_rect(UI.margin(v, 18)))
	StartLook.outline(hero)                             # the design's line over the picture
	_preview.add_child(hero)
	# the tile
	var when := CampaignOps.parse_date(str(_st["session"]))
	var card := StartCard.new().setup("preview", title, "%s · %s" % [_world_name(true), _system_label()],
		tr("Next session: %s") % CampaignOps.format_date(when) if not when.is_empty() else "%s · %s" % [tr("Session %d") % 1, tr("Not played yet")],
		ac, [[tr("Active"), AppTheme.SUCCESS]], tr("Open"), "arrow-right")
	_preview.add_child(card)
	var cover := str(_st["cover"]) if not str(_st["cover"]).is_empty() else str(_st["map"])
	if not cover.is_empty():
		_thumb(cover, func(tex: Texture2D) -> void:
			if is_instance_valid(card):
				card.set_picture(tex))
	# what will be made
	var sum := UI.vbox([UI.label(tr("What will be created"), "Bold")], 6)
	var cal := tr(_calendar_def()[1])
	for r: Array in [
		[tr("World %s with wiki and calendar (%s)") % [_world_name(), cal] + (tr(" and world map") if not str(_st["map"]).is_empty() else ""), true],
		["%s · %s" % [tr("Campaign %s") % (camp if not camp.is_empty() else "…"), _system_label()], true],
		[tr("%d players in the group") % list.size() if not list.is_empty() else tr("Group: later"), not list.is_empty()],
		[tr("First session on %s") % CampaignOps.format_date(when) if not when.is_empty() else tr("First session: no date yet"), not when.is_empty()]]:
		var dot := UI.icon_rect("circle", 8, ac if bool(r[1]) else AppTheme.FAINT)
		dot.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		var l := UI.label(str(r[0]), "Small")
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.add_theme_color_override("font_color", AppTheme.TEXT.darkened(0.12))
		sum.add_child(UI.hbox([UI.margin(dot, 0, 0, 5), l], 8))
	_preview.add_child(sum)

# ---------------------------------------------------------------- done

func _screen_done() -> Control:
	var ac := accent()
	var cid := str(App.get_setting("start_campaign", ""))
	var c := Campaigns.get_campaign(cid)
	var w := Wiki.get_world(str(c.get("world_id", "")))
	var eyebrow := UI.hbox([UI.icon_rect("circle-check", 18, AppTheme.ink(ac)), _caps(tr("All set up"), AppTheme.ink(ac))], 8)
	var title := _title(tr("%s is ready") % str(w.get("name", _world_name())), 54)
	var text := _para(tr("Your world and the campaign “%s” are created. On the start screen it waits as the first tile – with everything you chose here.") % str(c.get("name", "")))
	var to_start := _big(UI.primary(tr("To the start screen"), "arrow-right", func() -> void: closed.emit(cid)))
	var prep := _big(UI.button(tr("Prepare the first session"), "scroll", func() -> void:
		closed.emit(cid)
		run_step(cid, "scene")))
	var list := checklist_panel(cid, func(id: String) -> void:
		closed.emit(cid)
		run_step(cid, id), Callable(), _compact)
	list.custom_minimum_size.x = UI.s(400)
	var sep := _done_sep()
	var left_w := _done_left_w(list)     # in a narrow window the text column takes what the list leaves
	text.custom_minimum_size.x = UI.s(minf(520.0, left_w))
	var left := UI.vbox([eyebrow, title, text, UI.flow([to_start, prep], 12)], 22)
	left.custom_minimum_size.x = UI.s(left_w)
	_done_cols = [left, text, list]
	list.size_flags_vertical = Control.SIZE_SHRINK_CENTER    # as high as its lines, not as the text column
	var row := UI.hbox([left, list], sep)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	var center := CenterContainer.new()
	center.add_child(row)
	_grab.call_deferred(to_start)
	return _scrolling(center)


## The list "Next steps" of a campaign (StartData.checklist). on_step(id) runs an open step; on_close (optional) adds
## the close button. Used by the setup's last screen and by the start screen until everything is done. tight: less room
## between the lines (a low window); with a close button its hint is then in the tooltips instead of below the list.
static func checklist_panel(cid: String, on_step: Callable, on_close: Callable, tight := false) -> PanelContainer:
	var items := StartData.checklist(cid)
	var c := Campaigns.get_campaign(cid)
	var ac := StartData.accent_of(c, cid)
	var done := items.filter(func(t: Dictionary) -> bool: return bool(t["done"])).size()
	var p := PanelContainer.new()
	p.name = "NextSteps"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(AppTheme.ground(0.3), 0.9)
	sb.border_color = AppTheme.BORDER
	sb.set_border_width_all(maxi(1, UI.s(1)))
	sb.set_corner_radius_all(UI.s(14))
	sb.set_content_margin_all(UI.s(14 if tight else 20))
	p.add_theme_stylebox_override("panel", StartLook.panel(sb))     # the design's card frame, where it has one
	var title := UI.label(I18n.t("Next steps"), "H3")
	title.uppercase = AppDesign.upper()
	var count := UI.label(I18n.t("%d of %d done") % [done, items.size()], "Small")
	count.add_theme_color_override("font_color", AppTheme.MUTED)
	var head := UI.hbox([title, UI.spacer(), count], 10)
	var hint := I18n.t("The list stays on the start screen until everything is done – or you hide it.")
	var hint_below := not (tight and on_close.is_valid())      # tight with a close button: the hint is its tooltip
	if on_close.is_valid():
		head.add_child(UI.icon_button("x", I18n.t("Hide the list") if hint_below else "%s\n%s" % [I18n.t("Hide the list"), hint], on_close, 14))
	if not hint_below:
		title.tooltip_text = hint
		title.mouse_filter = Control.MOUSE_FILTER_PASS
	var bar_back := ColorRect.new()
	bar_back.color = Color(AppTheme.TEXT, 0.14)
	bar_back.custom_minimum_size.y = UI.s(6)
	var bar := ColorRect.new()
	bar.color = ac
	bar.anchor_bottom = 1.0
	bar.anchor_right = float(done) / maxf(1.0, items.size())
	bar_back.add_child(bar)
	var col := UI.vbox([head, bar_back], 6 if tight else 12)
	for t: Dictionary in items:
		var ok := bool(t["done"])
		var mark := PanelContainer.new()
		mark.custom_minimum_size = UI.sv(24, 24)
		mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var msb := StyleBoxFlat.new()
		msb.bg_color = ac if ok else Color.TRANSPARENT
		msb.border_color = ac if ok else AppTheme.FAINT
		msb.set_border_width_all(UI.s(2))
		msb.set_corner_radius_all(UI.s(12))
		mark.add_theme_stylebox_override("panel", msb)
		if ok:
			var ic := UI.icon_rect("check", 12, StartLook.on(ac))
			ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			mark.add_child(ic)
		var l := UI.label(str(t["label"]))
		l.add_theme_color_override("font_color", AppTheme.MUTED if ok else AppTheme.TEXT)
		var sub := UI.label(str(t["sub"]), "Small")
		sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		sub.add_theme_color_override("font_color", AppTheme.MUTED)
		if tight:                         # a narrow list: the lines end in "…", whole in the tooltip
			for x: Label in [l, sub]:
				x.clip_text = true
				x.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				x.tooltip_text = "%s\n%s" % [l.text, sub.text]
				x.mouse_filter = Control.MOUSE_FILTER_PASS
		var v := UI.vbox([l, sub], 2)
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var row := UI.hbox([mark, v], 12)
		if not ok and on_step.is_valid():
			var id := str(t["id"])
			row.add_child(UI.button(str(t["cta"]), "", func() -> void: on_step.call(id)))
		row.custom_minimum_size.y = UI.s(32 if tight else 44)
		col.add_child(row)
	if hint_below:
		var foot := UI.label(hint, "Small")
		foot.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		foot.add_theme_color_override("font_color", AppTheme.MUTED)
		col.add_child(foot)
	p.add_child(col)
	return p


## Runs an open step of the list "Next steps" of a campaign.
static func run_step(cid: String, id: String) -> void:
	var c := Campaigns.get_campaign(cid)
	if c.is_empty():
		return
	App.set_setting("start_campaign", cid)
	match id:
		"map":
			App.navigate("world", {"world_id": str(c.get("world_id", ""))})
		"place":
			App.navigate("wiki", {"campaign_id": cid})
		"scene":
			var sessions := Campaigns.list_sessions(cid)
			var s: Dictionary = {}
			for x: Dictionary in sessions:
				if str(x.get("status", "")) != "done":
					s = x
					break
			if s.is_empty():
				s = CampaignOps.create_session(cid)
			App.navigate("campaigns", {"campaign_id": cid, "session_id": str(s.get("id", ""))})

# ================================================================ steps and actions

func _go_step(i: int) -> void:
	if i > 0 and str(_st["world"]).strip_edges().is_empty():
		i = 0
	if i > 2 and str(_st["camp"]).strip_edges().is_empty():
		i = 2
	_bar_from = maxi(_step_index() + 1, 0)
	_st["screen"] = ["world", "rules", "camp", "group"][clampi(i, 0, 3)]
	_st["reached"] = maxi(int(_st["reached"]), i)
	_render()


func _next() -> void:
	var i := _step_index()
	if i == 0 and str(_st["world"]).strip_edges().is_empty():
		_error(tr("The world needs a name – or let the die suggest one."))
		return
	if i == 2 and str(_st["camp"]).strip_edges().is_empty():
		_error(tr("The campaign needs a name."))
		return
	if i == 3:
		if not str(_st["session"]).strip_edges().is_empty() and CampaignOps.parse_date(str(_st["session"])).is_empty():
			_error(tr("This is not a date. Write it like 24.12.2026 – or leave the field empty."))
			return
		create()
		return
	_go_step(i + 1)


func _skip_rest() -> void:
	if str(_st["camp"]).strip_edges().is_empty():
		_st["camp"] = tr("Adventures in %s") % _world_name()
	create()


## Creates the world and the campaign from the setup (the done screen follows). Returns the campaign.
func create() -> Dictionary:
	var def := _definition()
	var start := int(_st["start"]) if int(_st["start"]) >= 0 else CalendarDef.default_start(def)
	var camp := str(_st["camp"]).strip_edges()
	var opts := {"name": camp, "system": str(_st["system"]), "pitch": str(_st["pitch"]).strip_edges(), "cover_asset": str(_st["cover"]),
		"world_map": str(_st["map"]), "world_id": "", "calendar": {"def": def, "start": start, "climate": "temperate"}}
	var c := CampaignOps.create_campaign(camp, opts)
	var cid := str(c["id"])
	var hex := "#" + accent().to_html(false)
	var w := Wiki.world_of(cid)
	if not w.is_empty():
		Wiki.rename_world(str(w["id"]), _world_name())
		w = Wiki.get_world(str(w["id"]))
		w["accent"] = hex
		Wiki.save_world(w)
	c = Campaigns.get_campaign(cid)
	c["accent"] = hex
	var list: Array = _st["players"]
	for k in list.size():
		var p := Model.player(str(list[k]))
		p["color"] = str(StartData.PARTY_COLORS[k % StartData.PARTY_COLORS.size()])
		Campaigns.save_player(p)
		(c["player_ids"] as Array).append(p["id"])
	Campaigns.save_campaign(c)
	var when := CampaignOps.parse_date(str(_st["session"]))
	if not when.is_empty():
		CampaignOps.create_session(cid, "", when)
	App.set_setting("start_campaign", cid)
	App.set_setting("setup_draft", {})
	App.set_setting("setup_done", true)
	App.set_setting("setup_checklist", {"cid": cid, "hidden": false})
	_st["screen"] = "done"
	_render()
	return c


func _later() -> void:
	var d := _st.duplicate(true)
	if str(d["screen"]) == "style":
		d["screen"] = "path"
	App.set_setting("setup_draft", d)
	closed.emit("")


func _skip_all() -> void:
	App.set_setting("setup_done", true)
	App.set_setting("setup_draft", {})
	closed.emit("")


func _import() -> void:
	UI.pick_file(self, func(p: String) -> void:
		App.set_setting("setup_done", true)
		closed.emit("")
		PkgImportDialog.open(get_parent() if get_parent() != null else self, p), "open",
		["*.%s;%s" % [DmcPack.EXT, tr("Table Imp package")]], tr("Import package"))


func _roll(names: Array, key: String, edit: LineEdit) -> void:
	var n := int(_st["roll"]) + 1
	var pick := tr(str(names[n % names.size()]))
	if pick == str(_st[key]):
		n += 1
		pick = tr(str(names[n % names.size()]))
	_st["roll"] = n
	_st[key] = pick
	edit.text = pick
	edit.caret_column = pick.length()
	_clear_error()
	_refresh_side()


func _rerender_page() -> void:
	if _page == null or not is_instance_valid(_page):
		return
	var parent := _page.get_parent()
	var idx := _page.get_index()
	_page.queue_free()
	parent.remove_child(_page)
	_page = _step_page()
	parent.add_child(_page)
	parent.move_child(_page, idx)
	_refresh_side()
	_update_backdrop()
	if _bar != null and is_instance_valid(_bar):
		_bar.color = accent()


func _error(text: String) -> void:
	if _err == null:
		return
	_err.text = text
	_err.visible = true
	if motion():
		var x := _err.position.x
		var tw := create_tween()
		for d: float in [8.0, -6.0, 4.0, 0.0]:
			tw.tween_property(_err, "position:x", x + UI.s(d), 0.06)


func _clear_error() -> void:
	if _err != null and is_instance_valid(_err):
		_err.visible = false

# ================================================================ helpers

## The world's name; before it has one: "your world" (in a sentence) or "Your world" (title).
func _world_name(title: bool = false) -> String:
	var n := str(_st["world"]).strip_edges()
	return n if not n.is_empty() else (tr("Your world") if title else tr("your world"))


func _system_label() -> String:
	return StartData.system_label(str(_st["system"]))


func _calendar_def() -> Array:
	for c: Array in CALENDARS:
		if c[0] == _st["calendar"]:
			return c
	return CALENDARS[0]


func _definition() -> Dictionary:
	return CalendarDef.template(str(_calendar_def()[0]))


## The chosen world map (else the cover) blurred behind the setup; nothing chosen: the design's background.
func _update_backdrop() -> void:
	if backdrop == null or not is_instance_valid(backdrop):
		return
	var id := str(_st["map"]) if not str(_st["map"]).is_empty() else str(_st["cover"])
	if id == _shown_bg:
		return
	_shown_bg = id
	if id.is_empty():
		backdrop.show_none()
		return
	_thumb(id, func(tex: Texture2D) -> void:
		if _shown_bg == id and is_instance_valid(backdrop):
			backdrop.show_picture("setup:" + id, StartMap.blurred(tex)))


func _thumb(id: String, cb: Callable) -> void:
	if _thumbs.has(id):
		cb.call(_thumbs[id])
		return
	Library.request_thumbnail(id, func(tex: Variant) -> void:
		if tex is Texture2D and is_instance_valid(self):
			_thumbs[id] = tex
			cb.call(tex), 512)


func _picture(rect: TextureRect, id: String) -> void:
	if id.is_empty():
		return
	var ref: WeakRef = weakref(rect)
	_thumb(id, func(tex: Texture2D) -> void:
		var r: Variant = ref.get_ref()
		if r != null:
			(r as TextureRect).texture = tex)


## The focus for the first field of a screen, once the screen is laid out: a page that scrolls (a small window) then
## moves only as far as it must – before the layout it would scroll the page's title out of view.
func _grab(c: Control) -> void:
	if not is_inside_tree():
		return
	var ref: WeakRef = weakref(c)         # the screen may be built again before then
	get_tree().process_frame.connect(func() -> void:
		var x: Control = ref.get_ref() as Control
		if x != null and x.is_visible_in_tree() and x.focus_mode != Control.FOCUS_NONE:
			x.grab_focus(), CONNECT_ONE_SHOT)


func _page_head(title: String, text: String) -> Control:
	return UI.vbox([_title(title, 40), _para(text)], 8)


func _field(label: String, hint: String, control: Control) -> Control:
	var l := UI.label(label, "Bold")
	var head := UI.hbox([l], 6)
	if not hint.is_empty():
		var h := UI.label("– " + hint, "")
		h.add_theme_color_override("font_color", AppTheme.MUTED)
		head.add_child(h)
	return UI.vbox([head, control], 10)


func _title(text: String, size: float) -> Label:
	var l := UI.h1(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", UI.s(size))
	return l


func _heading(text: String, size: float) -> Label:
	var l := UI.label(text, "H2")
	l.uppercase = AppDesign.upper()
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_font_size_override("font_size", UI.s(size))
	return l


func _para(text: String, size: float = 16.0) -> Label:
	var l := UI.paragraph(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_font_size_override("font_size", UI.s(size))
	l.add_theme_color_override("font_color", AppTheme.TEXT.darkened(0.1))
	return l


func _caps(text: String, color: Color) -> Label:
	var l := UI.label(text, "Bold")
	l.uppercase = true
	l.add_theme_color_override("font_color", color)
	return l


func _big(b: Button) -> Button:
	b.custom_minimum_size.y = UI.s(46)
	b.add_theme_font_size_override("font_size", UI.s(15))
	return b


func _dice(cb: Callable) -> Button:
	var b := UI.icon_button("dices", tr("Suggest a name"), cb, 20)
	b.custom_minimum_size = UI.sv(46, 46)
	return b


func _pill(text: String, color: Color) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := _box(color, Color.TRANSPARENT, 99, 0)
	sb.content_margin_left = UI.s(10)
	sb.content_margin_right = UI.s(10)
	sb.content_margin_top = UI.s(3)
	sb.content_margin_bottom = UI.s(3)
	p.add_theme_stylebox_override("panel", sb)
	var l := UI.label(text, "Bold")
	l.uppercase = true
	l.add_theme_font_size_override("font_size", UI.s(11))
	l.add_theme_color_override("font_color", StartLook.on(color))
	p.add_child(l)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return p


func _disc(initial: String, color: Color, px: float) -> Label:
	var l := UI.label(initial, "Bold")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.custom_minimum_size = UI.sv(px, px)
	l.add_theme_font_size_override("font_size", UI.s(px * 0.45))
	l.add_theme_color_override("font_color", StartLook.on(color))
	l.add_theme_stylebox_override("normal", _box(color, AppTheme.ground(0.4), px / 2.0, 2))
	return l


func _box(bg: Color, border: Color, radius: float, width: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(UI.s(width) if width > 0.0 else 0)
	sb.set_corner_radius_all(UI.s(radius))
	return sb


## Button looks: bg / border; hover and focus take `hover_border`.
func _style(b: Button, bg: Color, border: Color, hover_border: Color, radius: float) -> void:
	var hb := hover_border if hover_border.a > 0.0 else Color(AppTheme.TEXT, 0.35)
	for st: Array in [["normal", bg, border], ["hover", bg.lightened(0.06) if bg.a > 0.0 else Color(AppTheme.TEXT, 0.06), hb],
			["pressed", bg, hb], ["hover_pressed", bg, hb], ["focus", Color.TRANSPARENT, Color(AppTheme.TEXT, 0.8)], ["disabled", Color.TRANSPARENT, Color.TRANSPARENT]]:
		var sb := _box(st[1], st[2], radius, 1 if (st[2] as Color).a > 0.0 else 0)
		if st[0] == "focus":
			sb.draw_center = false
			sb.set_border_width_all(maxi(1, UI.s(2)))
		b.add_theme_stylebox_override(str(st[0]), sb)


## A selectable tile (mood, rule system, calendar): title, sub text, colour swatch; the chosen one has the accent border.
func _tile(title: String, sub: String, on: bool, cb: Callable, swatch: Color = Color.TRANSPARENT) -> Button:
	var b := Button.new()
	b.toggle_mode = true
	b.button_pressed = on
	b.custom_minimum_size.y = UI.s(64 if sub.is_empty() else 72)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var ac := accent()
	_style(b, Color(AppTheme.TEXT, 0.1) if on else Color(AppTheme.ground(0.3), 0.7), ac if on else Color(AppTheme.TEXT, 0.2), ac, 10)
	StartLook.button(b, on, ac)                         # the design's button frame, the chosen one in the mood colour
	var h := UI.hbox([], 12)
	if swatch.a > 0.0:
		var g := Gradient.new()
		g.colors = PackedColorArray([swatch.lightened(0.15), swatch.darkened(0.45)])
		var gt := GradientTexture2D.new()
		gt.gradient = g
		gt.fill_to = Vector2(1, 1)
		gt.width = 64
		gt.height = 48
		var sw := TextureRect.new()
		sw.texture = gt
		sw.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		sw.custom_minimum_size = UI.sv(54, 40)
		var frame := PanelContainer.new()
		frame.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		SoftEdge.round_off(sw, UI.s(6))
		frame.add_child(sw)
		frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(frame)
	var t := UI.label(title, "Bold")
	var v := UI.vbox([t], 2)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not sub.is_empty():
		var s := UI.label(sub, "Small")
		s.add_theme_color_override("font_color", AppTheme.MUTED)
		s.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(s)
	h.add_child(v)
	if on:
		var ic := UI.icon_rect("circle-check", 18, ac)
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(ic)
	for c in [h] + h.find_children("*", "Control", true, false):
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(UI.margin(h, 0, 12, 6)))
	b.pressed.connect(cb)
	return b


## Lights a card up a little while the pointer is on it.
func _hover_lift(b: Button) -> void:
	var tw_ref: Array = [null]
	var glow := func(up: bool) -> void:
		if tw_ref[0] != null and (tw_ref[0] as Tween).is_valid():
			(tw_ref[0] as Tween).kill()
		if not motion():
			b.modulate = Color.WHITE
			return
		var tw := b.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_property(b, "modulate", Color(1.1, 1.1, 1.1) if up else Color.WHITE, 0.22)
		tw_ref[0] = tw
	b.mouse_entered.connect(glow.bind(true))
	b.mouse_exited.connect(glow.bind(false))


## Fades a new screen or element in, sliding a little from the right (only `dx` > 0).
func _fade_in(c: Control, dx: float) -> void:
	if not motion():
		return
	c.modulate.a = 0.0
	c.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT).tween_property(c, "modulate:a", 1.0, 0.4)
	if dx > 0.0:          # only for a lone box: in a row or flow the move would put it on its neighbours
		var shift := func() -> void:
			if is_instance_valid(c):
				var x := c.position.x
				c.position.x = x + UI.s(dx)
				c.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT).tween_property(c, "position:x", x, 0.4)
		shift.call_deferred()


## Animations on (Settings → Start screen → Motion).
static func motion() -> bool:
	return bool(App.get_setting("start_motion", true))
