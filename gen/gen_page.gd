class_name GenPage
extends HSplitContainer
## One generator in the Generators view: left its options and lists with "Generate", right the result with its actions.
## Every roll goes into the history (GenHistory); one line rolled again or locked changes the entry it belongs to.
##
##   GenPage.new().setup("npc", ["npc"], [form rows], func() -> Array: return ["npc", {…}], campaign)

signal shown(result: Dictionary)
signal adjust(kind: String)

const LABEL := 82.0

var key := ""
var kinds: Array = []                        # what of the history belongs here (GenHistory.kind_of)
var opts := Callable()                       # -> [kind, options]
var campaign := Callable()                   # -> id of the campaign that notes go to
var result: Dictionary = {}
var card: Control                            # GenCard or GenNamesCard
var form: VBoxContainer
var bar: HFlowContainer
var below: VBoxContainer                     # under the lists: more of this generator
var _save: Button


func setup(p_key: String, p_kinds: Array, rows: Array, p_opts: Callable, p_campaign: Callable) -> GenPage:
	key = p_key
	kinds = p_kinds
	opts = p_opts
	campaign = p_campaign
	split_offset = UI.s(318)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	form = UI.vbox(rows, 8)
	var lists := GenListsBox.new().setup(kinds)
	lists.adjust.connect(func(k: String) -> void: adjust.emit(k))
	below = UI.vbox([], 6)
	var inner := UI.vbox([UI.section(I18n.t("Options"), form), UI.sep(), UI.section(I18n.t("Lists##gen"), lists), below], 12)
	inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sc := UI.scroll(UI.margin(inner, 0, 0, 0))
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var make := UI.primary(I18n.t("Generate"), "dices", generate)
	make.name = "Generate"
	make.tooltip_text = I18n.t("New result with all fields")
	var left := UI.panel(UI.vbox([sc, make], 10), "Card")
	left.custom_minimum_size.x = UI.s(306)   # option texts such as "Matching the species" stay whole
	add_child(left)
	if key == "names":
		card = GenNamesCard.new()
	else:
		var c := GenCard.new()
		c.bare = true
		c.reroll_field.connect(func(f: String) -> void:
			var r := GenEngine.reroll(result, f)
			if not GenHistory.update(str(result.get(GenHistory.ID, "")), r):
				GenHistory.add(r)
			show_result(r))
		c.lock_changed.connect(func(f: String, on: bool) -> void:
			GenEngine.set_locked(result, f, on)
			GenHistory.update(str(result.get(GenHistory.ID, "")), result)
			c.show_result(result))
		card = c
	card.set("deleted", _after_delete)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar = UI.flow([UI.button(I18n.t("Re-roll"), "refresh-cw", reroll, "", I18n.t("New values for every field that is not locked"))], 6)
	if key == "names":
		bar.add_child(UI.button(I18n.t("Copy all"), "copy", func() -> void:
			DisplayServer.clipboard_set("\n".join((card as GenNamesCard).names()))
			App.toast(I18n.t("Copied to the clipboard."), "success"), "Flat"))
	else:
		bar.add_child(UI.button(I18n.t("Copy"), "copy", func() -> void: GenActions.ask_copy(self, result), "Flat", I18n.t("Copy as Markdown")))
	_save = UI.button(I18n.t("Save as note"), "notebook-pen", func() -> void: GenActions.save_note(result, str(campaign.call())), "Flat")
	_save.name = "Save"
	bar.add_child(_save)
	if key != "names":
		bar.add_child(UI.button(I18n.t("Add to scene"), "drama", func() -> void: GenActions.add_to_scene(self, result), "Flat",
			I18n.t("Adds the result as a note to the scene running in Play, or to a scene you choose. An NPC also becomes a real NPC.")))
	var body := UI.scroll(UI.margin(card, 0, 0, 0))
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var right := UI.panel(UI.vbox([body, UI.sep(), bar], 10), "Card")
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.custom_minimum_size.x = UI.s(300)
	add_child(right)
	return self


## A button or text under the lists.
func put_below(c: Control) -> void:
	if c is Button:
		c.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	below.add_child(c)


## A new roll with the options as they are.
func generate() -> void:
	var ko: Array = opts.call()
	if (ko[1] as Dictionary).is_empty() and str(ko[0]).is_empty():
		return
	_take(GenEngine.names_result(ko[1]) if str(ko[0]) == "names" else GenEngine.generate(str(ko[0]), ko[1]))


func reroll() -> void:
	if result.is_empty() or key == "names":
		generate()
	else:
		_take(GenEngine.reroll(result))


## A fresh roll: into the history and on the card.
func _take(r: Dictionary) -> void:
	if not r.is_empty():
		GenHistory.add(r)
		show_result(r)


func show_result(r: Dictionary) -> void:
	result = r
	card.call("show_result", r)
	_save.text = GenActions.save_label(r)
	shown.emit(r)


## Shown for the first time: what was rolled last here, else something new.
func wake() -> void:
	if result.is_empty():
		var e := GenHistory.latest(kinds)
		if e.is_empty():
			generate()
		else:
			show_result(GenHistory.result_of(e))


func _after_delete() -> void:
	var e := GenHistory.latest(kinds)
	if not e.is_empty():
		show_result(GenHistory.result_of(e))


## Item names may have changed: the texts of the result are written anew.
func refresh() -> void:
	if not result.is_empty():
		show_result(result)
