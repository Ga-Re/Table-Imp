extends SheetWidget
## Identity (design 4.4 "identity"): name, player, species, class, subclass, background, level (+ proficiency bonus), XP,
## alignment, status, portrait and token – params.fields picks them (default: all but alignment). Name, player, status,
## alignment, portrait and token are table state. Species, class, subclass, background and level are rules values: with
## the rules helper on they are read-only (names link to their compendium entry; level-ups go through the assistant),
## in free mode they are own values of the sheet (overrides) with suggestions from the compendium. XP is always editable.

const H := preload("res://sheets/stats/stat_kit.gd")
const ALL: Array[String] = ["name", "player", "species", "class", "subclass", "background", "level", "xp", "status", "portrait", "token"]
## field -> [override key, compendium type for suggestions, rules kind for links]
const RULE_TEXTS := {"species": ["species_text", "species", "species"], "class": ["class_text", "class", "class"],
	"subclass": ["subclass_text", "subclass", "subclass"], "background": ["background_text", "background", "background"]}

static var _suggest_cache: Dictionary = {}      # compendium type -> PackedStringArray
static var _hooked := false

var _body: Control
var _thumbs: Array[Callable] = []


func _build() -> void:
	if not _hooked:
		_hooked = true
		Compendium.changed.connect(forget_suggestions)
	_body = UI.vbox([], 8)
	add_child(_body)


func refresh() -> void:
	if session == null or _body == null:
		return
	UI.clear(_body)
	_thumbs.clear()
	var fields := _fields()
	var images := UI.hbox([], 10)
	images.name = "Images"
	images.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	if "portrait" in fields:
		images.add_child(_image_slot("portrait_asset", [I18n.t("Portrait"), I18n.t("Choose a portrait from the library (right-click to remove)"),
			I18n.t("Remove portrait"), I18n.t("Choose portrait")], "portrait", 96, 120, "user"))
	if "token" in fields:
		images.add_child(_image_slot("token_asset", [I18n.t("Token"), I18n.t("Choose a token from the library (right-click to remove)"),
			I18n.t("Remove token"), I18n.t("Choose token")], "token", 72, 72, "circle-dot", "portrait_asset"))
	var right := UI.vbox([], 10)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.custom_minimum_size.x = UI.s(200)
	if "name" in fields:
		var name_edit := H.line(str(session.doc.get("name", "")), I18n.t("Character name"), func(t: String) -> void:
			if not t.strip_edges().is_empty():
				H.report(session.set_value("name", t.strip_edges())), not editable())
		name_edit.name = "Name"
		name_edit.add_theme_font_size_override("font_size", UI.s(20 if place != "play" else 17))
		right.add_child(name_edit)
	var flow := UI.flow([], 10)
	flow.name = "Fields"
	for f: String in fields:
		var c := _field(f)
		if c != null:
			c.name = "Field_" + f
			flow.add_child(c)
	right.add_child(flow)
	var top := UI.flow([], 16)
	if images.get_child_count() > 0:
		top.add_child(images)
	top.add_child(right)
	_body.add_child(top)


## Library thumbnails changed (host library_changed).
func library_changed() -> void:
	for cb: Callable in _thumbs:
		cb.call()


func _fields() -> Array[String]:
	var out: Array[String] = []
	var want: Variant = params.get("fields")
	if want is Array and not (want as Array).is_empty():
		for f: Variant in want:
			if str(f) in ALL or str(f) == "alignment":
				out.append(str(f))
	else:
		out = ALL.duplicate()
	# a template without the subclass field (free sheets) still shows a subclass the character has
	if "class" in out and not ("subclass" in out):
		var sub: Variant = H.eff(session, "subclass_text")
		if sub != null and not str(sub).strip_edges().is_empty():
			out.insert(out.find("class") + 1, "subclass")
	if not str(session.doc.get("deity", "")).is_empty() or not WorldGods.list(WorldGods.world_of(session.doc)).is_empty():
		out.append("deity")                  # the gods of the world the character lives in
	return out


