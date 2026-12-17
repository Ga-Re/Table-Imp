extends Control
## View "people": players, characters and the per-campaign party overview.
##
## Navigation: App.navigate("people", {player_id}) | {character_id} | {npc_id} | {tab = "players"|"characters"|"party"|"npcs"|"enemies", campaign_id}
##   Enemies tab: {tab = "enemies", item_id | entry_id | ref | creature_id | compendium_id | group_id} (see BestiaryPanel.open)
## NPCs (gengap, wave 8): real NPC entities (NpcStore) with list / filter / search / edit on the "NPCs" tab.
## Enemies (enemiestab, wave 9): the bestiary (enemies/bestiary_panel.gd, formerly the sidebar view "enemies"),
## created the first time the tab is shown (the compendium is not read before). Enemies are not per campaign
## (library + compendium are shared by all campaigns), so the list is never filtered by campaign; the campaign the
## people view is showing (NPC / character campaign filter, else the party tab's campaign) preselects the
## campaign of "Add to scene …".
## Everything autosaves (debounced); the view follows Campaigns.changed without stealing focus.

const PlayerPanel := preload("res://people/player_panel.gd")
const CharacterSheet := preload("res://people/character_sheet.gd")
const PartyPanel := preload("res://people/party_panel.gd")
const NpcPanel := preload("res://people/npc_panel.gd")
const Bestiary := preload("res://enemies/bestiary_panel.gd")

## [id, English source label (translated at display), icon]
const TABS := [["players", "Players", "user"], ["characters", "Characters", "users-round"], ["party", "Party", "shield"], ["npcs", "NPCs", "drama"],
	["enemies", "Enemies", "skull"]]
## [sort key, English source title (translated at display)]
## The status column shows only a symbol (retired / dead) with the status as tooltip, so class and player keep their room.
const CHAR_COLUMNS := [["name", "Name"], ["class", "Class"], ["player", "Player"], ["status", ""]]

var _tab := "players"
var _tabs: AppTabs
var _pages: Dictionary = {}              # tab id -> Control
var _dirty := true
var _refresh_queued := false
var _library_dirty := false

# players page
var _player_tree: Tree
var _player_panel: PlayerPanel
var _player_empty: Control
var _player_split: Control
var _player_id := ""

# characters page
var _char_tree: Tree
var _char_search: LineEdit
var _campaign_filter: OptionButton
var _player_filter: OptionButton
var _status_filter: OptionButton
var _char_count: Label
var _sheet: CharacterSheet
var _sheet_empty: Control
var _char_empty: Control
var _char_split: Control
var _char_id := ""
var _sort_key := "name"
var _sort_asc := true
var _search_timer: Timer

# party page
var _party: PartyPanel

# NPC page (gengap, wave 8)
var _npc_tree: Tree
var _npc_search: LineEdit
var _npc_campaign: OptionButton
var _npc_faction: OptionButton
var _npc_tag: OptionButton
var _npc_count: Label
var _npc_panel: NpcPanel
var _npc_hint: Control
var _npc_empty: Control
var _npc_split: Control
var _npc_convert: Collapsible
var _npc_convert_label: Label
var _npc_id := ""
var _npc_timer: Timer
var _header_buttons: Dictionary = {}     # "people" | "npc" | "enemies" -> Array[Button]

# Enemies page (enemiestab, wave 9): created lazily
var _enemies_host: Control
var _bestiary: Bestiary
# enemiestab-fix (wave 9): last people tab (not "enemies") and "the view was hidden since the last open()"
var _last_person_tab := "players"
var _entering := true


func _ready() -> void:
	_build()
	Campaigns.changed.connect(_on_campaigns_changed)
	NpcStore.bus().changed.connect(_on_npcs_changed)
	Notes.changed.connect(_on_notes_changed)
	Library.changed.connect(_on_library_changed)
	Library.loaded.connect(_on_library_changed)
	visibility_changed.connect(_on_visibility_changed)
	_set_tab(_tab)
	_refresh()


func _exit_tree() -> void:
	flush()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		flush()


## View contract: {player_id} | {character_id} | {tab, campaign_id}
func open(args: Dictionary) -> void:
	var entering := _entering   # enemiestab-fix (wave 9): arriving from another view (or the first open)
	_entering = false
	# enemiestab (wave 9): bestiary links ({tab = "enemies"} or an enemy ref) open the Enemies tab
	if str(args.get("tab", "")) == "enemies" or not Bestiary.ref_from_args(args).is_empty():
		show_enemies(args)
		return
	var character_id := str(args.get("character_id", ""))
	var player_id := str(args.get("player_id", ""))
	var npc_id := str(args.get("npc_id", ""))
	if not npc_id.is_empty() and not NpcStore.get_npc(npc_id).is_empty():
		show_npc(npc_id)
	elif not character_id.is_empty() and not Campaigns.get_character(character_id).is_empty():
		show_character(character_id)
	elif not player_id.is_empty() and not Campaigns.get_player(player_id).is_empty():
		show_player(player_id)
	elif args.has("tab") or args.has("campaign_id"):
		var tab := str(args.get("tab", "party"))
		if _pages.has(tab):
			_set_tab(tab)
		if args.has("campaign_id") and tab == "npcs":
			UI.option_select(_npc_campaign, str(args["campaign_id"]))
		elif args.has("campaign_id"):
			_party.set_campaign(str(args["campaign_id"]))
	elif entering and _tab == "enemies":
		# enemiestab-fix (wave 9): a plain navigate("people") from elsewhere ("Manage players & characters", "Set up
		# your group", the dashboard's character count, the sidebar entry "Players & characters") means the people
		# tabs: leave the bestiary for the last people tab. Explicit {tab = "enemies"} / enemy refs still land there,
		# and a plain open() while the view is already showing (sidebar click on the active entry) keeps the tab.
		_set_tab(_last_person_tab)
	_refresh()


