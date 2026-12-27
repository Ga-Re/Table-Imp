class_name LibPrepZones
extends LibPrepMask
## Parked step of "Prepare map" (LibPrepareDialog, PARKED): what every place of the picture is (MapPrep.KINDS), painted on the window's zone mask.
##
## Select and Magic wand make a SELECTION, a click on a kind gives it that kind. Brush and Polygon paint with the chosen
## kind, the eraser sets nothing. Where nothing is set yet, Select picks a ready area of the suggestion.
## SUGGESTION: computed on this Mac by a worker (ZoneSuggest) when the step opens; it fills the mask only when there are no
## zones yet. Unsure areas are hatched and listed for checking. Nothing is saved before Done.

const LIST_MAX := 8

## What a kind is meant for (index = kind; English, translated at display).
const TIPS: Array[String] = [
	"Nothing is set here",
	"Open sky: forest, street, courtyard",
	"Rooms and corridors",
	"Solid rock or earth around rooms and caves",
	"Roofed but open at the sides: awning, bridge, treetops",
	"A hole knocked through a wall: no wall is made here",
]

enum { IDLE, RUNNING, READY, FAILED }

## Unsure areas, largest first.
var unsure: Array[Dictionary] = []
var analysis := IDLE
var suggestion: Dictionary = {}
var surround := 0                    # the answer to "What surrounds the rooms?"
var applied := false                 # the mask came from the suggestion of this window

var _panel_has := false              # _has when the panel was built
var _offered := false


func _init(p_dlg: LibPrepareDialog) -> void:
	super(p_dlg)
	first_kind = MapPrep.INTERIOR
	kind = first_kind


func mask() -> Image:
	return dlg.mask


func layer() -> ZoneMaskLayer:
	return dlg.layer


func last_number() -> int:
	return MapPrep.KINDS.size() - 1


func tint_of(value: int) -> Color:
	return MapPrep.KINDS[value]["tint"]


func any_set() -> bool:
	return dlg.has_zones()


func step_name(what: String) -> String:
	return {"set": "Set zone", "paint": "Paint zone", "erase": "Erase zone"}[what]


func extra() -> Dictionary:
	return {"applied": applied, "surround": surround}


func put_extra(state: Dictionary) -> void:
	applied = state["applied"]
	surround = state["surround"]


func label() -> String:
	return "Zones"


func enter() -> void:
	dlg.show_walls(false)
	dlg.show_zones(1.0)
	_analyse()
	_offer()
	_recount()


# ================================================================ tools

func hint() -> String:
	match tool:
		"select":
			return I18n.t("Click an area, then choose what it is (keys 1–5, 0 = not set)")
		"brush":
			return I18n.t("Hold and drag to paint · [ ] or ⌥ + wheel: size")
		"eraser":
			return I18n.t("Hold and drag to remove zones · [ ] or ⌥ + wheel: size")
		"polygon":
			return I18n.t("Click the corners · Enter or a double-click closes · Backspace: one back")
		"wand":
			return I18n.t("Click a surface: everything of a similar colour is selected, then choose what it is")
	return ""


# ================================================================ mask changes (one undo step each)

func _count() -> void:
	unsure.clear()
	for a in ZoneOps.areas(dlg.mask):
		if bool(a["unsure"]):
			unsure.append(a)
	if dlg.current() != self:
		return
	if _has != _panel_has:
		dlg.refresh_panel()          # (the note "No zones could be suggested …")
	else:
		dlg.swap_part(_check_list())
		dlg.refresh()


# ================================================================ selection

func _pick(pos: Vector2) -> void:
	var t := dlg.to_texel(pos)
	var size := dlg.mask.get_size()
	wand_at = Vector2.INF
	if not Rect2i(Vector2i.ZERO, size).has_point(Vector2i(t.floor())):
		select({})
		return
	if ZoneOps.kind_at(dlg.mask, t) == MapPrep.UNSET and not suggestion.is_empty():
		var id := ZoneSuggest.label_at(suggestion, Vector2i(t.floor()), size)
		if id > 0:
			var ready := ZoneOps.area_from_bytes(ZoneSuggest.area_bytes(suggestion, id, size), size)
			select(_only_unset(ready))
			return
	select(ZoneOps.area_at(dlg.mask, t))


## "Correct": the kind of an unsure area is right.
func confirm_area(a: Dictionary) -> void:
	_begin()
	_painted(ZoneOps.set_area(dlg.mask, a, int(a["kind"]), false))
	_commit("Confirm zone")
	select({})
	dlg.refresh_panel()


func confirm_all() -> void:
	var kinds := dlg.mask.duplicate() as Image
	kinds.convert(Image.FORMAT_R8)
	kinds.convert(Image.FORMAT_RGB8)
	select({})
	_set_mask("Confirm all zones", kinds, {})
	dlg.refresh_panel()


