class_name ConditionsPanel
extends HBoxContainer
## The condition manager (token art B2). Left: the target (global = every world, or one world) and every condition of
## it – rule conditions first, then own ones – each row with its picture (animated), name, what it puts on tokens and
## who sees it; "+ Own condition". Right: the chosen condition's effect on tokens – a live preview (ConditionPreview: light
## / dark ground, GM / players' view) that stays in place, and next to it (below it when the detail is narrow) cards:
## "Name and rules" (own ones: name, "Counts as"), "Effect" (a picture over the token or as an aura below it),
## "Symbol at the edge" (a picture of its own, or the Compendium picture) – each a picture tile (a click chooses the
## picture), "Remove background …" / "Remove picture" in the card's head and, once there is a picture, size and
## opacity (slider + number) – and "Visibility" (everyone / GM only, "Hide from menus"). "Reset to global" stands in the
## head and only when the target changed the condition; "Delete" (own ones) at the end. The Compendium picture of a
## condition is set in the entry's pictures (CompArtBar), not here.
##
## Lives in the Compendium (type "Conditions": the entry of a condition shows its detail, `embedded`); also opened as a
## dialog from the world page ("Conditions of this world") and Play's condition menus ("Manage conditions …", the
## running world).
##
##   ConditionsPanel.open(owner, target := "", key := "") -> AcceptDialog
##   ConditionsPanel.new().setup(target, key)          the content alone (library view, tests)
##   ConditionsPanel.manage_button(owner, before := Callable()) -> Button   for Play's condition menus
##
## target "" = global, else a world id. Every edit goes through ConditionStore (set_def / add_custom / remove_custom /
## reset_def); slider drags and typing are written a moment after the last change (flush() writes at once).

const LIST_W := 236.0
const ROW_PX := 26.0
const COMMIT_DELAY := 0.35
## Picker chips: [English label, library filter].
const PICK_CHIPS := [["Effects", {"kind": "image", "category": "effect"}], ["Tokens", {"kind": "image", "category": "token"}],
	["Other pictures", {"kind": "image", "category": ["other", "object", "portrait", ""]}]]
## Where the effect lies: [English label, placement]
const PLACE_ITEMS := [["Over the token", "over"], ["Aura below", "under"]]
const PLACE_ICONS := {"over": "layers", "under": "circle-dot", "badge": "tag"}
## Side of a picture tile.
const TILE_PX := 76.0
## Control name prefix of a slot's controls ("Size" / "BadgeSize" …).
const SLOT_PREFIX := {"art": "", "badge": "Badge"}

var target := ""
var selected := ""
## Embedded (Compendium entry): no target menu, no list, no scroll and no head of its own – the host shows the name, picks
## the target (set_target) and the condition (select), and scrolls.
var embedded := false

var _target_opt: OptionButton
var _targets_shown: Array = []         # the target menu's items as filled (refresh_targets compares)
var _list: VBoxContainer
var _rows: Dictionary = {}             # key -> Button
var _group := ButtonGroup.new()
var _detail: VBoxContainer
var _detail_key := ""
var _detail_custom := false
var _pending: Dictionary = {}          # patch not written yet (for _pending_key)
var _pending_key := ""
var _split: Split                      # preview | cards (above each other when the detail is narrow)
## Where the preview stands instead of left of the cards (the Compendium entry puts it below the entry's picture, where
## it stays while the cards scroll). null = in the panel. Set with set_preview_host().
var preview_host: Control
var _timer: Timer
var preview: ConditionPreview
## Detail controls by name (sync without rebuilding; tests).
var ctl: Dictionary = {}


## Two children side by side – the first as wide as it needs, the second with the rest – or, when the width is not
## enough for both, above each other. Its smallest width is that of the wider child, so it never keeps its parent wide.
class Split extends Container:
	signal flipped
	var sep := 16
	var vertical := false

	func _kids() -> Array:
		var out: Array = []
		for c: Node in get_children():
			if c is Control and (c as Control).visible and not (c as Control).top_level:
				out.append(c)
		return out

	func _get_minimum_size() -> Vector2:
		var w := 0.0
		var h := 0.0
		var kids := _kids()
		for c: Control in kids:
			var m := c.get_combined_minimum_size()
			w = maxf(w, m.x)
			h = h + m.y if vertical else maxf(h, m.y)
		if vertical:
			h += sep * maxi(0, kids.size() - 1)
		return Vector2(w, h)

	func _notification(what: int) -> void:
		if what != NOTIFICATION_SORT_CHILDREN:
			return
		var kids := _kids()
		var need := float(sep * maxi(0, kids.size() - 1))
		for c: Control in kids:
			need += c.get_combined_minimum_size().x
		var v := size.x < need
		if v != vertical:
			vertical = v
			update_minimum_size()
			flipped.emit.call_deferred()
		var at := 0.0
		for i in kids.size():
			var c: Control = kids[i]
			var m := c.get_combined_minimum_size()
			var last := i == kids.size() - 1
			if vertical:
				var h := maxf(m.y, size.y - at) if last else m.y
				fit_child_in_rect(c, Rect2(0, at, size.x if last else m.x, h))
				at += h + sep
			else:
				var w := maxf(m.x, size.x - at) if last else m.x
				fit_child_in_rect(c, Rect2(at, 0, w, size.y if last else m.y))
				at += w + sep


