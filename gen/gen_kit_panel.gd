class_name GenKitPanel
extends HSplitContainer
## Editor of an own generator (GenKit): left its name, what it is saved as and its rows, right a trial that follows every
## change. A click on a row opens it; the grip moves it. Everything is kept at once.

signal done
signal open_list(id: String)
signal copied(id: String)

const SAVE_AS := [["", "Note"], ["npc", "NPC"], ["location", "Location##wiki"], ["shop", "Shop"], ["item", "Item"], ["faction", "Faction"], ["quest", "Quest"], ["clue", "Clue##wiki"]]
const LABEL := 108.0

var def: Dictionary = {}
var _name: LineEdit
var _icon: Button
var _save_as: OptionButton
var _rows: VBoxContainer
var _open := ""                              # id of the row that is unfolded
var _card: GenCard
var _probe: Dictionary = {}
var _seed := 0
var _timer: Timer
var _dirty := false
var _dragged: Control


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split_offset = UI.s(620)
	_icon = UI.icon_button("wand-sparkles", I18n.t("Symbol"), func() -> void: IconPicker.open(_icon, func(n: String) -> void:
		def["icon"] = n
		_icon.icon = UI.icon(n, 20)
		_touch(false)), 20)
	_name = UI.line_edit(I18n.t("Name"), "", func(t: String) -> void:
		def["name"] = t.strip_edges() if not t.strip_edges().is_empty() else I18n.t("New generator")
		_touch(false))
	_name.name = "KitName"
	_name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_save_as = UI.option(SAVE_AS.map(func(p: Array) -> Array: return [I18n.t(str(p[1])), p[0]]), "", func(v: Variant) -> void:
		def["save"] = str(v)
		_touch(false))
	_save_as.tooltip_text = I18n.t("What a result becomes when you save it")
	var ready_btn := UI.primary(I18n.t("Done"), "check", func() -> void: done.emit())
	ready_btn.name = "KitDone"
	var head := UI.hbox([_icon, _name, UI.label(I18n.t("Save as##gen"), "Muted"), _save_as, UI.icon_button("ellipsis", I18n.t("More"), _menu), ready_btn], 6)
	_rows = UI.vbox([], 6)
	_rows.name = "KitRows"
	var add := UI.button(I18n.t("Add a row"), "plus", _add_menu)
	add.name = "AddRow"
	var hint := UI.muted(I18n.t("List, dice, pattern, another generator or fixed text"), true)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var body := UI.scroll(UI.margin(UI.vbox([_rows, UI.hbox([add, hint], 8)], 10), 0, 0, 0))
	var left := UI.panel(UI.vbox([head, UI.sep(), body], 10), "Card")
	left.custom_minimum_size.x = UI.s(420)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 1.5
	add_child(left)
	_card = GenCard.new()
	_card.compact = true
	_card.marks = false
	_card.bare = true
	var again := UI.button(I18n.t("Once more"), "refresh-cw", func() -> void:
		_seed = GenEngine.new_seed()
		try_out())
	again.name = "Again"
	again.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var right := UI.panel(UI.vbox([UI.label(I18n.t("Trial##gen").to_upper(), "Small"), UI.scroll(_card), again], 10), "Card")
	right.custom_minimum_size.x = UI.s(280)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(right)
	split_offset = 0
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = 0.5
	_timer.timeout.connect(save_now)
	add_child(_timer)
	GenLists.hub().changed.connect(func() -> void:
		if is_visible_in_tree() and not def.is_empty():
			_fill()
			try_out())


func _exit_tree() -> void:
	save_now()


func show_def(id: String) -> void:
	def = GenKit.get_def(id).duplicate(true)
	def["name"] = GenEngine.loc(def["name"])
	_name.text = str(def["name"])
	_icon.icon = UI.icon(str(def["icon"]), 20)
	UI.option_select(_save_as, str(def["save"]))
	_open = ""
	_seed = GenEngine.new_seed()
	_fill()
	try_out()


func _touch(trial := true) -> void:
	_dirty = true
	_timer.start()
	if trial:
		try_out()


func save_now() -> void:
	if _dirty and not def.is_empty():
		_dirty = false
		GenKit.save(def)


