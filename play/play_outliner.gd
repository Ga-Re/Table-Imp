class_name PlayOutliner
extends MapOutliner
## wave 9 (KEY layersplay): MapOutliner for Play. Only change: the selection sync scrolls to the first selected row by
## its KEY one frame later. MapOutliner._sync_selection defers scroll_to_item(<TreeItem>); when a rebuild runs before
## that deferred call (Play rebuilds often: a token placed and selected in one frame, the view built while a token is
## selected), the TreeItem is already freed and the engine crashes (signal 11). Looking the row up by key at call time
## is safe. (Reported to map/ — see docs/reports/wave9-layersplay.md; MapOutliner does the same since integrate wave 9.)


## MapOutliner asks its source twice per rebuild while a row has the focus: the second time it gets the same tree.
func rebuild() -> void:
	var src := source as PlayOutlinerSource
	if src != null:
		src.hold = true
	super.rebuild()
	if src != null:
		src.hold = false


func _sync_selection() -> void:
	if _syncing or source == null or _rows.is_empty():
		return
	_syncing = true
	tree.deselect_all()
	var keys := source.selected_keys()
	var n := 0
	var first_key := ""
	var first: TreeItem = null
	for k: String in keys:
		var r: TreeItem = _rows.get(k)
		if r != null and n < 200:
			r.select(0)
			if first == null:
				first = r
				first_key = k
			n += 1
	_syncing = false
	if first != null and n <= 50 and _filter.is_empty():
		var p := first.get_parent()
		_fold_guard = true
		while p != null and p != tree.get_root():
			if p.collapsed:
				p.collapsed = false
				var pm: Variant = p.get_metadata(0)
				if pm is Dictionary:
					_collapsed[str((pm as Dictionary).get("key", ""))] = false
			p = p.get_parent()
		_fold_guard = false
		_scroll_to_key.call_deferred(first_key)


func _scroll_to_key(key: String) -> void:
	var it: TreeItem = _rows.get(key)
	if it != null and is_instance_valid(it):
		tree.scroll_to_item(it, false)
