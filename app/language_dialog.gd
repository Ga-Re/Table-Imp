class_name LanguageDialog
extends VBoxContainer
## "More languages …": English is built in, every other language is a language package. The list shows the installed
## languages and the ones offered in the repository (official-packages/index.json): install, update, use, remove.
## Below: install from a file, and the translation template for people who want to add a language.

var on_change: Callable
var _list: VBoxContainer
var _status: Label
var _offered: Array = []
var _loading := true
var _busy := false


## Open the dialog. `on_change` is called after a language was installed or removed (e.g. to refill a language list).
static func open(owner: Node, on_change: Callable = Callable()) -> void:
	var box := LanguageDialog.new()
	box.on_change = on_change
	UI.dialog(owner, I18n.t("Languages"), box, Callable(), I18n.t("Close"), 600, 460)
	box._load_offered.call_deferred()


## Install a language package file (from "Install from file …" or a dropped .timp) and offer to use it.
static func install_path(owner: Node, path: String, on_change: Callable = Callable()) -> void:
	# a package from a file or a marketplace source is shown first: who made it, what it replaces
	if not await PackDialog.confirm_install(owner, path):
		return
	var r := LanguagePacks.install_file(path)
	if not bool(r["ok"]):
		UI.alert(owner, I18n.t("Install language"), I18n.t(str(r["error"])))
		return
	if on_change.is_valid():
		on_change.call()
	_offer_use(owner, str(r["lang"]))


## Is this package file a language package? (Packages.inspect result)
static func is_language_package(p: Dictionary) -> bool:
	var m: Variant = p.get("manifest")
	return m is Dictionary and ((m as Dictionary).get("entries", []) as Array).any(
		func(e: Variant) -> bool: return e is Dictionary and str((e as Dictionary).get("area", "")) == "language")


static func _offer_use(owner: Node, lang: String) -> void:
	var name := _name_of(lang)
	if lang == I18n.language:
		App.toast(I18n.t("“%s” was updated.") % name, "success")
		return
	UI.confirm(owner, I18n.t("Language installed"), I18n.t("“%s” is installed. Use it now?") % name, func() -> void:
		# the window is built anew in the new language: the languages dialog closes first
		if owner is LanguageDialog and owner.get_parent() is AcceptDialog:
			owner.get_parent().queue_free()
		App.set_language(lang), I18n.t("Use language"))


static func _name_of(lang: String) -> String:
	for l: Array in I18n.languages():
		if str(l[1]) == lang:
			return str(l[0])
	return str(LanguagePacks.NAMES.get(lang, lang))


func _init() -> void:
	add_theme_constant_override("separation", UI.s(10))
	custom_minimum_size = UI.sv(560, 400)    # wrapped labels need a width, or the dialog grows very tall
	add_child(_wrap(tr("English is built in. Every other language is a language package: download it here or install a package file. Installed languages apply to all workspaces and are updated together with the app.")))
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size.y = UI.s(220)
	_list = UI.vbox([], 6)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list)
	SoftEdge.on(scroll)
	add_child(scroll)
	_status = _wrap("")
	add_child(_status)
	add_child(UI.hbox([
		UI.button(tr("Install from file …"), "folder-open", func() -> void:
			UI.pick_file(self, func(p: String) -> void:
				LanguageDialog.install_path(self, p, _changed), "open", ["*.timp;" + tr("Language package")], tr("Install language"))),
		UI.button(tr("Add a language …"), "plus", _template_menu),
	], 8))
	_rebuild()


func _wrap(text: String) -> Label:
	var l := UI.muted(text, true)
	l.custom_minimum_size.x = UI.s(540)
	return l


func _load_offered() -> void:
	_loading = true
	_rebuild()
	_offered = await LanguagePacks.available()
	_loading = false
	if is_inside_tree():
		_rebuild()


func _changed() -> void:
	if on_change.is_valid():
		on_change.call()
	_rebuild()


func _rebuild() -> void:
	for c in _list.get_children():
		c.queue_free()
	var installed := {}
	for l: Dictionary in LanguagePacks.installed():
		installed[str(l["lang"])] = l
	var rows: Array = []    # [lang, name, installed record or {}, offered entry or {}]
	var seen := {}
	for l: Array in I18n.languages():
		seen[str(l[1])] = true
		rows.append([str(l[1]), str(l[0]), installed.get(str(l[1]), {}), _entry(str(l[1]))])
	for e: Dictionary in _offered:
		if not seen.has(str(e["lang"])):
			seen[str(e["lang"])] = true
			rows.append([str(e["lang"]), str(e["name"]), {}, e])
	for r: Array in rows:
		_list.add_child(_row(r[0], r[1], r[2], r[3]))
	if _loading:
		_status.text = tr("Looking for languages …")
	elif _offered.is_empty():
		_status.text = tr("The list of languages could not be loaded. Check the internet connection; you can also install a package file.")
	else:
		_status.text = ""


