class_name EdForm
extends VBoxContainer
## Compact property form bound to a getter / setter pair, so the same rows can edit a tool's
## template dictionary (no undo) or the selected map items (with undo, see MapEditorView.edit).
## Paths are dotted keys into a dictionary ("anim.type").

var getter: Callable              ## func(path: String) -> Variant
var setter: Callable              ## func(path: String, value: Variant) -> void
var label_width := 92.0

var _rows: Array[Callable] = []   # refresh closures
var _updating := false
var _target: Control              # rows go here while a fold is open (begin_fold)

static var _fold_state: Dictionary = {}   # fold key -> expanded (kept across rebuilds)


func _init() -> void:
	add_theme_constant_override("separation", UI.s(6))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	# long (translated) check box labels wrap instead of widening the dock
	EdOps.wrap_checks(self)


static func get_value(d: Dictionary, path: String, default: Variant = null) -> Variant:
	var cur: Variant = d
	for part in path.split("."):
		if not (cur is Dictionary) or not (cur as Dictionary).has(part):
			return default
		cur = cur[part]
	return cur


static func set_value(d: Dictionary, path: String, value: Variant) -> void:
	if path == "__merge":
		# several keys at once (texture source, colour presets): ONE edit / undo step
		if value is Dictionary:
			d.merge((value as Dictionary).duplicate(true), true)
		return
	var parts := path.split(".")
	var cur := d
	for i in parts.size() - 1:
		if not (cur.get(parts[i]) is Dictionary):
			cur[parts[i]] = {}
		cur = cur[parts[i]]
	cur[parts[parts.size() - 1]] = value


## Bind to a plain dictionary; on_change.call(path) after every edit.
func bind_dict(d: Dictionary, on_change: Callable = Callable()) -> EdForm:
	getter = func(path: String) -> Variant: return EdForm.get_value(d, path)
	setter = func(path: String, value: Variant) -> void:
		EdForm.set_value(d, path, value)
		if on_change.is_valid():
			on_change.call(path)
	return self


func _val(path: String, default: Variant) -> Variant:
	var v: Variant = getter.call(path) if getter.is_valid() else null
	return default if v == null else v


func _put(path: String, value: Variant) -> void:
	if _updating or not setter.is_valid():
		return
	setter.call(path, value)


## Re-read all values from the getter (no setter calls).
func refresh() -> void:
	_updating = true
	for r in _rows:
		r.call()
	_updating = false


func _add(c: Node) -> void:
	if _target != null and is_instance_valid(_target):
		_target.add_child(c)
	else:
		add_child(c)


## Following rows go into an animated foldable section (until end_fold / the next begin_fold).
func begin_fold(text: String, expanded: bool = true, key: String = "") -> void:
	_target = null
	var inner := UI.vbox([], 6)
	inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var k := key if not key.is_empty() else text
	var fold := UI.fold(text, UI.margin(inner, 0, 2, 2), bool(_fold_state.get(k, expanded)), func(on: bool) -> void: _fold_state[k] = on)
	add_child(fold)
	_target = inner


func end_fold() -> void:
	_target = null


## Texture chooser for items with `asset_id` / `builtin` (library categories + built-in categories).
func texture(lib_cats: Array, builtin_cats: Array, rows: int = 2, allow_none: bool = false) -> EdTexturePalette:
	var read := func() -> Dictionary: return {"asset_id": str(_val("asset_id", "")), "builtin": str(_val("builtin", ""))}
	var pal := EdTexturePalette.create(lib_cats, builtin_cats, read.call(), Callable(), allow_none)
	pal.rows = rows
	pal.picked.connect(func(src: Dictionary) -> void: _put("__merge", src))
	_add(pal)
	_rows.append(func() -> void: pal.set_current(read.call()))
	return pal


