class_name MapOutlinerSource
extends RefCounted
## Data adapter of a MapOutliner (wave 9, KEY layersedit). The outliner only draws what tree() returns and reports
## user actions back through the methods below; the map editor (EdOutlinerSource) and Play subclass it with their
## own item sources. Every method has a harmless default, so a source overrides only what it supports.
##
## tree() -> Array of FRAME nodes, top -> bottom (pointer … map). A node is a
## Dictionary:
##   type      "frame" | "sublayer" | "group" | "item" | "info"
##   key       unique string (frame:<id>, layer:<id>, group:<layer>:<id>, <kind>:<id>, …) — fold state, selection
##   label     display text (already translated / user data); count (int, optional, shown as "label  (n)")
##   icon      icon name (ui/icon_data.gd); color (Color, optional, icon tint); tooltip (optional)
##   toggles   Array of "visible" | "locked" | "gm_only" — row buttons, current values in the same-named keys
##   opacity   float 0..1 (optional; the bottom strip shows a slider when the row is focused)
##   active    bool (optional; highlighted row, e.g. the sub-layer new items go to)
##   collapsed bool (optional; initial fold state of a container row)
##   editable  bool (double click renames; raw_name = the text to edit)
##   search    extra text the search field matches (e.g. the kind's name)
##   kind, id  items (selection entries {kind, id}); frame / layer / group: what a container row stands for
##   squad     wave 10 (linking): the item's squad name ("" = none) — shown after the label with a flag button
##             (toggle(node, "squad") = select the squad)
##   children  Array of nodes

## The data changed: the outliner rebuilds (coalesced).
signal changed
## The selection changed outside the outliner: it re-syncs its highlighted rows.
signal selection_changed


func tree() -> Array:
	return []


## {"<kind>:<id>": true} of the selected items.
func selected_keys() -> Dictionary:
	return {}


## Rows were selected in the outliner (entries = [{kind, id}]).
func select_items(_entries: Array, _additive: bool) -> void:
	pass


## A single item row was clicked: e.g. center the map on it.
func focus_item(_entry: Dictionary) -> void:
	pass


## A container row (frame / sub-layer / group) was clicked. mods: {shift, cmd}.
func click(_node: Dictionary, _mods: Dictionary) -> void:
	pass


## Double click on a row that is not editable (tool rows, info rows).
func activate(_node: Dictionary) -> void:
	pass


func rename(_node: Dictionary, _new_name: String) -> bool:
	return false


## Row button: key "visible" | "locked" | "gm_only".
func toggle(_node: Dictionary, _key: String) -> void:
	pass


## Opacity slider of the focused row. final = the drag ended (one undo step per drag).
func set_opacity(_node: Dictionary, _value: float, _final: bool) -> void:
	pass


## Extra switches shown in the strip of a focused row: [{key, label (translated), value (bool), tooltip}].
func options(_node: Dictionary) -> Array:
	return []


func set_option(_node: Dictionary, _key: String, _value: bool) -> void:
	pass


## Buttons of the strip of a focused row: [{icon, tooltip (translated), call (Callable), danger (bool)}].
func strip_actions(_node: Dictionary) -> Array:
	return []


## Right click: UI.context_menu entries ([text, icon, callable] or null = separator).
func context_menu(_node: Dictionary, _selected: Array) -> Array:
	return []


## Drag and drop: dragged = the dragged nodes, target = node under the mouse, where = -1 above / 0 on / 1 below.
func can_drop(_dragged: Array, _target: Dictionary, _where: int) -> bool:
	return false


func drop(_dragged: Array, _target: Dictionary, _where: int) -> void:
	pass


## Matches a node against the search text (lower case). Default: label, search text, kind.
func matches(node: Dictionary, needle: String) -> bool:
	return str(node.get("label", "")).to_lower().contains(needle) or str(node.get("search", "")).to_lower().contains(needle)
