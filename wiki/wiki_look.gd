class_name WikiLook
extends RefCounted
## Symbol and colour of wiki folders, normal and smart.
##   Normal folders are directories (WikiFolders); their look is kept in the world file, key "folder_looks":
##     {"<category id>|<folder, lower case>": {icon, color}}. It follows renaming, moving and deleting in the app; a
##     folder renamed outside the app starts plain again.
##   Smart folders (WikiSmart) carry theirs in their own record: icon, color.
## "" = the standard (a plain folder / the magic wand in the accent colour).
## pick() is the dialog for both: preview, colours, symbols with a search field.

const KEY := "folder_looks"
## Shown first in the symbol list: what fits a wiki's folders.
const FITTING := ["folder", "star", "crown", "shield", "sword", "swords", "skull", "ghost", "flame", "snowflake", "sun", "moon", "mountain", "trees",
	"castle", "house", "store", "tent", "door-closed", "map", "map-pin", "compass", "globe", "route", "users", "user", "drama", "heart", "sparkles",
	"wand-sparkles", "book", "book-open", "scroll", "key", "lock", "eye-off", "bell", "bookmark", "package", "axe", "hammer", "hourglass",
	"history", "music", "puzzle", "dices", "target", "triangle-alert", "lightbulb", "archive"]


static func _key(cat_id: String, rel: String) -> String:
	return cat_id + "|" + rel.to_lower()


static func _store(w: Dictionary) -> Dictionary:
	return w[KEY] if w.get(KEY) is Dictionary else {}


## {icon, color} of a folder ("" = standard).
static func of_folder(wid: String, cat_id: String, rel: String) -> Dictionary:
	var l: Variant = _store(Wiki.get_world(wid)).get(_key(cat_id, rel))
	var d: Dictionary = l if l is Dictionary else {}
	return {"icon": clean_icon(d.get("icon", "")), "color": clean_color(d.get("color", ""))}


static func set_folder(wid: String, cat_id: String, rel: String, icon: String, color: String) -> void:
	var w := Wiki.get_world(wid)
	if w.is_empty():
		return
	var s := _store(w)
	var l := {"icon": clean_icon(icon), "color": clean_color(color)}
	if str(l["icon"]).is_empty() and str(l["color"]).is_empty():
		s.erase(_key(cat_id, rel))
	else:
		s[_key(cat_id, rel)] = l
	w[KEY] = s
	Wiki.save_world(w)


## A folder got another path: its look and those of the folders inside come along.
static func moved(wid: String, cat_id: String, from: String, to: String) -> void:
	_shift(wid, cat_id, from, to, false)


## A folder was dissolved: its look goes, the folders inside moved up one level with theirs.
static func dissolved(wid: String, cat_id: String, rel: String) -> void:
	_shift(wid, cat_id, rel, rel.get_base_dir() if rel.contains("/") else "", true)


static func _shift(wid: String, cat_id: String, from: String, to: String, drop: bool) -> void:
	var w := Wiki.get_world(wid)
	var s := _store(w)
	if s.is_empty():
		return
	var own := _key(cat_id, from)
	var out := {}
	var carried := {}
	for k: String in s:
		if k == own:
			if not drop:
				carried[_key(cat_id, to)] = s[k]
		elif k.begins_with(own + "/"):
			var tail := k.substr(own.length() + 1)
			carried[_key(cat_id, to + "/" + tail if not to.is_empty() else tail)] = s[k]
		else:
			out[k] = s[k]
	if out.size() == s.size():
		return
	for k: String in carried:
		if not drop or not out.has(k):        # merged into a folder that is there already: that one keeps its look
			out[k] = carried[k]
	w[KEY] = out
	Wiki.save_world(w)


static func clean_icon(v: Variant) -> String:
	return str(v) if IconData.DATA.has(str(v)) else ""


static func clean_color(v: Variant) -> String:
	return str(v) if not str(v).is_empty() and Color.html_is_valid(str(v)) else ""


static func color_or(value: Variant, standard: Color) -> Color:
	var c := clean_color(value)
	return Color(c) if not c.is_empty() else standard

# ================================================================ the dialog

## on_done(icon, color) with "" for the standard.
static func pick(owner: Node, title: String, icon: String, color: String, standard_icon: String, standard_color: Color, on_done: Callable) -> AcceptDialog:
	var now := {"icon": clean_icon(icon), "color": clean_color(color)}
	var box := UI.vbox([], 10)
	box.name = "WikiLookPicker"
	var pic := UI.icon_rect(standard_icon, 34, standard_color)
	pic.name = "Preview"
	var name := UI.label(title, "H3")
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name.clip_text = true
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var wheel := UI.color_button("#" + color_or(color, standard_color).to_html(false))
	var show := func() -> void:
		pic.texture = UI.icon(str(now["icon"]) if not str(now["icon"]).is_empty() else standard_icon, 34, color_or(now["color"], standard_color))
	var reset := UI.button(I18n.t("Standard##folder look"), "rotate-ccw", func() -> void:
		now["icon"] = ""
		now["color"] = ""
		wheel.color = standard_color
		show.call(), "Flat", I18n.t("The standard symbol and colour again"))
	reset.name = "Reset"
	box.add_child(UI.hbox([pic, name, reset], 12))
	wheel.color_changed.connect(func(c: Color) -> void:
		now["color"] = "#" + c.to_html(false)
		show.call())
	wheel.tooltip_text = I18n.t("Any colour")
	var row := UI.flow([], 6)
	for hex: String in WikiTpl.COLORS:
		var sw := Button.new()
		sw.name = "Colour_" + hex.trim_prefix("#")
		sw.custom_minimum_size = UI.sv(28, 28)
		sw.focus_mode = Control.FOCUS_NONE
		sw.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		sw.add_theme_stylebox_override("normal", AppTheme.sb(Color(hex), 14))
		sw.add_theme_stylebox_override("hover", AppTheme.sb(Color(hex).lightened(0.2), 14, AppTheme.TEXT, 2))
		sw.add_theme_stylebox_override("pressed", AppTheme.sb(Color(hex), 14, AppTheme.TEXT, 2))
		sw.pressed.connect(func() -> void:
			now["color"] = hex
			wheel.color = Color(hex)
			show.call())
		row.add_child(sw)
	row.add_child(wheel)
	box.add_child(UI.label(I18n.t("Colour"), "Bold"))
	box.add_child(row)
	var grid := UI.flow([], 4)
	grid.name = "Symbols"
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var names: Array = FITTING.filter(func(n: String) -> bool: return IconData.DATA.has(n))
	var rest: Array = IconData.DATA.keys().filter(func(n: String) -> bool: return not names.has(n))
	rest.sort()
	names.append_array(rest)
	for n: String in names:
		var b := UI.icon_button(n, n, func() -> void:
			now["icon"] = n
			show.call(), 20)
		b.name = "Symbol_" + n
		grid.add_child(b)
	var search := UI.search_box(I18n.t("Search …"))
	search.text_changed.connect(func(q: String) -> void:
		for b: Node in grid.get_children():
			(b as Control).visible = q.strip_edges().is_empty() or str(b.name).trim_prefix("Symbol_").contains(q.strip_edges().to_lower()))
	var sc := UI.scroll(grid)
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.custom_minimum_size.y = UI.s(220)
	box.add_child(UI.hbox([UI.label(I18n.t("Symbol"), "Bold"), UI.spacer(), search], 8))
	box.add_child(sc)
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	show.call()
	return UI.dialog(owner, I18n.t("Symbol and colour"), box, func() -> void: on_done.call(str(now["icon"]), str(now["color"])), I18n.t("Save"), 460, 480)