## Chips that write several keys at once; items: [[label, key, {values}], ...]; `path` holds the key.
func preset_chips(path: String, items: Array) -> HFlowContainer:
	var group := ButtonGroup.new()
	var flow := UI.flow([], 4)
	var buttons: Array[Button] = []
	for it: Array in items:
		var b := UI.chip(str(it[0]))
		b.button_group = group
		var values: Dictionary = (it[2] as Dictionary).duplicate(true)
		values[path] = it[1]
		b.pressed.connect(func() -> void:
			_put("__merge", values)
			refresh.call_deferred())
		buttons.append(b)
		flow.add_child(b)
	_add(flow)
	var upd := func() -> void:
		var v: Variant = _val(path, null)
		for i in items.size():
			buttons[i].set_pressed_no_signal(typeof(items[i][1]) == typeof(v) and items[i][1] == v)
	_rows.append(upd)
	upd.call()
	return flow


func title(text: String) -> Label:
	var l := UI.label(text.to_upper(), "Small")
	if get_child_count() > 0:
		var gap := Control.new()
		gap.custom_minimum_size.y = UI.s(4)
		_add(gap)
	_add(l)
	return l


func note(text: String) -> Label:
	var l := UI.muted(text, true)
	l.theme_type_variation = "Small"
	_add(l)
	return l


func row(text: String, control: Control) -> HBoxContainer:
	var r := UI.form_row(text, control, label_width)
	_add(r)
	return r


func add(control: Control) -> Control:
	_add(control)
	return control


func spin(text: String, path: String, min_v: float, max_v: float, step: float, suffix: String = "") -> SpinBox:
	var sp := UI.spin(min_v, max_v, step, Store.f(_val(path, min_v)), func(v: float) -> void: _put(path, v), suffix)
	sp.allow_greater = false
	row(text, sp)
	_rows.append(func() -> void: sp.set_value_no_signal(Store.f(_val(path, min_v))))
	return sp


## Integer spin (value stored as int).
func spin_int(text: String, path: String, min_v: int, max_v: int, suffix: String = "") -> SpinBox:
	var sp := UI.spin(min_v, max_v, 1, Store.f(_val(path, min_v)), func(v: float) -> void: _put(path, int(v)), suffix)
	row(text, sp)
	_rows.append(func() -> void: sp.set_value_no_signal(Store.f(_val(path, min_v))))
	return sp


func slider(text: String, path: String, min_v: float, max_v: float, step: float, percent: bool = false) -> HSlider:
	var val := UI.label("", "Small")
	val.custom_minimum_size.x = UI.s(38)
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var fmt := func(v: float) -> String:
		if percent:
			return "%d %%" % roundi(v * 100.0)
		return EdOps.num(v, step) if step < 1.0 else str(int(v))
	var sl := UI.slider(min_v, max_v, step, Store.f(_val(path, min_v)))
	val.text = fmt.call(sl.value)
	sl.value_changed.connect(func(v: float) -> void:
		val.text = fmt.call(v)
		_put(path, v))
	row(text, UI.hbox([sl, val], 6))
	_rows.append(func() -> void:
		sl.set_value_no_signal(Store.f(_val(path, min_v)))
		val.text = fmt.call(sl.value))
	return sl


func check(text: String, path: String, tooltip: String = "") -> CheckBox:
	var c := UI.check(text, bool(_val(path, false)), func(on: bool) -> void: _put(path, on))
	c.tooltip_text = tooltip
	_add(c)
	_rows.append(func() -> void: c.set_pressed_no_signal(bool(_val(path, false))))
	return c


func color(text: String, path: String, alpha: bool = false) -> ColorPickerButton:
	var c := UI.color_button(str(_val(path, "#ffffff")), func(v: String) -> void: _put(path, v), alpha)
	var holder := UI.hbox([c, UI.spacer()])
	row(text, holder)
	_rows.append(func() -> void: c.color = Store.color(_val(path, "#ffffff")))
	return c