func _field(f: String) -> Control:
	match f:
		"player":
			return H.field(I18n.t("Player"), _player(), 140)
		"status":
			var items: Array = []
			for st: String in PeopleUtil.STATUSES:
				items.append([PeopleUtil.status_label(st), st])
			var o := UI.option(items, str(session.doc.get("status", "active")), func(v: Variant) -> void:
				H.report(session.set_value("status", str(v)))
				session.flush())
			o.disabled = not editable()
			return H.field(I18n.t("Status"), o, 110)
		"species", "class", "subclass", "background":
			return H.field(_title(f), _rule_text(f), 140)
		"level":
			return H.field(I18n.t("Level"), _level(), 110)
		"xp":
			return H.field(I18n.t("Experience points"), _xp(), 120)
		"deity":
			var god := str(session.doc.get("deity", ""))
			var o := UI.option(WorldGods.choices(WorldGods.world_of(session.doc), god), god, func(v: Variant) -> void:
				var r := session.set_value("deity", str(v))
				H.report(r)
				if bool(r.get("ok", false)):
					WorldGods.follow(session.doc, str(v)))
			o.name = "Deity"
			o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			o.disabled = not editable()
			return H.field(I18n.t("Deity"), o, 140)
		"alignment":
			var a := H.line(str(session.doc.get("alignment", "")), "", func(t: String) -> void:
				H.report(session.set_value("alignment", t.strip_edges())), not editable())
			a.name = "Alignment"
			return H.field(I18n.t("Alignment"), a, 140)
	return null


func _title(f: String) -> String:
	var t := session.template
	match f:
		"species":
			return t.label("species", I18n.t("Species")) if t != null else I18n.t("Species")
		"class":
			return I18n.t("Class")
		"subclass":
			return I18n.t("Subclass")
		"background":
			return I18n.t("Background")
	return f


func _player() -> Control:
	var items: Array = [[I18n.t("— No player —"), ""]]
	for p: Dictionary in Campaigns.list_players():
		items.append([str(p["name"]) if bool(p.get("active", true)) else I18n.t("%s (inactive)") % p["name"], str(p["id"])])
	var cur := str(session.doc.get("player_id", ""))
	var o := UI.option([])
	o.name = "Player"
	o.clip_text = true
	o.fit_to_longest_item = false
	o.custom_minimum_size.x = UI.s(120)
	PeopleUtil.set_options(o, items, cur)
	o.item_selected.connect(func(_i: int) -> void:
		var v := str(UI.option_value(o))
		if v != str(session.doc.get("player_id", "")):
			H.report(session.set_value("player_id", v))
			session.flush())                 # lists show the player right away
	o.disabled = not editable()
	return o


## Species / class / subclass / background: rules text (read-only, linked) or own value (free mode).
func _rule_text(f: String) -> Control:
	var spec: Array = RULE_TEXTS[f]
	var key := str(spec[0])
	var v: Variant = H.eff(session, key)
	var text := str(v) if v != null else ""
	var row := UI.hbox([], 2)
	if H.free_edit(self):
		var e := H.line(text, _placeholder(f), func(t: String) -> void:
			H.report(session.set_value(key, H.text_or_null(t))))
		e.name = "Edit"
		e.custom_minimum_size.x = UI.s(110)
		row.add_child(e)
		var type := str(spec[1])
		if not _suggestions(type).is_empty():
			row.add_child(UI.icon_button("chevron-down", I18n.t("Suggestions from the compendium"), func() -> void: _suggest(e, key, type), 14))
	else:
		if f == "species" and H.override_of(session, key).is_empty():
			var lin := str(SheetDoc.dig(session.doc, ["sheet", "species", "lineage"]))
			if not lin.is_empty() and session.rs != null and session.rs.edition != "2014":
				text = "%s (%s)" % [text, session.name_of("lineage", lin)]
		row.add_child(_linked(text if not text.is_empty() else "—", str(spec[2]), _slug_of(f) if H.override_of(session, key).is_empty() else ""))
	var m := H.marker(self, key)
	if m != null:
		row.add_child(m)
	return row


func _placeholder(f: String) -> String:
	match f:
		"species":
			return I18n.t("e.g. Dwarf")
		"class":
			return I18n.t("e.g. Fighter")
	return ""


## The rules slug behind a field (for the compendium link); "" when free text or several classes.
func _slug_of(f: String) -> String:
	var sh: Dictionary = H.dict(session.doc.get("sheet"))
	match f:
		"species":
			return str(H.dict(sh.get("species")).get("ref", ""))
		"background":
			return str(H.dict(sh.get("background")).get("ref", ""))
		"class", "subclass":
			var cls := H.arr(session.derived.get("classes"))
			if cls.size() != 1 or not (cls[0] is Dictionary):
				return ""
			return str((cls[0] as Dictionary).get("slug" if f == "class" else "subclass", ""))
	return ""