# ================================================================ entry points

## The manager in a dialog. target "" = global, else a world id; key = the condition shown first.
static func open(owner: Node, p_target := "", key := "") -> AcceptDialog:
	var content := ConditionsPanel.new()
	content.setup(p_target, key)
	content.custom_minimum_size = UI.sv(960, 560)
	var d := UI.dialog(owner, I18n.t("Conditions"), content, Callable(), I18n.t("Close"), 1000.0, 0.0)
	d.visibility_changed.connect(func() -> void:
		if is_instance_valid(content):
			content.flush())
	return d


## "Manage conditions …" at the end of a condition menu (Play): opens the manager for the running world (else global).
## before: called first (a popup menu closes itself).
static func manage_button(owner: Node, before: Callable = Callable()) -> Button:
	var b := UI.button(I18n.t("Manage conditions …"), "settings", Callable(), "Flat", I18n.t("Pictures, own conditions, who sees what"))
	b.name = "ManageConditions"
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(func() -> void:
		var host: Node = owner if is_instance_valid(owner) else null
		if before.is_valid():
			before.call()
		ConditionsPanel.open(host, Conditions.active_world))
	return b

# ================================================================ build

func setup(p_target := "", key := "") -> ConditionsPanel:
	target = p_target if p_target.is_empty() or not Wiki.get_world(p_target).is_empty() else ""
	add_theme_constant_override("separation", UI.s(12))
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	# ---- left: target + list
	_target_opt = UI.option([], "", func(v: Variant) -> void: set_target(str(v)))
	_target_opt.name = "Target"
	_target_opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED   # world names are user data
	_target_opt.clip_text = true
	_target_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fill_targets()
	_list = UI.vbox([], 2)
	_list.name = "List"
	var list_scroll := UI.scroll(_list)
	list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var add := UI.button(I18n.t("+ Own condition"), "", func() -> void: _ask_new(), "", I18n.t("A condition of your own (Burning, Blessed …)"))
	add.name = "AddOwn"
	var left := UI.vbox([_target_opt, list_scroll, add], 8)
	left.custom_minimum_size.x = UI.s(LIST_W)
	left.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.visible = not embedded
	add_child(left)
	# ---- right: detail
	_detail = UI.vbox([], 10)
	_detail.name = "Detail"
	_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if embedded:
		size_flags_vertical = Control.SIZE_FILL
		add_child(_detail)
	else:
		_detail.size_flags_vertical = Control.SIZE_EXPAND_FILL     # the cards scroll (_build_detail), the preview stays
		add_child(_detail)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = COMMIT_DELAY
	_timer.timeout.connect(flush)
	add_child(_timer)
	ConditionStore.changed.connect(_on_store_changed)
	App.workspace_changed.connect(_on_workspace_changed)
	_refresh_list()
	select(key if not key.is_empty() or embedded else _first_key())
	return self


func _exit_tree() -> void:
	flush()


## The preview at `host` (null = back into the panel, left of the cards).
func set_preview_host(host: Control) -> void:
	preview_host = host
	_place_preview()


func _place_preview() -> void:
	if preview == null or not is_instance_valid(preview) or _split == null or not is_instance_valid(_split):
		return
	var home: Control = preview_host if preview_host != null and is_instance_valid(preview_host) else _split
	if preview.get_parent() != home:
		if preview.get_parent() != null:
			preview.get_parent().remove_child(preview)
		home.add_child(preview)
		if home == _split:
			_split.move_child(preview, 0)
	# above the cards it is small, with its switches next to it, so the cards stay in sight
	preview.compact = home == _split and _split.vertical


## The preview may stand outside the panel (preview_host): it goes with the detail it belongs to.
func _drop_preview() -> void:
	if preview != null and is_instance_valid(preview) and not _detail.is_ancestor_of(preview):
		if preview.get_parent() != null:
			preview.get_parent().remove_child(preview)
		preview.queue_free()
	preview = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and preview != null and is_instance_valid(preview) and preview.get_parent() != null \
			and not is_ancestor_of(preview):
		preview.queue_free()
	# review fix B: the Library keeps its panel – worlds made or deleted meanwhile show up when it is shown again
	if what == NOTIFICATION_VISIBILITY_CHANGED and _list != null and is_visible_in_tree():
		refresh_targets()


