extends Control
## Marketplace view (id "market"): browse asset packs / maps / sounds of the configured sources
## as a card grid, inspect a package, download + import it, manage the download queue.
##
## Left rail:  sources (enable toggles, add / edit / remove, status), content-type + license
##             filters, watched-folder importer for browser downloads.
## Main:       search, card grid with lazy thumbnails, "Load more".
## Detail:     previews, description, license + attribution, downloads, audio preview.
## Tab 2:      download queue (MarketDownloadsPanel).
##
## open(args): {tab = "sources" | "downloads" | "packages"}, optional {source_id}, {query}.

const PAGE_CARDS := 48
const SEARCH_DEBOUNCE := 0.4
const RAIL_W := 256.0
const DETAIL_W := 344.0
const NARROW_W := 1000.0
const CARD_GAP := 12.0
const INSTALLED_DELAY := 0.3
const MEMORY_SECONDS := 60.0
const BOOKMARKS_AFTER := 12
const CARD_MIN_W := 168.0
const CARD_MAX_W := 320.0
const WATCH_GRACE_MS := 30 * 60 * 1000
## [English label (translated where displayed), filter key]
const LICENSE_FILTERS := [
	["All licenses", ""], ["CC0 / public domain", "cc0"], ["Creative Commons, commercial use allowed", "cc-free"],
	["Creative Commons (all)", "cc-all"], ["Open licenses (MIT, OFL …)", "open"], ["Other / unknown", "other"],
]

## Categories with a panel of their own: what they offer comes from the app's repository, not from the sources.
const PANELS := ["extensions", "art", "lists"]

var _sources: Array[Dictionary] = []
var _state: Dictionary = {}            # source id -> listing state (see _st)
var _sel_source := ""                  # "" = all enabled sources
var _type_filter: Dictionary = {}      # content type -> true (sub-filters of the category)
var _category := ""                    # MarketRules.CATEGORIES key, "" = everything
var _biome := ""                       # MarketRules.BIOMES key, "" = all
var _cat_rows: Dictionary = {}         # category -> {panel, label, count}
var _cat_list: VBoxContainer
var _sub_chips: HFlowContainer
var _src_opt: OptionButton
var _back_btn: Button                  # "‹ Galleries" while a gallery is open
var _sources_page: MarketSourcesPage
var _license_filter := ""
var _query := ""
var _limit := PAGE_CARDS
var _selected: Dictionary = {}         # selected package
var _preview_idx := 0
var _dl_checks: Dictionary = {}        # url -> CheckBox (detail pane)
var _dl_files: Dictionary = {}         # url -> file entry of the selected package (detail pane)
var _file_meta: Dictionary = {}        # url -> [Label, base text] (detail pane, live job status)
var _file_rows: Dictionary = {}        # url -> [row, file, direct, installed] (detail pane)
var _badges: HFlowContainer            # detail pane: price, licence, … and last the "Installed" badge
var _state_badge: Control
var _updates_btn: Button               # "Get updates (n)"
var _rest_box: VBoxContainer           # "n of m files installed." + "Get the remaining files"
var _new_only_btn: Button              # chip "Not installed"
var _installed_dirty: Dictionary = {}  # package ids whose installed files changed since they were last shown
var _dl_btn: Button                    # "Download & import (n files)"
var _shown_ids: Array[String] = []
var _cards: Dictionary = {}            # package id -> MarketCard
var _rows: Dictionary = {}             # source id ("" = all) -> {panel, status, check}

var _tabs: AppTabs
## Grid rebuilds so far (tests: at most one per frame).
var grid_builds := 0
var _refresh_queued := false
const TAB_KEYS := ["browse", "downloads", "sources", "packages"]
## App setting (Settings → About): the "My packages" tab shows only while it is on.
const DEVELOPER_MODE := "developer_mode"
var _packages: PkgPage                   # wiki stage 6: "My packages"
var _browse: Control
var _downloads: MarketDownloadsPanel
var _source_list: VBoxContainer         # rows in the Sources tab (_sources_page.list)
var _search: LineEdit
var _count: Label
var _notice_box: VBoxContainer
var _found_box: VBoxContainer
var _grid_scroll: ScrollContainer
var _grid_box: VBoxContainer
var _flow: HFlowContainer
var _more: Button
var _empty_holder: Control
var _detail: PanelContainer
var _detail_body: VBoxContainer
var _preview_rect: TextureRect
var _preview_label: Label
var _play_btn: Button
var _watch_toggle: CheckButton
var _watch_info: Label
var _rail: Control
var _main: VBoxContainer
var _add_source_btn: Button            # "Add source …" in the Sources tab

var _search_timer: Timer
var _thumb_timer: Timer
var _watch_timer: Timer
var _installed_timer: Timer            # one update of badges and file rows for many finished files
var _memory_timer: Timer               # the pictures leave the memory a while after the marketplace was left
var _audio: MarketAudioPreview
var _watchers: Dictionary = {}         # folder -> MarketFolderWatch
var _watch_pkg: Dictionary = {}        # package the next browser download belongs to
var _watch_until := 0                  # ticks_msec: temporary watch after "Open in browser"
var _found: Array[Dictionary] = []     # [{path, pkg}] finished browser downloads waiting for a decision
var _grid_dirty := false
var _detail_fold: Collapsible          # animated wrapper of the detail pane
var _gallery: MarketGallery            # gallery panel of a Piwigo source (FA Live Gallery), while one is selected
var _gallery_holder: VBoxContainer
var _ext: Control                      # ExtMarket, ArtMarket or ListMarket, while that category is chosen
var _ext_note: ExtUpdateNote           # above everything: new versions of the installed extensions
var _filter_row: Control
var _multi: Array[String] = []         # package ids selected with ⌘ / Shift-click (several packages)
var _multi_anchor := ""
var _multi_bar: Control
var _multi_label: Label
var _multi_btn: Button
var _rail_fold: Collapsible            # animated wrapper of the source rail (hidden in narrow windows next to the detail pane)


func _ready() -> void:
	if App.is_headless() and OS.get_environment("DMC_MARKET_LIVE") != "1":
		MarketListing.offline = true
	_audio = MarketAudioPreview.new()
	add_child(_audio)
	_audio.changed.connect(_update_play_button)
	_search_timer = _make_timer(SEARCH_DEBOUNCE, true, _apply_search)
	_thumb_timer = _make_timer(0.08, true, _request_visible_thumbs)
	_watch_timer = _make_timer(MarketFolderWatch.POLL_SECONDS, false, _watch_poll_soon)
	_installed_timer = _make_timer(INSTALLED_DELAY, true, _show_installed)
	_memory_timer = _make_timer(MEMORY_SECONDS, true, MarketThumbs.clear_memory)
	_build()
	_reload_sources()
	Downloads.installed_changed.connect(_on_installed_changed)
	Downloads.job_added.connect(_on_job_added_or_finished)       # methods: disconnected when freed
	Downloads.job_finished.connect(_on_job_added_or_finished)
	Downloads.jobs_changed.connect(_update_tab_titles)
	Downloads.job_updated.connect(_on_job_updated)
	Downloads.browser_host_added.connect(_on_browser_host_added)
	Downloads.browser_host_allowed.connect(_on_browser_host_added)
	Downloads.browser_file_ambiguous.connect(_on_browser_file_ambiguous)
	Downloads.review_requested.connect(_on_review_requested)
	App.workspace_changed.connect(_on_workspace_changed)
	ExtCatalog.bus().changed.connect(_update_categories)
	Extensions.bus().changed.connect(_update_categories)
	visibility_changed.connect(_on_visibility_changed)
	_update_tab_titles()
	_update_watch()
	_on_visibility_changed()


func _exit_tree() -> void:
	MarketThumbs.shutdown()           # join the decode tasks (nothing left running at quit)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		MarketThumbs.shutdown()


func _make_timer(wait: float, one_shot: bool, cb: Callable) -> Timer:
	var t := Timer.new()
	t.wait_time = wait
	t.one_shot = one_shot
	t.timeout.connect(cb)
	add_child(t)
	return t


func open(args: Dictionary) -> void:
	var tab := str(args.get("tab", ""))
	if tab == "downloads":
		_go_tab(1)
	elif tab == "sources":
		_go_tab(2)
	elif tab == "packages":
		_go_tab(3 if not _tabs.is_tab_hidden("packages") else 0)   # hidden without developer mode: Browse instead
	elif args.has("source_id") or args.has("query") or args.has("category"):
		_go_tab(0)
	if args.has("category"):
		_select_category(str(args["category"]))
	if args.has("source_id") and not MarketSources.find(_sources, str(args["source_id"])).is_empty():
		_select_source(str(args["source_id"]))
	if args.has("query"):
		_search.text = str(args["query"])
		_apply_search()


## Files dropped on the window while a package is selected: offer to import them attributed
## to that package (login / paywall fallback without the watched folder).
func handle_files_dropped(files: PackedStringArray) -> bool:
	if _tab() == 2 and not files.is_empty() and Array(files).all(func(f: String) -> bool: return f.get_extension().to_lower() == "json"):
		_sources_page.import_files(files)
		return true
	if _selected.is_empty() or _tab() != 0 or files.is_empty():
		return false
	var pkg := _selected
	UI.confirm(self, tr("Import files"),
		tr("Import %d file(s) into the library and record “%s” as their source (creator, license)?") % [files.size(), pkg.get("title", "")],
		_import_files.bind(files, pkg), tr("Import"))
	return true

## Shortcuts: Cmd/Ctrl+F search, Cmd/Ctrl+R refresh, Cmd/Ctrl+D downloads tab, Esc closes the
## detail pane (or clears the search), ←/→ step through the previews of the selected package.
func _unhandled_key_input(event: InputEvent) -> void:
	var e := KeyMap.read("", event)
	if e == null or not e.pressed or e.echo or not is_visible_in_tree():
		return
	var cmd := e.meta_pressed or e.ctrl_pressed
	if cmd and not e.shift_pressed and not e.alt_pressed:
		match e.keycode:
			KEY_F:
				_go_tab(0)
				_search.grab_focus()
				_search.select_all()
				accept_event()
			KEY_R:
				if _tab() == 0:
					_refresh_scope(true)
					accept_event()
			KEY_D:
				_go_tab(1 if _tab() == 0 else 0)
				accept_event()
		return
	if cmd or e.alt_pressed or _tab() != 0:
		return
	match e.keycode:
		KEY_ESCAPE:
			if not _selected.is_empty():
				_select_package({})
				accept_event()
			elif not _search.text.is_empty():
				_search_for("")
				accept_event()
		KEY_LEFT:
			if not _selected.is_empty() and (_selected.get("preview_urls", []) as Array).size() > 1:
				_step_preview(-1)
				accept_event()
		KEY_RIGHT:
			if not _selected.is_empty() and (_selected.get("preview_urls", []) as Array).size() > 1:
				_step_preview(1)
				accept_event()

# ================================================================ layout