## Save all pending edits now.
func flush() -> void:
	if _sheet != null:
		_sheet.flush()
	if _player_panel != null:
		_player_panel.flush()
	if _npc_panel != null:
		_npc_panel.flush()
	if _bestiary != null:
		_bestiary.flush()


## Switch to the Enemies tab (creates the bestiary on first use) and forward bestiary args to it
## (BestiaryPanel.open: item_id | entry_id | ref | creature_id | compendium_id | group_id | search).
func show_enemies(args: Dictionary = {}) -> void:
	_set_tab("enemies")
	if _bestiary != null:
		_bestiary.open(args)


## The bestiary of the Enemies tab (null until the tab was shown once).
func bestiary() -> Control:
	return _bestiary


## Campaign the view is showing: NPC filter, else character filter, else the party tab's campaign ("" = none).
func context_campaign() -> String:
	for o: OptionButton in [_npc_campaign, _campaign_filter]:
		if o != null and o.item_count > 0:
			var v := str(UI.option_value(o))
			if not v.is_empty() and v != "-" and not Campaigns.get_campaign(v).is_empty():
				return v
	return _party.current_campaign() if _party != null else ""


## Switch to the NPCs tab and open an NPC (filters are relaxed if they hide it).
func show_npc(id: String) -> void:
	var d := NpcStore.get_npc(id)
	if d.is_empty():
		return
	_set_tab("npcs")
	if NpcStore.filter([d], _npc_filter()).is_empty():
		_npc_search.text = ""
		for o: OptionButton in [_npc_campaign, _npc_faction, _npc_tag]:
			UI.option_select(o, "")
	_select_npc(id)
	_dirty = true
	_refresh()


## Switch to the players tab and select a player.
func show_player(id: String) -> void:
	_set_tab("players")
	_select_player(id)
	_dirty = true
	_refresh()


## Switch to the characters tab and open a character sheet (filters are relaxed if they hide it).
func show_character(id: String) -> void:
	var ch: Dictionary = Campaigns.get_character(id)
	if ch.is_empty():
		return
	_set_tab("characters")
	if PeopleUtil.filter_characters([ch], _char_filter()).is_empty():
		_char_search.text = ""
		UI.option_select(_campaign_filter, "")
		UI.option_select(_player_filter, "")
		UI.option_select(_status_filter, "")
	_select_character(id)
	_dirty = true
	_refresh()

# ================================================================ build

func _build() -> void:
	_tabs = AppTabs.new()
	for def: Array in TABS:
		_tabs.add_tab(str(def[0]), tr(str(def[1])), str(def[2]))
	_tabs.tab_selected.connect(_set_tab)
	var new_player := UI.button(tr("New player"), "user-plus", _new_player)
	var new_char := UI.primary(tr("New character") + " ▾", "plus", _new_character_menu)   # sheet v1: with assistant / empty
	var new_npc := UI.primary(tr("New NPC"), "plus", _new_npc)
	var new_enemy := UI.primary(tr("New enemy"), "plus", func() -> void:
		show_enemies()
		if _bestiary != null:
			_bestiary.new_enemy())
	_header_buttons = {"people": [new_player, new_char], "npc": [new_npc], "enemies": [new_enemy]}
	var header := UI.header(tr("Players, characters & NPCs"), [new_player, new_char, new_npc, new_enemy],
		tr("Who sits at your table, who they play, whom they meet and whom they fight."))

	_pages["players"] = _build_players_page()
	_pages["characters"] = _build_characters_page()
	_party = PartyPanel.new()
	_party.character_requested.connect(show_character)
	_party.player_requested.connect(show_player)
	_pages["party"] = _party
	_pages["npcs"] = _build_npcs_page()
	_enemies_host = Control.new()
	_pages["enemies"] = _enemies_host
	var stack := Control.new()
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for id: String in _pages:
		stack.add_child(UI.full_rect(_pages[id]))

	add_child(UI.full_rect(UI.margin(UI.vbox([header, _tabs, stack], 12), AppDesign.view_margin(20))))

	_search_timer = Timer.new()
	_search_timer.one_shot = true
	_search_timer.wait_time = 0.15
	_search_timer.timeout.connect(_refresh_characters)
	add_child(_search_timer)
	_npc_timer = Timer.new()
	_npc_timer.one_shot = true
	_npc_timer.wait_time = 0.15
	_npc_timer.timeout.connect(_refresh_npcs)
	add_child(_npc_timer)


