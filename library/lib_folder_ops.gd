class_name LibFolderOps
extends RefCounted
## What the user does with own folders (Library.folders): the dialogs, the row menu, the message with "Undo" and the steps for
## ⌘Z / ⇧⌘Z. Used by the library view and the suggestion dialog.
##   owner  the control dialogs belong to
##   host   the control that shows the message (LibActionBanner)

const MAX_STEPS := 50

static var _undo: Array = []            # [{text, steps}], the newest last
static var _redo: Array = []

# ================================================================ steps

## Steps that were carried out (operations of Library.folders, {} = nothing happened) become one undo step. text "" = no message.
## Nothing happened: the reason, if there is one. -> something changed?
static func done(host: Control, steps: Array, text: String = "") -> bool:
	var real := steps.filter(func(s: Dictionary) -> bool: return not s.is_empty())
	if real.is_empty():
		if not Library.folders.last_error.is_empty():
			App.toast(Library.folders.last_error, "warning")
		return false
	_undo.append({"text": text, "steps": real})
	if _undo.size() > MAX_STEPS:
		_undo.pop_front()
	_redo.clear()
	if not text.is_empty():
		LibActionBanner.show_on(host, text, I18n.t("Undo"), func() -> void: undo(host), 8.0, "rotate-ccw")
	return true


static func undo(host: Control = null) -> bool:
	return _take(host, _undo, _redo, I18n.t("Undone."))


static func redo(host: Control = null) -> bool:
	return _take(host, _redo, _undo, I18n.t("Done again."))


static func _take(host: Control, from: Array, to: Array, text: String) -> bool:
	if from.is_empty():
		return false
	if not Library.folders.can_change():    # loading or damaged: the steps are still good later
		App.toast(Library.folders.last_error, "warning")
		return true
	while not from.is_empty():
		var e: Dictionary = from.pop_back()
		var back: Array = []
		var steps: Array = e["steps"]
		for i in range(steps.size() - 1, -1, -1):
			var s := Library.folders.undo(steps[i])
			if not s.is_empty():
				back.append(s)
		if back.is_empty():
			continue                        # of another workspace, or nothing left of it
		to.append({"text": e["text"], "steps": back})
		_dismiss(host)
		App.toast(text, "info")
		return true
	return false


## The offer "Undo" of a step that was just taken back goes.
static func _dismiss(host: Control) -> void:
	if host == null or not host.has_meta(LibActionBanner.META_KEY):
		return
	var b: Variant = host.get_meta(LibActionBanner.META_KEY)
	if is_instance_valid(b) and b is LibActionBanner and (b as LibActionBanner).action_button.text == I18n.t("Undo"):
		(b as LibActionBanner).dismiss()

# ================================================================ operations

## "1 entry" / "7 entries"
static func entries(n: int) -> String:
	return I18n.t("1 entry") if n == 1 else I18n.t("%d entries") % n


static func folders(n: int) -> String:
	return I18n.t("1 folder") if n == 1 else I18n.t("%d folders") % n


static func name_of(fid: String) -> String:
	return str(Library.folders.get_folder(fid).get("name", ""))


## Items into a folder ("" = out of their folder).
static func assign(host: Control, ids: Array, fid: String) -> bool:
	var s := Library.folders.assign(ids, fid)
	return done(host, [s], _moved_text(s, ids, fid))


static func _moved_text(s: Dictionary, ids: Array, fid: String) -> String:
	if s.is_empty():
		return ""
	var n := int(s["moved"])
	var one := ""
	if n == 1:
		for id: Variant in s["items"]:
			one = str(Library.get_item(str(id)).get("name", ""))
	var text := ""
	if fid.is_empty():
		text = I18n.t("“%s” now lies in no folder.") % one if n == 1 else I18n.t("%d entries now lie in no folder.") % n
	else:
		text = I18n.t("“%s” moved to “%s”.") % [one, name_of(fid)] if n == 1 else I18n.t("%d entries moved to “%s”.") % [n, name_of(fid)]
	var stay := int(s["skipped"])
	if stay > 0 and ids.size() > 1:
		text += " " + (I18n.t("1 entry of another category stays.") if stay == 1 else I18n.t("%d entries of other categories stay.") % stay)
	return text


static func move_folder(host: Control, fid: String, parent: String) -> bool:
	var s := Library.folders.move_folder(fid, parent)
	return done(host, [s], I18n.t("Folder “%s” moved to “%s”.") % [name_of(fid), name_of(parent)] if not parent.is_empty() else I18n.t("Folder “%s” moved to the top.") % name_of(fid))