func _build() -> void:
	_tabs = AppTabs.new()
	_tabs.add_tab("browse", tr("Browse"), "store")
	_tabs.add_tab("downloads", tr("Downloads"), "download")
	_tabs.add_tab("sources", tr("Sources"), "database")
	_tabs.add_tab("packages", tr("My packages"), "package")         # wiki stage 6: .timp packages
	_tabs.tab_selected.connect(func(_k: String) -> void: _on_tab_changed())
	_tabs.set_tab_hidden("packages", not bool(App.get_setting(DEVELOPER_MODE, false)))
	App.setting_changed.connect(_on_setting_changed)
	var header := UI.header(tr("Marketplace"), [
		UI.button(tr("Export credits …"), "file-text", _export_credits, "", tr("Save the creators and licenses of all library content as a Markdown file")),
	], tr("Find and download maps, textures, assets, characters, designs and sounds from your sources."))
	# minimum window: the subtitle gives way (ellipsis) instead of pushing the actions out of the view
	var titles := header.get_child(0) as Control
	if titles != null:
		titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		titles.size_flags_stretch_ratio = 4.0
		for c in titles.get_children():
			if c is Label:
				(c as Label).clip_text = true
				(c as Label).text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				(c as Label).tooltip_text = (c as Label).text

	# ---- left rail: categories; the browser-download watcher stays pinned below them
	_cat_list = UI.vbox([], 2)
	var chips := UI.flow([], 6)
	_sub_chips = UI.flow([], 6)
	_src_opt = UI.option([], null, func(v: Variant) -> void: _select_source(str(v)))
	_src_opt.tooltip_text = tr("Show only one source")
	var biomes: Array = [[tr("All biomes"), ""]]
	for b: String in MarketRules.BIOMES:
		biomes.append([I18n.t(str(MarketRules.BIOMES[b][0])), b])
	var biome_opt := UI.option(biomes, "", func(v: Variant) -> void:
		_biome = str(v)
		_filters_changed())
	biome_opt.tooltip_text = tr("Show only packages for this kind of landscape or place")
	for o: OptionButton in [_src_opt, biome_opt]:
		o.fit_to_longest_item = false
		o.clip_text = true
		o.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		o.custom_minimum_size.x = UI.s(150)
		chips.add_child(o)
	_src_opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var license_opt := UI.option(LICENSE_FILTERS.map(func(f: Array) -> Array: return [tr(str(f[0])), f[1]]), "", func(v: Variant) -> void:
		_license_filter = str(v)
		_filters_changed())
	license_opt.fit_to_longest_item = false
	license_opt.clip_text = true
	license_opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	license_opt.custom_minimum_size.x = UI.s(150)
	license_opt.tooltip_text = tr("Show only packages with this kind of license")
	# The license filter is part of the flow so that the row wraps in narrow windows.
	for chip in chips.get_children():
		(chip as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	chips.add_child(license_opt)
	var filter_row := chips
	_filter_row = filter_row
	_watch_toggle = MarketUi.toggle(tr("Watch downloads folder"), bool(App.get_setting("market_watch_enabled", false)), func(on: bool) -> void:
		App.set_setting("market_watch_enabled", on)
		_update_watch())
	_watch_info = UI.label("", "Small")
	_watch_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_watch_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sources_scroll := UI.scroll(UI.margin(_cat_list, 0, 0, 2))
	var watch_box := UI.section(tr("Browser downloads"), UI.vbox([
		_watch_toggle, _watch_info,
		_left(UI.button(tr("Choose inbox folder …"), "inbox", _pick_inbox, "Flat", tr("Additional folder that is checked for finished downloads"))),
	], 6))
	# The rail keeps its width (no EXPAND flag): otherwise the split shares the space 50:50.
	_rail = UI.vbox([UI.label(tr("CATEGORIES"), "Small"), sources_scroll, UI.sep(), watch_box], 8)
	_rail.size_flags_horizontal = Control.SIZE_FILL
	_rail.custom_minimum_size.x = UI.s(RAIL_W)
	var rail_scroll := _rail

	# ---- main
	_search = UI.search_box(tr("Search packages …"), func(_t: String) -> void: _search_timer.start())
	_search.tooltip_text = tr("Search (⌘F) – Esc clears the field")
	_search.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventKey and ev.pressed and ev.keycode == KEY_ESCAPE:
			if _search.text.is_empty():
				_search.release_focus()
			else:
				_search_for("")
			_search.accept_event())
	_search.text_submitted.connect(func(_t: String) -> void:
		_search_timer.stop()
		_apply_search())
	_count = UI.muted("")
	_back_btn = UI.button(tr("Galleries"), "chevron-left", func() -> void: _select_category("galleries"), "", tr("Back to the list of galleries"))
	_back_btn.visible = false
	var toolbar := UI.hbox([_back_btn, _search, _count, UI.icon_button("refresh-cw", tr("Refresh source(s) (⌘R)"), func() -> void: _refresh_scope(true))], 10)
	_notice_box = UI.vbox([], 6)
	_found_box = UI.vbox([], 6)
	# empty boxes would still cost a separation each: show them only with content
	for box: VBoxContainer in [_notice_box, _found_box]:
		box.visible = false
		box.child_order_changed.connect(func() -> void: box.visible = box.get_child_count() > 0)
	_flow = UI.flow([], CARD_GAP)
	_more = UI.button(tr("Load more"), "chevron-down", _load_more)
	_more.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_grid_box = UI.vbox([_flow, _more], 16)
	_grid_scroll = UI.scroll(UI.margin(_grid_box, 2, 2, 4))
	_grid_scroll.get_v_scroll_bar().value_changed.connect(func(_v: float) -> void: _thumb_timer.start())
	_grid_scroll.resized.connect(func() -> void:
		_layout_cards()
		_thumb_timer.start())
	_empty_holder = Control.new()
	_empty_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_empty_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_empty_holder.visible = false
	_gallery_holder = UI.vbox([], 0)
	_gallery_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_gallery_holder.visible = false
	_multi_label = UI.label("", "")
	_multi_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_multi_label.clip_text = true
	_multi_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_multi_btn = UI.primary(tr("Download (%d)") % 0, "download", _download_multi)
	var multi_row := UI.hbox([UI.icon_rect("check-check", 18, AppTheme.ACCENT), _multi_label, _multi_btn,
		UI.button(tr("Clear"), "x", _clear_multi, "Flat", tr("Clear the selection"))], 10)
	_multi_bar = UI.collapsible(UI.panel(multi_row, "Inset"), false)
	_ext_note = ExtUpdateNote.new()
	var main := UI.vbox([_ext_note, toolbar, _sub_chips, filter_row, _found_box, _notice_box, _multi_bar, _grid_scroll, _empty_holder, _gallery_holder], 10)
	main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_main = main

	# ---- detail
	_detail_body = UI.vbox([], 12)
	var detail_margin := UI.margin(_detail_body, 0)
	detail_margin.add_theme_constant_override("margin_right", UI.s(12))     # room for the scroll bar
	_detail = UI.panel(UI.scroll(detail_margin), "Card")
	_detail.custom_minimum_size.x = UI.s(DETAIL_W)
	# The pane folds open sideways when a package is selected; the left margin replaces the box
	# separation so that no gap remains while it is closed.
	var detail_wrap := UI.margin(_detail, 0)
	detail_wrap.add_theme_constant_override("margin_left", UI.s(14))
	_detail_fold = UI.collapsible(detail_wrap, false, false)

	var center := UI.hbox([main, _detail_fold], 0)
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rail_fold = UI.collapsible(rail_scroll, true, false)
	_rail_fold.size_flags_horizontal = Control.SIZE_FILL
	_browse = UI.hsplit(_rail_fold, center, 0)
	_downloads = MarketDownloadsPanel.new()
	_downloads.visible = false
	_sources_page = MarketSourcesPage.new(self)
	_sources_page.visible = false
	_sources_page.build()
	_sources_page.changed.connect(func() -> void:
		_state.clear()
		_reload_sources())
	_source_list = _sources_page.list
	_add_source_btn = _sources_page.add_btn
	_packages = PkgPage.new()
	_packages.visible = false
	var body := UI.vbox([header, _tabs, _browse, _downloads, _sources_page, _packages], 14)
	add_child(UI.full_rect(UI.margin(body, AppDesign.view_margin(20))))
	resized.connect(_update_responsive)


## Small windows: while the detail pane is open the source rail makes room for the card grid.
func _update_responsive() -> void:
	if _rail == null or _detail == null:
		return
	var show_rail := not (_detail_fold.is_expanded() and size.x < UI.s(NARROW_W))
	if show_rail != _rail_fold.is_expanded():
		_rail_fold.expanded = show_rail


static func _left(c: Control) -> Control:
	c.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return c


## Developer mode (Settings → About) shows or hides "My packages"; hiding it while open shows Browse.
func _on_setting_changed(key: String) -> void:
	if key == DEVELOPER_MODE:
		_tabs.set_tab_hidden("packages", not bool(App.get_setting(DEVELOPER_MODE, false)))
		_on_tab_changed()


func _on_tab_changed() -> void:
	_browse.visible = _tab() == 0
	_downloads.visible = _tab() == 1
	_sources_page.visible = _tab() == 2
	_packages.visible = _tab() == 3
	if _tab() == 0:
		_thumb_timer.start()


func _on_job_added_or_finished(_j: Dictionary) -> void:
	_update_tab_titles()


## Index of the current tab (TAB_KEYS order).
func _tab() -> int:
	return TAB_KEYS.find(_tabs.current_key())


func _go_tab(i: int) -> void:
	_tabs.select(TAB_KEYS[i], true)


func _update_tab_titles() -> void:
	var n: int = Downloads.active_count()
	_tabs.set_badge("downloads", str(n) if n > 0 else "")


func _on_visibility_changed() -> void:
	if is_visible_in_tree():
		_memory_timer.stop()
		_show_installed()
		if _grid_dirty:
			_refresh_grid()
		_refresh_scope(false)
		_thumb_timer.start()
		_sources_page.auto_update()
	elif _audio != null:
		_audio.stop()
		_memory_timer.start()


func _on_workspace_changed() -> void:
	_state.clear()
	_selected = {}
	_found.clear()
	_reload_sources()
	_show_detail()
	_update_found()

# ================================================================ sources rail

func _reload_sources() -> void:
	_sources = MarketSources.load_all()
	if not _sel_source.is_empty() and MarketSources.find(_sources, _sel_source).is_empty():
		_sel_source = ""
	_build_source_rows()
	_sources_page.refresh()
	_build_categories()
	_update_mode()
	_refresh_grid()
	if is_visible_in_tree():
		_refresh_scope(false)


func _galleries() -> Array:
	return _sources.filter(func(s: Dictionary) -> bool: return bool(s["enabled"]) and MarketRules.is_gallery(s))


## Left rail and the source picker; "Galleries" only exists while a gallery source is switched on.
func _build_categories() -> void:
	UI.clear(_cat_list)
	_cat_rows.clear()
	if _category == "galleries" and _galleries().is_empty():
		_category = ""
	for c: Array in [["", "Everything", "store", []]] + MarketRules.CATEGORIES:
		var key := str(c[0])
		if key == "galleries" and _galleries().is_empty():
			continue
		var name := UI.label(I18n.t(str(c[1])))
		name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		CampaignUi.ellipsis(name)
		var count := UI.label("", "Small")
		var row := UI.hbox([UI.icon_rect(str(c[2]), 17, AppTheme.MUTED), name, count], 9)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var panel := PanelContainer.new()
		panel.add_child(row)
		panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		panel.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
				_select_category(key))
		_cat_list.add_child(panel)
		_cat_rows[key] = {"panel": panel, "label": name, "count": count}
	_update_categories()


func _update_categories() -> void:
	var counts := {}
	for s in _sources:
		if not bool(s["enabled"]) or MarketRules.is_gallery(s):
			continue
		for p: Dictionary in _st(str(s["id"]))["packages"]:
			for c: String in MarketRules.categories_of(p):
				counts[c] = int(counts.get(c, 0)) + 1
	counts["galleries"] = _galleries().size()
	counts["extensions"] = ExtCatalog.entries().size()
	counts["art"] = maxi(ArtPacks.known_offers().size(), ArtPacks.installed().size())
	counts["lists"] = maxi(GenPacks.known_offers().size(), GenPacks.installed().size())
	for key: String in _cat_rows:
		var row: Dictionary = _cat_rows[key]
		var on := key == _category
		(row["panel"] as PanelContainer).add_theme_stylebox_override("panel", AppTheme.sb(Color(AppTheme.ACCENT, 0.16) if on else Color.TRANSPARENT, 6, Color.TRANSPARENT, 0, 8, 7))
		(row["label"] as Label).add_theme_color_override("font_color", AppTheme.ACCENT if on else AppTheme.TEXT)
		(row["count"] as Label).text = str(counts[key]) if int(counts.get(key, 0)) > 0 else ""
		if key in PANELS:
			var news := ExtCatalog.news().size() if key == "extensions" else ArtPacks.known_offers().filter(ArtPacks.has_update).size() if key == "art" \
				else GenPacks.known_offers().filter(GenPacks.has_update).size()
			if news > 0:
				(row["count"] as Label).text = tr("%d new") % news
				(row["count"] as Label).add_theme_color_override("font_color", AppTheme.WARNING)
			else:
				(row["count"] as Label).remove_theme_color_override("font_color")
	var items: Array = [[tr("All sources"), ""]]
	for s in _sources:
		if (bool(s["enabled"]) and not MarketRules.is_gallery(s)) or str(s["id"]) == _sel_source:
			items.append([str(s["name"]), str(s["id"])])
	UI.option_set_items(_src_opt, items, _sel_source)


## Sub-filters of the category (handouts / frames / rooms / looks …).
func _update_sub_chips() -> void:
	UI.clear(_sub_chips)
	var c := MarketRules.category(_category)
	var types: Array = c[3] if not c.is_empty() else []
	_sub_chips.visible = types.size() > 1 and not _gallery_mode()
	if not _sub_chips.visible:
		return
	for t: String in types:
		_sub_chips.add_child(UI.chip(I18n.t(str(MarketRules.TYPE_LABELS[t])), _type_filter.has(t), func(on: bool) -> void:
			if on:
				_type_filter[t] = true
			else:
				_type_filter.erase(t)
			_filters_changed()))


func _select_category(key: String) -> void:
	if key != "" and not _cat_rows.has(key):
		key = ""
	_category = key
	_sel_source = ""
	_type_filter.clear()
	_limit = PAGE_CARDS
	_clear_multi()
	_update_rows()
	_grid_scroll.scroll_vertical = 0
	_update_mode()
	_refresh_grid()
	_refresh_scope(false)


func _st(sid: String) -> Dictionary:
	if not _state.has(sid):
		var pk: Array[Dictionary] = []
		_state[sid] = {"packages": pk, "page": 0, "next": "", "has_more": false, "error": "", "loading": false, "loaded": false, "query": "", "gen": 0, "stale": false}
	return _state[sid]


func _source(sid: String) -> Dictionary:
	return MarketSources.find(_sources, sid)


func _build_source_rows() -> void:
	UI.clear(_source_list)
	_rows.clear()
	_source_list.add_child(_make_source_row({}))
	for s in _sources:
		_source_list.add_child(_make_source_row(s))
	_update_rows()


func _make_source_row(src: Dictionary) -> Control:
	var sid := str(src.get("id", ""))
	var all := src.is_empty()
	var name := UI.label(tr("All sources") if all else str(src["name"]))
	if not all:
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED       # user data
	name.clip_text = true
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var status := UI.label("", "Small")
	status.clip_text = true
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var texts := UI.vbox([name, status], 0)
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var row := UI.hbox([], 6)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var check: CheckBox = null
	if all:
		var ic := UI.icon_rect("store", 16, AppTheme.MUTED)
		ic.custom_minimum_size.x = UI.s(24)
		row.add_child(ic)
	else:
		check = MarketUi.check("", bool(src["enabled"]), func(on: bool) -> void: _set_enabled(sid, on))
		check.tooltip_text = tr("Include this source in “All sources”")
		row.add_child(check)
	row.add_child(texts)
	if not all:
		row.add_child(UI.icon_button("ellipsis", tr("Edit source …"), func() -> void: _source_menu(sid), 16))
	var panel := PanelContainer.new()
	panel.add_child(row)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if not all:
		var tip := str(src["name"])
		if not str(src.get("description", "")).is_empty():
			tip += "\n" + str(src["description"])
		panel.tooltip_text = tip
	panel.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed:
			if e.button_index == MOUSE_BUTTON_LEFT:
				_select_source(sid)          # show what this source offers
				_go_tab(0)
			elif e.button_index == MOUSE_BUTTON_RIGHT and not all:
				_source_menu(sid))
	_rows[sid] = {"panel": panel, "status": status, "check": check, "name": name}
	return panel


