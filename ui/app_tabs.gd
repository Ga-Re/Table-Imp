class_name AppTabs
extends Container
## The one tab strip of the app. Tabs carry an icon and a title; the look comes from the app theme (TabBar: the
## current tab underlined, or the design's own tab picture). The same rule everywhere when room runs out:
##   0. every tab with icon + title
##   1. only the current tab keeps its title, the others show their icon (title as tooltip) with tighter padding
##      (theme variation "TabBarCompact")
##   2. the last tabs move into a "More ▾" menu; the current tab always stays in the bar
## Never scroll arrows, never a tab out of reach. Badges (a count, a check, a warning, a dot) stay at the tab also when
## its title is hidden; a tab with a badge inside "More" shows it in the menu, and the More button carries a dot. The strip only needs the room of the current tab + "More", so it never widens a view.

signal tab_selected(key: String)

var bar: TabBar
var more: MenuButton

var _keys: Array[String] = []
var _titles := {}          # key -> full title
var _tips := {}            # key -> own tooltip ("" = the title)
var _badges := {}          # key -> {"text", "kind"}
var _hidden := {}          # key -> true (hidden by the owner)
var _overflow: Array[String] = []
var _level := 0
var _min_w := 0.0
var _fit_w := -1.0
var _dirty := true
var _quiet := false
var _fitting := false
var _badge_layer: Control

const BADGE_H := 16.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar = TabBar.new()
	bar.clip_tabs = false
	bar.focus_mode = Control.FOCUS_NONE
	bar.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	bar.add_theme_stylebox_override("button_highlight", StyleBoxEmpty.new())   # the badge area is not a button
	bar.add_theme_stylebox_override("button_pressed", StyleBoxEmpty.new())
	bar.tab_changed.connect(_on_bar_changed)
	# the padding of the compact look can arrive after the measurement: fit again once the bar's size really changed
	bar.minimum_size_changed.connect(func() -> void:
		if not _fitting:
			_mark())
	bar.tab_button_pressed.connect(func(i: int) -> void: bar.current_tab = i)   # a click on a badge selects its tab
	add_child(bar)
	more = MenuButton.new()
	more.flat = true
	more.text = I18n.t("More")
	more.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	more.focus_mode = Control.FOCUS_NONE
	more.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	more.visible = false
	more.about_to_popup.connect(_fill_more)
	more.get_popup().id_pressed.connect(func(id: int) -> void:
		if id >= 0 and id < _keys.size():
			pick_overflow(_keys[id]))
	add_child(more)
	_badge_layer = Control.new()
	_badge_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_badge_layer.draw.connect(_draw_badges)
	add_child(_badge_layer)


## The titles are given as they are to be read (names the user chose, words that mean something else in English).
func keep_titles() -> void:
	bar.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	more.get_popup().auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED


func _enter_tree() -> void:
	if not App.language_changed.is_connected(_on_language):
		App.language_changed.connect(_on_language)


func _exit_tree() -> void:
	if App.language_changed.is_connected(_on_language):
		App.language_changed.disconnect(_on_language)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_SORT_CHILDREN:
			_layout()
		NOTIFICATION_THEME_CHANGED:
			more.icon = UI.icon("chevron-down", 14, AppTheme.MUTED)
			_mark()


func _get_minimum_size() -> Vector2:
	var h := maxf(bar.get_combined_minimum_size().y, more.get_combined_minimum_size().y)
	return Vector2(_min_w, h)


# ================================================================ API

func add_tab(key: String, title: String, icon_name: String, tooltip: String = "") -> void:
	_keys.append(key)
	_titles[key] = title
	_tips[key] = tooltip
	bar.add_tab(title, UI.icon(icon_name, 16) if not icon_name.is_empty() else null)
	bar.set_tab_metadata(bar.tab_count - 1, icon_name)
	_apply_tooltip(_keys.size() - 1)
	_mark()


## Takes every tab out, to fill the strip anew (tabs that come and go with what the user makes).
func clear_tabs() -> void:
	_quiet = true
	bar.clear_tabs()
	_quiet = false
	_keys.clear()
	for d: Dictionary in [_titles, _tips, _badges, _hidden]:
		d.clear()
	_overflow.clear()
	_mark()


func select(key: String, notify: bool = false) -> void:
	var i := _keys.find(key)
	if i < 0 or _hidden.has(key):
		return
	if bar.current_tab != i:
		_quiet = not notify
		bar.current_tab = i
		_quiet = false
	_mark()


func current_key() -> String:
	return _keys[bar.current_tab] if bar.current_tab >= 0 and bar.current_tab < _keys.size() else ""


func keys() -> PackedStringArray:
	return PackedStringArray(_keys)


