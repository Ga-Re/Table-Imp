class_name PackDialog
extends VBoxContainer
## "More designs …" / "More icon sets …": the design or icon packages offered in the app's repository and the installed
## ones, with a picture: install, update, use, remove; install a package file. kind: "look" | "icons".

var kind := "look"
var on_change: Callable                  # after an install or removal (e.g. to rebuild the design tiles)
var _list: VBoxContainer
var _status: Label
var _offered: Array = []
var _loading := true
var _busy := false


static func open(owner: Node, p_kind: String, p_on_change: Callable = Callable()) -> void:
	var box := PackDialog.new()
	box.kind = p_kind
	box.on_change = p_on_change
	box._build()
	UI.dialog(owner, I18n.t("Designs") if p_kind == "look" else I18n.t("Icon sets"), box, Callable(), I18n.t("Close"), 720, 560)
	box._load.call_deferred()


## Install a design or icon package file (a dropped .timp, "Install from file …") and offer to use it.
static func install_path(owner: Node, path: String, p_on_change: Callable = Callable()) -> void:
	if not await confirm_install(owner, path):
		return
	if ArtPacks.is_package(path):
		ArtLook.install_path(owner, path)
		return
	if GenPacks.is_package(path):
		ListMarket.install_path(owner, path)
		return
	var p := Packages.inspect(path)
	var areas: Array = ((p.get("manifest", {}) as Dictionary).get("entries", []) as Array).map(func(e: Variant) -> String: return str((e as Dictionary).get("area", "")) if e is Dictionary else "")
	var r: Dictionary = LookPacks.install_file(path) if areas.has("look") else IconPacks.install_file(path)
	if not bool(r["ok"]):
		UI.alert(owner, I18n.t("Install package"), I18n.t(str(r["error"])))
		return
	if p_on_change.is_valid():
		p_on_change.call()
	_offer_use(owner, "look" if areas.has("look") else "icons", str(r["id"]), str(r["name"]))


## A language, design or icon package from a file or a marketplace source is shown before it is installed: what it is, who
## made it, what it replaces (await). -> true = install. (Packages from the app's own repository are installed without this.)
static func confirm_install(owner: Node, path: String) -> bool:
	var p := Packages.inspect(path)
	if not bool(p.get("ok", false)):
		return true                          # the install reports what is wrong with the file
	var m: Dictionary = p["manifest"]
	var e: Dictionary = {}
	for x: Variant in m.get("entries", []):
		if x is Dictionary and str((x as Dictionary).get("area", "")) in ["language", "look", "icons", "art", "lists"]:
			e = x
			break
	var area := str(e.get("area", ""))
	var id := str(e.get("id", ""))
	var what := str({"language": I18n.t("the language package"), "look": I18n.t("the design package"), "icons": I18n.t("the icon package"), "art": I18n.t("the picture style"), "lists": I18n.t("the list package")}.get(area, I18n.t("the package")))
	var lic: Variant = m.get("license", {})
	var lic_text := str((lic as Dictionary).get("spdx", "")) if lic is Dictionary else str(lic)
	var text := I18n.t("Install %s “%s”?") % [what, str(m.get("title", id))]
	text = text.left(1).to_upper() + text.substr(1)          # the German sentence starts with the article: capitalise it
	text += "\n" + I18n.t("Author: %s · Version: %s · Licence: %s") % [str(m.get("author", "")) if not str(m.get("author", "")).is_empty() else I18n.t("Unknown author"),
		str(m.get("version", "")), lic_text if not lic_text.is_empty() else "–"]
	var replaces := LanguagePacks.is_installed(id) if area == "language" else ArtPacks.is_installed(Store.slugify(id, 40)) if area == "art" else GenPacks.is_installed(Store.slugify(id, 40)) if area == "lists" else (LookPacks.is_installed(Store.slugify(id, 40)) if area == "look" else IconPacks.is_installed(Store.slugify(id, 40)))
	if replaces:
		text += "\n\n" + I18n.t("It replaces the installed package of the same name.")
	text += "\n\n" + I18n.t("Install packages only from sources you trust: they change texts or the look of the whole app.")
	return await StartChecks.ask(I18n.t("Install package"), text, I18n.t("Install"), owner)


static func is_app_package(p: Dictionary) -> bool:
	var m: Variant = p.get("manifest")
	return m is Dictionary and ((m as Dictionary).get("entries", []) as Array).any(
		func(e: Variant) -> bool: return e is Dictionary and str((e as Dictionary).get("area", "")) in ["look", "icons", "art", "lists"])


static func _offer_use(owner: Node, p_kind: String, id: String, name: String) -> void:
	var in_use := AppLooks.current == id if p_kind == "look" else IconPacks.chosen() == id
	if in_use:
		AppLooks.choose(AppLooks.current)          # an update of what is in use: draw it anew
		return
	UI.confirm(owner, I18n.t("Installed"), I18n.t("“%s” is installed. Use it now?") % name, func() -> void:
		if p_kind == "look":
			LookChoice.choose_look(owner, id)
		else:
			LookChoice.choose_icons(owner, id), I18n.t("Use it"))