func _update_rows() -> void:
	for sid: String in _rows:
		_update_row(sid)


func _update_row(sid: String) -> void:
	if not _rows.has(sid):
		return
	var row: Dictionary = _rows[sid]
	var selected := sid == _sel_source
	(row["panel"] as PanelContainer).add_theme_stylebox_override("panel",
		AppTheme.sb(Color(AppTheme.ACCENT, 0.16) if selected else Color.TRANSPARENT, 6, Color.TRANSPARENT, 0, 6, 4))
	var status: Label = row["status"]
	var color := AppTheme.MUTED
	var text := ""
	var tip_text := ""
	if sid.is_empty():
		var n := 0
		for s in _sources:
			if bool(s["enabled"]):
				n += 1
		text = tr("%d of %d active") % [n, _sources.size()]
	else:
		var src := _source(sid)
		var st := _st(sid)
		(row["name"] as Label).add_theme_color_override("font_color", AppTheme.TEXT if bool(src.get("enabled", true)) else AppTheme.FAINT)
		if bool(st["loading"]):
			text = tr("loading …")
		elif _needs_key(src):
			text = tr("API key missing")
			color = AppTheme.WARNING
		elif not str(st["error"]).is_empty() and (st["packages"] as Array).is_empty():
			text = tr("Unreachable")          # the full reason: tooltip + notice above the grid
			tip_text = str(st["error"])
			color = AppTheme.DANGER
		elif bool(st["loaded"]):
			var count := (st["packages"] as Array).size()
			if str(src.get("type", "")) == "piwigo":
				text = tr("Image gallery – albums, multi-selection")
			elif str(src.get("type", "")) == "manual":
				text = tr("Bookmark") if MarketAdapters.capabilities(src)["direct_download"] == false else tr("Direct download")
			else:
				text = tr("%d%s package(s)") % [count, "+" if bool(st["has_more"]) else ""]
			if bool(st["stale"]):
				text = tr("%s · offline") % text
				color = AppTheme.WARNING
		elif _needs_key(src):
			text = tr("API key missing")
			color = AppTheme.WARNING
		else:
			text = MarketAdapters.type_label(str(src.get("type", ""))) if bool(src.get("enabled", true)) else tr("disabled")
		status.tooltip_text = tip_text if not tip_text.is_empty() else text
	status.text = text
	status.add_theme_color_override("font_color", color)


func _needs_key(src: Dictionary) -> bool:
	return bool(src.get("needs_key", false)) and MarketSources.api_key(str(src.get("id", ""))).is_empty()


func _select_source(sid: String) -> void:
	if _sel_source == sid:
		return
	_sel_source = sid
	if MarketRules.is_gallery(_source(sid)):
		_category = "galleries"
	elif _category in ["galleries"] + PANELS:
		_category = ""
	_limit = PAGE_CARDS
	_clear_multi()
	_update_rows()
	_grid_scroll.scroll_vertical = 0
	_update_mode()
	_refresh_grid()
	_refresh_scope(false)


## A Piwigo gallery source is browsed in its own panel (albums, multi-selection) instead of the
## card grid.
func _gallery_mode() -> bool:
	return not _sel_source.is_empty() and str(_source(_sel_source).get("type", "")) == "piwigo"


## Extensions, picture styles and generator lists have a panel of their own too: they are no packages of the sources.
func _ext_mode() -> bool:
	return _category in PANELS


func _update_mode() -> void:
	var on := _gallery_mode()
	var ext := _ext_mode()
	_ext_note.show_link = _category != "extensions"
	if _ext != null and str(_ext.get_meta("category")) != _category:
		_ext.queue_free()
		_ext = null
	if ext and _ext == null:
		_ext = ArtMarket.new() if _category == "art" else ListMarket.new() if _category == "lists" else ExtMarket.new()
		_ext.set_meta("category", _category)
		_ext.connect("status_changed", func(t: String) -> void:
			if _ext_mode():
				_count.text = t)
		_ext.call("set_query", _query)
		_gallery_holder.add_child(_ext)
	if on and (_gallery == null or str(_gallery.source.get("id", "")) != _sel_source):
		if _gallery != null:
			_gallery.queue_free()
		_gallery = MarketGallery.create(_source(_sel_source))
		_gallery.image_focused.connect(func(p: Dictionary) -> void: _select_package(p))
		_gallery.status_changed.connect(func(t: String) -> void:
			if _gallery_mode():
				_count.text = t)
		_gallery_holder.add_child(_gallery)
		if not _query.is_empty():
			_gallery.set_query(_query)
	elif not on and _gallery != null:
		_gallery.queue_free()
		_gallery = null
	_gallery_holder.visible = on or ext
	var tiles := _category == "galleries" and _sel_source.is_empty()
	_filter_row.visible = not on and not tiles and not ext
	_back_btn.visible = _category == "galleries" and not _sel_source.is_empty()
	_update_sub_chips()
	_update_categories()
	if on:
		_grid_scroll.visible = false
		_empty_holder.visible = false
		if not _selected.is_empty() and not bool(_selected.get("gallery", false)):
			_select_package({})
	elif ext:
		_grid_scroll.visible = false
		_empty_holder.visible = false
		_select_package({})
	elif bool(_selected.get("gallery", false)):
		_select_package({})
	_search.placeholder_text = tr("Search the whole gallery …") if on else ({"art": tr("Search picture styles …"), "lists": tr("Search list packages …")}.get(_category, tr("Search extensions …")) if ext else tr("Search packages …"))


func _set_enabled(sid: String, on: bool) -> void:
	var src := _source(sid)
	if src.is_empty():
		return
	src["enabled"] = on
	MarketSources.save_all(_sources)
	_update_rows()
	_build_categories()
	_refresh_grid()
	if on:
		_refresh_scope(false)


func _source_menu(sid: String) -> void:
	var src := _source(sid)
	if src.is_empty():
		return
	var from_repo := not str(src.get("repo", "")).is_empty()
	var items: Array = [[tr("Refresh"), "refresh-cw", func() -> void: _load(sid, true)]]
	if not from_repo:
		items.push_front([tr("Edit …"), "pencil", func() -> void: _edit_source(sid)])
		items.append([tr("Show file"), "file-text", func() -> void: UI.reveal(MarketSources.file_path(sid))])
	var home := str(src.get("homepage", ""))
	if home.is_empty() and str(src.get("url", "")).begins_with("http") and str(src.get("type", "")) in ["manual", "html_opengraph"]:
		home = str(src["url"])
	if home.begins_with("http"):
		items.append([tr("Open website"), "external-link", func() -> void: OS.shell_open(home)])
	if bool(src.get("needs_key", false)) or str(src.get("type", "")) == "github_releases":
		items.append([tr("Enter API key …"), "key", func() -> void: _ask_key(sid)])
	items.append([tr("Duplicate"), "copy", func() -> void: _duplicate_source(sid)])
	if not from_repo:                        # sources of a repository are switched off, or removed with it
		items.append(null)
		items.append([tr("Remove"), "trash-2", func() -> void: _remove_source(sid)])
	UI.context_menu(self, items)


func _add_source() -> void:
	MarketSourceDialog.open(self, MarketSources.blank("rss"), true, func(s: Dictionary, key: String) -> void:
		while not MarketSources.find(_sources, str(s["id"])).is_empty():
			s["id"] = str(s["id"]) + "-2"
		_sources.append(s)
		_after_source_saved(s, key))


func _edit_source(sid: String) -> void:
	var src := _source(sid)
	if src.is_empty():
		return
	MarketSourceDialog.open(self, src, false, func(s: Dictionary, key: String) -> void:
		var idx := _sources.find(_source(sid))
		if idx < 0:
			return
		s["id"] = sid
		_sources[idx] = s
		_after_source_saved(s, key))


func _after_source_saved(s: Dictionary, key: String) -> void:
	var sid := str(s["id"])
	MarketSources.set_api_key(sid, key)
	MarketSources.save_all(_sources)
	_state.erase(sid)
	_build_source_rows()
	_build_categories()
	_sel_source = ""
	_select_source(sid)
	_go_tab(0)
	_load(sid, true)
	App.toast(tr("Source “%s” saved.") % s["name"], "success")


func _duplicate_source(sid: String) -> void:
	var src := _source(sid)
	if src.is_empty():
		return
	var copy := src.duplicate(true)
	copy["id"] = ""
	copy["name"] = tr("%s (copy)") % str(src["name"])
	copy["builtin"] = false
	copy.erase("repo")
	copy = MarketSources.normalize(copy)
	MarketSourceDialog.open(self, copy, true, func(s: Dictionary, key: String) -> void:
		_sources.append(s)
		_after_source_saved(s, key))


func _remove_source(sid: String) -> void:
	var src := _source(sid)
	if src.is_empty():
		return
	var do_remove := func() -> void:
		_sources.erase(_source(sid))
		_state.erase(sid)
		MarketSources.set_api_key(sid, "")
		MarketSources.save_all(_sources)
		if _sel_source == sid:
			_sel_source = ""
		if str(_selected.get("source_id", "")) == sid:
			_selected = {}
			_show_detail()
		_build_source_rows()
		_build_categories()
		_refresh_grid()
	UI.confirm(self, tr("Remove source"), tr("Remove “%s” from the source list? Content you have already downloaded stays in the library.") % src["name"], do_remove, tr("Remove"))


func _ask_key(sid: String) -> void:
	var src := _source(sid)
	if src.is_empty():
		return
	var e := UI.line_edit(tr("API key"), MarketSources.api_key(sid))
	e.secret = true
	var content := UI.vbox([
		UI.paragraph(tr("The key for “%s” is stored only on this computer, not in the workspace folder.") % src["name"], "Muted"),
		e,
	], 10)
	var help := str(src.get("key_help_url", ""))
	if help.begins_with("http"):
		var b := UI.button(tr("Get a key (browser)"), "external-link", func() -> void: OS.shell_open(help), "Flat")
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		content.add_child(b)
	var save_key := func() -> void:
		MarketSources.set_api_key(sid, e.text)
		var s := _source(sid)
		if not s.is_empty() and not e.text.strip_edges().is_empty() and not bool(s["enabled"]):
			s["enabled"] = true
			MarketSources.save_all(_sources)
			_build_source_rows()
		_load(sid, true)
	UI.dialog(self, tr("API key"), UI.margin(content, 4), save_key, tr("Save"), 460)

# ================================================================ loading

func _scope() -> Array[String]:
	var out: Array[String] = []
	if not _sel_source.is_empty():
		out.append(_sel_source)
		return out
	if _category in ["galleries"] + PANELS:
		return out                           # tiles or a panel of its own, nothing to fetch
	for s in _sources:
		if bool(s["enabled"]) and not MarketRules.is_gallery(s):
			out.append(str(s["id"]))
	return out


func _server_query(src: Dictionary) -> String:
	return _query if bool(MarketAdapters.capabilities(src)["search"]) else ""


## The numbers beside "Picture styles" and "Generator lists" (asked for once in a run).
func _look_for_styles() -> void:
	var before := ArtPacks.known_offers().size() + GenPacks.known_offers().size()
	await ArtPacks.available()
	await GenPacks.available()
	if is_instance_valid(self) and is_inside_tree() and ArtPacks.known_offers().size() + GenPacks.known_offers().size() != before:
		_update_categories()


## Make sure every source in scope has its first page (for the current query).
func _refresh_scope(force: bool) -> void:
	ExtCatalog.refresh(force and _category == "extensions")
	if force and _ext != null and _ext_mode() and _category != "extensions":
		_ext.call("reload")
	elif not force:
		_look_for_styles()
	if _ext_mode():
		return
	if force:
		MarketThumbs.forget_failures()
		_thumb_timer.start()
	if _gallery_mode():
		if force and _gallery != null:
			_gallery.reload()
		return
	for sid in _scope():
		var st := _st(sid)
		var src := _source(sid)
		if force or not bool(st["loaded"]) or str(st["query"]) != _server_query(src):
			if force or not bool(st["loading"]) or str(st["query"]) != _server_query(src):
				_load(sid, force)


func _load(sid: String, force: bool = false) -> void:
	var src := _source(sid)
	if src.is_empty():
		return
	var st := _st(sid)
	st["gen"] = int(st["gen"]) + 1
	var gen := int(st["gen"])
	var q := _server_query(src)
	st["loading"] = true
	st["query"] = q
	st["error"] = ""
	_update_row(sid)
	_update_notices()
	var res: Dictionary = await MarketListing.fetch_page(src, q, 1, "", {"force": force})
	if not is_instance_valid(self) or not _state.has(sid) or int(_st(sid)["gen"]) != gen:
		return
	st["packages"] = res["packages"]
	Downloads.migrate_legacy_ids(res["packages"])
	st["page"] = 1
	st["next"] = str(res["next"])
	st["has_more"] = bool(res["has_more"])
	st["error"] = str(res["error"])
	st["stale"] = bool(res["stale"])
	st["loaded"] = true
	st["loading"] = false
	_update_row(sid)
	_refresh_grid()


