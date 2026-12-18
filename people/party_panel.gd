extends ScrollContainer
## "Runde": per campaign — who plays whom, plus the at-a-glance party table for the DM screen
## (AC, HP, passive perception, darkvision, speed, spell save DC, languages, conditions).

signal character_requested(id: String)
signal player_requested(id: String)

const AUTO := "?"                        # pick the first active campaign

var _campaign_id := AUTO                 # "" = all characters
var _campaign_opt: OptionButton
var _add_btn: Button
var _open_btn: Button
var _content: VBoxContainer


func _init() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_campaign_opt = UI.option([])
	_campaign_opt.custom_minimum_size.x = UI.s(240)
	_campaign_opt.item_selected.connect(func(_i: int) -> void:
		_campaign_id = str(UI.option_value(_campaign_opt))
		refresh())
	_add_btn = UI.button(tr("Add character"), "user-plus", _add_menu, "", tr("Add an existing character to this campaign"))
	_open_btn = UI.button(tr("Open campaign"), "scroll", func() -> void: App.navigate("campaigns", {"campaign_id": _campaign_id}), "Flat")
	var top := UI.hbox([UI.label(tr("Campaign"), "Muted"), _campaign_opt, UI.spacer(), _add_btn, _open_btn], 10)
	_content = UI.vbox([], 14)
	var body := UI.vbox([top, _content], 14)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var m := UI.margin(body, 0, 4, 4)
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(m)


func current_campaign() -> String:
	return "" if _campaign_id == AUTO else _campaign_id


## "" shows all characters regardless of campaign.
func set_campaign(campaign_id: String) -> void:
	_campaign_id = campaign_id
	refresh()


## Rebuild from the data layer (cheap: a party is a handful of rows).
func refresh() -> void:
	var campaigns := Campaigns.list_campaigns()
	if _campaign_id == AUTO or (not _campaign_id.is_empty() and Campaigns.get_campaign(_campaign_id).is_empty()):
		_campaign_id = ""
		for c in campaigns:
			if c["status"] == "active":
				_campaign_id = str(c["id"])
				break
		if _campaign_id.is_empty() and not campaigns.is_empty():
			_campaign_id = str(campaigns[0]["id"])
	var items: Array = []
	for c in campaigns:
		items.append([str(c["name"]), str(c["id"])])
	items.append([tr("All characters"), ""])
	PeopleUtil.set_options(_campaign_opt, items, _campaign_id)
	var in_campaign := not _campaign_id.is_empty()
	_add_btn.visible = in_campaign
	_open_btn.visible = in_campaign

	UI.clear(_content)
	var chars: Array[Dictionary] = Campaigns.characters_of_campaign(_campaign_id) if in_campaign else Campaigns.list_characters()
	chars = PeopleUtil.sort_characters(chars, "status")
	if chars.is_empty():
		var empty: Control
		if in_campaign:
			empty = UI.empty_state("users-round", tr("Nobody in this party yet"), tr("Add characters with “Add character” or switch the campaign on in the character sheet."))
		else:
			empty = UI.empty_state("users-round", tr("No characters yet"), tr("Create players and their characters first."))
		empty.custom_minimum_size.y = UI.s(280)
		_content.add_child(UI.panel(empty, "Card"))
		return
	_content.add_child(AppDesign.trail(UI.h2(tr("Who plays whom"))))
	_content.add_child(_build_roster(chars))
	_content.add_child(UI.hbox([UI.h2(tr("Party at a glance")), UI.spacer(), UI.muted(_stats_text(chars))]))
	_content.add_child(_build_table(chars, in_campaign))

# ---------------------------------------------------------------- roster

