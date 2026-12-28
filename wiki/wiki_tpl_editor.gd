class_name WikiTplEditor
extends HSplitContainer
## The template editor of a world (plan docs/PLAN-wiki-merge.md §3.1–3.4, stage E4), reached from the wiki only (⋯ →
## "Templates & categories", the template chip of an entry → "Edit the template").
##   left:  the categories with their templates — switch a template on / off (check), + template, + category, a category's
##          menu (rename, up / down, all on / off, delete), a template's menu (duplicate, move to a category, copy to another
##          world, back to standard / delete)
##   right: the template — General (name, badge, symbol, colour, applies to, description, link words with conflicts, combat
##          stats, family tree, start text) · Fields (type, options, sources & filters with a live preview) · Tabs (a board:
##          one column per tab, one card per section; a card's select puts it into another tab; the eye hides a tab)
## Changes are saved by themselves (WikiTpl.save_tpl, 0.5 s). The last reset / delete can be undone.

const SAVE_DELAY := 0.5
const OP_LABELS := {"is": "is", "is_not": "is not", "within": "lies in (any depth)", "located_in": "the candidate lies in", "tag": "has the tag",
	"scope": "applies to", "known": "the players know it as", "empty": "is empty", "not_empty": "is filled in", "gt": ">", "ge": "≥", "lt": "<",
	"le": "≤", "between": "between", "range": "between", "source": "from the source"}
const KIND_LABELS := {"options": "Own options", "wiki": "Wiki entries", "smart": "Smart folder", "compendium": "Compendium", "players": "Players", "campaigns": "Campaigns",
	"sessions": "Sessions", "scenes": "Scenes", "library": "Library", "atlas": "World map markers", "calendar": "Date of the calendar",
	"values": "Values used before", "tags": "Tags", "log": "Session log", "weather": "Weather"}
const TYPE_LABELS := {"text": "Text", "number": "Number##field type", "select": "Choice", "scale": "Scale##field type", "longtext": "Long text (own section)",
	"checklist": "Checklist (own section)", "wares": "Wares list (own section)"}

var wid := ""
var key := ""
var t: Dictionary = {}
var _tree: Tree
var _right: VBoxContainer
var _undo_box: HBoxContainer
var _timer: Timer
var _tabs: AppTabPages
var _tab_key := "general"
var _open_field := ""                    # the field whose sources are unfolded
var _quiet := false
var _in_signal := 0                      # > 0 while a signal of the tree runs (see _guard)
var _press: Array = [0.0, -1]            # [x, frame] of the last left click in the tree
var _clash: Label


static func open(owner: Node, world_id: String, template_key: String = "") -> AcceptDialog:
	var ed := WikiTplEditor.new()
	ed.wid = world_id
	ed.custom_minimum_size = UI.sv(1000, 620)
	ed.select(template_key)
	var d := UI.dialog(owner, I18n.t("Templates & categories"), ed, Callable(), I18n.t("Done"), 1040, 680)
	d.visibility_changed.connect(func() -> void:
		if not d.visible and is_instance_valid(ed):
			ed.save_now())
	return d


func _init() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = SAVE_DELAY
	_timer.timeout.connect(save_now)
	add_child(_timer)
	_tree = Tree.new()
	_tree.name = "Templates"
	_tree.hide_root = true
	_tree.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.allow_rmb_select = true
	# the tree must not be cleared or filled inside its own mouse / selection signals: _fill_tree waits (_in_signal)
	_tree.item_selected.connect(func() -> void: _guard(_on_tree_selected))
	_tree.item_edited.connect(func() -> void: _guard(_on_tree_edited))
	_tree.button_clicked.connect(func(it: TreeItem, _c: int, id: int, _mb: int) -> void: _guard(func() -> void: _on_tree_button(it, id)))
	_tree.item_mouse_selected.connect(func(_p: Vector2, mb: int) -> void: _guard(func() -> void: _on_tree_mouse(mb)))
	_tree.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			_press = [mb.position.x, Engine.get_process_frames()])
	var left := UI.vbox([SoftEdge.wrap(_tree), UI.hbox([UI.button(I18n.t("+ Template"), "", func() -> void: _new_template(""), "Flat"),
		UI.button(I18n.t("+ Category"), "", _new_category, "Flat")], 4)], 6)
	left.custom_minimum_size.x = UI.s(236)
	add_child(left)
	_right = UI.vbox([], 8)
	_right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_right)
	split_offset = UI.s(246)


func _guard(fn: Callable) -> void:
	_in_signal += 1
	fn.call()
	_in_signal -= 1


func _on_tree_selected() -> void:
	if _quiet:
		return
	var it := _tree.get_selected()
	var meta := str(it.get_metadata(0)) if it != null else ""
	if meta.begins_with("t:") and meta.substr(2) != key:
		save_now()
		_show.call_deferred(meta.substr(2))           # the tree stays: only the right side changes


func _on_tree_edited() -> void:
	var it := _tree.get_edited()
	var meta := str(it.get_metadata(0)) if it != null else ""
	if not meta.begins_with("t:"):
		return
	if int(_press[1]) == Engine.get_process_frames() and float(_press[0]) > _check_end(it):
		it.set_checked(0, WikiTpl.is_on(wid, meta.substr(2)))   # a click on the name chooses the template, the box switches
		return
	WikiTpl.set_on(wid, meta.substr(2), it.is_checked(0))


## Where the check box of a row ends (x in the tree): the tree switches a check cell on a click anywhere in it.
func _check_end(it: TreeItem) -> float:
	var depth := 0
	var up := it.get_parent()
	while up != null and up != _tree.get_root():
		depth += 1
		up = up.get_parent()
	var r := _tree.get_item_area_rect(it, 0)
	return r.position.x + _tree.get_theme_constant("item_margin") * (depth + 1) + _tree.get_theme_icon("checked").get_width() \
		+ _tree.get_theme_constant("h_separation") + 2