func _load_next_page(sid: String) -> void:
	var src := _source(sid)
	var st := _st(sid)
	if src.is_empty() or bool(st["loading"]) or not bool(st["has_more"]):
		return
	var gen := int(st["gen"])
	st["loading"] = true
	_update_row(sid)
	_update_more()
	var res: Dictionary = await MarketListing.fetch_page(src, str(st["query"]), int(st["page"]) + 1, str(st["next"]), {})
	if not is_instance_valid(self) or not _state.has(sid) or int(_st(sid)["gen"]) != gen:
		return
	st["loading"] = false
	var known := {}
	for p: Dictionary in st["packages"]:
		known[p["id"]] = true
	var added := 0
	for p: Dictionary in res["packages"]:
		if not known.has(p["id"]):
			(st["packages"] as Array).append(p)
			added += 1
	st["page"] = int(st["page"]) + 1
	st["next"] = str(res["next"])
	st["has_more"] = bool(res["has_more"]) and added > 0
	if not str(res["error"]).is_empty():
		st["has_more"] = false
		App.toast("%s: %s" % [src["name"], res["error"]], "warning")
	_update_row(sid)
	_refresh_grid()


func _apply_search() -> void:
	var q := _search.text.strip_edges()
	if q == _query:
		return
	_query = q
	_limit = PAGE_CARDS
	if _gallery_mode() and _gallery != null:
		_gallery.set_query(q)
		return
	if _ext_mode():
		_ext.call("set_query", q)
		return
	_grid_scroll.scroll_vertical = 0
	_refresh_grid()
	_refresh_scope(false)


func _filters_changed() -> void:
	_limit = PAGE_CARDS
	_grid_scroll.scroll_vertical = 0
	_refresh_grid()


func _load_more() -> void:
	var total := _filtered().size()
	if total > _limit:
		_limit += PAGE_CARDS
		_refresh_grid()
		return
	_limit += PAGE_CARDS
	for sid in _scope():
		_load_next_page(sid)

# ================================================================ grid

func _passes(pkg: Dictionary, local_search: bool) -> bool:
	if not _type_filter.is_empty():
		var ok := false
		var types: Array = pkg.get("content_types", [])
		for t: String in _type_filter:
			ok = ok or types.has(t)
		if not ok:
			return false
	if not _category.is_empty() and _category != "galleries" and not MarketRules.categories_of(pkg).has(_category):
		return false
	if not _biome.is_empty() and not (pkg.get("biome", []) as Array).has(_biome):
		return false
	if not _license_filter.is_empty():
		var cls := MarketPkg.license_class(pkg)
		match _license_filter:
			"cc0":
				if cls != "cc0":
					return false
			"cc-free":
				if cls != "cc0" and cls != "cc":
					return false
			"cc-all":
				if not cls.begins_with("cc"):
					return false
			"open":
				if cls != "open":
					return false
			"other":
				if cls != "other" and cls != "unknown":
					return false
	if local_search and not MarketPkg.matches(pkg, _query):
		return false
	return true


## Packages of the sources in scope after filters; several sources are interleaved so that
## every source shows up on the first screen. Bookmark cards (web sites without a listing)
## follow after the first real packages instead of filling the top rows.
func _filtered() -> Array[Dictionary]:
	if _category == "galleries" and _sel_source.is_empty():
		var tiles: Array[Dictionary] = []
		for s: Dictionary in _galleries():
			var card := MarketListing.gallery_card(s)[0]
			if _query.is_empty() or MarketPkg.matches(card, _query):
				tiles.append(_gallery_tile(s, card))
		return tiles
	var lists: Array = []
	var bookmarks: Array[Dictionary] = []
	for sid in _scope():
		var src := _source(sid)
		var local := not _query.is_empty() and not bool(MarketAdapters.capabilities(src)["search"])
		var is_bookmark := str(src.get("type", "")) == "manual"
		var l: Array[Dictionary] = []
		for p: Dictionary in _st(sid)["packages"]:
			if _passes(p, local):
				if is_bookmark and MarketPkg.direct_downloads(p).is_empty():
					bookmarks.append(p)
				else:
					l.append(p)
		if not l.is_empty():
			lists.append(l)
	if lists.size() == 1 and bookmarks.is_empty():
		return lists[0]
	var out: Array[Dictionary] = []
	var i := 0
	var more := true
	while more:
		more = false
		for l: Array in lists:
			if i < l.size():
				out.append(l[i])
				more = true
		i += 1
	var at := mini(out.size(), BOOKMARKS_AFTER)
	for k in bookmarks.size():
		out.insert(at + k, bookmarks[k])
	return out


## The same dictionary for the same gallery, so that its card is kept while the grid refreshes.
var _tiles: Dictionary = {}

func _gallery_tile(s: Dictionary, card: Dictionary) -> Dictionary:
	var sid := str(s["id"])
	if not _tiles.has(sid) or str((_tiles[sid] as Dictionary)["title"]) != str(card["title"]):
		_tiles[sid] = card
	return _tiles[sid]


## Rebuild the card grid – at most once per frame (several sources can finish in the same frame; package 3).
func queue_refresh() -> void:
	if _refresh_queued:
		return
	_refresh_queued = true
	_build_grid.call_deferred()


func _refresh_grid() -> void:
	queue_refresh()


func _build_grid() -> void:
	_refresh_queued = false
	if _flow == null:
		return
	if not is_visible_in_tree():
		_grid_dirty = true
		return
	_grid_dirty = false
	if _gallery_mode() or _ext_mode():
		_update_notices()
		return
	var all := _filtered()
	# one card per package id: a second entry with the same id (two feed items with the same title) is not shown, it
	# would replace the first card in _cards and leave that one behind in the grid
	var ids: Array[String] = []
	var pkgs: Array[Dictionary] = []
	var placed := {}
	for i in mini(all.size(), _limit):
		var pid := str(all[i]["id"])
		if not placed.has(pid):
			placed[pid] = true
			ids.append(pid)
			pkgs.append(all[i])
	# cards are kept by package id (unchanged data = same card); changed ones are made anew, gone ones removed
	var old := _cards
	_cards = {}
	var removed := false
	var width := _card_width()
	for i in ids.size():
		var id := ids[i]
		var card: MarketCard = old.get(id)
		if card != null and card.pkg != pkgs[i]:
			_flow.remove_child(card)
			card.queue_free()
			card = null
		if card == null:
			card = MarketCard.create(pkgs[i])
			card.set_card_width(width)
			card.chosen.connect(_on_card_chosen)
			card.chosen_multi.connect(_on_card_multi)
			_flow.add_child(card)
		old.erase(id)
		_cards[id] = card
		if card.get_index() != i:
			_flow.move_child(card, i)
		card.set_selected(id == str(_selected.get("id", "")) or _multi.has(id))
	for id: String in old:
		removed = true
		var gone: Node = old[id]
		_flow.remove_child(gone)
		gone.queue_free()
	if removed:
		MarketThumbs.drop_stale.call_deferred()
	_shown_ids = ids
	grid_builds += 1
	var shown := ids.size()
	_count.text = (tr("%d package(s)") % shown) if shown == all.size() else (tr("%d of %d") % [shown, all.size()])
	_update_more(all.size())
	_update_notices()
	_update_empty(all.size())
	_update_categories()
	_thumb_timer.start()


## Card width (device px) so that the columns fill the available width exactly.
func _card_width() -> int:
	var avail := int(_grid_scroll.size.x) - UI.s(4) - UI.s(14)      # margins + scroll bar
	if avail <= 0:
		return UI.s(MarketCard.W)
	var gap := UI.s(CARD_GAP)
	var cols := maxi(1, int(floor(float(avail + gap) / float(UI.s(CARD_MIN_W) + gap))))
	return mini(int(floor(float(avail - gap * (cols - 1)) / float(cols))), UI.s(CARD_MAX_W))


func _layout_cards() -> void:
	var w := _card_width()
	for id: String in _cards:
		(_cards[id] as MarketCard).set_card_width(w)


func _update_more(total: int = -1) -> void:
	if total < 0:
		total = _filtered().size()
	var remote := false
	var loading := false
	for sid in _scope():
		var st := _st(sid)
		remote = remote or bool(st["has_more"])
		loading = loading or bool(st["loading"])
	_more.visible = total > _limit or remote
	_more.disabled = loading and total <= _limit
	_more.text = tr("Loading …") if _more.disabled else (tr("Load more (%d more)") % (total - _limit) if total > _limit else tr("Load more"))


func _update_empty(total: int) -> void:
	UI.clear(_empty_holder)
	var loading := false
	var scope := _scope()
	for sid in scope:
		loading = loading or bool(_st(sid)["loading"])
	var show_empty := total == 0
	_empty_holder.visible = show_empty
	_grid_scroll.visible = not show_empty
	if not show_empty:
		return
	var es: Control
	if scope.is_empty() and _category != "galleries":
		es = UI.empty_state("store", tr("No active source"), tr("Switch on a source in the Sources tab, or add your own website, feed, file or GitHub repository."), tr("Open sources"), func() -> void: _go_tab(2))
	elif loading:
		es = UI.empty_state("loader", tr("Loading …"), tr("Fetching the package list."))
	elif not _query.is_empty() or not _type_filter.is_empty() or not _license_filter.is_empty() or not _biome.is_empty():
		es = UI.empty_state("search", tr("Nothing found"), tr("No packages match your search and filters."))
	elif not _sel_source.is_empty() and _needs_key(_source(_sel_source)):
		var key_sid := _sel_source
		es = UI.empty_state("key", tr("API key missing"), tr("“%s” can only be searched with a free API key. The key is stored only locally.") % _source(key_sid)["name"], tr("Enter key …"), func() -> void: _ask_key(key_sid))
	elif not _sel_source.is_empty() and not str(_st(_sel_source)["error"]).is_empty():
		# the reason and "Try again" are in the notice above the grid
		es = UI.empty_state("triangle-alert", tr("Source unreachable"), tr("The package list could not be loaded."))
	elif not _category.is_empty() and _sel_source.is_empty():
		es = UI.empty_state(str(MarketRules.category(_category)[2]), tr("Nothing in this category yet"), tr("Your sources offer nothing for it. Add a source that does."), tr("Open sources"), func() -> void: _go_tab(2))
	else:
		es = UI.empty_state("package", tr("No packages"), tr("This source currently has no entries."))
	_empty_holder.add_child(UI.full_rect(es))


## Hints above the grid: description / errors of the selected source, missing API key.
func _update_notices() -> void:
	UI.clear(_notice_box)
	if _sel_source.is_empty():
		var failed := PackedStringArray()
		for sid in _scope():
			var st := _st(sid)
			if not str(st["error"]).is_empty() and not _needs_key(_source(sid)):
				failed.append(str(_source(sid)["name"]))
		if not failed.is_empty():
			_notice_box.add_child(_notice("triangle-alert", AppTheme.WARNING, tr("Could not be loaded: %s. See the individual source for details.") % ", ".join(failed), []))
		return
	var src := _source(_sel_source)
	if src.is_empty():
		return
	var st2 := _st(_sel_source)
	var sid2 := _sel_source
	if _needs_key(src):
		pass                               # the empty state explains it and offers the key dialog
	elif not str(st2["error"]).is_empty():
		_notice_box.add_child(_notice("triangle-alert", AppTheme.DANGER if (st2["packages"] as Array).is_empty() else AppTheme.WARNING, str(st2["error"]), [
			UI.button(tr("Try again"), "refresh-cw", func() -> void: _load(sid2, true)),
		]))
	var desc := str(src.get("description", ""))
	if not desc.is_empty():
		var caps := MarketAdapters.capabilities(src)
		if bool(caps["search"]) and _query.is_empty() and not str(src.get("default_query", "")).is_empty():
			desc = tr("%s While the search field is empty, results for “%s” are shown.") % [desc, src["default_query"]]
		_notice_box.add_child(_notice("info", AppTheme.INFO, desc, []))


func _notice(icon_name: String, color: Color, text: String, actions: Array) -> Control:
	var ic := UI.icon_rect(icon_name, 16, color)
	ic.custom_minimum_size = UI.sv(18, 18)
	ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var row := UI.hbox([ic, UI.muted(text, true)], 10)
	for a: Control in actions:
		a.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(a)
	if not actions.is_empty():
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return UI.panel(row, "Inset")


func _request_visible_thumbs() -> void:
	# Wrapping labels / flows report their new height only after they were laid out at the new
	# width; without a second pass a stale (taller) row leaves a gap above the grid.
	if _main != null:
		_main.queue_sort()
	if not is_visible_in_tree() or not _grid_scroll.is_visible_in_tree():
		return
	var view := _grid_scroll.get_global_rect().grow(UI.s(260))
	for id: String in _cards:
		var card: MarketCard = _cards[id]
		if view.intersects(card.get_global_rect()):
			card.ensure_thumb()


func _on_card_chosen(pkg: Dictionary) -> void:
	if pkg.has("open_source"):
		# the card of a gallery source: open the gallery panel
		_select_source(str(pkg["open_source"]))
		return
	_clear_multi()
	_select_package(pkg)


