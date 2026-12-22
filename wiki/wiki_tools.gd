class_name WikiTools
extends RefCounted
## The tools of the former notes view, now in the wiki's ⋯ menus (plan docs/PLAN-wiki-merge.md §4.6): export as Markdown,
## clean up formatting, unused pictures, open in Obsidian, sync conflicts, re-read from disk, the sync targets.
## Also the entries of a normal folder (folder_pages) and the print choice (print_entries), for the folders of the wiki
## list (gallery / print / export of a folder or a smart folder: WikiSmart.pages for those).


## The entries of the normal folder rel of a category and of its sub-folders (WikiFolders), A–Z, as light page entries.
## scope as the wiki list's scope chip; players_cid: the players' view (only what that campaign knows); pages: the
## entries to look at (e.g. what the list shows; null = the scope's).
static func folder_pages(wid: String, cat_id: String, rel: String, cid: String, scope: String = "both", players_cid: String = "", pages: Variant = null) -> Array:
	var low := rel.strip_edges().to_lower()
	if low.is_empty():
		return []
	var want := {}
	for e: Dictionary in WikiFolders.tree(wid, cat_id, cid, scope, pages, players_cid):
		var r := str(e["rel"]).to_lower()
		if r == low or r.begins_with(low + "/"):
			for id: Variant in e["ids"]:
				want[str(id)] = true
	var out := Wiki.pages(wid).filter(func(p: Dictionary) -> bool: return want.has(str(p["id"])))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	return out


## The print view of entries (WikiPrint): in the players' view (players) their version; with a current campaign (cid) a
## choice between everything and what its players know; else everything. players_ids: the entries the players' version
## prints instead of ids (null = ids), e.g. a smart folder evaluated as its players see it (its GM-evaluated entries
## could tell them which known entries match rules on GM fields); none of them: nothing is printed, the title neither.
static func print_entries(owner: Node, ids: Array, title: String, players: String = "", cid: String = "", players_ids: Variant = null) -> void:
	var for_players: Array = players_ids if players_ids is Array else ids
	if not players.is_empty():
		WikiPrint.open(for_players, players, title)
		return
	if cid.is_empty():
		WikiPrint.open(ids, "", title)
		return
	UI.context_menu(owner, [
		[I18n.t("Everything (for you)"), "eye", func() -> void: WikiPrint.open(ids, "", title)],
		[I18n.t("What the players know"), "users", func() -> void: WikiPrint.open(for_players, cid, title)],
	])


static func export_markdown(owner: Node, ids: Array) -> void:
	if ids.is_empty():
		App.toast(I18n.t("No notes to export."), "warning")
		return
	UI.pick_file(owner, func(dir: String) -> void:
		var r := NotesOps.export_markdown(ids, dir)
		var text := I18n.t("%d Markdown file(s) exported.") % int(r["notes"])
		if int(r["images"]) > 0:
			text += " " + (I18n.t("1 picture copied.") if int(r["images"]) == 1 else I18n.t("%d pictures copied.") % int(r["images"]))
		App.toast(text, "success"),
		"dir", [], I18n.t("Choose export folder"))


static func clean_formatting(owner: Node, ids: Array) -> void:
	if ids.is_empty():
		return
	var todo := NotesOps.formatting_candidates(ids)
	if todo.is_empty():
		App.toast(I18n.t("The formatting is already clean.") if ids.size() == 1 else I18n.t("The formatting of all %d notes is already clean.") % ids.size())
		return
	var text := (I18n.t("Literal formatting tags such as <b> or <br> in “%s” become normal formatting; a heading that repeats the title is removed. Code stays untouched. A backup copy is kept in notes/.backup.") % str(Notes.get_note(str(todo[0])).get("title", ""))) if todo.size() == 1 \
		else I18n.t("%d notes contain literal formatting tags such as <b> or <br> (or a heading that repeats the title). They become normal formatting; code stays untouched. Backup copies are kept in notes/.backup.") % todo.size()
	UI.confirm(owner, I18n.t("Clean up formatting"), text, func() -> void:
		var res := NotesOps.clean_formatting(todo)
		if int(res["changed"]) > 0:
			App.toast((I18n.t("Formatting cleaned up in %d note.") if int(res["changed"]) == 1 else I18n.t("Formatting cleaned up in %d notes.")) % int(res["changed"]), "success")
		else:
			App.toast(I18n.t("Nothing was changed."), "warning"), I18n.t("Clean up"))


