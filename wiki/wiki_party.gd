class_name WikiParty
extends VBoxContainer
## The party table on the wiki's party page (template "party", section "party", embedded by WikiPage._party()): one row
## per character of the campaign — character (opens its page; the GM's click makes a missing one) with its player below,
## species · class · level, AC, hit points, passive perception, darkvision, speed, spell save DC, languages, conditions.
## It took over the "Party" table of the old people view (people/party_panel.gd): the same values, retired and dead
## characters last and greyed; player and level share cells so that the table fits the width of a page.
## The GM adds an existing character, makes a new one (with its page) or takes one out of the campaign; the players'
## view (players = their campaign) only reads. Rebuilds itself when campaigns, players or characters change — also while
## the page is being edited (then the wiki view keeps the page as it is).

signal open_page(id: String)

const NONE := "—"

var campaign_id := ""
var players := ""                        # the players' view of this campaign ("" = the GM, with the actions)
var world_id := ""                       # the world a new character page goes to
var _queued := false


## The table of campaign `cid`. view: the players' campaign ("" = the GM); wid: the world of the page ("" = the campaign's).
static func table(cid: String, view: String = "", wid: String = "") -> WikiParty:
	var t := WikiParty.new()
	t.campaign_id = cid
	t.players = view
	t.world_id = wid if not wid.is_empty() else str(Wiki.world_of(cid).get("id", ""))
	t.refresh()
	return t


func _init() -> void:
	name = "WikiParty"
	# names, classes and languages are the user's text; the labels of the table are translated here
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	add_theme_constant_override("separation", UI.s(8))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	Campaigns.changed.connect(_on_changed)


func _on_changed(kind: String, _id: String) -> void:
	if _queued or not (kind in ["campaign", "character", "player"]):
		return
	_queued = true
	_refresh_later.call_deferred()


func _refresh_later() -> void:
	_queued = false
	if is_inside_tree() and not is_queued_for_deletion():
		refresh()


## Rebuild from the data layer (cheap: a party is a handful of rows).
func refresh() -> void:
	UI.clear(self)
	var chars := PeopleUtil.sort_characters(Campaigns.characters_of_campaign(campaign_id), "status")
	if chars.is_empty():
		add_child(UI.muted(I18n.t("No characters in this campaign yet."), true))
	else:
		var stats := UI.muted(stats_text(campaign_id), true)
		stats.name = "Stats"
		add_child(stats)
		add_child(_table(chars))
	if players.is_empty():
		var add := UI.button(I18n.t("Add character …"), "user-plus", _add_menu, "", I18n.t("Add an existing character to this campaign"))
		add.name = "AddCharacter"
		var make := UI.button(I18n.t("New character …"), "plus", _new_character, "Flat", I18n.t("Make a new character with its page in this campaign"))
		make.name = "NewCharacter"
		add_child(UI.flow([add, make], 8))

# ================================================================ values

## The texts of one row (the table shows exactly these; "—" = none): player, class (species · class with level), ac, hp,
## perception, darkvision, speed, dc, languages, conditions. cid: the campaign (its units, the world of own conditions);
## players_units: in the units the players see.
static func values(ch: Dictionary, cid: String, players_units: bool = false) -> Dictionary:
	var pname := PeopleUtil.player_name(ch)
	var dv := Store.f(ch.get("darkvision", 0.0))                       # cells
	var dc := Store.i(ch.get("spell_save_dc", 0))
	var langs := str(ch.get("languages", "")).strip_edges()
	var conds := PackedStringArray()
	var raw: Variant = ch.get("conditions", [])
	if raw is Array:
		# the campaign's world ("-" = global only), so a world's own condition reads by its name even when no scene of
		# that world runs
		var wid := Conditions.world_of_campaign(cid)
		for c: Variant in raw:
			conds.append(PeopleUtil.condition_label(c, wid if not wid.is_empty() else "-"))
	return {
		"player": pname if not pname.is_empty() else I18n.t("No player"),
		"class": PeopleUtil.summary_line(ch),
		"ac": str(Store.i(ch.get("ac", 10))),
		"hp": PeopleUtil.hp_text(ch),
		"perception": str(Store.i(ch.get("passive_perception", 10))),
		"darkvision": CampaignUnits.feet(cid, PeopleUtil.cells_to_ft(dv), players_units) if dv > 0.0 else NONE,
		"speed": CampaignUnits.feet(cid, Store.f(ch.get("speed", 30)), players_units),
		"dc": str(dc) if dc > 0 else NONE,
		"languages": langs if not langs.is_empty() else NONE,
		"conditions": ", ".join(conds) if not conds.is_empty() else NONE,
	}


## The line above the table: the campaign's active characters (CampaignOps.party_of, the party everywhere).
static func stats_text(cid: String) -> String:
	var party := CampaignOps.party_of(cid)
	if party.is_empty():
		return I18n.t("No active characters")
	var levels: Array = []
	var min_pp := 999
	var dark := 0
	for ch: Dictionary in party:
		levels.append(Store.i(ch.get("level", 1), 1))
		min_pp = mini(min_pp, Store.i(ch.get("passive_perception", 10)))
		if Store.f(ch.get("darkvision", 0.0)) > 0.0:
			dark += 1
	return I18n.t("%d active · avg. level %s · lowest passive perception %d · %d with darkvision") % [party.size(), PeopleUtil.avg_level_text(levels), min_pp, dark]