func try_out() -> void:
	_probe = GenKit.generate({"def": GenKit.clean(def)}, _seed)
	if _probe.is_empty() or (_probe["fields"] as Array).is_empty():
		_card.show_result({})
		return
	_card.show_result(_probe)


func _menu() -> void:
	UI.context_menu(self, [
		[I18n.t("Duplicate"), "copy", func() -> void:
			save_now()
			copied.emit(str(GenKit.duplicate_def(str(def["id"])).get("id", "")))],
		null,
		[I18n.t("Delete generator"), "trash-2", func() -> void:
			save_now()
			var back := GenKit.get_def(str(def["id"])).duplicate(true)
			def = {}
			GenKit.remove(str(back["id"]))
			App.offer(I18n.t("Generator “%s” deleted.") % GenEngine.loc(back["name"]), I18n.t("Undo"), GenKit.save.bind(back))]])

# ================================================================ rows

func _add_menu() -> void:
	UI.context_menu(self, GenKit.KINDS.map(func(k: Array) -> Array: return [I18n.t(str(k[1])), str(k[2]), func() -> void: add_row(str(k[0]))]))


func add_row(kind: String) -> void:
	var start := {"kind": kind, "label": I18n.t("New row")}
	match kind:
		"dice":
			start["dice"] = "2d6"
		"gen":
			start.merge({"gen": "npc", "part": "name"})
		"list":
			start["list"] = str(_lists()[0][1]) if not _lists().is_empty() else ""
	var row := GenKit.clean_row(start)
	(def["rows"] as Array).append(row)
	_open = str(row["id"])
	_fill()
	_touch()


func _fill() -> void:
	UI.clear(_rows)
	for row: Dictionary in def.get("rows", []):
		_rows.add_child(_row(row))
	if (def.get("rows", []) as Array).is_empty():
		_rows.add_child(UI.muted(I18n.t("A result is made of rows: “Name”, “Captain”, “Cargo”. Add the first one."), true))


func _row(row: Dictionary) -> Control:
	var id := str(row["id"])
	var open := id == _open
	var grip := UI.icon_rect("grip-vertical", 16, AppTheme.FAINT)
	grip.mouse_filter = Control.MOUSE_FILTER_STOP
	grip.mouse_default_cursor_shape = Control.CURSOR_VSIZE
	grip.tooltip_text = I18n.t("Drag to move the row")
	var kind: Array = GenKit.KINDS.filter(func(k: Array) -> bool: return k[0] == row["kind"])[0]
	var label := UI.label(GenEngine.loc(row["label"]))
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.custom_minimum_size.x = UI.s(112)
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var src := UI.label(GenKit.row_text(row).replace("\n", " "), "Muted")
	src.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	src.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	src.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	src.clip_text = true
	var line := UI.hbox([grip, UI.icon_rect(_row_icon(row), 16, AppTheme.MUTED), label, src], 8)
	if str(def["title"]) == id or (str(def["title"]).is_empty() and def["rows"][0] == row):
		line.add_child(_sign("tag", I18n.t("Names the result")))
	if int(row["chance"]) < 100:
		var c := UI.label("%d %%" % row["chance"], "Small")
		c.tooltip_text = I18n.t("Only comes up sometimes")
		line.add_child(c)
	if row["gm"]:
		line.add_child(_sign("eye-off", I18n.t("Only for you: players never see this line")))
	line.add_child(UI.label(I18n.t(str(kind[1])), "Small"))
	var pen := UI.icon_button("chevron-up" if open else "pencil", I18n.t("Close") if open else I18n.t("Change this row"), func() -> void: open_row("" if open else id), 15)
	pen.name = "Edit"
	line.add_child(pen)
	line.add_child(UI.icon_button("trash-2", I18n.t("Take the row out"), func() -> void: remove_row(id), 15))
	line.mouse_filter = Control.MOUSE_FILTER_STOP
	line.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	line.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and not mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			open_row("" if open else id)
		elif mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_RIGHT:
			_row_menu(id))
	var box := UI.vbox([line], 10)
	if open:
		box.add_child(UI.sep())
		box.add_child(_form(row, label, src))
	var frame := UI.panel(box, "Inset")
	frame.name = "Row_" + id
	frame.set_meta("row", id)
	grip.gui_input.connect(_on_grip.bind(frame))
	return frame


