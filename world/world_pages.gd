class_name WorldPages
extends RefCounted
## The pages of the world window (WorldSettings), except the maps and the templates. Every change is saved at once.


static func make(key: String) -> Page:
	match key:
		"general": return General.new()
		"look": return Look.new()
		"campaigns": return Camps.new()
		"regions": return Regions.new()
		"calendar": return Calendar.new()
		"currency": return Currency.new()
		"compendium": return Comp.new()
		"extensions": return Exts.new()
		"sync": return Sync.new()
	var lore := WorldLorePages.make(key)
	if lore != null:
		return lore
	var more := WorldMorePages.make(key)
	return more if more != null else Package.new()


## Everything in it can be read but not changed (a protected world).
static func freeze(node: Node) -> void:
	for c: Node in node.get_children():
		if c is BaseButton:
			(c as BaseButton).disabled = true
		elif c is LineEdit:
			(c as LineEdit).editable = false
		elif c is TextEdit:
			(c as TextEdit).editable = false
		elif c is SpinBox:
			(c as SpinBox).editable = false
		elif c is Slider:
			(c as Slider).editable = false
		freeze(c)


static func _value(text: String) -> Label:
	var l := UI.muted(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l


class Page:
	extends VBoxContainer
	var view: WorldSettings
	var wid := ""
	var locked := false                  # the world is protected: read only
	var keeps := false                   # not built anew when the world changes: it holds a panel that follows by itself

	func _init() -> void:
		add_theme_constant_override("separation", UI.s(26))
		size_flags_horizontal = Control.SIZE_EXPAND_FILL

	func show_world(p_wid: String) -> void:
		leave()
		wid = p_wid
		rebuild()

	func rebuild() -> void:
		for c: Node in get_children():
			if not c is Timer:
				remove_child(c)
				c.queue_free()
		if not Wiki.get_world(wid).is_empty():
			AppDesign.plainly(build)
			if locked:
				WorldPages.freeze(self)
				var note := SettingsKit.panel("", UI.hbox([UI.icon_rect("lock", 18, AppTheme.ACCENT), UI.expand(UI.muted(tr("This world is protected. Nothing can be changed here."), true), true, false),
					UI.button(tr("Unlock"), "lock-open", func() -> void: WorldPrefs.put(wid, "guard", {"locked": false}))], 10))
				note.name = "LockedNote"
				add_child(note)
				move_child(note, 0)

	## The page gets another world or is closed: save what is still being typed.
	func leave() -> void:
		pass

	func build() -> void:
		pass

	func add(title: String, rows: Array, help: String = "") -> VBoxContainer:
		var s := SettingsKit.section(title, rows, help)
		add_child(s)
		return s

	## A named row, for links and tests.
	static func named(row: Control, name_: String) -> Control:
		row.name = name_
		return row

# ================================================================ world

class General:
	extends Page
	var _desc: MarkdownEditor
	var _timer: Timer

	func _init() -> void:
		super()
		_timer = Timer.new()
		_timer.one_shot = true
		_timer.wait_time = 0.6
		_timer.timeout.connect(leave)
		add_child(_timer)

	func build() -> void:
		var w := Wiki.get_world(wid)
		var name := UI.line_edit(tr("Name of the world"), str(w["name"]))
		name.name = "NameEdit"
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		name.custom_minimum_size.x = UI.s(300)
		var id := wid
		var apply := func() -> void:
			var n := name.text.strip_edges()
			if not n.is_empty() and n != str(Wiki.get_world(id).get("name", "")):
				Wiki.rename_world(id, n)
		name.text_submitted.connect(func(_t: String) -> void: apply.call())
		name.focus_exited.connect(apply)
		_desc = MarkdownEditor.new()
		_desc.custom_minimum_size.y = UI.s(240)
		_desc.text = str(w.get("description", ""))
		_desc.text_changed.connect(func(_t: String) -> void: _timer.start())
		add("", [named(SettingsKit.row(tr("Name"), tr("Also the name of its folder in the notes."), name), "NameRow"),
			named(SettingsKit.wide(tr("Description"), tr("What the world is about – for you, not for the players."), _desc), "DescriptionRow")])
		var pages := UI.button(tr("Open the wiki"), "book-open", func() -> void:
			WorldContext.set_world(wid)
			App.navigate("wiki", {}))
		var del := UI.button(tr("Delete world …"), "trash-2", func() -> void: WorldOps.delete_world(self, wid))
		del.name = "DeleteWorld"
		add(tr("More"), [SettingsKit.buttons(tr("Wiki"), tr("Places, people, factions and everything else about this world."), [pages]),
			SettingsKit.buttons(tr("Delete world"), tr("Only without campaigns. Its wiki pages stay as notes."), [del])])

	func leave() -> void:
		if _desc == null or not is_instance_valid(_desc):
			return
		_timer.stop()
		var w := Wiki.get_world(wid)
		if w.is_empty() or str(w.get("description", "")) == _desc.text:
			return
		w["description"] = _desc.text
		Wiki.save_world(w)

	func _exit_tree() -> void:
		leave()


class Look:
	extends Page

	func build() -> void:
		var w := Wiki.get_world(wid)
		var id := wid
		var c := WorldOps.cover(w)
		var maps := Atlas.world_maps(wid)
		var kind := UI.option([[tr("A world map"), "map"], [tr("An own picture"), "own"]], c["kind"], func(v: Variant) -> void:
			WorldOps.set_cover(Wiki.get_world(id), {"kind": str(v)}))
		kind.name = "CoverKind"
		var rows: Array = [named(SettingsKit.row(tr("Title picture"), tr("Shown at the top of this window and of the world page."), kind), "CoverRow")]
		if c["kind"] == "map":
			if maps.is_empty():
				rows.append(SettingsKit.buttons(tr("World map"), tr("This world has no map yet."), [UI.button(tr("Add map …"), "plus", func() -> void: view.open({"add_map": true}))]))
			else:
				var tiles: Array = []
				for m: Dictionary in maps:
					tiles.append([str(m["id"]), str(m.get("name", "")), null])
				var now := str(c["map_id"]) if maps.any(func(m: Dictionary) -> bool: return str(m["id"]) == str(c["map_id"])) else str(maps[0]["id"])
				var pick := SettingsKit.pictures(tiles, now, func(v: Variant) -> void: WorldOps.set_cover(Wiki.get_world(id), {"map_id": str(v)}), 180, 104)
				pick.name = "CoverMap"
				for m: Dictionary in maps:
					var pic: TextureRect = (pick.get_meta("tiles")[str(m["id"])] as SettingsKit.Tile).pic
					Library.request_thumbnail(str(m.get("asset_id", "")), func(tex: Variant) -> void:
						if is_instance_valid(pic) and tex is Texture2D:
							pic.texture = tex, 512)
				rows.append(SettingsKit.wide(tr("Which map"), "", pick))
		else:
			var chosen := func(item: Dictionary) -> void:
				if not item.is_empty():
					WorldOps.set_cover(Wiki.get_world(id), {"asset_id": str(item.get("id", ""))})
			var choose := func() -> void: AssetPicker.pick(self, {"kind": "image"}, chosen, tr("Choose title picture"))
			var well := AnimThumb.well_button(130, tr("Click to choose the picture"), choose)
			well.name = "CoverWell"
			AssetPicker.drop_on(well, {"kind": "image"}, chosen)
			var thumb: AnimThumb = well.get_meta("thumb")
			thumb.cover = true
			thumb.asset = str(c["asset_id"])
			var line := UI.hbox([well], 10)
			if not str(c["asset_id"]).is_empty():
				var rm := UI.icon_button("x", tr("Remove picture"), func() -> void: WorldOps.set_cover(Wiki.get_world(id), {"asset_id": ""}))
				rm.size_flags_vertical = Control.SIZE_SHRINK_CENTER
				line.add_child(rm)
			rows.append(SettingsKit.wide(tr("Own picture"), tr("Click it, or drop a picture onto it."), line))
		add("", rows)
		add(tr("Picture style"), ArtLook.rows(wid))
		add(tr("Another style per area"), ArtLook.area_rows(wid))
		var pauses := PausePics.pictures(wid).filter(func(e: Dictionary) -> bool: return bool(e["on"])).size()
		add(I18n.t("Pause screen"), [named(SettingsKit.buttons(I18n.t("Pause pictures"), I18n.t("This world has its own choice: %d pictures.") % pauses if PausePics.has_own(wid) else I18n.t("As everywhere. Choose here which pictures come in this world only."),
			[UI.button(I18n.t("Choose …"), "image", func() -> void: PauseDialog.open(self, wid))]), "PauseRow")])
		add(tr("Start screen"), [named(SettingsKit.wide(tr("Colour on the start screen"), tr("The colour of this world's tile: its frame and glow under the pointer, its chips and its button."),
			StartLook.color_row(wid, str(w.get("accent", "")), func(hex: String) -> void:
				var doc := Wiki.get_world(id)
				if not doc.is_empty():
					doc["accent"] = hex
					Wiki.save_world(doc))), "ColourRow")])


class Camps:
	extends Page

	func build() -> void:
		var now := WorldContext.campaign_id(wid)
		var rows: Array = []
		for c: Dictionary in Wiki.campaigns_of(wid):
			var cid := str(c["id"])
			var info := WorldOps.campaign_info(c)
			var parts := PackedStringArray([CampaignOps.label_of(CampaignOps.CAMPAIGN_STATUS, str(c["status"])), str(info["last_text"])])
			if not str(info["date"]).is_empty():
				parts.append(str(info["date"]))
			if not (info["players"] as PackedStringArray).is_empty():
				parts.append(", ".join(info["players"]))
			var open := UI.button(tr("Open"), "arrow-right", func() -> void:
				WorldContext.set_campaign(cid)
				App.navigate("campaigns", {"campaign_id": cid}))
			var setup := UI.icon_button("settings", tr("Settings of the campaign"), func() -> void:
				WorldContext.set_campaign(cid)
				App.navigate("campaigns", {"campaign_id": cid, "tab": "settings"}))
			rows.append(named(SettingsKit.buttons(str(c["name"]) + (" · " + tr("current") if cid == now else ""), " · ".join(parts), [setup, open]), "Campaign_" + cid))
		if rows.is_empty():
			rows.append(UI.margin(UI.muted(tr("No campaign in this world yet."), true), 14))
		add("", rows)
		var add_btn := UI.button(tr("New campaign …"), "plus", func() -> void: WorldOps.new_campaign(self, wid))
		add_btn.name = "NewCampaign"
		add_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		add_child(add_btn)
		add_child(UI.muted(tr("Players, rules and house rules belong to each campaign. A campaign moves to another world on its settings page."), true))

# ================================================================ land

## Every region and place as a tree, map by map, and what is only in the wiki so far.
class Regions:
	extends Page
	const MAX_ROWS := 300
	var _query := ""
	var _list: VBoxContainer

	func build() -> void:
		var key := Atlas.world_key(wid)
		if Atlas.maps(key).is_empty():
			add_child(UI.empty_state("map", tr("No world map yet"), tr("Regions and places are drawn on a map. The picture of a map is enough."), tr("Add map …"),
				func() -> void: view.open({"add_map": true})))
			return
		var search := UI.search_box(tr("Search regions and places …"), func(t: String) -> void:
			_query = t
			_fill())
		search.text = _query
		search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var region := UI.button(tr("Draw region"), "pentagon", func() -> void: view.atlas().draw_region())
		region.name = "NewRegion"
		var place := UI.button(tr("New place"), "map-pin", func() -> void: view.atlas().set_mode("place"))
		place.name = "NewPlace"
		add_child(UI.hbox([search, region, place], 8))
		_list = UI.vbox([], 26)
		_list.name = "Lands"
		add_child(_list)
		_fill()

	func _fill() -> void:
		UI.clear(_list)
		AppDesign.plainly(_fill_now)

	func _fill_now() -> void:
		var key := Atlas.world_key(wid)
		var words := Array(_query.strip_edges().to_lower().split(" ", false))
		var fits := func(title: String) -> bool: return words.all(func(w: String) -> bool: return title.to_lower().contains(w))
		var st := Atlas.state(key)
		var homes := AtlasHome.homes(st)
		var left := MAX_ROWS
		for m: Dictionary in Atlas.maps(key):
			var things := AtlasLand.regions_of(key, str(m["id"])) + Atlas.places_of(key, str(m["id"]))
			var here := {}
			for t: Dictionary in things:
				here[str(t["page_id"])] = true
			var below := {}                      # page id of the region ("" = none) -> [things]
			for t: Dictionary in things:
				var up := str(homes.get(str(t["page_id"]), "")) if words.is_empty() else ""
				(below.get_or_add(up if here.has(up) else "", []) as Array).append(t)
			var rows: Array = []                 # [thing, depth, entries inside]
			_branch(below, "", 0, rows, fits)
			if rows.is_empty() and not words.is_empty():
				continue
			var shown := rows.slice(0, maxi(0, left)).map(func(r: Array) -> Control: return _thing(r[0], r[1], r[2]))
			if rows.is_empty():
				shown = [UI.margin(UI.muted(tr("Nothing on this map yet."), true), 14)]
			elif shown.size() < rows.size():
				shown.append(UI.margin(UI.muted(tr("%d more – use the search.") % (rows.size() - shown.size()), true), 14))
			left -= rows.size()
			_list.add_child(SettingsKit.section(str(m["name"]), shown))
		var open := AtlasHome.unplaced(key).filter(func(n: Dictionary) -> bool: return fits.call(str(n["title"])))
		if not open.is_empty():
			var rows: Array = []
			for n: Dictionary in open.slice(0, MAX_ROWS):
				rows.append(_unplaced(n))
			var s := SettingsKit.section(tr("In the wiki, not on a map"), rows)
			s.name = "Unplaced"
			_list.add_child(s)
		elif _list.get_child_count() == 0:
			_list.add_child(UI.muted(tr("Nothing found.")))

	func _branch(below: Dictionary, page: String, depth: int, rows: Array, fits: Callable) -> void:
		var list: Array = below.get(page, [])
		list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var ra := AtlasLand.is_region(a)
			return ra if ra != AtlasLand.is_region(b) else str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
		for t: Dictionary in list:
			if fits.call(str(t["name"])):
				rows.append([t, depth, (below.get(str(t["page_id"]), []) as Array).size()])
			if not str(t["page_id"]).is_empty() and below.has(str(t["page_id"])):
				_branch(below, str(t["page_id"]), depth + 1, rows, fits)

	func _thing(t: Dictionary, depth: int, inside: int) -> Control:
		var id := str(t["id"])
		var region := AtlasLand.is_region(t)
		var sub := PackedStringArray()
		if region:
			sub.append(tr("Region"))
			if inside > 0:
				sub.append(tr("1 entry inside") if inside == 1 else tr("%d entries inside") % inside)
		else:
			sub.append(str(Wiki.badge(Notes.entry(str(t["page_id"])))[0]) if Notes.has_note(str(t["page_id"])) else tr("Place"))
			pass
		if not AtlasNest.detail(Atlas.world_key(wid), t).is_empty():
			sub.append(tr("with its own map"))
		var icon := "pentagon" if region else (str(t["icon"]) if UI.has_icon(str(t["icon"])) else "map-pin")
		var show := func() -> void: view.open({"region_id" if region else "place_id": id})
		var r := _row(str(t["name"]), " · ".join(sub), icon, Color.from_string(str(t["color"]), AppTheme.ACCENT), depth, str(t["page_id"]), show, tr("Show on the map"))
		r.name = ("Region_" if region else "Place_") + id
		return r

	func _unplaced(n: Dictionary) -> Control:
		var id := str(n["id"])
		var region := Wiki.kind_of(n) == "region"
		var up := Wiki.parent_title(n)
		return _row(str(n["title"]), str(Wiki.badge(n)[0]) + (" · " + tr("lies in %s") % up if not up.is_empty() else ""), "pentagon" if region else "map-pin", AppTheme.MUTED, 0, id,
			func() -> void:
				view.atlas().tray.put_requested.emit({"type": "dmc_region", "page_id": id} if region else {"type": "dmc_wiki", "wiki_ids": [id]}, str(n["title"])),
			tr("Draw its borders") if region else tr("Put it on the map"))

	func _row(title: String, sub: String, icon: String, color: Color, depth: int, page_id: String, act: Callable, act_text: String) -> Control:
		var name := UI.label(title)
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		CampaignUi.ellipsis(name)
		var texts := UI.vbox([name, WorldPages._value(sub)], 0)
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		texts.alignment = BoxContainer.ALIGNMENT_CENTER
		var line := UI.hbox([UI.icon_rect(icon, 18, color), texts], 10)
		if Notes.has_note(page_id):
			line.add_child(UI.icon_button("book-open", tr("Open in the wiki"), func() -> void: App.navigate("wiki", {"page_id": page_id}), 16))
		line.add_child(UI.icon_button("map", act_text, act, 16))
		var m := UI.margin(line, 0, 14, 6)
		m.add_theme_constant_override("margin_left", UI.s(14 + 24 * mini(depth, 6)))
		m.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		m.tooltip_text = act_text
		m.mouse_filter = Control.MOUSE_FILTER_STOP
		m.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
				act.call_deferred())
		return m