## A name that opens its compendium entry (info card) when the compendium has it, else a plain label.
func _linked(text: String, kind: String, slug: String) -> Control:
	var entry := ""
	if session.rs != null and not slug.is_empty():
		entry = RulesRefs.entry_id(session.rs.system, kind, slug)
	if entry.is_empty():
		var l := UI.label(text, "H3")
		l.name = "Text"
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.tooltip_text = text
		l.mouse_filter = Control.MOUSE_FILTER_STOP
		l.custom_minimum_size.x = UI.s(60)
		return l
	var meta := AppLinks.href("cmp", entry)
	var b := UI.button(text, "", func() -> void: AppLinks.handle(self, meta), "Flat", I18n.t("Show the compendium entry"))
	b.name = "Text"
	b.set_meta("link", meta)
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return b


func _level() -> Control:
	var lv := H.eff_int(session, "level", Store.i(session.doc.get("level", 1), 1))
	var pb := UI.muted(I18n.t("PB %s") % H.signed(H.eff_int(session, "pb", 2)))
	pb.tooltip_text = I18n.t("Proficiency bonus at this level")
	pb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if H.free_edit(self):
		var sp := UI.spin(1, 20, 1, float(lv), func(v: float) -> void:
			if int(v) != H.eff_int(session, "level", 1):
				H.report(session.set_value("level", int(v))))
		sp.name = "Level"
		sp.custom_minimum_size.x = UI.s(70)
		return UI.hbox([sp, pb], 6)
	var l := UI.label(str(lv), "H3")
	l.name = "Level"
	return UI.hbox([l, pb], 6)


func _xp() -> Control:
	var xp := Store.i(SheetDoc.dig(session.doc, ["sheet", "xp"]), 0)
	var sp := UI.spin(0, 9999999, 1, float(xp), func(v: float) -> void:
		if int(v) != Store.i(SheetDoc.dig(session.doc, ["sheet", "xp"]), 0):
			H.report(session.set_value("sheet.xp", int(v))))
	sp.name = "Xp"
	sp.custom_minimum_size.x = UI.s(96)
	sp.editable = editable()
	var nxt := Store.i(session.derived.get("xp_next", -1), -1)
	if nxt > 0:
		sp.tooltip_text = I18n.t("Next level at %d XP") % nxt
	return sp


# ---------------------------------------------------------------- suggestions (free mode)

func _suggestions(type: String) -> PackedStringArray:
	if _suggest_cache.has(type):
		return _suggest_cache[type]
	var seen := {}
	var names := PackedStringArray()
	for row: Dictionary in Compendium.search("", [type], 2000):
		var n := str(row.get("name", "")).strip_edges()
		if not n.is_empty() and not seen.has(n.to_lower()):
			seen[n.to_lower()] = true
			names.append(n)
	names.sort()
	_suggest_cache[type] = names
	return names


## Forget the cached compendium names (Compendium.changed).
static func forget_suggestions() -> void:
	_suggest_cache.clear()


func _suggest(e: LineEdit, key: String, type: String) -> void:
	var names: Array = Array(_suggestions(type))
	var typed := e.text.strip_edges().to_lower()
	if not typed.is_empty():
		var hits: Array = names.filter(func(n: Variant) -> bool: return str(n).to_lower().contains(typed) and str(n).to_lower() != typed)
		if not hits.is_empty():
			names = hits
	var items: Array = []
	for n: Variant in names.slice(0, 40):
		var value := str(n)
		items.append([value, "", func() -> void:
			if is_instance_valid(e):
				e.text = value
			H.report(session.set_value(key, value))])
	if not items.is_empty():
		UI.context_menu(self, items)

# ---------------------------------------------------------------- portrait / token