func _row_icon(row: Dictionary) -> String:
	match str(row["kind"]):
		"list":
			return "list"
		"dice":
			return "dices"
		"gen":
			for s: Array in GenKit.SOURCES:
				if s[0] == row["gen"]:
					return str(s[2])
			return GenKit.icon_of(str(row["gen"]).substr(4)) if str(row["gen"]).begins_with("own:") else "table"
		"pattern":
			return "type"
	return "pencil"


func _sign(icon: String, tip: String) -> Control:
	var r := UI.icon_rect(icon, 14, AppTheme.FAINT)
	r.tooltip_text = tip
	r.mouse_filter = Control.MOUSE_FILTER_STOP
	return r


func open_row(id: String) -> void:
	_open = id
	_fill()


func _index(id: String) -> int:
	var rows: Array = def["rows"]
	for i in rows.size():
		if rows[i]["id"] == id:
			return i
	return -1


func remove_row(id: String) -> void:
	var i := _index(id)
	if i < 0:
		return
	var row: Dictionary = def["rows"][i]
	(def["rows"] as Array).remove_at(i)
	_fill()
	_touch()
	App.offer(I18n.t("Row “%s” taken out.") % GenEngine.loc(row["label"]), I18n.t("Undo"), func() -> void:
		if not def.is_empty() and _index(id) < 0:
			(def["rows"] as Array).insert(mini(i, (def["rows"] as Array).size()), row)
			_fill()
			_touch())


func move_row(id: String, to: int) -> void:
	var rows: Array = def["rows"]
	var i := _index(id)
	to = clampi(to, 0, rows.size() - 1)
	if i < 0 or i == to:
		return
	var row: Dictionary = rows[i]
	rows.remove_at(i)
	rows.insert(to, row)
	_fill()
	_touch()


func _row_menu(id: String) -> void:
	var i := _index(id)
	UI.context_menu(self, [
		[I18n.t("Up"), "arrow-up", func() -> void: move_row(id, i - 1), {"disabled": i <= 0}],
		[I18n.t("Down"), "arrow-down", func() -> void: move_row(id, i + 1), {"disabled": i >= (def["rows"] as Array).size() - 1}],
		[I18n.t("Duplicate"), "copy", func() -> void:
			var c: Dictionary = (def["rows"][i] as Dictionary).duplicate(true)
			c["id"] = ""
			(def["rows"] as Array).insert(i + 1, GenKit.clean_row(c))
			_fill()
			_touch()],
		null,
		[I18n.t("Take the row out"), "trash-2", func() -> void: remove_row(id)]])


## The grip: the row follows the pointer and changes places with its neighbours.
func _on_grip(e: InputEvent, frame: Control) -> void:
	var mb := e as InputEventMouseButton
	if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			_dragged = frame
			frame.modulate.a = 0.6
		elif _dragged != null:
			_dragged.modulate.a = 1.0
			_dragged = null
			var order: Array = _rows.get_children().map(func(c: Node) -> String: return str(c.get_meta("row", "")))
			var was := JSON.stringify((def["rows"] as Array).map(func(r: Dictionary) -> String: return r["id"]))
			(def["rows"] as Array).sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return order.find(a["id"]) < order.find(b["id"]))
			if was != JSON.stringify(order):
				_fill.call_deferred()
				_touch()
	elif e is InputEventMouseMotion and _dragged != null:
		var y := _rows.get_local_mouse_position().y
		var at := _dragged.get_index()
		if at > 0 and y < (_rows.get_child(at - 1) as Control).get_rect().get_center().y:
			_rows.move_child(_dragged, at - 1)
		elif at < _rows.get_child_count() - 1 and y > (_rows.get_child(at + 1) as Control).get_rect().get_center().y:
			_rows.move_child(_dragged, at + 1)

# ================================================================ the open row

