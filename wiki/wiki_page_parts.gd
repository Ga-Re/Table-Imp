class_name WikiPageParts
extends RefCounted
## Building blocks of a wiki page (WikiPage): the head with the template's colour, the two columns, the picture in its own
## format, section headings, tiles of other entries, a timeline, status pills and progress. Only looks, no data.

## Width of the column with picture, profile and connections (logical px): as wide as SIDE_MAX, on a narrow page a share
## of it; below STACK_AT the column goes under the text.
const SIDE_MAX := 366.0
const SIDE_MIN := 270.0
const SIDE_SHARE := 0.38
const STACK_AT := 620.0
## Inner margin of the cards in that column: the same for all, so picture and diagram are equally wide.
const SIDE_PAD := 10.0

const TAB_ICONS := {"general": "book-open", "overview": "layout-dashboard", "relations": "users", "combat": "swords", "secrets": "lock", "refs": "link",
	"sheet": "clipboard", "hooks": "target", "tactics": "swords", "allies": "shield", "members": "users", "reputation": "heart", "residents": "house",
	"places": "store", "rumours": "message-square", "steps": "list-checks", "involved": "users", "clues": "search", "church": "sun",
	"myths": "sparkles", "society": "globe", "representatives": "user", "settlements": "map-pin", "stock": "package", "staff": "user",
	"cargo": "package", "crew": "users", "route": "route", "dangers": "triangle-alert", "foes": "skull", "reward": "star",
	"solution": "lightbulb", "consequences": "flame", "timeline": "history", "powers": "crown"}
const SECTION_ICONS := {"body": "book-open", "secret": "lock", "combat": "swords", "family": "users", "relations": "users", "refs": "link", "sheet": "clipboard",
	"pc_combat": "swords", "party": "users", "reputation": "heart", "residents": "house", "members": "users", "involved": "users",
	"region_places": "map-pin", "children": "store", "representatives": "user", "settlements": "map-pin", "temples": "sun", "followers": "users",
	"quests": "flag", "clues": "search", "timeline": "history", "foes": "skull", "festivals": "tent", "feast": "calendar",
	"f:appearance": "eye", "f:personality": "drama", "f:motivation": "target", "f:motives": "target", "f:goals": "target", "f:quirk": "sparkles",
	"f:bonds": "heart", "f:tactics": "swords", "f:weaknesses": "shield-half", "f:features": "star", "f:rumours": "message-square",
	"f:dangers": "triangle-alert", "f:landscape": "mountain", "f:means": "package", "f:consequences": "flame", "f:failure": "flame",
	"f:steps": "list-checks", "f:threads": "list-checks", "f:stages": "route", "f:properties": "sparkles", "f:commandments": "scroll",
	"f:worship": "sun", "f:myths": "sparkles", "f:customs": "globe", "f:values_text": "heart", "f:stock": "package", "f:cargo": "package",
	"f:route": "route", "f:foe_list": "skull", "f:reward_text": "star", "f:effect": "zap", "f:solution": "lightbulb", "f:powers": "crown"}
## Fields that tell a state: shown as coloured pills in the head.
const STATE_KEYS := ["life", "attitude", "status", "threat", "difficulty", "rarity", "reputation", "condition"]
const TONES := {"alive": "good", "missing": "warn", "dead": "bad", "friendly": "good", "neutral": "calm", "hostile": "bad", "unfriendly": "bad",
	"wary": "warn", "allied": "good", "devoted": "good", "open": "calm", "active": "info", "done": "good", "failed": "bad", "paused": "calm", "retired": "calm",
	"low": "good", "medium": "warn", "high": "bad", "deadly": "bad", "easy": "good", "hard": "bad", "common": "calm", "uncommon": "good",
	"normal": "calm", "masterwork": "good", "quest": "warn", "rare": "info", "very rare": "magic", "legendary": "warn", "artifact": "bad", "seaworthy": "good", "damaged": "warn", "wreck": "bad"}


static func tone(value: String) -> Color:
	match str(TONES.get(value, "calm")):
		"good": return AppTheme.ink(AppTheme.SUCCESS, 0.25)
		"warn": return AppTheme.WARNING
		"bad": return AppTheme.ink(AppTheme.DANGER, 0.2)
		"info": return AppTheme.ink(AppTheme.INFO, 0.15)
		"magic": return AppTheme.ink(Color("#bba7ea"))
	return AppTheme.MUTED


static func section_icon(key: String) -> String:
	if SECTION_ICONS.has(key):
		return SECTION_ICONS[key]
	return "list" if key.begins_with("via:") else "file-text"


static func plain(l: Label) -> Label:
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l


## The template's symbol on its colour.
static func emblem(icon: String, color: Color, px: float) -> Control:
	var p := UI.panel(UI.icon_rect(icon, px * 0.56, color), "")
	p.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE2.lerp(color, 0.22), px * 0.24, Color(color, 0.65), 1, px * 0.21, px * 0.21))
	p.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	p.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p


## A small coloured pill "Status: Active".
static func pill(text: String, color: Color, tip: String = "") -> Control:
	var l := plain(UI.label(text, "Small"))
	l.add_theme_color_override("font_color", color)
	var p := UI.panel(l, "")
	p.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE2.lerp(color, 0.16), 10, Color(color, 0.45), 1, 9, 2))
	p.tooltip_text = tip
	return p