## Dialog: a new folder below `parent`; ids = entries that go into it at once. made.call(folder id).
static func new_folder(owner: Node, host: Control, cat: String, parent: String = "", ids: Array = [], made: Callable = Callable()) -> void:
	var hint := I18n.t("In “%s”") % Library.folders.path_text(parent) if not parent.is_empty() else I18n.t("In “%s”") % LibFolderTree.label_of(cat)
	if not ids.is_empty():
		hint += "  ·  " + (I18n.t("1 entry goes into it.") if ids.size() == 1 else I18n.t("%d entries go into it.") % ids.size())
	ask_name(owner, I18n.t("New folder"), hint, "", func(n: String) -> String: return Library.folders.check_name(cat, parent, n), func(n: String) -> void:
		var s := Library.folders.create(cat, n, parent, {}, ids)
		if done(host, [s], _moved_text(s, ids, str(s.get("id", ""))) if int(s.get("moved", 0)) > 0 else "") and made.is_valid():
			made.call(str(s["id"])), I18n.t("Create"))


static func rename(owner: Node, host: Control, fid: String) -> void:
	var f := Library.folders.get_folder(fid)
	if f.is_empty():
		return
	ask_name(owner, I18n.t("Rename folder"), I18n.t("Name"), str(f["name"]), func(n: String) -> String: return Library.folders.check_name(str(f["cat"]), str(f["parent"]), n, fid),
		func(n: String) -> void: done(host, [Library.folders.rename(fid, n)]), I18n.t("Rename"))


## Name dialog that says at once why a name cannot be used. check.call(name) -> reason or "".
static func ask_name(owner: Node, title: String, hint: String, text: String, check: Callable, ok: Callable, ok_text: String) -> AcceptDialog:
	var e := UI.line_edit(I18n.t("Name"), text)
	e.name = "FolderName"
	e.max_length = LibFolders.MAX_NAME
	var top := UI.muted(hint, true)
	top.custom_minimum_size.x = UI.s(370)
	top.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var why := UI.label(" ", "Small")
	why.name = "Why"
	why.add_theme_color_override("font_color", AppTheme.DANGER)
	why.clip_text = true
	why.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var d := UI.dialog(owner, title, UI.vbox([top, e, why], 6), func() -> void: ok.call(e.text), ok_text, 400)
	var tell := func(_t: String = "") -> void:
		var err := str(check.call(e.text))
		d.get_ok_button().disabled = not err.is_empty()
		why.text = err if not err.is_empty() and not e.text.strip_edges().is_empty() else " "
	e.text_changed.connect(tell)
	tell.call()
	d.register_text_enter(e)
	e.grab_focus.call_deferred()
	e.select_all.call_deferred()
	return d


static func look(owner: Node, host: Control, fid: String) -> void:
	var f := Library.folders.get_folder(fid)
	if not f.is_empty():
		WikiLook.pick(owner, str(f["name"]), str(f["icon"]), str(f["color"]), "folder", AppTheme.MUTED,
			func(icon: String, color: String) -> void: done(host, [Library.folders.set_look(fid, icon, color)]))


static func remove(owner: Node, host: Control, fid: String) -> void:
	var f := Library.folders.get_folder(fid)
	if f.is_empty():
		return
	var n := Library.folders.items_in(fid).size()
	var subs := Library.folders.branch(fid).size() - 1
	var name := str(f["name"])
	var parts: Array = []
	if n > 0:
		parts.append(entries(n))
	if subs > 0:
		parts.append(I18n.t("1 sub-folder") if subs == 1 else I18n.t("%d sub-folders") % subs)
	var text := I18n.t("Delete the empty folder “%s”?") % name
	if not parts.is_empty():
		text = I18n.t("Delete the folder “%s”? What it holds (%s) moves one level up; no entry is deleted.") % [name, parts[0] if parts.size() == 1 else I18n.t("%s and %s") % parts]
	UI.confirm(owner, I18n.t("Delete folder"), text, func() -> void:
		done(host, [Library.folders.delete(fid)], I18n.t("Folder “%s” deleted. Its entries are still there.") % name if n > 0 else I18n.t("Folder “%s” deleted.") % name), I18n.t("Delete"))