func _form(row: Dictionary, label: Label, src: Label) -> Control:
	var id := str(row["id"])
	var said := func() -> void:              # the line above follows while typing
		label.text = GenEngine.loc(row["label"])
		src.text = GenKit.row_text(row).replace("\n", " ")
		_touch()
	var name := UI.line_edit(I18n.t("e.g. Captain"), GenEngine.loc(row["label"]), func(t: String) -> void:
		row["label"] = t.strip_edges()
		said.call())
	name.name = "RowLabel"
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var kind := UI.option(GenKit.KINDS.map(func(k: Array) -> Array: return [I18n.t(str(k[1])), k[0]]), row["kind"], func(v: Variant) -> void:
		row["kind"] = str(v)
		_fill()
		_touch())
	kind.name = "RowKind"
	var box := UI.vbox([UI.form_row(I18n.t("Label##gen"), name, LABEL), UI.form_row(I18n.t("Comes from"), kind, LABEL)], 8)
	match str(row["kind"]):
		"pattern", "text":
			var t := UI.text_edit(GenEngine.loc(row["text"]), "", 62)
			t.name = "RowText"
			t.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			t.text_changed.connect(func() -> void:
				row["text"] = t.text
				said.call())
			box.add_child(UI.form_row(I18n.t("Text"), t, LABEL))
			if row["kind"] == "pattern":
				var put := UI.button(I18n.t("Insert …"), "plus", func() -> void: _insert_menu(row, t), "Flat")
				var tip := UI.muted(I18n.t("Lists, generators, dice such as 2d6 and other rows such as {Name} are filled in."), true)
				tip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				box.add_child(UI.form_row("", UI.hbox([put, tip], 6), LABEL))
		"list":
			_list_form(row, box, said)
		"dice":
			var d := UI.line_edit("4d10+20", str(row["dice"]))
			d.name = "RowDice"
			d.text_changed.connect(func(t: String) -> void:
				d.modulate = Color.WHITE if LootTables.valid_amount(t) else Color(AppTheme.WARNING, 1.0)
				row["dice"] = t.strip_edges()
				said.call())
			var t := UI.line_edit(I18n.t("e.g. {n} tons"), GenEngine.loc(row["text"]), func(v: String) -> void:
				row["text"] = v
				said.call())
			t.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			t.tooltip_text = I18n.t("{n} stands for what was rolled")
			box.add_child(UI.form_row(I18n.t("Dice"), d, LABEL))
			box.add_child(UI.form_row(I18n.t("Text with it"), t, LABEL))
		"gen":
			_gen_form(row, box)
	var chance := UI.spin(1, 100, 1, float(row["chance"]), func(v: float) -> void:
		row["chance"] = int(v)
		_touch(), " %")
	chance.name = "RowChance"
	chance.tooltip_text = I18n.t("How often this row is part of the result at all")
	chance.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var gm := UI.toggle(I18n.t("Only for you"), bool(row["gm"]), func(on: bool) -> void:
		row["gm"] = on
		_fill()
		_touch())
	gm.name = "RowGm"
	gm.tooltip_text = I18n.t("Only for you: players never see this line")
	var first: bool = def["rows"][0] == row
	var titles := UI.toggle(I18n.t("Names the result"), str(def["title"]) == id or (str(def["title"]).is_empty() and first), func(on: bool) -> void:
		def["title"] = id if on and not first else ""
		_fill()
		_touch())
	var opts := UI.flow([chance, gm, titles], 12)
	box.add_child(UI.form_row(I18n.t("Comes up"), opts, LABEL))
	return box


func _lists() -> Array:
	var out: Array = []
	for from: String in ["own", "pack", "base"]:
		for l: Dictionary in GenLists.all():
			if l["from"] == from and not bool(l["fixed"]) and l["mode"] != "culture":
				out.append([str(l["name"]) + ("  ·  " + I18n.t("own##list") if from == "own" else "  ·  " + str(l["pack"]) if from == "pack" else ""), l["id"]])
	return out