func _build_players_page() -> Control:
	_player_tree = Tree.new()
	_player_tree.columns = 3
	_player_tree.hide_root = true
	_player_tree.select_mode = Tree.SELECT_ROW
	_player_tree.column_titles_visible = true
	_player_tree.set_column_title(0, tr("Name"))
	_player_tree.set_column_title(1, tr("Characters"))
	_player_tree.set_column_title(2, tr("Active"))
	_player_tree.set_column_title_alignment(0, HORIZONTAL_ALIGNMENT_LEFT)
	_player_tree.set_column_expand(0, true)
	for col in [1, 2]:
		_player_tree.set_column_expand(col, false)
		_player_tree.set_column_custom_minimum_width(col, UI.s(86 if col == 1 else 60))
	_player_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_player_tree.item_selected.connect(func() -> void:
		var it := _player_tree.get_selected()
		if it != null:
			_select_player(str(it.get_metadata(0))))
	var left := UI.panel(_player_tree, "Inset")
	left.custom_minimum_size.x = UI.s(240)

	_player_panel = PlayerPanel.new()
	_player_panel.character_requested.connect(show_character)
	var hint := UI.empty_state("user", tr("No player selected"), tr("Select a player on the left."))
	# a container (not a bare Control): the split then knows the panel's real minimum width and
	# shrinks the list instead of letting the panel overflow the window (min window 1100x680)
	var right := MarginContainer.new()
	right.custom_minimum_size.x = UI.s(470)
	for side in ["left", "top", "right", "bottom"]:
		right.add_theme_constant_override("margin_" + side, 0)
	right.add_child(_player_panel)
	right.add_child(hint)
	_player_panel.set_meta("hint", hint)

	_player_split = UI.hsplit(left, right, 320)
	_player_empty = UI.panel(UI.empty_state("users", tr("No players yet"), tr("Add the people who sit at your table. You can assign their characters to them afterwards."), tr("Create player"), _new_player), "Card")
	var page := Control.new()
	page.add_child(UI.full_rect(_player_split))
	page.add_child(UI.full_rect(_player_empty))
	return page


func _build_characters_page() -> Control:
	_char_search = UI.search_box(tr("Search characters …"), func(_t: String) -> void: _search_timer.start())
	_campaign_filter = _filter_option(tr("Filter by campaign"))
	_player_filter = _filter_option(tr("Filter by player"))
	_status_filter = _filter_option(tr("Filter by status"))
	var status_items: Array = [[tr("Any status"), ""]]
	for st in PeopleUtil.STATUSES:
		status_items.append([PeopleUtil.status_label(st), st])
	PeopleUtil.set_options(_status_filter, status_items, "")

	_char_tree = Tree.new()
	LibHover.attach(_char_tree, func(at: Vector2) -> Variant:
		var row := _char_tree.get_item_at_position(at)
		return PeopleUtil.picture_of(Campaigns.get_character(str(row.get_metadata(0)))) if row != null else "")
	_char_tree.columns = CHAR_COLUMNS.size()
	_char_tree.hide_root = true
	_char_tree.select_mode = Tree.SELECT_ROW
	_char_tree.column_titles_visible = true
	_char_tree.set_column_expand(0, true)
	_char_tree.set_column_custom_minimum_width(0, UI.s(120))
	_char_tree.set_column_expand_ratio(0, 1)        # name, class and player share the width evenly
	_char_tree.set_column_expand(1, true)
	_char_tree.set_column_expand_ratio(1, 1)
	_char_tree.set_column_expand(2, true)
	_char_tree.set_column_expand_ratio(2, 1)
	_char_tree.set_column_expand(3, false)
	_char_tree.set_column_custom_minimum_width(3, UI.s(36))
	for i in CHAR_COLUMNS.size():
		_char_tree.set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT)
		_char_tree.set_column_clip_content(i, true)
	_char_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_char_tree.item_selected.connect(func() -> void:
		var it := _char_tree.get_selected()
		if it != null:
			_select_character(str(it.get_metadata(0))))
	_char_tree.allow_rmb_select = true
	_char_tree.item_mouse_selected.connect(func(_pos: Vector2, button: int) -> void:
		var it := _char_tree.get_selected()
		if button == MOUSE_BUTTON_RIGHT and it != null:
			UI.context_menu(self, character_menu(str(it.get_metadata(0)))))
	_char_tree.column_title_clicked.connect(func(column: int, button: int) -> void:
		if button != MOUSE_BUTTON_LEFT:
			return
		var key := str(CHAR_COLUMNS[column][0])
		if key == _sort_key:
			_sort_asc = not _sort_asc
		else:
			_sort_key = key
			_sort_asc = true
		_refresh_characters())
	_char_count = UI.label("", "Small")

	var left := UI.vbox([
		_char_search,
		UI.flow([_campaign_filter, _player_filter, _status_filter], 6),      # wraps in a narrow pane instead of cutting the texts
		UI.expand(UI.panel(_char_tree, "Inset")),
		_char_count,
	], 8)
	left.custom_minimum_size.x = UI.s(320)

	_sheet = CharacterSheet.new()
	_sheet.character_requested.connect(show_character)
	_sheet_empty = UI.empty_state("users-round", tr("No character selected"), tr("Select a character on the left to edit their sheet."))
	var right := MarginContainer.new()         # see _build_players_page: real minimum width for the split
	right.custom_minimum_size.x = UI.s(470)
	for side in ["left", "top", "right", "bottom"]:
		right.add_theme_constant_override("margin_" + side, 0)
	right.add_child(_sheet)
	right.add_child(_sheet_empty)

	_char_split = UI.hsplit(left, right, 520)
	_char_empty = UI.panel(UI.empty_state("users-round", tr("No characters yet"), tr("Create your party's player characters: stats, senses, light and a token for the map."), tr("Create character"), _new_character_menu), "Card")
	var page := Control.new()
	page.add_child(UI.full_rect(_char_split))
	page.add_child(UI.full_rect(_char_empty))
	return page


