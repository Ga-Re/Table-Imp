class_name LootTables
extends RefCounted
## Loot tables (December 2026): what a defeated monster, a chest or a hoard drops.
##
## File: <workspace>/gen/loot/<id>.json
##   {id, name, notes, rows: [row], created, updated}
## A table is a list of ROWS; every row is rolled on its own: with `chance` percent it drops `amount` things.
##   row = {kind, chance (0–100), amount ("2" | "0-2" | "1d4" | "3d6x10"), …detail}
##   kind "coins"       coin ("cp" | "sp" | "ep" | "gp" | "pp")
##        "gem" / "art" value (gp step of treasure.json; 0 = any)
##        "equipment"   category ("" = any | "gear" | "weapon" | "armor" | "alchemy" | "ammo") — SRD 5.2.1 equipment
##        "consumable"  rarity ("" = any) — a potion or scroll
##        "magic"       rarity ("" = any), category ("" = any | compendium category, e.g. "weapon", "ring")
##        "entry"       href (a Compendium entry or wiki page, AppLinks link), name — this very thing
##        "wiki"        template ("" = any item template) — a random item page of the current world
##        "text"        text — anything else, as written
##        "table"       table (id) — roll on another loot table (`amount` times)
## The treasure generator's own composition is such a row list too, so it can be saved as a table.
##
## Rolling: LootTables.roll(table_or_rows, opts) -> a GenEngine "treasure" result (fields creatures?, coins, items, total;
## re-roll / lock / copy / note like every generator result). Item rows carry `href` when they are an entry of the
## Compendium or the wiki (GenCard shows them as links).
##
## Assignment (<workspace>/gen/loot_assign.json): one monster ("cmp:<id>" / "lib:<id>") → table, and rules by creature
## type / challenge → table. A token of a scene can carry its own (`loot_table`), a scene its treasure (`loot_table`).
## table_for(token) resolves token → monster → rule → "" (no loot: the GM decided "no table = no loot").

const KINDS := ["coins", "gem", "art", "equipment", "consumable", "magic", "entry", "wiki", "text", "table"]
const KIND_LABELS := {"coins": "Coins", "gem": "Gems", "art": "Art objects", "equipment": "Equipment", "consumable": "Potions & scrolls",
	"magic": "Magic items", "entry": "A certain item", "wiki": "Item of the world", "text": "Free text##loot", "table": "Other loot table"}
const KIND_ICONS := {"coins": "crown", "gem": "sparkles", "art": "image-plus", "equipment": "sword", "consumable": "scroll",
	"magic": "wand-sparkles", "entry": "link", "wiki": "book-open", "text": "pencil", "table": "dices"}
const COINS := ["cp", "sp", "ep", "gp", "pp"]
const EQUIPMENT := [["", "Any##loot"], ["gear", "Adventuring gear"], ["weapon", "Weapons"], ["armor", "Armour"], ["alchemy", "Alchemy"], ["ammo", "Ammunition"]]
const MAGIC_CATEGORIES := ["", "weapon", "armor", "potion", "ring", "rod", "scroll", "staff", "wand", "wondrous item"]
## Wiki templates whose pages count as items (category "Items").
const ITEM_TEMPLATES := ["item", "weapon", "armour", "consumable", "wondrous", "valuable"]
## Rarity weights when a row says "any rarity".
const ANY_RARITY := {"common": 55, "uncommon": 30, "rare": 11, "very rare": 3, "legendary": 1}
## A token's loot_table value that means "this one drops nothing".
const NONE := "-"
const MAX_DEPTH := 4
const MAX_ROWS := 60          # result rows of one roll (a runaway "table" row stops there)

static var _assign: Dictionary = {}
static var _assign_path := ""
static var _href_cache: Dictionary = {}
static var _href_rev := -1

# ================================================================ storage

static func dir() -> String:
	return App.ws("gen", "loot")


static func _path(id: String) -> String:
	return dir().path_join(Store.safe_filename(id) + ".json")


static func new_table(name: String) -> Dictionary:
	return {"id": Store.new_id(), "name": name, "notes": "", "rows": [], "created": Store.now_iso(), "updated": Store.now_iso()}


