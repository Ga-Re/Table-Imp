class_name ConditionsPanel
extends HBoxContainer
## The condition manager (token art B2). Left: the target (global = every world, or one world) and every condition of
## it – rule conditions first, then own ones – each row with its picture (animated), name, placement and who sees it;
## "+ Own condition". Right: the chosen condition – name (own ones), picture (effect / token / other pictures, animated
## allowed) with "Remove background …", placement, size, opacity, "Players see it", "Counts as" (own ones), "Hide from
## menus", a live preview on a light and a dark square, "Reset to global" (world target) and "Delete" (own ones).
##
## Opened from the Library (left list "Conditions", global), the world page ("Conditions of this world") and Play's
## condition menus ("Manage conditions …", the running world).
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
## [English label, placement]
const PLACE_ITEMS := [["Over the token", "over"], ["Aura below", "under"], ["Symbol at the edge", "badge"]]
const PLACE_ICONS := {"over": "layers", "under": "circle-dot", "badge": "tag"}

var target := ""
var selected := ""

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
var _timer: Timer
var preview: ConditionPreview
## Detail controls by name (sync without rebuilding; tests).
var ctl: Dictionary = {}


# ================================================================ entry points

## The manager in a dialog. target "" = global, else a world id; key = the condition shown first.
static func open(owner: Node, p_target := "", key := "") -> AcceptDialog:
	var content := ConditionsPanel.new()
	content.setup(p_target, key)
	content.custom_minimum_size = UI.sv(780, 470)
	var d := UI.dialog(owner, I18n.t("Conditions"), content, Callable(), I18n.t("Close"), 820.0, 0.0)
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
	add_child(left)
	# ---- right: detail
	_detail = UI.vbox([], 10)
	_detail.name = "Detail"
	_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var detail_scroll := UI.scroll(UI.margin(_detail, 0, 4, 0))
	detail_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(detail_scroll)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = COMMIT_DELAY
	_timer.timeout.connect(flush)
	add_child(_timer)
	ConditionStore.changed.connect(_on_store_changed)
	App.workspace_changed.connect(_on_workspace_changed)
	_refresh_list()
	select(key if not key.is_empty() else _first_key())
	return self


func _exit_tree() -> void:
	flush()


func _notification(what: int) -> void:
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
	select(keep if keys().has(keep) else _first_key())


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
			if f == "art":
				var art: Dictionary = (d.get("art", {}) as Dictionary).duplicate() if d.get("art") is Dictionary else {}
				art.merge(c["art"], true)
				d["art"] = art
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
		if f == "art" and patch[f] is Dictionary:
			if not (_pending.get("art") is Dictionary):
				_pending["art"] = {}
			(_pending["art"] as Dictionary).merge(patch["art"], true)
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
		select(_first_key())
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
	thumb.show_asset(aid)
	var label := UI.label(Conditions.chip_text(str(d["name"])))
	label.name = "Label"
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if bool(d["hidden"]):
		label.add_theme_color_override("font_color", AppTheme.FAINT)
	var parts: Array = [thumb, label]
	if not aid.is_empty():
		var place := str(art.get("placement", "over"))
		var pi := UI.icon_rect(str(PLACE_ICONS.get(place, "layers")), 14, AppTheme.MUTED)
		pi.name = "Placement"
		pi.tooltip_text = _place_label(place)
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
	for p: Array in PLACE_ITEMS:
		if str(p[1]) == place:
			return I18n.t(str(p[0]))
	return place

# ================================================================ detail