func _filter_option(tooltip: String) -> OptionButton:
	var o := UI.option([])
	o.tooltip_text = tooltip
	o.clip_text = true
	o.fit_to_longest_item = false
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.custom_minimum_size.x = UI.s(150)
	o.item_selected.connect(func(_i: int) -> void: _refresh_characters())
	return o

# ================================================================ tabs / refresh

func _set_tab(tab: String) -> void:
	if not _pages.has(tab):
		return
	if tab != _tab:
		flush()
	_tab = tab
	if tab != "enemies":
		_last_person_tab = tab   # enemiestab-fix (wave 9)
	for id: String in _pages:
		(_pages[id] as Control).visible = id == tab
	_tabs.select(tab)
	for b: Button in _header_buttons.get("people", []):
		b.visible = tab != "npcs" and tab != "enemies"
	for b: Button in _header_buttons.get("npc", []):
		b.visible = tab == "npcs"
	for b: Button in _header_buttons.get("enemies", []):
		b.visible = tab == "enemies"
	if tab == "enemies":
		_ensure_bestiary()
	_dirty = true
	_queue_refresh()


func _on_campaigns_changed(kind: String, id: String) -> void:
	if kind == "session" or kind == "scene":
		return
	_sheet.sync(kind, id)
	_player_panel.sync(kind, id)
	if kind == "campaign":
		_npc_panel.campaigns_changed()
	_queue_refresh()


func _on_library_changed() -> void:
	_library_dirty = true
	_apply_library_changes.call_deferred()


func _apply_library_changes() -> void:
	if not _library_dirty or not is_visible_in_tree():
		return
	_library_dirty = false
	_sheet.library_changed()
	_player_panel.library_changed()
	_npc_panel.library_changed()


func _on_visibility_changed() -> void:
	if is_visible_in_tree():
		_refresh()
		_apply_library_changes()
	else:
		_entering = true   # enemiestab-fix (wave 9): the next open() comes from another view
		flush()


func _queue_refresh() -> void:
	_dirty = true
	if not _refresh_queued:
		_refresh_queued = true
		_refresh.call_deferred()


## Rebuild the lists of the visible tab (forms are left alone — they sync themselves).
func _refresh() -> void:
	_refresh_queued = false
	if not _dirty or not is_visible_in_tree():
		return
	_dirty = false
	match _tab:
		"players":
			_refresh_players()
		"characters":
			_refresh_characters()
		"party":
			_party.refresh()
		"npcs":
			_refresh_npcs()
		"enemies":
			if _bestiary != null:
				_bestiary.refresh_if_dirty()


## Builds the bestiary the first time the Enemies tab is shown (reads the compendium only then).
func _ensure_bestiary() -> void:
	if _bestiary != null:
		return
	_bestiary = Bestiary.new()
	_bestiary.campaign_source = context_campaign
	_enemies_host.add_child(UI.full_rect(_bestiary))

# ================================================================ players

func _refresh_players() -> void:
	var players := Campaigns.list_players()
	_player_empty.visible = players.is_empty()
	_player_split.visible = not players.is_empty()
	if Campaigns.get_player(_player_id).is_empty():
		_player_id = str(players[0]["id"]) if not players.is_empty() else ""
	var counts := {}
	for ch in Campaigns.list_characters():
		var pid := str(ch.get("player_id", ""))
		counts[pid] = int(counts.get(pid, 0)) + 1
	_player_tree.clear()
	var root := _player_tree.create_item()
	var selected: TreeItem = null
	for p in players:
		var id := str(p["id"])
		var active := bool(p.get("active", true))
		var it := _player_tree.create_item(root)
		it.set_icon(0, UI.disc_texture(UI.s(12), Store.color(p.get("color", ""), AppTheme.ACCENT)))
		it.set_text(0, str(p["name"]))
		it.set_metadata(0, id)
		it.set_text(1, str(int(counts.get(id, 0))))
		it.set_text_alignment(1, HORIZONTAL_ALIGNMENT_CENTER)
		it.set_text(2, tr("yes") if active else tr("no"))
		it.set_text_alignment(2, HORIZONTAL_ALIGNMENT_CENTER)
		it.set_custom_color(1, AppTheme.MUTED)
		it.set_custom_color(2, AppTheme.SUCCESS if active else AppTheme.FAINT)
		if not active:
			it.set_custom_color(0, AppTheme.MUTED)
			it.set_tooltip_text(0, tr("%s (inactive)") % p["name"])
		if id == _player_id:
			selected = it
	if selected != null:
		selected.select(0)
	if _player_panel.current_id() != _player_id:
		_player_panel.edit(_player_id)
	(_player_panel.get_meta("hint") as Control).visible = _player_id.is_empty()
	_player_panel.visible = not _player_id.is_empty()