## ⌘/Ctrl-click toggles a package in the multi-selection, Shift-click selects the range from the
## last clicked card. Several packages download together (one browser page for Tabletop Audio).
func _on_card_multi(pkg: Dictionary, range_select: bool) -> void:
	var id := str(pkg.get("id", ""))
	if _multi.is_empty() and not _selected.is_empty() and str(_selected.get("id", "")) != id and not _selected.has("open_source"):
		_multi.append(str(_selected["id"]))          # the open package becomes part of the selection
		_multi_anchor = str(_selected["id"])
	if range_select and not _multi_anchor.is_empty() and _shown_ids.has(_multi_anchor):
		var a := _shown_ids.find(_multi_anchor)
		var b := _shown_ids.find(id)
		for i in range(mini(a, b), maxi(a, b) + 1):
			var cid := _shown_ids[i]
			var cp: Dictionary = (_cards[cid] as MarketCard).pkg if _cards.has(cid) else {}
			if not _multi.has(cid) and not cp.has("open_source"):
				_multi.append(cid)
	elif _multi.has(id):
		_multi.erase(id)
	else:
		_multi.append(id)
	_multi_anchor = id
	if not _selected.is_empty():
		_select_package({})
	_update_multi()


func _clear_multi() -> void:
	if _multi.is_empty():
		return
	_multi.clear()
	_multi_anchor = ""
	_update_multi()


func _update_multi() -> void:
	for cid: String in _cards:
		(_cards[cid] as MarketCard).set_selected(_multi.has(cid) or cid == str(_selected.get("id", "")))
	var n := _multi.size()
	_multi_bar.expanded = n > 0
	_multi_label.text = tr("%d packages selected – ⌘-click toggles, Shift-click selects a range") % n
	_multi_label.tooltip_text = _multi_label.text
	var browser := 0
	for p: Dictionary in _multi_packages():
		if Downloads.needs_browser(p):
			browser += 1
	_multi_btn.text = (tr("Download via browser (%d)") if browser == n and n > 0 else tr("Download (%d)")) % n
	_multi_btn.icon = UI.icon("globe" if browser == n and n > 0 else "download", 16)
	_multi_btn.disabled = n == 0


func _multi_packages() -> Array:
	var out: Array = []
	for id in _multi:
		if _cards.has(id):
			out.append((_cards[id] as MarketCard).pkg)
		else:
			for sid in _scope():
				for p: Dictionary in _st(sid)["packages"]:
					if str(p["id"]) == id:
						out.append(p)
	return out


func _download_multi(only: Array = []) -> void:
	var pkgs := only if not only.is_empty() else _multi_packages()
	if pkgs.is_empty():
		return
	var go := func() -> void: _confirm_terms(pkgs, func() -> void:
		var all_browser := true
		for p: Dictionary in pkgs:
			all_browser = all_browser and Downloads.needs_browser(p)
		var ids: PackedStringArray = Downloads.enqueue_packages(pkgs, true)
		if ids.is_empty():
			App.toast(tr("No download started."), "warning")
			return
		# files that were already on their way for another package: Downloads said so itself
		var fresh: int = ids.size() - int(Downloads.last_attached())
		if fresh > 0 and all_browser and Downloads.pending_opens() > 0:
			App.toast(tr("%d file(s) are opened in your browser one after another – they are imported as soon as they are in your Downloads folder.") % fresh, "info")
		elif fresh > 0 and all_browser:
			App.toast(tr("%d file(s) opened in your browser – they are imported as soon as they are in your Downloads folder.") % fresh, "info")
		elif fresh > 0:
			App.toast(tr("%d download(s) started – see the “Downloads” tab for progress.") % fresh, "info")
		_clear_multi()
		_update_tab_titles())
	var patron := patron_files(pkgs)
	if patron > 0:
		UI.confirm(self, tr("Patreon supporters only"), _patron_notice(pkgs), go, tr("Open in browser"))
	else:
		go.call()


## Number of files a download of `pkgs` (their default selection) fetches that need a supporter
## login (Patreon-only FA files).
static func patron_files(pkgs: Array) -> int:
	var n := 0
	for p: Variant in pkgs:
		if not (p is Dictionary):
			continue
		var pkg: Dictionary = p
		var sel := MarketPkg.default_selection(pkg, Downloads.installed_files(str(pkg.get("id", ""))))
		for d: Dictionary in MarketPkg.selectable_files(pkg):
			if bool(sel.get(str(d["url"]), false)) and bool(d.get("requires_login", false)):
				n += 1
	return n


func _patron_notice(pkgs: Array) -> String:
	var fa := true
	for p: Dictionary in pkgs:
		fa = fa and str(p.get("source_id", "")).begins_with("fa-")
	if pkgs.size() > 1:
		return tr("Some of the selected packs are for Forgotten Adventures patrons. Patreon will open in your browser for each file; if you are not logged in or not a member, Patreon will ask you to.") if fa else tr("Some of these files are only available to supporters. The website opens in your browser and asks you to sign in if needed.")
	return tr("This file is for Forgotten Adventures patrons. Patreon will open in your browser; if you are not logged in or not a member, Patreon will ask you to.") if fa else tr("Some of these files are only available to supporters. The website opens in your browser and asks you to sign in if needed.")


## Licence notice of sources that ask for it once (Forgotten Adventures), then `go`.
func _confirm_terms(pkgs: Array, go: Callable) -> void:
	var ok_map: Dictionary = (App.get_setting("market_license_ok", {}) as Dictionary).duplicate() if App.get_setting("market_license_ok", {}) is Dictionary else {}
	for p: Dictionary in pkgs:
		var sid := str(p.get("source_id", ""))
		if bool(p.get("license_confirm", false)) and not bool(ok_map.get(sid, false)) and not str(p.get("license_notice", "")).is_empty():
			UI.confirm(self, tr("License"), I18n.t(str(p["license_notice"])), func() -> void:
				ok_map[sid] = true
				App.set_setting("market_license_ok", ok_map)
				_confirm_terms(pkgs, go), tr("Download"))
			return
	go.call()


func _select_package(pkg: Dictionary) -> void:
	var old := str(_selected.get("id", ""))
	if _cards.has(old):
		(_cards[old] as MarketCard).set_selected(false)
	_selected = pkg
	_preview_idx = 0
	var id := str(pkg.get("id", ""))
	if _cards.has(id):
		(_cards[id] as MarketCard).set_selected(true)
	if old != id:
		_audio.stop()
	_show_detail()
	if not _found.is_empty():
		_update_found()
	_thumb_timer.start()
	var lazy := str(_source(str(pkg.get("source_id", ""))).get("type", "")) == "fa_shop" and MarketPkg.is_free(pkg)
	if not pkg.is_empty() and (not str(pkg.get("detail_url", "")).is_empty() or lazy) and not bool(pkg.get("_detailed", false)):
		_enrich(pkg)


func _on_installed_changed(pid: String) -> void:
	_installed_dirty[pid] = true
	if is_visible_in_tree() and _installed_timer.is_stopped():
		_installed_timer.start()             # hidden: _on_visibility_changed() catches up


## Shows what was installed meanwhile: badges of the cards, and in the detail pane only what changed (ticks and scroll
## position stay).
func _show_installed() -> void:
	if _installed_dirty.is_empty():
		return
	var pids := _installed_dirty
	_installed_dirty = {}
	for pid: String in pids:
		if _cards.has(pid):
			(_cards[pid] as MarketCard).refresh_installed()
	if pids.has(str(_selected.get("id", ""))) and is_instance_valid(_badges):
		_update_detail_installed()


## A download host turned out to allow only browser downloads (Cloudflare & co.): cards and the
## detail pane switch to the browser hand-off.
var _review_open := false

## A downloaded archive without rules: ask what is in which folder. Never over another view or another question – the
## Downloads tab then shows "Sort …".
func _on_review_requested(job: Dictionary) -> void:
	if job.is_empty() or str(job["state"]) != "review":
		return
	if _review_open or not is_visible_in_tree():
		App.toast(tr("“%s” is downloaded. Open Marketplace → Downloads to say what is in it.") % job["title"], "info")
		return
	var id := str(job["id"])
	var src := _source(str((job.get("package", {}) as Dictionary).get("source_id", "")))
	var keep := str(src.get("name", "")) if not src.is_empty() and str(src.get("repo", "")).is_empty() else ""
	_review_open = true
	var d := MarketUnpackDialog.open(self, str(job["title"]), Downloads.analysis(job), keep, func(rules: Array, remember: bool) -> void:
		_review_open = false
		Downloads.finish_review(id, rules, remember)
		if remember:
			_sources = MarketSources.load_all()
		_next_review.call_deferred(), func() -> void: _review_open = false)
	d.tree_exited.connect(func() -> void: _review_open = false)


func _next_review() -> void:
	for j: Dictionary in Downloads.jobs():
		if str(j["state"]) == "review":
			Downloads.request_review(str(j["id"]))
			return


func _on_browser_host_added(_host: String) -> void:
	for id: String in _cards:
		(_cards[id] as MarketCard).refresh_browser_hint()
	if not _selected.is_empty() and Downloads.needs_browser(_selected):
		_show_detail()


## Lazy extra metadata (itch.io data.json, dmc_index manifests) for the selected package.
func _enrich(pkg: Dictionary) -> void:
	var sid := str(pkg.get("source_id", ""))
	var src := _source(sid)
	if src.is_empty():
		return
	pkg["_detailed"] = true
	var fresh: Dictionary = await MarketListing.detail(src, pkg)
	if not is_instance_valid(self) or fresh == pkg:
		return
	fresh["_detailed"] = true
	if _state.has(sid):
		var list: Array = _st(sid)["packages"]
		var idx := list.find(pkg)
		if idx >= 0:
			list[idx] = fresh
	var id := str(pkg.get("id", ""))
	if _cards.has(id):
		(_cards[id] as MarketCard).pkg = fresh
	if str(_selected.get("id", "")) == id:
		_selected = fresh
		_show_detail()

# ================================================================ detail pane

func _clear_detail() -> void:
	UI.clear(_detail_body)
	_dl_checks.clear()
	_dl_files.clear()
	_file_meta.clear()
	_file_rows.clear()
	_badges = null
	_state_badge = null
	_updates_btn = null
	_rest_box = null
	_new_only_btn = null
	_dl_btn = null
	_preview_rect = null
	_preview_label = null
	_play_btn = null


