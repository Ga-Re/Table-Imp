class_name PlayLoot
extends VBoxContainer
## Loot in Play (December 2026): the GM clicks "Loot" on a defeated monster (token menu, group menu, Generators tab
## of the dock) — the monster's loot table (LootTables.table_for: token → monster → rule) is rolled and shown here.
## Nothing happens by itself: no table = no loot (the GM can pick a table by hand), and every follow-up is a button:
## coins to the party purse, an item to a character's sheet, show on the player display, write to the session log.
##
##   PlayLoot.loot_tokens(owner, [token ids])         PlayLoot.loot_defeated(owner)
##   PlayLoot.roll_table(owner, table_id, title := "")   PlayLoot.scene_treasure(owner)
##   PlayLoot.defeated() -> Array of token dicts that can be looted (defeated, not yet looted, no PC / party side)
##   PlayLoot.open(owner, result, {tokens: [ids]}) -> AcceptDialog

var result: Dictionary = {}
var _opts: Dictionary = {}
var _card: GenCard
var _hidden: Dictionary = {}      # item row index -> true (not shown on the TV)
var _receipt: Dictionary = {}
var _given: Dictionary = {}       # item row index -> character name
var _items_box: VBoxContainer
var _logged := false


# ================================================================ who can be looted

## Down: its combatant is marked dead, or it has hit points and they are at 0.
static func is_defeated(t: Dictionary) -> bool:
	var c: Dictionary = Play.initiative.find_by_token(str(t.get("id", "")))
	if not c.is_empty():
		return bool(c.get("dead", false)) or Store.i(c.get("hp", 1)) <= 0
	return Store.i(t.get("hp_max", 0)) > 0 and Store.i(t.get("hp", 0)) <= 0


static func can_loot(t: Dictionary) -> bool:
	return str(t.get("kind", "")) in ["monster", "npc"]


## Defeated creatures of the shown level that were not looted yet.
static func defeated() -> Array:
	var out: Array = []
	for t: Variant in Play.tokens():
		var d: Dictionary = t
		if can_loot(d) and is_defeated(d) and not bool(d.get("looted", false)) and JournalHp.side_of({"kind": str(d.get("kind", "")), "disposition": str(d.get("disposition", ""))}) != "party":
			out.append(d)
	return out


## What LootTables needs to know about a token.
static func who(t: Dictionary) -> Dictionary:
	return {"name": str(t.get("name", "?")), "creature_id": str(t.get("creature_id", "")), "compendium_id": str(t.get("compendium_id", "")),
		"loot_table": str(t.get("loot_table", ""))}

# ================================================================ entry points

static func loot_defeated(owner: Node) -> AcceptDialog:
	var ids: Array = []
	for t: Dictionary in defeated():
		ids.append(str(t["id"]))
	if ids.is_empty():
		App.toast(I18n.t("Nobody to loot: no defeated creature that was not looted yet."), "info")
		return null
	return loot_tokens(owner, ids)


## Rolls the loot of these tokens and shows it. Tokens without a table drop nothing; when none has one, the GM can
## pick a table by hand.
static func loot_tokens(owner: Node, token_ids: Array) -> AcceptDialog:
	var whos: Array = []
	var ids: Array = []
	for id: Variant in token_ids:
		var t := Play.find_token(str(id))
		if not t.is_empty() and can_loot(t):
			whos.append(who(t))
			ids.append(str(id))
	if whos.is_empty():
		return null
	var p := LootTables.parts_for(whos)
	var parts: Array = p["parts"]
	var without: PackedStringArray = p["without"]
	if parts.is_empty():
		return _ask_table(owner, whos, ids)
	var res := LootTables.roll(null, {"parts": parts})
	if not without.is_empty():
		res["warning"] = I18n.t("No loot table, so nothing found: %s") % ", ".join(_unique(without))
	return open(owner, res, {"tokens": ids})