## Clickable image well bound to a library asset id in `key`. texts = [caption, tooltip, remove tooltip, picker title].
## crop_from (token art, A3): the portrait key — while `key` is empty the well shows the round crop of that portrait the
## token gets (TokenArt), and "Crop from portrait …" chooses it (token_crop).
func _image_slot(key: String, texts: Array, category: String, w: float, h: float, icon_name: String, crop_from: String = "") -> Control:
	var btn := Button.new()
	btn.name = "Image_" + key
	btn.theme_type_variation = "Flat"
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = UI.sv(w, h)
	btn.clip_contents = true
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.tooltip_text = str(texts[1])
	btn.disabled = not editable()
	var doc := session.doc
	LibHover.attach(btn, func(_at: Vector2) -> Variant: return str(doc.get(key, "")))
	var frame := AppTheme.frame(AppTheme.BG, 8, AppTheme.BORDER, 1, 0, 0)
	btn.add_theme_stylebox_override("normal", frame)
	btn.add_theme_stylebox_override("pressed", frame)
	btn.add_theme_stylebox_override("disabled", frame)
	btn.add_theme_stylebox_override("hover", AppTheme.frame(AppTheme.BG, 8, AppTheme.ACCENT_DIM, 1, 0, 0))
	var placeholder := UI.icon_rect(icon_name, 28, AppTheme.FAINT)
	btn.add_child(UI.full_rect(placeholder))
	var tex := TextureRect.new()
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(UI.full_rect(tex))
	var k := UI.s(2)
	tex.offset_left = k
	tex.offset_top = k
	tex.offset_right = -k
	tex.offset_bottom = -k
	var remove := UI.icon_button("x", str(texts[2]), Callable(), 13)
	var round_view: CropDialog.Round = null
	var crop_btn: Button = null
	if not crop_from.is_empty():
		round_view = CropDialog.round_view(w)
		round_view.name = "TokenCrop"
		btn.add_child(UI.full_rect(round_view))
		crop_btn = UI.icon_button("scan", I18n.t("Crop from portrait …"), func() -> void: crop_token(), 13)
		crop_btn.name = "CropToken"
	var paint := func() -> void:
		if not is_instance_valid(tex):
			return
		var asset := str(doc.get(key, ""))
		tex.texture = null
		placeholder.visible = true
		remove.visible = not asset.is_empty() and editable()
		if round_view != null:
			var from_portrait := asset.is_empty() and not str(doc.get(crop_from, "")).is_empty()
			round_view.visible = from_portrait
			crop_btn.visible = from_portrait and editable()
			if from_portrait:
				placeholder.visible = false
				round_view.show_art(str(doc.get(crop_from, "")), TokenArt.crop_of(doc), MapToken.DISPOSITION_COLORS["friendly"])
		if asset.is_empty():
			return
		var tex_ref: WeakRef = weakref(tex)
		var ph_ref: WeakRef = weakref(placeholder)
		Library.request_thumbnail(asset, func(t: Texture2D) -> void:
			var target := tex_ref.get_ref() as TextureRect
			if t != null and target != null and str(doc.get(key, "")) == asset:
				target.texture = t
				var ph := ph_ref.get_ref() as Control
				if ph != null:
					ph.visible = false, 256)
	var assign := func(asset: String) -> void:
		H.report(session.set_value(key, asset))
		session.flush()
	var on_session := session
	var chosen := func(item: Dictionary) -> void:
		if item.has("id") and session != null and session == on_session and not session.is_closed():
			assign.call(str(item["id"]))
	btn.pressed.connect(func() -> void: AssetPicker.pick(self, {"kind": "image", "category": category}, chosen, str(texts[3])))
	AssetPicker.drop_on(btn, {"kind": "image", "category": category}, chosen)
	btn.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT and editable() and not str(doc.get(key, "")).is_empty():
			assign.call(""))
	remove.pressed.connect(func() -> void: assign.call(""))
	_thumbs.append(paint)
	paint.call()
	var caption := UI.hbox([UI.label(str(texts[0]), "Small"), UI.spacer(), remove], 2)
	if crop_btn != null:
		caption.add_child(crop_btn)
		caption.move_child(crop_btn, caption.get_child_count() - 2)
	caption.custom_minimum_size.y = UI.s(24)
	return UI.vbox([btn, caption], 2)


## Token art (A3): "Crop from portrait …" — the crop dialog for the character's portrait; saves token_crop (a state key),
## so tokens of the character show that round crop while it has no token picture.
func crop_token() -> void:
	if session == null or session.is_closed() or not editable():
		return
	var portrait := str(session.doc.get("portrait_asset", ""))
	if portrait.is_empty():
		return
	var cur: Variant = session.doc.get("token_crop", {})
	CropDialog.open(self, portrait, cur if cur is Dictionary else {}, func(c: Dictionary) -> void:
		if session != null and not session.is_closed():
			H.report(session.set_value("token_crop", c))
			session.flush(), MapToken.DISPOSITION_COLORS["friendly"])
