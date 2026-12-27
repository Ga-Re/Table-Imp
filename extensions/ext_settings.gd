class_name ExtSettings
extends RefCounted
## Settings an extension describes in its manifest; the app keeps the values and builds the controls.
##   settings: [{key, type, label: {en, de}, default, quick (bool: also in the tool's own panel),
##     type "choice": options: [[value, {en, de}]] · type "toggle" · type "slider": min, max, step, suffix}]
## Values: app setting "ext_settings" {extension id: {key: value}} of this computer.

const SETTING := "ext_settings"


static func defs(m: Dictionary) -> Array:
	var l: Variant = m.get("settings", [])
	return (l as Array).filter(func(d: Variant) -> bool: return d is Dictionary) if l is Array else []


static func def(m: Dictionary, key: String) -> Dictionary:
	for d: Dictionary in defs(m):
		if str(d.get("key", "")) == key:
			return d
	return {}


## Always a value the definition allows: a choice that an update removed falls back to the default.
static func value(m: Dictionary, key: String) -> Variant:
	var d := def(m, key)
	var all: Variant = App.get_setting(SETTING, {})
	var mine: Variant = (all as Dictionary).get(str(m.get("id", "")), {}) if all is Dictionary else {}
	var v: Variant = (mine as Dictionary).get(key) if mine is Dictionary else null
	var dflt: Variant = d.get("default")
	match str(d.get("type", "")):
		"choice":
			for o: Array in d.get("options", []):
				if v != null and str(o[0]) == str(v):
					return o[0]
			return dflt
		"toggle":
			return v if v is bool else bool(dflt)
		"slider":
			return clampf(Store.f(v, Store.f(dflt)), Store.f(d.get("min", 0)), Store.f(d.get("max", 1)))
	return v if v != null else dflt


static func set_value(m: Dictionary, key: String, v: Variant) -> void:
	if value(m, key) == v:
		return
	var id := str(m["id"])
	var all: Variant = App.get_setting(SETTING, {})
	var next: Dictionary = (all as Dictionary).duplicate(true) if all is Dictionary else {}
	if not (next.get(id) is Dictionary):
		next[id] = {}
	next[id][key] = v
	App.set_setting(SETTING, next)
	Extensions.setting_changed(id, key)


## All settings of the extension back to their defaults.
static func reset(m: Dictionary) -> void:
	for d in defs(m):
		set_value(m, str(d.get("key", "")), d.get("default"))


## The control of one setting. It follows changes made elsewhere (settings page and dice tray show the same ones).
static func control(m: Dictionary, d: Dictionary) -> Control:
	var key := str(d["key"])
	var c: Control = null
	var show := Callable()
	match str(d.get("type", "")):
		"choice":
			var items: Array = (d.get("options", []) as Array).map(func(o: Array) -> Array: return [ExtFile.text(o[1]), o[0]])
			var o := UI.option(items, value(m, key), func(v: Variant) -> void: set_value(m, key, v))
			o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			o.fit_to_longest_item = false
			o.clip_text = true
			o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			show = func() -> void: UI.option_select(o, value(m, key))
			c = o
		"toggle":
			var t := UI.toggle("", bool(value(m, key)), func(on: bool) -> void: set_value(m, key, on))
			show = func() -> void: t.set_pressed_no_signal(bool(value(m, key)))
			c = t
		"slider":
			var s := UI.slider(Store.f(d.get("min", 0)), Store.f(d.get("max", 1)), Store.f(d.get("step", 0.05)), Store.f(value(m, key)),
				func(v: float) -> void: set_value(m, key, v))
			s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			show = func() -> void: s.set_value_no_signal(Store.f(value(m, key)))
			c = s
		_:
			return null
	c.name = "Ext_" + key
	var follow := func(id: String, k: String) -> void:
		if id == str(m["id"]) and k == key:
			show.call()
	c.tree_entered.connect(func() -> void:
		if not Extensions.bus().setting_changed.is_connected(follow):
			Extensions.bus().setting_changed.connect(follow))
	c.tree_exited.connect(func() -> void:
		if Extensions.bus().setting_changed.is_connected(follow):
			Extensions.bus().setting_changed.disconnect(follow))
	return c


## [[label, control]] of the settings; quick: only those marked for the tool's own panel.
static func rows(m: Dictionary, quick: bool = false) -> Array:
	var out: Array = []
	for d: Dictionary in defs(m):
		if quick and not bool(d.get("quick", false)):
			continue
		var c := control(m, d)
		if c != null:
			out.append([ExtFile.text(d.get("label", d.get("key", ""))), c])
	return out