## The wiki page of a character ("" = none yet): its page_id when that page points back, else the search.
static func page_of(ch: Dictionary) -> String:
	var id := str(ch.get("id", ""))
	var pid := str(ch.get("page_id", ""))
	if not pid.is_empty() and str(Wiki.field(Notes.get_note(pid), TypeLinks.CHARACTER_KEY)) == id:
		return pid
	return TypeLinks.page_of_character(id)

# ================================================================ table

## [title, tooltip, centred]; the conditions before the languages: what matters at the table first (a narrow page
## scrolls the last columns into view)
static func _heads() -> Array:
	return [[I18n.t("Character"), I18n.t("Character and player"), false], [I18n.t("Class"), I18n.t("Species · class · level"), false],
		[I18n.t("AC"), I18n.t("Armor class"), true], [I18n.t("HP"), I18n.t("Current / maximum (+ temporary)"), true],
		[I18n.t("Perc."), I18n.t("Passive perception"), true], [I18n.t("Darkv."), I18n.t("Darkvision"), true],
		[I18n.t("Speed"), I18n.t("Movement speed"), true], [I18n.t("DC"), I18n.t("Spell saving throw DC"), true],
		[I18n.t("Conditions"), "", false], [I18n.t("Languages"), "", false]]


func _table(chars: Array[Dictionary]) -> Control:
	var gm := players.is_empty()
	var heads := _heads()
	var grid := UI.grid(heads.size() + (1 if gm else 0))
	grid.name = "PartyGrid"
	grid.add_theme_constant_override("h_separation", UI.s(8))
	grid.add_theme_constant_override("v_separation", UI.s(6))
	for def: Array in heads:
		var h := UI.label(str(def[0]).to_upper(), "Small")
		h.tooltip_text = str(def[1])
		h.mouse_filter = Control.MOUSE_FILTER_PASS
		if bool(def[2]):
			h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		grid.add_child(h)
	if gm:
		grid.add_child(Control.new())
	var camp := campaign_id
	for ch: Dictionary in chars:
		var id := str(ch["id"])
		var v := values(ch, campaign_id, not gm)
		# who plays whom: the chip, the player below it
		var who := UI.label(str(v["player"]), "Small")
		who.name = "Player"
		var who_row := UI.hbox([UI.min_size(Control.new(), 4, 0), _dot(PeopleUtil.player_color(ch)), who], 6)
		var head := UI.vbox([_name_chip(ch), who_row], 2)
		head.name = "Who_" + id
		grid.add_child(_cell(head))
		grid.add_child(_cell(_wrap(str(v["class"]), 100)))
		grid.add_child(_cell(_num(str(v["ac"]), true)))
		grid.add_child(_cell(_hp_cell(ch)))
		grid.add_child(_cell(_num(str(v["perception"]), true)))
		grid.add_child(_cell(_num(str(v["darkvision"]))))
		grid.add_child(_cell(_num(str(v["speed"]))))
		grid.add_child(_cell(_num(str(v["dc"]))))
		var cond := _wrap(str(v["conditions"]), 90)
		if str(v["conditions"]) != NONE:
			cond.add_theme_color_override("font_color", AppTheme.WARNING)
		grid.add_child(_cell(cond))
		grid.add_child(_cell(_wrap(str(v["languages"]), 90)))
		if gm:
			var rm := UI.icon_button("x", I18n.t("Remove from this campaign"), func() -> void: WikiParty.set_member(camp, id, false), 14)
			rm.name = "Remove_" + id
			grid.add_child(_cell(rm))
	# a narrow page scrolls the table sideways; the bottom margin keeps the scrollbar off the last row
	var sc := UI.scroll(UI.margin(grid, 0, 0, 6), true)
	sc.name = "PartyScroll"
	sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return sc


## The character's chip: opens its page; the GM's click makes a missing page first (the players' view cannot).
func _name_chip(ch: Dictionary) -> Button:
	var id := str(ch["id"])
	var title := str(ch.get("name", ""))
	var page := page_of(ch)
	var tip := I18n.t("Open “%s”") % title
	if page.is_empty():
		tip = I18n.t("Make the page of “%s” and open it") % title if players.is_empty() else I18n.t("No page with this title yet")
	var wid := world_id
	var camp := campaign_id
	var view := players
	var me: WeakRef = weakref(self)
	var b := UI.button(title, "", func() -> void:
		var pid := WikiParty.open_or_make(id, wid, camp, view)
		var t: Variant = me.get_ref()
		if not pid.is_empty() and t != null:
			(t as WikiParty).open_page.emit(pid), "Chip", tip)
	b.name = "Char_" + id
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	if str(ch.get("status", "active")) != "active":
		b.text += "  (%s)" % PeopleUtil.status_label(ch.get("status"))
		b.add_theme_color_override("font_color", AppTheme.MUTED)
	elif page.is_empty():
		b.modulate = Color(1, 1, 1, 0.55 if not players.is_empty() else 0.8)
	elif not players.is_empty() and Wiki.known(players, page) == "rumour":
		b.add_theme_color_override("font_color", AppTheme.ink(WikiPagePanel.STATE_COLORS["rumour"]))
	return b