## The target menu again (worlds made or deleted since); a target world that is gone falls back to global (its unwritten
## edits are dropped – they have nowhere to go).
func refresh_targets(force := false) -> void:
	if _target_opt == null:
		return
	var gone := not target.is_empty() and Wiki.get_world(target).is_empty()
	if not gone and not force and _target_items() == _targets_shown:
		return                    # nothing changed: keep the list and the detail as they are
	if gone:
		_drop_pending()
		target = ""
		_detail_key = ""
	_fill_targets()
	_refresh_list()
	select(selected if keys().has(selected) else _first_key())


func _on_workspace_changed() -> void:
	if not is_instance_valid(_list) or is_queued_for_deletion():
		return
	_drop_pending()               # edits of the old workspace never land in the new one
	_detail_key = ""
	refresh_targets(true)


func _drop_pending() -> void:
	_pending = {}
	_pending_key = ""
	if _timer != null:
		_timer.stop()


## The world whose definitions are shown ("-" = global only).
func world() -> String:
	return "-" if target.is_empty() else target


## Keys listed now (rule conditions, then own ones; hidden ones included).
func keys() -> Array:
	var out: Array = []
	for d: Dictionary in Conditions.all(world(), true):
		out.append(str(d["key"]))
	return out


func set_target(t: String) -> void:
	flush()
	target = t if t.is_empty() or not Wiki.get_world(t).is_empty() else ""
	UI.option_select(_target_opt, target)
	var keep := selected
	_refresh_list()
	_detail_key = ""
	select(keep if keys().has(keep) else ("" if embedded else _first_key()))


func select(key: String) -> void:
	if key != selected or key != _detail_key:
		flush()
	selected = key
	for k: String in _rows:
		(_rows[k] as Button).set_pressed_no_signal(k == key)
	_build_detail()


## The current definition of the selected condition, with edits not written yet.
func current_def() -> Dictionary:
	if selected.is_empty():
		return {}
	var d := Conditions.def(selected, world())
	if _pending_key == selected and not _pending.is_empty():
		var c := Conditions.clean_patch(selected, _pending)
		for f: String in c:
			if f in Conditions.PICTURE_FIELDS:
				var pic: Dictionary = (d.get(f, {}) as Dictionary).duplicate() if d.get(f) is Dictionary else {}
				pic.merge(c[f], true)
				d[f] = pic
			else:
				d[f] = c[f]
	return d


# ================================================================ editing

## Change fields of the selected condition (written after COMMIT_DELAY, or now with flush()).
func edit(patch: Dictionary, now := false) -> void:
	if selected.is_empty():
		return
	if _pending_key != selected:
		flush()
		_pending_key = selected
	for f: String in patch:
		if f in Conditions.PICTURE_FIELDS and patch[f] is Dictionary:
			if not (_pending.get(f) is Dictionary):
				_pending[f] = {}
			(_pending[f] as Dictionary).merge(patch[f], true)
		else:
			_pending[f] = patch[f]
	_sync_preview()
	if now or _timer == null or not _timer.is_inside_tree():
		flush()
	else:
		_timer.start()


## Write edits not written yet.
func flush() -> void:
	if _timer != null:
		_timer.stop()
	if _pending.is_empty() or _pending_key.is_empty():
		_pending = {}
		return
	var key := _pending_key
	var patch := _pending
	_pending = {}
	_pending_key = ""
	if target.is_empty() or not Wiki.get_world(target).is_empty():
		ConditionStore.set_def(target, key, patch)


## A new own condition of the target, selected. Returns its key ("" = could not).
func add_own(p_name: String) -> String:
	flush()
	var k := ConditionStore.add_custom(target, p_name)
	if not k.is_empty():
		_refresh_list()
		select(k)
	return k


## Delete the selected own condition (ask = with a confirmation).
func delete_selected(ask := true) -> void:
	var key := selected
	if not can_delete(key):
		return
	var go := func() -> void:
		_pending = {}
		_pending_key = ""
		ConditionStore.remove_custom(target, key)
		_refresh_list()
		select("" if embedded else _first_key())
	if ask:
		UI.confirm(self, I18n.t("Delete condition"), I18n.t("“%s” is deleted. Tokens that have it keep its name until it is switched off.") % Conditions.label(key, world()), go, I18n.t("Delete"))
	else:
		go.call()


## Back to the global definition (world target) or to the defaults (a rule condition, global target).
func reset_selected() -> void:
	if selected.is_empty():
		return
	_pending = {}
	_pending_key = ""
	_timer.stop()
	ConditionStore.reset_def(target, selected)
	_build_detail()


## Can the selected condition be deleted here (an own condition of this target)?
func can_delete(key: String) -> bool:
	var d := Conditions.def(key, world())
	if bool(d.get("builtin", true)) or not Conditions.is_custom(key):
		return false
	return str(d.get("scope", "")) == ("global" if target.is_empty() else "world")