func _on_tree_button(it: TreeItem, id: int) -> void:
	var meta := str(it.get_metadata(0))
	if meta.begins_with("c:"):
		if id == 1:
			_new_template(meta.substr(2))
		else:
			_category_menu(meta.substr(2))


func _on_tree_mouse(mb: int) -> void:
	var it := _tree.get_selected()
	if mb == MOUSE_BUTTON_RIGHT and it != null:
		var meta := str(it.get_metadata(0))
		if meta.begins_with("t:"):
			_template_menu(meta.substr(2))
		elif meta.begins_with("c:"):
			_category_menu(meta.substr(2))


## Show a template ("" = the first one).
func select(template_key: String) -> void:
	var keys := WikiTpl.keys(wid)
	key = template_key if keys.has(template_key) else (str(keys[0]) if not keys.is_empty() else "")
	t = WikiTpl.get_tpl(wid, key) if not key.is_empty() else {}
	_fill_tree()
	_build_right()


## A template chosen in the tree: the right side shows it, the tree only updates its labels.
func _show(template_key: String) -> void:
	if template_key == key or not WikiTpl.exists(wid, template_key):
		return
	key = template_key
	t = WikiTpl.get_tpl(wid, key)
	_refresh_labels()
	_build_right()

# ================================================================ left: categories and templates

func _fill_tree() -> void:
	if _in_signal > 0:
		_fill_tree.call_deferred()
		return
	_quiet = true
	_tree.clear()
	var root := _tree.create_item()
	for c: Dictionary in WikiTpl.categories(wid):
		var g := _tree.create_item(root)
		g.set_text(0, I18n.t(str(c["label"])))
		g.set_metadata(0, "c:" + str(c["id"]))
		g.set_selectable(0, false)
		g.set_custom_color(0, AppTheme.MUTED)
		g.add_button(0, UI.icon("plus", 14, AppTheme.MUTED), 1, false, I18n.t("New template in this category"))
		g.add_button(0, UI.icon("ellipsis", 14, AppTheme.MUTED), 2, false, I18n.t("Category"))
		for k: String in c["templates"]:
			var it := _tree.create_item(g)
			it.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
			it.set_editable(0, true)
			it.set_checked(0, WikiTpl.is_on(wid, k))
			it.set_metadata(0, "t:" + k)
			_label(it, k)
			if k == key:
				it.select(0)
	_quiet = false


## Text (count of pages, ✎ when changed), symbol and tooltip of a template's row.
func _label(it: TreeItem, k: String) -> void:
	var tt := WikiTpl.get_tpl(wid, k)
	if tt.is_empty():
		return
	var n := WikiTpl.usage(wid, k)
	it.set_text(0, I18n.t(str(tt["label"])) + ("  %d" % n if n > 0 else "") + ("  ✎" if bool(tt.get("modified", false)) else ""))
	it.set_icon(0, UI.icon(str(tt.get("icon", "")) if not str(tt.get("icon", "")).is_empty() else "file-text", 14, AppTheme.ink(Color(str(tt.get("color", WikiTpl.DEFAULT_COLOR))))))
	it.set_tooltip_text(0, I18n.t(str(tt.get("description", ""))) if not str(tt.get("description", "")).is_empty() else I18n.t(str(tt["label"])))


## The rows of the templates show their current labels (the tree itself stays).
func _refresh_labels() -> void:
	var g := _tree.get_root().get_first_child() if _tree.get_root() != null else null
	while g != null:
		var it := g.get_first_child()
		while it != null:
			var meta := str(it.get_metadata(0))
			if meta.begins_with("t:"):
				_label(it, meta.substr(2))
			it = it.get_next()
		g = g.get_next()


func _new_category() -> void:
	UI.prompt(self, I18n.t("New category"), I18n.t("Name"), "", func(name: String) -> void:
		if not name.strip_edges().is_empty():
			WikiTpl.add_category(wid, name)
			_fill_tree())


func _category_menu(id: String) -> void:
	var label := ""
	for c: Dictionary in WikiTpl.categories(wid):
		if str(c["id"]) == id:
			label = I18n.t(str(c["label"]))
	UI.context_menu(self, [
		[I18n.t("Rename …"), "pencil", func() -> void:
			UI.prompt(self, I18n.t("Rename category"), I18n.t("Name"), label, func(name: String) -> void:
				WikiTpl.rename_category(wid, id, name)
				_fill_tree())],
		[I18n.t("Move up"), "arrow-up", func() -> void:
			WikiTpl.move_category(wid, id, -1)
			_fill_tree()],
		[I18n.t("Move down"), "arrow-down", func() -> void:
			WikiTpl.move_category(wid, id, 1)
			_fill_tree()],
		[I18n.t("Switch all on"), "check", func() -> void:
			WikiTpl.set_category_on(wid, id, true)
			_fill_tree()],
		[I18n.t("Switch all off"), "x", func() -> void:
			WikiTpl.set_category_on(wid, id, false)
			_fill_tree()],
		null,
		[I18n.t("Delete the category"), "trash-2", func() -> void:
			var removed := WikiTpl.delete_category(wid, id)
			if not removed.is_empty():
				_offer_undo(I18n.t("Category “%s” deleted; its templates are under “Other”.") % label, func() -> void: WikiTpl.restore_category(wid, removed))
			_fill_tree()],
	])


