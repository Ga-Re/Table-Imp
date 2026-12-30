class_name CompArtBar
extends HFlowContainer
## The picture(s) of a compendium entry (Compendium view, left of the entry; above its text when the pane is narrow):
## one picture, monsters a portrait and – in an area of its own – a token picture. A picture takes the shape of its
## file (within ASPECT_MIN … ASPECT_MAX, beyond that it is cut), has round corners and no frame. A click enlarges it;
## under the pointer it shows change, remove, "Reset to global" and where the picture comes from (global / this world,
## this entry / every entry of the name). A field without a picture is no empty box but an "Add …" button in
## `add_row`, which the view puts below the entry's subtitle. Pictures may be animated (AnimThumb plays them). Every
## write goes through CompArt; the bar follows CompArt.hub().changed.
## Conditions (source entries and the pseudo rows "cond:<key>") show their Compendium picture here too; it is kept in
## the condition catalogue (Conditions.picture_of / ConditionStore, global or the world), the same for every source and
## language of the condition, so there is no "this entry / every entry of the name" question.
## Own enemies (rows "lib:<item id>", CompEnemies) show portrait and token picture of their stat block (EnemyDB.set_field:
## one set for every world, no name question). Monsters (both kinds) also offer "Remove background …" on each picture and,
## without a token picture, the token as a round crop of the portrait ("Area_crop"; a click or the scissors on the portrait
## choose the part: crop_token()).
##
##   bar.show_entry(entry_id, target)     target "" = global, else a world id; entry "" = nothing
##   bar.has_pictures() -> bool           is there anything to show (else the bar is empty: only add_row)
##   bar.assign(field, asset_id, scope)   scope "" = ask when the name has twins, "id" | "name" = no question
##   bar.enlarge(field)                   the picture in a window of its own
##   bar.drop_file(path) -> bool          import a picture file into the Library and assign it (main field)
##
## Entries whose name occurs in several sources ask once per assignment: only this entry, or every entry of the name.

## Picker chips: [English label, library filter].
const PICK_CHIPS := [["Portraits", {"kind": "image", "category": "portrait"}], ["Tokens", {"kind": "image", "category": "token"}],
	["Effects", {"kind": "image", "category": "effect"}], ["Other pictures", {"kind": "image", "category": ["other", "object", ""]}]]
## field -> [English label, picker chip, library category of a dropped file]
const MONSTER_FIELDS := [["portrait_asset", "Portrait", 0, "portrait"], ["token_asset", "Token picture", 1, "token"]]
## Width of a picture and of a token picture; the height follows the picture's shape.
const PIC_PX := 200.0
const TOKEN_PX := 112.0
## Width / height a picture may have before it is cut (tall … wide).
const ASPECT_MIN := 0.62
const ASPECT_MAX := 1.8
const ADD_LABELS := {"asset_id": "Add picture", "picture": "Add picture", "portrait_asset": "Add portrait", "token_asset": "Add token picture"}

## The pictures changed their size or there are pictures now / none any more (the view lays the entry out again).
signal layout_changed

var entry_id := ""
var target := ""
## Controls by name (tests): "Area_<field>" (shown when the field has a picture), "Well_<field>" (the picture),
## "Choose_<field>" (the picture's button: enlarge), "Change_<field>", "Remove_<field>", "Add_<field>" (in add_row),
## "Origin" (where the picture comes from; "Origin_<field>" per picture), "Reset".
var ctl: Dictionary = {}
## "Add picture" buttons of the fields without a picture. The view places it (below the subtitle).
var add_row: HFlowContainer

## The last answer to "only this entry / every entry of this name" (offered first the next time).
static var last_scope := "id"

var _row: Dictionary = {}
var _enemy := ""                       # the shown own enemy's ref ("" = a compendium entry or a condition)
var _built_monster := false            # the wells were built for a monster (portrait + token picture)
var _cond_key := ""                    # the shown entry is this condition ("" = a CompArt entry)
var _hot: Array[Callable] = []         # per picture: show its controls while the pointer is over it