## Has the target its own changes of `key` that a reset would drop?
func can_reset(key: String) -> bool:
	var data := ConditionStore.global_data() if target.is_empty() else ConditionStore.world_data(target)
	if (data.get("defs", {}) as Dictionary).has(key):
		return true
	return false

# ================================================================ list

func _fill_targets() -> void:
	_targets_shown = _target_items()
	UI.option_set_items(_target_opt, _targets_shown, target)


func _target_items() -> Array:
	var items: Array = [[I18n.t("Global (every world)"), ""]]
	for w: Dictionary in Wiki.worlds():
		items.append([I18n.t("World: %s") % str(w["name"]), str(w["id"])])
	return items


func _first_key() -> String:
	var k := keys()
	return str(k[0]) if not k.is_empty() else ""


func _refresh_list() -> void:
	if _list == null:
		return
	UI.clear(_list)
	_rows.clear()
	var own_head := false
	for d: Dictionary in Conditions.all(world(), true):
		var key := str(d["key"])
		if not bool(d["builtin"]) and not own_head:
			own_head = true
			_list.add_child(UI.label(I18n.t("OWN CONDITIONS"), "Small"))
		var b := _row(d)
		_rows[key] = b
		_list.add_child(b)
	if not own_head:
		var hint := UI.muted(I18n.t("No own conditions yet."), true)
		hint.custom_minimum_size.x = UI.s(LIST_W - 20.0)
		_list.add_child(hint)


func _row(d: Dictionary) -> Button:
	var key := str(d["key"])
	var art: Dictionary = d.get("art", {}) if d.get("art") is Dictionary else {}
	var aid := str(art.get("asset_id", ""))
	# the row shows the Compendium picture, else the picture on tokens
	var thumb_id := _asset_of(d, "picture")
	if thumb_id.is_empty():
		thumb_id = Conditions.badge_asset(d)
	if thumb_id.is_empty():
		thumb_id = aid
	var b := Button.new()
	b.name = "Row_" + key.replace(":", "_")
	b.theme_type_variation = "Flat"
	b.toggle_mode = true
	b.button_group = _group
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size.y = UI.s(ROW_PX + 8.0)
	b.set_pressed_no_signal(key == selected)
	b.tooltip_text = str(d["name"])
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.pressed.connect(func() -> void: select(key))
	var thumb := AnimThumb.make(ROW_PX, "image")
	thumb.side = 96
	thumb.name = "Thumb"
	thumb.show_asset(thumb_id)
	var label := UI.label(Conditions.chip_text(str(d["name"])))
	label.name = "Label"
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if bool(d["hidden"]):
		label.add_theme_color_override("font_color", AppTheme.FAINT)
	var parts: Array = [thumb, label]
	var marks: Array = []
	if not aid.is_empty():
		marks.append(["Placement", str(art.get("placement", "over"))])
	if not Conditions.badge_asset(d).is_empty():
		marks.append(["Symbol", "badge"])
	for m: Array in marks:
		var pi := UI.icon_rect(str(PLACE_ICONS.get(str(m[1]), "layers")), 14, AppTheme.MUTED)
		pi.name = str(m[0])
		pi.tooltip_text = _place_label(str(m[1]))
		pi.mouse_filter = Control.MOUSE_FILTER_PASS
		parts.append(pi)
	var who := UI.icon_rect("tv" if bool(d["players"]) else "eye-off", 14, AppTheme.SUCCESS if bool(d["players"]) else AppTheme.FAINT)
	who.name = "Who"
	who.tooltip_text = I18n.t("Players see its picture") if bool(d["players"]) else I18n.t("GM only")
	who.mouse_filter = Control.MOUSE_FILTER_PASS
	parts.append(who)
	var box := UI.hbox(parts, 6)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(UI.margin(box, 0, 6, 4)))
	return b


static func _place_label(place: String) -> String:
	if place == "badge":
		return I18n.t("Symbol at the edge")
	for p: Array in PLACE_ITEMS:
		if str(p[1]) == place:
			return I18n.t(str(p[0]))
	return place

# ================================================================ detail