## items: Array of [label, value] pairs (or plain strings).
func option(text: String, path: String, items: Array) -> OptionButton:
	var o := UI.option(items, _val(path, null), func(v: Variant) -> void: _put(path, v))
	o.clip_text = true
	row(text, o)
	_rows.append(func() -> void:
		var v: Variant = _val(path, null)
		var values: Array = o.get_meta("values", [])
		var idx := -1
		for i in values.size():
			if typeof(values[i]) == typeof(v) and values[i] == v:
				idx = i
			elif (values[i] is float or values[i] is int) and (v is float or v is int) and is_equal_approx(float(values[i]), float(v)):
				idx = i
		o.select(idx))
	(_rows[_rows.size() - 1] as Callable).call()
	return o


func text(label_text: String, path: String, placeholder: String = "") -> LineEdit:
	var e := UI.line_edit(placeholder, str(_val(path, "")), func(t: String) -> void: _put(path, t))
	row(label_text, e)
	_rows.append(func() -> void:
		var t := str(_val(path, ""))
		if e.text != t:
			e.text = t)
	return e


func multiline(label_text: String, path: String, height: float = 90.0, placeholder: String = "") -> TextEdit:
	var e := UI.text_edit(str(_val(path, "")), placeholder, height, func(t: String) -> void: _put(path, t))
	if not label_text.is_empty():
		_add(UI.label(label_text, "Muted"))
	_add(e)
	_rows.append(func() -> void:
		var t := str(_val(path, ""))
		if e.text != t:
			e.text = t)
	return e


## Two spin boxes editing an [x, y] array.
func vec2(text: String, path: String, min_v: float, max_v: float, step: float, suffix: String = "") -> void:
	var read := func() -> Vector2: return Store.v2(_val(path, [0, 0]))
	var sx := UI.spin(min_v, max_v, step, (read.call() as Vector2).x, Callable(), suffix)
	var sy := UI.spin(min_v, max_v, step, (read.call() as Vector2).y, Callable(), suffix)
	for sp: SpinBox in [sx, sy]:
		sp.custom_minimum_size.x = UI.s(70)
		sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sp.value_changed.connect(func(_v: float) -> void: _put(path, [sx.value, sy.value]))
	row(text, UI.hbox([sx, sy], 4))
	_rows.append(func() -> void:
		var v: Vector2 = read.call()
		sx.set_value_no_signal(v.x)
		sy.set_value_no_signal(v.y))


## Library asset reference: button showing the item name; opens the AssetPicker.
func asset(text: String, path: String, filter: Dictionary, picker_title: String, allow_clear: bool = true) -> Button:
	var b := UI.button("", "", Callable(), "", tr("Choose from the library"))
	b.clip_text = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var upd := func() -> void:
		var id := str(_val(path, ""))
		var it: Dictionary = Library.get_item(id) if not id.is_empty() else {}
		if id.is_empty():
			b.text = tr("— choose …")
		elif it.is_empty():
			b.text = tr("(missing in the library)") if not MapAssets.exists(id) else id
		else:
			b.text = str(it.get("name", id))
	b.pressed.connect(func() -> void:
		AssetPicker.pick(self, filter, func(item: Dictionary) -> void:
			if not item.is_empty():
				_put(path, str(item.get("id", "")))
				upd.call(), picker_title))
	var h := UI.hbox([b], 4)
	if allow_clear:
		h.add_child(UI.icon_button("x", tr("Remove"), func() -> void:
			_put(path, "")
			upd.call(), 14))
	row(text, h)
	_rows.append(upd)
	upd.call()
	return b


## Row of radio chips; items: [[label, value], ...].
func chips(path: String, items: Array, text: String = "") -> HFlowContainer:
	var group := ButtonGroup.new()
	var flow := UI.flow([], 4)
	var buttons: Array[Button] = []
	for it: Array in items:
		var b := UI.chip(str(it[0]))
		b.button_group = group
		var value: Variant = it[1]
		b.pressed.connect(func() -> void: _put(path, value))
		buttons.append(b)
		flow.add_child(b)
	if text.is_empty():
		_add(flow)
	else:
		row(text, flow)
	var upd := func() -> void:
		var v: Variant = _val(path, null)
		for i in items.size():
			buttons[i].set_pressed_no_signal(typeof(items[i][1]) == typeof(v) and items[i][1] == v)
	_rows.append(upd)
	upd.call()
	return flow