func _init() -> void:
	add_theme_constant_override("h_separation", UI.s(14))
	add_theme_constant_override("v_separation", UI.s(12))
	visible = false
	add_row = UI.flow([], 6)
	add_row.name = "ArtAdd"
	add_row.visible = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(add_row) and add_row.get_parent() == null:
		add_row.free()


func _enter_tree() -> void:
	if not CompArt.hub().changed.is_connected(_on_art_changed):
		CompArt.hub().changed.connect(_on_art_changed)
	if not ConditionStore.changed.is_connected(_on_conditions_changed):
		ConditionStore.changed.connect(_on_conditions_changed)
	if not Library.item_changed.is_connected(_on_item_changed):
		Library.item_changed.connect(_on_item_changed)


func _exit_tree() -> void:
	if Library.item_changed.is_connected(_on_item_changed):
		Library.item_changed.disconnect(_on_item_changed)
	if CompArt.hub().changed.is_connected(_on_art_changed):
		CompArt.hub().changed.disconnect(_on_art_changed)
	if ConditionStore.changed.is_connected(_on_conditions_changed):
		ConditionStore.changed.disconnect(_on_conditions_changed)


func _on_conditions_changed(_wid: String) -> void:
	if not _cond_key.is_empty():
		_sync()


func _on_art_changed(id: String) -> void:
	if not entry_id.is_empty() and _enemy.is_empty() and (id.is_empty() or id == entry_id):
		_sync()


func _on_item_changed(id: String) -> void:
	if not _enemy.is_empty() and _enemy == CompEnemies.PREFIX + id:
		_sync()


## The world argument of CompArt lookups for the target.
func world() -> String:
	return "-" if target.is_empty() else target


func fields() -> Array:
	if str(_row.get("type", "")) == "monster":
		return MONSTER_FIELDS
	if not _cond_key.is_empty():
		return [["picture", "Picture", 3, "other"]]
	return [["asset_id", "Picture", _chip_for(str(_row.get("type", ""))), _category_for(str(_row.get("type", "")))]]


static func _chip_for(type: String) -> int:
	return 2 if type == "spell" else 3


static func _category_for(type: String) -> String:
	if type == "spell":
		return "effect"
	return "object" if type in ["item", "magic_item"] else "other"


func show_entry(id: String, p_target := "") -> void:
	var row := Compendium.get_row(id) if not id.is_empty() and not CompConditions.is_pseudo(id) else {}
	_enemy = id if CompEnemies.is_ref(id) else ""
	if not _enemy.is_empty():
		row = CompEnemies.row(id)
		p_target = ""                     # an own enemy's pictures are the same in every world
	target = p_target if p_target.is_empty() or not Wiki.get_world(p_target).is_empty() else ""
	_cond_key = CompConditions.key_of(id) if not id.is_empty() and (CompConditions.is_pseudo(id) or str(row.get("type", "")) == "condition") else ""
	if not _cond_key.is_empty() and row.is_empty():
		row = {"id": id, "type": "condition", "name": Conditions.label(_cond_key, world())}
	if row.is_empty() or (str(row.get("type", "")) == "condition" and _cond_key.is_empty()):
		entry_id = ""
		_row = {}
		_cond_key = ""
		_enemy = ""
		visible = false
		add_row.visible = false
		layout_changed.emit()
		return
	var rebuild := ctl.is_empty() or _built_monster != (str(row["type"]) == "monster") or ctl.has("Well_picture") != (not _cond_key.is_empty())
	entry_id = id
	_row = row
	visible = true
	if rebuild:
		_build()
	_sync()


func has_pictures() -> bool:
	for f: Array in fields() if not entry_id.is_empty() else []:
		var area := ctl.get("Area_" + str(f[0])) as Control
		if area != null and area.visible:
			return true
	return false


