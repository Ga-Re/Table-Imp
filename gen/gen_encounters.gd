class_name GenEncounters
extends VBoxContainer
## Generators → "Encounters" tab (enemiestab, wave 9 — before, these were two tabs of the retired Enemies view):
## a segmented switch between the random encounter generator (EncounterPanel: party from the campaign, SRD 5.2
## XP budgets, lock / reroll, add to scene, Roll loot, save as note) and the random encounter tables
## (EncounterTablesPanel: edit, roll, add to scene, open the roll in the generator).
## Both panels are created the first time they are needed (nothing is built while the tab was never opened).
##
##   open({section = "encounter", campaign_id, scene_id, party_level, party_size, group_id})
##   open({section = "tables", table_id})
##   open({section = "travel"})       encounters on a journey, friendly ones too (AtlasMeetPanel, atlas/)

## [id, English label (translated at display), icon]
const SECTIONS := [["encounter", "Random encounter", "dices"], ["tables", "Encounter tables", "table"], ["travel", "On the road", "route"]]
const SETTING := "gen_encounters"

## Returns the "Notes go to" campaign of the Generators view ("Save as note"; also the generator's first party).
var note_campaign: Callable = Callable()

var _section := ""
var _buttons: Dictionary = {}          # section id -> Button
var _host: Control
var _gen: EncounterPanel
var _tables: EncounterTablesPanel
var _travel: AtlasMeetPanel
var _pending: Dictionary = {}


func _init() -> void:
	add_theme_constant_override("separation", UI.s(12))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	var group := ButtonGroup.new()
	var seg := UI.hbox([], 2)
	for def: Array in SECTIONS:
		var b := Button.new()
		b.theme_type_variation = "Nav"
		b.text = I18n.t(str(def[1]))
		b.icon = UI.icon(str(def[2]), 16)
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.pressed.connect(show_section.bind(str(def[0])))
		_buttons[def[0]] = b
		seg.add_child(b)
	var seg_panel := UI.panel(seg, "")
	seg_panel.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.BG, 9, AppTheme.BORDER, 1, 3, 3))
	seg_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var hint := UI.muted(I18n.t("Enemies come from the compendium: Monsters, with your own enemies."), true)  # wraps, never cut
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var to_bestiary := UI.button(I18n.t("Open monsters"), "skull", func() -> void: App.navigate("compendium", {"type": "monster"}), "Flat")
	add_child(UI.hbox([seg_panel, hint, to_bestiary], 8))
	_host = Control.new()
	_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_host)
	if not _pending.is_empty():
		var p := _pending
		_pending = {}
		open(p)


## Shows the last used section (called when the Generators tab "Encounters" is shown).
func activate() -> void:
	if not is_node_ready():
		return
	if _section.is_empty():
		var saved := str(App.get_setting(SETTING, "encounter"))
		show_section(saved if saved in ["tables", "travel"] else "encounter")


## Navigation: {section = "encounter" | "tables", …} (see the header).
func open(args: Dictionary) -> void:
	if not is_node_ready():
		_pending = args.duplicate()
		return
	var section := str(args.get("section", ""))
	if section == "tables" or not str(args.get("table_id", "")).is_empty():
		show_section("tables")
		if not str(args.get("table_id", "")).is_empty():
			_tables.reload(str(args["table_id"]))
		return
	if section == "travel":
		show_section("travel")
		return
	show_section("encounter")
	var setup := {}
	for k: String in ["campaign_id", "scene_id", "party_level", "party_size"]:
		if args.has(k) and not str(args[k]).is_empty():
			setup[k] = args[k]
	if not setup.is_empty():
		_gen.setup(setup)
	if not str(args.get("group_id", "")).is_empty():
		_gen.set_group(str(args["group_id"]))


## Switch between "encounter" (generator) and "tables".
func show_section(id: String) -> void:
	if not is_node_ready() or not id in ["encounter", "tables", "travel"]:
		return
	_section = id
	App.set_setting(SETTING, id)
	if id == "encounter":
		_ensure_gen()
		_gen.refresh_groups()
	elif id == "travel":
		_ensure_travel()
	else:
		_ensure_tables()
		_tables.reload()
	if _gen != null:
		_gen.visible = id == "encounter"
	if _tables != null:
		_tables.visible = id == "tables"
	if _travel != null:
		_travel.visible = id == "travel"
	for k: String in _buttons:
		(_buttons[k] as Button).set_pressed_no_signal(k == id)


func current_section() -> String:
	return _section


## The generator panel (created on demand).
func generator() -> EncounterPanel:
	_ensure_gen()
	return _gen


## The encounter tables panel (created on demand).
func tables() -> EncounterTablesPanel:
	_ensure_tables()
	return _tables


func _campaign() -> String:
	return str(note_campaign.call()) if note_campaign.is_valid() else ""


func _ensure_gen() -> void:
	if _gen != null:
		return
	_gen = EncounterPanel.new()
	_gen.note_campaign = _campaign
	_gen.visible = false
	_gen.enemy_activated.connect(func(ref: String) -> void:
		if not ref.is_empty():
			App.navigate("compendium", {"type": "monster", "ref": ref}))
	_host.add_child(UI.full_rect(_gen))
	# the party of the campaign whose notes receive the results (the running Play scene's campaign first)
	var cid := _campaign()
	if not cid.is_empty():
		_gen.setup({"campaign_id": cid})


func _ensure_travel() -> void:
	if _travel != null:
		return
	_travel = AtlasMeetPanel.new()
	_travel.setup(_campaign())
	var keep := func(then: Callable) -> void:
		var cid := _campaign()
		if cid.is_empty():
			App.toast(I18n.t("Choose a campaign under “Notes go to” first."), "warning")
			return
		_travel.cid = cid                  # the party of the next enemies
		then.call(cid)
	for b: Button in [UI.primary(I18n.t("Keep for a journey"), "map", keep.bind(func(cid: String) -> void:
			App.toast(I18n.t("“%s” is prepared for journeys of this campaign.") % AtlasMeet.prepare_result(cid, _travel.result)["title"], "success"))),
		UI.button(I18n.t("Make a scene"), "film", keep.bind(func(cid: String) -> void:
			var e := AtlasMeet.prepare_result(cid, _travel.result)
			var sc := AtlasTrip.scene_for(cid, _travel.result)
			e["scene_id"] = str(sc.get("id", ""))
			Atlas.save(cid)
			App.navigate("campaigns", {"scene_id": sc.get("id", "")}))),
		UI.button(I18n.t("Save as note"), "notebook-pen", keep.bind(func(cid: String) -> void:
			Notes.create_note(cid, AtlasMeet.title_of(_travel.result), {"body": str(_travel.result["text"])})
			App.toast(I18n.t("Saved as a note."), "success"))),
		UI.button(I18n.t("Copy"), "copy", func() -> void:
			DisplayServer.clipboard_set("# %s\n\n%s" % [AtlasMeet.title_of(_travel.result), _travel.result["text"]])
			App.toast(I18n.t("Copied."), "success"))]:
		_travel.buttons.add_child(b)
	_host.add_child(UI.full_rect(_travel))


func _ensure_tables() -> void:
	if _tables != null:
		return
	_tables = EncounterTablesPanel.new()
	_tables.visible = false
	_tables.party_levels = func() -> Array:
		_ensure_gen()
		return _gen.party_levels()
	_tables.campaign_id = func() -> String:
		_ensure_gen()
		return _gen.campaign_id()
	_tables.open_in_generator.connect(func(groups: Array) -> void:
		show_section("encounter")
		_gen.show_groups(groups))
	_host.add_child(UI.full_rect(_tables))
