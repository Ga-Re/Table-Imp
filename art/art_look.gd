class_name ArtLook
extends RefCounted
## Choosing picture styles (ArtPacks): the rows of the settings page "Picture styles" and of a world's page "Look", the description
## for picture AIs, and what a style package asks before and after it is installed.

const TILE := Vector2(196, 110)


## Rows of a settings page. world "" = for the whole app, else what this world does differently.
static func rows(world := "") -> Array:
	var now := str((ArtPacks.world_choice(world) if not world.is_empty() else ArtPacks.global_choice()).get(ArtPacks.ALL, ""))
	var items: Array = []
	if not world.is_empty():
		items.append(["", I18n.t("As in the settings"), null])
	elif not ArtPacks.is_installed(now):
		now = ArtPacks.BASIC
	for id: String in _ids():
		items.append([id, ArtPacks.title(id), null])
	var pick := SettingsKit.pictures(items, now, func(v: Variant) -> void: ArtPacks.choose(ArtPacks.ALL, str(v), world), TILE.x, TILE.y)
	pick.name = "ArtStyle"
	for id: String in _ids():
		_load(id, (pick.get_meta("tiles")[id] as SettingsKit.Tile).pic)
	if not world.is_empty():
		_load(ArtPacks.style_of(ArtPacks.ALL, "-"), (pick.get_meta("tiles")[""] as SettingsKit.Tile).pic)
	var out: Array = [SettingsKit.wide(I18n.t("Picture style") if world.is_empty() else I18n.t("Picture style of this world"),
		I18n.t("Pictures for everything you gave none of your own. Your pictures always come first."), pick)]
	if world.is_empty():
		var more: Array = [UI.button(I18n.t("Get more styles …"), "download", func() -> void: App.navigate("market", {"category": "art"}))]
		if not ArtPacks.guide(ArtPacks.style_of(ArtPacks.ALL, "-")).is_empty():
			more.append(UI.button(I18n.t("Description for picture AIs …"), "sparkles", func() -> void: show_guide(pick, ArtPacks.style_of(ArtPacks.ALL, "-"))))
		out.append(SettingsKit.buttons(I18n.t("Styles"), I18n.t("Styles come from the marketplace. Each brings a description with which a picture AI draws matching pictures."), more))
	return out


## One choice per area; nothing chosen = the style above.
static func area_rows(world := "") -> Array:
	var choice := ArtPacks.world_choice(world) if not world.is_empty() else ArtPacks.global_choice()
	var out: Array = []
	for a: Array in ArtPacks.AREAS:
		var key := str(a[0])
		var items: Array = [[I18n.t("As above"), ""]]
		for id: String in _ids():
			items.append([ArtPacks.title(id), id])
		var now := str(choice.get(key, ""))
		var r := SettingsKit.option(I18n.t(str(a[1])), I18n.t(str(a[3])), items, now if _ids().has(now) else "", func(v: Variant) -> void: ArtPacks.choose(key, str(v), world))
		r.name = "Art_" + key
		out.append(r)
	return out


static func _ids() -> Array[String]:
	var out := ArtPacks.installed()
	out.append(ArtPacks.BASIC)
	return out


static func _load(id: String, rect: Control) -> void:
	var ref: WeakRef = weakref(rect)
	var tex := await ArtPacks.preview(id)
	var r := ref.get_ref() as TextureRect
	if r != null:
		r.texture = tex


## Loads one of ArtPacks.references() into a picture field.
static func load_reference(ref: Dictionary, rect: TextureRect) -> void:
	var to: WeakRef = weakref(rect)
	rect.set_meta("ref", ref)
	rect.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var tex := await ArtPacks.reference_picture(ref)
	var r := to.get_ref() as TextureRect
	if r != null and tex != null and r.get_meta("ref") == ref:
		r.texture = tex