static func _scope_label(campaign_id: String) -> String:
	if campaign_id.is_empty():
		return I18n.t("World notes")
	return str(Campaigns.get_campaign(campaign_id).get("name", campaign_id))


## Pictures in the attachment folder no note uses: a list to move to the trash.
static func clean_up_pictures(owner: Node, campaign_id: String) -> void:
	var input := Notes.unused_scan_input(campaign_id)
	var wr: WeakRef = weakref(owner)
	Store.spawn(func() -> void:
		var unused := Notes.find_unused_attachments(input)
		(func() -> void:
			var o: Object = wr.get_ref()
			if o != null:
				_confirm_clean_up(o as Node, campaign_id, unused)).call_deferred(), "unused pictures")


static func _confirm_clean_up(owner: Node, campaign_id: String, unused: PackedStringArray) -> void:
	if unused.is_empty():
		App.toast(I18n.t("No unused pictures in “%s”.") % _scope_label(campaign_id))
		return
	var list := ItemList.new()
	list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	list.select_mode = ItemList.SELECT_MULTI
	var total := 0
	for p in unused:
		var fa := FileAccess.open(p, FileAccess.READ)
		var size := fa.get_length() if fa != null else 0
		total += size
		list.add_item("%s   (%s)" % [p.get_file(), String.humanize_size(size)], UI.icon("image", 16, AppTheme.MUTED))
		list.set_item_tooltip(list.item_count - 1, p)
	var text := (I18n.t("1 picture in the attachment folder of “%s” is not used by any note.") % _scope_label(campaign_id)) if unused.size() == 1 \
		else I18n.t("%d pictures in the attachment folder of “%s” are not used by any note.") % [unused.size(), _scope_label(campaign_id)]
	var where := (I18n.t("It goes to the trash (%s); notes are not changed.") if unused.size() == 1 else I18n.t("They go to the trash (%s); notes are not changed.")) % String.humanize_size(total)
	list.custom_minimum_size = Vector2(UI.s(440), clampf(unused.size() * UI.s(28) + UI.s(10), UI.s(44), UI.s(220)))
	var info := UI.paragraph(text + " " + where)
	info.custom_minimum_size.x = UI.s(440)
	var dlg := UI.dialog(owner, I18n.t("Clean up unused pictures"), UI.vbox([info, list], 10), func() -> void:
		var n := Notes.trash_attachments(unused)
		App.toast((I18n.t("1 picture moved to the trash.") if n == 1 else I18n.t("%d pictures moved to the trash.") % n), "success"), I18n.t("Move to trash"), 480)
	if dlg != null:
		dlg.get_ok_button().theme_type_variation = "Danger"


static func open_in_obsidian(id: String) -> void:
	var path := NotesSync.remote_file_path(id)
	if path.is_empty() or not FileAccess.file_exists(path):
		App.toast(I18n.t("This note is not in a sync folder yet. Sync first."), "warning")
		return
	if not NotesSync.in_obsidian_vault(path):
		App.toast(I18n.t("The sync folder is not an Obsidian vault – showing the file in Finder."))
		OS.shell_show_in_file_manager(path)
		return
	OS.shell_open(NotesSync.obsidian_uri(path))


static func has_conflict(id: String) -> bool:
	return NotesSync.conflicts().any(func(c: Dictionary) -> bool: return str(c["note_id"]) == id)


static func resolve_conflict(owner: Node, note_id: String) -> void:
	for c in NotesSync.conflicts():
		if c["note_id"] == note_id:
			SyncConflictDialog.open(owner, str(c["target_id"]), note_id)
			return
	App.toast(I18n.t("There is no open conflict for this note."))


static func reread() -> void:
	Notes.rescan()
	App.toast(I18n.t("Notes re-read."))