func _template_menu(k: String) -> void:
	var tt := WikiTpl.get_tpl(wid, k)
	var items: Array = [[I18n.t("Duplicate"), "copy", func() -> void: _duplicate(k)]]
	var cats: Array = []
	for c: Dictionary in WikiTpl.categories(wid):
		var cid_ := str(c["id"])
		if cid_ != WikiTpl.category_of(wid, k):
			cats.append([I18n.t("Move to “%s”") % I18n.t(str(c["label"])), "folder", func() -> void:
				WikiTpl.set_category(wid, k, cid_)
				_fill_tree()])
	if not cats.is_empty():
		items.append(null)
		items.append_array(cats)
	var others := Wiki.worlds().filter(func(w: Dictionary) -> bool: return str(w["id"]) != wid)
	if not others.is_empty():
		items.append(null)
		for w: Dictionary in others:
			var to := str(w["id"])
			items.append([I18n.t("Copy to the world “%s”") % str(w["name"]), "globe", func() -> void: _copy_to(k, to)])
	items.append(null)
	if bool(tt.get("builtin", false)):
		items.append([I18n.t("Back to the standard …"), "rotate-ccw", func() -> void: _reset(k)])
	else:
		items.append([I18n.t("Delete …"), "trash-2", func() -> void: _delete(k)])
	UI.context_menu(self, items)


func _new_template(category: String) -> void:
	save_now()
	UI.prompt(self, I18n.t("New template"), I18n.t("Name"), "", func(name: String) -> void:
		var n := WikiTpl.create(wid, name, "", category)
		if not n.is_empty():
			select(str(n["key"])))


func _duplicate(k: String) -> void:
	save_now()
	var n := WikiTpl.duplicate_tpl(wid, k)
	if not n.is_empty():
		select(str(n["key"]))


func _copy_to(k: String, to: String) -> void:
	save_now()
	var mode := "both"
	var place := func(m: String) -> void:
		var report: Array = []                    # smart folders that came along: what has no match there
		var nk := WikiTpl.copy_to_world(wid, k, to, m, report)
		App.toast(I18n.t("Copied to “%s”.") % str(Wiki.get_world(to).get("name", "")) if not nk.is_empty() else I18n.t("The template could not be copied."),
			"success" if not nk.is_empty() else "warning")
		var more := WikiSmart.report_text(report)
		if not nk.is_empty() and not more.is_empty():
			App.toast(more, "warning")
	if WikiTpl.exists(to, k):
		UI.context_menu(self, [
			[I18n.t("Replace the template there"), "replace", func() -> void: place.call("replace")],
			[I18n.t("Keep both"), "copy", func() -> void: place.call(mode)],
		])
	else:
		place.call(mode)


func _reset(k: String) -> void:
	UI.confirm(self, I18n.t("Back to the standard"), I18n.t("Put the template “%s” back as the app ships it? Values in the entries stay.") % I18n.t(str(WikiTpl.get_tpl(wid, k)["label"])),
		func() -> void:
			var rec := WikiTpl.reset(wid, k)
			_offer_undo(I18n.t("The template is standard again."), func() -> void: WikiTpl.restore(wid, k, rec))
			select(k), I18n.t("Reset"))


func _delete(k: String) -> void:
	var n := WikiTpl.usage(wid, k)
	if n > 0:
		UI.alert(self, I18n.t("Delete template"), I18n.t("%d entries use this template. Give them another template first (the template chip of an entry).") % n)
		return
	var cat := WikiTpl.category_of(wid, k)
	var label := I18n.t(str(WikiTpl.get_tpl(wid, k)["label"]))
	UI.confirm(self, I18n.t("Delete template"), I18n.t("Delete the template “%s”?") % label, func() -> void:
		var rec := WikiTpl.delete_tpl(wid, k)
		if not rec.is_empty():
			_offer_undo(I18n.t("Template “%s” deleted.") % label, func() -> void:
				WikiTpl.restore(wid, k, rec, cat)
				WikiTpl.set_on(wid, k, true))
		select(""), I18n.t("Delete"))