func _build_detail() -> void:
	if _detail == null:
		return
	var was_dark := preview != null and is_instance_valid(preview) and preview.dark
	var was_players := preview != null and is_instance_valid(preview) and preview.as_players
	_drop_preview()
	UI.clear(_detail)
	ctl.clear()
	_split = null
	_detail_key = selected
	if selected.is_empty():
		_detail.add_child(UI.muted(I18n.t("Choose a condition on the left."), true))
		return
	var d := current_def()
	var builtin := bool(d.get("builtin", true))
	_detail_custom = not builtin
	# ---- head: name, what kind of condition, and – when the target changed it – the way back
	var title := UI.h2(str(d["name"]))
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	ctl["Title"] = title
	var scope := UI.muted(_scope_text(d))
	ctl["Scope"] = scope
	title.visible = not embedded
	var names := UI.vbox([title, scope], 2)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var head := UI.hbox([names], 8)
	if not target.is_empty() or builtin:
		var r := UI.button(I18n.t("Reset to global") if not target.is_empty() else I18n.t("Reset to default"), "rotate-ccw", func() -> void: reset_selected(), "Flat",
			I18n.t("Drop this world's changes of the condition") if not target.is_empty() else I18n.t("Back to the app's defaults"))
		r.name = "Reset"
		r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		ctl["Reset"] = r
		head.add_child(r)
	_detail.add_child(head)
	# ---- left the preview (it stays), right the cards
	preview = ConditionPreview.new()
	preview.name = "Preview"
	preview.dark = was_dark
	preview.as_players = was_players
	preview.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	preview.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var cards := UI.vbox([], 10)
	cards.name = "Cards"
	cards.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not builtin:
		cards.add_child(_rules_card(d))
	cards.add_child(_layer_card("art", "Effect", "An effect picture over the token, or an aura below it."))
	cards.add_child(_layer_card("badge", "Symbol at the edge", "A small symbol at the token's edge."))
	cards.add_child(_visibility_card(d))
	if can_delete(selected):
		var del := UI.button(I18n.t("Delete"), "trash-2", func() -> void: delete_selected(), "Danger")
		del.name = "Delete"
		del.size_flags_horizontal = Control.SIZE_SHRINK_END
		ctl["Delete"] = del
		cards.add_child(del)
	_split = Split.new()
	_split.name = "Split"
	_split.sep = UI.s(16)
	_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_split.flipped.connect(_place_preview)
	if embedded:
		_split.add_child(cards)             # the host scrolls
	else:
		var sc := UI.scroll(UI.margin(cards, 0, 4, 0))
		sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_split.add_child(sc)
	_detail.add_child(_split)
	_place_preview()
	_sync_cards(d)
	_sync_preview()


## A titled group of settings: the title, optional icon buttons right of it, the content.
static func _card(title: String, body: Control, tools: Array = []) -> PanelContainer:
	var t := AppDesign.trail(UI.label(I18n.t(title).to_upper(), "Small"))
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var head := UI.hbox([t], 2)
	head.custom_minimum_size.y = UI.s(26)
	for b: Control in tools:
		head.add_child(b)
	var p := UI.panel(UI.margin(UI.vbox([head, body], 8), 4, 6, 4), "Inset")
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return p


## One picture of the condition on tokens (slot "art" = the effect, "badge" = the symbol): its tile (a click chooses the
## picture), "Remove background …" and "Remove picture" in the card's head, and – once there is a picture – its
## settings: where the effect lies, size, opacity. Without a picture the card says what the slot is for.
func _layer_card(slot: String, title: String, what: String) -> Control:
	var pre := str(SLOT_PREFIX[slot])
	var tile := Button.new()
	tile.name = "ChoosePicture" if slot == "art" else "ChooseBadge"
	tile.flat = true
	for st: String in ["normal", "hover", "pressed", "disabled"]:
		tile.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	tile.custom_minimum_size = UI.sv(TILE_PX, TILE_PX)
	tile.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	tile.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tile.tooltip_text = I18n.t("Click to choose the picture: effects, tokens or other pictures; animated ones (GIF, WebP, APNG) play")
	tile.pressed.connect(func() -> void: _choose_picture(slot))
	FileDrop.on(tile, func(files: PackedStringArray) -> bool:
		var key := selected
		var pics := Array(files).filter(func(f: String) -> bool: return AssetPicker.accepts({"kind": "image"}, f))
		if pics.is_empty() or key.is_empty():
			return false
		AssetPicker.import_one(str(pics[0]), {"kind": "image", "category": "effect" if slot == "art" else "other"}, func(it: Dictionary) -> void:
			if is_instance_valid(self) and selected == key:
				set_picture(str(it["id"]), slot))
		return true)
	var ground := Panel.new()
	var gsb := StyleBoxFlat.new()
	gsb.bg_color = Color(1, 1, 1, 0.05)
	gsb.set_corner_radius_all(UI.s(8))
	ground.add_theme_stylebox_override("panel", gsb)
	ground.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tile.add_child(UI.full_rect(ground))
	var well := AnimThumb.new()
	well.name = "Picture" if slot == "art" else "BadgePicture"
	well.side = 128
	well.fallback_icon = "image-plus"
	var well_box := UI.margin(well, 6)
	well_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tile.add_child(UI.full_rect(well_box))
	tile.mouse_entered.connect(func() -> void: tile.modulate = Color(1.15, 1.15, 1.15))
	tile.mouse_exited.connect(func() -> void: tile.modulate = Color.WHITE)
	tile.set_meta("thumb", well)
	ctl[str(tile.name)] = tile
	ctl[str(well.name)] = well
	var blend := UI.icon_button("wand-sparkles", I18n.t("Remove background …"), func() -> void:
		var id := _asset_of(current_def(), slot)
		if BlendDialog.can_blend(id):
			BlendDialog.open(self, id), 15)
	blend.name = pre + "RemoveBackground"
	ctl[str(blend.name)] = blend
	var remove := UI.icon_button("x", I18n.t("Remove picture"), func() -> void: set_picture("", slot), 15)
	remove.name = "RemovePicture" if slot == "art" else "RemoveBadge"
	ctl[str(remove.name)] = remove
	# ---- settings (with a picture)
	var body := UI.vbox([], 6)
	body.name = pre + "Settings"
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ctl[str(body.name)] = body
	if slot == "art":
		var seg := _segmented(PLACE_ITEMS, "over", func(v: Variant) -> void: _set_placement(str(v)))
		seg.name = "Placement"
		ctl["Placement"] = seg
		body.add_child(seg)
	body.add_child(_slider_row(slot, "scale"))
	body.add_child(_slider_row(slot, "opacity"))
	# ---- without a picture
	var hint := UI.muted(I18n.t(what), true)
	hint.name = pre + "Hint"
	ctl[str(hint.name)] = hint
	var side := UI.vbox([hint, body], 6)
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if slot == "badge":
		var use := UI.toggle(I18n.t("Use the Compendium picture as the symbol"), false, func(on: bool) -> void: edit({"badge": {"use_picture": on}}, true))
		use.name = "UsePicture"
		use.tooltip_text = I18n.t("The picture of the condition's Compendium entry also shows small at the token's edge. A symbol picture of its own goes first.")
		use.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART       # a long line: it must not keep the card wide
		use.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ctl["UsePicture"] = use
		side.add_child(use)
		side.move_child(use, 1)
	return _card(title, UI.hbox([tile, side], 12), [blend, remove])


