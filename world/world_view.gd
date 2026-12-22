class_name WorldView
extends Control
## View "world" (December 2026): the world above its campaigns. A title picture (a world map or an own picture) carries
## the world's name – a click on it switches the world –, its numbers and whether it is synced; tabs Overview, World
## maps and Settings below. The world shown is the current one (WorldContext); switching here makes another current.
##
## open(args): {world_id} | {tab = "overview" | "maps" | "settings", group = "general" | "time" | "content" | "share"}

const REFRESH_DELAY := 0.08

var _wid := ""
var _root: VBoxContainer
var _empty: Control
var _hero: Control
var _cover_slot: Control
var _name_btn: Button
var _name_label: Label
var _stats: Label
var _sync_btn: Button
var _cover_btn: Button
var _tabs: AppTabPages
var overview: WorldOverview
var settings: WorldSettings
var _maps_box: VBoxContainer
var _refresh_timer: Timer
var _shown_cover := "-"
var _stamp: Array = []                   # state of what the tab shows (see _state)


func _ready() -> void:
	_build()
	WorldContext.bus().changed.connect(_on_context_changed)
	Wiki.bus().changed.connect(func(_w: String) -> void: queue_refresh())
	Campaigns.changed.connect(func(_a: Variant = null, _b: Variant = null) -> void: queue_refresh())
	Atlas.bus().changed.connect(func(_c: String) -> void: queue_refresh())
	NpcStore.bus().changed.connect(func(_id: String) -> void: queue_refresh())
	NotesSync.targets_changed.connect(queue_refresh)
	NotesSync.sync_finished.connect(func(_r: Dictionary) -> void: queue_refresh())
	NotesSync.sync_started.connect(queue_refresh)
	Notes.changed.connect(func(_a: Variant = null, _b: Variant = null) -> void: queue_refresh())
	visibility_changed.connect(func() -> void:
		if is_visible_in_tree() and (_stamp.is_empty() or _stamp != _state()):      # (back here, nothing changed: it stays)
			refresh())
	_show_world(WorldContext.world_id())


func open(args: Dictionary) -> void:
	var wid := str(args.get("world_id", ""))
	if not wid.is_empty() and not Wiki.get_world(wid).is_empty():
		WorldContext.set_world(wid)
		_show_world(wid)
	elif Wiki.get_world(_wid).is_empty() or _wid != WorldContext.world_id():
		_show_world(WorldContext.world_id())
	if args.has("tab"):
		show_tab(str(args["tab"]))
	if args.has("group") and settings != null:
		settings.show_group(str(args["group"]))


func world_id() -> String:
	return _wid


func show_tab(key: String) -> void:
	if _tabs != null and _tabs.keys().has(key):
		_tabs.select(key)


func current_tab() -> String:
	return _tabs.current_key() if _tabs != null else ""

# ================================================================ build

func _build() -> void:
	_refresh_timer = Timer.new()
	_refresh_timer.one_shot = true
	_refresh_timer.wait_time = REFRESH_DELAY
	_refresh_timer.timeout.connect(refresh)
	add_child(_refresh_timer)

	_root = UI.vbox([], 14)
	_hero = _build_hero()
	_root.add_child(_hero)
	_tabs = AppTabPages.new()
	_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	overview = WorldOverview.new()
	overview.view = self
	_tabs.add_page("overview", tr("Overview"), "layout-dashboard", UI.scroll(UI.margin(overview, 0, 2, 6)))
	_maps_box = UI.vbox([], 12)
	_tabs.add_page("maps", tr("World maps"), "map", UI.scroll(UI.margin(_maps_box, 0, 2, 6)))
	settings = WorldSettings.new()
	settings.view = self
	_tabs.add_page("settings", tr("Settings"), "settings", settings)
	_tabs.page_changed.connect(func(_k: String) -> void: refresh())
	_root.add_child(_tabs)

	_empty = UI.empty_state("globe", tr("No world yet"),
		tr("A world holds your campaigns, its wiki, NPCs and world maps."), tr("New world …"), new_world)
	add_child(UI.full_rect(UI.margin(_root, 0, 22, 16)))
	add_child(UI.full_rect(_empty))