static func _box(bg: Color, radius: float, pad := 0.0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(UI.s(radius))
	sb.set_content_margin_all(UI.s(pad))
	return sb


func _build() -> void:
	UI.clear(self)
	UI.clear(add_row)
	ctl.clear()
	_hot.clear()
	_built_monster = str(_row.get("type", "")) == "monster"
	var drop_tip := I18n.t("A picture from the Library; animated ones (GIF, WebP, APNG) play. You can also drop a picture file here.")
	var reset_btn := UI.icon_button("rotate-ccw", I18n.t("Reset to global") + "\n" + I18n.t("Drop this world's own pictures of the entry"), func() -> void: reset(), 15)
	reset_btn.name = "Reset"
	reset_btn.mouse_exited.connect(_rehot)
	ctl["Reset"] = reset_btn
	for f: Array in fields():
		var field := str(f[0])
		var px := _width_of(field)
		# the picture, cut to round corners; nothing behind it (a see-through picture shows the entry's card)
		var well := AnimThumb.new()
		well.name = "Well_" + field
		well.side = 512
		well.cover = true
		well.texture_ready.connect(func() -> void: _fit(field))
		ctl["Well_" + field] = well
		SoftEdge.round_off(well, UI.s(8))
		var clip := Control.new()
		clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		clip.add_child(UI.full_rect(well))
		var choose := Button.new()
		choose.name = "Choose_" + field
		choose.flat = true
		for st: String in ["normal", "hover", "pressed", "disabled"]:
			choose.add_theme_stylebox_override(st, StyleBoxEmpty.new())
		choose.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		choose.tooltip_text = I18n.t("Click to enlarge")
		choose.custom_minimum_size = UI.sv(px, px)
		choose.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		choose.set_meta("thumb", well)
		choose.add_child(UI.full_rect(clip))
		choose.pressed.connect(func() -> void: enlarge(field))
		var take := func(files: PackedStringArray) -> bool: return Array(files).any(func(p: String) -> bool: return drop_file(p, field))
		FileDrop.on(choose, take)
		ctl["Choose_" + field] = choose
		# under the pointer: change / remove (/ reset) top right, where the picture comes from along the bottom
		var change := UI.icon_button("pencil", I18n.t("Change picture"), func() -> void: _choose(field), 15)
		change.name = "Change_" + field
		ctl["Change_" + field] = change
		var remove := UI.icon_button("x", I18n.t("Remove picture"), func() -> void: remove_picture(field), 15)
		remove.name = "Remove_" + field
		ctl["Remove_" + field] = remove
		var tools := UI.hbox([change, remove], 0)
		ctl["Tools_" + field] = tools
		if _built_monster:
			# bestiary merge: "Remove background …" of the picture, the portrait's crop for the token
			var blend := BlendDialog.follow_button(self, func() -> String: return (ctl["Well_" + field] as AnimThumb).asset, remove, 15)
			ctl["Blend_" + field] = blend
			tools.add_child(blend)
			if field == "portrait_asset":
				var crop := UI.icon_button("scissors", I18n.t("Crop token from portrait …"), func() -> void: crop_token(), 15)
				crop.name = "Crop"
				crop.visible = false
				ctl["Crop"] = crop
				tools.add_child(crop)
		if reset_btn.get_parent() == null:
			tools.add_child(reset_btn)
		var tools_bg := PanelContainer.new()
		tools_bg.add_theme_stylebox_override("panel", _box(Color(0.06, 0.07, 0.09, 0.82), 6, 2))
		tools_bg.add_child(tools)
		tools_bg.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, UI.s(6))
		tools_bg.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		var origin := UI.label("", "Small")
		origin.name = "Origin"
		origin.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		origin.add_theme_color_override("font_color", Color(1, 1, 1, 0.92))
		origin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ctl["Origin_" + field] = origin
		if not ctl.has("Origin"):
			ctl["Origin"] = origin
		var origin_bg := PanelContainer.new()
		origin_bg.add_theme_stylebox_override("panel", _box(Color(0.06, 0.07, 0.09, 0.82), 6, 5))
		origin_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		origin_bg.add_child(origin)
		# along the bottom, over the whole width (its height follows the text and grows upwards)
		origin_bg.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		origin_bg.offset_left = UI.s(6)
		origin_bg.offset_right = -UI.s(6)
		origin_bg.offset_bottom = -UI.s(6)
		origin_bg.offset_top = -UI.s(6)
		origin_bg.grow_vertical = Control.GROW_DIRECTION_BEGIN
		origin_bg.visible = field != "token_asset"          # the token picture is too small for the line; the portrait has it
		var over := UI.full_rect(Control.new())
		over.name = "Over"
		over.mouse_filter = Control.MOUSE_FILTER_IGNORE
		over.visible = false
		over.add_child(tools_bg)
		over.add_child(origin_bg)
		choose.add_child(over)
		var hot := func() -> void:
			over.visible = choose.is_visible_in_tree() and choose.get_global_rect().has_point(choose.get_global_mouse_position())
			if over.visible:
				tools_bg.reset_size()
				# only the height: reset_size() would squeeze the wrapping line to one letter per row. A wrapping label
				# measures its height at the width it has, so it gets the strip's width first (right after a new
				# picture nothing is laid out yet), and the strip never covers more than half the picture.
				var strip_w := maxf(choose.size.x, choose.custom_minimum_size.x) - 2.0 * UI.s(6)
				origin.size.x = maxf(1.0, strip_w - origin_bg.get_theme_stylebox("panel").get_minimum_size().x)
				origin.update_minimum_size()
				var strip_h := minf(origin_bg.get_combined_minimum_size().y, maxf(choose.size.y, choose.custom_minimum_size.y) * 0.5)
				origin_bg.offset_top = origin_bg.offset_bottom - strip_h
		_hot.append(hot)
		choose.resized.connect(hot)            # once it is laid out the strip is measured again
		choose.mouse_entered.connect(hot)
		choose.mouse_exited.connect(hot)
		change.mouse_exited.connect(hot)
		remove.mouse_exited.connect(hot)
		for k: String in ["Blend_" + field, "Crop"]:
			if ctl.has(k) and (ctl[k] as Node).get_parent() == tools:
				(ctl[k] as Button).mouse_exited.connect(hot)
		var area := UI.vbox([], 4)
		area.name = "Area_" + field
		area.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		area.visible = false
		if field == "token_asset":
			var cap := UI.label(I18n.t("Token picture"), "Small")          # its own area, named
			cap.add_theme_color_override("font_color", AppTheme.MUTED)
			area.add_child(cap)
		area.add_child(choose)
		ctl["Area_" + field] = area
		add_child(area)
		var add := UI.button(I18n.t(str(ADD_LABELS.get(field, "Add picture"))), "image-plus", func() -> void: _choose(field), "Flat", drop_tip)
		add.name = "Add_" + field
		FileDrop.on(add, take)
		ctl["Add_" + field] = add
		add_row.add_child(add)
	if _built_monster:
		_build_crop_area()


