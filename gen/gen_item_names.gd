class_name GenItemNames
extends VBoxContainer
## "German item names" editor (gengap, wave 8): every magic item name the generators can draw (bundled SRD 5.2.1
## list + enabled 5e compendium sources) with its German name. The bundled names are this app's own wording; a
## name typed here is the GM's own and wins (workspace gen/item_names.json). Clearing a cell returns to the
## bundled name. Names nobody translated stay English in results — the list shows them first on request.

signal names_changed

var _tree: Tree
var _search: LineEdit
var _only_missing: CheckBox
var _count: Label
var _rows: Array[Dictionary] = []
var _timer: Timer
var _edited := false                   # a name was typed since _rows were read


func _init() -> void:
	add_theme_constant_override("separation", UI.s(8))
	var info := UI.muted(tr("German names of magic items in treasure and shops. The bundled names are this app's own wording of the SRD 5.2.1 names; your own names win. Clear a cell to use the bundled name again."), true)
	info.custom_minimum_size.x = UI.s(520)
	add_child(info)
	_search = UI.search_box(tr("Search item names …"), func(_t: String) -> void: _timer.start())
	_only_missing = UI.check(tr("Only names without a German name"), false, func(_on: bool) -> void: _fill())
	add_child(UI.hbox([UI.expand(_search, true, false), _only_missing], 10))
	_tree = Tree.new()
	_tree.columns = 3
	_tree.hide_root = true
	_tree.column_titles_visible = true
	_tree.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_tree.set_column_title(0, tr("English"))
	_tree.set_column_title(1, tr("German"))
	_tree.set_column_title(2, tr("Source"))
	for i in 3:
		_tree.set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT)
		_tree.set_column_clip_content(i, true)
		_tree.set_column_expand(i, i < 2)
	_tree.set_column_custom_minimum_width(2, UI.s(110))
	_tree.custom_minimum_size = UI.sv(560, 330)
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.item_edited.connect(_on_edited)
	add_child(_tree)
	_count = UI.label("", "Small")
	add_child(_count)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = 0.15
	_timer.timeout.connect(_fill)
	add_child(_timer)


func _ready() -> void:
	reload()


## Re-read the names (one compendium pass).
func reload() -> void:
	_rows = GenItems.known_names()
	_edited = false
	_fill()


func _source_label(src: String) -> String:
	match src:
		"srd":
			return "SRD 5.2.1"
		"own":
			return I18n.t("Own##names")
	var comp := get_node_or_null("/root/Compendium")
	if comp != null and comp.has_method("get_source"):
		var s: Dictionary = comp.call("get_source", src)
		return str(s.get("name", src))
	return src


func _fill() -> void:
	if _edited:
		# names built from the typed one ("+1 …") follow it
		_edited = false
		for r in _rows:
			r["german"] = GenItems.german(str(r["name"]))
			r["own"] = GenItems.has_own(str(r["name"]))
	_tree.clear()
	var root := _tree.create_item()
	var words := _search.text.strip_edges().to_lower().split(" ", false)
	var shown := 0
	var missing := 0
	for r in _rows:
		var de := str(r["german"])
		if de.is_empty():
			missing += 1
		if _only_missing.button_pressed and not de.is_empty():
			continue
		var hay := ("%s %s" % [r["name"], de]).to_lower()
		var ok := true
		for w in words:
			if not hay.contains(w):
				ok = false
				break
		if not ok:
			continue
		shown += 1
		var it := _tree.create_item(root)
		it.set_text(0, str(r["name"]))
		it.set_metadata(0, str(r["name"]))
		it.set_text(1, de)
		it.set_editable(1, true)
		it.set_tooltip_text(1, tr("Click to type your own German name"))
		if de.is_empty():
			it.set_custom_color(0, AppTheme.WARNING)
		elif bool(r["own"]):
			it.set_custom_color(1, AppTheme.ACCENT)
		it.set_text(2, _source_label(str(r["source"])))
		it.set_custom_color(2, AppTheme.MUTED)
	_count.text = tr("%d names · %d without a German name") % [_rows.size(), missing]
	if shown == 0 and _rows.is_empty():
		_count.text = tr("No magic items found.")


func _on_edited() -> void:
	var it := _tree.get_edited()
	if it == null:
		return
	var en := str(it.get_metadata(0))
	var typed := it.get_text(1).strip_edges()
	var bundled := GenItems.bundled_german(en)
	# typing the bundled name (or nothing) removes the own name
	GenItems.set_override(en, "" if typed.is_empty() or typed == bundled else typed)
	_edited = true
	var now := GenItems.german(en)
	it.set_text(1, now)
	it.set_custom_color(0, AppTheme.WARNING if now.is_empty() else AppTheme.TEXT)
	if GenItems.has_own(en):
		it.set_custom_color(1, AppTheme.ACCENT)
	else:
		it.clear_custom_color(1)
	names_changed.emit()


## Opens the editor as a dialog. on_close() is called after it closes (results can then be re-localised).
static func open(owner: Node, on_close: Callable = Callable()) -> AcceptDialog:
	var ed := GenItemNames.new()
	var dlg := UI.dialog(owner, I18n.t("German item names"), ed, Callable(), I18n.t("Done"), 620, 0)
	if on_close.is_valid():
		dlg.tree_exiting.connect(func() -> void: on_close.call())
	return dlg
