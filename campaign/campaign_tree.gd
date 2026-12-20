class_name CampaignTree
extends Tree
## Tree of campaigns → sessions → scenes. Items are reconciled in place (no full rebuild), so
## scroll position, collapsed state and selection survive every refresh. Supports drag & drop
## of scenes (reorder, move between sessions) and sessions (reorder) inside one campaign.

## section: -1 = before target, 0 = on target, 1 = after target
signal item_dropped(drag: Dictionary, target: Dictionary, section: int)
## "+" button of a campaign (new session) / session (new scene) row
signal add_requested(meta: Dictionary)

const DRAG_TYPE := "dmc_campaign_tree"

var filter_text := ""
var hide_done := false
## World area (December 2026): the campaign view shows one campaign – the current one – without world rows.
## single = true: only the campaign `only_campaign` ("" = none) is listed.
var single := false
var only_campaign := ""

## Animate expand / collapse (rows unfold one after another). Off in headless runs.
var animate_folds := DisplayServer.get_name() != "headless"

var _items: Dictionary = {}              # key -> TreeItem
var _known: Dictionary = {}              # keys that existed before (default collapse applies once)
var _fold: Dictionary = {}               # running fold animation {item, collapsing, kids, tween}
var _fold_guard := false                 # true while the tree itself changes `collapsed`


func _init() -> void:
	# one column: the "+" buttons sit at the right edge of their own row only, so scene rows
	# (which have no button) can use the full width for their title
	columns = 1
	hide_root = true
	select_mode = Tree.SELECT_ROW
	allow_rmb_select = true
	allow_reselect = true
	set_column_expand(0, true)
	set_column_clip_content(0, true)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	drop_mode_flags = Tree.DROP_MODE_DISABLED
	button_clicked.connect(func(item: TreeItem, _col: int, _id: int, mouse_button: int) -> void:
		if mouse_button == MOUSE_BUTTON_LEFT:
			add_requested.emit(item.get_metadata(0)))
	item_collapsed.connect(_on_item_collapsed)


static func key_of(kind: String, id: String) -> String:
	return kind + ":" + id


static func meta_key(meta: Dictionary) -> String:
	match str(meta.get("kind", "")):
		"world":
			return key_of("world", str(meta["world_id"]))
		"campaign":
			return key_of("campaign", str(meta["campaign_id"]))
		"session":
			return key_of("session", str(meta["session_id"]))
		"scene":
			return key_of("scene", str(meta["scene_id"]))
	return ""


func item_count() -> int:
	return _items.size()


func has_key(key: String) -> bool:
	return _items.has(key)


## Metadata of the item under `key` ({} if not shown).
func meta_of(key: String) -> Dictionary:
	var item: TreeItem = _items.get(key)
	return item.get_metadata(0) if item != null else {}


## Keys of the direct children of `key` in display order ("" = campaigns).
func child_keys(key: String = "") -> Array:
	var out: Array = []
	var parent: TreeItem = get_root() if key.is_empty() else _items.get(key)
	if parent != null:
		for c in parent.get_children():
			out.append(meta_key(c.get_metadata(0)))
	return out


## Bring the tree in line with the Campaigns data (respecting filter_text / hide_done).
func rebuild() -> void:
	finish_fold()
	_fold_guard = true
	_rebuild()
	_fold_guard = false