func _entry(lang: String) -> Dictionary:
	for e: Dictionary in _offered:
		if str(e["lang"]) == lang:
			return e
	return {}


func _row(lang: String, name: String, inst: Dictionary, offer: Dictionary) -> Control:
	var info: String
	if lang == I18n.DEFAULT:
		info = tr("Built in")
	elif not inst.is_empty():
		info = tr("Installed · version %s") % str(inst["version"])
	elif not offer.is_empty():
		info = tr("Available · %s") % String.humanize_size(int(offer.get("size", 0)))
	else:
		info = tr("Built in")    # a catalog of the source project (development)
	var title := UI.label(name)
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var text := UI.vbox([title, UI.muted(info)], 2)
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([text], 8)
	var same := not inst.is_empty() and not offer.is_empty() and str(offer["version"]) == str(inst["version"])
	# a rebuilt package of the same version (another build: fixed or new texts) is an update too
	var update := not inst.is_empty() and not offer.is_empty() and (not same or LanguagePacks.is_outdated(inst, offer))
	if update:
		row.add_child(UI.button(tr("Update") if same else tr("Update to %s") % str(offer["version"]), "download", func() -> void: _download(offer)))
	elif inst.is_empty() and not offer.is_empty() and lang != I18n.DEFAULT and not I18n.available(lang):
		row.add_child(UI.primary(tr("Install"), "download", func() -> void: _download(offer)))
	if I18n.available(lang):
		if lang == I18n.language:
			row.add_child(UI.muted(tr("In use")))
		else:
			row.add_child(UI.button(tr("Use"), "check", func() -> void: _use(lang)))
	if not inst.is_empty():
		var rm := UI.icon_button("trash-2", tr("Remove"), func() -> void: _remove(lang, name))
		rm.disabled = lang == I18n.language
		if rm.disabled:
			rm.tooltip_text = tr("The language in use cannot be removed. Switch to another language first.")
		row.add_child(rm)
	if _busy:
		for c in row.get_children():
			if c is Button:
				(c as Button).disabled = true
	return row


func _download(entry: Dictionary) -> void:
	_busy = true
	_rebuild()
	_status.text = tr("Downloading “%s” …") % str(entry["name"])
	var err: String = await LanguagePacks.download(entry)
	_busy = false
	if not is_inside_tree():
		return
	if not err.is_empty():
		_rebuild()
		_status.text = I18n.t(err)
		return
	_changed()
	LanguageDialog._offer_use(self, str(entry["lang"]))


func _use(lang: String) -> void:
	var d := get_parent()
	if d is AcceptDialog:
		d.queue_free()
	App.set_language(lang)


func _remove(lang: String, name: String) -> void:
	UI.confirm(self, tr("Remove language"), tr("Remove “%s”? You can download it again at any time.") % name, func() -> void:
		LanguagePacks.remove(lang)
		_changed(), tr("Remove"))


func _template_menu() -> void:
	UI.context_menu(self, [
		[tr("Save translation template …"), "file-text", _save_template],
		[tr("Install from a filled template …"), "upload", func() -> void: _from_template(false)],
		[tr("Make a package file from a filled template …"), "package", func() -> void: _from_template(true)],
	])


func _save_template() -> void:
	var from := I18n.language if I18n.language != I18n.DEFAULT else ""
	UI.pick_file(self, func(p: String) -> void:
		if not p.to_lower().ends_with(".json"):
			p += ".json"
		var f := FileAccess.open(p, FileAccess.WRITE)
		if f == null:
			App.toast(tr("The file could not be written."), "error")
			return
		f.store_string(JSON.stringify(LanguagePacks.template(from), "\t"))
		f.close()
		App.toast(tr("Template saved. Fill in the language code, the name and the translations, then install it here."), "success"),
		"save", ["*.json;" + tr("Translation template")], tr("Save translation template"), "table-imp-translation.json")


func _from_template(as_file: bool) -> void:
	UI.pick_file(self, func(p: String) -> void:
		var r := LanguagePacks.data_from_template(p)
		if not bool(r["ok"]):
			UI.alert(self, tr("Translation template"), I18n.t(str(r["error"])))
			return
		var data: Dictionary = r["data"]
		if not as_file:
			var err := LanguagePacks.install_data(data)
			if not err.is_empty():
				UI.alert(self, tr("Translation template"), I18n.t(err))
				return
			_changed()
			LanguageDialog._offer_use(self, str(data["lang"]))
			return
		UI.pick_file(self, func(out: String) -> void:
			if not out.to_lower().ends_with(".timp"):
				out += ".timp"
			var err := LanguagePacks.write_package(data, out)
			if err.is_empty():
				App.toast(tr("Language package saved."), "success")
			else:
				App.toast(I18n.t(err), "error"),
			"save", ["*.timp;" + tr("Language package")], tr("Save language package"), "language-%s.timp" % str(data["lang"])),
		"open", ["*.json;" + tr("Translation template")], tr("Translation template"))