## Who sees the pictures, and whether the condition is offered in menus.
func _visibility_card(d: Dictionary) -> Control:
	var who := _segmented([["Everyone##sees", true], ["GM only", false]], bool(d.get("players", true)), func(v: Variant) -> void:
		if bool(current_def().get("players", true)) != bool(v):
			edit({"players": bool(v)}, true))
	who.name = "Players"
	who.tooltip_text = I18n.t("The picture shows on the TV. Without a picture the short label is for the GM only.")
	ctl["Players"] = who
	var who_hint := UI.muted("", true)
	who_hint.name = "PlayersHint"
	ctl["PlayersHint"] = who_hint
	var hidden := UI.toggle(I18n.t("Hide from menus"), bool(d.get("hidden", false)), func(on: bool) -> void: edit({"hidden": on}, true))
	hidden.name = "Hidden"
	hidden.tooltip_text = I18n.t("Not offered in condition menus and chip lists; tokens that have it keep it.")
	hidden.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	ctl["Hidden"] = hidden
	return _card("Visibility", UI.vbox([who, who_hint, hidden], 6))


## Own conditions: the name, and the rule conditions it counts as.
func _rules_card(d: Dictionary) -> Control:
	var name_edit := UI.line_edit(I18n.t("Name of the condition"), str(d["name"]))
	name_edit.name = "Name"
	name_edit.max_length = Conditions.NAME_MAX
	name_edit.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name_edit.text_changed.connect(func(t: String) -> void:
		if not t.strip_edges().is_empty():
			edit({"name": t}))
	name_edit.text_submitted.connect(func(_t: String) -> void: flush())
	name_edit.focus_exited.connect(flush)
	ctl["Name"] = name_edit
	var chips := UI.flow([], 4)
	chips.name = "Implies"
	for k: String in Model.CONDITIONS:
		var key := k
		var chip := UI.chip(Conditions.label(k), false, func(_on: bool) -> void: _toggle_implies(key))
		chip.name = "Imp_" + k
		chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		chips.add_child(chip)
	ctl["Implies"] = chips
	var imp_box := UI.vbox([chips, UI.muted(I18n.t("For the rules automation: saving throws, advantage and the like treat it like these."), true)], 4)
	return _card("Name and rules", UI.vbox([UI.form_row(I18n.t("Name"), name_edit, 90), UI.form_row(I18n.t("Counts as"), imp_box, 90)], 8))


func _scope_text(d: Dictionary) -> String:
	if bool(d.get("builtin", true)):
		return I18n.t("Rule condition") + (" · " + I18n.t("changed for this world") if not target.is_empty() and can_reset(str(d["key"])) else "")
	match str(d.get("scope", "")):
		"world":
			return I18n.t("Own condition of this world")
		"global":
			return I18n.t("Own condition (every world)") + (" · " + I18n.t("changed for this world") if not target.is_empty() and can_reset(str(d["key"])) else "")
	return I18n.t("Own condition")