func set_title(key: String, title: String) -> void:
	if not _titles.has(key) or str(_titles[key]) == title:
		return
	_titles[key] = title
	_apply_tooltip(_keys.find(key))
	_mark()


func set_tooltip(key: String, tooltip: String) -> void:
	if _tips.has(key):
		_tips[key] = tooltip
		_apply_tooltip(_keys.find(key))


## kind: "count" (text = a number), "ok", "warn", "dot". An empty count = no badge.
func set_badge(key: String, text: String = "", kind: String = "count") -> void:
	var i := _keys.find(key)
	if i < 0:
		return
	var b := {"text": text, "kind": kind}
	if kind == "count" and text.is_empty():
		if not _badges.has(key):
			return
		_badges.erase(key)
	elif _badges.get(key, {}) == b:
		return
	else:
		_badges[key] = b
	bar.set_tab_button_icon(i, _badge_space(_badges.get(key, {})))
	_mark()


func badge(key: String) -> Dictionary:
	return (_badges.get(key, {}) as Dictionary).duplicate()


## A hidden tab is neither in the bar nor in the More menu. Hiding the current tab selects the first visible one (and
## tells the owner through tab_selected).
func set_tab_hidden(key: String, hidden: bool) -> void:
	var i := _keys.find(key)
	if i < 0 or _hidden.has(key) == hidden:
		return
	if hidden:
		_hidden[key] = true
	else:
		_hidden.erase(key)
	if hidden and current_key() == key:
		for k: String in _keys:
			if not _hidden.has(k):
				_quiet = true
				bar.current_tab = _keys.find(k)
				_quiet = false
				tab_selected.emit(k)
				break
	_mark()


func is_tab_hidden(key: String) -> bool:
	return _hidden.has(key)


## 0 = every tab with its title, 1 = only the current one, 2 = the More menu is in use.
func fit_level() -> int:
	return _level


func overflow_keys() -> PackedStringArray:
	return PackedStringArray(_overflow)


## A tab from the More menu: it becomes the current tab (and so comes back into the bar).
func pick_overflow(key: String) -> void:
	if _keys.has(key) and not _hidden.has(key):
		select(key, true)


func refit() -> void:
	_mark()


# ================================================================ fitting

func _mark() -> void:
	_dirty = true
	queue_sort()


func _on_language() -> void:
	more.text = I18n.t("More")
	_mark()


func _on_bar_changed(i: int) -> void:
	_mark()
	if not _quiet and i >= 0 and i < _keys.size():
		tab_selected.emit(_keys[i])


func _apply_tooltip(i: int) -> void:
	if i < 0:
		return
	var k := _keys[i]
	var tip := str(_tips.get(k, ""))
	bar.set_tab_tooltip(i, tip if not tip.is_empty() else str(_titles[k]))


func _set_title_shown(i: int, shown: bool) -> void:
	var want := str(_titles[_keys[i]]) if shown else ""
	if bar.get_tab_title(i) != want:
		bar.set_tab_title(i, want)


func _set_bar_hidden(i: int, h: bool) -> void:
	if bar.is_tab_hidden(i) != h:
		bar.set_tab_hidden(i, h)


func _bar_w() -> float:
	return bar.get_combined_minimum_size().x


func _more_w() -> float:
	var was := more.visible
	more.visible = true
	var w := more.get_combined_minimum_size().x
	more.visible = was
	return w


## Pick the level for the width we have (the owner decides the width; we only need the room of the current tab).
func _fit(w: float) -> void:
	var cur := bar.current_tab
	_overflow.clear()
	for i in _keys.size():
		_set_bar_hidden(i, _hidden.has(_keys[i]))
		_set_title_shown(i, true)
	# the least room the strip can ever live with: the current tab with its title + More
	for i in _keys.size():
		if i != cur:
			_set_bar_hidden(i, true)
	var least := _bar_w() + _more_w()
	for i in _keys.size():
		_set_bar_hidden(i, _hidden.has(_keys[i]))
	_level = 0
	if bar.theme_type_variation != &"":
		bar.theme_type_variation = &""
	if _bar_w() > w:
		_level = 1
		bar.theme_type_variation = &"TabBarCompact"
		for i in _keys.size():
			_set_title_shown(i, i == cur)
		if _bar_w() > w:
			_level = 2
			var room := w - _more_w()
			for i in range(_keys.size() - 1, -1, -1):
				if _bar_w() <= room:
					break
				if i == cur or _hidden.has(_keys[i]):
					continue
				_set_bar_hidden(i, true)
				_overflow.push_front(_keys[i])
	more.visible = not _overflow.is_empty()
	if not is_equal_approx(least, _min_w):
		_min_w = least
		update_minimum_size()