func _select_player(id: String) -> void:
	if id == _player_id and _player_panel.current_id() == id:
		return
	_player_id = id
	_player_panel.edit(id)
	(_player_panel.get_meta("hint") as Control).visible = _player_panel.current_id().is_empty()
	_player_panel.visible = not _player_panel.current_id().is_empty()


func _new_player() -> void:
	UI.prompt(self, tr("New player"), tr("Player name"), "", func(name: String) -> void:
		var p := Model.player(name)
		p["color"] = _next_player_color()
		Campaigns.save_player(p)
		show_player(str(p["id"])))


## First palette color no other player uses yet.
func _next_player_color() -> String:
	var palette := ["#e0a84a", "#5b9dff", "#46a758", "#e5484d", "#b77bff", "#3fc8c0", "#f2777a", "#f5d04a", "#ff8f3f", "#9aa1b0"]
	var used := {}
	for p in Campaigns.list_players():
		used[str(p.get("color", "")).to_lower()] = true
	for c: String in palette:
		if not used.has(c):
			return c
	return palette[Campaigns.list_players().size() % palette.size()]

# ================================================================ characters

func _char_filter() -> Dictionary:
	return {
		"text": _char_search.text,
		"campaign_id": str(UI.option_value(_campaign_filter)) if _campaign_filter.item_count > 0 else "",
		"player_id": str(UI.option_value(_player_filter)) if _player_filter.item_count > 0 else "",
		"status": str(UI.option_value(_status_filter)) if _status_filter.item_count > 0 else "",
	}


func _refresh_filter_options() -> void:
	var filter := _char_filter()
	var campaigns: Array = [[tr("All campaigns"), ""]]
	for c in Campaigns.list_campaigns():
		campaigns.append([str(c["name"]), str(c["id"])])
	campaigns.append([tr("No campaign"), "-"])
	PeopleUtil.set_options(_campaign_filter, campaigns, filter["campaign_id"])
	var players: Array = [[tr("All players"), ""]]
	for p in Campaigns.list_players():
		players.append([str(p["name"]), str(p["id"])])
	players.append([tr("No player"), "-"])
	PeopleUtil.set_options(_player_filter, players, filter["player_id"])


func _refresh_characters() -> void:
	_search_timer.stop()
	var all := Campaigns.list_characters()
	_char_empty.visible = all.is_empty()
	_char_split.visible = not all.is_empty()
	_refresh_filter_options()
	if Campaigns.get_character(_char_id).is_empty():
		_char_id = ""
	var rows := PeopleUtil.sort_characters(PeopleUtil.filter_characters(all, _char_filter()), _sort_key, _sort_asc)
	for i in CHAR_COLUMNS.size():
		var title := tr(str(CHAR_COLUMNS[i][1])) if not str(CHAR_COLUMNS[i][1]).is_empty() else ""
		if str(CHAR_COLUMNS[i][0]) == _sort_key:
			title = (title + "  " if not title.is_empty() else "") + ("▲" if _sort_asc else "▼")
		_char_tree.set_column_title(i, title)
	_char_tree.clear()
	var root := _char_tree.create_item()
	var selected: TreeItem = null
	for ch in rows:
		var id := str(ch["id"])
		var status := str(ch.get("status", "active"))
		var it := _char_tree.create_item(root)
		it.set_icon(0, UI.disc_texture(UI.s(12), PeopleUtil.player_color(ch)))
		it.set_text(0, str(ch.get("name", "")))
		it.set_metadata(0, id)
		it.set_text(1, PeopleUtil.class_line(ch))
		var pname := PeopleUtil.player_name(ch)
		it.set_text(2, pname if not pname.is_empty() else "—")
		it.set_tooltip_text(3, PeopleUtil.status_label(status))
		it.set_custom_color(1, AppTheme.MUTED)
		it.set_custom_color(2, AppTheme.MUTED if not pname.is_empty() else AppTheme.FAINT)
		match status:
			"active":
				pass
			"dead":
				it.set_custom_color(0, AppTheme.MUTED)
				it.set_icon(3, UI.icon("skull", 14, AppTheme.DANGER))
			_:
				it.set_custom_color(0, AppTheme.MUTED)
				it.set_icon(3, UI.icon("moon", 14, AppTheme.MUTED))
		it.set_tooltip_text(0, "%s — %s" % [ch.get("name", ""), PeopleUtil.summary_line(ch)])
		var dev := deviation_count(ch)       # sheet v1: own values that differ from the rules
		if dev > 0:
			it.set_icon(1, UI.disc_texture(UI.s(8), AppTheme.WARNING))
			it.set_tooltip_text(1, tr("1 value differs from the rules") if dev == 1 else tr("%d values differ from the rules") % dev)
		if id == _char_id:
			selected = it
	if selected != null:
		selected.select(0)
		# never defer with the TreeItem itself: another refresh in the same frame frees it (crash)
		_scroll_to_selected_character.call_deferred()
	if rows.size() == all.size():
		_char_count.text = (tr("%d character") if all.size() == 1 else tr("%d characters")) % all.size()
	elif rows.is_empty():
		_char_count.text = tr("No matches — adjust the filters (%d in total)") % all.size()
	else:
		_char_count.text = tr("%d of %d characters") % [rows.size(), all.size()]
	if _sheet.current_id() != _char_id:
		_sheet.edit(_char_id)
	_sheet_empty.visible = _char_id.is_empty()
	_sheet.visible = not _char_id.is_empty()