# ================================================================ time and measures

class Calendar:
	extends Page
	var _cid := ""

	func _init() -> void:
		super()
		keeps = true

	func build() -> void:
		WorldEntries.read_all(wid)
		var cid := CampaignCalendar.for_world(wid)
		var st := CampaignCalendar.read_state(cid)
		var climates: Array = []
		for c: String in CalendarWeather.CLIMATES:
			climates.append([CalendarWeather.climate_label(c), c])
		var set_it := func(v: Variant, key: String) -> void: CampaignCalendar.set_option(cid, key, str(v))
		add(tr("Climate"), [named(SettingsKit.option(tr("Climate"), tr("Weather and daylight follow it."), climates, str(st["climate"]), set_it.bind("climate")), "ClimateRow")])
		var panel := CalendarPanel.world_setup(cid)
		panel.name = "CalendarSetup"
		add_child(panel)


class Currency:
	extends Page

	func _init() -> void:
		super()
		keeps = true

	func build() -> void:
		WorldEntries.read_all(wid)
		var id := wid
		for g: Dictionary in WorldEntries.goods(wid):          # made before they had one
			if str(g.get("id", "")).is_empty():
				g["id"] = Store.new_id()
		var was := Wiki.section(wid, "currency", CampaignMoney.defaults()).duplicate(true)
		var cur := was.duplicate(true)
		var apply := UI.primary(tr("Apply"), "check")
		apply.name = "ApplyCurrency"
		apply.disabled = true
		var form := CampaignMoney.form(cur, func() -> void: apply.disabled = str(cur) == str(was))
		form.name = "CurrencyForm"
		apply.pressed.connect(func() -> void:
			WorldOps.set_currency(id, cur)
			rebuild.call_deferred())
		var world := str(Wiki.get_world(wid).get("name", ""))
		var main := UI.button(tr("Page in the wiki"), "book-open", func() -> void: WorldEntries.open_currency(id, WorldEntries.MAIN, tr("Money in %s") % world), "Flat")
		main.name = "CurrencyPage"
		main.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		add(tr("Coins of the world"), [UI.margin(UI.vbox([form, main], 8), 14)])
		var book := func(f: Dictionary) -> Control:
			var saved := (was["foreign"] as Array).any(func(x: Variant) -> bool: return x is Dictionary and str(x.get("id", "")) == str(f.get("id", "")))
			var b := UI.icon_button("book-open", tr("Page in the wiki") if saved else tr("Apply first, then the currency can have a page in the wiki."), func() -> void:
				WorldEntries.open_currency(id, str(f["id"]), str(f["name"])), 15)
			b.name = "CurrencyPage_" + str(f.get("id", "")).validate_node_name()
			b.disabled = not saved
			return b
		var touched := func() -> void: apply.disabled = str(cur) == str(was)
		var boxes := {}
		var part := func(key: String, title: String, help: String, make: Callable) -> void:
			var fill := func() -> void:
				var box: Control = boxes[key]
				UI.clear(box)
				box.add_child(SettingsKit.section(title, make.call(cur, touched, (boxes[key + "_fill"] as Callable).call_deferred), help))
			boxes[key] = UI.vbox([], 0)
			boxes[key + "_fill"] = fill
			boxes[key].name = key
			add_child(boxes[key])
			fill.call()
		part.call("Display", tr("Display and weight"), "", CampaignMoney.more_rows)
		part.call("Foreign", tr("Other currencies"), tr("Which one is used where is set on the card of a region or town (“Climate, money, mood …”). In a purse, “Exchange …” changes one into the other; the fee is lost."), CampaignMoney.foreign_rows.bind(book))
		part.call("Goods", tr("Gems and valuables"), tr("To pick from in a purse. Every purse can also hold others you type in; loot brings its own. The book links one with its entry in the wiki; name and worth then follow each other."), CampaignMoney.goods_rows.bind(id))
		var hint := UI.muted(tr("Purses of all campaigns of this world are exchanged automatically."), true)
		hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(UI.hbox([hint, apply], 12))

