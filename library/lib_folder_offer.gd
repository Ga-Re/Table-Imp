class_name LibFolderOffer
extends Collapsible
## The quiet offer to sort entries into folders: a small bar above the grid of the library, never in the way, closed with "x".
##   * a category with many entries and no folder yet (once per category, HINT_KEY)
##   * after an import: new entries that fit into folders (setting LibFolders.OFFER_KEY; "Do not offer again")

const HINT_KEY := "library/folder_hint_off"     # categories whose first offer was closed
const HINT_FROM := 12                           # entries a category needs for the first offer

var kind := ""                                  # "" | "hint" | "import"
var cat := ""                                   # category of the hint

var _text: Label
var _go: Button
var _never: Button
var _act := Callable()


func _init() -> void:
	_text = UI.label("", "")
	_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_text.custom_minimum_size.x = UI.s(120)
	_go = UI.button(tr("Show suggestion …"), "", func() -> void:
		var act := _act
		_shut()
		if act.is_valid():
			act.call())
	_go.name = "OfferGo"
	_never = UI.button(tr("Do not offer again"), "", func() -> void:
		App.set_setting(LibFolders.OFFER_KEY, false)
		App.toast(tr("Switched off. You can switch it on again in the window with the suggested folders."), "info")
		_shut(), "Flat")
	_never.name = "OfferNever"
	var close := UI.icon_button("x", tr("Not now"), func() -> void:
		if kind == "hint":
			_close_hint(cat)
		_shut(), 15)
	close.name = "OfferClose"
	for b: Button in [_go, _never, close]:
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# the buttons stand below the text and wrap: beside it they would push the view out of a small window
	var col := UI.vbox([_text, UI.flow([_go, _never], 6)], 4)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([UI.icon_rect("wand-sparkles", 18, AppTheme.ACCENT), col, close], 8)
	vertical = true
	add_child(UI.panel(UI.margin(row, 4, 10, 6), "Inset"))
	set_expanded(false, false)


static func _closed() -> Array:
	var v: Variant = App.get_setting(HINT_KEY, [])
	return (v as Array).duplicate() if v is Array else []


static func _close_hint(c: String) -> void:
	var off := _closed()
	if not off.has(c):
		off.append(c)
		App.set_setting(HINT_KEY, off)


func _shut() -> void:
	kind = ""
	expanded = false


## Another category is shown: its first offer, if it has none of its folders yet. An offer after an import stays.
func hint_for(p_cat: String, act: Callable) -> void:
	if kind == "import":
		return
	var wanted := not p_cat.is_empty() and Library.is_loaded() and not Library.folders.broken and Library.folders.children(p_cat).is_empty() \
		and not _closed().has(p_cat) and Library.count(LibFolders.filter_of(p_cat)) >= HINT_FROM
	if not wanted:
		if kind == "hint":
			_shut()
		return
	cat = p_cat
	_put("hint", tr("No folders here yet. The app can suggest some."), act)


## suggestions: {category: suggestion} of LibFolders.suggest_new().
func offer_import(suggestions: Dictionary, act: Callable) -> bool:
	if App.get_setting(LibFolders.OFFER_KEY, true) != true:
		return false
	var n := 0
	var names := PackedStringArray()
	for c: String in suggestions:
		for g: Dictionary in suggestions[c]["groups"]:
			var many := (g["ids"] as Array).size()
			if g.get("on", true) == false:
				continue                       # not ticked in the dialog either: a new folder for a single entry
			n += many
			names.append("%s (%d)" % [str(g["name"]), many])
	if n == 0:
		return false
	var shown := ", ".join(names.slice(0, 3)) + (" …" if names.size() > 3 else "")
	_put("import", (tr("1 new entry fits into a folder: %s") % shown) if n == 1 else (tr("%d new entries fit into folders: %s") % [n, shown]), act)
	return true


func _put(p_kind: String, text: String, act: Callable) -> void:
	kind = p_kind
	_act = act
	_text.text = text
	_never.visible = kind == "import"
	expanded = true