## The pictures that show a style, large, one after the other (← →).
static func show_references(owner: Node, id: String, offer: Dictionary, first := 0) -> void:
	var refs := ArtPacks.references(id, offer)
	if refs.is_empty():
		return
	var at := [clampi(first, 0, refs.size() - 1)]
	var pic := TextureRect.new()
	pic.name = "Large"
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pic.custom_minimum_size = (Vector2(owner.get_window().size) * 0.62).min(UI.sv(1100, 640)).floor()
	pic.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var title := UI.label("")
	title.name = "Caption"
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var go := func(step: int) -> void:
		at[0] = posmod(at[0] + step, refs.size())
		title.text = "%s   ·   %d / %d" % [refs[at[0]]["title"], at[0] + 1, refs.size()]
		load_reference(refs[at[0]], pic)
	var back := UI.icon_button("chevron-left", I18n.t("Previous picture"), go.bind(-1))
	back.name = "Back"
	var next := UI.icon_button("chevron-right", I18n.t("Next picture"), go.bind(1))
	next.name = "Next"
	go.call(0)
	var name_ := ArtPacks.offer_text(offer, "name") if not offer.is_empty() else ArtPacks.title(id)
	var d := UI.dialog(owner, name_, UI.vbox([pic, UI.hbox([back, title, next], 8)], 8), Callable(), I18n.t("Close"), 480)
	d.name = "ArtReferences"
	d.window_input.connect(func(e: InputEvent) -> void:
		if e is InputEventKey and e.pressed and (e as InputEventKey).keycode in [KEY_LEFT, KEY_RIGHT]:
			go.call(-1 if (e as InputEventKey).keycode == KEY_LEFT else 1)
			d.set_input_as_handled())


## The description of a style for picture AIs, to read and to copy, and the pictures to give along.
static func show_guide(owner: Node, id: String) -> void:
	var text := RichTextLabel.new()
	text.bbcode_enabled = true
	text.selection_enabled = true
	text.fit_content = true
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.text = Markdown.to_bbcode(ArtPacks.guide(id))
	var box := UI.scroll(text)
	box.custom_minimum_size = UI.sv(720, 420)
	var parts: Array = [box]
	var folder := ArtPacks.references_dir(id)
	if not folder.is_empty():
		var strip := UI.hbox([], 6)
		strip.name = "References"
		var refs := ArtPacks.references(id)
		for i in mini(refs.size(), 8):
			var pic := TextureRect.new()
			pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
			pic.custom_minimum_size = UI.sv(60, 56)
			pic.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			pic.tooltip_text = str(refs[i]["title"])
			load_reference(refs[i], pic)
			strip.add_child(pic)
		var show := UI.button(I18n.t("Show folder"), "folder-open", func() -> void: UI.reveal(folder))
		show.name = "Folder"
		parts = [UI.hbox([UI.expand(UI.muted(I18n.t("Reference pictures: give two to four of them to the picture AI along with the text."), true)), show], 12), strip, box]
	var d := UI.dialog(owner, ArtPacks.title(id), UI.vbox(parts, 10), func() -> void:
		DisplayServer.clipboard_set(ArtPacks.guide(id))
		App.toast(I18n.t("Copied."), "success"), I18n.t("Copy text"), 760)
	d.name = "ArtGuide"


## Installs a style of the offer and tells how it went (await). The first style of all is used at once. -> true = installed
static func get_style(owner: Node, offer: Dictionary) -> bool:
	var r := await ArtPacks.download(offer)
	if not bool(r["ok"]):
		if is_instance_valid(owner):
			UI.alert(owner, I18n.t("Picture styles"), I18n.t(str(r["error"])))
		return false
	_use_first(str(r["id"]))
	return true


## A style package from a file: asked first, then installed.
static func install_path(owner: Node, path: String) -> void:
	if not await PackDialog.confirm_install(owner, path):
		return
	var r := ArtPacks.install_file(path)
	if not bool(r["ok"]):
		UI.alert(owner, I18n.t("Install package"), I18n.t(str(r["error"])))
	elif not _use_first(str(r["id"])):
		var id := str(r["id"])
		if ArtPacks.style_of(ArtPacks.ALL, "-") != id:
			UI.confirm(owner, I18n.t("Installed"), I18n.t("“%s” is installed. Use it now?") % r["name"], func() -> void: ArtPacks.choose(ArtPacks.ALL, id), I18n.t("Use it"))
		else:
			App.toast(I18n.t("“%s” is installed.") % r["name"], "success")


static func _use_first(id: String) -> bool:
	if not str(ArtPacks.global_choice().get(ArtPacks.ALL, "")).is_empty():
		return false
	ArtPacks.choose(ArtPacks.ALL, id)
	App.toast(I18n.t("“%s” is installed and in use.") % ArtPacks.title(id), "success")
	return true