func _rebuild() -> void:
	var root := get_root()
	if root == null:
		root = create_item()
	var q := filter_text.strip_edges().to_lower()
	var alive := {}
	# worlds on top (December 2026): World › Campaign › Session › Scene; campaigns without a world stay at the root
	var parents := {}
	var wi := 0
	var by_world := {}
	for c in Campaigns.list_campaigns():
		var w := str(c.get("world_id", ""))
		if not by_world.has(w):
			by_world[w] = []
		(by_world[w] as Array).append(c)
	for w: Dictionary in ([] if single else Wiki.worlds()):
		var wid := str(w["id"])
		var w_match := q.is_empty() or str(w["name"]).to_lower().contains(q)
		var kids: Array = by_world.get(wid, [])
		if not w_match and not kids.any(func(c: Dictionary) -> bool: return _campaign_matches(c, q)):
			continue
		var w_item := _place(root, wi, key_of("world", wid), {"kind": "world", "world_id": wid, "campaign_id": "", "session_id": "", "scene_id": ""}, alive)
		wi += 1
		_style_world(w_item, w, kids.size())
		parents[wid] = [w_item, 0, w_match]
		if not q.is_empty():
			w_item.collapsed = false
	var ci := 0
	for c in Campaigns.list_campaigns():
		var cid := str(c["id"])
		if single and cid != only_campaign:
			continue
		var holder: Array = parents.get(str(c.get("world_id", "")), [])
		var c_parent: TreeItem = holder[0] if not holder.is_empty() else root
		var c_match := q.is_empty() or str(c["name"]).to_lower().contains(q) or (not holder.is_empty() and bool(holder[2]))
		var rows: Array = []                 # [[session, [scene, ...]]]
		for s in Campaigns.list_sessions(cid):
			if hide_done and str(s["status"]) == "done":
				continue
			var s_match := c_match or CampaignOps.session_label(s).to_lower().contains(q)
			var scenes: Array = []
			for sc in Campaigns.list_scenes(cid, str(s["id"])):
				if hide_done and str(sc["status"]) == "done":
					continue
				if s_match or str(sc["title"]).to_lower().contains(q):
					scenes.append(sc)
			if s_match or not scenes.is_empty():
				rows.append([s, scenes])
		if not c_match and rows.is_empty():
			continue
		var c_index := ci + wi
		if not holder.is_empty():
			c_index = int(holder[1])
			holder[1] = c_index + 1
		else:
			ci += 1
		var c_item := _place(c_parent, c_index, key_of("campaign", cid), {"kind": "campaign", "campaign_id": cid, "session_id": "", "scene_id": ""}, alive)
		_style_campaign(c_item, c)
		var si := 0
		for row: Array in rows:
			var s: Dictionary = row[0]
			var sid := str(s["id"])
			var s_item := _place(c_item, si, key_of("session", sid), {"kind": "session", "campaign_id": cid, "session_id": sid, "scene_id": ""}, alive, str(s["status"]) == "done")
			si += 1
			_style_session(s_item, s)
			var ni := 0
			for sc: Dictionary in row[1]:
				var sc_item := _place(s_item, ni, key_of("scene", str(sc["id"])), {"kind": "scene", "campaign_id": cid, "session_id": sid, "scene_id": str(sc["id"])}, alive)
				ni += 1
				_style_scene(sc_item, sc)
			if not q.is_empty():
				s_item.collapsed = false
		if not q.is_empty():
			c_item.collapsed = false
	for key: String in _items.keys():
		if not alive.has(key):
			# a stale parent takes its children with it: those entries are already freed
			var stale: Variant = _items[key]
			if is_instance_valid(stale):
				(stale as TreeItem).free()
			_items.erase(key)


func _place(parent: TreeItem, index: int, key: String, meta: Dictionary, alive: Dictionary, collapse_new: bool = false) -> TreeItem:
	alive[key] = true
	var known: Variant = _items.get(key)
	var item: TreeItem = known if is_instance_valid(known) else null
	if item == null:
		item = create_item(parent, index)
		_items[key] = item
		if not _known.has(key):
			item.collapsed = collapse_new
		_known[key] = true
	elif item.get_parent() != parent or item.get_index() != index:
		var cur: TreeItem = parent.get_child(index) if index < parent.get_child_count() else null
		if cur != null:
			if cur != item:
				item.move_before(cur)
		elif parent.get_child_count() > 0:
			var last := parent.get_child(parent.get_child_count() - 1)
			if last != item:
				item.move_after(last)
		else:
			item.get_parent().remove_child(item)
			parent.add_child(item)
	item.set_metadata(0, meta)
	return item


## Does the campaign (or one of its sessions / scenes) match the search text?
func _campaign_matches(c: Dictionary, q: String) -> bool:
	if q.is_empty() or str(c["name"]).to_lower().contains(q):
		return true
	for s in Campaigns.list_sessions(str(c["id"])):
		if CampaignOps.session_label(s).to_lower().contains(q):
			return true
		for sc in Campaigns.list_scenes(str(c["id"]), str(s["id"])):
			if str(sc["title"]).to_lower().contains(q):
				return true
	return false