func _offer_undo(text: String, undo: Callable) -> void:
	if _undo_box == null or not is_instance_valid(_undo_box):
		return
	UI.clear(_undo_box)
	var l := UI.label(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_undo_box.add_child(l)
	_undo_box.add_child(UI.button(I18n.t("Undo"), "rotate-ccw", func() -> void:
		undo.call()
		UI.clear(_undo_box)
		_undo_box.visible = false
		select(key), "Flat"))
	_undo_box.visible = true

# ================================================================ right: the template

func _build_right() -> void:
	UI.clear(_right)
	_undo_box = UI.hbox([], 6)
	_undo_box.visible = false
	_right.add_child(_undo_box)
	if t.is_empty():
		_right.add_child(UI.muted(I18n.t("No template.")))
		return
	var head := UI.hbox([UI.icon_rect(str(t.get("icon", "")) if not str(t.get("icon", "")).is_empty() else "file-text", 20, Color(str(t["color"]))),
		UI.h2(I18n.t(str(t["label"]))), UI.spacer(), UI.muted(I18n.t("%d entries") % WikiTpl.usage(wid, key))], 8)
	_right.add_child(head)
	_tabs = AppTabPages.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var general := UI.scroll(UI.margin(_general(), 10))
	var fields := UI.scroll(UI.margin(_fields(), 10))
	var board := UI.scroll(UI.margin(_board(), 10), true)
	_tabs.add_page("general", I18n.t("General##tab"), "", general)
	_tabs.add_page("fields", I18n.t("Fields"), "", fields)
	_tabs.add_page("board", I18n.t("Tabs##editor"), "", board)
	_tabs.select(_tab_key)
	_tabs.page_changed.connect(func(k: String) -> void: _tab_key = k)
	_right.add_child(_tabs)


func _mark() -> void:
	if not _quiet:
		_timer.start()


func save_now() -> void:
	_timer.stop()
	if t.is_empty() or key.is_empty() or not WikiTpl.exists(wid, key):
		return
	var saved := WikiTpl.save_tpl(wid, t)
	if not saved.is_empty():
		var label_changed := str(saved.get("label", "")) != str(t.get("label", "")) or str(saved.get("icon", "")) != str(t.get("icon", ""))
		t["modified"] = saved.get("modified", false)
		if label_changed:
			t = saved
	_update_clash()


## Save now and draw again (after a change of structure: a field, a tab or a section more or less).
func _restructure() -> void:
	save_now()
	t = WikiTpl.get_tpl(wid, key)
	_fill_tree()
	_build_right()

# ---------------------------------------------------------------- general

func _general() -> Control:
	var grid := UI.grid(2, [])
	grid.add_theme_constant_override("h_separation", UI.s(12))
	grid.add_theme_constant_override("v_separation", UI.s(8))
	var own := not bool(t.get("builtin", false))
	var name := UI.line_edit("", I18n.t(str(t["label"])) if not own else str(t["label"]), func(v: String) -> void:
		t["label"] = v
		_mark())
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var badge := UI.line_edit("", str(t.get("badge", "")), func(v: String) -> void:
		t["badge"] = v.left(3)
		_mark())
	badge.max_length = 3
	badge.custom_minimum_size.x = UI.s(60)
	badge.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var icon_btn := UI.button(str(t.get("icon", "")) if not str(t.get("icon", "")).is_empty() else I18n.t("No symbol (the badge shows)"),
		str(t.get("icon", "")) if not str(t.get("icon", "")).is_empty() else "", Callable(), "")
	icon_btn.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	icon_btn.pressed.connect(func() -> void: _icon_picker(icon_btn))
	var color := UI.color_button(str(t.get("color", WikiTpl.DEFAULT_COLOR)), func(c: Color) -> void:
		t["color"] = "#" + c.to_html(false)
		_mark())
	var swatches := UI.flow([color], 4)
	for hex: String in WikiTpl.COLORS:
		var sw := Button.new()
		sw.custom_minimum_size = UI.sv(20, 20)
		var sb := AppTheme.sb(Color(hex), 4)
		for st: String in ["normal", "hover", "pressed"]:
			sw.add_theme_stylebox_override(st, sb)
		sw.pressed.connect(func() -> void:
			t["color"] = hex
			color.color = Color(hex)
			_mark())
		swatches.add_child(sw)
	var scope := UI.option([[I18n.t("The world"), "world"], [I18n.t("The current campaign"), "campaign"]], str(t.get("scope", "world")), func(v: Variant) -> void:
		t["scope"] = str(v)
		_mark())
	scope.fit_to_longest_item = false
	scope.clip_text = true
	var desc := UI.line_edit(I18n.t("What it is for (shows in “+ New”)"), I18n.t(str(t.get("description", ""))) if not own else str(t.get("description", "")), func(v: String) -> void:
		t["description"] = v
		_mark())
	desc.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var words: Dictionary = t.get("words", {})
	var lang := I18n.language
	var wl := UI.line_edit(I18n.t("Link words, separated by commas"), ", ".join(PackedStringArray(words.get(lang, []))), func(v: String) -> void:
		var list: Array = []
		for p in v.split(",", false):
			var w := WikiTpl.word(p)
			if not w.is_empty() and not list.has(w):
				list.append(w)
		var d: Dictionary = t.get("words", {}).duplicate()
		d[lang] = list
		t["words"] = d
		_mark())
	wl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_clash = UI.muted("", true)
	_clash.add_theme_color_override("font_color", AppTheme.WARNING)
	var combat := UI.toggle(I18n.t("Combat stats"), bool(t.get("combat", false)), func(on: bool) -> void:
		WikiTpl.set_combat(t, on)
		_restructure())
	var family := UI.toggle(I18n.t("Family tree"), bool(t.get("family", false)), func(on: bool) -> void:
		WikiTpl.set_family(t, on)
		_restructure())
	var start := UI.text_edit(str(t.get("start", "")), I18n.t("A new entry starts with this text (Markdown)"), 140, func(v: String) -> void:
		t["start"] = v
		_mark())
	start.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	for row: Array in [["Name", name], ["Badge", badge], ["Symbol", icon_btn], ["Colour", swatches], ["New entries apply to", scope],
			["Description", desc], ["Link words (%s)", UI.vbox([wl, _clash], 2)], ["Switches", UI.flow([combat, family], 16)], ["Start text", start]]:
		var l := UI.label(I18n.t(str(row[0])) if not str(row[0]).contains("%s") else I18n.t("Link words (%s)") % lang)
		l.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		grid.add_child(l)
		var c: Control = row[1]
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(c)
	_update_clash()
	var preview := UI.hbox([UI.muted(I18n.t("In lists:")), _badge_preview()], 8)
	return UI.vbox([grid, preview], 12)


func _badge_preview() -> Control:
	var ic := str(t.get("icon", ""))
	if not ic.is_empty():
		return UI.hbox([UI.icon_rect(ic, 16, Color(str(t["color"]))), UI.label(I18n.t(str(t["label"])))], 6)
	var b := UI.label(str(t.get("badge", "")))
	var p := UI.panel(UI.margin(b, 2, 6, 1), "")
	p.add_theme_stylebox_override("panel", AppTheme.sb(Color(str(t["color"])), 4))
	b.add_theme_color_override("font_color", AppTheme.BG)
	return UI.hbox([p, UI.label(I18n.t(str(t["label"])))], 6)


func _update_clash() -> void:
	if _clash == null or not is_instance_valid(_clash):
		return
	var c := LinkWords.clashes(wid, key)
	if c.is_empty():
		_clash.text = ""
		_clash.visible = false
		return
	var parts := PackedStringArray()
	for w: String in c:
		parts.append("%s → %s" % [w, ", ".join(PackedStringArray((c[w] as Array).map(func(k: Variant) -> String:
			var tt := WikiTpl.get_tpl(wid, str(k))
			return I18n.t(str(tt.get("label", k))) if not tt.is_empty() else str(k))))])
	_clash.text = I18n.t("Also used by: %s. The slash menu then asks which one is meant.") % "; ".join(parts)
	_clash.visible = true


func _icon_picker(btn: Button) -> void:
	var pop := PopupPanel.new()
	var search := UI.search_box(I18n.t("Search …"))
	var grid := GridContainer.new()
	grid.columns = 10
	var names: Array = IconData.names()
	names.sort()
	var fill := func(q: String) -> void:
		UI.clear(grid)
		var none := UI.button("", "x", func() -> void:
			t["icon"] = ""
			pop.hide()
			_restructure(), "Flat", I18n.t("No symbol (the badge shows)"))
		grid.add_child(none)
		for n: String in names:
			if not q.is_empty() and not n.contains(q.to_lower()):
				continue
			var b := UI.icon_button(n, n, func() -> void:
				t["icon"] = n
				pop.hide()
				_restructure(), 18)
			grid.add_child(b)
	search.text_changed.connect(func(q: String) -> void: fill.call(q))
	fill.call("")
	var sc := UI.scroll(grid)
	sc.custom_minimum_size = UI.sv(420, 300)
	pop.add_child(UI.margin(UI.vbox([search, sc], 6), 8))
	pop.popup_hide.connect(pop.queue_free)
	add_child(pop)
	pop.popup(Rect2i(Vector2i(btn.get_screen_position() + Vector2(0, btn.size.y)), Vector2i(UI.s(440), UI.s(360))))
	search.grab_focus.call_deferred()

# ---------------------------------------------------------------- fields

func _fields() -> Control:
	var box := UI.vbox([], 6)
	var fields: Array = t.get("fields", [])
	if fields.is_empty():
		box.add_child(UI.muted(I18n.t("No fields yet. Fields show in the profile box of an entry (long texts, checklists and wares lists get a section of their own)."), true))
	var types: Array = WikiTplStd.TYPES.map(func(x: String) -> Array: return [I18n.t(TYPE_LABELS[x]), x])
	for i in fields.size():
		var f: Dictionary = fields[i]
		var fkey := str(f["key"])
		var builtin := bool(t.get("builtin", false))
		var label := UI.line_edit("", I18n.t(str(f["label"])) if builtin else str(f["label"]), func(v: String) -> void:
			f["label"] = v
			_mark())
		label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var type := UI.option(types, str(f["type"]), func(v: Variant) -> void:
			WikiTpl.set_field_type(t, fkey, str(v))
			_restructure())
		type.custom_minimum_size.x = UI.s(190)
		var idx := i
		var up := UI.icon_button("arrow-up", I18n.t("Up"), func() -> void: _move_field(idx, -1), 13)
		var down := UI.icon_button("arrow-down", I18n.t("Down"), func() -> void: _move_field(idx, 1), 13)
		var rm := UI.icon_button("x", I18n.t("Remove the field (the values stay in the entries)"), func() -> void:
			WikiTpl.remove_field(t, fkey)
			_restructure(), 13)
		label.custom_minimum_size.x = UI.s(120)
		var row := UI.flow([UI.muted(fkey), label, type, up, down, rm], 6)
		row.name = "Field_" + fkey
		if str(f["type"]) in ["select", "wares"]:
			var more := UI.button(I18n.t("Sources & filters"), "chevron-down" if _open_field != fkey else "chevron-up", func() -> void:
				_open_field = "" if _open_field == fkey else fkey
				_restructure(), "Flat")
			row.add_child(more)
		box.add_child(row)
		if _open_field == fkey:
			box.add_child(UI.margin(_sources(f), 8, 24, 4))
	box.add_child(UI.button(I18n.t("+ Field"), "", func() -> void:
		UI.prompt(self, I18n.t("New field"), I18n.t("Name"), "", func(name: String) -> void:
			if name.strip_edges().is_empty():
				return
			WikiTpl.add_field(t, name, "text")
			_restructure()), "Flat"))
	return box


func _move_field(i: int, delta: int) -> void:
	var fields: Array = t["fields"]
	var j := clampi(i + delta, 0, fields.size() - 1)
	if j == i:
		return
	var f: Dictionary = fields[i]
	fields.remove_at(i)
	fields.insert(j, f)
	_restructure()


## Sources & filters of a select / wares field, with the flags and a live preview.
func _sources(f: Dictionary) -> Control:
	var box := UI.vbox([], 6)
	var flags := UI.flow([], 12)
	if str(f["type"]) == "select":
		flags.add_child(UI.check(I18n.t("Several values"), bool(f.get("multi", false)), func(on: bool) -> void:
			f["multi"] = on
			_mark()))
		var mx := UI.spin(0, 50, 1, float(f.get("max", 0)), func(v: float) -> void:
			f["max"] = int(v)
			_mark())
		flags.add_child(UI.hbox([UI.label(I18n.t("At most (0 = any)")), mx], 4))
		flags.add_child(UI.check(I18n.t("Free values allowed"), bool(f.get("add_option", false)), func(on: bool) -> void:
			f["add_option"] = on
			_mark()))
		flags.add_child(UI.check(I18n.t("“+ New” makes an entry"), bool(f.get("create", false)), func(on: bool) -> void:
			f["create"] = on
			_mark()))
	box.add_child(flags)
	var sources: Array = f.get("sources", [])
	for i in sources.size():
		box.add_child(_source_row(f, sources, i))
	var kinds: Array = []
	for k: String in WikiSource.KINDS:
		kinds.append([I18n.t(KIND_LABELS[k]), "plus", func() -> void:
			var s := {"kind": k}
			match k:
				"options":
					s["options"] = []
				"wiki":
					s.merge({"templates": [], "categories": [], "where": []})
				"smart":
					s.merge({"folder": "", "where": []})
				"compendium":
					s.merge({"types": [], "where": []})
				"library":
					s.merge({"kinds": [], "where": []})
			sources.append(s)
			f["sources"] = sources
			_restructure()])
	box.add_child(UI.button(I18n.t("+ Source"), "", func() -> void: UI.context_menu(self, kinds), "Flat"))
	# live preview
	save_now()
	var ctx := WikiSource.Ctx.new(wid, WorldContext.campaign_id(wid), {}, t)
	var cands := WikiSource.candidates(ctx, f, "", 12)
	var names := PackedStringArray(cands.map(func(c: Dictionary) -> String: return str(c["label"])))
	var prev := UI.muted(I18n.t("Preview: %s") % (", ".join(names) + (" …" if cands.size() >= 12 else "")) if not names.is_empty() else I18n.t("Preview: nothing to choose yet."), true)
	prev.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	prev.name = "Preview"
	box.add_child(prev)
	return UI.panel(UI.margin(box, 10), "Card")


func _source_row(f: Dictionary, sources: Array, i: int) -> Control:
	var s: Dictionary = sources[i]
	var kind := str(s["kind"])
	var head := UI.hbox([UI.label(I18n.t(KIND_LABELS.get(kind, kind)), "Bold"), UI.spacer(), UI.icon_button("x", I18n.t("Remove the source"), func() -> void:
		sources.remove_at(i)
		_restructure(), 12)], 6)
	var box := UI.vbox([head], 4)
	match kind:
		"options":
			var opts: Array = s.get("options", [])
			var list := UI.vbox([], 2)
			for j in opts.size():
				var o: Array = opts[j]
				var le := UI.line_edit(I18n.t("Option"), I18n.t(str(o[1])) if bool(t.get("builtin", false)) else str(o[1]), func(v: String) -> void:
					o[1] = v
					if str(o[0]).is_empty():
						o[0] = WikiTpl.safe_key(v)
					_mark())
				le.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				var jj := j
				list.add_child(UI.hbox([le, UI.icon_button("x", I18n.t("Remove"), func() -> void:
					opts.remove_at(jj)
					_restructure(), 12)], 4))
			box.add_child(list)
			box.add_child(UI.button(I18n.t("+ Option"), "", func() -> void:
				UI.prompt(self, I18n.t("New option"), I18n.t("Name"), "", func(v: String) -> void:
					if not v.strip_edges().is_empty():
						opts.append([WikiTpl.safe_key(v), v.strip_edges()])
						s["options"] = opts
						_restructure()), "Flat"))
		"wiki":
			var chosen: Array = s.get("templates", [])
			var flow := UI.flow([], 6)
			for k: String in WikiTpl.keys(wid):
				var kk := k
				flow.add_child(UI.check(I18n.t(str(WikiTpl.get_tpl(wid, k)["label"])), chosen.has(k), func(on: bool) -> void:
					if on and not chosen.has(kk):
						chosen.append(kk)
					elif not on:
						chosen.erase(kk)
					s["templates"] = chosen
					_mark()))
			box.add_child(UI.muted(I18n.t("Templates (none ticked = all):")))
			box.add_child(flow)
			box.add_child(_conditions(s))
		"smart":
			box.add_child(_smart_choice(s))
			box.add_child(_conditions(s))
		"compendium":
			var chosen: Array = s.get("types", [])
			var flow := UI.flow([], 6)
			for ty: String in Compendium.TYPES:
				var tt := ty
				flow.add_child(UI.check(Compendium.type_label(ty), chosen.has(ty), func(on: bool) -> void:
					if on and not chosen.has(tt):
						chosen.append(tt)
					elif not on:
						chosen.erase(tt)
					s["types"] = chosen
					_mark()))
			box.add_child(flow)
		"library":
			var chosen: Array = s.get("kinds", [])
			var flow := UI.flow([], 6)
			for lk: String in Model.LIBRARY_KINDS:
				var kk := lk
				flow.add_child(UI.check(I18n.t(lk.capitalize()), chosen.has(lk), func(on: bool) -> void:
					if on and not chosen.has(kk):
						chosen.append(kk)
					elif not on:
						chosen.erase(kk)
					s["kinds"] = chosen
					_mark()))
			box.add_child(flow)
	return UI.panel(UI.margin(box, 8), "Card")


## The folder of a smart folder source: every smart folder of the world, grouped by category (a heading per category; a
## folder may collect another category than the field's template, so all are offered). The chosen folder's rules below.
func _smart_choice(s: Dictionary) -> Control:
	var folders := WikiSmart.list(wid)
	var have := str(s.get("folder", ""))
	if folders.is_empty() and have.is_empty():
		var none := UI.muted(I18n.t("This world has no smart folders yet: make one in the wiki list (right-click a category)."), true)
		none.name = "SmartFolderNone"
		return none
	var o := OptionButton.new()
	o.name = "SmartFolder"
	o.focus_mode = Control.FOCUS_NONE
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	o.add_item(I18n.t("Choose a smart folder …"))
	o.set_item_metadata(0, "")
	var chosen := {}
	for c: Dictionary in WikiTpl.categories(wid):
		var mine := folders.filter(func(f: Dictionary) -> bool: return str(f["category"]) == str(c["id"]))
		if mine.is_empty():
			continue
		o.add_separator(I18n.t(str(c["label"])))
		for f: Dictionary in mine:
			o.add_icon_item(UI.icon(WikiSmart.icon_of(f), 14, AppTheme.MUTED), str(f["name"]))
			var i := o.item_count - 1
			o.set_item_metadata(i, str(f["id"]))
			o.set_item_tooltip(i, WikiSmart.describe(wid, f))
			if str(f["id"]) == have:
				o.select(i)
				chosen = f
	if not have.is_empty() and chosen.is_empty():
		o.add_item(I18n.t("Missing smart folder"))       # deleted (or of a deleted category): it offers nothing
		o.set_item_metadata(o.item_count - 1, have)
		o.select(o.item_count - 1)
	elif have.is_empty():
		o.select(0)
	o.item_selected.connect(func(i: int) -> void:
		var id := str(o.get_item_metadata(i))
		if id != str(s.get("folder", "")):
			s["folder"] = id
			_restructure.call_deferred())               # not inside the button's own signal; the preview follows
	var box := UI.vbox([o], 2)
	if not chosen.is_empty():
		var rules := UI.muted(WikiSmart.describe(wid, chosen), true)
		rules.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(rules)
	return box


## Filter conditions of a wiki source: field · op · value (a value, this entry, a field of this entry, the campaign).
func _conditions(s: Dictionary) -> Control:
	var where: Array = s.get("where", [])
	s["where"] = where
	var box := UI.vbox([], 3)
	var ops: Array = WikiSource.OPS.filter(func(o: String) -> bool: return not o in ["range", "source"]).map(func(o: String) -> Array: return [I18n.t(OP_LABELS[o]), o])
	for i in where.size():
		var c: Dictionary = where[i]
		var fld := UI.line_edit(I18n.t("Field (key)"), str(c.get("field", "")), func(v: String) -> void:
			c["field"] = v.strip_edges()
			_mark())
		fld.custom_minimum_size.x = UI.s(110)
		var op := UI.option(ops, str(c.get("op", "is")), func(v: Variant) -> void:
			c["op"] = str(v)
			_mark())
		var val: Variant = c.get("value", "")
		var mode := "value"
		var text := str(val)
		if val is Dictionary:
			if bool((val as Dictionary).get("this", false)):
				mode = "this"
			elif bool((val as Dictionary).get("campaign", false)):
				mode = "campaign"
			elif (val as Dictionary).has("field"):
				mode = "field"
				text = str(val["field"])
		var le := UI.line_edit(I18n.t("Value"), text if mode in ["value", "field"] else "")
		le.custom_minimum_size.x = UI.s(120)
		le.editable = mode in ["value", "field"]
		var modes := UI.option([[I18n.t("Value"), "value"], [I18n.t("This entry"), "this"], [I18n.t("Field of this entry"), "field"], [I18n.t("Current campaign"), "campaign"]], mode)
		var store := func() -> void:
			var m := str(UI.option_value(modes))
			le.editable = m in ["value", "field"]
			match m:
				"this":
					c["value"] = {"this": true}
				"campaign":
					c["value"] = {"campaign": true}
				"field":
					c["value"] = {"field": le.text.strip_edges()}
				_:
					c["value"] = le.text.strip_edges()
			_mark()
		modes.item_selected.connect(func(_i: int) -> void: store.call())
		le.text_changed.connect(func(_x: String) -> void: store.call())
		for x: Control in [fld, le]:
			(x as LineEdit).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var ii := i
		box.add_child(UI.hbox([fld, op, modes, le, UI.icon_button("x", I18n.t("Remove"), func() -> void:
			where.remove_at(ii)
			_restructure(), 12)], 4))
	box.add_child(UI.button(I18n.t("+ Filter"), "", func() -> void:
		where.append({"field": "", "op": "is", "value": ""})
		_restructure(), "Flat"))
	return box

# ---------------------------------------------------------------- tabs board

func _board() -> Control:
	var row := UI.hbox([], 10)
	row.name = "Board"
	var tab_items: Array = [[I18n.t("Hidden##section"), ""]]
	for tab: Array in t["tabs"]:
		tab_items.append([I18n.t(str(tab[1])), str(tab[0])])
	var tabs: Array = t["tabs"]
	for i in tabs.size():
		row.add_child(_column(tabs[i], i, tab_items))
	row.add_child(_column(["", "Hidden##section", false], -1, tab_items))
	var add := UI.vbox([UI.button(I18n.t("+ Tab"), "", func() -> void:
		UI.prompt(self, I18n.t("New tab"), I18n.t("Name"), "", func(name: String) -> void:
			if not name.strip_edges().is_empty():
				WikiTpl.add_tab(t, name)
				_restructure()), "Flat"),
		UI.button(I18n.t("+ Section"), "", _add_section_menu, "Flat")], 4)
	row.add_child(add)
	return row


func _column(tab: Array, index: int, tab_items: Array) -> Control:
	var tkey := str(tab[0])
	var box := UI.vbox([], 6)
	box.custom_minimum_size.x = UI.s(220)
	var head := UI.hbox([], 4)
	if index >= 0:
		var name := UI.line_edit("", I18n.t(str(tab[1])) if bool(t.get("builtin", false)) else str(tab[1]), func(v: String) -> void:
			tab[1] = v
			_mark())
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(name)
		var eye := UI.icon_button("eye-off" if bool(tab[2]) else "eye", I18n.t("Hidden on every entry") if bool(tab[2]) else I18n.t("Shown (click to hide the tab)"), func() -> void:
			tab[2] = not bool(tab[2])
			_restructure(), 13)
		eye.name = "TabEye_" + tkey
		head.add_child(eye)
		head.add_child(UI.icon_button("arrow-left", I18n.t("Move left"), func() -> void: _move_tab(index, -1), 12))
		head.add_child(UI.icon_button("arrow-right", I18n.t("Move right"), func() -> void: _move_tab(index, 1), 12))
		head.add_child(UI.icon_button("x", I18n.t("Remove the tab (its sections go to the first tab)"), func() -> void:
			if WikiTpl.remove_tab(t, tkey):
				_restructure(), 12))
	else:
		head.add_child(UI.label(I18n.t("Hidden##section"), "Bold"))
	box.add_child(head)
	var secs: Array = (t["sections"] as Array).filter(func(s: Array) -> bool: return str(s[1]) == tkey)
	for s: Array in secs:
		var skey := str(s[0])
		var items := tab_items if not WikiTpl.is_locked(t, skey) else tab_items.slice(1)
		var sel := UI.option(items, tkey, func(v: Variant) -> void:
			if WikiTpl.move_section(t, skey, str(v)):
				_restructure())
		sel.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		sel.tooltip_text = I18n.t("Put the section into another tab")
		var info := WikiTplStd.section_info(skey)
		var removable := not WikiTpl.is_locked(t, skey) and not skey in ["combat", "family"] and (skey.begins_with("via:") or WikiTplStd.POOL.has(skey))
		var card_head := UI.hbox([UI.label(I18n.t(WikiTpl.section_label(t, skey))), UI.spacer()], 4)
		card_head.get_child(0).auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		(card_head.get_child(0) as Label).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		(card_head.get_child(0) as Label).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card_head.add_child(UI.icon_button("arrow-up", I18n.t("Up"), func() -> void: _move_section_order(skey, -1), 11))
		card_head.add_child(UI.icon_button("arrow-down", I18n.t("Down"), func() -> void: _move_section_order(skey, 1), 11))
		if removable:
			card_head.add_child(UI.icon_button("x", I18n.t("Remove the section"), func() -> void:
				t["sections"] = (t["sections"] as Array).filter(func(x: Array) -> bool: return str(x[0]) != skey)
				_restructure(), 11))
		var kind_text := I18n.t({"text": "Text", "secret": "GM only", "combat": "Combat", "computed": "Gathered by itself", "relations": "Relations##tab", "embed": "From the app"}.get(str(info[2]) if not info.is_empty() else ("text" if skey.begins_with("f:") else "computed"), ""))
		var card := UI.panel(UI.margin(UI.vbox([card_head, _plain(UI.muted(kind_text)), sel], 3), 8), "Card")
		card.name = "Card_" + skey.replace(":", "_")
		box.add_child(card)
	var p := UI.panel(UI.margin(box, 8), "")
	p.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE2, 8))
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return p