func _build() -> void:
	add_theme_constant_override("separation", UI.s(10))
	custom_minimum_size = UI.sv(680, 460)
	var text := tr("Designs change colours, frames, buttons and ornaments of the whole app; many bring their own icons and fonts. The standard design is built in, the others are packages from the Table Imp repository.") if kind == "look" \
		else tr("An icon set changes the icons of the whole app. Without one, the design decides how the icons look. Icons an icon set does not have are drawn by the built-in ones.")
	add_child(_wrap(text))
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list = UI.vbox([], 8)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list)
	SoftEdge.on(scroll)
	add_child(scroll)
	_status = _wrap("")
	add_child(_status)
	add_child(UI.hbox([UI.button(tr("Install from file …"), "folder-open", func() -> void:
		UI.pick_file(self, func(p: String) -> void:
			PackDialog.install_path(self, p, _changed), "open", ["*.timp;" + tr("Table Imp package")], tr("Install package")))], 8))
	_rebuild()


func _changed() -> void:
	if on_change.is_valid():
		on_change.call()
	if is_inside_tree():
		_rebuild()


func _wrap(text: String) -> Label:
	var l := UI.muted(text, true)
	l.custom_minimum_size.x = UI.s(660)
	return l


func _load() -> void:
	if kind == "look":
		_offered = await LookPacks.available()
	else:
		_offered = await IconPacks.available()
	_loading = false
	if is_inside_tree():
		_rebuild()


func _installed() -> Dictionary:
	var out := {}
	for p: Dictionary in (LookPacks.installed() if kind == "look" else IconPacks.installed()):
		out[str(p["id"])] = p
	return out


func _rebuild() -> void:
	UI.clear(_list)
	var inst := _installed()
	var ids: Array = []
	for e: Dictionary in _offered:
		ids.append(str(e["id"]))
	for id: String in inst:
		if not ids.has(id):
			ids.append(id)
	for id: String in ids:
		var offer: Dictionary = {}
		for e: Dictionary in _offered:
			if str(e["id"]) == id:
				offer = e
		_list.add_child(_row(id, inst.get(id, {}), offer))
	if _loading:
		_status.text = tr("Looking for packages …")
	elif _offered.is_empty():
		_status.text = tr("The list could not be loaded. Check the internet connection; you can also install a package file.")
	else:
		_status.text = ""


func _row(id: String, inst: Dictionary, offer: Dictionary) -> Control:
	var pic := TextureRect.new()
	pic.custom_minimum_size = UI.sv(160, 98) if kind == "look" else UI.sv(160, 64)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_picture(pic, id, offer)
	var name := str(inst.get("name", offer.get("name", id)))
	var title := UI.label(name, "Bold")
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var info: String
	if not inst.is_empty():
		info = tr("Installed · version %s") % str(inst.get("version", "")) if not str(inst.get("version", "")).is_empty() else tr("Installed")
	else:
		info = tr("Available · %s") % String.humanize_size(int(offer.get("size", 0)))
	var col := UI.vbox([title, UI.muted(info)], 2)
	if not str(offer.get("description", "")).is_empty():
		var d := UI.muted(str(offer["description"]), true)
		d.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		col.add_child(d)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var buttons := UI.vbox([], 6)
	buttons.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if not inst.is_empty() and not offer.is_empty() and str(offer.get("version", "")) != str(inst.get("version", "")):
		buttons.add_child(UI.button(tr("Update to %s") % str(offer["version"]), "download", func() -> void: _download(offer)))
	elif inst.is_empty() and not offer.is_empty():
		buttons.add_child(UI.primary(tr("Install"), "download", func() -> void: _download(offer)))
	if not inst.is_empty():
		var used := AppLooks.current == id if kind == "look" else IconPacks.chosen() == id
		if used:
			buttons.add_child(UI.muted(tr("In use")))
		else:
			buttons.add_child(UI.button(tr("Use"), "check", func() -> void:
				var d := get_parent()
				if d is AcceptDialog:
					d.queue_free()
				if kind == "look":
					LookChoice.choose_look(get_tree().root, id)
				else:
					LookChoice.choose_icons(get_tree().root, id)))
			buttons.add_child(UI.button(tr("Remove"), "trash-2", func() -> void:
				UI.confirm(self, tr("Remove"), I18n.t("Remove “%s”? You can download it again at any time.##pack") % name, func() -> void:
					if kind == "look":
						LookPacks.remove(id)
					else:
						IconPacks.remove(id)
					_changed(), tr("Remove"))))
	if _busy:
		for b in buttons.get_children():
			if b is Button:
				(b as Button).disabled = true
	return UI.panel(UI.margin(UI.hbox([pic, col, buttons], 12), 10), "Card")


func _picture(pic: TextureRect, id: String, offer: Dictionary) -> void:
	var local := LookPacks.folder_of(id).path_join("preview.png") if kind == "look" else ""
	if not local.is_empty() and FileAccess.file_exists(local):
		var img := Image.load_from_file(local)
		if img != null and not img.is_empty():
			img.convert(Image.FORMAT_RGBA8)
			pic.texture = ImageTexture.create_from_image(img)
			return
	if not offer.is_empty():
		var t: Texture2D = await OfficialPacks.picture(offer)
		if is_instance_valid(pic) and t != null:
			pic.texture = t


func _download(entry: Dictionary) -> void:
	_busy = true
	_rebuild()
	_status.text = tr("Downloading “%s” …") % str(entry["name"])
	var r: Dictionary
	if kind == "look":
		r = await LookPacks.download(entry)
	else:
		r = await IconPacks.download(entry)
	_busy = false
	if not is_inside_tree():
		return
	_changed()
	if not bool(r["ok"]):
		_status.text = I18n.t(str(r["error"]))
		return
	PackDialog._offer_use(self, kind, str(r["id"]), str(r["name"]))