## A monster without a token picture: its tokens show a round crop of the portrait. Shown in the token's place; a click
## chooses the part (crop_token()).
func _build_crop_area() -> void:
	var round := CropDialog.round_view(TOKEN_PX * 0.75)
	round.name = "CropPreview"
	var btn := Button.new()
	btn.name = "Choose_crop"
	btn.flat = true
	for st: String in ["normal", "hover", "pressed", "disabled", "focus"]:
		btn.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.tooltip_text = I18n.t("Token: a crop of the portrait. Click to choose the part.")
	btn.custom_minimum_size = round.custom_minimum_size
	btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	btn.add_child(UI.full_rect(round))
	btn.pressed.connect(func() -> void: crop_token())
	var cap := UI.label(I18n.t("Token"), "Small")
	cap.add_theme_color_override("font_color", AppTheme.MUTED)
	var area := UI.vbox([cap, btn], 4)
	area.name = "Area_crop"
	area.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	area.visible = false
	ctl["Area_crop"] = area
	ctl["CropPreview"] = round
	ctl["Choose_crop"] = btn
	add_child(area)


func _width_of(field: String) -> float:
	return TOKEN_PX if field == "token_asset" else PIC_PX


## The pointer left a control of a picture: is it still over the picture?
func _rehot() -> void:
	for h: Callable in _hot:
		h.call()


