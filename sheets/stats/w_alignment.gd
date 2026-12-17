extends SheetWidget
## Alignment (design 4.4 "alignment"): free text with a suggestion menu of the nine alignments (+ unaligned). Table state
## (flat key `alignment`).

const H := preload("res://sheets/stats/stat_kit.gd")
## English source labels, translated where they are shown.
const ALIGNMENTS := ["Lawful good", "Neutral good", "Chaotic good", "Lawful neutral", "Neutral", "Chaotic neutral", "Lawful evil",
	"Neutral evil", "Chaotic evil", "Unaligned"]

var _edit: LineEdit


func _build() -> void:
	var cur := str(session.doc.get("alignment", ""))
	_edit = H.line(cur, I18n.t("Alignment"), func(t: String) -> void: H.report(session.set_value("alignment", t.strip_edges())), not editable())
	_edit.name = "Alignment"
	var b := UI.icon_button("chevron-down", I18n.t("Suggestions"), func() -> void: _suggest(), 14)
	b.visible = editable()
	add_child(H.field(I18n.t("Alignment"), UI.hbox([_edit, b], 2)))


func refresh() -> void:
	if session == null or _edit == null or _edit.has_focus():
		return
	var cur := str(session.doc.get("alignment", ""))
	if _edit.text != cur:
		_edit.text = cur


## The suggestion menu rows: [label, icon, Callable].
func suggestions() -> Array:
	var items: Array = []
	for a: String in ALIGNMENTS:
		var t := I18n.t(a)
		items.append([t, "", func() -> void:
			_edit.text = t
			H.report(session.set_value("alignment", t))])
	return items


func _suggest() -> void:
	UI.context_menu(self, suggestions())
