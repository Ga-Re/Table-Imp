class_name FigureFace
extends CropDialog.Round
## The round face of a figure in lists of Play (fight tab, turn strip): its token picture (else the picture of its
## character / creature, TokenArt), the ring of its side, the initials when it has no picture, the number of a
## numbered name ("Goblin 2") at the edge. GM window only.


var number := ""
var letters := "?"
var marked := false             # a second, bright ring (the selected figure)


## A face for a combatant (its token's look), a token or a row of CombatStart.
static func of(src: Dictionary, px: float) -> FigureFace:
	var f := FigureFace.new()
	f.custom_minimum_size = UI.sv(px, px)
	f.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	f.mouse_filter = Control.MOUSE_FILTER_IGNORE
	f.show_figure(src)
	return f


func show_figure(src: Dictionary) -> void:
	var name := str(src.get("name", ""))
	number = number_of(name)
	letters = _letters(name.trim_suffix(number))
	var a := art_of(src)
	show_art(str(a.get("asset_id", "")), a.get("art_crop", {}) if a.get("art_crop") is Dictionary else {}, side_color(src))


## "Goblin 2" -> "2" ("" without a number at the end).
static func number_of(name: String) -> String:
	var last := name.get_slice(" ", name.get_slice_count(" ") - 1)
	return last if name.contains(" ") and last.is_valid_int() and last.length() <= 2 else ""


static func _letters(name: String) -> String:
	var out := ""
	for word in name.split(" ", false):
		out += word.substr(0, 1).to_upper()
		if out.length() >= 2:
			break
	return out if not out.is_empty() else "?"


## {asset_id, art_crop?}: the token's own picture, else its character's / creature's.
static func art_of(src: Dictionary) -> Dictionary:
	var tid := str(src.get("token_id", ""))
	var t := Play.find_token_any(tid) if not tid.is_empty() else {}
	if t.is_empty() and src.has("asset_id"):
		t = src
	if not str(t.get("asset_id", "")).is_empty():
		return t
	var chid := str(src.get("character_id", ""))
	if not chid.is_empty():
		var ch: Dictionary = Campaigns.get_character(chid)
		return TokenArt.of_character(ch) if not ch.is_empty() else {}
	return TokenArt.of_ref(CombatStart.creature_ref(src))


## The colour of a figure's side: friends, foes, everybody else (the rings of the map).
static func side_color(src: Dictionary) -> Color:
	var tid := str(src.get("token_id", ""))
	var t := Play.find_token_any(tid) if not tid.is_empty() else {}
	var disp := str((t if not t.is_empty() else src).get("disposition", ""))
	if disp.is_empty():
		disp = "friendly" if str(src.get("kind", "")) == "pc" else ("neutral" if str(src.get("kind", "")) == "npc" else "hostile")
	return MapToken.DISPOSITION_COLORS.get(disp, MapToken.DISPOSITION_COLORS["neutral"])


func _draw() -> void:
	super._draw()
	var r := minf(size.x, size.y) * 0.5
	var c := size * 0.5
	var font := get_theme_font("font", "Label")
	if texture == null and asset.is_empty() and r > 4.0:
		var fs := maxi(8, int(r * 0.8))
		var w := font.get_string_size(letters, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, c + Vector2(-w * 0.5, (font.get_ascent(fs) - font.get_descent(fs)) * 0.5), letters, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, AppTheme.TEXT)
	if marked:
		draw_arc(c, r + UI.s(1), 0.0, TAU, 64, AppTheme.TEXT, maxf(1.0, UI.s(2)), true)
	if not number.is_empty():
		var br := maxf(6.0, r * 0.42)
		var bc := size - Vector2(br, br) * 0.85
		draw_circle(bc, br, Color(0.06, 0.07, 0.09), true, -1.0, true)
		draw_arc(bc, br, 0.0, TAU, 32, ring, 1.0, true)
		var ns := maxi(8, int(br * 1.35))
		var nw := font.get_string_size(number, HORIZONTAL_ALIGNMENT_LEFT, -1, ns).x
		draw_string(font, bc + Vector2(-nw * 0.5, (font.get_ascent(ns) - font.get_descent(ns)) * 0.5), number, HORIZONTAL_ALIGNMENT_LEFT, -1, ns, Color.WHITE)


## The thin bar of hit points under a face / beside a name. It glides to a new value (HpMotion): the lists are rebuilt
## at every change, so the bar goes on where the one before it stood.
class Hp extends Control:
	var part := 1.0
	var color := Color.WHITE
	var _rec := {}

	func _init(c: Dictionary, w: float, h: float = 4.0) -> void:
		custom_minimum_size = UI.sv(w, h)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		part = HpMotion.part_of(Store.i(c.get("hp", 0)), Store.i(c.get("hp_max", 0)))
		color = FigureFace.hp_color(c)
		visible = Store.i(c.get("hp_max", 0)) > 0
		_rec = HpMotion.follow(FigureFace.life_id(c), part)
		set_process(HpMotion.busy(_rec))

	func _process(_delta: float) -> void:
		queue_redraw()
		if not HpMotion.busy(_rec):
			set_process(false)

	func _draw() -> void:
		HpMotion.draw(self, Rect2(Vector2.ZERO, size), _rec, color, Color(AppTheme.MUTED, 0.3), HpMotion.on(HpMotion.GM_TRAIL))


## The figure behind a combatant, token or sheet: its bars everywhere move together (ledger of HpMotion).
static func life_id(c: Dictionary) -> String:
	var ch := str(c.get("character_id", ""))
	if not ch.is_empty():
		return "ch:" + ch
	var token := str(c.get("token_id", ""))
	return token if not token.is_empty() else str(c.get("id", ""))


static func hp_color(c: Dictionary) -> Color:
	var m := Store.i(c.get("hp_max", 0))
	if bool(c.get("dead", false)) or m <= 0:
		return AppTheme.MUTED
	var f := float(Store.i(c.get("hp", 0))) / m
	return AppTheme.DANGER if f <= 0.25 else (AppTheme.WARNING if f <= 0.5 else AppTheme.SUCCESS)


## "17/44 +5", "†" for the dead.
static func hp_text(c: Dictionary) -> String:
	if bool(c.get("dead", false)):
		return "†"
	var hp := Store.i(c.get("hp", 0))
	var m := Store.i(c.get("hp_max", 0))
	var temp := Store.i(c.get("hp_temp", 0))
	return ("%d/%d" % [hp, m] if m > 0 else str(hp)) + (" +%d" % temp if temp > 0 else "")