## Give the picture of `field` the shape of its file (the Library knows the size before the picture is loaded).
func _fit(field: String) -> void:
	var well := ctl.get("Well_" + field) as AnimThumb
	var choose := ctl.get("Choose_" + field) as Button
	if well == null or choose == null:
		return
	var w := 0.0
	var h := 0.0
	if not well.asset.is_empty() and Library.has_item(well.asset):
		var it := Library.get_item(well.asset)
		var meta: Dictionary = it["meta"] if it.get("meta") is Dictionary else {}
		w = float(meta.get("w", 0))
		h = float(meta.get("h", 0))
	var tex := well.current_texture()
	if (w <= 0.0 or h <= 0.0) and tex != null:
		w = tex.get_width()
		h = tex.get_height()
	var aspect := clampf(w / h, ASPECT_MIN, ASPECT_MAX) if w > 0.0 and h > 0.0 else 1.0
	var px := _width_of(field)
	var want := UI.sv(px, roundf(px / aspect))
	if choose.custom_minimum_size != want:
		choose.custom_minimum_size = want
		layout_changed.emit()


## One field: its picture (or its "Add" button), and whether the target itself stores it (only then it can be removed).
## A field nobody assigned a picture to shows the one of the picture style, or its placeholder (a token: only a real one).
func _show_field(field: String, aid: String, own_has: bool, origin: String) -> void:
	var from_style := aid.is_empty()
	if from_style:
		aid = _style_picture(field)
		if not aid.is_empty():
			var name := ArtPacks.title(aid.trim_prefix(ArtPacks.PREFIX).get_slice("/", 0))
			origin = I18n.t("Placeholder · picture style “%s”" if ArtPacks.is_placeholder(aid) else "From the picture style “%s”") % name
	(ctl["Well_" + field] as AnimThumb).show_asset(aid)
	(ctl["Area_" + field] as Control).visible = not aid.is_empty()
	(ctl["Add_" + field] as Control).visible = from_style
	(ctl["Origin_" + field] as Label).text = origin
	var rm := ctl["Remove_" + field] as Button
	rm.visible = not from_style
	(ctl["Change_" + field] as Button).tooltip_text = I18n.t("Choose a picture of your own") if from_style else I18n.t("Change picture")
	if ctl.has("Blend_" + field):
		(ctl["Blend_" + field] as Control).visible = not from_style
	rm.disabled = not own_has
	rm.tooltip_text = I18n.t("Remove picture") if own_has else I18n.t("This picture comes from the global set. Switch to “Global” to remove it.")
	_fit(field)


func _style_picture(field: String) -> String:
	var style := ArtPacks.style_of("compendium", world())
	if not _cond_key.is_empty():
		return Conditions.shown_picture(_cond_key, world())
	if field == "portrait_asset":
		# a token picture of its own already shows the monster: no placeholder beside it
		var art := token_art()
		return ArtPacks.of_row(_row, "", not str(art["token_asset"]).is_empty(), style)
	return ArtPacks.of_row(_row, field, false, style)


## After every field is set: the "Add" row, "Reset" on the first picture shown, and the view lays out again.
func _synced() -> void:
	var adds := false
	var home: Control = null
	for f: Array in fields():
		adds = adds or (ctl["Add_" + str(f[0])] as Control).visible
		if home == null and (ctl["Area_" + str(f[0])] as Control).visible:
			home = ctl["Tools_" + str(f[0])]
	add_row.visible = adds
	var reset_btn := ctl["Reset"] as Button
	if home != null and reset_btn.get_parent() != home:
		reset_btn.get_parent().remove_child(reset_btn)
		home.add_child(reset_btn)
	_rehot()
	layout_changed.emit()