func _build_roster(chars: Array[Dictionary]) -> Control:
	var groups := {}                     # player id ("" = none) -> Array of characters
	var order: Array = []
	for ch in chars:
		var pid := str(ch.get("player_id", ""))
		if Campaigns.get_player(pid).is_empty():
			pid = ""
		if not groups.has(pid):
			groups[pid] = []
			order.append(pid)
		(groups[pid] as Array).append(ch)
	order.sort_custom(func(a: String, b: String) -> bool:
		if a.is_empty() != b.is_empty():
			return b.is_empty()
		return str(Campaigns.get_player(a).get("name", "")).naturalnocasecmp_to(str(Campaigns.get_player(b).get("name", ""))) < 0)
	var cards := UI.flow([], 12)
	for pid: String in order:
		var p: Dictionary = Campaigns.get_player(pid)
		var head: Control
		if p.is_empty():
			head = UI.hbox([_dot(AppTheme.FAINT), UI.label(tr("No player"), "Muted")], 8)
		else:
			var name_btn := UI.button(str(p["name"]), "", player_requested.emit.bind(pid), "Flat", tr("Open player"))
			name_btn.add_theme_font_size_override("font_size", UI.s(15))
			if not bool(p.get("active", true)):
				name_btn.add_theme_color_override("font_color", AppTheme.MUTED)
			head = UI.hbox([_dot(Store.color(p.get("color", ""), AppTheme.ACCENT)), name_btn], 4)
		var v := UI.vbox([head], 2)
		for ch: Dictionary in groups[pid]:
			var b := UI.button("%s  ·  %s" % [ch.get("name", ""), PeopleUtil.summary_line(ch)], "arrow-right", character_requested.emit.bind(str(ch["id"])), "Flat", tr("Open character sheet"))
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.clip_text = true
			b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			b.tooltip_text = "%s — %s\n%s" % [ch.get("name", ""), PeopleUtil.summary_line(ch), tr("Open character sheet")]
			if str(ch.get("status", "active")) != "active":
				b.text += "  (%s)" % PeopleUtil.status_label(ch.get("status"))
				b.add_theme_color_override("font_color", AppTheme.MUTED)
			v.add_child(b)
		var card := UI.panel(v, "Card")
		# uniform cards: a tidy grid instead of ragged widths (long class lines are trimmed, see tooltip)
		card.custom_minimum_size.x = UI.s(292)
		cards.add_child(card)
	return cards


func _dot(color: Color) -> Control:
	var r := TextureRect.new()
	r.texture = UI.disc_texture(UI.s(12), color)
	r.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


func _stats_text(_chars: Array[Dictionary]) -> String:
	# the same party as everywhere (CampaignOps.party_of: the campaign's active characters)
	var party := CampaignOps.party_of(_campaign_id)
	var active := party.size()
	var levels: Array = []
	var min_pp := 999
	var dark := 0
	for ch in party:
		levels.append(Store.i(ch.get("level", 1), 1))
		min_pp = mini(min_pp, Store.i(ch.get("passive_perception", 10)))
		if Store.f(ch.get("darkvision", 0.0)) > 0.0:
			dark += 1
	if active == 0:
		return tr("No active characters")
	return tr("%d active · avg. level %s · lowest passive perception %d · %d with darkvision") % [active, PeopleUtil.avg_level_text(levels), min_pp, dark]

# ---------------------------------------------------------------- table