## Heading of a section: symbol, name, a fine line to the right edge.
static func head(title: String, icon: String, color: Color) -> HBoxContainer:
	var l := plain(UI.label(title, "H3"))
	var line := Line.new()
	line.color = color
	return UI.hbox([UI.icon_rect(icon, 16, color), l, line], 8)


## "2 / 5" with a bar.
static func progress(done: int, all: int, color: Color) -> Control:
	var bar := ProgressBar.new()
	bar.name = "Bar"
	bar.show_percentage = false
	bar.custom_minimum_size.y = UI.s(8)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_theme_stylebox_override("fill", AppTheme.bar(color))
	var l := plain(UI.muted(""))
	l.name = "Count"
	var row := UI.hbox([bar, l], 10)
	row.name = "Progress"
	set_progress(row, done, all)
	return row


static func set_progress(row: Control, done: int, all: int) -> void:
	(row.get_node("Bar") as ProgressBar).max_value = maxi(1, all)
	(row.get_node("Bar") as ProgressBar).value = done
	(row.get_node("Count") as Label).text = "%d / %d" % [done, all]


## A line that fades out to the right.
class Line extends Control:
	var color := Color.WHITE

	func _init() -> void:
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var y := roundf(size.y * 0.5)
		var h := float(maxi(1, UI.s(1)))
		var a := Color(color, 0.55)
		var b := Color(color, 0.0)
		draw_polygon(PackedVector2Array([Vector2(0, y), Vector2(size.x, y), Vector2(size.x, y + h), Vector2(0, y + h)]), PackedColorArray([a, b, b, a]))


## The head of a page: a wash of the template's colour behind it, fading to the right.
class Head extends MarginContainer:
	var color := Color.WHITE

	func _draw() -> void:
		var a := Color(color, 0.20)
		var b := Color(color, 0.0)
		draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(size.x, 0), size, Vector2(0, size.y)]), PackedColorArray([a, b, b, a]))
		draw_rect(Rect2(0, 0, UI.s(4), size.y), color)


## A picture as wide as its place and as high as its format needs: nothing is cut off. max_h (px, 0 = free) keeps it
## small in narrow cards; a very tall one is shown whole in the middle.
class Picture extends TextureRect:
	var ratio := 1.0                          # width / height
	var max_h := 0.0

	func _init() -> void:
		expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		resized.connect(_fit)

	func set_format(px: Vector2) -> void:
		if px.x > 1.0 and px.y > 1.0:
			ratio = px.x / px.y
			_fit()

	func show_texture(t: Texture2D) -> void:
		texture = t
		if t != null:
			set_format(t.get_size())
			t.changed.connect(func() -> void: set_format(t.get_size()))

	func _fit() -> void:
		if size.x < 2.0:
			return
		var h := minf(size.x / ratio, size.x * 2.4)
		if max_h > 0.0:
			h = minf(h, max_h)
		h = roundf(h)
		if absf(custom_minimum_size.y - h) >= 1.0:
			custom_minimum_size.y = h


## Text left, the side column right; under each other when there is no room.
class Columns extends Container:
	var body: Control
	var side: Control
	var stacked := false

	func setup(b: Control, s: Control) -> Columns:
		body = b
		side = s
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(b)
		add_child(s)
		return self

	func side_px() -> float:
		return roundf(clampf(size.x * WikiPageParts.SIDE_SHARE, UI.s(WikiPageParts.SIDE_MIN), UI.s(WikiPageParts.SIDE_MAX)))

	func _get_minimum_size() -> Vector2:
		if body == null or side == null:
			return Vector2.ZERO
		var b := body.get_combined_minimum_size()
		var s := side.get_combined_minimum_size()
		return Vector2(maxf(b.x, s.x), b.y + UI.s(18) + s.y if stacked else maxf(b.y, s.y))

	func _notification(what: int) -> void:
		if what != NOTIFICATION_SORT_CHILDREN or body == null or side == null:
			return
		var gap := float(UI.s(20))
		var w := maxf(side_px(), side.get_combined_minimum_size().x)
		var under := size.x < UI.s(WikiPageParts.STACK_AT) or size.x - w - gap < body.get_combined_minimum_size().x
		if under != stacked:
			stacked = under
			update_minimum_size()
		if stacked:
			var h := body.get_combined_minimum_size().y
			fit_child_in_rect(body, Rect2(0, 0, size.x, h))
			fit_child_in_rect(side, Rect2(0, h + UI.s(18), minf(size.x, maxf(UI.s(WikiPageParts.SIDE_MAX), side.get_combined_minimum_size().x)), side.get_combined_minimum_size().y))
		else:
			fit_child_in_rect(body, Rect2(0, 0, size.x - w - gap, size.y))
			fit_child_in_rect(side, Rect2(size.x - w, 0, w, side.get_combined_minimum_size().y))


## Left of a row of the timeline: the line with its dot.
class Rail extends Control:
	var color := Color.WHITE
	var first := false
	var last := false

	func _init() -> void:
		custom_minimum_size = UI.sv(18, 20)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var c := size * 0.5
		draw_line(Vector2(c.x, c.y if first else -UI.s(6)), Vector2(c.x, c.y if last else size.y), Color(color, 0.4), UI.s(2))
		draw_circle(c, UI.s(5), color, true, -1.0, true)
		draw_circle(c, UI.s(2), AppTheme.BG, true, -1.0, true)