# ================================================================ content

class Comp:
	extends Page

	func build() -> void:
		var open := UI.button(tr("Open compendium"), "book", func() -> void: App.navigate("compendium", {"world": wid, "type": "condition"}))
		_sources()
		add(tr("Own entries"), [named(SettingsKit.buttons(tr("Compendium of this world"), text(wid), [open]), "CompendiumRow")])
		add_child(UI.muted(tr("Own entries and changed conditions apply only in this world."), true))

	## Which of the installed compendia count here; none chosen = all.
	func _sources() -> void:
		var all := Compendium.sources().filter(func(s: Dictionary) -> bool: return bool(s["installed"]) and bool(s["enabled"]))
		if all.size() < 2:
			add(tr("Which compendium applies"), [SettingsKit.buttons(str(all[0]["name"]) if not all.is_empty() else tr("No compendium is installed"),
				tr("As soon as several are installed you can choose here which ones this world uses."), [UI.button(tr("Install more …") if not all.is_empty() else tr("Open marketplace"), "download", func() -> void: App.navigate("compendium", {"tab": "sources"}))])])
			return
		var s := WorldPrefs.sec(wid, "compendium")
		var chosen: Array = s["sources"]
		var ids := all.map(func(x: Dictionary) -> String: return str(x["id"]))
		var on := ids.filter(func(id: String) -> bool: return chosen.has(id))
		if on.is_empty():
			on = ids.duplicate()
		var rows: Array = []
		for src: Dictionary in all:
			var id := str(src["id"])
			rows.append(named(SettingsKit.toggle(str(src["name"]), "%s · %s" % [Compendium.system_label(str(src["system"])), tr("%d entries") % int(src["count"])], on.has(id), func(v: bool) -> void:
				var now := on.filter(func(x: String) -> bool: return x != id) + ([id] if v else [])
				if now.is_empty():
					App.toast(tr("At least one compendium has to stay."), "info")
					rebuild.call_deferred()
					return
				s["sources"] = [] if now.size() == ids.size() else now
				Wiki.save_world(Wiki.get_world(wid))), "Source_" + id.validate_node_name()))
		add(tr("Which compendium applies"), rows, tr("What is switched off is not found in this world: not in the compendium, not in links, not when you choose monsters, spells or loot. In a running game the world of the scene being played counts. In the compendium you can still look at everything (source “Everything installed”)."))

	static func text(id: String) -> String:
		var data := ConditionStore.world_data(id)
		var own := 0
		for e: Variant in data.get("custom", []):
			if e is Dictionary and not bool((e as Dictionary).get("removed", false)):
				own += 1
		var changed := (data.get("defs", {}) as Dictionary).size() if data.get("defs") is Dictionary else 0
		var parts := PackedStringArray()
		if own > 0:
			parts.append(I18n.t("1 own condition") if own == 1 else I18n.t("%d own conditions") % own)
		if changed > 0:
			parts.append(I18n.t("1 change of the global ones") if changed == 1 else I18n.t("%d changes of the global ones") % changed)
		return " · ".join(parts) if not parts.is_empty() else I18n.t("Uses the global compendium")


