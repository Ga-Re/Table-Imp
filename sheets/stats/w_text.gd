extends SheetWidget
## A text of the character (design 4.4 "text"): params.key = appearance | backstory | personality | ideals | bonds | flaws |
## allies | other, written to sheet.text.<key>; params.lines = the visible height in lines. Saved after a short pause in
## typing and when the focus leaves. Read-only text in previews.

const H := preload("res://sheets/stats/stat_kit.gd")
const LABELS := {"appearance": "Appearance##sheet", "backstory": "Backstory", "personality": "Personality", "ideals": "Ideals",
	"bonds": "Bonds", "flaws": "Flaws", "allies": "Allies & organizations", "other": "Other##sheet"}

var _edit: TextEdit
var _view: Label
var _last := ""


func _build() -> void:
	var key := _key()
	var title := UI.label(I18n.t(str(LABELS.get(key, "Other##sheet"))), "Small")
	title.name = "Title"
	add_child(title)
	_last = _value()
	if not editable():
		_view = UI.paragraph(_last if not _last.is_empty() else "—")
		_view.name = "Text"
		add_child(_view)
		return
	var lines := clampi(Store.i(params.get("lines", 4), 4), 1, 40)
	_edit = UI.text_edit(_last, "", 24.0 * lines + 12.0)
	_edit.name = "Text"
	_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var t := H.idle_commit(_edit, commit)
	_edit.text_changed.connect(func() -> void:
		if t.is_inside_tree():
			t.start())
	_edit.focus_exited.connect(commit)
	add_child(_edit)


func wants(_keys: Array) -> bool:
	return true


func refresh() -> void:
	if session == null:
		return
	var v := _value()
	if _view != null:
		_view.text = v if not v.is_empty() else "—"
	elif _edit != null and not _edit.has_focus() and _edit.text != v and v != _last:
		_last = v
		_edit.text = v


## Writes the edited text (sheet.text.<key>) when it changed.
func commit() -> void:
	if _edit == null or session == null or session.is_closed() or _edit.text == _value():
		return
	_last = _edit.text
	H.report(session.set_value("sheet.text." + _key(), _edit.text))


func _key() -> String:
	var k := str(params.get("key", "other"))
	return k if LABELS.has(k) else "other"


func _value() -> String:
	return str(SheetDoc.dig(session.doc, ["sheet", "text", _key()])) if SheetDoc.dig(session.doc, ["sheet", "text", _key()]) != null else ""