func _build_detail() -> void:
	if _detail == null:
		return
	UI.clear(_detail)
	ctl.clear()
	preview = null
	_detail_key = selected
	if selected.is_empty():
		_detail.add_child(UI.muted(I18n.t("Choose a condition on the left."), true))
		return
	var d := current_def()
	var builtin := bool(d.get("builtin", true))
	_detail_custom = not builtin
	# ---- head
	var title := UI.h2(str(d["name"]))
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	ctl["Title"] = title
	var scope := UI.muted(_scope_text(d))
	ctl["Scope"] = scope
	_detail.add_child(UI.vbox([title, scope], 2))
	# ---- name (own conditions)
	if not builtin:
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
		_detail.add_child(UI.form_row(I18n.t("Name"), name_edit, 110))
	# ---- picture
	var art: Dictionary = d.get("art", {}) if d.get("art") is Dictionary else {}
	var aid := str(art.get("asset_id", ""))
	var well := AnimThumb.make(64, "image-plus")
	well.name = "Picture"
	well.side = 128
	well.show_asset(aid)
	ctl["Picture"] = well
	var well_panel := UI.panel(UI.margin(well, 4), "Inset")
	var choose := UI.button(I18n.t("Choose picture …"), "image", _choose_picture, "", I18n.t("Effects, tokens or other pictures; animated ones (GIF, WebP, APNG) play"))
	choose.name = "ChoosePicture"
	var blend := UI.button(I18n.t("Remove background …"), "wand-sparkles", func() -> void:
		var id := str(current_def().get("art", {}).get("asset_id", ""))
		if BlendDialog.can_blend(id):
			BlendDialog.open(self, id))
	blend.name = "RemoveBackground"
	blend.disabled = not BlendDialog.can_blend(aid)
	var remove := UI.icon_button("x", I18n.t("Remove picture"), func() -> void: set_picture(""), 15)
	remove.name = "RemovePicture"
	remove.visible = not aid.is_empty()
	ctl["RemoveBackground"] = blend
	ctl["RemovePicture"] = remove
	var pic_buttons := UI.vbox([UI.hbox([choose, remove], 4), blend], 6)
	pic_buttons.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_detail.add_child(UI.form_row(I18n.t("Picture"), UI.hbox([well_panel, pic_buttons], 10), 110))
	# ---- placement, size, opacity
	var seg := _segmented(PLACE_ITEMS, str(art.get("placement", "over")), func(v: Variant) -> void: _set_placement(str(v)))
	seg.name = "Placement"
	ctl["Placement"] = seg
	_detail.add_child(UI.form_row(I18n.t("Placement"), seg, 110))
	var size_val := UI.muted("")
	size_val.custom_minimum_size.x = UI.s(48)
	size_val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var size_sl := UI.slider(Conditions.SCALE_MIN * 100.0, Conditions.SCALE_MAX * 100.0, 5.0, float(art.get("scale", 1.0)) * 100.0, func(v: float) -> void:
		size_val.text = "%d %%" % roundi(v)
		edit({"art": {"scale": v / 100.0}}))
	size_sl.name = "Size"
	size_val.text = "%d %%" % roundi(float(art.get("scale", 1.0)) * 100.0)
	ctl["Size"] = size_sl
	ctl["SizeValue"] = size_val
	_detail.add_child(UI.form_row(I18n.t("Size"), UI.hbox([size_sl, size_val], 6), 110))
	var op_val := UI.muted("")
	op_val.custom_minimum_size.x = UI.s(48)
	op_val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var op_sl := UI.slider(0.0, 100.0, 5.0, float(art.get("opacity", 1.0)) * 100.0, func(v: float) -> void:
		op_val.text = "%d %%" % roundi(v)
		edit({"art": {"opacity": v / 100.0}}))
	op_sl.name = "Opacity"
	op_val.text = "%d %%" % roundi(float(art.get("opacity", 1.0)) * 100.0)
	ctl["Opacity"] = op_sl
	ctl["OpacityValue"] = op_val
	_detail.add_child(UI.form_row(I18n.t("Opacity"), UI.hbox([op_sl, op_val], 6), 110))
	# ---- who sees it, hidden
	var players := UI.toggle(I18n.t("Players see it"), bool(d.get("players", true)), func(on: bool) -> void: edit({"players": on}, true))
	players.name = "Players"
	players.tooltip_text = I18n.t("The picture shows on the TV. Without a picture the short label is for the GM only.")
	ctl["Players"] = players
	var hidden := UI.toggle(I18n.t("Hide from menus"), bool(d.get("hidden", false)), func(on: bool) -> void: edit({"hidden": on}, true))
	hidden.name = "Hidden"
	hidden.tooltip_text = I18n.t("Not offered in condition menus and chip lists; tokens that have it keep it.")
	ctl["Hidden"] = hidden
	_detail.add_child(UI.flow([players, hidden], 12))
	# ---- counts as (own conditions)
	if not builtin:
		var chips := UI.flow([], 4)
		chips.name = "Implies"
		var imp: Array = d.get("implies", []) if d.get("implies") is Array else []
		for k: String in Model.CONDITIONS:
			var key := k
			var chip := UI.chip(Conditions.label(k), imp.has(k), func(_on: bool) -> void: _toggle_implies(key))
			chip.name = "Imp_" + k
			chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			chips.add_child(chip)
		ctl["Implies"] = chips
		var imp_box := UI.vbox([chips, UI.muted(I18n.t("For the rules automation: saving throws, advantage and the like treat it like these."), true)], 4)
		_detail.add_child(UI.form_row(I18n.t("Counts as"), imp_box, 110))
	# ---- preview
	preview = ConditionPreview.new()
	preview.name = "Preview"
	_detail.add_child(UI.form_row(I18n.t("Preview"), preview, 110))
	# ---- reset / delete
	var actions := UI.hbox([], 8)
	if not target.is_empty() or builtin:
		var r := UI.button(I18n.t("Reset to global") if not target.is_empty() else I18n.t("Reset to default"), "rotate-ccw", func() -> void: reset_selected(), "",
			I18n.t("Drop this world's changes of the condition") if not target.is_empty() else I18n.t("Back to the app's defaults"))
		r.name = "Reset"
		r.disabled = not can_reset(selected)
		ctl["Reset"] = r
		actions.add_child(r)
	if can_delete(selected):
		var del := UI.button(I18n.t("Delete"), "trash-2", func() -> void: delete_selected(), "Danger")
		del.name = "Delete"
		ctl["Delete"] = del
		actions.add_child(del)
	if actions.get_child_count() > 0:
		_detail.add_child(UI.sep())
		_detail.add_child(actions)
	_sync_preview()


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
	var art: Dictionary = d.get("art", {}) if d.get("art") is Dictionary else {}
	var aid := str(art.get("asset_id", ""))
	(ctl["Title"] as Label).text = str(d["name"])
	(ctl["Scope"] as Label).text = _scope_text(d)
	(ctl["Picture"] as AnimThumb).show_asset(aid)
	(ctl["RemoveBackground"] as Button).disabled = not BlendDialog.can_blend(aid)
	(ctl["RemovePicture"] as Control).visible = not aid.is_empty()
	var buttons: Dictionary = (ctl["Placement"] as Control).get_meta("buttons", {})
	for v: Variant in buttons:
		(buttons[v] as Button).set_pressed_no_signal(str(v) == str(art.get("placement", "over")))
	(ctl["Size"] as HSlider).set_value_no_signal(float(art.get("scale", 1.0)) * 100.0)
	(ctl["SizeValue"] as Label).text = "%d %%" % roundi(float(art.get("scale", 1.0)) * 100.0)
	(ctl["Opacity"] as HSlider).set_value_no_signal(float(art.get("opacity", 1.0)) * 100.0)
	(ctl["OpacityValue"] as Label).text = "%d %%" % roundi(float(art.get("opacity", 1.0)) * 100.0)
	(ctl["Players"] as Button).set_pressed_no_signal(bool(d.get("players", true)))
	(ctl["Hidden"] as Button).set_pressed_no_signal(bool(d.get("hidden", false)))
	if ctl.has("Name") and not (ctl["Name"] as LineEdit).has_focus():
		(ctl["Name"] as LineEdit).text = str(d["name"])
	if ctl.has("Implies"):
		var imp: Array = d.get("implies", []) if d.get("implies") is Array else []
		for c: Node in (ctl["Implies"] as Node).get_children():
			(c as Button).set_pressed_no_signal(imp.has(str(c.name).trim_prefix("Imp_")))
	if ctl.has("Reset"):
		(ctl["Reset"] as Button).disabled = not can_reset(selected)
	_sync_preview()