func _style_world(item: TreeItem, w: Dictionary, campaigns: int) -> void:
	item.set_text(0, str(w["name"]))
	item.set_icon(0, UI.icon("globe", 16))
	item.set_icon_modulate(0, AppTheme.ACCENT)
	item.set_tooltip_text(0, "%s · %s" % [w["name"], tr("World with %d campaigns") % campaigns])
	if item.get_button_count(0) == 0:
		item.add_button(0, UI.icon("plus", 14, AppTheme.MUTED), 0, false, tr("New campaign"))


func _style_campaign(item: TreeItem, c: Dictionary) -> void:
	var status := str(c["status"])
	item.set_text(0, str(c["name"]))
	item.set_icon(0, UI.icon("scroll", 16))
	item.set_icon_modulate(0, AppTheme.ACCENT if status == "active" else CampaignUi.status_color(status))
	item.set_tooltip_text(0, "%s · %s" % [c["name"], CampaignOps.label_of(CampaignOps.CAMPAIGN_STATUS, status)])
	if status == "finished":
		item.set_custom_color(0, AppTheme.MUTED)
	else:
		item.clear_custom_color(0)
	if item.get_button_count(0) == 0:
		item.add_button(0, UI.icon("plus", 14, AppTheme.MUTED), 0, false, tr("New session"))


func _style_session(item: TreeItem, s: Dictionary) -> void:
	var status := str(s["status"])
	item.set_text(0, CampaignOps.session_label(s))
	item.set_icon(0, UI.icon(CampaignUi.status_icon(status), 15))
	item.set_icon_modulate(0, CampaignUi.status_color(status))
	var date := CampaignOps.format_date(str(s["date"]))
	# the date lives in the tooltip and on the session cards: the narrow tree needs the room for titles
	item.set_tooltip_text(0, "%s · %s%s" % [CampaignOps.session_label(s), CampaignOps.label_of(CampaignOps.SESSION_STATUS, status), (" · " + CampaignOps.format_date(str(s["date"]), true)) if not date.is_empty() else ""])
	if status == "done":
		item.set_custom_color(0, AppTheme.MUTED)
	else:
		item.clear_custom_color(0)
	if item.get_button_count(0) == 0:
		item.add_button(0, UI.icon("plus", 14, AppTheme.MUTED), 0, false, tr("New scene"))


func _style_scene(item: TreeItem, sc: Dictionary) -> void:
	var status := str(sc["status"])
	item.set_text(0, str(sc["title"]))
	item.set_icon(0, UI.icon(CampaignOps.kind_icon(str(sc["kind"])), 15))
	item.set_icon_modulate(0, CampaignUi.status_color(status))
	item.set_tooltip_text(0, "%s · %s · %s" % [sc["title"], CampaignOps.label_of(CampaignOps.SCENE_KINDS, str(sc["kind"])), CampaignOps.label_of(CampaignOps.SCENE_STATUS, status)])
	if status == "done":
		item.set_custom_color(0, AppTheme.MUTED)
	else:
		item.clear_custom_color(0)


## Select the item with `key` without emitting item_selected. Returns false if it is not shown.
func select_key(key: String, reveal: bool = false) -> bool:
	finish_fold()
	var item: TreeItem = _items.get(key)
	if item == null:
		if get_selected() != null:
			set_block_signals(true)
			deselect_all()
			set_block_signals(false)
		return false
	# expanding parents / selecting may emit item_selected: this is a programmatic selection
	set_block_signals(true)
	var p := item.get_parent()
	while p != null:
		if (reveal or p == get_root()) and p.collapsed:
			p.collapsed = false
		p = p.get_parent()
	if get_selected() != item:
		item.select(0)
		queue_redraw()
	set_block_signals(false)
	if reveal:
		_scroll_to_key.call_deferred(key)
	return true


func _scroll_to_key(key: String) -> void:
	# looked up again: the item may have been freed by a rebuild in the meantime
	var item: Variant = _items.get(key)
	if is_instance_valid(item):
		scroll_to_item(item)