func _build_hero() -> Control:
	var hero := Control.new()
	hero.name = "Hero"
	hero.custom_minimum_size.y = UI.s(196)
	hero.clip_contents = true
	var ground := PanelContainer.new()
	ground.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10.0, AppTheme.BORDER, 1.0, 0.0, 0.0))
	ground.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hero.add_child(UI.full_rect(ground))
	_cover_slot = Control.new()
	_cover_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hero.add_child(UI.full_rect(_cover_slot))
	# the name stays readable on any picture: the picture fades into the page colour towards the bottom
	var g := Gradient.new()
	g.set_color(0, Color(AppTheme.BG, 0.0))
	g.set_color(1, Color(AppTheme.BG, 0.94))
	g.set_offset(0, 0.15)
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(0, 1)
	var shade := TextureRect.new()
	shade.texture = gt
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hero.add_child(UI.full_rect(shade))

	var eyebrow := UI.label(tr("WORLD"), "Small")
	eyebrow.modulate = AppTheme.MUTED
	_name_label = UI.h1("")
	_name_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_name_label.add_theme_font_size_override("font_size", UI.s(34))
	var chevron := UI.icon_rect("chevron-down", 20, AppTheme.TEXT)
	chevron.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_name_btn = content_button(UI.hbox([_name_label, chevron], 8), _open_switcher, tr("Switch world"))
	_name_btn.name = "WorldSwitcher"
	_name_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_stats = UI.label("")
	_stats.modulate = AppTheme.MUTED
	_stats.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_sync_btn = UI.button("", "refresh-cw", _open_sync, "Chip")
	_sync_btn.name = "SyncChip"
	_sync_btn.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var info := UI.hbox([_stats, _sync_btn], 12)
	var texts := UI.vbox([eyebrow, _name_btn, info], 2)
	texts.alignment = BoxContainer.ALIGNMENT_END
	var m := UI.margin(texts, 0, 20, 16)
	hero.add_child(UI.full_rect(m))

	_cover_btn = UI.button(tr("Change title picture …"), "image", func() -> void: open({"tab": "settings", "group": "general"}))
	_cover_btn.name = "CoverButton"
	var more := UI.icon_button("ellipsis", tr("More actions"), _open_menu)
	more.name = "WorldMenu"
	var corner := UI.hbox([_cover_btn, more], 8)
	corner.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	corner.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	corner.position = Vector2(-UI.s(14), UI.s(14))
	hero.add_child(corner)
	hero.resized.connect(func() -> void: corner.position = Vector2(hero.size.x - corner.size.x - UI.s(14), UI.s(14)))
	corner.resized.connect(func() -> void: corner.position = Vector2(hero.size.x - corner.size.x - UI.s(14), UI.s(14)))
	return hero


## A flat button whose face is `content` (its children never take the click).
static func content_button(content: Control, on_press: Callable, tooltip: String = "") -> Button:
	var b := Button.new()
	b.theme_type_variation = "Flat"
	b.flat = true
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = tooltip
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c: Node in content.find_children("*", "Control", true, false):
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(content))
	var fit := func() -> void:
		if is_instance_valid(b) and is_instance_valid(content):
			b.custom_minimum_size = content.get_combined_minimum_size()
	content.minimum_size_changed.connect(fit)
	fit.call_deferred()
	b.custom_minimum_size = content.get_combined_minimum_size()
	if on_press.is_valid():
		b.pressed.connect(on_press)
	return b

# ================================================================ refresh

func _on_context_changed() -> void:
	if WorldContext.world_id() != _wid:
		_show_world(WorldContext.world_id())
	else:
		queue_refresh()


func _show_world(wid: String) -> void:
	_wid = wid
	_shown_cover = "-"
	if settings != null:
		settings.set_world(wid)
	refresh()


func queue_refresh() -> void:
	if is_visible_in_tree() and _refresh_timer != null:
		_refresh_timer.start()