func _sync_preview() -> void:
	if preview != null and is_instance_valid(preview):
		preview.show_def(current_def())


## Set (or with "" remove) the picture of the selected condition. The same picture again writes nothing (gate: a
## world must not get an override that only repeats the global value, it would stop following the global set).
func set_picture(asset_id: String) -> void:
	if selected.is_empty() or str(_art_of(current_def()).get("asset_id", "")) == asset_id:
		return
	edit({"art": {"asset_id": asset_id}}, true)


## The placement segment; clicking the placement shown already writes nothing (see set_picture).
func _set_placement(place: String) -> void:
	if selected.is_empty() or str(_art_of(current_def()).get("placement", "over")) == place:
		return
	edit({"art": {"placement": place}}, true)


static func _art_of(d: Dictionary) -> Dictionary:
	return d["art"] if d.get("art") is Dictionary else {}


func _choose_picture() -> void:
	var key := selected
	var first := 0
	var aid := str(current_def().get("art", {}).get("asset_id", ""))
	var cat := str(Library.get_item(aid).get("category", "")) if not aid.is_empty() else ""
	if cat == "token":
		first = 1
	elif not aid.is_empty() and cat != "effect":
		first = 2
	AssetPicker.pick(self, PICK_CHIPS[first][1], func(it: Dictionary) -> void:
		if is_instance_valid(self) and selected == key and it.has("id"):
			set_picture(str(it["id"])), I18n.t("Picture of the condition"), {"chips": PICK_CHIPS, "chip": first})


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
		select(_first_key())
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