func selected_meta() -> Dictionary:
	var item := get_selected()
	return item.get_metadata(0) if item != null else {}

# ---------------------------------------------------------------- animated folding
# A native Tree collapses instantly. The rows below a toggled item are revealed (expand) or hidden
# (collapse) one after another with TreeItem.visible, so the list visibly unfolds like a section.

## True while a fold animation runs.
func is_folding() -> bool:
	return not _fold.is_empty()


func _on_item_collapsed(item: TreeItem) -> void:
	if _fold_guard:
		return
	finish_fold()
	if not animate_folds or not is_visible_in_tree():
		return
	var kids: Array = item.get_children()
	if kids.is_empty():
		return
	var collapsing := item.collapsed
	if collapsing:
		# keep it open while the rows disappear bottom-up; collapsed for real at the end
		_fold_guard = true
		item.collapsed = false
		_fold_guard = false
	else:
		for k: TreeItem in kids:
			k.visible = false
	var duration := clampf(0.05 * kids.size(), 0.12, 0.24)
	var tw := create_tween()
	tw.tween_method(_fold_step, 0.0, 1.0, duration).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT if not collapsing else Tween.EASE_IN)
	tw.finished.connect(finish_fold)
	_fold = {"item": item, "collapsing": collapsing, "kids": kids, "tween": tw}


func _fold_step(p: float) -> void:
	if _fold.is_empty():
		return
	var kids: Array = _fold["kids"]
	var n := kids.size()
	var shown := ceili(p * n) if not bool(_fold["collapsing"]) else n - floori(p * n)
	for i in n:
		var k: Variant = kids[i]
		if is_instance_valid(k) and (k as TreeItem).visible != (i < shown):
			(k as TreeItem).visible = i < shown


## Jump to the end state of a running fold animation.
func finish_fold() -> void:
	if _fold.is_empty():
		return
	var f := _fold
	_fold = {}
	var tw: Variant = f["tween"]
	if tw is Tween and (tw as Tween).is_valid():
		(tw as Tween).kill()
	for k: Variant in f["kids"]:
		if is_instance_valid(k):
			(k as TreeItem).visible = true
	var item: Variant = f["item"]
	if bool(f["collapsing"]) and is_instance_valid(item):
		_fold_guard = true
		(item as TreeItem).collapsed = true
		_fold_guard = false
	queue_redraw()

# ---------------------------------------------------------------- drag & drop

func _get_drag_data(at_position: Vector2) -> Variant:
	var item := get_item_at_position(at_position)
	if item == null:
		return null
	var meta: Dictionary = item.get_metadata(0)
	if str(meta.get("kind", "")) in ["campaign", "world"]:
		return null
	var preview := UI.panel(UI.hbox([UI.icon_rect("grip-vertical", 14, AppTheme.MUTED), UI.label(item.get_text(0))], 6), "Toast")
	set_drag_preview(preview)
	return {"type": DRAG_TYPE, "meta": meta}


func _can_drop_data(at_position: Vector2, data: Variant) -> bool:
	drop_mode_flags = Tree.DROP_MODE_DISABLED
	if not (data is Dictionary) or (data as Dictionary).get("type", "") != DRAG_TYPE:
		return false
	var item := get_item_at_position(at_position)
	if item == null:
		return false
	var drag: Dictionary = data["meta"]
	var target: Dictionary = item.get_metadata(0)
	if not CampaignOps.can_drop(drag, target):
		return false
	if drag["kind"] == "scene" and target["kind"] == "session":
		drop_mode_flags = Tree.DROP_MODE_ON_ITEM
	else:
		drop_mode_flags = Tree.DROP_MODE_INBETWEEN
	return true


func _drop_data(at_position: Vector2, data: Variant) -> void:
	var item := get_item_at_position(at_position)
	var section := get_drop_section_at_position(at_position)
	drop_mode_flags = Tree.DROP_MODE_DISABLED
	if item == null or not (data is Dictionary):
		return
	item_dropped.emit(data["meta"], item.get_metadata(0), section)


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END:
		drop_mode_flags = Tree.DROP_MODE_DISABLED