## Values of the detail without rebuilding it (after a write elsewhere).
func _sync_detail() -> void:
	if selected.is_empty() or _detail_key != selected:
		_build_detail()
		return
	var d := current_def()
	if bool(d.get("removed", false)) or (str(d.get("scope", "")) == "" and not bool(d.get("builtin", true))):
		_build_detail()
		return
	if bool(d.get("builtin", true)) == _detail_custom:
		_build_detail()
		return
	_sync_cards(d)
	_sync_preview()


## Every control of the detail from the definition `d`.
func _sync_cards(d: Dictionary) -> void:
	(ctl["Title"] as Label).text = str(d["name"])
	(ctl["Scope"] as Label).text = _scope_text(d)
	if ctl.has("Reset"):
		var r := ctl["Reset"] as Button
		r.disabled = not can_reset(selected)
		r.visible = not r.disabled          # only offered when there is something to take back
	var own_badge := _asset_of(d, "badge")
	var use_picture := bool((d.get("badge", {}) as Dictionary).get("use_picture", false)) if d.get("badge") is Dictionary else false
	for slot: String in SLOT_PREFIX:
		var pre := str(SLOT_PREFIX[slot])
		var set_: Dictionary = d[slot] if d.get(slot) is Dictionary else {}
		var own := _asset_of(d, slot)
		var shown := Conditions.badge_asset(d) if slot == "badge" else own
		(ctl["Picture" if slot == "art" else "BadgePicture"] as AnimThumb).show_asset(shown)
		(ctl["RemovePicture" if slot == "art" else "RemoveBadge"] as Control).visible = not own.is_empty()
		var blend := ctl[pre + "RemoveBackground"] as Button
		blend.visible = not own.is_empty()
		blend.disabled = not BlendDialog.can_blend(own)
		(ctl[pre + "Settings"] as Control).visible = not shown.is_empty()
		(ctl[pre + "Hint"] as Control).visible = shown.is_empty() or (slot == "badge" and own.is_empty())
		for f: Array in [["scale", "Size"], ["opacity", "Opacity"]]:
			var v := float(set_.get(str(f[0]), 1.0)) * 100.0
			(ctl[pre + str(f[1])] as HSlider).set_value_no_signal(v)
			(ctl[pre + str(f[1]) + "Value"] as SpinBox).set_value_no_signal(roundf(v))
	var buttons: Dictionary = (ctl["Placement"] as Control).get_meta("buttons", {})
	var place := str((d.get("art", {}) as Dictionary).get("placement", "over")) if d.get("art") is Dictionary else "over"
	for v: Variant in buttons:
		(buttons[v] as Button).set_pressed_no_signal(str(v) == ("under" if place == "under" else "over"))
	# the symbol without a picture of its own: the Compendium picture (a switch), else the short label
	var use := ctl["UsePicture"] as Button
	use.visible = own_badge.is_empty()
	use.set_pressed_no_signal(use_picture)
	var bh := ctl["BadgeHint"] as Label
	if use_picture and not _asset_of(d, "picture").is_empty():
		bh.text = I18n.t("The symbol is the Compendium picture. Click the tile to give it a picture of its own.")
	elif use_picture:
		bh.text = I18n.t("This condition has no Compendium picture yet. Set one at the top of its entry.")
	else:
		bh.text = I18n.t("A small symbol at the token's edge.")
	var players := bool(d.get("players", true))
	var who: Dictionary = (ctl["Players"] as Control).get_meta("buttons", {})
	for v: Variant in who:
		(who[v] as Button).set_pressed_no_signal(bool(v) == players)
	(ctl["PlayersHint"] as Label).text = I18n.t("Players see the pictures on the TV.") if players else I18n.t("Only the GM sees the pictures; the TV shows nothing.")
	(ctl["Hidden"] as Button).set_pressed_no_signal(bool(d.get("hidden", false)))
	if ctl.has("Name") and not (ctl["Name"] as LineEdit).has_focus():
		(ctl["Name"] as LineEdit).text = str(d["name"])
	if ctl.has("Implies"):
		var imp: Array = d.get("implies", []) if d.get("implies") is Array else []
		for c: Node in (ctl["Implies"] as Node).get_children():
			(c as Button).set_pressed_no_signal(imp.has(str(c.name).trim_prefix("Imp_")))


func _sync_preview() -> void:
	if preview != null and is_instance_valid(preview):
		preview.show_def(current_def())


## Set (or with "" remove) the picture of the selected condition. The same picture again writes nothing (gate: a
## world must not get an override that only repeats the global value, it would stop following the global set).
func set_picture(asset_id: String, slot := "art") -> void:
	if selected.is_empty() or _asset_of(current_def(), slot) == asset_id:
		return
	edit({slot: {"asset_id": asset_id}}, true)


