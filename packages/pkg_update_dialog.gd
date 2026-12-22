class_name PkgUpdateDialog
extends VBoxContainer
## The update overview of an installed package (wiki stage 8): version old → new, "What's new", then every entry by what
## happens to it, preselected: updated (ticked), new (ticked), changed by you and in the package (keep / take / both, preset
## keep), only as a copy (unticked), deleted by you (add again, unticked), no longer in the package, changed only by you,
## unchanged. One button "Update".

var pre: Dictionary = {}
var rows: Array = []
var _tree: Tree


static func open(owner: Node, p: Dictionary) -> void:
	var box := PkgUpdateDialog.new()
	box.show_update(p)
	UI.dialog(owner, I18n.t("Update package"), box, func() -> void: _update(owner, p, box.rows, box.choices()), I18n.t("Update"), 640, 560)


func _init() -> void:
	add_theme_constant_override("separation", UI.s(8))


func show_update(p: Dictionary) -> void:
	pre = p
	rows = PkgUpdate.plan(p)
	var m: Dictionary = p["manifest"]
	var rec := PkgUpdate.installed_for(p)
	var title := UI.h2(str(m.get("title", "")))
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(title)
	var ver := UI.muted(tr("Version %s → %s") % [rec.get("version", "?"), m.get("version", "?")])
	ver.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(ver)
	var changes := str(m.get("changes", "")).strip_edges()
	if not changes.is_empty():
		add_child(UI.label(tr("What's new"), "Bold"))
		var rt := RichTextLabel.new()
		rt.bbcode_enabled = true
		rt.fit_content = true
		rt.scroll_active = false
		rt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		rt.custom_minimum_size.x = UI.s(560)
		rt.text = Markdown.to_bbcode(changes)
		add_child(rt)
	_tree = Tree.new()
	_tree.hide_root = true
	_tree.columns = 2
	_tree.set_column_expand(1, false)
	_tree.set_column_custom_minimum_width(1, UI.s(230))
	_tree.custom_minimum_size = UI.sv(600, 280)
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_child(_tree)
	var root := _tree.create_item()
	for st: String in PkgUpdate.STATUSES:
		var mine := rows.filter(func(r: Dictionary) -> bool: return str(r["status"]) == st)
		if mine.is_empty():
			continue
		var g := _tree.create_item(root)
		g.set_text(0, "%s (%d)" % [PkgUpdate.label(st), mine.size()])
		g.set_selectable(0, false)
		g.set_custom_color(0, AppTheme.WARNING if st == "conflict" else AppTheme.MUTED)
		g.collapsed = st in ["same", "mine", "gone"]
		for r: Dictionary in mine:
			var it := _tree.create_item(g)
			it.set_text(0, "%s  ·  %s" % [r["title"], PkgAreas.label(str(r["area"]))])
			it.set_icon(0, UI.icon(PkgAreas.icon(str(r["area"])), 14, AppTheme.ACCENT))
			it.set_metadata(0, str(r["entry"]))
			match st:
				"update", "new", "copy_only", "deleted":
					it.set_cell_mode(1, TreeItem.CELL_MODE_CHECK)
					it.set_editable(1, true)
					it.set_checked(1, st in ["update", "new"])
					it.set_text(1, {"update": tr("update"), "new": tr("add"), "copy_only": tr("add as a copy"), "deleted": tr("add again")}[st])
				"conflict":
					it.set_cell_mode(1, TreeItem.CELL_MODE_RANGE)
					it.set_text(1, "%s,%s,%s" % [tr("Keep mine"), tr("Take the new one"), tr("Both (new one as a copy)")])
					it.set_range_config(1, 0, 2, 1)
					it.set_range(1, 0)
					it.set_editable(1, true)
	var hint := UI.muted(tr("Unchanged entries take the new version by themselves. Yours stay where you changed them; nothing you deleted comes back unless you tick it."), true)
	hint.custom_minimum_size.x = UI.s(560)
	add_child(hint)


## {entry id: true / false / "keep" / "take" / "both"}.
func choices() -> Dictionary:
	var out := {}
	var g := _tree.get_root().get_first_child()
	while g != null:
		var it := g.get_first_child()
		while it != null:
			var id := str(it.get_metadata(0))
			if it.get_cell_mode(1) == TreeItem.CELL_MODE_CHECK:
				out[id] = it.is_checked(1)
			elif it.get_cell_mode(1) == TreeItem.CELL_MODE_RANGE:
				out[id] = ["keep", "take", "both"][int(it.get_range(1))]
			it = it.get_next()
		g = g.get_next()
	return out


## The update behind "Update", over several frames.
static func _update(owner: Node, p: Dictionary, p_rows: Array, chosen: Dictionary) -> void:
	var title := str(p["manifest"].get("title", ""))
	_report(title, await PkgProgress.run(owner, I18n.t("Update package"), I18n.t("Updating “%s” …") % title, PkgUpdate.job(p, p_rows, chosen)))


## The update at once (blocks; tests).
func run() -> Dictionary:
	var r := PkgUpdate.apply(pre, rows, choices())
	_report(str(pre["manifest"].get("title", "")), r)
	return r


static func _report(title: String, r: Dictionary) -> void:
	App.toast(I18n.t("“%s” updated: %d updated, %d new, %d copies, %d kept") % [title, r["updated"], r["made"], r["copies"], r["kept"]],
		"success" if int(r["failed"]) == 0 else "warning")
