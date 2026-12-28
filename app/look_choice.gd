class_name LookChoice
extends RefCounted
## Switching design and icons, with the one question that needs the user: a design that brings its own icons and an
## icon package the user chose cannot both draw the icons — then the app asks which one wins.


## The design file of `id` ({} if it has none or cannot be read).
static func doc_of(id: String) -> Dictionary:
	var b := AppLooks._builtin(id)
	if b.size() == 2:
		return AppLooks._builtin_doc(b)
	if id.begins_with("folder:"):
		var r := AppLooks.read(AppLooks.dir().path_join(id.trim_prefix("folder:")).path_join("design.json"))
		return r["doc"] if not r.has("error") else {}
	if id.begins_with("file:"):
		var r2 := AppLooks.read(AppLooks.dir().path_join(id.trim_prefix("file:") + ".json"))
		return r2["doc"] if not r2.has("error") else {}
	return {}


## Does design `id` bring its own icon style?
static func has_icons(id: String) -> bool:
	return doc_of(id).get("icons") is Dictionary


## Does design `id` follow an accent colour the user picks?
static func tintable(id: String) -> bool:
	return bool(doc_of(id).get("tint", false))


## Use design `id` together with accent colour, ornament level, icon set and light or dark in one step (the window is built anew once).
## accent: null = leave as saved. Asks first when the design brings icons and another icon set would draw them.
static func choose_all(owner: Node, id: String, accent: Variant, ornament: String, icons: String, mode: String = AppLooks.mode_setting()) -> void:
	var finish := func(pack: String) -> void:
		if accent != null and tintable(id):
			AppLooks.set_accent(id, str(accent))
		if mode != AppLooks.mode_setting():
			App.set_setting(AppLooks.MODE_SETTING, mode)
		if ornament in ["full", "light", "off"] and ornament != str(App.get_setting("ornament", "full")):
			App.set_setting("ornament", ornament)
		if pack != str(App.get_setting(IconPacks.SETTING, "")):
			App.set_setting(IconPacks.SETTING, pack)
		IconPacks.refresh()
		AppLooks.choose(id)
	var new_look := id != AppLooks.current
	var new_icons := icons != IconPacks.chosen()
	if icons.is_empty() or not has_icons(id) or not (new_icons or (new_look and icons != IconPacks.PLAIN)):
		finish.call(icons)
		return
	var name := I18n.t("Built-in icons") if icons == IconPacks.PLAIN else _pack_name(icons)
	two_ways(owner, I18n.t("Which icons?"),
		I18n.t("The design “%s” brings its own icons, and you chose the icon set “%s”. Which one should draw the icons?") % [_look_name(id), name],
		I18n.t("The design's icons"), finish.bind(""), I18n.t("Use “%s”") % name, finish.bind(icons))


static func _pack_name(id: String) -> String:
	for p: Dictionary in IconPacks.installed():
		if str(p["id"]) == id:
			return str(p["name"])
	return id


static func _look_name(id: String) -> String:
	for c: Array in AppLooks.choices():
		if str(c[1]) == id:
			return str(c[0])
	return id


## Use design `id` (the window is built anew). Asks first when it brings icons and an icon package is chosen.
static func choose_look(owner: Node, id: String) -> void:
	var pack := IconPacks.chosen()
	if pack.is_empty() or pack == IconPacks.PLAIN or not has_icons(id):
		AppLooks.choose(id)
		return
	two_ways(owner, I18n.t("Which icons?"),
		I18n.t("The design “%s” brings its own icons, and you chose the icon set “%s”. Which one should draw the icons?") % [_look_name(id), _pack_name(pack)],
		I18n.t("The design's icons"), func() -> void:
			App.set_setting(IconPacks.SETTING, "")
			AppLooks.choose(id),
		I18n.t("Keep “%s”") % _pack_name(pack), func() -> void: AppLooks.choose(id))


## Use icon set `id` ("" = as the design, IconPacks.PLAIN = the built-in icons). Asks first when the design has icons.
## on_keep: the user kept the design's icons (or closed the question), e.g. to put a list back.
static func choose_icons(owner: Node, id: String, on_keep: Callable = Callable()) -> void:
	var apply := func() -> void:
		App.set_setting(IconPacks.SETTING, id)
		IconPacks.refresh()
		AppLooks.choose(AppLooks.current)
	if id.is_empty() or not IconPacks.design_has_icons() or IconPacks.chosen() == id:
		apply.call()
		return
	var name := I18n.t("Built-in icons") if id == IconPacks.PLAIN else _pack_name(id)
	two_ways(owner, I18n.t("Which icons?"),
		I18n.t("The design “%s” brings its own icons. Use “%s” instead?") % [_look_name(AppLooks.current), name],
		I18n.t("Use “%s”") % name, apply, I18n.t("Keep the design's icons"), on_keep, on_keep)


## A question with two answers; closing it calls on_close.
static func two_ways(owner: Node, title: String, text: String, a_text: String, a: Callable, b_text: String, b: Callable, on_close: Callable = Callable()) -> void:
	var l := UI.muted(text, true)
	l.custom_minimum_size.x = UI.s(440)
	var d := AcceptDialog.new()
	d.title = title
	d.ok_button_text = a_text
	d.add_child(l)
	d.add_button(b_text, true, "b")
	d.confirmed.connect(func() -> void:
		d.queue_free()
		if a.is_valid():
			a.call())
	d.custom_action.connect(func(_x: StringName) -> void:
		d.queue_free()
		if b.is_valid():
			b.call())
	var closed := func() -> void:
		d.queue_free()
		if on_close.is_valid():
			on_close.call()
	d.canceled.connect(closed)
	d.close_requested.connect(closed)
	UI._host(owner).add_child(d)
	d.popup_centered()