func _state() -> Array:
	return [current_tab(), WorldContext.world_id(), WorldContext.campaign_id(_wid), NotesSync.is_syncing(), WorldOps.last_sync(_wid), hash(WorldOps.sync_targets(_wid)),
		WikiStamp.of(_wid, Wiki.campaigns_of(_wid).map(func(c: Dictionary) -> String: return str(c["id"])))]


func refresh() -> void:
	if _root == null:
		return
	if Wiki.get_world(_wid).is_empty():
		var now := WorldContext.world_id()
		if now != _wid:
			_wid = now
			settings.set_world(now)
	var w := Wiki.get_world(_wid)
	_root.visible = not w.is_empty()
	_empty.visible = w.is_empty()
	if w.is_empty():
		return
	_name_label.text = str(w["name"])
	_stats.text = WorldOps.stats_line(_wid)
	var sync := WorldOps.sync_line(_wid)
	_sync_btn.visible = not sync.is_empty()
	_sync_btn.text = tr("Syncing …") if NotesSync.is_syncing() else sync
	_sync_btn.tooltip_text = tr("Last sync: %s") % SyncPanel.fmt_stamp(WorldOps.last_sync(_wid)) if not WorldOps.last_sync(_wid).is_empty() else ""
	var asset := WorldOps.cover_asset(w)
	_cover_btn.text = tr("Change title picture …") if not asset.is_empty() else tr("Choose title picture …")
	if asset != _shown_cover:
		_shown_cover = asset
		UI.clear(_cover_slot)
		if not asset.is_empty():
			var t := CampaignUi.thumb(asset, 0, 0, "map")
			t.remove_theme_stylebox_override("panel")
			t.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
			t.size_flags_vertical = Control.SIZE_FILL
			_cover_slot.add_child(UI.full_rect(t))
	_stamp = _state() if not CampaignUi.text_focus_inside(self) else []             # (a tab with a used text field is left as it is)
	match current_tab():
		"overview":
			overview.refresh(_wid)
		"maps":
			_fill_maps()
		"settings":
			settings.sync()

# ================================================================ world maps tab

func _fill_maps() -> void:
	if CampaignUi.text_focus_inside(_maps_box):
		return
	UI.clear(_maps_box)
	var maps := Atlas.world_maps(_wid)
	var places := Atlas.world_places(_wid)
	var camps := Wiki.campaigns_of(_wid)
	var hint := tr("Every campaign of this world uses these maps, each with its own party, veil and what its players know.")
	if camps.is_empty():
		hint = tr("Create a campaign in this world first: maps are edited on its map tab and then belong to the whole world.")
	elif maps.is_empty():
		hint = tr("No map yet. Maps belong to the world: every campaign of it uses them, each with its own party, veil and what its players know.")
	_maps_box.add_child(UI.muted(hint, true))
	var grid := HFlowContainer.new()
	grid.add_theme_constant_override("h_separation", UI.s(14))
	grid.add_theme_constant_override("v_separation", UI.s(14))
	for m: Dictionary in maps:
		var mid := str(m["id"])
		var n := places.filter(func(p: Dictionary) -> bool: return str(p.get("map_id", "")) == mid).size()
		var name := UI.label(str(m.get("name", "")), "Bold")
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var line := UI.muted(tr("1 place") if n == 1 else tr("%d places") % n)
		var card := UI.vbox([CampaignUi.thumb(str(m.get("asset_id", "")), 300, 168, "map"), name, line], 6)
		grid.add_child(CampaignUi.click_card(card, open_map.bind(mid, false), 0, 0, tr("Open map")))
	if not camps.is_empty():
		var add := UI.button(tr("Add map …"), "plus", open_map.bind("", true))
		add.custom_minimum_size = UI.sv(220, 60)
		grid.add_child(add)
	_maps_box.add_child(grid)