func _list_form(row: Dictionary, box: VBoxContainer, said: Callable) -> void:
	var items := _lists()
	if GenLists.get_list(str(row["list"])).is_empty():
		items.push_front([I18n.t("Choose a list …"), row["list"]])
	var o := UI.option(items, row["list"], func(v: Variant) -> void:
		row["list"] = str(v)
		row["group"] = ""
		_fill()
		_touch())
	o.name = "RowList"
	o.fit_to_longest_item = false
	o.clip_text = true
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var look := UI.icon_button("external-link", I18n.t("Open this list"), func() -> void: open_list.emit(str(row["list"])), 15)
	var fresh := UI.icon_button("list-plus", I18n.t("New list for this row …"), func() -> void:
		UI.prompt(self, I18n.t("New list"), I18n.t("Name"), GenEngine.loc(row["label"]), func(t: String) -> void:
			if not t.strip_edges().is_empty():
				row["list"] = GenLists.create_list({"name": t.strip_edges(), "mode": "free"})
				_touch()
				save_now()
				open_list.emit(str(row["list"]))), 15)
	box.add_child(UI.form_row(I18n.t("List##gen"), UI.hbox([o, look, fresh], 4), LABEL))
	var l := GenLists.get_list(str(row["list"]))
	var groups := GenLists.group_items(l) if not l.is_empty() else []
	if groups.is_empty() and not l.is_empty():       # free words: what the entries say
		var seen := {}
		for r: Dictionary in GenLists.rows(str(l["id"])):
			if not str(r["group"]).is_empty():
				seen[r["group"]] = true
		groups = seen.keys().map(func(g: String) -> Array: return [g, g])
	if not groups.is_empty():
		var g := UI.option([[I18n.t("All##groups"), ""]] + groups, row["group"], func(v: Variant) -> void:
			row["group"] = str(v)
			_touch())
		g.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(UI.form_row(I18n.t("Group##gen"), g, LABEL))
	var n := UI.line_edit("1", str(row["count"]))
	n.name = "RowCount"
	n.custom_minimum_size.x = UI.s(80)
	n.tooltip_text = I18n.t("How many entries: a number (2) or dice (1d4). More than one becomes a list.")
	n.text_changed.connect(func(t: String) -> void:
		n.modulate = Color.WHITE if LootTables.valid_amount(t) else Color(AppTheme.WARNING, 1.0)
		if LootTables.valid_amount(t):
			row["count"] = t.strip_edges()
			said.call())
	box.add_child(UI.form_row(I18n.t("How many"), n, LABEL))


func _gen_form(row: Dictionary, box: VBoxContainer) -> void:
	var items: Array = GenKit.SOURCES.map(func(s: Array) -> Array: return [I18n.t(str(s[1])), s[0]])
	for d: Dictionary in GenKit.all():
		if d["id"] != def["id"]:
			items.append([GenEngine.loc(d["name"]), "own:" + str(d["id"])])
	for t: Dictionary in GenTables.list():
		items.append([I18n.t("Roll table: %s") % str(t["name"]), "table:" + str(t["id"])])
	var gen := str(row["gen"])
	if not items.any(func(i: Array) -> bool: return i[1] == gen):
		items.push_front([I18n.t("Choose a generator …"), gen])
	var o := UI.option(items, gen, func(v: Variant) -> void:
		row["gen"] = str(v)
		row["part"] = ""
		row["opts"] = {}
		_fill()
		_touch())
	o.name = "RowGen"
	o.fit_to_longest_item = false
	o.clip_text = true
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	box.add_child(UI.form_row(I18n.t("Generator"), o, LABEL))
	var parts: Array = []
	if gen.begins_with("own:"):
		parts = (GenKit.get_def(gen.substr(4)).get("rows", []) as Array).map(func(r: Dictionary) -> Array: return [GenEngine.loc(r["label"]), r["id"]])
	for s: Array in GenKit.SOURCES:
		if s[0] == gen:
			parts = (s[3] as Array).map(func(p: Array) -> Array: return [I18n.t(str(p[1])), p[0]])
	if not parts.is_empty():
		var p := UI.option([[I18n.t("The whole in one line"), ""]] + parts, row["part"], func(v: Variant) -> void:
			row["part"] = str(v)
			_fill()
			_touch())
		p.name = "RowPart"
		p.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(UI.form_row(I18n.t("Of it"), p, LABEL))
	for e: Array in _gen_options(gen):
		var key := str(e[0])
		var c := UI.option(e[2], (row["opts"] as Dictionary).get(key, ""), func(v: Variant) -> void:
			var was := GenKit._source_key(row)
			for other: Dictionary in def["rows"]:        # lines of the same person, the same house stay together
				if other["kind"] == "gen" and GenKit._source_key(other) == was:
					if str(v).is_empty():
						(other["opts"] as Dictionary).erase(key)
					else:
						other["opts"][key] = v
			_touch())
		c.fit_to_longest_item = false
		c.clip_text = true
		c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(UI.form_row(str(e[1]), c, LABEL))
	var others := (def["rows"] as Array).filter(func(r: Dictionary) -> bool: return r["kind"] == "gen" and r["gen"] == gen and not str(r["part"]).is_empty() and r != row).size()
	if not str(row["part"]).is_empty() and others > 0:
		var alone := UI.toggle(I18n.t("Rolled on its own"), bool(row["alone"]), func(on: bool) -> void:
			row["alone"] = on
			_touch())
		alone.tooltip_text = I18n.t("Off: belongs to the same result as the other rows of this generator, for example the same person")
		box.add_child(UI.form_row("", alone, LABEL))


