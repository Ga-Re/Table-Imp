class_name ThemePictures
extends RefCounted
## The wide title pictures of the picture styles (art/, area "themes"): 2048 px wide, their left third dark (the title stands
## there). A campaign without a cover image shows one of the chosen style, always the same one; choose() takes one as its cover.
## The styles of the app use the same file names, so a campaign keeps its theme when the style changes.

const STANDARD := "tiefe"


## Ids ("art:<style>/themes/<name>") of the style in use for the campaign's world.
static func files(campaign_id := "") -> PackedStringArray:
	var wid := Conditions.world_of_campaign(campaign_id)
	var out := ArtPacks.all("themes", wid if not wid.is_empty() else "-" if not campaign_id.is_empty() else "")
	return out if not out.is_empty() else ArtPacks.pictures_of(ArtPacks.BASIC, "themes")


static func title(id: String) -> String:
	return ArtPacks.picture_title(id)


## The picture of a campaign without a cover image ("" = none there at all). Another picture in the style changes it only for the
## campaigns that get the new one.
static func of(campaign_id: String) -> String:
	var best := ""
	var most := -1
	for p in files(campaign_id):
		var stem := p.get_file().get_basename()
		if campaign_id.is_empty() and stem == STANDARD:
			return p
		var n := (campaign_id + stem).md5_text().left(8).hex_to_int()
		if n > most:
			most = n
			best = p
	return best


## Dialog with those of every installed style, the one in use first; cb.call(item) with the library item of the chosen one (it is
## put into the library for that, so it stays when the style goes).
static func choose(owner: Node, cb: Callable) -> void:
	var box := UI.vbox([], 14)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var list := UI.scroll(box)
	list.custom_minimum_size = UI.sv(780, 480)
	var win := UI.dialog(owner, I18n.t("Theme pictures"), list, Callable(), I18n.t("Cancel"), 800)
	var styles: Array[String] = [ArtPacks.style_of("themes")]
	for id in ArtPacks.installed():
		if not styles.has(id):
			styles.append(id)
	for style in styles:
		var ids := ArtPacks.pictures_of(style, "themes")
		if ids.is_empty():
			continue
		var tiles := UI.flow([], 10)
		tiles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for p in ids:
			tiles.add_child(_tile(p, win, cb))
		if styles.size() > 1:
			var head := UI.label(ArtPacks.title(style), "Section")
			head.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			box.add_child(head)
		box.add_child(tiles)


static func _tile(p: String, win: Node, cb: Callable) -> Button:
	var rect := TextureRect.new()
	rect.custom_minimum_size = UI.sv(236, 99)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var name_l := UI.label(title(p), "Small")
	name_l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := UI.vbox([rect, name_l], 4)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tile := UI.button("", "", func() -> void:
		win.queue_free()
		var item := take(p)
		if not item.is_empty() and cb.is_valid():
			cb.call(item), "Flat")
	tile.name = p.get_file().get_basename()
	tile.tooltip_text = title(p)
	tile.custom_minimum_size = UI.sv(248, 134)
	tile.add_child(box)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, UI.s(6))
	var ref: WeakRef = weakref(rect)
	Library.request_thumbnail(p, func(tex: Variant) -> void:
		var r := ref.get_ref() as TextureRect
		if r != null and tex is Texture2D:
			r.texture = tex, 512)
	return tile


## Into the library (one that is there already is not copied again).
static func take(id: String) -> Dictionary:
	var file := ArtPacks.file_of(id)
	if file.is_empty():
		return {}
	var copy := App.cache_dir("themes").path_join(id.trim_prefix(ArtPacks.PREFIX).get_slice("/", 0) + "-" + file.get_file())
	if not Store.write_bytes(copy, FileAccess.get_file_as_bytes(file)):
		return {}
	return Library.import_file(copy, {"kind": "image", "name": title(id), "silent": true})
