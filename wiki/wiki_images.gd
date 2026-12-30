class_name WikiImages
extends RefCounted
## Several pictures of a wiki entry (plan docs/PLAN-wiki-merge.md §7): the main picture stays in "image" (profile box,
## token fallback, Obsidian), further ones go to "images" – a list of links to files next to the note, as Obsidian keeps
## them; "image_captions" holds a caption per picture. Index 0 is always the main picture. Also: the big viewer and the cover picture of an entry
## (its own picture, else the NPC portrait or the character's picture) for the gallery.

const KEY := "images"
const CAPTIONS := "image_captions"         # one per picture, the main one first ("" = none)


## [{file (absolute), link, caption}] – the main picture first.
static func list(n: Dictionary) -> Array:
	var out: Array = []
	var caps: Variant = Wiki.field(n, CAPTIONS)
	var cap_list: Array = caps if caps is Array else []
	var main := str(Wiki.field(n, "image")).strip_edges()
	var raw: Array = [main] if not main.is_empty() else []
	var more: Variant = Wiki.field(n, KEY)
	raw.append_array(more if more is Array else [])
	for i in raw.size():
		var p := _parse(n, str(raw[i]))
		if str(p["file"]).is_empty():
			continue
		if str(p["caption"]).is_empty() and i < cap_list.size():
			p["caption"] = str(cap_list[i])
		out.append(p)
	return out


## How many pictures the entry names, those whose file is missing too.
static func count_named(n: Dictionary) -> int:
	var more: Variant = Wiki.field(n, KEY)
	return int(not str(Wiki.field(n, "image")).strip_edges().is_empty()) + ((more as Array).size() if more is Array else 0)


static func _parse(n: Dictionary, raw: String) -> Dictionary:
	var v := raw.strip_edges()
	var wiki := v.begins_with("[[") or v.begins_with("![[")
	var inner := v.trim_prefix("!").trim_prefix("[[").trim_suffix("]]") if wiki else v
	var target := inner.get_slice("|", 0).strip_edges() if wiki else inner
	var caption := inner.substr(inner.find("|") + 1).strip_edges() if wiki and inner.contains("|") else ""
	return {"file": Notes.resolve_attachment(n, target, wiki), "link": "[[%s]]" % target if wiki else target, "caption": caption}


static func _store(n: Dictionary, items: Array) -> void:
	var extra: Dictionary = n["extra"]
	for k: String in ["image", "image_caption", KEY, CAPTIONS]:
		extra.erase(k)
	if not items.is_empty():
		extra["image"] = str(items[0]["link"])
		if items.size() > 1:
			extra[KEY] = items.slice(1).map(func(it: Dictionary) -> String: return str(it["link"]))
		var caps: Array = items.map(func(it: Dictionary) -> String: return str(it.get("caption", "")))
		if caps.any(func(c: String) -> bool: return not c.is_empty()):
			extra[CAPTIONS] = caps
	NotesOps.save(n)


## Add a picture file (copied next to the note). The first one becomes the main picture. -> false on failure.
static func add(n: Dictionary, source: String, caption: String = "") -> bool:
	var r := Notes.add_attachment_ex(n, source, "", {"shrink": true})
	if not bool(r.get("ok", false)):
		return false
	var items := list(n)
	items.append({"file": source, "link": str(r["link"]), "caption": caption})
	_store(n, items)
	return true


static func remove(n: Dictionary, index: int) -> void:
	var items := list(n)
	if index >= 0 and index < items.size():
		items.remove_at(index)
		_store(n, items)


static func make_main(n: Dictionary, index: int) -> void:
	var items := list(n)
	if index > 0 and index < items.size():
		var it: Dictionary = items[index]
		items.remove_at(index)
		items.insert(0, it)
		_store(n, items)


static func move(n: Dictionary, index: int, delta: int) -> void:
	var items := list(n)
	var to := index + delta
	if index < 0 or index >= items.size() or to < 0 or to >= items.size():
		return
	var it: Dictionary = items[index]
	items.remove_at(index)
	items.insert(to, it)
	_store(n, items)


static func set_caption(n: Dictionary, index: int, caption: String) -> void:
	var items := list(n)
	if index >= 0 and index < items.size():
		items[index]["caption"] = caption.strip_edges()
		_store(n, items)


## Add picture files to an entry (the first one of an entry without any becomes its main picture). They are read, made
## smaller and copied in the background; the entry is read and saved once, after all of them. before: called right before
## that (unsaved text goes first); after(stored: int): called at the end. Both may belong to a node that is gone by then.
static func take_files(id: String, files: PackedStringArray, before: Callable = Callable(), after: Callable = Callable()) -> void:
	var pics := Array(files).filter(func(f: String) -> bool: return Notes.IMAGE_EXTS.has(f.get_extension().to_lower()))
	var note := Notes.get_note(id)
	var paths: Array = []
	if not note.is_empty() and not pics.is_empty():
		var r: Variant = await Store.run_async(func() -> Array:
			var out: Array = []
			for f: String in pics:
				if Store.quitting():
					break
				var got := Notes.add_attachment_ex(note, f, "", {"shrink": true})
				if bool(got["ok"]):
					out.append(str(got["path"]))
			return out, "wiki pictures")
		if r is Array:
			paths = r
	if before.is_valid():
		before.call()
	var n := attach(id, paths)
	if after.is_valid():
		after.call(n)