func _layout() -> void:
	var w := size.x
	if _dirty or not is_equal_approx(w, _fit_w):
		_dirty = false
		_fit_w = w
		_fitting = true
		_fit(w)
		_fitting = false
	var h := size.y
	var bw := minf(_bar_w(), w - (_more_w() if more.visible else 0.0))
	fit_child_in_rect(bar, Rect2(0, 0, bw, h))
	if more.visible:
		var mw := more.get_combined_minimum_size().x
		fit_child_in_rect(more, Rect2(bw, 0, mw, h))
	fit_child_in_rect(_badge_layer, Rect2(0, 0, w, h))
	_badge_layer.queue_redraw()


func _fill_more() -> void:
	var pm := more.get_popup()
	pm.clear()
	for k: String in _overflow:
		var i := _keys.find(k)
		var ic := str(bar.get_tab_metadata(i))
		var text := str(_titles[k]) + _badge_suffix(k)
		if ic.is_empty():
			pm.add_item(text, i)
		else:
			pm.add_icon_item(UI.icon(ic, 16), text, i)


# ================================================================ badges

## A tab inside "More" has a badge (the More button then carries a dot).
func more_badge() -> bool:
	for k: String in _overflow:
		if not (_badges.get(k, {}) as Dictionary).is_empty():
			return true
	return false


## The badge as text for a More menu entry.
func _badge_suffix(key: String) -> String:
	var b: Dictionary = _badges.get(key, {})
	if b.is_empty():
		return ""
	match str(b["kind"]):
		"dot": return "  •"
		"ok": return "  ✓"
		"warn": return "  !"
	return "  " + str(b["text"])


func _badge_size(b: Dictionary) -> Vector2:
	var h := UI.s(BADGE_H)
	match str(b.get("kind", "")):
		"dot": return Vector2(UI.s(8), h)
		"ok", "warn": return Vector2(UI.s(14), h)
		"count":
			var f := get_theme_font("font", "Label")
			var fs := UI.s(11)
			var tw := f.get_string_size(str(b.get("text", "")), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x if f != null else 8.0
			return Vector2(maxf(h, tw + UI.s(8)), h)
	return Vector2.ZERO


## The tab reserves the badge's room through an empty picture; the badge itself is drawn over it.
func _badge_space(b: Dictionary) -> Texture2D:
	if b.is_empty():
		return null
	var s := _badge_size(b)
	var img := Image.create(maxi(1, int(s.x)), maxi(1, int(s.y)), false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	return ImageTexture.create_from_image(img)


static func badge_colors(kind: String) -> Array:
	match kind:
		"ok": return [AppTheme.SUCCESS, Color.TRANSPARENT]
		"warn": return [AppTheme.WARNING, Color.TRANSPARENT]
		"dot": return [AppTheme.ACCENT, Color.TRANSPARENT]
	return [AppTheme.readable_on(AppTheme.ACCENT), AppTheme.ACCENT]      # count: text, fill


func _draw_badges() -> void:
	if more.visible and more_badge():
		var r := more.get_rect()
		_badge_layer.draw_circle(Vector2(r.end.x - UI.s(5), r.position.y + UI.s(8)), UI.s(4), AppTheme.ACCENT)
	for k: String in _badges:
		var i := _keys.find(k)
		if i < 0 or bar.is_tab_hidden(i):
			continue
		var b: Dictionary = _badges[k]
		var s := _badge_size(b)
		var r := bar.get_tab_rect(i)
		var st := bar.get_theme_stylebox("tab_selected" if i == bar.current_tab else "tab_unselected")
		var right := r.end.x - (st.content_margin_right if st != null else 0.0)
		var pos := Vector2(right - s.x, r.position.y + (r.size.y - s.y) * 0.5)
		var cols := badge_colors(str(b["kind"]))
		match str(b["kind"]):
			"dot":
				_badge_layer.draw_circle(pos + s * 0.5, s.x * 0.5, cols[0])
			"ok", "warn":
				var tex := UI.icon("check" if b["kind"] == "ok" else "triangle-alert", 14, cols[0])
				_badge_layer.draw_texture_rect(tex, Rect2(pos, Vector2(s.x, s.x)), false)
			_:
				var sb := StyleBoxFlat.new()
				sb.bg_color = cols[1]
				sb.set_corner_radius_all(int(s.y * 0.5))
				_badge_layer.draw_style_box(sb, Rect2(pos, s))
				var f := get_theme_font("font", "Label")
				if f != null:
					var fs := UI.s(11)
					var t := str(b["text"])
					var tw := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
					var base := pos.y + (s.y + f.get_ascent(fs) - f.get_descent(fs)) * 0.5
					_badge_layer.draw_string(f, Vector2(pos.x + (s.x - tw) * 0.5, base), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, cols[0])