## The picture of a slot ("art" = on tokens, "picture" = Compendium) of a def ("" = none).
static func _asset_of(d: Dictionary, slot: String) -> String:
	var pic: Variant = d.get(slot)
	return str((pic as Dictionary).get("asset_id", "")) if pic is Dictionary else ""


## The placement segment; clicking the placement shown already writes nothing (see set_picture).
func _set_placement(place: String) -> void:
	if selected.is_empty() or str(_art_of(current_def()).get("placement", "over")) == place:
		return
	edit({"art": {"placement": place}}, true)


static func _art_of(d: Dictionary) -> Dictionary:
	return d["art"] if d.get("art") is Dictionary else {}


## The Library picker for a slot's picture (the effect starts at "Effects", the symbol at "Other pictures", a picture
## that is there already at its own category).
func _choose_picture(slot := "art") -> void:
	var key := selected
	var first := 0 if slot == "art" else 2
	var aid := _asset_of(current_def(), slot)
	var cat := str(Library.get_item(aid).get("category", "")) if not aid.is_empty() else ""
	if cat == "token":
		first = 1
	elif cat == "effect":
		first = 0
	elif not aid.is_empty():
		first = 2
	AssetPicker.pick(self, PICK_CHIPS[first][1], func(it: Dictionary) -> void:
		if is_instance_valid(self) and selected == key and it.has("id"):
			set_picture(str(it["id"]), slot), I18n.t("Picture of the condition"), {"chips": PICK_CHIPS, "chip": first})


## Size or opacity of a slot's picture: a slider with its value as a number that can be typed; a double click on the
## slider is 100 %.
func _slider_row(slot: String, field: String) -> Control:
	var nm := str(SLOT_PREFIX[slot]) + ("Size" if field == "scale" else "Opacity")
	var lo := Conditions.SCALE_MIN * 100.0 if field == "scale" else 0.0
	var hi := Conditions.SCALE_MAX * 100.0 if field == "scale" else 100.0
	var spin := SpinBox.new()
	spin.min_value = lo
	spin.max_value = hi
	spin.step = 1.0
	spin.value = 100.0
	spin.suffix = "%"
	spin.custom_minimum_size.x = UI.s(78)
	spin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var sl := UI.slider(lo, hi, 1.0, 100.0, func(v: float) -> void:
		spin.set_value_no_signal(roundf(v))
		edit({slot: {field: v / 100.0}}))
	sl.name = nm
	sl.custom_minimum_size.x = UI.s(64)
	sl.tooltip_text = I18n.t("Double click: 100 %")
	sl.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).double_click and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			sl.value = 100.0)
	spin.value_changed.connect(func(v: float) -> void: sl.value = v)
	spin.name = nm + "Value"
	ctl[nm] = sl
	ctl[nm + "Value"] = spin
	return UI.form_row(I18n.t("Size" if field == "scale" else "Opacity"), UI.hbox([sl, spin], 6), 68)


func _toggle_implies(k: String) -> void:
	var imp: Array = (current_def().get("implies", []) as Array).duplicate() if current_def().get("implies") is Array else []
	if imp.has(k):
		imp.erase(k)
	else:
		imp.append(k)
	edit({"implies": imp}, true)


func _ask_new() -> void:
	UI.prompt(self, I18n.t("Own condition"), I18n.t("Name"), "", func(text: String) -> void:
		if not text.strip_edges().is_empty():
			add_own(text))


func _on_store_changed(wid: String) -> void:
	if not is_instance_valid(_list) or not is_inside_tree() or is_queued_for_deletion():
		return
	if not (wid.is_empty() or wid == target):
		return
	if not _pending.is_empty():
		_refresh_list.call_deferred()        # an edit is still being written: keep the controls as they are
		return
	_refresh_list()
	if not selected.is_empty() and not keys().has(selected):
		select("" if embedded else _first_key())
	else:
		_sync_detail()


## A segmented choice (toggle buttons of the "Nav" variation in one group, framed by an "Inset" panel).
## items: [[English label, value], …]; meta "buttons": {value: Button}.
static func _segmented(items: Array, value: Variant, on_pick: Callable) -> PanelContainer:
	var group := ButtonGroup.new()
	var row_box := UI.hbox([], 2)
	var buttons := {}
	for it: Array in items:
		var b := Button.new()
		b.theme_type_variation = "Nav"
		b.text = I18n.t(str(it[0]))
		b.tooltip_text = b.text
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = it[1] == value
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_text = true
		b.name = "Seg_" + str(it[1])
		var v: Variant = it[1]
		b.pressed.connect(func() -> void: on_pick.call(v))
		buttons[v] = b
		row_box.add_child(b)
	var p := UI.panel(UI.margin(row_box, 0, 3, 3), "Inset")
	p.set_meta("buttons", buttons)
	return p