## Maps are edited on the map tab of a campaign of the world (the current one).
func open_map(map_id: String, add: bool) -> void:
	var cid := WorldContext.campaign_id(_wid)
	if cid.is_empty():
		UI.alert(self, tr("World maps"), tr("Create a campaign in this world first: maps are edited on its map tab and then belong to the whole world."))
		return
	var args := {"campaign_id": cid, "tab": "atlas"}
	if not map_id.is_empty():
		args["map_id"] = map_id
	if add:
		args["add_map"] = true
	App.navigate("campaigns", args)

# ================================================================ menus

func switcher_items() -> Array:
	var items: Array = []
	for w: Dictionary in WorldContext.worlds():
		var wid := str(w["id"])
		var line := WorldOps.stats_line(wid)
		items.append({"label": str(w["name"]), "sub": line if not line.is_empty() else tr("Empty so far"), "current": wid == _wid,
			"on_pick": func() -> void: WorldContext.set_world(wid)})
	return items


func _open_switcher() -> void:
	ListPopup.open(_name_btn, switcher_items(), [
		[tr("New world …"), "plus", new_world],
		[tr("Load world from package …"), "package", func() -> void:
			UI.pick_file(self, func(p: String) -> void: PkgImportDialog.open(self, p), "open", ["*.timp;" + tr("Table Imp package")], tr("Import package"))],
	])


func new_world() -> void:
	UI.prompt(self, tr("New world"), tr("Name"), "", func(name: String) -> void:
		var w := Wiki.create_world(name)
		WorldContext.set_world(str(w["id"]))
		_show_world(str(w["id"])))


func _open_menu() -> void:
	UI.context_menu(self, [
		[tr("Rename …"), "pencil", func() -> void:
			open({"tab": "settings", "group": "general"})
			settings.focus_name()],
		null,
		[tr("Delete world …"), "trash-2", delete_world],
	])


func delete_world() -> void:
	var w := Wiki.get_world(_wid)
	if w.is_empty():
		return
	if not Wiki.campaigns_of(_wid).is_empty():
		UI.alert(self, tr("Delete world"), tr("Campaigns still play in “%s”. Move them to another world or delete them first.") % str(w["name"]))
		return
	var wid := _wid
	UI.confirm(self, tr("Delete world"), tr("Delete the world “%s”? Its wiki pages stay as notes.") % str(w["name"]), func() -> void:
		Wiki.delete_world(wid)
		App.set_setting(WorldContext.SETTING_WORLD, "")
		WorldContext.bus().changed.emit(), tr("Delete"))


func _open_sync() -> void:
	var pop := PopupPanel.new()
	pop.name = "SyncPopup"
	pop.add_theme_stylebox_override("panel", AppTheme.frame(AppTheme.SURFACE2, 10.0, AppTheme.BORDER, 1.0, 14.0, 12.0))
	pop.add_child(sync_box(pop.hide))
	pop.popup_hide.connect(pop.queue_free)
	UI._host(self).add_child(pop)
	var at := _sync_btn.get_screen_position() + Vector2(0, _sync_btn.size.y + UI.s(4))
	pop.popup(Rect2i(Vector2i(at), Vector2i.ZERO))


## What the sync chip opens: the targets, the last sync, "Sync now" and the way to the sync settings.
func sync_box(close: Callable) -> VBoxContainer:
	var box := UI.vbox([], 8)
	box.custom_minimum_size.x = UI.s(300)
	for t: Dictionary in WorldOps.sync_targets(_wid):
		var name := UI.label(str(t.get("name", "")), "Bold")
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var last := str(t.get("last_sync", ""))
		box.add_child(UI.vbox([name, UI.muted(tr("Last sync: %s") % SyncPanel.fmt_stamp(last) if not last.is_empty() else tr("Not synced yet"))], 2))
	var now := UI.button(tr("Sync now"), "refresh-cw", func() -> void:
		close.call()
		WorldOps.sync_now(_wid))
	now.disabled = NotesSync.is_syncing()
	box.add_child(UI.hbox([now, UI.button(tr("Sync settings"), "settings", func() -> void:
		close.call()
		App.navigate("notes", {"panel": "sync"}), "Flat")], 8))
	return box