func _show_detail() -> void:
	var pkg := _selected
	if not pkg.is_empty() or not _detail_fold.is_expanded():
		_clear_detail()
	if _detail_fold.is_expanded() == pkg.is_empty():
		_detail_fold.expanded = not pkg.is_empty()
	_update_responsive()
	if pkg.is_empty():
		# keep the old content while the pane folds away, drop it afterwards
		if _detail_body.get_child_count() > 0:
			get_tree().create_timer(Collapsible.DURATION + 0.05).timeout.connect(func() -> void:
				if _selected.is_empty():
					_clear_detail())
		return
	var src := _source(str(pkg.get("source_id", "")))
	var direct := MarketPkg.selectable_files(pkg)
	var page := str(pkg.get("page_url", ""))
	var pid := str(pkg.get("id", ""))

	var src_label := UI.label(str(pkg.get("source_name", "")).to_upper(), "Small")
	src_label.clip_text = true
	src_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS   # long source names (FA packs)
	src_label.tooltip_text = str(pkg.get("source_name", ""))
	src_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	src_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_body.add_child(UI.hbox([src_label, UI.icon_button("x", tr("Close"), func() -> void: _select_package({}), 16)]))

	# ---- previews
	var previews: Array = pkg.get("preview_urls", [])
	if previews.is_empty() and not str(pkg.get("thumbnail_url", "")).is_empty():
		previews = [pkg["thumbnail_url"]]
	var area := Control.new()
	area.custom_minimum_size.y = UI.s(210)
	area.clip_contents = true
	var bg := ColorRect.new()
	bg.color = AppTheme.BG
	area.add_child(UI.full_rect(bg))
	area.add_child(UI.full_rect(UI.icon_rect(MarketCard.type_icon(pkg), 48, AppTheme.FAINT)))
	_preview_rect = TextureRect.new()
	_preview_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	area.add_child(UI.full_rect(_preview_rect))
	_detail_body.add_child(area)
	if previews.size() > 1:
		_preview_label = UI.muted("")
		_detail_body.add_child(UI.hbox([
			UI.spacer(),
			UI.icon_button("chevron-left", tr("Previous image"), func() -> void: _step_preview(-1)),
			_preview_label,
			UI.icon_button("chevron-right", tr("Next image"), func() -> void: _step_preview(1)),
			UI.spacer(),
		], 6))
	_show_preview()

	# ---- title / badges
	_detail_body.add_child(UI.paragraph(str(pkg.get("title", "")), "H2"))
	var author := str(pkg.get("author", ""))
	if not author.is_empty():
		_detail_body.add_child(UI.muted(tr("by %s") % author, true))
	var badges := UI.flow([], 6)
	var price := MarketPkg.price_text(pkg)
	if not price.is_empty():
		badges.add_child(MarketCard.badge(price, AppTheme.SURFACE3, AppTheme.SUCCESS.lightened(0.25) if MarketPkg.is_free(pkg) else AppTheme.ACCENT))
	var lic_badge := MarketPkg.license_badge(pkg)
	if not lic_badge.is_empty():
		badges.add_child(MarketCard.badge(lic_badge, MarketCard.license_color(pkg)))
	if not str(pkg.get("version", "")).is_empty():
		badges.add_child(MarketCard.badge(tr("Version %s") % str(pkg["version"]), AppTheme.SURFACE3, AppTheme.MUTED))
	if pkg.has("patron_only") and bool(pkg["patron_only"]):
		badges.add_child(MarketCard.badge(tr("Patreon supporters only"), AppTheme.SURFACE3, AppTheme.WARNING.lightened(0.2), "lock"))
	_badges = badges
	_detail_body.add_child(badges)

	# ---- actions
	var actions := UI.vbox([], 6)
	var via_browser: bool = Downloads.needs_browser(pkg)
	if not direct.is_empty():
		_dl_btn = UI.primary(_browser_button_text(pkg, 1) if via_browser else tr("Download & import"), "globe" if via_browser else "download", _download_selected)
		if via_browser:
			_dl_btn.tooltip_text = tr("The files open in your browser and are imported as soon as they are in your Downloads folder")
		actions.add_child(_dl_btn)
		_updates_btn = UI.button("", "refresh-cw", _download_updates, "", tr("Download only the files that have a newer version"))
		actions.add_child(_updates_btn)
	_update_state(pkg)
	var audio_url := _audio_url(pkg)
	var row2 := UI.hbox([], 6)
	if not audio_url.is_empty() and via_browser:
		# the host refuses non-browser clients: an in-app preview would only fail
		var listen_url := MarketPkg.browser_page_for(pkg, MarketPkg.files(pkg))
		if listen_url.is_empty():
			listen_url = audio_url
		var listen := UI.button(tr("Listen in browser"), "external-link", func() -> void: _listen_in_browser(listen_url), "",
			tr("This website only allows listening in a browser."))
		listen.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row2.add_child(listen)
	elif not audio_url.is_empty():
		_play_btn = UI.button(I18n.t("Listen##sound"), "play", func() -> void: _listen(audio_url))
		_play_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row2.add_child(_play_btn)
		_update_play_button()
	if page.begins_with("http"):
		var open_btn := UI.button(tr("Open in browser"), "external-link", func() -> void: _open_in_browser(pkg))
		open_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if direct.is_empty():
			open_btn.theme_type_variation = "Primary"
		row2.add_child(open_btn)
	if row2.get_child_count() > 0:
		actions.add_child(row2)
	else:
		row2.queue_free()
	for link: Variant in pkg.get("links", []):
		if link is Dictionary and str((link as Dictionary).get("url", "")).begins_with("https://"):
			var lurl := str(link["url"])
			var lb := UI.button(str(link.get("label", "")), "external-link", func() -> void: OS.shell_open(lurl), "", lurl)
			lb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			lb.clip_text = true
			lb.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			actions.add_child(lb)
	_detail_body.add_child(actions)
	if via_browser and not direct.is_empty() and not bool(pkg.get("mixed_files", false)):
		_detail_body.add_child(_browser_notice(pkg))
	if not str(pkg.get("gallery_tag", "")).is_empty():
		_detail_body.add_child(_notice("image", AppTheme.INFO,
			tr("Individual files (Live Gallery): download single images directly. The whole pack as ZIP (Patreon, browser) is listed too."), []))
	if direct.is_empty():
		_detail_body.add_child(_notice("info", AppTheme.INFO,
			tr("No direct download. Download the package in your browser – the finished file in the downloads folder is detected and offered for import here. You can also drag files into this window."), []))

	# ---- files
	_build_files(pkg, direct)

	if not direct.is_empty() and MarketPkg.has_video(pkg):
		var hint := _video_hint()
		_detail_body.add_child(_notice("film", AppTheme.WARNING if hint[1] else AppTheme.INFO, str(hint[0]), []))

	# ---- description
	var desc := str(pkg.get("description", "")).strip_edges()
	if not desc.is_empty():
		if desc.length() > 4000:
			desc = desc.substr(0, 4000) + " …"
		var rt := RichTextLabel.new()
		rt.fit_content = true
		rt.selection_enabled = true
		rt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if str(src.get("type", "")) == "github_releases":
			rt.bbcode_enabled = true
			rt.text = Markdown.to_bbcode(desc)
		else:
			rt.bbcode_enabled = false
			rt.text = desc
		_detail_body.add_child(UI.section(tr("Description"), rt))

	# ---- tags
	var tags: Array = pkg.get("tags", [])
	if not tags.is_empty():
		var tf := UI.flow([], 4)
		for i in mini(tags.size(), 24):
			var tag := str(tags[i])
			var tb := UI.button(tag, "", _search_for.bind(tag), "Chip", tr("Search for “%s”") % tag)
			# the pane is a Card (SURFACE2), the default chip would be invisible on it
			tb.add_theme_stylebox_override("normal", AppTheme.pill(AppTheme.SURFACE3, 12, Color.TRANSPARENT, 0, 10, 2))
			tb.add_theme_stylebox_override("hover", AppTheme.pill(AppTheme.SURFACE3.lightened(0.1), 12, Color.TRANSPARENT, 0, 10, 2))
			tb.add_theme_color_override("font_hover_color", AppTheme.TEXT)
			tf.add_child(tb)
		_detail_body.add_child(UI.section(tr("Tags"), tf))
	var kinds := PackedStringArray()
	for t: Variant in pkg.get("content_types", []):
		kinds.append(I18n.t(str(MarketRules.TYPE_LABELS.get(str(t), str(t)))))
	var content := ", ".join(kinds)
	if not (pkg.get("biome", []) as Array).is_empty():
		content += " · " + MarketRules.biome_text(pkg["biome"])
	if not content.is_empty():
		_detail_body.add_child(UI.section(tr("Content"), UI.muted(content, true)))

	# ---- license
	var lic: Dictionary = pkg.get("license", {})
	var lic_box := UI.vbox([], 6)
	var lic_name := str(lic.get("name", ""))
	if lic_name.is_empty():
		lic_box.add_child(UI.muted(tr("The source does not state a license – please check the website before you share the content."), true))
	else:
		var lic_url := str(lic.get("url", ""))
		var lrow := UI.hbox([UI.label(lic_name)], 6)
		if lic_url.begins_with("http"):
			lrow.add_child(UI.icon_button("external-link", tr("Open license text"), func() -> void: OS.shell_open(lic_url), 15))
		lic_box.add_child(lrow)
		var hint := _license_hint(pkg)
		if not hint.is_empty():
			lic_box.add_child(UI.muted(hint, true))
		if not str(pkg.get("license_notice", "")).is_empty():
			lic_box.add_child(UI.muted(I18n.t(str(pkg["license_notice"])), true))
	var att := MarketPkg.attribution_text(pkg)
	var att_label := UI.paragraph(att, "Small")
	var copy_att := func() -> void:
		DisplayServer.clipboard_set(att)
		App.toast(tr("Attribution copied."), "success")
	var copy_btn := UI.icon_button("copy", tr("Copy attribution"), copy_att, 15)
	copy_btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	lic_box.add_child(UI.panel(UI.hbox([att_label, copy_btn], 6), "Inset"))
	_detail_body.add_child(UI.section(tr("License & attribution"), lic_box))

	# ---- facts
	var facts := PackedStringArray()
	if int(pkg.get("size", 0)) > 0:
		facts.append(tr("Size: %s") % Store.human_size(float(pkg["size"])))
	var updated := str(pkg.get("updated", ""))
	if not updated.is_empty():
		facts.append(tr("Updated: %s") % _short_date(updated))
	if not src.is_empty():
		facts.append(tr("Source: %s · %s") % [src["name"], MarketAdapters.type_label(str(src["type"])).get_slice(" (", 0)])
	if not facts.is_empty():
		_detail_body.add_child(UI.muted("\n".join(facts), true))


## File list of the detail pane: every file of the package with its real name, size, type and
## description; checkboxes for the directly downloadable ones (select all / none / by type),
## installed files marked, "Get the remaining files" when part of the package is installed.
func _build_files(pkg: Dictionary, direct: Array) -> void:
	var all := MarketPkg.files(pkg)
	if all.is_empty():
		return
	var pid := str(pkg.get("id", ""))
	var installed: Dictionary = Downloads.installed_files(pid)
	var d0: Dictionary = all[0]
	if all.size() == 1 and direct.size() == 1 and str(d0.get("label", "")).is_empty() and str(d0.get("description", "")).is_empty():
		# one plain file: a compact line instead of a list
		var one := str(d0.get("filename", ""))
		var size1 := int(d0.get("size", 0)) if int(d0.get("size", 0)) > 0 else int(pkg.get("size", 0))
		if size1 > 0:
			one += "  ·  " + Store.human_size(float(size1))
		if not str(d0.get("sha256", "")).is_empty():
			one += "  ·  " + tr("SHA-256 is verified")
		var l := UI.muted(one, true)
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_detail_body.add_child(l)
		_dl_files[str(d0["url"])] = d0
		return
	var direct_urls := {}
	for d: Dictionary in direct:
		direct_urls[str(d["url"])] = true
	var sel := MarketPkg.default_selection(pkg, installed)
	var jobs_by_url := {}
	for j: Dictionary in Downloads.jobs():
		jobs_by_url[str(j["url"])] = j
	var list := UI.vbox([], 8)
	if direct.size() > 1:
		var tools := UI.flow([], 6)
		tools.add_child(_file_tool(tr("All"), tr("Select all files"), func() -> void: _select_files(func(_d: Dictionary) -> bool: return true)))
		tools.add_child(_file_tool(tr("None"), tr("Select no file"), func() -> void: _select_files(func(_d: Dictionary) -> bool: return false)))
		var counts := {}
		for d: Dictionary in direct:
			var t := str(d.get("type", "other"))
			counts[t] = int(counts.get(t, 0)) + 1
		if counts.size() > 1:
			for ft: Array in MarketPkg.FILE_TYPES:
				var t: String = ft[0]
				if counts.has(t):
					tools.add_child(_file_tool("%s (%d)" % [MarketPkg.file_type_label(t), counts[t]], tr("Select only these files"),
						func() -> void: _select_files(func(d: Dictionary) -> bool: return str(d.get("type", "other")) == t)))
		_new_only_btn = _file_tool(tr("Not installed"), tr("Select the files that are not installed yet"), func() -> void:
			var inst: Dictionary = Downloads.installed_files(pid)
			_select_files(func(d: Dictionary) -> bool: return not inst.has(MarketPkg.file_key(d))))
		_new_only_btn.visible = not installed.is_empty()
		tools.add_child(_new_only_btn)
		list.add_child(tools)
	var shown := 0
	for d: Dictionary in all:
		if shown >= 200:
			list.add_child(UI.muted(tr("… and %d more files") % (all.size() - shown)))
			break
		shown += 1
		list.add_child(_file_row(d, direct_urls.has(str(d["url"])), bool(sel.get(str(d["url"]), false)), installed, jobs_by_url.get(str(d["url"]), {})))
	_rest_box = UI.vbox([], 6)                # installed state + fetch the rest later
	list.add_child(_rest_box)
	_update_rest(direct, installed)
	var title := tr("Files (%d)") % all.size()
	_detail_body.add_child(UI.fold(title, list, true))
	_update_dl_button()


## "Installed" / "Update available" badge and "Get updates (n)" of the detail pane.
func _update_state(pkg: Dictionary) -> void:
	var pid := str(pkg.get("id", ""))
	var updates: Array = Downloads.updated_files(pkg)
	if _state_badge != null:
		_badges.remove_child(_state_badge)
		_state_badge.queue_free()
		_state_badge = null
	if Downloads.is_installed(pid):
		var iv: String = Downloads.installed_version(pid)
		var update := (not iv.is_empty() and not str(pkg.get("version", "")).is_empty() and iv != str(pkg["version"])) or not updates.is_empty()
		if update and iv.is_empty():
			iv = "?"
		_state_badge = MarketCard.badge(tr("Update available (installed: %s)") % iv if update else tr("Installed"), AppTheme.WARNING.darkened(0.4) if update else AppTheme.SUCCESS.darkened(0.2), AppTheme.TEXT, "refresh-cw" if update else "check")
		_badges.add_child(_state_badge)
	_badges.visible = _badges.get_child_count() > 0
	if _updates_btn != null:
		_updates_btn.visible = not updates.is_empty()
		_updates_btn.text = tr("Get updates (%d)") % updates.size()


## "n of m files installed." while part of the package is installed.
func _update_rest(direct: Array, installed: Dictionary) -> void:
	UI.clear(_rest_box)
	var n_inst := 0
	for d: Dictionary in direct:
		if installed.has(MarketPkg.file_key(d)):
			n_inst += 1
	var missing := direct.size() - n_inst
	_rest_box.visible = n_inst > 0 and missing > 0
	if _rest_box.visible:
		_rest_box.add_child(UI.muted(tr("%d of %d files installed.") % [n_inst, direct.size()], true))
		var rest := UI.button(tr("Get the remaining %d file(s)") % missing, "download", _download_missing, "", tr("Download and import the files of this package that are not in the library yet"))
		rest.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_rest_box.add_child(rest)


## Files of the shown package were installed: their rows, the badges and the count. A file that just arrived is unticked;
## when nothing is missing any more, the usual preselection comes back.
func _update_detail_installed() -> void:
	var pkg := _selected
	_update_state(pkg)
	var installed: Dictionary = Downloads.installed_files(str(pkg.get("id", "")))
	for url: String in _file_rows:
		var row: Array = _file_rows[url]
		var d: Dictionary = row[1]
		var now := installed.has(MarketPkg.file_key(d))
		if now and not bool(row[3]):
			var box: Control = row[0]
			var head: Control = box.get_child(0)
			box.remove_child(head)
			head = _installed_head(head)
			box.add_child(head)
			box.move_child(head, 0)
		var meta: Array = _file_meta[url]
		var base := _file_info(d, bool(row[2]), installed)
		if now and (not bool(row[3]) or base != str(meta[1])) and _dl_checks.has(url):
			(_dl_checks[url] as CheckBox).set_pressed_no_signal(false)       # it, or its newer version, just arrived
		row[3] = now
		if base != str(meta[1]):
			var label: Label = meta[0]
			if label.text == str(meta[1]):
				label.text = base
			label.tooltip_text = base
			meta[1] = base
	var direct := MarketPkg.selectable_files(pkg)
	if _new_only_btn != null:
		_new_only_btn.visible = not installed.is_empty()
	if _rest_box != null:
		_update_rest(direct, installed)
	if not _dl_checks.is_empty() and direct.all(func(d: Dictionary) -> bool: return installed.has(MarketPkg.file_key(d))) \
			and _dl_checks.values().all(func(c: CheckBox) -> bool: return not c.button_pressed):
		var sel := MarketPkg.default_selection(pkg, installed)
		for url: String in _dl_checks:
			(_dl_checks[url] as CheckBox).set_pressed_no_signal(bool(sel.get(url, false)))
	_update_dl_button()