func _plain(l: Label) -> Label:
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l


func _move_tab(i: int, delta: int) -> void:
	var tabs: Array = t["tabs"]
	var j := clampi(i + delta, 0, tabs.size() - 1)
	if j == i:
		return
	var x: Array = tabs[i]
	tabs.remove_at(i)
	tabs.insert(j, x)
	_restructure()


## Order of a section among the sections of its tab.
func _move_section_order(skey: String, delta: int) -> void:
	var secs: Array = t["sections"]
	var i := -1
	for k in secs.size():
		if str(secs[k][0]) == skey:
			i = k
	if i < 0:
		return
	var tab := str(secs[i][1])
	var j := i + delta
	while j >= 0 and j < secs.size() and str(secs[j][1]) != tab:
		j += delta
	if j < 0 or j >= secs.size():
		return
	var x: Array = secs[i]
	secs[i] = secs[j]
	secs[j] = x
	_restructure()


func _add_section_menu() -> void:
	var have: Array = (t["sections"] as Array).map(func(s: Array) -> String: return str(s[0]))
	var items: Array = []
	for skey: String in WikiTplStd.POOL:
		if have.has(skey):
			continue
		var info := WikiTplStd.section_info(skey)
		items.append([I18n.t(str(info[1])), "plus", func() -> void:
			(t["sections"] as Array).append([skey, str(t["tabs"][0][0])])
			_restructure()])
	items.append(null)
	items.append([I18n.t("Entries that name this one …"), "link", _add_via])
	UI.context_menu(self, items)