func show_area(a: Dictionary) -> void:
	if tool != "select":
		dlg.set_tool("select")
	select(a)
	var r := Rect2(a["rect"])
	var box := Rect2(dlg.texel_to_map(r.position), Vector2.ZERO)
	for c: Vector2 in [r.end, Vector2(r.end.x, r.position.y), Vector2(r.position.x, r.end.y)]:
		box = box.expand(dlg.texel_to_map(c))
	dlg.zoom_to(box)
	dlg.refresh_panel()


# ================================================================ suggestion

func _analyse() -> void:
	if analysis != IDLE:
		return
	analysis = RUNNING
	var path := Library._image_path(Library.get_item(dlg.item_id))
	var ref: WeakRef = weakref(self)
	Store.spawn(LibPrepZones._work.bind(path, ref), "Suggest zones")


## Worker: decode the picture, find the zones, keep a small copy for the wand.
static func _work(path: String, ref: WeakRef) -> void:
	var im: Image = LibImport.load_image(path) if not path.is_empty() else null
	var res := {}
	if im != null and not im.is_empty():
		res = ZoneSuggest.run(im)
		if im.is_compressed():
			im.decompress()
		ZoneSeg.to_rgb(im)
		ZoneSeg.fit(im)
	(func() -> void:
		var me: LibPrepZones = ref.get_ref()
		if me != null and is_instance_valid(me.dlg):
			me._analysed(res, im)).call_deferred()


func _analysed(res: Dictionary, im: Image) -> void:
	analysis = READY if not res.is_empty() else FAILED
	suggestion = res
	small = im if not res.is_empty() else null
	if dlg.current() == self:
		_offer()
		dlg.refresh_panel()


func has_suggestion() -> bool:
	return not suggestion.is_empty() and str(suggestion["status"]) != "none"


## The first suggestion fills an empty mask by itself.
func _offer() -> void:
	if _offered or analysis != READY:
		return
	_offered = true
	if has_suggestion() and not dlg.has_zones() and _before == null:
		_apply(0, "Suggest zones", true)


## auto: it comes by itself; an outline the user is drawing meanwhile stays.
func _apply(p_surround: int, label: String, auto: bool = false) -> void:
	if not auto:
		cancel_gesture()
	select({})
	_set_mask(label, ZoneSuggest.to_mask(suggestion, dlg.mask.get_size(), p_surround), {"applied": true, "surround": p_surround}, auto)
	dlg.refresh_panel()


func suggest_again() -> void:
	if has_suggestion():
		_apply(surround, "Suggest zones")


## The answer to "What surrounds the rooms?": only what still is as suggested changes.
func set_surround(k: int) -> void:
	if k == surround or not has_suggestion():
		return
	cancel_gesture()
	select({})
	var size := dlg.mask.get_size()
	var from := ZoneSuggest.to_mask(suggestion, size, surround).get_data()
	var to := ZoneSuggest.to_mask(suggestion, size, k).get_data()
	var cur := dlg.mask.get_data()
	if cur != from:
		var w := size.x * 3
		for y in size.y:
			var at := y * w
			if cur.slice(at, at + w) == from.slice(at, at + w):
				continue
			for i in range(at, at + w, 3):
				if cur[i] != from[i] or cur[i + 1] != from[i + 1]:
					to[i] = cur[i]
					to[i + 1] = cur[i + 1]
	_set_mask("What surrounds the rooms", Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGB8, to), {"applied": true, "surround": k})
	dlg.refresh_panel()


# ================================================================ input

# ================================================================ panel

func build_panel(panel: SePanel) -> void:
	_panel_has = _has
	var def := {}
	for d: Dictionary in tools():
		if d["id"] == tool:
			def = d
	if def.is_empty():
		return
	var info := ""
	match tool:
		"select":
			info = I18n.t("Click an area on the map, then choose what it is.")
		"brush":
			info = I18n.t("Paints the chosen kind over the map.")
		"polygon":
			info = I18n.t("Fills an outline with the chosen kind.")
		"wand":
			info = I18n.t("Selects a surface by its colour, for example a floor or a meadow.")
		"eraser":
			info = I18n.t("Removes zones: nothing is set there afterwards.")
	panel.set_head(str(def["icon"]), str(def["label"]), info)
	var body := panel.body
	if analysis == RUNNING:
		body.add_child(_status_row())
	elif analysis == FAILED:
		body.add_child(_note("triangle-alert", I18n.t("The picture could not be examined, so there is no suggestion. The magic wand does not work here either.")))
	elif not has_suggestion() and not _has:
		body.add_child(_note("info", I18n.t("No zones could be suggested for this map. Click an area with Select, use the magic wand, or paint the zones yourself.")))
	if applied and ZoneSuggest.asks_surround(suggestion):
		body.add_child(_surround_box())
	var form := _tool_form()
	if form != null:
		body.add_child(form)
	if tool != "eraser":
		body.add_child(_kind_list())
	body.add_child(_check_list())
	if has_suggestion():
		var again := UI.button(I18n.t("Suggest zones again"), "sparkles", suggest_again, "", I18n.t("Replaces all zones with the suggestion. You can undo it."))
		again.name = "SuggestAgain"
		body.add_child(again)