func _installed_head(head: Control) -> Control:
	return UI.hbox([head, MarketCard.badge(tr("Installed"), AppTheme.SUCCESS.darkened(0.2), AppTheme.TEXT, "check")], 6)


func _file_tool(text: String, tip: String, cb: Callable) -> Button:
	var b := UI.button(text, "", cb, "Chip", tip)
	b.add_theme_stylebox_override("normal", AppTheme.pill(AppTheme.SURFACE3, 12, Color.TRANSPARENT, 0, 10, 2))
	b.add_theme_stylebox_override("hover", AppTheme.pill(AppTheme.SURFACE3.lightened(0.1), 12, Color.TRANSPARENT, 0, 10, 2))
	b.add_theme_color_override("font_hover_color", AppTheme.TEXT)
	return b


func _file_row(d: Dictionary, direct: bool, selected: bool, installed: Dictionary, job: Dictionary = {}) -> Control:
	var url := str(d["url"])
	var name := MarketPkg.file_name(d)
	var head: Control
	if direct:
		var cb := MarketUi.check(name, selected, func(_on: bool) -> void: _update_dl_button())
		cb.clip_text = true
		cb.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		cb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED       # file name
		cb.tooltip_text = url
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_dl_checks[url] = cb
		_dl_files[url] = d
		head = cb
		if bool(d.get("requires_login", false)):
			var lk := UI.icon_rect("lock", 14, AppTheme.WARNING)
			lk.tooltip_text = tr("Patreon supporters only")
			lk.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			head = UI.hbox([cb, lk], 4)
	else:
		var nl := UI.label(name)
		nl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		nl.clip_text = true
		nl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var ic := UI.icon_rect("lock", 14, AppTheme.MUTED)
		ic.tooltip_text = tr("Only available through the website (sign-in / purchase)")
		head = UI.hbox([ic, nl], 6)
	var is_inst := installed.has(MarketPkg.file_key(d))
	if is_inst:
		head = _installed_head(head)
	var base := _file_info(d, direct, installed)
	var meta := UI.label(base, "Small")
	meta.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	meta.add_theme_color_override("font_color", AppTheme.MUTED)
	meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	meta.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	meta.tooltip_text = base
	_file_meta[url] = [meta, base]
	var under := UI.vbox([meta], 2)
	var desc := str(d.get("description", "")).strip_edges()
	if not desc.is_empty():
		var dl := UI.label(desc if desc.length() <= 220 else desc.substr(0, 219) + "…", "Small")
		dl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		dl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		under.add_child(dl)
	var indent := UI.margin(under, 0)
	indent.add_theme_constant_override("margin_left", UI.s(28))
	if not job.is_empty():
		_show_file_job(job)
	var row := UI.vbox([head, indent], 2)
	_file_rows[url] = [row, d, direct, is_inst]
	return row


## "name · type · size · version …" below a file's name.
func _file_info(d: Dictionary, direct: bool, installed: Dictionary) -> String:
	var parts := PackedStringArray()
	# a placeholder name (Patreon names its files itself) is not shown
	if MarketPkg.file_name(d) != str(d.get("filename", "")) and not bool(d.get("name_unknown", false)):
		parts.append(str(d.get("filename", "")))
	parts.append(MarketPkg.file_type_label(str(d.get("type", "other"))))
	if int(d.get("size", 0)) > 0:
		parts.append(Store.human_size(float(d["size"])))
	if not str(d.get("version", "")).is_empty() and not MarketPkg.file_name(d).contains(str(d["version"])):
		parts.append("v" + str(d["version"]))
	var old_v: String = Downloads.file_update_in(installed, d)
	if not old_v.is_empty():
		parts.append(tr("Update available: v%s (installed v%s)") % [str(d.get("version", "?")), old_v])
	if not direct:
		parts.append(tr("browser only"))
	elif Downloads.file_needs_browser(_selected, d):
		parts.append(tr("via browser"))
	elif not MarketPkg.importable(str(d.get("filename", ""))):
		parts.append(tr("stays in the downloads folder"))
	return " · ".join(parts)


func _on_job_updated(job: Dictionary) -> void:
	if _selected.is_empty() or not _file_meta.has(str(job.get("url", ""))):
		return
	_show_file_job(job)


## Live job state next to a file of the detail pane ("Downloading · 3 MB of 9 MB").
func _show_file_job(job: Dictionary) -> void:
	var entry: Array = _file_meta.get(str(job["url"]), [])
	if entry.is_empty() or not is_instance_valid(entry[0]):
		return
	var meta: Label = entry[0]
	var st := str(job.get("state", ""))
	if st == "done" or st == "canceled":
		meta.text = str(entry[1])
		meta.add_theme_color_override("font_color", AppTheme.MUTED)
		return
	meta.text = MarketDownloadsPanel.status_text(job)
	meta.add_theme_color_override("font_color", AppTheme.DANGER if st == "failed" else AppTheme.ACCENT)


func _select_files(pred: Callable) -> void:
	for url: String in _dl_checks:
		(_dl_checks[url] as CheckBox).set_pressed_no_signal(bool(pred.call(_dl_files.get(url, {}))))
	_update_dl_button()


## Download button text follows the selection ("Download & import (3 files)").
func _update_dl_button() -> void:
	if _dl_btn == null or not is_instance_valid(_dl_btn) or _dl_checks.is_empty():
		return
	var n := 0
	for url: String in _dl_checks:
		if (_dl_checks[url] as CheckBox).button_pressed:
			n += 1
	var nb := 0
	for url: String in _dl_checks:
		if (_dl_checks[url] as CheckBox).button_pressed and Downloads.file_needs_browser(_selected, _dl_files.get(url, {})):
			nb += 1
	if nb > 0 and nb == n:
		_dl_btn.text = _browser_button_text(_selected, n)
		_dl_btn.icon = UI.icon("globe", 16)
	elif nb > 0:
		_dl_btn.text = tr("Download (%d files, %d via browser)") % [n, nb]
		_dl_btn.icon = UI.icon("download", 16)
	else:
		_dl_btn.icon = UI.icon("download", 16)
		_dl_btn.text = tr("Download & import (%d files)") % n if n != 1 else tr("Download & import (1 file)")
	_dl_btn.disabled = n == 0


## "Save on tabletopaudio.com (3 files)" for sources with a page hand-off, else "Download via browser".
func _browser_button_text(pkg: Dictionary, n: int) -> String:
	if not str(pkg.get("browser_page_url", "")).is_empty():
		var host := MarketDlProto.host_of(str(pkg.get("browser_page_url", ""))).trim_prefix("www.")
		return tr("Save on %s") % host if n == 1 else tr("Save on %s (%d files)") % [host, n]
	return tr("Download via browser (%d files)") % n if n != 1 else tr("Download via browser (1 file)")


## Why the browser is needed: the source's own instruction (Tabletop Audio: click "Save"), an
## animated "Why?" fold with the background and – when the source names one – a button that
## writes to the website owner (the user sends the mail himself).
func _browser_notice(pkg: Dictionary) -> Control:
	var hint := str(pkg.get("browser_hint", ""))
	var text := I18n.t(hint) if not hint.is_empty() else tr("This website only allows downloads in a browser. The file opens there and is imported automatically (with creator and license) as soon as it is in your Downloads folder.")
	var any_patron := false
	for d: Dictionary in MarketPkg.selectable_files(pkg):
		if bool(d.get("requires_login", false)):
			any_patron = true
	if bool(pkg.get("no_probe", false)):
		text = tr("The files are hosted on Patreon: they open in your browser and are imported automatically as soon as they are in your Downloads folder.")
		if any_patron:
			text += " " + tr("Files with a lock are for Patreon supporters only – Patreon asks you to sign in.")
	var note := str(pkg.get("browser_note", ""))
	if note.is_empty():
		return _notice("globe", AppTheme.INFO, text, [])
	var why := UI.vbox([UI.muted(I18n.t(note), true)], 6)
	var mail := str(pkg.get("contact_email", ""))
	if not mail.is_empty():
		var mb := UI.button(tr("Write to the website owner …"), "send", func() -> void: OS.shell_open(owner_mail_link(mail, str(pkg.get("source_name", "")))), "",
			tr("Opens your mail program with a prepared message – nothing is sent automatically"))
		mb.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		why.add_child(mb)
	var ic := UI.icon_rect("globe", 16, AppTheme.INFO)
	ic.custom_minimum_size = UI.sv(18, 18)
	ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var body := UI.vbox([UI.muted(text, true), UI.fold(tr("Why?"), why, false)], 4)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.panel(UI.hbox([ic, body], 10), "Inset")


## mailto: link with a prepared, polite request to allow-list the app (English: the owner's language).
static func owner_mail_link(email: String, site: String) -> String:
	var subject := "%s downloads blocked for a DM desktop tool" % (site if not site.is_empty() else "Your")          # i18n-ok
	var body := "Hi,\n\nI run in-person games with a small desktop tool (Table Imp) that lists your tracks and, until recently, downloaded the file a user picked, with attribution, never re-hosting or modifying files. Since December 2026 your file host answers it with \"Sorry, you have been blocked\". The tool identifies itself honestly as \"%s\", downloads only on a user's click and makes at most 2 parallel requests.\n\nWould you be OK with allow-listing that User-Agent, or is there a download URL you would prefer apps to use? If not, no problem - we keep sending users to your site's Save button.\n\nThanks for the great work!" % MarketDlProto.USER_AGENT          # i18n-ok
	return "mailto:%s?subject=%s&body=%s" % [email, subject.uri_encode(), body.uri_encode()]


## Fetch the files of the selected package that are not installed yet.
func _download_missing() -> void:
	var inst: Dictionary = Downloads.installed_files(str(_selected.get("id", "")))
	_select_files(func(d: Dictionary) -> bool: return not inst.has(MarketPkg.file_key(d)))
	_download_selected()


## [text, is_warning] for packages that contain a video (animated map). Video maps are
## converted with ffmpeg while importing (video/video_tools.gd).
static func _video_hint() -> Array:
	var text := I18n.t("Animated map (video): it is converted for playback during import and then appears in the library as a “video map”.")
	var path := "res://video/video_tools.gd"
	if ResourceLoader.exists(path):
		var tools: Variant = load(path)
		if tools is GDScript and (tools as GDScript).has_method("has_ffmpeg") and not bool((tools as GDScript).call("has_ffmpeg")):
			var why := str((tools as GDScript).call("install_hint")) if (tools as GDScript).has_method("install_hint") else I18n.t("ffmpeg was not found.")
			return [I18n.t("Animated map (video). %s") % why, true]
	return [text, false]


static func _short_date(value: String) -> String:
	var v := value.strip_edges()
	if v.length() >= 10 and v[4] == "-" and v[7] == "-":
		if I18n.language == "de":
			return "%s.%s.%s" % [v.substr(8, 2), v.substr(5, 2), v.substr(0, 4)]
		return v.substr(0, 10)
	var unix := MarketDlProto.parse_http_date(v)
	if unix > 0:
		var d := Time.get_datetime_dict_from_unix_time(unix)
		if I18n.language == "de":
			return "%02d.%02d.%d" % [d["day"], d["month"], d["year"]]
		return "%d-%02d-%02d" % [d["year"], d["month"], d["day"]]
	return v


static func _license_hint(pkg: Dictionary) -> String:
	var spdx := str((pkg.get("license", {}) as Dictionary).get("spdx", "")).to_upper()
	if spdx.begins_with("CC0"):
		return I18n.t("Public domain: free to use, no attribution required.")
	if not spdx.begins_with("CC-"):
		return ""
	var parts := PackedStringArray([I18n.t("Attribution required")])
	if spdx.find("-NC") >= 0:
		parts.append(I18n.t("non-commercial use only"))
	if spdx.find("-ND") >= 0:
		parts.append(I18n.t("use unmodified only"))
	if spdx.find("-SA") >= 0:
		parts.append(I18n.t("share under the same terms"))
	return ", ".join(parts) + "."


func _audio_url(pkg: Dictionary) -> String:
	var u := str(pkg.get("audio_preview_url", ""))
	if u.is_empty():
		for d: Dictionary in MarketPkg.direct_downloads(pkg):
			if str(d.get("filename", "")).get_extension().to_lower() in ["mp3", "ogg", "wav"]:
				u = str(d["url"])
				break
	return u if MarketAudioPreview.can_play(u) else ""


## In-app preview, or the browser when the host refused the app (bot / hotlink protection).
func _listen(audio_url: String) -> void:
	if Downloads.is_browser_only_url(audio_url):
		_listen_in_browser(audio_url)
	else:
		_audio.toggle(audio_url)


func _listen_in_browser(audio_url: String) -> void:
	if audio_url.begins_with("https://") or audio_url.begins_with("http://"):
		OS.shell_open(audio_url)


