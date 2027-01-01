class_name EnemyLook
extends RefCounted
## The large view of an enemy type: its picture, AC, HP, speed, initiative, its attacks and where it lives. Opens beside
## the entry whose picture was clicked.
##   EnemyLook.open(owner, ref, at: Rect2 (window), add: Callable(ref) | Callable())      content(…): the box alone (tests)

const WIDTH := 300.0


## A picture that fills its place, with round corners.
class Pic extends Control:
	var rec := {}
	var _tex: Texture2D

	func _init(r: Dictionary) -> void:
		rec = r
		var id := str(EnemyArt.portrait(rec)["asset_id"])
		if not id.is_empty():
			var me: WeakRef = weakref(self)
			Library.request_thumbnail(id, func(t: Variant) -> void:
				var p := me.get_ref() as Pic
				if p != null and t is Texture2D:
					p._tex = t
					p.queue_redraw(), 512)

	func _draw() -> void:
		var pts := EnemyHits.round_points(Rect2(Vector2.ZERO, size), UI.s(8))
		var col := EnemyArt.color(str(rec["type"]))
		draw_colored_polygon(pts, AppTheme.SURFACE2.lerp(col, 0.22))
		var art := EnemyArt.portrait(rec)
		if _tex == null:
			if str(art["asset_id"]).is_empty():
				var px := int(size.y * 0.3)
				var font := get_theme_font("font", "Bold")
				var text := EnemyArt.letters(str(rec["name"]))
				var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
				draw_string(font, Vector2((size.x - w) * 0.5, (size.y + font.get_ascent(px) - font.get_descent(px)) * 0.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, AppTheme.ink(col, 0.25))
		elif bool(art["round"]):
			var side := minf(size.x, size.y) * 0.9
			var crop: Variant = EnemyArt.face(rec).get("art_crop")
			if crop is Dictionary:
				CropDialog.draw_round(self, _tex, crop, size * 0.5, side * 0.5)
			else:
				draw_texture_rect(_tex, LibGrid.fit_in(_tex, Rect2((size - Vector2(side, side)) * 0.5, Vector2(side, side))), false)
		else:
			var uvs := PackedVector2Array()
			var part := EnemyHits.cover(_tex.get_size(), size)
			for p in pts:
				uvs.append(part.position + p / size * part.size)
			draw_colored_polygon(pts, Color.WHITE, uvs, _tex)


static func open(owner: Control, ref: String, at: Rect2, add := Callable()) -> PopupPanel:
	if EnemyDB.record(ref).is_empty():
		return null
	var pop := PopupPanel.new()
	pop.name = "EnemyLook"
	pop.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 12.0, AppTheme.BORDER, 1.0, 10.0, 10.0))
	pop.add_child(content(owner, ref, add, pop.hide))
	pop.popup_hide.connect(pop.queue_free)
	UI._host(owner).add_child(pop)
	# to the side of the list where there is more room
	var win := owner.get_window()
	var w := UI.s(WIDTH + 20)
	var left := at.position.x > win.size.x - at.end.x
	EnemyFilters.beside(pop, Vector2(win.position) + Vector2(at.position.x - w - UI.s(10) if left else at.end.x + UI.s(10), at.position.y - UI.s(20)))
	return pop


static func content(owner: Control, ref: String, add: Callable, close: Callable) -> VBoxContainer:
	var rec := EnemyDB.record(ref)
	var doc := EnemyDB.creature_doc(ref)
	var pic := Pic.new(rec)
	pic.custom_minimum_size = UI.sv(WIDTH, WIDTH * 1.08)
	var title := UI.h3(str(rec["name"]))
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var worth := PackedStringArray()
	if not str(rec["cr"]).is_empty():
		worth.append(I18n.t("CR %s") % str(rec["cr"]))
	if int(rec["xp"]) > 0:
		worth.append(I18n.t("%d XP") % int(rec["xp"]))
	var cr := UI.muted(" · ".join(worth))
	cr.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	cr.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# "Large aberration" as the source writes it, else put together
	var words := str(rec.get("row_summary", "")).get_slice(" · ", 0)
	if not words.contains(" "):
		words = ("%s %s" % [EnemyDB.size_label(str(rec["size"])), EnemyDB.type_label(str(rec["type"])) if not str(rec["type"]).is_empty() else str(rec["type_text"])]).strip_edges()
	var kind := UI.muted(words + " · " + str(rec["source_name"]), true)
	kind.theme_type_variation = "Small"
	kind.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var speed := CompUnits.convert_feet(str(doc.get("speed", "")))
	var init := int(EnemyDB.encounter_entry(ref).get("init_bonus", 0))
	var values := UI.grid(4, [_value(I18n.t("AC"), str(Store.i(doc.get("ac", rec["ac"])))), _value(I18n.t("HP"), str(Store.i(doc.get("hp", rec["hp"]))), str(doc.get("hit_dice", ""))),
		_value(I18n.t("Speed##short"), speed.get_slice(",", 0) if not speed.is_empty() else "–", speed), _value(I18n.t("Init.##short"), "%+d" % init)])
	values.add_theme_constant_override("h_separation", UI.s(6))
	var box := UI.vbox([pic, UI.hbox([title, cr], 8), kind, values], 8)
	box.custom_minimum_size.x = UI.s(WIDTH)
	for l: Array in lines_of(rec, doc):
		var t := UI.muted("%s: %s" % l, true)
		t.theme_type_variation = "Small"
		t.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(t)
	var block := UI.button(I18n.t("Stat block"), "scroll", func() -> void:
		close.call()
		SePropsBase.show_stat_block(owner, str(rec["name"]), ref))
	block.name = "LookStatBlock"
	block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([block], 8)
	if add.is_valid():
		var plus := UI.button(I18n.t("To the group"), "plus", func() -> void: add.call(ref))
		plus.name = "LookAdd"
		plus.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(plus)
	box.add_child(row)
	return box


## [["Attacks", "Scimitar, Shortbow"], ["Environment", "Forest"]]
static func lines_of(rec: Dictionary, doc: Dictionary) -> Array:
	var out: Array = []
	var acts := PackedStringArray()
	for a: Variant in doc.get("actions", []) if doc.get("actions") is Array else []:
		if a is Dictionary and str((a as Dictionary).get("kind", "action")) == "action" and not str((a as Dictionary).get("name", "")).is_empty():
			acts.append(str((a as Dictionary)["name"]))
	if not acts.is_empty():
		out.append([I18n.t("Attacks##list"), ", ".join(acts)])
	var envs := PackedStringArray()
	for e: Variant in rec.get("envs", []):
		envs.append(EnemyDB.env_label(str(e)))
	if not envs.is_empty():
		out.append([I18n.t("Environment"), ", ".join(envs)])
	return out


static func _value(head: String, value: String, tip := "") -> Control:
	var h := UI.label(head, "Small")
	h.add_theme_color_override("font_color", AppTheme.MUTED)
	h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	h.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var v := UI.label(value, "Bold")
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	v.clip_text = true
	var p := UI.panel(UI.margin(UI.vbox([h, v], 0), 0, 4, 5), "Inset")
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.tooltip_text = tip
	return p