## The installed extensions with a switch for this world. What is off for the whole computer stays off here.
class Exts:
	extends Page

	func build() -> void:
		var all := Extensions.installed()
		if all.is_empty():
			add_child(UI.empty_state("puzzle", tr("No extension is installed"), tr("Extensions add functions such as 3D dice. You get them in the marketplace."),
				tr("Open marketplace"), func() -> void: App.navigate("market", {"category": "extensions"})))
			return
		if Extensions.safe_mode:
			add("", [SettingsKit.buttons(tr("Extensions are off"), tr("Table Imp was not closed properly last time. The extensions are off for safety."),
				[UI.button(tr("Switch on again"), "power", Extensions.leave_safe_mode)])])
		var rows: Array = []
		for e in all:
			var id := str(e["id"])
			var m: Dictionary = e["manifest"]
			var on := bool(e["on"])
			var sw := UI.toggle("", on and Extensions.on_in(wid, id), func(v: bool) -> void: Extensions.set_on_in.call_deferred(wid, id, v))
			sw.name = "Switch"
			sw.disabled = not on
			var open := UI.icon_button("settings", tr("Settings of the extension …"), func() -> void:
				ExtPage.chosen = id
				App.navigate("settings", {"tab": "extensions"}))
			var title := ExtFile.text(m.get("name", id))
			var hint := ExtFile.text(m.get("description", ""))
			if not str(e["error"]).is_empty():
				hint = I18n.t(str(e["error"]))
			elif not on:
				hint = tr("Switched off for all worlds in the settings of Table Imp.")
			rows.append(named(SettingsKit.buttons(title if not title.is_empty() else id, hint, [open, sw]), "Ext_" + id))
		add("", rows)
		add_child(UI.muted(tr("Choose which extensions run in this world. In a running game, the world of the scene being played counts."), true))