func _update_play_button() -> void:
	if _play_btn == null or not is_instance_valid(_play_btn):
		return
	var u := _audio_url(_selected)
	if _audio.state == "error" and _audio.url == u and _audio.browser_only:
		# a probe of the preview was refused: offer the website instead of a broken player
		_audio.stop()
		_play_btn.text = tr("Listen in browser")
		_play_btn.icon = UI.icon("external-link", 16)
		_play_btn.tooltip_text = tr("This website only allows listening in a browser.")
		App.toast(tr("This website only allows listening in a browser – “Listen in browser” opens the track there."), "info")
		return
	if Downloads.is_browser_only_url(u):
		_play_btn.text = tr("Listen in browser")
		_play_btn.icon = UI.icon("external-link", 16)
		return
	if _audio.url == u and _audio.state == "loading":
		_play_btn.text = tr("Loading … %d %%") % int(_audio.fraction * 100.0) if _audio.fraction >= 0.0 else tr("Loading …")
		_play_btn.icon = UI.icon("circle-stop", 16)
	elif _audio.url == u and _audio.state == "playing":
		_play_btn.text = tr("Stop")
		_play_btn.icon = UI.icon("circle-stop", 16)
	else:
		_play_btn.text = I18n.t("Listen##sound")
		_play_btn.icon = UI.icon("play", 16)
		if _audio.state == "error" and _audio.url == u and not _audio.error.is_empty():
			App.toast(tr("Preview: %s") % _audio.error, "warning")
			_audio.stop()


func _step_preview(dir: int) -> void:
	var previews: Array = _selected.get("preview_urls", [])
	if previews.is_empty():
		return
	_preview_idx = posmod(_preview_idx + dir, previews.size())
	_show_preview()


func _show_preview() -> void:
	var previews: Array = _selected.get("preview_urls", [])
	if previews.is_empty() and not str(_selected.get("thumbnail_url", "")).is_empty():
		previews = [_selected["thumbnail_url"]]
	if _preview_rect == null or previews.is_empty():
		return
	_preview_idx = clampi(_preview_idx, 0, previews.size() - 1)
	if _preview_label != null:
		_preview_label.text = "%d / %d" % [_preview_idx + 1, previews.size()]
	var url := str(previews[_preview_idx])
	var rect := _preview_rect
	# show the card thumbnail right away while the preview loads
	var quick: Texture2D = MarketThumbs.cached(url)
	if quick == null:
		quick = MarketThumbs.cached(str(_selected.get("thumbnail_url", "")))
	if quick == null and _cards.has(str(_selected.get("id", ""))):
		quick = (_cards[str(_selected["id"])] as MarketCard).thumb()
	rect.texture = quick
	MarketThumbs.request(url, _on_preview_tex.bind(rect, previews, url))     # method: dropped when the view is freed


func _on_preview_tex(tex: Texture2D, rect: Variant, previews: Array, url: String) -> void:
	if tex != null and is_instance_valid(rect) and rect == _preview_rect and _preview_idx < previews.size() and str(previews[_preview_idx]) == url:
		(rect as TextureRect).texture = tex

# ================================================================ actions

func _download_selected() -> void:
	var pkg := _selected
	if pkg.is_empty():
		return
	if bool(pkg.get("gallery", false)) and _gallery != null:
		_gallery.download_images([pkg])          # gallery image: into its album's collection
		return
	var only: Array = []
	if not _dl_checks.is_empty():
		for url: String in _dl_checks:
			if (_dl_checks[url] as CheckBox).button_pressed:
				only.append(url)
		if only.is_empty():
			App.toast(tr("Please select at least one file."), "warning")
			return
	var patron := false
	for d: Dictionary in MarketPkg.selectable_files(pkg):
		if (only.is_empty() or only.has(d["url"])) and bool(d.get("requires_login", false)):
			patron = true
	var go := func() -> void: _confirm_terms([pkg], func() -> void: _enqueue_selected(pkg, only))
	if patron:
		UI.confirm(self, tr("Patreon supporters only"), _patron_notice([pkg]), go, tr("Open in browser"))
	else:
		go.call()


## Download only the files of the selected package that have a newer version.
func _download_updates() -> void:
	var upd: Array = Downloads.updated_files(_selected)
	_select_files(func(d: Dictionary) -> bool:
		for u: Dictionary in upd:
			if str(u["url"]) == str(d.get("url", "")):
				return true
		return false)
	_download_selected()


func _enqueue_selected(pkg: Dictionary, only: Array) -> void:
	var via_browser: bool = Downloads.needs_browser(pkg)
	var ids: PackedStringArray = Downloads.enqueue_package(pkg, only, true)
	if ids.is_empty():
		App.toast(tr("No download started."), "warning")
		return
	# files already on their way for another package were reported by Downloads itself
	var fresh: int = ids.size() - int(Downloads.last_attached())
	if fresh <= 0:
		pass
	elif via_browser and Downloads.pending_opens() > 0:
		App.toast(tr("%d file(s) are opened in your browser one after another – they are imported as soon as they are in your Downloads folder.") % fresh, "info")
	elif via_browser:
		App.toast(tr("%d file(s) opened in your browser – they are imported as soon as they are in your Downloads folder.") % fresh, "info")
	else:
		App.toast(tr("%d download(s) started – see the “Downloads” tab for progress.") % fresh, "info")
	_update_tab_titles()


func _open_in_browser(pkg: Dictionary) -> void:
	var page := str(pkg.get("page_url", ""))
	if not page.begins_with("http"):
		return
	OS.shell_open(page)
	if MarketPkg.direct_downloads(pkg).is_empty():
		# login / paywall fallback: watch the download folders for a while and remember the package
		_watch_pkg = pkg
		_watch_until = Time.get_ticks_msec() + WATCH_GRACE_MS
		_update_watch()
		App.toast(tr("Download the package in your browser – the finished file will be offered for import here."), "info")


func _import_files(files: PackedStringArray, pkg: Dictionary) -> void:
	var opts := {}
	if not pkg.is_empty():
		opts["source"] = MarketPkg.provenance(pkg, "")
	Library.import_paths(files, opts)
	if not pkg.is_empty():
		Downloads.mark_installed(pkg, Array(files))
	App.toast(tr("Importing %d file(s) into the library …") % files.size(), "info")


func _export_credits() -> void:
	UI.pick_file(self, export_credits_to, "save", ["*.md;Markdown"], tr("Export credits"), tr("Credits") + ".md")


## Writes the credits file (license + attribution of all library items). Returns the number of
## credited works, 0 when the library has none yet (file still written), -1 on write errors.
func export_credits_to(path: String) -> int:
	var p := path if not path.get_extension().is_empty() else path + ".md"
	var n := MarketCredits.export_to(p)
	if n < 0:
		App.toast(tr("The credits file could not be written."), "error")
	elif n == 0:
		App.toast(tr("File written – the library does not contain any content with credits yet."), "info")
	else:
		App.toast(tr("Credits for %d work(s) exported.") % n, "success")
	return n


func _search_for(text: String) -> void:
	_search.text = text
	_search_timer.stop()
	_apply_search()

# ================================================================ watched folders

func watch_dirs() -> PackedStringArray:
	var out := PackedStringArray()
	var dl := MarketFolderWatch.default_downloads_dir()
	if not dl.is_empty() and DirAccess.dir_exists_absolute(dl):
		out.append(dl)
	var inbox := str(App.get_setting("market_inbox_dir", ""))
	if not inbox.is_empty() and DirAccess.dir_exists_absolute(inbox) and not out.has(inbox):
		out.append(inbox)
	return out


func _watch_active() -> bool:
	return bool(App.get_setting("market_watch_enabled", false)) or Time.get_ticks_msec() < _watch_until


func _update_watch() -> void:
	var active := _watch_active()
	if active:
		var dirs := watch_dirs()
		for d in _watchers.keys():
			if not dirs.has(d):
				_watchers.erase(d)
		for d in dirs:
			if not _watchers.has(d):
				var w := MarketFolderWatch.new()
				w.begin(MarketFolderWatch.list_dir(d))
				_watchers[d] = w
		if _watch_timer.is_stopped():
			_watch_timer.start()
	else:
		_watchers.clear()
		_watch_timer.stop()
	var inbox := str(App.get_setting("market_inbox_dir", ""))
	var t := tr("Detects finished browser downloads in “Downloads” and offers to import them.")
	if not inbox.is_empty():
		t = tr("Detects finished browser downloads in “Downloads” and “%s” and offers to import them.") % inbox.get_file()
	if active and not bool(App.get_setting("market_watch_enabled", false)):
		t = tr("Temporarily active (after “Open in browser”). %s") % t
	_watch_info.text = t


func _pick_inbox() -> void:
	var chosen := func(dir: String) -> void:
		App.set_setting("market_inbox_dir", dir)
		_update_watch()
		App.toast(tr("Inbox folder: %s") % dir, "success")
	UI.pick_file(self, chosen, "dir", [], tr("Choose inbox folder"))


var _listing := false                  # a worker reads the watched folders

## The timer's poll: the folders are listed on a worker (see Downloads._browser_poll_soon).
func _watch_poll_soon() -> void:
	if not _watch_active():
		_update_watch()
		return
	if _listing or _watchers.is_empty():
		return
	_listing = true
	var listed: Dictionary = await MarketFolderWatch.list_dirs(_watchers.keys())
	if is_instance_valid(self):
		_listing = false
		_watch_poll(listed)


## listed: folder -> names (missing ones are listed here).
func _watch_poll(listed: Dictionary = {}) -> void:
	if not _watch_active():
		_update_watch()
		return
	var added := false
	for dir: String in _watchers:
		var w: MarketFolderWatch = _watchers[dir]
		var ready := w.update(listed[dir] if listed.has(dir) else MarketFolderWatch.list_dir(dir), func(n: String) -> int: return MarketFolderWatch.file_size(dir.path_join(n)))
		for n in ready:
			if Downloads.waits_for(n) or Downloads.took_browser_file(dir.path_join(n)):
				continue                 # a browser-only download picks it up itself
			_found.append({"path": dir.path_join(n), "pkg": _watch_pkg})
			added = true
			var msg := tr("New download detected: %s.") % n
			if not _watch_pkg.is_empty():
				msg = tr("New download detected: %s – matches “%s”.") % [n, _watch_pkg.get("title", "")]
			if not is_visible_in_tree():
				msg = tr("%s Import it in the marketplace.") % msg
			App.toast(msg, "info")
	if added:
		_update_found()


## Banner listing finished browser downloads with import actions. Two lines per file (name,
## then wrapping actions) so that long titles never push the page wider than the window.
## A browser download that could belong to several waiting downloads (names unknown in advance):
## the banner asks which one.
func _on_browser_file_ambiguous(path: String, job_ids: PackedStringArray) -> void:
	for e: Dictionary in _found:
		if str(e["path"]) == path:
			e["jobs"] = job_ids
			_update_found()
			return
	_found.append({"path": path, "pkg": {}, "jobs": job_ids})
	App.toast(tr("New download detected: %s – which package does it belong to?") % path.get_file(), "info")
	_update_found()


func _update_found() -> void:
	UI.clear(_found_box)
	for entry: Dictionary in _found:
		var path := str(entry["path"])
		var pkg: Dictionary = entry["pkg"]
		var jobs: PackedStringArray = entry.get("jobs", PackedStringArray())
		var size := MarketFolderWatch.file_size(path)
		var label := UI.label(path.get_file())
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.tooltip_text = path
		var info := UI.muted(tr("New download · %s") % Store.human_size(float(maxi(size, 0))))
		var close := UI.icon_button("x", tr("Ignore (the file stays in the folder)"), func() -> void:
			_found.erase(entry)
			_update_found(), 16)
		var head := UI.hbox([UI.icon_rect("inbox", 18, AppTheme.ACCENT), label, info, close], 10)
		var actions := UI.flow([], 8)
		if not jobs.is_empty():
			for jid in jobs:
				var job: Dictionary = Downloads.get_job(jid)
				if job.is_empty() or job["state"] != "browser":
					continue
				var jt := str(job.get("label", "")) if not str(job.get("label", "")).is_empty() else str(job.get("title", ""))
				var jb := UI.primary(tr("It is “%s”") % (jt if jt.length() <= 34 else jt.substr(0, 33) + "…"), "link", func() -> void:
					_found.erase(entry)
					_update_found()
					Downloads.assign_browser_file(jid, path))
				jb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				actions.add_child(jb)
			actions.add_child(UI.button(tr("Import without attribution"), "", func() -> void: _import_found(entry, {})))
		elif not pkg.is_empty():
			actions.add_child(UI.primary(tr("Import for “%s”") % _short_title(pkg), "download", func() -> void: _import_found(entry, pkg)))
			actions.add_child(UI.button(tr("Import without attribution"), "", func() -> void: _import_found(entry, {})))
		else:
			actions.add_child(UI.primary(tr("Import"), "download", func() -> void: _import_found(entry, {})))
			if not _selected.is_empty():
				var sel := _selected
				actions.add_child(UI.button(tr("Import for “%s”") % _short_title(sel), "link", func() -> void: _import_found(entry, sel), "", tr("Record the creator and license of the selected package on the imported files")))
		_found_box.add_child(UI.panel(UI.vbox([head, actions], 8), "Inset"))


static func _short_title(pkg: Dictionary) -> String:
	var t := str(pkg.get("title", ""))
	return t if t.length() <= 26 else t.substr(0, 25).strip_edges() + "…"


func _import_found(entry: Dictionary, pkg: Dictionary) -> void:
	_found.erase(entry)
	_update_found()
	var path := str(entry["path"])
	if not FileAccess.file_exists(path):
		App.toast(tr("File no longer exists: %s") % path.get_file(), "warning")
		return
	_import_files(PackedStringArray([path]), pkg)