## A computed section of its own: the entries of a template whose field names this entry.
func _add_via() -> void:
	var tpl_opt := UI.option(WikiTpl.keys(wid).map(func(k: String) -> Array: return [I18n.t(str(WikiTpl.get_tpl(wid, k)["label"])), k]), null)
	var field_opt := UI.option([], null)
	var fill := func(k: String) -> void:
		var items: Array = []
		for f: Dictionary in WikiTpl.get_tpl(wid, k).get("fields", []):
			if str(f["type"]) == "select":
				items.append([I18n.t(str(f["label"])), str(f["rel"]) if not str(f.get("rel", "")).is_empty() else str(f["key"])])
		UI.option_set_items(field_opt, items, null)
	tpl_opt.item_selected.connect(func(_i: int) -> void: fill.call(str(UI.option_value(tpl_opt))))
	fill.call(str(UI.option_value(tpl_opt)))
	UI.dialog(self, I18n.t("Entries that name this one"), UI.vbox([UI.label(I18n.t("Template")), tpl_opt, UI.label(I18n.t("Field")), field_opt], 6), func() -> void:
		var k := str(UI.option_value(tpl_opt))
		var fk := str(UI.option_value(field_opt))
		if k.is_empty() or fk.is_empty():
			return
		(t["sections"] as Array).append(["via:%s.%s" % [k, fk], str(t["tabs"][0][0])])
		_restructure(), I18n.t("Add"), 360)