func _build_table(chars: Array[Dictionary], in_campaign: bool) -> Control:
	# [title, tooltip, centered]
	var heads := [[tr("Character"), "", false], [tr("Class"), "", false], [tr("AC"), tr("Armor class"), true], [tr("Hit points"), tr("Current / maximum (+ temporary)"), false],
		[tr("Perc."), tr("Passive perception"), true], [tr("Darkv."), tr("Darkvision"), true], [tr("Speed"), tr("Movement speed"), true], [tr("DC"), tr("Spell saving throw DC"), true],
		[tr("Languages"), "", false], [tr("Conditions"), "", false]]
	if in_campaign:
		heads.append(["", "", false])
	var grid := UI.grid(heads.size())
	grid.add_theme_constant_override("h_separation", UI.s(14))
	grid.add_theme_constant_override("v_separation", UI.s(8))
	for def: Array in heads:
		var h := UI.label(str(def[0]).to_upper(), "Small")
		h.tooltip_text = str(def[1])
		h.mouse_filter = Control.MOUSE_FILTER_PASS
		if def[2]:
			h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		grid.add_child(h)
	for ch in chars:
		var id := str(ch["id"])
		var inactive := str(ch.get("status", "active")) != "active"
		var name_btn := UI.button(str(ch.get("name", "")), "", character_requested.emit.bind(id), "Flat", tr("Open character sheet"))
		name_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		name_btn.add_theme_font_size_override("font_size", UI.s(15))
		if inactive:
			name_btn.text += "  (%s)" % PeopleUtil.status_label(ch.get("status"))
			name_btn.add_theme_color_override("font_color", AppTheme.MUTED)
		var pname := PeopleUtil.player_name(ch)
		var who := UI.label(pname if not pname.is_empty() else tr("No player"), "Small")
		var who_row := UI.hbox([UI.min_size(Control.new(), 6, 0), _dot(PeopleUtil.player_color(ch)), who], 6)
		grid.add_child(_cell(UI.vbox([name_btn, who_row], 0)))
		var cls := UI.label(PeopleUtil.summary_line(ch), "Muted")
		cls.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cls.custom_minimum_size.x = UI.s(150)
		cls.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(_cell(cls))
		grid.add_child(_cell(_num_cell(str(Store.i(ch.get("ac", 10))), true)))
		grid.add_child(_cell(_hp_cell(ch)))
		grid.add_child(_cell(_num_cell(str(Store.i(ch.get("passive_perception", 10))), true)))
		var dv := Store.f(ch.get("darkvision", 0.0))
		grid.add_child(_cell(_num_cell(CampaignUnits.feet(_campaign_id, PeopleUtil.cells_to_ft(dv)) if dv > 0.0 else "—")))
		grid.add_child(_cell(_num_cell(CampaignUnits.feet(_campaign_id, Store.f(ch.get("speed", 30))))))
		var dc := Store.i(ch.get("spell_save_dc", 0))
		grid.add_child(_cell(_num_cell(str(dc) if dc > 0 else "—")))
		var langs := UI.label(str(ch.get("languages", "")) if not str(ch.get("languages", "")).strip_edges().is_empty() else "—", "Muted")
		langs.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		langs.custom_minimum_size.x = UI.s(120)
		langs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(_cell(langs))
		var conds := PackedStringArray()
		var raw: Variant = ch.get("conditions", [])
		if raw is Array:
			# the character's world (the shown campaign's, else its own campaign's; "-" = global only), so a world's
			# own condition reads by its name even when no scene of that world runs
			var wid := Conditions.world_of_campaign(_campaign_id if in_campaign else CampaignUnits.campaign_of(id))
			for c: Variant in raw:
				conds.append(PeopleUtil.condition_label(c, wid if not wid.is_empty() else "-"))
		var cond := UI.label(", ".join(conds) if not conds.is_empty() else "—", "Muted")
		cond.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cond.custom_minimum_size.x = UI.s(92)
		if not conds.is_empty():
			cond.add_theme_color_override("font_color", AppTheme.WARNING)
		grid.add_child(_cell(cond))
		if in_campaign:
			grid.add_child(_cell(UI.icon_button("x", tr("Remove from this campaign"), _remove.bind(id), 14)))
	# bottom margin keeps the horizontal scrollbar (narrow windows) off the last row
	var sc := UI.scroll(UI.margin(grid, 0, 0, 6), true)
	sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return UI.panel(sc, "Card")


## Table cell: vertically centred in its row (rows grow with wrapped language / condition texts).
func _cell(c: Control) -> Control:
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return c


func _num_cell(text: String, strong: bool = false) -> Label:
	var l := UI.label(text, "Number" if strong else "")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if text == "—":
		l.add_theme_color_override("font_color", AppTheme.FAINT)
	return l


func _hp_cell(ch: Dictionary) -> Control:
	var frac := PeopleUtil.hp_fraction(ch)
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.max_value = 1.0
	bar.step = 0.001
	bar.value = frac
	bar.custom_minimum_size = UI.sv(128, 22)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_theme_stylebox_override("fill", AppTheme.bar(PeopleUtil.hp_color(frac).darkened(0.15)))
	var l := UI.label(PeopleUtil.hp_text(ch), "Small")
	# the text runs over the filled part and the empty track: a colour + outline that read on both
	var ink: Array = PeopleUtil.hp_text_colors(PeopleUtil.hp_track_color(), PeopleUtil.hp_color(frac).darkened(0.15))
	l.add_theme_color_override("font_color", ink[0])
	l.add_theme_color_override("font_outline_color", ink[1])
	l.add_theme_constant_override("outline_size", UI.s(3))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bar.add_child(UI.full_rect(l))
	return bar

# ---------------------------------------------------------------- membership

func _add_menu() -> void:
	var c: Dictionary = Campaigns.get_campaign(_campaign_id)
	if c.is_empty():
		return
	var items: Array = []
	for ch in Campaigns.list_characters():
		if not PeopleUtil.is_member(c, str(ch["id"])):
			var pname := PeopleUtil.player_name(ch)
			var text := "%s — %s" % [ch.get("name", ""), PeopleUtil.class_line(ch)]
			if not pname.is_empty():
				text += "  (%s)" % pname
			items.append([text, "", _set_member.bind(str(ch["id"]), true)])
	if items.is_empty():
		App.toast(tr("All characters are already in this campaign."), "info")
		return
	UI.context_menu(self, items)


func _remove(character_id: String) -> void:
	_set_member(character_id, false)


func _set_member(character_id: String, on: bool) -> void:
	var c: Dictionary = Campaigns.get_campaign(_campaign_id)
	if not c.is_empty() and PeopleUtil.set_membership(c, character_id, on):
		Campaigns.save_campaign(c)