func _sync() -> void:
	if entry_id.is_empty() or ctl.is_empty():
		return
	if not _cond_key.is_empty():
		_sync_condition()
		return
	if not _enemy.is_empty():
		_sync_enemy()
		return
	var art := CompArt.art(entry_id, world())
	var mine := CompArt.own(entry_id, target)
	var origin := origin_text(art)
	for f: Array in fields():
		var field := str(f[0])
		# only what the target itself stores can be removed here (a world cannot hide a global picture)
		_show_field(field, str(art.get(field, "")), not str((mine["art"] as Dictionary).get(field, "")).is_empty(), origin)
	(ctl["Reset"] as Button).visible = not target.is_empty() and not str(mine["by"]).is_empty()
	_sync_crop(str(art["portrait_asset"]), str(art["token_asset"]), art["token_crop"])
	_synced()


## An own enemy: the pictures of its stat block (one set for every world: always removable here, never reset).
func _sync_enemy() -> void:
	var rec := EnemyDB.record(_enemy)
	if rec.is_empty():
		return
	var pic := str(rec["portrait_asset"]) if not str(rec["portrait_asset"]).is_empty() else str(rec["token_asset"])
	var origin := I18n.t("No picture yet. Choose one or drop a picture file here.") if pic.is_empty() \
		else "%s · %s" % [I18n.t("Global (every world)"), I18n.t("this entry")]
	for f: Array in fields():
		_show_field(str(f[0]), str(rec.get(str(f[0]), "")), true, origin)
	(ctl["Reset"] as Button).visible = false
	_sync_crop(str(rec["portrait_asset"]), str(rec["token_asset"]), rec.get("token_crop", {}))
	_synced()


## The token as a crop of the portrait: shown (and the portrait's scissors) when there is a portrait but no token picture.
func _sync_crop(portrait: String, token: String, crop: Variant) -> void:
	var area := ctl.get("Area_crop") as Control
	if area == null:
		return
	var on := not portrait.is_empty() and token.is_empty()
	area.visible = on
	(ctl["Crop"] as Control).visible = on
	if on:
		(ctl["CropPreview"] as CropDialog.Round).show_art(portrait, TokenArt.normalize_crop(crop if crop is Dictionary else {}), MapToken.DISPOSITION_COLORS["hostile"])


## A condition's Compendium picture: what the target shows, and whether the target itself stores it.
func _sync_condition() -> void:
	var aid := Conditions.picture_of(_cond_key, world())
	var own := _cond_own()
	var origin := I18n.t("No picture yet. Choose one or drop a picture file here.")
	if not aid.is_empty():
		origin = I18n.t("Only in this world") if not target.is_empty() and own else I18n.t("Global (every world)")
	_show_field("picture", aid, own, origin)
	(ctl["Reset"] as Button).visible = false        # the condition's "Reset to global" is in its effect settings below
	_synced()


## The picture of `field` in a window of its own, as large as the window allows.
func enlarge(field: String) -> void:
	var well := ctl.get("Well_" + field) as AnimThumb
	if well == null or well.asset.is_empty() or not Library.has_item(well.asset) or not is_inside_tree():
		return
	var aid := well.asset
	var room := Vector2(get_window().size) * 0.72
	var shape := Vector2(1, 1)
	var meta: Dictionary = Library.get_item(aid).get("meta", {})
	if float(meta.get("w", 0)) > 0.0 and float(meta.get("h", 0)) > 0.0:
		shape = Vector2(float(meta["w"]), float(meta["h"]))
	elif well.current_texture() != null:
		shape = well.current_texture().get_size()
	var big: Control
	if Library.is_animated(aid):
		var anim := AnimThumb.new()
		anim.side = 1024
		anim.show_asset(aid)
		big = anim
	else:
		var tr_ := TextureRect.new()
		tr_.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr_.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr_.texture = well.current_texture()             # the small one until the full picture is there
		var ref: WeakRef = weakref(tr_)
		Library.request_texture(aid, func(t: Texture2D) -> void:
			var r := ref.get_ref() as TextureRect
			if r != null and t != null:
				r.texture = t)
		big = tr_
	big.name = "Picture"
	big.custom_minimum_size = (shape * minf(room.x / shape.x, room.y / shape.y)).floor()
	var d := UI.dialog(self, str(_row.get("name", "")), big, Callable(), I18n.t("Close"), 160.0)
	d.name = "ArtBig"


