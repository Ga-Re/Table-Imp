class_name AtlasMeetPanel
extends VBoxContainer
## Generator for encounters on a journey: friendly, open or hostile, for a terrain. Used by the dialog of a travel day
## (AtlasMeetPanel.choose), for prepared encounters, and in Generators → Encounters → "On the road".

signal changed

var cid := ""
var terrain := ""
var water := false
var mood := ""
var result: Dictionary = {}
var buttons: HFlowContainer                  # below the result: the owner adds its actions

var _title: Label
var _text: RichTextLabel
var _info: HBoxContainer


func setup(p_cid: String, p_terrain: String = "", p_water: bool = false, p_mood: String = "") -> AtlasMeetPanel:
	cid = p_cid
	terrain = p_terrain
	water = p_water
	mood = p_mood
	add_theme_constant_override("separation", UI.s(10))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var chips := UI.flow([], 4)
	var group := ButtonGroup.new()
	for m: Array in [["", "Any##encounter"]] + AtlasMeet.MOODS:
		var key := str(m[0])
		var b := UI.chip(I18n.t(str(m[1])), key == mood)
		b.button_group = group
		b.pressed.connect(func() -> void:
			mood = key
			generate())
		chips.add_child(b)
	var lands: Array = [[I18n.t("Any terrain"), ""], [I18n.t("On the water"), "@water"]]
	for e: Array in EnemyDB.ENVIRONMENTS:
		lands.append([I18n.t(str(e[1])), str(e[0])])
	var land := UI.option(lands, "@water" if water else terrain, func(v: Variant) -> void:
		water = str(v) == "@water"
		terrain = "" if water else str(v)
		generate())
	land.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(chips)
	add_child(UI.hbox([UI.expand(land, true, false), UI.button(I18n.t("Another one"), "dices", generate)], 6))
	_title = UI.h3("")
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info = UI.hbox([], 8)
	_text = RichTextLabel.new()
	_text.bbcode_enabled = true
	_text.fit_content = true
	_text.selection_enabled = true
	_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var scroll := UI.scroll(UI.vbox([_title, _info, _text], 8))
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size.y = UI.s(220)
	var box := UI.panel(scroll, "Inset")
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(box)
	buttons = UI.flow([], 6)
	add_child(buttons)
	generate()
	return self


func generate() -> void:
	show_result(AtlasMeet.generate({"mood": mood, "terrain": terrain, "water": water, "levels": EncounterMath.party_levels(cid) if not cid.is_empty() else []}))


func show_result(r: Dictionary) -> void:
	result = r
	_title.text = AtlasMeet.title_of(r)
	UI.clear(_info)
	fill_info(_info, r)
	_text.text = Markdown.to_bbcode(str(r.get("text", "")))
	AppLinks.wire(_text)
	changed.emit()


## Mood, enemies, XP and difficulty in one line.
static func fill_info(row: HBoxContainer, r: Dictionary) -> void:
	var m := str(r.get("mood", "neutral"))
	row.add_child(CampaignUi.badge(AtlasMeet.mood_label(m), AtlasMeet.mood_color(m)))
	var who := AtlasMeet.enemies_text(r)
	if who.is_empty():
		return
	var l := UI.label(who)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	row.add_child(l)
	if not str(r.get("rating", "")).is_empty():
		row.add_child(CampaignUi.badge("%s · %s" % [EncounterGen.difficulty_label(str(r["rating"])), I18n.t("%d XP") % Store.i(r.get("xp", 0))], EncounterGen.rating_color(str(r["rating"]))))

# ================================================================ dialog

## "What happens here?": a prepared encounter, a new one from the generator or a roll on a table. cb.call(result).
static func choose(owner: Node, p_cid: String, map_id: String, pos: Vector2, cb: Callable) -> AcceptDialog:
	var region := AtlasLand.region_at(p_cid, map_id, pos)
	var near := AtlasLand.route_near(p_cid, map_id, pos, AtlasLand.NEAR)
	var pick := {"result": {}}
	var gen := AtlasMeetPanel.new().setup(p_cid, str(region.get("terrain", "")), not near.is_empty() and AtlasLand.is_water(near["route"]))
	var fits := AtlasMeet.fitting(p_cid, map_id, pos)
	var mine := AtlasMeet.list(p_cid).filter(func(e: Dictionary) -> bool: return fits.has(e)) + AtlasMeet.list(p_cid).filter(func(e: Dictionary) -> bool: return not fits.has(e))
	var list := ItemList.new()
	list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for e: Dictionary in mine:
		var i := list.add_item("%s%s" % [e["title"], "" if fits.has(e) else "  (%s)" % (I18n.t("already happened") if Store.i(e["used"]) > 0 else I18n.t("meant for another place"))], UI.icon(AtlasMeet.mood_icon(str(e["mood"])), 16, AtlasMeet.mood_color(str(e["mood"]))))
		list.set_item_tooltip(i, Markdown.summary(str(e["text"])))
	var tables := UI.option(CampaignTableRoll.menu_rows(), null)
	tables.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var rolled := UI.label("")
	rolled.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	rolled.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var table_result := {"r": {}}
	var roll := func(_v: Variant = null) -> void:
		table_result["r"] = AtlasMeet.from_table(p_cid, str(UI.option_value(tables)))
		rolled.text = CampaignTableRoll.summary(table_result["r"]) if not (table_result["r"] as Dictionary).is_empty() else I18n.t("There are no encounter tables yet.")
	var tabs := AppTabPages.new()
	tabs.custom_minimum_size = UI.sv(560, 420)
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var hint := UI.muted(I18n.t("Nothing prepared yet. Prepare encounters in the card of the world map under “Encounters on the road”."), true)
	hint.visible = mine.is_empty()
	var pages: Array = [["prepared", I18n.t("Prepared"), "list-checks", UI.vbox([hint, list], 8)], ["generator", I18n.t("Generator"), "wand-sparkles", gen],
		["table", I18n.t("Table"), "dices", UI.vbox([UI.hbox([UI.expand(tables, true, false), UI.button(I18n.t("Roll"), "dices", roll)], 6), rolled], 10)]]
	for p: Array in pages:
		tabs.add_page(str(p[0]), str(p[1]), str(p[2]), UI.margin(p[3], 10))
	tabs.select("generator" if fits.is_empty() else "prepared")
	if not mine.is_empty():
		list.select(0)
	if tables.item_count > 0:
		roll.call()
	else:
		rolled.text = I18n.t("There are no encounter tables yet.")
	var done := func() -> void:
		match tabs.current_key():
			"prepared": pick["result"] = AtlasMeet.as_result(mine[list.get_selected_items()[0]]) if not list.get_selected_items().is_empty() else {}
			"generator": pick["result"] = gen.result
			"table": pick["result"] = table_result["r"]
		if not (pick["result"] as Dictionary).is_empty():
			cb.call(pick["result"])
	var dlg := UI.dialog(owner, I18n.t("What happens here?"), tabs, done, I18n.t("It happens"), 600, 520)
	list.item_activated.connect(func(_i: int) -> void:
		done.call()
		dlg.queue_free())
	return dlg


## The generator alone in a dialog. cb.call(result).
static func create(owner: Node, p_cid: String, cb: Callable) -> AcceptDialog:
	var gen := AtlasMeetPanel.new().setup(p_cid)
	gen.custom_minimum_size = UI.sv(520, 400)
	return UI.dialog(owner, I18n.t("New encounter"), gen, func() -> void: cb.call(gen.result), I18n.t("Keep it"), 560, 480)