## Stored picture files (absolute) become the entry's last pictures. -> how many.
static func attach(id: String, paths: Array) -> int:
	var n := Notes.get_note(id)
	if n.is_empty() or paths.is_empty():
		return 0
	var links := paths.map(func(p: String) -> String: return Notes.relative_link(Notes.note_dir(n), p))
	if list(n).is_empty():
		Wiki.set_field(n, "image", links.pop_front(), links.is_empty())
		if links.is_empty():
			return 1
	var items := list(n)
	for l: String in links:
		items.append({"link": l, "caption": ""})
	_store(n, items)
	return paths.size()


## The cover of an entry: {file} or {asset} (library id), {} = none.
static func cover(n: Dictionary) -> Dictionary:
	var f := Wiki.image_path(n)
	if not f.is_empty():
		return {"file": f}
	var kind := Wiki.kind_of(n)
	if kind in ["npc", "enemy"]:
		var npc := NpcStore.get_npc(str(Wiki.field(n, "dmc_npc")))
		var a := str(npc.get("portrait_asset", "")) if not npc.is_empty() else str(Wiki.field(n, "dmc_portrait"))
		if not a.is_empty():
			return {"asset": a}
	elif kind == "pc":
		var ch := Campaigns.get_character(str(Wiki.field(n, TypeLinks.CHARACTER_KEY)))
		var a := PeopleUtil.picture_of(ch) if not ch.is_empty() else ""
		if not a.is_empty():
			return {"asset": a}
	var more := list(n)
	return {"file": str(more[0]["file"])} if not more.is_empty() else {}


## cover(), else the picture the chosen picture style has for the entry's type, else (not `real`) its placeholder.
static func shown(n: Dictionary, wid: String, real := false) -> Dictionary:
	var c := cover(n)
	if not c.is_empty():
		return c
	var kind := Wiki.kind_of(n)
	var a := ArtPacks.find("wiki", kind, wid) if real else ArtPacks.show("wiki", kind, kind, wid)
	return {"asset": a} if not a.is_empty() else {}


## Fill a TextureRect with a cover ({file} / {asset}); size: the longer side needed (pixels).
static func load_into(tr_: TextureRect, c: Dictionary, size: int = 512) -> void:
	if c.has("file"):
		tr_.texture = RichImage.texture_async(str(c["file"]), size <= RichImage.SMALL_PX)
	elif c.has("asset"):
		var ref: WeakRef = weakref(tr_)
		Library.request_thumbnail(str(c["asset"]), func(t: Variant) -> void:
			var r := ref.get_ref() as TextureRect
			if r != null and t is Texture2D:
				r.texture = t, size)

# ================================================================ the big view

## The pictures large, one at a time: ← / → (keys too), the caption below. Esc or a click outside closes.
static func show_viewer(owner: Node, items: Array, index: int = 0) -> void:
	if items.is_empty() or owner == null or not owner.is_inside_tree():
		return
	var pop := PopupPanel.new()
	pop.name = "WikiImageViewer"
	var pic := TextureRect.new()
	pic.custom_minimum_size = UI.sv(820, 560)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var cap := UI.muted("")
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cap.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var count := UI.muted("")
	var at := [clampi(index, 0, items.size() - 1)]
	var show := func() -> void:
		var it: Dictionary = items[at[0]]
		pic.texture = RichImage.texture_async(str(it["file"]))
		cap.text = str(it.get("caption", ""))
		count.text = "%d / %d" % [at[0] + 1, items.size()]
	var prev := UI.icon_button("chevron-left", I18n.t("Previous picture"), func() -> void:
		at[0] = (at[0] - 1 + items.size()) % items.size()
		show.call())
	var next := UI.icon_button("chevron-right", I18n.t("Next picture"), func() -> void:
		at[0] = (at[0] + 1) % items.size()
		show.call())
	prev.visible = items.size() > 1
	next.visible = items.size() > 1
	var row := UI.hbox([prev, pic, next], 6)
	pic.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pop.add_child(UI.margin(UI.vbox([row, cap, count], 6), 10))
	pop.window_input.connect(func(e: InputEvent) -> void:
		if e is InputEventKey and e.pressed:
			if (e as InputEventKey).keycode == KEY_LEFT:
				prev.pressed.emit()
			elif (e as InputEventKey).keycode == KEY_RIGHT:
				next.pressed.emit())
	owner.add_child(pop)
	pop.popup_hide.connect(pop.queue_free)
	show.call()
	pop.popup_centered()