## Does the target itself store the condition's Compendium picture (global: always)?
func _cond_own() -> bool:
	if target.is_empty():
		return true
	var mine := Conditions.picture_of(_cond_key, target)
	return not mine.is_empty() and mine != Conditions.picture_of(_cond_key, "-")


## "No picture yet" / "Global · every entry named “Goblin”" / "Only in this world · this entry".
func origin_text(art: Dictionary) -> String:
	if CompArt.picture_of(art).is_empty():
		return I18n.t("No picture yet. Choose one or drop a picture file here.")
	var where := I18n.t("Only in this world") if str(art["from"]) == "world" else I18n.t("Global (every world)")
	var what := I18n.t("every entry named “%s”") % str(_row.get("name", "")) if str(art["by"]) == "name" else I18n.t("this entry")
	return "%s · %s" % [where, what]

# ================================================================ assigning

func _choose(field: String) -> void:
	var id := entry_id
	var chip := 3
	for f: Array in fields():
		if str(f[0]) == field:
			chip = int(f[2])
	AssetPicker.pick(self, PICK_CHIPS[chip][1], func(it: Dictionary) -> void:
		if is_instance_valid(self) and entry_id == id and it.has("id"):
			assign(field, str(it["id"])), I18n.t("Picture of “%s”") % str(_row.get("name", "")), {"chips": PICK_CHIPS, "chip": chip})


## Assign a picture. scope "" asks when other active entries share the name ("id" = only this entry, "name" = all).
func assign(field: String, asset_id: String, scope := "") -> void:
	if entry_id.is_empty() or asset_id.is_empty():
		return
	if not _cond_key.is_empty():
		ConditionStore.set_def(target, _cond_key, {"picture": {"asset_id": asset_id}})
		return
	if not _enemy.is_empty():
		EnemyDB.set_field(_enemy, field, asset_id)
		_sync()
		return
	if scope.is_empty():
		var n := CompArt.twins(entry_id)
		if n > 0:
			_ask_scope(field, asset_id, n)
			return
		scope = "id"
	CompArt.set_art(entry_id, {field: asset_id}, target, scope == "name")


func _ask_scope(field: String, asset_id: String, others: int) -> void:
	var id := entry_id
	var group := ButtonGroup.new()
	var one := CheckBox.new()
	one.name = "OnlyThis"
	one.text = I18n.t("Only this entry")
	one.button_group = group
	one.button_pressed = last_scope != "name"
	var all := CheckBox.new()
	all.name = "AllNamed"
	all.text = I18n.t("Every entry named “%s” (%d in your sources)") % [str(_row.get("name", "")), others + 1]
	all.button_group = group
	all.button_pressed = last_scope == "name"
	all.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var hint := UI.muted(I18n.t("The same entry exists in several sources or languages. A picture for the name applies to all of them, also to sources you add later."), true)
	hint.custom_minimum_size.x = UI.s(420)
	var d := UI.dialog(self, I18n.t("Where does the picture apply?"), UI.vbox([hint, one, all], 8), func() -> void:
		last_scope = "name" if all.button_pressed else "id"
		if is_instance_valid(self) and entry_id == id:
			assign(field, asset_id, last_scope), I18n.t("Assign"), 460.0)
	d.name = "ArtScope"