## The page of a character to open ("" = none): a missing one is made in the campaign (only for the GM, view = "").
static func open_or_make(character_id: String, wid: String, cid: String, view: String = "") -> String:
	var ch := Campaigns.get_character(character_id)
	if ch.is_empty():
		return ""
	var pid := page_of(ch)
	if pid.is_empty() and view.is_empty() and not wid.is_empty():
		pid = str(WikiMerge.pc_page(wid, cid, ch).get("id", ""))
	return pid


## Table cell: vertically centred in its row (rows grow with wrapped texts).
func _cell(c: Control) -> Control:
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return c


func _num(text: String, strong: bool = false) -> Label:
	var l := UI.label(text, "Number" if strong else "")
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if text == NONE:
		l.add_theme_color_override("font_color", AppTheme.FAINT)
	return l


## A text that wraps (two lines at most, the rest in the tooltip).
func _wrap(text: String, min_w: float) -> Label:
	var l := UI.label(text, "Muted")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.max_lines_visible = 2
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.custom_minimum_size.x = UI.s(min_w)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	if text != NONE:
		l.tooltip_text = text
	else:
		l.add_theme_color_override("font_color", AppTheme.FAINT)
	return l


func _dot(color: Color) -> Control:
	var r := TextureRect.new()
	r.texture = UI.disc_texture(UI.s(10), color)
	r.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


func _hp_cell(ch: Dictionary) -> Control:
	var frac := PeopleUtil.hp_fraction(ch)
	var fill := PeopleUtil.hp_color(frac).darkened(0.15)
	var bar := ProgressBar.new()
	bar.name = "HP"
	bar.show_percentage = false
	bar.max_value = 1.0
	bar.step = 0.001
	bar.value = frac
	bar.ready.connect(func() -> void: HpMotion.glide(bar, "ch:" + str(ch.get("id", "")), frac))
	bar.custom_minimum_size = UI.sv(84, 20)
	bar.add_theme_stylebox_override("fill", AppTheme.bar(fill))
	var l := UI.label(PeopleUtil.hp_text(ch), "Small")
	# the text runs over the filled part and the empty track: a colour + outline that read on both
	var ink: Array = PeopleUtil.hp_text_colors(PeopleUtil.hp_track_color(), fill)
	l.add_theme_color_override("font_color", ink[0])
	l.add_theme_color_override("font_outline_color", ink[1])
	l.add_theme_constant_override("outline_size", UI.s(3))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bar.add_child(UI.full_rect(l))
	return bar

# ================================================================ membership

## Characters not in the campaign yet: [[menu text, character id]], by name.
func addable() -> Array:
	var c := Campaigns.get_campaign(campaign_id)
	var out: Array = []
	if c.is_empty():
		return out
	for ch: Dictionary in Campaigns.list_characters():
		if PeopleUtil.is_member(c, str(ch["id"])):
			continue
		var text := "%s — %s" % [ch.get("name", ""), PeopleUtil.class_line(ch)]
		var pname := PeopleUtil.player_name(ch)
		if not pname.is_empty():
			text += "  (%s)" % pname
		if str(ch.get("status", "active")) != "active":
			text += "  · %s" % PeopleUtil.status_label(ch.get("status"))
		out.append([text, str(ch["id"])])
	return out


func _add_menu() -> void:
	var camp := campaign_id
	var items: Array = []
	for a: Array in addable():
		var id := str(a[1])
		items.append([str(a[0]), "", func() -> void: WikiParty.set_member(camp, id, true)])
	if items.is_empty():
		App.toast(I18n.t("All characters are already in this campaign."), "info")
		return
	UI.context_menu(self, items)


## In or out of the campaign (PeopleUtil.set_membership keeps the campaign's players in step) and saved.
static func set_member(cid: String, character_id: String, on: bool) -> void:
	var c: Dictionary = Campaigns.get_campaign(cid)
	if not c.is_empty() and PeopleUtil.set_membership(c, character_id, on):
		Campaigns.save_campaign(c)


func _new_character() -> void:
	var wid := world_id
	var camp := campaign_id
	var me: WeakRef = weakref(self)
	UI.prompt(self, I18n.t("New character"), I18n.t("Name"), "", func(title: String) -> void:
		var n := WikiParty.make_character(wid, camp, title)
		var t: Variant = me.get_ref()
		if not n.is_empty() and t != null:
			(t as WikiParty).open_page.emit(str(n["id"])))


## A new character in the campaign with its page (Wiki.new_entry "pc": the character document, the membership, the
## page). {} = no world or campaign.
static func make_character(wid: String, cid: String, title: String) -> Dictionary:
	if wid.is_empty() or cid.is_empty():
		return {}
	return Wiki.new_entry(wid, "pc", title, cid)