func _status_row() -> Control:
	var box := busy_row(I18n.t("Looking for zones on the map …"))
	box.name = "Suggesting"
	return box


func _surround_box() -> Control:
	var group := ButtonGroup.new()
	var row := UI.flow([], 6)
	for k: int in [MapPrep.ROCK, MapPrep.OUTSIDE]:
		var c := UI.chip(I18n.t(str(MapPrep.KINDS[k]["label"])), surround == k)
		c.name = "Surround_" + str(MapPrep.KINDS[k]["key"])
		c.button_group = group
		c.pressed.connect(set_surround.bind(k))
		row.add_child(c)
	var q := UI.label(I18n.t("What surrounds the rooms?"))
	q.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var box := UI.panel(UI.margin(UI.vbox([q, row], 8), 8), "Inset")
	box.name = "Surround"
	return box


func _swatch(k: int, px: float) -> Control:
	return _swatch_of(tint_of(k), k == MapPrep.UNSET, px)


func _kind_list() -> Control:
	var box := UI.vbox([], 2)
	box.name = "Kinds"
	var picks := _selects()
	var none := picks and selection.is_empty()
	var title := I18n.t("Kind of zone")
	if picks and not none:
		title = _share_text()
	box.add_child(_small(title))
	if picks and not none and bool(selection["unsure"]):
		var ok := UI.button(I18n.t("%s is correct") % I18n.t(str(MapPrep.KINDS[int(selection["kind"])]["label"])), "check", func() -> void: confirm_area(selection))
		ok.name = "ConfirmSelection"
		box.add_child(UI.margin(ok, 0, 0, 5))
	var order: Array = [MapPrep.OUTSIDE, MapPrep.INTERIOR, MapPrep.ROCK, MapPrep.COVERED, MapPrep.BREAKTHROUGH]
	if picks:
		order.append(MapPrep.UNSET)
	for k: int in order:
		var def: Dictionary = MapPrep.KINDS[k]
		var b := Button.new()
		b.name = "Kind_" + str(def["key"])
		b.theme_type_variation = "Nav"
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.icon = UI.icon(str(def["icon"]), 16)
		b.text = I18n.t(str(def["label"]))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.set_pressed_no_signal(int(selection["kind"]) == k if picks and not none else (not picks and kind == k))
		b.disabled = none
		b.tooltip_text = I18n.t("Select an area on the map first") if none else I18n.t(str(TIPS[k]))
		b.pressed.connect(choose.bind(k))
		var n := UI.label(str(k), "Small")
		n.add_theme_color_override("font_color", AppTheme.FAINT)
		box.add_child(UI.hbox([_swatch(k, 18), b, n], 8))
	return box


func _check_list() -> Control:
	var box := UI.vbox([], 4)
	box.name = "Checks"
	if unsure.is_empty():
		if _has:
			box.add_child(UI.hbox([UI.icon_rect("check", 16, AppTheme.SUCCESS), _grow(_small(I18n.t("Nothing left to check")))], 6))
		return box
	box.add_child(UI.sep())
	var head := UI.label(I18n.t("Please check"))
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(UI.hbox([head, EdScene.badge(str(unsure.size()), AppTheme.WARNING)], 6))
	box.add_child(_small(I18n.t("The hatched areas are only a guess.")))
	for i in mini(LIST_MAX, unsure.size()):
		var a := unsure[i]
		var def: Dictionary = MapPrep.KINDS[int(a["kind"])]
		var b := UI.button(I18n.t(str(def["label"])), "", show_area.bind(a), "Flat", I18n.t("Show this area"))
		b.name = "Check%d" % i
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var share := float(a["share"]) * 100.0
		var pc := UI.label(("%d %%" % roundi(share)) if share >= 1.0 else "< 1 %", "Small")
		pc.add_theme_color_override("font_color", AppTheme.MUTED)
		var ok := UI.icon_button("check", I18n.t("%s is correct") % I18n.t(str(def["label"])), confirm_area.bind(a), 16)
		ok.name = "Correct%d" % i
		ok.focus_mode = Control.FOCUS_NONE
		box.add_child(UI.hbox([_swatch(int(a["kind"]), 14), b, pc, ok], 6))
	if unsure.size() > LIST_MAX:
		box.add_child(_small(I18n.t("and %d smaller ones") % (unsure.size() - LIST_MAX)))
	var all := UI.button(I18n.t("Confirm all"), "check-check", confirm_all, "", I18n.t("Everything hatched is right as it is"))
	all.name = "ConfirmAll"
	box.add_child(all)
	return box