func _scroll_to_selected_character() -> void:
	var it := _char_tree.get_selected()
	if it != null:
		_char_tree.scroll_to_item(it)


func _select_character(id: String) -> void:
	if id == _char_id and _sheet.current_id() == id:
		return
	_char_id = id
	_sheet.edit(id)
	_sheet_empty.visible = _sheet.current_id().is_empty()
	_sheet.visible = not _sheet.current_id().is_empty()


## sheet v1: "New character ▾" → "With the assistant …" (WizardCreate, P13, loaded by path – design 7.0) / "Empty sheet …".
## Without the assistant the empty sheet is created right away.
func _new_character_menu() -> void:
	if SheetToolbar.wizard(SheetToolbar.WIZARD_CREATE) == null:
		_new_character()
		return
	UI.context_menu(self, new_character_items())


## The entries of the "New character" menu: [label, icon, Callable].
func new_character_items() -> Array:
	return [
		[tr("With the assistant …"), "sparkles", func() -> void: SheetToolbar.open_create_wizard(self, _new_context())],
		[tr("Empty sheet …"), "file-text", _new_character],
	]


## Player and campaign a new character gets from the current context: selected player / active filters / shown campaign.
func _new_context() -> Dictionary:
	var out := {"player_id": "", "campaign_id": ""}
	if _tab == "players" and not Campaigns.get_player(_player_id).is_empty():
		out["player_id"] = _player_id
	if _tab == "party":
		out["campaign_id"] = _party.current_campaign()
	if _tab == "characters":
		var f := _char_filter()
		if not Campaigns.get_player(str(f["player_id"])).is_empty():
			out["player_id"] = str(f["player_id"])
		if not Campaigns.get_campaign(str(f["campaign_id"])).is_empty():
			out["campaign_id"] = str(f["campaign_id"])
	return out


func _new_character() -> void:
	UI.prompt(self, tr("New character"), tr("Character name"), "", func(char_name: String) -> void:
		var ch := Model.character(char_name)
		var ctx := _new_context()
		if not str(ctx["player_id"]).is_empty():
			ch["player_id"] = ctx["player_id"]
		var campaign_id := str(ctx["campaign_id"])
		Campaigns.save_character(ch)
		if not campaign_id.is_empty():
			var c: Dictionary = Campaigns.get_campaign(campaign_id)
			if PeopleUtil.set_membership(c, str(ch["id"]), true):
				Campaigns.save_campaign(c)
		show_character(str(ch["id"])))


## sheet v1: the right-click menu of a character row: open, print / PDF.
func character_menu(id: String) -> Array:
	return [
		[tr("Open sheet"), "file-text", func() -> void: show_character(id)],
		[tr("Print / PDF …"), "download", func() -> void:
			if _sheet != null and _sheet.current_id() == id:
				_sheet.flush()
			SheetPrint.open(id)],
	]


## sheet v1: how many values of a character differ from the rules (imported / foreign own values, imported proficiency
## changes) – read from the file, without deriving. 0 for characters without a sheet or in free mode.
static func deviation_count(ch: Dictionary) -> int:
	var sh: Variant = ch.get("sheet")
	if not (sh is Dictionary) or not bool((sh as Dictionary).get("helper", false)):
		return 0
	var n := 0
	var ov: Variant = (sh as Dictionary).get("overrides")
	if ov is Dictionary:
		for k: Variant in ov:
			if ov[k] is Dictionary and str((ov[k] as Dictionary).get("origin", "manual")) != "manual":
				n += 1
	var rem: Variant = (sh as Dictionary).get("profs_removed")
	if rem is Dictionary and (rem as Dictionary).get("saves") is Array:
		n += ((rem as Dictionary)["saves"] as Array).size()
	var extra: Variant = (sh as Dictionary).get("profs_extra")
	if extra is Dictionary:
		for kind: Variant in extra:
			var v: Variant = extra[kind]
			var entries: Array = v if v is Array else ((v as Dictionary).values() if v is Dictionary else [])
			for e: Variant in entries:
				if e is Dictionary and str((e as Dictionary).get("origin", "")) == "import":
					n += 1
	return n


## Cmd/Ctrl+F jumps into the character / NPC search (on those tabs).
func _unhandled_key_input(event: InputEvent) -> void:
	var e := event as InputEventKey
	if e == null or not e.pressed or e.echo or not is_visible_in_tree():
		return
	if e.keycode == KEY_F and (e.meta_pressed or e.ctrl_pressed):
		for box: LineEdit in [_char_search, _npc_search]:
			if is_instance_valid(box) and box.is_visible_in_tree():
				box.grab_focus()
				box.select_all()
				get_viewport().set_input_as_handled()
				return

# ================================================================ NPCs (gengap, wave 8)