# ================================================================ sharing

class Sync:
	extends Page

	func build() -> void:
		var rows: Array = []
		var targets := WorldOps.sync_targets(wid)
		for t: Dictionary in targets:
			var last := str(t.get("last_sync", ""))
			rows.append(SettingsKit.row(str(t.get("name", "")), tr("Last sync: %s") % SyncPanel.fmt_stamp(last) if not last.is_empty() else tr("Not synced yet"), null))
		if targets.is_empty():
			rows.append(UI.margin(UI.muted(tr("This world is not synced."), true), 14))
		var buttons := UI.hbox([UI.button(tr("Sync settings"), "settings", func() -> void: App.navigate("settings", {"tab": "notes"}))], 8)
		if not targets.is_empty():
			var now := UI.button(tr("Syncing …") if NotesSync.is_syncing() else tr("Sync now"), "refresh-cw", func() -> void: WorldOps.sync_now(wid))
			now.disabled = NotesSync.is_syncing()
			buttons.add_child(now)
			buttons.move_child(now, 0)
		named(add("", rows), "SyncRow")
		add_child(buttons)


class Package:
	extends Page

	func build() -> void:
		var pk: Dictionary = {}
		var w := Wiki.get_world(wid)
		if w.get("package") is Dictionary:
			pk = w["package"]
		var rows: Array = []
		if not pk.is_empty():
			var v := str(pk.get("version", ""))
			rows.append(named(SettingsKit.buttons(tr("From the package “%s”") % str(pk.get("title", "")), tr("version %s") % v if not v.is_empty() else "", [
				UI.button(tr("Load newer version …"), "download", func() -> void:
					UI.pick_file(self, func(p: String) -> void: PkgImportDialog.open(self, p), "open", ["*.timp;" + tr("Table Imp package")], tr("Import package")))]), "PackageOrigin"))
		var save := UI.button(tr("Save as package …"), "package", func() -> void: PkgBuildDialog.open(self, [["world", wid]]))
		rows.append(SettingsKit.buttons(tr("Share this world"), tr("One file with the wiki, maps, NPCs, calendar and templates."), [save]))
		named(add("", rows), "PackageRow")