static func _unique(names: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	for n: String in names:
		var b := LootTables._base_name(n)
		if not out.has(b):
			out.append(b)
	return out


## No table at all: say so and offer the tables.
static func _ask_table(owner: Node, whos: Array, ids: Array) -> AcceptDialog:
	var names := PackedStringArray()
	for w: Dictionary in whos:
		names.append(str(w["name"]))
	var tables := LootTables.list()
	var box := UI.vbox([], 10)
	var who_text := ", ".join(_unique(names))
	box.add_child(UI.paragraph(I18n.t("%s has no loot table, so there is nothing to find.") % who_text))
	if tables.is_empty():
		box.add_child(UI.muted(I18n.t("Make loot tables under Generators → Loot tables and give them to monsters."), true))
		return UI.dialog(owner, I18n.t("Loot"), box, Callable(), I18n.t("Close"), 420, 0)
	var items: Array = []
	for t: Dictionary in tables:
		items.append([str(t["name"]), str(t["id"])])
	var opt := UI.option(items, str(tables[0]["id"]))
	opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(UI.form_row(I18n.t("Roll on"), opt, 90))
	box.add_child(UI.muted(I18n.t("This is for now only. To always use a table, give it to the monster under Generators → Loot tables."), true))
	return UI.dialog(owner, I18n.t("Loot"), box, func() -> void:
		var t := LootTables.get_table(str(UI.option_value(opt)))
		if t.is_empty():
			return
		var parts: Array = []
		var seen := {}
		for w: Dictionary in whos:
			var b := LootTables._base_name(str(w["name"]))
			if not seen.has(b):
				seen[b] = parts.size()
				parts.append({"name": b, "count": 0, "rows": t["rows"]})
			parts[int(seen[b])]["count"] = int(parts[int(seen[b])]["count"]) + 1
		open(owner, LootTables.roll(null, {"parts": parts}), {"tokens": ids}), I18n.t("Roll"), 420, 0)


## A table rolled directly (dock, scene treasure).
static func roll_table(owner: Node, table_id: String, title: String = "") -> AcceptDialog:
	var t := LootTables.get_table(table_id)
	if t.is_empty():
		App.toast(I18n.t("This table no longer exists."), "warning")
		return null
	var o := {}
	if not title.is_empty():
		o["name"] = title
	return open(owner, LootTables.roll(t, o), {})


## The treasure of the running scene (scene.loot_table), "" when the scene has none.
static func scene_table() -> String:
	var id := str(Play.active_scene().get("loot_table", ""))
	return id if not id.is_empty() and not LootTables.get_table(id).is_empty() else ""


static func scene_treasure(owner: Node) -> AcceptDialog:
	var id := scene_table()
	if id.is_empty():
		App.toast(I18n.t("This scene has no treasure. Choose a loot table on the scene's page."), "info")
		return null
	return roll_table(owner, id, I18n.t("Treasure: %s") % str(Play.active_scene().get("title", "")))


static func open(owner: Node, res: Dictionary, opts: Dictionary = {}) -> AcceptDialog:
	var panel := PlayLoot.new()
	panel.custom_minimum_size = UI.sv(560, 420)
	var dlg := UI.dialog(owner, I18n.t("Loot"), panel, Callable(), I18n.t("Done"), 600, 0)
	panel.setup(res, opts)
	return dlg

# ================================================================ the window

func _init() -> void:
	add_theme_constant_override("separation", UI.s(10))


func setup(res: Dictionary, opts: Dictionary = {}) -> void:
	_opts = opts.duplicate()
	UI.clear(self)
	_card = GenCard.new()
	_receipt = _opts.get("receipt", {})
	_card.compact = not _receipt.is_empty()
	_card.reroll_field.connect(func(key: String) -> void: _show(GenEngine.reroll(result, key)))
	_card.lock_changed.connect(func(key: String, on: bool) -> void:
		GenEngine.set_locked(result, key, on)
		_card.show_result(result))
	var reroll := UI.button(I18n.t("Re-roll"), "refresh-cw", func() -> void: _show(GenEngine.reroll(result)), "", I18n.t("New values for every field that is not locked"))
	var purse := UI.button(I18n.t("Coins to the party purse"), "plus", Callable(), "Flat", I18n.t("Puts the coins into the purse of the running campaign"))
	reroll.visible = _receipt.is_empty()
	purse.disabled = bool(_receipt.get("paid", false))
	purse.pressed.connect(func() -> void:
		_to_purse()
		purse.disabled = bool(_receipt.get("paid", false)))
	var tv := UI.button(I18n.t("Show on the player display"), "tv", show_on_tv, "Flat", I18n.t("Shows the loot to the players. Rows you switched off below stay yours."))
	var log := UI.button(I18n.t("Write to the session log"), "notebook-pen", write_log, "Flat", I18n.t("Keeps what was found in the log of this session"))
	var copy := UI.icon_button("copy", I18n.t("Copy as Markdown"), func() -> void: GenActions.copy(result))
	_items_box = UI.vbox([], 4)
	var sc := UI.scroll(UI.vbox([_card, UI.section(I18n.t("Hand out"), _items_box)], 12))
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(UI.flow([reroll, purse, tv, log, copy], 6))
	add_child(sc)
	_show(res)
	_mark_looted()


func _to_purse() -> void:
	if _receipt.is_empty():
		GenActions.to_purse(result, _campaign())
		return
	if _receipt.get("paid", false):
		return
	# Keep valuables already handed to a character out of the party purse.
	var transfer := result.duplicate(true)
	var items: Array = GenEngine.get_field(transfer, "items").get("data", {}).get("rows", [])
	var credited := []
	for i in items.size():
		if _given.has(i):
			items[i].gp = 0
		elif GenActions.purse_item(items[i]):
			credited.append(i)
	if GenActions.to_purse(transfer, _campaign()):
		_receipt.paid = true
		for i: int in credited:
			_given[i] = I18n.t("Party purse")
			_receipt.given[str(i)] = _given[i]
		_fill_items()
		Play.mark_dirty()
		Play.save_now()


func _campaign() -> String:
	return str(Play.active_campaign().get("id", "")) if Play.is_running() else GenActions.default_campaign()


func _show(r: Dictionary) -> void:
	if r.is_empty():
		return
	if result.has("warning") and not r.has("warning"):
		r["warning"] = result["warning"]
	result = r
	_hidden.clear()
	_given.clear()
	for i: String in _receipt.get("given", {}):
		_given[int(i)] = _receipt.given[i]
	_card.show_result(r)
	_fill_items()


func rows() -> Array:
	var f := GenEngine.get_field(result, "items")
	return (f.get("data", {}) as Dictionary).get("rows", []) if f.get("data") is Dictionary else []


func _mark_looted() -> void:
	var any := false
	for id: Variant in _opts.get("tokens", []):
		var t := Play.find_token(str(id))
		if not t.is_empty() and not bool(t.get("looted", false)):
			t["looted"] = true
			any = true
	if any:
		Play.mark_dirty()


## One line per item: on the TV or not, and "Give to …".
func _fill_items() -> void:
	UI.clear(_items_box)
	var list := rows()
	if list.is_empty():
		_items_box.add_child(UI.muted(I18n.t("No items in this loot."), true))
		return
	var party: Array = CampaignOps.present_of(_campaign()) if not _campaign().is_empty() else []
	for i in list.size():
		var row: Dictionary = list[i]
		var show := UI.check("", not _hidden.has(i), func(on: bool) -> void:
			if on:
				_hidden.erase(i)
			else:
				_hidden[i] = true)
		show.tooltip_text = I18n.t("Shown to the players (player display and log)")
		var q := int(row.get("qty", 1))
		var name := UI.label(("%s ×%d" % [row.get("name", ""), q]) if q > 1 else str(row.get("name", "")))
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		name.clip_text = true
		name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var give := UI.button(I18n.t("→ %s") % str(_given[i]) if _given.has(i) else I18n.t("Give to …"), "user-plus", Callable(), "Flat",
			I18n.t("Puts this item into the equipment of a character"))
		give.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		give.disabled = party.is_empty() or _given.has(i)
		give.pressed.connect(func() -> void:
			var items: Array = []
			for ch: Dictionary in party:
				items.append([str(ch.get("name", "?")), "user", func() -> void: give_to(i, ch)])
			UI.context_menu(self, items))
		_items_box.add_child(UI.hbox([show, name, give], 6))
	if party.is_empty():
		_items_box.add_child(UI.muted(I18n.t("“Give to …” needs a running campaign with characters."), true))


## Puts item row i into the equipment of a character (by its name: a rules or Compendium item when it matches).
func give_to(i: int, ch: Dictionary) -> bool:
	var list := rows()
	if i < 0 or i >= list.size() or _given.has(i) or _receipt.get("given", {}).has(str(i)):
		return false
	var row: Dictionary = list[i]
	var r := SheetService.add_item_by_name(ch, str(row.get("name_en", row.get("name", ""))), maxi(1, int(row.get("qty", 1))))
	if not bool(r.get("ok", false)):
		# a free item with the shown name when the English name was refused
		r = SheetService.add_item_by_name(ch, str(row.get("name", "")), maxi(1, int(row.get("qty", 1))))
	if not bool(r.get("ok", false)):
		App.toast(str(r.get("error", I18n.t("This character has no sheet that takes items."))), "warning")
		return false
	_given[i] = str(ch.get("name", "?"))
	if not _receipt.is_empty():
		_receipt.given[str(i)] = _given[i]
		Play.mark_dirty()
		Play.save_now()
	App.toast(I18n.t("%s now has: %s") % [str(ch.get("name", "?")), str(row.get("name", ""))], "success")
	_fill_items()
	return true


## The loot as Markdown for the players: coins and the rows that are switched on (links stay links).
func player_md() -> String:
	var lines := PackedStringArray()
	var coins := GenEngine.field_text(result, "coins")
	if not coins.is_empty() and coins != I18n.t("No coins"):
		lines.append("- " + coins)
	var f := GenEngine.get_field(result, "items")
	var items: Array = f.get("items", [])
	var list := rows()
	for i in items.size():
		if _hidden.has(i):
			continue
		var line := str(items[i])
		# values are the GM's knowledge: the players see what it is, not what it is worth
		var cut := line.find(" — ")
		if cut > 0:
			line = line.substr(0, cut)
		lines.append("- " + (LootTables.link_line(line, list[i]) if i < list.size() else line))
	return "\n".join(lines)


func show_on_tv() -> void:
	var md := player_md()
	if md.is_empty():
		App.toast(I18n.t("Nothing to show: no coins and every item is switched off."), "info")
		return
	if not Play.is_player_window_open():
		App.toast(I18n.t("The player display is not open."), "info")
		return
	Play.show_handout({"title": I18n.t("Loot"), "text": "## %s\n\n%s" % [I18n.t("Loot"), md]})


func write_log() -> void:
	var md := player_md().replace("\n- ", ", ").trim_prefix("- ")
	if md.is_empty():
		App.toast(I18n.t("Nothing to write: no coins and every item is switched off."), "info")
		return
	var e: Dictionary = Play.journal.event("loot", [md], {"tokens": _opts.get("tokens", [])})
	if e.is_empty():
		App.toast(I18n.t("No session is running, so there is no log to write to."), "info")
		return
	_logged = true
	App.toast(I18n.t("Written to the session log."), "success")