func _build_npcs_page() -> Control:
	_npc_search = UI.search_box(tr("Search NPCs …"), func(_t: String) -> void: _npc_timer.start())
	_npc_campaign = _npc_option(tr("Filter by campaign"))
	_npc_faction = _npc_option(tr("Filter by faction"))
	_npc_tag = _npc_option(tr("Filter by tag"))
	_npc_tree = Tree.new()
	LibHover.attach(_npc_tree, func(at: Vector2) -> Variant:
		var row := _npc_tree.get_item_at_position(at)
		return PeopleUtil.picture_of(NpcStore.get_npc(str(row.get_metadata(0)))) if row != null else "")
	_npc_tree.columns = 3
	_npc_tree.hide_root = true
	_npc_tree.select_mode = Tree.SELECT_ROW
	_npc_tree.column_titles_visible = true
	_npc_tree.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	for i in 3:
		_npc_tree.set_column_title(i, tr(["Name", "Occupation / role", "Location"][i]))
		_npc_tree.set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT)
		_npc_tree.set_column_clip_content(i, true)
		_npc_tree.set_column_expand(i, true)
		_npc_tree.set_column_expand_ratio(i, 3 if i == 0 else 2)
	_npc_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_npc_tree.item_selected.connect(func() -> void:
		var it := _npc_tree.get_selected()
		if it != null:
			_select_npc(str(it.get_metadata(0))))
	_npc_count = UI.label("", "Small")
	_npc_convert_label = UI.muted("", true)
	_npc_convert_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var convert_btn := UI.button(tr("Convert …"), "refresh-cw", _convert_npc_notes, "", tr("Creates an NPC from each NPC note; the notes stay and are linked"))
	var banner := UI.panel(UI.hbox([UI.icon_rect("info", 16, AppTheme.ACCENT), _npc_convert_label, convert_btn], 8), "Inset")
	_npc_convert = UI.collapsible(banner, false)
	var left := UI.vbox([
		_npc_convert,
		_npc_search,
		UI.hbox([_npc_campaign, _npc_faction, _npc_tag], 6),
		UI.expand(UI.panel(_npc_tree, "Inset")),
		_npc_count,
	], 8)
	left.custom_minimum_size.x = UI.s(320)

	_npc_panel = NpcPanel.new()
	_npc_panel.npc_requested.connect(show_npc)
	_npc_hint = UI.empty_state("drama", tr("No NPC selected"), tr("Select an NPC on the left to edit it."))
	var right := MarginContainer.new()         # real minimum width for the split (see _build_players_page)
	right.custom_minimum_size.x = UI.s(470)
	for side in ["left", "top", "right", "bottom"]:
		right.add_theme_constant_override("margin_" + side, 0)
	right.add_child(_npc_panel)
	right.add_child(_npc_hint)

	_npc_split = UI.hsplit(left, right, 460)
	var empty_box := UI.vbox([
		UI.empty_state("drama", tr("No NPCs yet"), tr("Keep the people your players meet: role, location, faction, personality, secrets and a stat block for combat. “Save as NPC” in the Generators creates them too."), tr("Create NPC"), _new_npc),
	], 10)
	_npc_empty = UI.panel(empty_box, "Card")
	var page := Control.new()
	page.add_child(UI.full_rect(_npc_split))
	page.add_child(UI.full_rect(_npc_empty))
	return page


func _npc_option(tooltip: String) -> OptionButton:
	var o := UI.option([])
	o.tooltip_text = tooltip
	o.clip_text = true
	o.fit_to_longest_item = false
	o.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.item_selected.connect(func(_i: int) -> void: _refresh_npcs())
	return o


func _npc_filter() -> Dictionary:
	return {
		"text": _npc_search.text,
		"campaign_id": str(UI.option_value(_npc_campaign)) if _npc_campaign.item_count > 0 else "",
		"faction": str(UI.option_value(_npc_faction)) if _npc_faction.item_count > 0 else "",
		"tag": str(UI.option_value(_npc_tag)) if _npc_tag.item_count > 0 else "",
	}


func _refresh_npc_filters() -> void:
	var f := _npc_filter()
	var camps: Array = [[tr("All campaigns"), ""]]
	for c in Campaigns.list_campaigns():
		camps.append([str(c["name"]), str(c["id"])])
	camps.append([tr("No campaign"), "-"])
	UI.option_set_items(_npc_campaign, camps, f["campaign_id"])
	var facs: Array = [[tr("All factions"), ""]]
	for v in NpcStore.values_of("faction"):
		facs.append([v, v])
	UI.option_set_items(_npc_faction, facs, f["faction"])
	var tags: Array = [[tr("All tags"), ""]]
	for v in NpcStore.values_of("tags"):
		tags.append([v, v])
	UI.option_set_items(_npc_tag, tags, f["tag"])


