class_name LootMonsterPicker
extends VBoxContainer
## Search for one monster of the bestiary (own enemies and Compendium monsters).
##   LootMonsterPicker.open(owner, func(ref): …) -> AcceptDialog       ref = "lib:<id>" | "cmp:<id>"

signal picked(ref: String)

const LIMIT := 120

var _search: LineEdit
var _list: ItemList
var _recs: Array[Dictionary] = []
var _hits: Array = []


func _init() -> void:
	add_theme_constant_override("separation", UI.s(8))
	_search = UI.search_box(I18n.t("Search monsters …"), func(_t: String) -> void: _fill())
	_list = ItemList.new()
	_list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.custom_minimum_size.y = UI.s(300)
	_list.item_activated.connect(func(i: int) -> void:
		if i >= 0 and i < _hits.size():
			picked.emit(str(_hits[i]["ref"])))
	add_child(_search)
	add_child(_list)


func _ready() -> void:
	_recs = EnemyDB.records()
	EnemyDB.sort(_recs, "name")
	_fill()
	_search.grab_focus.call_deferred()


func current() -> String:
	var sel := _list.get_selected_items()
	return str(_hits[sel[0]]["ref"]) if not sel.is_empty() and sel[0] < _hits.size() else ""


func _fill() -> void:
	_list.clear()
	_hits.clear()
	var q := _search.text.strip_edges().to_lower()
	for r: Dictionary in _recs:
		if not q.is_empty() and not str(r["name"]).to_lower().contains(q) and not str(r.get("name_en", "")).to_lower().contains(q):
			continue
		_hits.append(r)
		var cr := str(r.get("cr", ""))
		var sub := ("%s · %s" % [I18n.t("CR %s") % cr, r.get("source_name", "")]) if not cr.is_empty() else str(r.get("source_name", ""))
		_list.add_item("%s  ·  %s" % [r["name"], sub], UI.icon("skull", 16, AppTheme.TEXT))
		if _hits.size() >= LIMIT:
			break


static func open(owner: Node, cb: Callable) -> AcceptDialog:
	var panel := LootMonsterPicker.new()
	panel.custom_minimum_size = UI.sv(460, 380)
	var dlg := UI.dialog(owner, I18n.t("Choose a monster"), panel, func() -> void:
		var ref := panel.current()
		if not ref.is_empty() and cb.is_valid():
			cb.call(ref), I18n.t("Choose"), 500, 0)
	panel.picked.connect(func(ref: String) -> void:
		if cb.is_valid() and not ref.is_empty():
			cb.call(ref)
		dlg.hide()
		dlg.queue_free())
	return dlg