## A clean row of a kind with its defaults.
static func new_row(kind: String = "coins") -> Dictionary:
	var r := {"kind": kind if KINDS.has(kind) else "text", "chance": 100.0, "amount": "1"}
	match r["kind"]:
		"coins":
			r["coin"] = "gp"
			r["amount"] = "2d6"
		"gem", "art":
			r["value"] = 0
		"equipment":
			r["category"] = ""
		"consumable":
			r["rarity"] = ""
		"magic":
			r["rarity"] = ""
			r["category"] = ""
		"entry":
			r["href"] = ""
			r["name"] = ""
		"wiki":
			r["template"] = ""
		"text":
			r["text"] = ""
		"table":
			r["table"] = ""
	return r


static func clean_row(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var d: Dictionary = raw
	var r := new_row(str(d.get("kind", "text")))
	for k: String in r:
		if d.has(k):
			r[k] = d[k]
	r["chance"] = clampf(Store.f(r["chance"], 100.0), 0.0, 100.0)
	r["amount"] = str(r["amount"]).strip_edges()
	if r.has("value"):
		r["value"] = Store.i(r["value"])
	return r


static func clean_rows(raw: Variant) -> Array:
	var out: Array = []
	if raw is Array:
		for r: Variant in raw:
			var c := clean_row(r)
			if not c.is_empty():
				out.append(c)
	return out


static func _fill(d: Dictionary, fallback_id: String) -> Dictionary:
	var t := new_table(str(d.get("name", fallback_id)))
	for k: String in d:
		t[k] = d[k]
	if str(t.get("id", "")).is_empty():
		t["id"] = fallback_id
	t["rows"] = clean_rows(t.get("rows", []))
	return t


## All loot tables, sorted by name.
static func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for fn in Store.list_files(dir(), "json"):
		var d: Variant = Store.read_json(dir().path_join(fn))
		if d is Dictionary:
			out.append(_fill(d, fn.get_basename()))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


static func get_table(id: String) -> Dictionary:
	if id.is_empty():
		return {}
	var d: Variant = Store.read_json(_path(id))
	return _fill(d, id) if d is Dictionary else {}


static func name_of(id: String) -> String:
	return str(get_table(id).get("name", ""))


static func save(t: Dictionary) -> void:
	Store.ensure_dir(dir())
	t["updated"] = Store.now_iso()
	Store.write_json(_path(str(t["id"])), t)


static func create(name: String, rows: Array = []) -> Dictionary:
	var t := new_table(name)
	t["rows"] = clean_rows(rows)
	save(t)
	return t


static func delete(id: String) -> void:
	var p := _path(id)
	if FileAccess.file_exists(p):
		Store.trash(p)


static func duplicate_table(id: String) -> Dictionary:
	var src := get_table(id)
	if src.is_empty():
		return {}
	var t := src.duplicate(true)
	t["id"] = Store.new_id()
	t["name"] = I18n.t("%s (copy)") % str(src["name"])
	t["created"] = Store.now_iso()
	save(t)
	return t


## Starting rows of the treasure generator's own composition and of a new table.
static func default_rows() -> Array:
	var rows: Array = []
	var add := func(kind: String, amount: String, chance: float, extra: Dictionary = {}) -> void:
		var r := new_row(kind)
		r["amount"] = amount
		r["chance"] = chance
		for k: String in extra:
			r[k] = extra[k]
		rows.append(r)
	add.call("coins", "3d6", 100.0, {"coin": "gp"})
	add.call("coins", "4d6", 60.0, {"coin": "sp"})
	add.call("gem", "0-2", 100.0)
	add.call("art", "1", 20.0)
	add.call("equipment", "0-2", 100.0)
	add.call("consumable", "1", 30.0, {"rarity": "common"})
	add.call("magic", "1", 10.0, {"rarity": "uncommon"})
	return rows


## Three example tables for a first start (returns the first).
static func create_examples() -> Dictionary:
	var mk := func(kind: String, amount: String, chance: float, extra: Dictionary = {}) -> Dictionary:
		var r := new_row(kind)
		r["amount"] = amount
		r["chance"] = chance
		for k: String in extra:
			r[k] = extra[k]
		return r
	var first := create(I18n.t("Pockets of a bandit"), [mk.call("coins", "2d6", 100.0, {"coin": "sp"}), mk.call("coins", "1d6", 40.0, {"coin": "gp"}),
		mk.call("equipment", "1", 35.0, {"category": "gear"}), mk.call("consumable", "1", 8.0, {"rarity": "common"})])
	create(I18n.t("Beast (nothing of worth)"), [mk.call("text", "1", 60.0, {"text": I18n.t("Usable hide or trophy")}), mk.call("gem", "1", 5.0, {"value": 15})])
	create(I18n.t("Chest of a small hoard"), [mk.call("coins", "4d6x10", 100.0, {"coin": "gp"}), mk.call("coins", "3d6x10", 100.0, {"coin": "sp"}),
		mk.call("gem", "1d4", 70.0), mk.call("art", "1d2", 40.0), mk.call("consumable", "1d2", 60.0), mk.call("magic", "1", 35.0, {"rarity": "uncommon"})])
	return first

# ================================================================ amounts

## "2", "0-2" / "0–2", dice ("1d4", "2W6", "3d6x10"). "" counts as 1.
static func valid_amount(s: String) -> bool:
	var t := s.strip_edges()
	if t.is_empty() or t.is_valid_int():
		return true
	if not _range(t).is_empty():
		return true
	return GenEngine.valid_dice(t)


static func _range(t: String) -> Array:
	var u := t.replace("–", "-").replace("—", "-").replace(" ", "")
	var p := u.split("-")
	if p.size() == 2 and p[0].is_valid_int() and p[1].is_valid_int():
		return [mini(int(p[0]), int(p[1])), maxi(int(p[0]), int(p[1]))]
	return []


static func roll_amount(s: String, r: RandomNumberGenerator) -> int:
	var t := s.strip_edges()
	if t.is_empty():
		return 1
	if t.is_valid_int():
		return maxi(0, int(t))
	var rg := _range(t)
	if not rg.is_empty():
		return r.randi_range(int(rg[0]), int(rg[1]))
	return GenEngine.roll_dice(t, r) if GenEngine.valid_dice(t) else 1


## Lowest and highest result of an amount: [min, max].
static func amount_range(s: String) -> Array:
	var t := s.strip_edges()
	if t.is_empty():
		return [1, 1]
	if t.is_valid_int():
		return [maxi(0, int(t)), maxi(0, int(t))]
	var rg := _range(t)
	if not rg.is_empty():
		return rg
	if GenEngine.valid_dice(t):
		var dr := GenEngine.dice_range(t)
		return [dr.x, dr.y]
	return [1, 1]

# ================================================================ texts

static func kind_label(kind: String) -> String:
	return I18n.t(str(KIND_LABELS.get(kind, kind)))


static func rarity_label(r: String) -> String:
	return I18n.t("Any rarity") if r.is_empty() else I18n.t(str(GenEngine.RARITY_LABELS.get(r, r)))


static func equipment_label(cat: String) -> String:
	for e: Array in EQUIPMENT:
		if str(e[0]) == cat:
			return I18n.t(str(e[1]))
	return cat


static func value_steps(kind: String) -> Array:
	var d: Dictionary = GenEngine.data("treasure").get("gems" if kind == "gem" else "art", {})
	var out: Array = []
	for k: String in d:
		out.append(int(k))
	out.sort()
	return out


## One line that says what a row drops: "30 % · 0–2 × Gems (any value)".
static func row_text(row: Dictionary) -> String:
	var what := kind_label(str(row.get("kind", "")))
	match str(row.get("kind", "")):
		"coins":
			what = I18n.t(str(row.get("coin", "gp")))
		"gem", "art":
			var v := int(row.get("value", 0))
			what += " (%s)" % (I18n.t("any value") if v <= 0 else GenEngine.gold(v))
		"equipment":
			if not str(row.get("category", "")).is_empty():
				what = equipment_label(str(row["category"]))
		"consumable":
			what += " (%s)" % rarity_label(str(row.get("rarity", "")))
		"magic":
			what += " (%s)" % rarity_label(str(row.get("rarity", "")))
			if not str(row.get("category", "")).is_empty():
				what += ", " + preload("res://compendium/compendium_normalize.gd").item_category_label(str(row["category"]))
		"entry":
			what = str(row.get("name", "")) if not str(row.get("name", "")).is_empty() else I18n.t("(nothing chosen)")
		"wiki":
			what = I18n.t("Item of the world")
		"text":
			what = str(row.get("text", "")) if not str(row.get("text", "")).is_empty() else I18n.t("(empty)")
		"table":
			var tn := name_of(str(row.get("table", "")))
			what = I18n.t("Table “%s”") % (tn if not tn.is_empty() else "?")
	var amount := str(row.get("amount", "1")).strip_edges()
	return "%s %% · %s × %s" % [GenEngine.num(roundi(float(row.get("chance", 100.0)))), amount if not amount.is_empty() else "1", what]

# ================================================================ rolling

## Roll a table ({rows, name}), a plain row list or several parts. opts: seed, magic_source, name (title),
## parts [{name, count, rows, cr?}] (loot of several defeated creatures: each part is rolled `count` times).
static func roll(table: Variant, opts: Dictionary = {}) -> Dictionary:
	var o := opts.duplicate(true)
	if table is Dictionary and not (table as Dictionary).is_empty():
		o["rows"] = clean_rows((table as Dictionary).get("rows", []))
		if not o.has("name"):
			o["name"] = str((table as Dictionary).get("name", ""))
	elif table is Array:
		o["rows"] = clean_rows(table)
	var seed_v := int(o.get("seed", -1))
	o.erase("seed")
	return GenEngine.treasure(o, seed_v)


## True when treasure opts describe a loot roll (GenEngine.treasure hands them over to treasure()).
static func is_loot_opts(opts: Dictionary) -> bool:
	return opts.has("rows") or opts.has("parts")


## The loot roll behind GenEngine.treasure(opts with rows / parts): same result shape and field machinery.
static func treasure(opts: Dictionary, seed_v: int, keep: Dictionary) -> Dictionary:
	var st := GenEngine._begin("treasure", opts, seed_v, keep)
	var parts: Array = []
	for p: Variant in opts.get("parts", []):
		if p is Dictionary:
			parts.append({"name": str((p as Dictionary).get("name", "?")), "count": clampi(Store.i((p as Dictionary).get("count", 1), 1), 1, 100),
				"rows": clean_rows((p as Dictionary).get("rows", [])), "cr": str((p as Dictionary).get("cr", ""))})
	var named := not parts.is_empty()
	if parts.is_empty():
		parts.append({"name": "", "count": 1, "rows": clean_rows(opts.get("rows", [])), "cr": ""})
	if named:
		GenEngine._step(st, "creatures", "Defeated", func(_r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
			var items: Array = []
			for p: Dictionary in parts:
				items.append(("%d × %s" % [int(p["count"]), p["name"]]) if int(p["count"]) > 1 else str(p["name"]))
			return {"items": items, "data": {"parts": parts.size()}}, true)
	var src := str(opts.get("magic_source", "auto"))
	# coins and items come from the same rows: one roll per field, each with its own seed (re-roll / lock per field)
	GenEngine._step(st, "coins", "Coins", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var coins := {}
		for p: Dictionary in parts:
			for _i in int(p["count"]):
				_roll_rows(p["rows"], r, src, coins, [], {}, 0, {}, true)
		return {"text": GenEngine.coins_text(coins), "data": {"coins": coins, "gp": GenEngine.coins_gp(coins)}})
	GenEngine._step(st, "items", "Items##loot", func(r: RandomNumberGenerator, _c: Dictionary) -> Dictionary:
		var rows: Array = []
		var used := {}
		for p: Dictionary in parts:
			for _i in int(p["count"]):
				_roll_rows(p["rows"], r, src, {}, rows, used, 0, {}, false)
		var items: Array = []
		for row: Dictionary in rows:
			items.append(item_line(row))
		return {"text": "" if not items.is_empty() else I18n.t("Nothing found"), "items": items, "data": {"rows": rows}})
	GenEngine._step(st, "total", "Total value", func(_r: RandomNumberGenerator, c: Dictionary) -> Dictionary:
		var gp := float(((c.get("coins", {}) as Dictionary).get("data", {}) as Dictionary).get("gp", 0.0))
		for row: Dictionary in ((c.get("items", {}) as Dictionary).get("data", {}) as Dictionary).get("rows", []):
			gp += float(row.get("gp", 0))
		return {"text": "≈ " + GenEngine.gold(roundi(gp)), "data": {"gp": gp}}, true)
	var title := str(opts.get("name", "")).strip_edges()
	if named:
		var names: PackedStringArray = []
		for p: Dictionary in parts:
			names.append(str(p["name"]))
		title = I18n.t("Loot: %s") % (", ".join(names.slice(0, 3)) + (" …" if names.size() > 3 else ""))
	elif title.is_empty():
		title = I18n.t("Treasure")
	var item_rows: Array = ((st["ctx"].get("items", {}) as Dictionary).get("data", {}) as Dictionary).get("rows", [])
	var magic_rows: Array = item_rows.filter(func(row: Dictionary) -> bool: return row.has("rarity") and row.has("source"))
	var attr := GenEngine.magic_attribution(magic_rows) if not magic_rows.is_empty() else GenEngine.srd_attribution("", "coins")
	return GenEngine._flag_untranslated(GenEngine._finish(st, ["creatures", "coins", "items", "total"], title, attr), magic_rows)


## Rolls rows into `coins` (coins_only) or `out` (everything else). `used`: item key -> index in out (repeats count up).
static func _roll_rows(rows: Array, r: RandomNumberGenerator, src: String, coins: Dictionary, out: Array, used: Dictionary, depth: int,
		visiting: Dictionary, coins_only: bool) -> void:
	for row: Dictionary in rows:
		var kind := str(row.get("kind", ""))
		var is_coin := kind == "coins"
		if kind != "table" and is_coin != coins_only:
			continue
		if r.randf() * 100.0 >= float(row.get("chance", 100.0)):
			continue
		var n := roll_amount(str(row.get("amount", "1")), r)
		if n <= 0:
			continue
		match kind:
			"coins":
				var c := str(row.get("coin", "gp"))
				coins[c] = int(coins.get(c, 0)) + n
			"table":
				var tid := str(row.get("table", ""))
				if depth >= MAX_DEPTH or visiting.has(tid):
					continue
				var t := get_table(tid)
				if t.is_empty():
					continue
				var v2 := visiting.duplicate()
				v2[tid] = true
				for _i in mini(n, 20):
					_roll_rows(t["rows"], r, src, coins, out, used, depth + 1, v2, coins_only)
			"text":
				var text := str(row.get("text", "")).strip_edges()
				if not text.is_empty():
					_add(out, used, {"name": text, "kind": "text", "gp": 0}, n)
			"entry":
				var e := _entry_row(row)
				if not e.is_empty():
					_add(out, used, e, n)
			_:
				for _i in mini(n, 40):
					var it := _random_item(row, r, src, used)
					if not it.is_empty():
						_add(out, used, it, 1)


static func _add(out: Array, used: Dictionary, it: Dictionary, qty: int) -> void:
	var key := _key(it)
	if used.has(key):
		var prev: Dictionary = out[int(used[key])]
		prev["qty"] = int(prev.get("qty", 1)) + qty
		prev["gp"] = int(prev.get("unit_gp", 0)) * int(prev["qty"])
		return
	if out.size() >= MAX_ROWS:
		return
	it["unit_gp"] = int(it.get("gp", 0))
	it["qty"] = qty
	it["gp"] = int(it["unit_gp"]) * qty
	used[key] = out.size()
	out.append(it)


static func _key(it: Dictionary) -> String:
	if not str(it.get("href", "")).is_empty():
		return str(it["href"])
	if it.has("rarity") and it.has("source"):
		return GenEngine.item_key(it)
	return "n:" + str(it.get("name", "")).to_lower()


static func _random_item(row: Dictionary, r: RandomNumberGenerator, src: String, used: Dictionary) -> Dictionary:
	match str(row.get("kind", "")):
		"gem", "art":
			var kind := str(row["kind"])
			var steps := value_steps(kind)
			if steps.is_empty():
				return {}
			var gp := int(row.get("value", 0))
			if not steps.has(gp):
				# any value: the cheap steps come up far more often
				var ws: Array = []
				for i in steps.size():
					ws.append(pow(0.5, i))
				gp = int(steps[GenEngine.weighted_index(ws, r)])
			var td := GenEngine.data("treasure")
			var nm := ""
			if kind == "gem":
				nm = "%s (%s)" % [GenEngine.loc(GenEngine.pick((td.get("gems", {}) as Dictionary).get(str(gp), []), r)), GenEngine.loc(GenEngine.pick(td.get("gem_forms", []), r))]
			else:
				nm = GenEngine.loc(GenEngine.pick((td.get("art", {}) as Dictionary).get(str(gp), []), r))
			var page := WorldEntries.item_page(WorldContext.world_id(), nm)      # its entry in the wiki
			return {"name": nm, "kind": kind, "gp": gp} if page.is_empty() else {"name": nm, "kind": kind, "gp": gp, "page": page}
		"equipment":
			var cat := str(row.get("category", ""))
			var pool: Array = (GenEngine.data("shop").get("items", []) as Array).filter(func(e: Variant) -> bool:
				return e is Array and (e as Array).size() >= 4 and (cat.is_empty() or str(e[3]) == cat))
			if pool.is_empty():
				return {}
			var e: Array = pool[r.randi_range(0, pool.size() - 1)]
			var out := {"name": GenEngine.loc([e[0], e[1]]), "name_en": str(e[0]), "kind": "equipment", "gp": int(roundf(float(e[2]) / 100.0)), "cp": int(e[2])}
			out["href"] = find_href(str(e[0]), ["item"])
			return out
		"consumable", "magic":
			var rar := str(row.get("rarity", ""))
			if not GenEngine.RARITIES.has(rar):
				var keys := ANY_RARITY.keys()
				rar = str(keys[GenEngine.weighted_index(ANY_RARITY.values(), r)])
			var cats: Array = ["potion", "scroll"] if str(row["kind"]) == "consumable" else ([str(row.get("category", ""))] if not str(row.get("category", "")).is_empty() else [])
			var pool2 := GenEngine.magic_items(rar, cats, src)
			if pool2.is_empty() and src != "srd":
				pool2 = GenEngine.magic_items(rar, cats, "srd")
			if pool2.is_empty():
				return {}
			# prefer something this roll does not have yet
			var free: Array = pool2.filter(func(m: Dictionary) -> bool: return not used.has(GenEngine.item_key(m)))
			var src_pool: Array = free if not free.is_empty() else pool2
			var it: Dictionary = (src_pool[r.randi_range(0, src_pool.size() - 1)] as Dictionary).duplicate()
			it["kind"] = "magic"
			it["gp"] = GenEngine.magic_value(it)
			it["href"] = AppLinks.href("cmp", str(it["id"])) if not str(it.get("id", "")).is_empty() else find_href(str(it.get("name_en", it["name"])), ["magic_item"])
			return it
		"wiki":
			var wid := WorldContext.world_id()
			if wid.is_empty():
				return {}
			var want := str(row.get("template", ""))
			var pages: Array = Wiki.pages(wid).filter(func(p: Dictionary) -> bool:
				var k := Wiki.kind_of(p)
				return k == want if not want.is_empty() else ITEM_TEMPLATES.has(k))
			if pages.is_empty():
				return {}
			var p: Dictionary = pages[r.randi_range(0, pages.size() - 1)]
			return {"name": str(p.get("title", "")), "kind": "wiki", "gp": roundi(maxf(0.0, WorldEntries.worth(wid, p)) / 100.0), "href": TypeLinks.href(Wiki.kind_of(p), str(p["id"]))}
	return {}


## The fixed thing of an "entry" row as a result row ({} when nothing is chosen).
static func _entry_row(row: Dictionary) -> Dictionary:
	var href := str(row.get("href", ""))
	var name := str(row.get("name", "")).strip_edges()
	if href.is_empty() and name.is_empty():
		return {}
	var out := {"name": name, "kind": "entry", "gp": 0, "href": href}
	var l := AppLinks.parse(href)
	if not l.is_empty():
		var info := AppLinks.resolve(href)
		if not str(info.get("title", "")).is_empty():
			out["name"] = str(info["title"])
		var page := WorldEntries.page_of_link(href)
		if not page.is_empty():
			var n := Notes.get_note(page)
			out["gp"] = roundi(maxf(0.0, WorldEntries.worth(Wiki.world_id_of(n), n)) / 100.0)
		if str(l.get("kind", "")) == "cmp":
			var crow: Dictionary = Compendium.get_row(str(l["id"]))
			if str(crow.get("type", "")) == "magic_item":
				for t: Variant in crow.get("tags", []):
					if str(t).begins_with("rarity:"):
						out["rarity_text"] = str(t).substr(7)
						var probe := {"rarity": str(t).substr(7), "consumable": GenEngine.is_consumable(str(crow.get("name_en", crow.get("name", ""))))}
						out["gp"] = GenEngine.magic_value(probe)
	if str(out["name"]).is_empty():
		out["name"] = href
	return out


## "Name ×2 (Rare) — 500 GP" (value only when known).
static func item_line(row: Dictionary) -> String:
	var q := int(row.get("qty", 1))
	var s := ("%s ×%d" % [row.get("name", ""), q]) if q > 1 else str(row.get("name", ""))
	var rar := str(row.get("rarity", row.get("rarity_text", "")))
	if not rar.is_empty():
		s += " (%s)" % I18n.t(str(GenEngine.RARITY_LABELS.get(rar, rar.capitalize())))
	if int(row.get("gp", 0)) > 0:
		s += " — " + GenEngine.gold(int(row["gp"]))
	elif int(row.get("cp", 0)) > 0:
		s += " — " + GenEngine.price(int(row["cp"]) * q)
	return s


## A result line as Markdown with the item's name as a link (unchanged when the row has no entry).
static func link_line(line: String, row: Dictionary) -> String:
	var href := href_of(row)
	var name := str(row.get("name", ""))
	if href.is_empty() or name.is_empty() or not line.begins_with(name):
		return line
	return "[%s](%s)%s" % [name.replace("[", "(").replace("]", ")"), href, line.substr(name.length())]


## [name, rest of the line] of a result line (rest "" when the line does not start with the name).
static func split_line(line: String, row: Dictionary) -> Array:
	var name := str(row.get("name", ""))
	return [name, line.substr(name.length())] if not name.is_empty() and line.begins_with(name) else [line, ""]


## Link of a result row: its own, its compendium id, or the entry of the same name ("" = none).
static func href_of(row: Dictionary) -> String:
	if row.has("href"):
		return str(row["href"])
	if not str(row.get("id", "")).is_empty():
		return AppLinks.href("cmp", str(row["id"]))
	if Notes.has_note(str(row.get("page", ""))):
		return WorldEntries.link_of(str(row["page"]))
	var en := str(row.get("name_en", ""))
	if en.is_empty() or not row.has("rarity"):
		return ""
	return find_href(en, ["magic_item"])


## Link of the compendium entry with exactly this (English or shown) name, "" when there is none. Cached per compendium state.
static func find_href(name: String, types: Array) -> String:
	var want := name.strip_edges().to_lower()
	if want.is_empty():
		return ""
	var comp := GenEngine._autoload("Compendium")
	if comp == null or not comp.has_method("search"):
		return ""
	if _href_rev < 0:
		_href_rev = 1
		if comp.has_signal("changed"):
			comp.connect("changed", reset_links)
	var key := want + "|" + ",".join(PackedStringArray(types))
	if _href_cache.has(key):
		return str(_href_cache[key])
	var found := ""
	for row: Dictionary in comp.call("search", name, types, 12, {}):
		if str(row.get("name", "")).to_lower() == want or str(row.get("name_en", "")).to_lower() == want:
			found = AppLinks.href("cmp", str(row["id"]))
			break
	_href_cache[key] = found
	return found


## Forget cached compendium links (the compendium changed).
static func reset_links() -> void:
	_href_cache.clear()

# ================================================================ assignment

static func _assign_file() -> String:
	return App.ws("gen").path_join("loot_assign.json")


static func _load_assign() -> void:
	var p := _assign_file()
	if p == _assign_path and not _assign.is_empty():
		return
	_assign_path = p
	var d: Variant = Store.read_json(p, {})
	_assign = d if d is Dictionary else {}
	if not (_assign.get("monsters") is Dictionary):
		_assign["monsters"] = {}
	if not (_assign.get("rules") is Array):
		_assign["rules"] = []


static func _save_assign() -> void:
	Store.ensure_dir(App.ws("gen"))
	Store.write_json(_assign_file(), _assign)


## Table id of one monster ("cmp:<id>" / "lib:<id>"), "" = none.
static func monster_table(ref: String) -> String:
	_load_assign()
	return str((_assign["monsters"] as Dictionary).get(ref, ""))


static func set_monster_table(ref: String, table_id: String) -> void:
	if ref.is_empty():
		return
	_load_assign()
	if table_id.is_empty():
		(_assign["monsters"] as Dictionary).erase(ref)
	else:
		(_assign["monsters"] as Dictionary)[ref] = table_id
	_save_assign()


## Monster refs that use a table.
static func monsters_of(table_id: String) -> PackedStringArray:
	_load_assign()
	var out := PackedStringArray()
	for ref: String in _assign["monsters"]:
		if str(_assign["monsters"][ref]) == table_id:
			out.append(ref)
	return out


## Rules in their order: [{id, type ("" = every creature type), cr_min, cr_max (-1 = open), table}]. The first that fits wins.
static func rules() -> Array:
	_load_assign()
	return (_assign["rules"] as Array).duplicate(true)


static func set_rules(list: Array) -> void:
	_load_assign()
	var out: Array = []
	for r: Variant in list:
		if r is Dictionary:
			var d: Dictionary = r
			out.append({"id": str(d.get("id", "")) if not str(d.get("id", "")).is_empty() else Store.new_id(), "type": str(d.get("type", "")),
				"cr_min": Store.f(d.get("cr_min", 0.0)), "cr_max": Store.f(d.get("cr_max", -1.0), -1.0), "table": str(d.get("table", ""))})
	_assign["rules"] = out
	_save_assign()


static func rule_fits(rule: Dictionary, type: String, cr: float) -> bool:
	if not str(rule.get("type", "")).is_empty() and str(rule["type"]) != type:
		return false
	if cr < float(rule.get("cr_min", 0.0)) - 0.0001:
		return false
	var mx := float(rule.get("cr_max", -1.0))
	return mx < 0.0 or cr <= mx + 0.0001


static func rule_text(rule: Dictionary) -> String:
	var type := EnemyDB.type_label(str(rule.get("type", ""))) if not str(rule.get("type", "")).is_empty() else I18n.t("Every creature type")
	var mn := float(rule.get("cr_min", 0.0))
	var mx := float(rule.get("cr_max", -1.0))
	var cr := I18n.t("every challenge")
	if mx >= 0.0:
		cr = I18n.t("CR %s") % ("%s–%s" % [_cr(mn), _cr(mx)])
	elif mn > 0.0:
		cr = I18n.t("CR %s") % (_cr(mn) + "+")
	return "%s · %s" % [type, cr]


static func _cr(v: float) -> String:
	if is_equal_approx(v, 0.125):
		return "1/8"
	if is_equal_approx(v, 0.25):
		return "1/4"
	if is_equal_approx(v, 0.5):
		return "1/2"
	return str(int(v)) if is_equal_approx(v, roundf(v)) else str(v)


## Which table a creature drops from: {table (id, "" = none), via ("token" | "monster" | "rule" | ""), rule_id?}.
## who: {loot_table?, loot_none? (token), creature_id?, compendium_id?, ref?}. Tables that were deleted do not count.
static func table_for(who: Dictionary) -> Dictionary:
	var own := str(who.get("loot_table", ""))
	if bool(who.get("loot_none", false)) or own == NONE:
		return {"table": "", "via": "token"}
	if not own.is_empty() and not get_table(own).is_empty():
		return {"table": own, "via": "token"}
	var ref := ref_of(who)
	if not ref.is_empty():
		var mt := monster_table(ref)
		if not mt.is_empty() and not get_table(mt).is_empty():
			return {"table": mt, "via": "monster"}
		var rec := EnemyDB.record(ref)
		if not rec.is_empty():
			for rule: Dictionary in rules():
				if rule_fits(rule, str(rec.get("type", "")), maxf(0.0, float(rec.get("cr_num", 0.0)))) and not get_table(str(rule.get("table", ""))).is_empty():
					return {"table": str(rule["table"]), "via": "rule", "rule_id": str(rule.get("id", ""))}
	var usual := WorldPrefs.table(WorldPrefs.world_in_use(), "loot")      # what the world falls back to
	return {"table": usual, "via": "world"} if not usual.is_empty() and not get_table(usual).is_empty() else {"table": "", "via": ""}


## EnemyDB ref of a token / combatant / encounter entry ("" = no monster behind it).
static func ref_of(who: Dictionary) -> String:
	if not str(who.get("ref", "")).is_empty():
		return str(who["ref"])
	if not str(who.get("creature_id", "")).is_empty():
		return "lib:" + str(who["creature_id"])
	if not str(who.get("compendium_id", "")).is_empty():
		return "cmp:" + str(who["compendium_id"])
	return ""


## Loot of several defeated creatures: whos = [{name, …table_for keys}]. -> {parts (for roll), without (names with no table)}.
static func parts_for(whos: Array) -> Dictionary:
	var by := {}
	var order: Array = []
	var without := PackedStringArray()
	for w: Variant in whos:
		if not (w is Dictionary):
			continue
		var tid := str(table_for(w).get("table", ""))
		var name := str((w as Dictionary).get("name", "?"))
		if tid.is_empty():
			without.append(name)
			continue
		var base := _base_name(name)
		var key := tid + "|" + base
		if not by.has(key):
			by[key] = {"name": base, "count": 0, "rows": get_table(tid)["rows"], "table": tid}
			order.append(key)
		by[key]["count"] = int(by[key]["count"]) + 1
	var parts: Array = []
	for k: String in order:
		parts.append(by[k])
	return {"parts": parts, "without": without}


## "Goblin 3" → "Goblin" (numbered copies of a fight count as one kind).
static func _base_name(name: String) -> String:
	var t := name.strip_edges()
	var i := t.rfind(" ")
	if i > 0 and t.substr(i + 1).is_valid_int():
		return t.substr(0, i)
	return t