func _refresh_npcs() -> void:
	_npc_timer.stop()
	var all := NpcStore.list()
	var convertible := NpcStore.convertible_notes("*").size()
	_npc_convert_label.text = (tr("%d NPC note can become a real NPC.") if convertible == 1 else tr("%d NPC notes can become real NPCs.")) % convertible
	_npc_convert.expanded = convertible > 0
	_npc_empty.visible = all.is_empty() and convertible == 0
	_npc_split.visible = not _npc_empty.visible
	_refresh_npc_filters()
	if NpcStore.get_npc(_npc_id).is_empty():
		_npc_id = ""
	var rows := NpcStore.filter(all, _npc_filter())
	_npc_tree.clear()
	var root := _npc_tree.create_item()
	var selected: TreeItem = null
	for d in rows:
		var id := str(d["id"])
		var it := _npc_tree.create_item(root)
		it.set_text(0, str(d.get("name", "")))
		it.set_metadata(0, id)
		it.set_text(1, str(d.get("occupation", "")))
		it.set_text(2, str(d.get("location", "")))
		it.set_custom_color(1, AppTheme.MUTED)
		it.set_custom_color(2, AppTheme.MUTED)
		var att := str(d.get("attitude", ""))
		var col := AppTheme.SUCCESS if att == "friendly" else (AppTheme.DANGER if att == "hostile" else AppTheme.FAINT)
		it.set_icon(0, UI.disc_texture(UI.s(10), col))
		if str(d.get("status", "alive")) != "alive":
			it.set_custom_color(0, AppTheme.MUTED)
		var tip := "%s — %s" % [d.get("name", ""), NpcStore.summary(d)]
		if not str(d.get("faction", "")).is_empty():
			tip += "\n%s: %s" % [tr("Faction"), d["faction"]]
		tip += "\n%s · %s" % [NpcStore.attitude_label(att), NpcStore.status_label(str(d.get("status", "alive")))]
		it.set_tooltip_text(0, tip)
		if id == _npc_id:
			selected = it
	if selected != null:
		selected.select(0)
		# gengap-fix (wave 8): the opened NPC (navigate, Save as NPC, Duplicate) is scrolled into view.
		# Deferred with no TreeItem argument: another refresh in the same frame frees the item.
		_scroll_to_selected_npc.call_deferred()
	if rows.size() == all.size():
		_npc_count.text = (tr("%d NPC") if all.size() == 1 else tr("%d NPCs")) % all.size()
	elif rows.is_empty():
		_npc_count.text = tr("No matches — adjust the filters (%d in total)") % all.size()
	else:
		_npc_count.text = tr("%d of %d NPCs") % [rows.size(), all.size()]
	if _npc_panel.current_id() != _npc_id:
		_npc_panel.edit(_npc_id)
	_npc_hint.visible = _npc_id.is_empty()
	_npc_panel.visible = not _npc_id.is_empty()


## Scrolls the NPC list to the selected row. While the list has no size yet (the tab was just built or
## revealed) it waits up to a few frames for the layout, then scrolls once.
func _scroll_to_selected_npc() -> void:
	for _i in 4:
		if not is_instance_valid(_npc_tree) or not _npc_tree.is_inside_tree():
			return
		if _npc_tree.size.y > 0.0 and _npc_tree.is_visible_in_tree():
			break
		await get_tree().process_frame
	if not is_instance_valid(_npc_tree) or not _npc_tree.is_inside_tree():
		return
	var it := _npc_tree.get_selected()
	if it != null:
		_npc_tree.scroll_to_item(it, true)


func _select_npc(id: String) -> void:
	if id == _npc_id and _npc_panel.current_id() == id:
		return
	_npc_id = id
	_npc_panel.edit(id)
	_npc_hint.visible = _npc_panel.current_id().is_empty()
	_npc_panel.visible = not _npc_panel.current_id().is_empty()


func _new_npc() -> void:
	UI.prompt(self, tr("New NPC"), tr("NPC name"), "", func(name: String) -> void:
		var fields := {}
		var cid := str(_npc_filter()["campaign_id"])
		if not Campaigns.get_campaign(cid).is_empty():
			fields["campaign_ids"] = [cid]
		var d := NpcStore.create(name, fields)
		show_npc(str(d["id"])))


## One click: every NPC note that is not converted yet becomes an NPC (the notes stay, linked).
func _convert_npc_notes() -> void:
	var notes := NpcStore.convertible_notes("*")
	if notes.is_empty():
		return
	var trash := UI.check(tr("Move the notes to the trash afterwards"), false)
	var names: PackedStringArray = []
	for n in notes.slice(0, 8):
		names.append("• " + str(n.get("title", "?")))
	if notes.size() > 8:
		names.append(tr("… and %d more") % (notes.size() - 8))
	var txt := UI.muted(tr("Fields like “Occupation:”, “Personality:” or “Secret:” are recognised (English or German); everything else goes to the NPC's notes. Tags and the campaign are kept.") + "\n\n" + "\n".join(names), true)
	txt.custom_minimum_size.x = UI.s(420)
	UI.dialog(self, tr("Convert NPC notes"), UI.vbox([txt, trash], 10), func() -> void:
		var made := NpcStore.convert_notes("*", {"trash_note": trash.button_pressed})
		App.toast((tr("%d NPC created from notes.") if made.size() == 1 else tr("%d NPCs created from notes.")) % made.size(), "success")
		if not made.is_empty():
			show_npc(str(made[0]["id"])), tr("Convert"), 480)


func _on_npcs_changed(id: String) -> void:
	_npc_panel.sync(id)
	if _tab == "npcs":
		_queue_refresh()


func _on_notes_changed(_note_id: String) -> void:
	if _tab == "npcs":
		_queue_refresh()