## Remove the picture of `field` where the target stores it.
func remove_picture(field: String) -> void:
	if entry_id.is_empty():
		return
	if not _cond_key.is_empty():
		if _cond_own() and not Conditions.picture_of(_cond_key, world()).is_empty():
			# a world falls back to the global picture (it cannot hide it, as with every other entry)
			var back := "" if target.is_empty() else Conditions.picture_of(_cond_key, "-")
			ConditionStore.set_def(target, _cond_key, {"picture": {"asset_id": back}})
		return
	if not _enemy.is_empty():
		EnemyDB.set_field(_enemy, field, "")
		_sync()
		return
	var mine := CompArt.own(entry_id, target)
	if str((mine["art"] as Dictionary).get(field, "")).is_empty():
		return
	CompArt.set_art(entry_id, {field: ""}, target, str(mine["by"]) == "name")


## A world target forgets its own pictures of the entry (id and name record).
func reset() -> void:
	if not entry_id.is_empty() and not target.is_empty() and _enemy.is_empty():
		CompArt.clear(entry_id, target, true)

# ================================================================ token crop (monsters)

## The pictures a monster's token comes from: {portrait_asset, token_asset, token_crop} as they apply here.
func token_art() -> Dictionary:
	if not _enemy.is_empty():
		var rec := EnemyDB.record(_enemy)
		return {"portrait_asset": str(rec.get("portrait_asset", "")), "token_asset": str(rec.get("token_asset", "")),
			"token_crop": rec.get("token_crop", {}) if rec.get("token_crop") is Dictionary else {}}
	var a := CompArt.art(entry_id, world())
	return {"portrait_asset": str(a["portrait_asset"]), "token_asset": str(a["token_asset"]), "token_crop": a["token_crop"]}


## "Crop token from portrait …": the crop dialog for the portrait; placed tokens of the monster follow.
func crop_token() -> void:
	if entry_id.is_empty() or str(_row.get("type", "")) != "monster":
		return
	var a := token_art()
	if str(a["portrait_asset"]).is_empty():
		return
	var id := entry_id
	CropDialog.open(self, str(a["portrait_asset"]), a["token_crop"], func(c: Dictionary) -> void:
		if is_instance_valid(self) and entry_id == id:
			save_crop(c), MapToken.DISPOSITION_COLORS["hostile"])


## Store the token crop {x, y, zoom} with the portrait it belongs to: the own enemy's stat block, else the CompArt record
## that gives the portrait (this world's or the global one, by id or for every entry of the name), else the old overlay.
func save_crop(c: Dictionary) -> void:
	if entry_id.is_empty():
		return
	if not _enemy.is_empty():
		EnemyDB.set_field(_enemy, "token_crop", c)
		_sync()
		return
	var layers: Array = [target] if not target.is_empty() else []
	layers.append("")
	for layer: String in layers:
		var data := CompArt.global_data() if layer.is_empty() else CompArt.world_data(layer)
		for by: String in ["id", "name"]:
			var rec: Variant = (data["ids"] as Dictionary).get(entry_id) if by == "id" else (data["names"] as Dictionary).get(CompArt.name_key(_row))
			if rec is Dictionary and not str((rec as Dictionary).get("portrait_asset", "")).is_empty():
				CompArt.set_art(entry_id, {"token_crop": c}, layer, by == "name")
				return
	EnemyDB.set_field("cmp:" + entry_id, "token_crop", c)     # a portrait of the bestiary's old overlay file


## Import a dropped picture file into the Library and assign it to the main field. False = not a picture.
func drop_file(path: String, field := "") -> bool:
	if entry_id.is_empty() or not LibImport.IMAGE_EXTS.has(path.get_extension().to_lower()):
		return false
	var f: Array = fields()[0]
	for x: Array in fields():
		if str(x[0]) == field:
			f = x
	var it := Library.import_file(path, {"category": str(f[3])})
	if it.is_empty() or str(it.get("kind", "")) != "image":
		return false
	assign(str(f[0]), str(it["id"]))
	return true
