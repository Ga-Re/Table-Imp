class_name NpcPicker
extends RefCounted
## Small search-and-pick dialogs used by the NPC form (gengap, wave 8): a stat block of an enemy (own enemies +
## compendium monsters, EnemyDB refs) and a note to link.


## cb(ref: String, name: String) — EnemyDB ref "lib:<id>" | "cmp:<id>".
static func pick_statblock(owner: Node, cb: Callable) -> AcceptDialog:
	var rows: Array = []
	var recs := EnemyDB.records()
	EnemyDB.sort(recs, "name")
	for r in recs:
		rows.append({"id": str(r["ref"]), "name": str(r["name"]),
			"text": "%s · %s %s · %s" % [r["name"], I18n.t("CR"), r.get("cr", "?"), r.get("source_name", "") if str(r.get("src", "")) == "compendium" else I18n.t("My enemies")]})
	return _pick(owner, I18n.t("Link stat block"), I18n.t("Search enemies …"), rows,
		I18n.t("No enemies yet. Create your own enemies in the compendium (Monsters) or enable a compendium source."),
		func(row: Dictionary) -> void: cb.call(str(row["id"]), str(row["name"])))


## cb(note_id: String). All notes, newest first; NPC notes are marked.
static func pick_note(owner: Node, cb: Callable) -> AcceptDialog:
	var camp_names := {"": I18n.t("General notes")}
	for c in Campaigns.list_campaigns():
		camp_names[str(c["id"])] = str(c.get("name", "?"))
	var notes: Array = Notes.list_notes("*")
	notes.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("mtime", 0)) > int(b.get("mtime", 0)))
	var rows: Array = []
	for n: Dictionary in notes:
		rows.append({"id": str(n["id"]), "name": str(n.get("title", "")),
			"text": "%s · %s · %s" % [n.get("title", "?"), Notes.type_label(str(n.get("type", "note"))), camp_names.get(str(n.get("campaign", "")), "?")]})
	return _pick(owner, I18n.t("Link note"), I18n.t("Search notes …"), rows, I18n.t("There are no notes yet."),
		func(row: Dictionary) -> void: cb.call(str(row["id"])))


## Generic picker: rows [{id, name, text}], on_pick(row). Double-click or OK picks.
static func _pick(owner: Node, title: String, placeholder: String, rows: Array, empty_text: String, on_pick: Callable) -> AcceptDialog:
	var list := ItemList.new()
	list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	list.custom_minimum_size = UI.sv(460, 320)
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var shown: Array = []
	var fill := func(text: String) -> void:
		list.clear()
		shown.clear()
		var words := text.strip_edges().to_lower().split(" ", false)
		for r: Dictionary in rows:
			var hay := str(r["text"]).to_lower()
			var ok := true
			for w in words:
				if not hay.contains(w):
					ok = false
					break
			if ok:
				shown.append(r)
				list.add_item(str(r["text"]))
				if shown.size() >= 500:
					break
		if not shown.is_empty():
			list.select(0)
	var search := UI.search_box(placeholder, func(t: String) -> void: fill.call(t))
	fill.call("")
	var info := UI.muted(empty_text if rows.is_empty() else "", true)
	info.visible = rows.is_empty()
	var holder := {}
	var choose := func() -> void:
		var sel := list.get_selected_items()
		if sel.size() > 0 and sel[0] < shown.size():
			on_pick.call(shown[sel[0]])
	var dlg := UI.dialog(owner, title, UI.vbox([search, list, info], 8), choose, I18n.t("Choose"), 520, 0)
	holder["dlg"] = dlg
	list.item_activated.connect(func(_i: int) -> void:
		choose.call()
		var d: AcceptDialog = holder["dlg"]
		if is_instance_valid(d):
			d.queue_free())
	dlg.get_ok_button().disabled = rows.is_empty()
	search.call_deferred("grab_focus")
	return dlg