## Dialog "Move to folder": the folders of the category as a tree, "In no folder" at the top, "New folder …".
static func choose(owner: Node, host: Control, ids: Array) -> AcceptDialog:
	var cats := {}
	for id: Variant in ids:
		var c := Library.folders.cat_of(str(id))
		if not c.is_empty():
			cats[c] = int(cats.get(c, 0)) + 1
	if cats.is_empty():
		return null
	if cats.size() > 1:
		App.toast(I18n.t("A folder holds entries of one category. Select entries of one category only."), "warning")
		return null
	var cat := str(cats.keys()[0])
	var tree := LibFolderTree.new()
	tree.name = "FolderTree"
	tree.show_unsorted = false
	tree.always_open = true
	for f: Dictionary in Library.folders.tree(cat):
		tree.open[f["id"]] = true
	tree.fill([{"key": cat, "cat": cat, "label": I18n.t("In no folder"), "icon": "inbox", "count": -1}])
	tree.select_at(cat, Library.folders.folder_of(str(ids[0])))
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.custom_minimum_size = UI.sv(340, 260)
	var what := UI.muted(I18n.t("“%s”") % str(Library.get_item(str(ids[0])).get("name", "")) if ids.size() == 1 else I18n.t("%d entries") % ids.size())
	what.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	what.clip_text = true
	what.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var box := UI.vbox([what, UI.panel(tree, "Inset")], 8)
	(box.get_child(1) as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	var go := func() -> void: assign(host, ids, str(tree.current()[1]))
	var d := UI.dialog(owner, I18n.t("Move to folder"), box, go, I18n.t("Move"), 400, 420)
	tree.item_activated.connect(func() -> void:
		d.hide()
		go.call()
		d.queue_free())
	var add := UI.button(I18n.t("New folder …"), "folder-plus", func() -> void:
		var parent := str(tree.current()[1])
		d.hide()
		new_folder(owner, host, cat, parent, ids)
		d.queue_free(), "Flat", I18n.t("Make a folder below the chosen one and move the entries there"))
	add.name = "NewFolder"
	add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(add)
	return d


## Dialog "Move folder": below another folder or to the top. The folder itself is not in the tree; a place it cannot go to says why.
static func choose_parent(owner: Node, host: Control, fid: String) -> AcceptDialog:
	var f := Library.folders.get_folder(fid)
	if f.is_empty():
		return null
	var cat := str(f["cat"])
	var tree := LibFolderTree.new()
	tree.name = "FolderTree"
	tree.show_unsorted = false
	tree.always_open = true
	tree.without = fid
	for e: Dictionary in Library.folders.tree(cat):
		tree.open[e["id"]] = true
	tree.fill([{"key": cat, "cat": cat, "label": I18n.t("%s (top)") % LibFolderTree.label_of(cat), "icon": LibFolderTree.icon_of(cat), "count": -1}])
	tree.select_at(cat, str(f["parent"]))
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.custom_minimum_size = UI.sv(340, 260)
	var what := UI.muted(I18n.t("Move “%s” to") % str(f["name"]))
	what.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	what.clip_text = true
	what.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var why := UI.label(" ", "Small")
	why.name = "Why"
	why.clip_text = true
	why.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var inset := UI.panel(tree, "Inset")
	inset.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var go := func() -> void: move_folder(host, fid, str(tree.current()[1]))
	var d := UI.dialog(owner, I18n.t("Move folder"), UI.vbox([what, inset, why], 8), go, I18n.t("Move"), 400, 420)
	var tell := func(_key: String = "", _folder: String = "") -> void:
		var err := Library.folders.check_move(fid, str(tree.current()[1]))
		d.get_ok_button().disabled = not err.is_empty()
		why.text = err if not err.is_empty() else " "
	tree.picked.connect(tell)
	tree.item_activated.connect(func() -> void:
		if not d.get_ok_button().disabled:
			d.hide()
			go.call()
			d.queue_free())
	tell.call()
	return d


# ================================================================ import into a folder

## Options for files that are imported into a folder: the folder and the category it stands for (LibImport._folder_category).
## onto = dropped onto the folder itself: every loose picture gets that category, one dropped on "Stone" becomes a texture. Else
## (the folder is merely open) only pictures nothing else speaks for get it; a battle map, a token … goes to the top of its
## own category. A layer chosen in the import preview, sounds and the content of archives keep what they are.
## chip = the narrower category that is shown ("path"), "" = none.
static func import_opts(fid: String, chip: String = "", onto: bool = false) -> Dictionary:
	var cat := str(Library.folders.get_folder(fid).get("cat", ""))
	if cat.is_empty():
		return {}
	var out := {"folder": fid, "folder_onto": onto}
	match cat:
		"surface": out["folder_category"] = chip if chip in ["terrain", "path", "pattern", "roof", "texture"] else "texture"
		"image": out["folder_category"] = chip if chip in ["object", "portal", "wall", "light_texture", "portrait", "other"] else "object"
		"token", "effect", "map_image", "handout": out["folder_category"] = cat
		"sound":
			if chip in Model.SOUND_CATEGORIES:
				out["folder_category"] = chip
	return out


static func has_archive(paths: PackedStringArray) -> bool:
	for p in paths:
		var ext := p.get_extension().to_lower()
		if ext == "dungeondraft_pack" or LibArchive.EXTS.has(ext):
			return true
	return false