## What can be set for a generator: [[key, label, items], …].
static func _gen_options(gen: String) -> Array:
	var cultures: Array = [[I18n.t("Any##culture"), ""]]
	for c: Dictionary in GenEngine.cultures():
		cultures.append([str(c["label"]), str(c["key"])])
	var genders: Array = [[I18n.t("Any##gender"), ""], [I18n.t("Female"), "f"], [I18n.t("Male"), "m"]]
	match gen:
		"name":
			return [["culture", I18n.t("Names"), cultures], ["gender", I18n.t("Gender"), genders]]
		"npc":
			return [["species", I18n.t("Species"), [[I18n.t("Any##species"), ""]] + GenEngine.species_list().map(func(s: Dictionary) -> Array: return [str(s["label"]), str(s["key"])])],
				["occupation_tag", I18n.t("Occupation"), [[I18n.t("Any##occupation"), ""]] + GenLists.OCCUPATION_TAGS.map(func(t: Array) -> Array: return [I18n.t(str(t[1])), t[0]])],
				["gender", I18n.t("Gender"), genders]]
		"tavern":
			return [["tier", I18n.t("Quality"), [[I18n.t("Any##quality"), ""]] + GenEngine.tavern_tiers().map(func(t: Dictionary) -> Array: return [str(t["label"]), str(t["key"])])]]
		"hook", "treasure":
			return [["tier", I18n.t("Challenge"), [[I18n.t("Standard"), ""]] + GenEngine.treasure_tiers().map(func(t: Dictionary) -> Array: return [str(t["label"]), str(t["key"])])]]
		"shop":
			return [["kind", I18n.t("Shop"), [[I18n.t("Any##shop"), ""]] + GenEngine.shop_kinds().map(func(t: Dictionary) -> Array: return [str(t["label"]), str(t["key"])])],
				["settlement", I18n.t("Settlement"), [[I18n.t("Standard"), ""]] + GenEngine.settlements().map(func(t: Dictionary) -> Array: return [str(t["label"]), str(t["key"])])]]
	return []


func _insert_menu(row: Dictionary, t: TextEdit) -> void:
	var put := func(s: String) -> void:
		t.insert_text_at_caret(s)
		t.grab_focus()
	var above: Array = []
	for r: Dictionary in def["rows"]:
		if r == row:
			break
		above.append([GenEngine.loc(r["label"]), _row_icon(r), func() -> void: put.call("{%s}" % GenEngine.loc(r["label"]))])
	var lists := _lists().map(func(l: Array) -> Array: return [str(l[0]), "list", func() -> void: put.call("[[list:%s]]" % str(GenLists.get_list(str(l[1]))["name"]))])
	var gens: Array = [[I18n.t("Name of a person"), "tag", func() -> void: put.call("[[gen:name]]")], [I18n.t("Name of a place"), "map-pin", func() -> void: put.call("[[gen:place]]")]]
	for d: Dictionary in GenKit.all():
		if d["id"] != def["id"]:
			gens.append([GenEngine.loc(d["name"]), str(d["icon"]), func() -> void: put.call("[[gen:%s]]" % GenEngine.loc(d["name"]))])
	var items: Array = []
	if not above.is_empty():
		items.append([I18n.t("Row above"), "arrow-up", above])
	items.append([I18n.t("Entry of a list"), "list", lists])
	items.append([I18n.t("From a generator"), "wand-sparkles", gens])
	items.append([I18n.t("Dice"), "dices", func() -> void: put.call("2d6")])
	UI.context_menu(self, items)
