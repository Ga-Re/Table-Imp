class_name WorldEntries
extends RefCounted
## Wiki entries of what is set up in the world window. A festival (WorldFeasts, template "festival") and an era of the calendar
## (def.eras[].page, template "era") get theirs when they are made; name, places, deity and years follow both ways. A
## currency gets one only on request (WorldPrefs "entries".currency {id: page}, "main" = the coins of the world), and so do
## gems and valuables (currency.goods[].page): any item of the wiki, a new one with the template "valuable"; name and worth
## follow both ways.
## An entry that was deleted is not made again by itself, only by a click on the book.

const FESTIVAL := "festival"
const ERA := "era"
const MAIN := "main"
const VALUABLE := "valuable"

static var _busy := false                # this side is writing: do not read it back

# ================================================================ festivals

## Before a festival is stored: makes or updates its entry (sets f.page).
static func write_feast(wid: String, f: Dictionary) -> void:
	if _busy or WorldPrefs.locked(wid) or Wiki.get_world(wid).is_empty():
		return
	var name := str(f.get("title", "")).strip_edges()
	if name.is_empty():
		return
	_busy = true
	if str(f.get("page", "")).is_empty():
		f["page"] = _make(wid, FESTIVAL, name, str(f.get("note", "")), WorldFeasts.list(wid).map(func(x: Dictionary) -> String: return str(x.get("page", ""))))
	var n := Notes.get_note(str(f["page"]))
	if not n.is_empty():
		var before := str([n["title"], n["extra"]])
		_name(wid, n, name)
		if Wiki.kind_of(n) == FESTIVAL:
			var ctx := WikiSource.Ctx.new(wid)
			WikiSource.write(ctx, n, {"key": "held_in", "multi": true}, WorldFeasts.places(f).map(func(p: Variant) -> String: return "wiki/" + str(p)))
			WikiSource.write(ctx, n, {"key": "honours"}, ["wiki/" + str(f["god"])] if Notes.has_note(str(f.get("god", ""))) else [])
		if str([n["title"], n["extra"]]) != before:
			Notes.save_note(n)
	_busy = false


static func open_feast(wid: String, f: Dictionary) -> void:
	if not Notes.has_note(str(f.get("page", ""))):
		if WorldPrefs.refuse(wid):
			return
		f["page"] = ""
		WorldFeasts.save(wid, f)
	_open(wid, str(f["page"]))

# ================================================================ eras

## Entries for the eras of a calendar definition that is about to be stored (changes def). -> true = a page was added to it.
static func write_eras(wid: String, def: Dictionary) -> bool:
	if _busy or WorldPrefs.locked(wid) or Wiki.get_world(wid).is_empty() or not def.get("eras") is Array:
		return false
	_busy = true
	var added := false
	var used: Array = (def["eras"] as Array).map(func(e: Variant) -> String: return str((e as Dictionary).get("page", "")) if e is Dictionary else "")
	var order := CalendarDef.eras(def)
	for e: Variant in def["eras"]:
		var name := str((e as Dictionary).get("name", "")).strip_edges() if e is Dictionary else ""
		if name.is_empty():
			continue
		if str(e.get("page", "")).is_empty():
			e["page"] = _make(wid, ERA, name, "", used)
			used.append(e["page"])
			added = true
		var n := Notes.get_note(str(e["page"]))
		if n.is_empty():
			continue
		var before := str([n["title"], n["extra"]])
		_name(wid, n, name)
		var from := Store.i(e.get("from", 1), 1)
		Wiki.set_field(n, "start", str(from), false)
		for next: Dictionary in order:
			if int(next["from"]) > from:
				Wiki.set_field(n, "end", str(int(next["from"]) - 1), false)
				break
		if str([n["title"], n["extra"]]) != before:
			Notes.save_note(n)
	_busy = false
	return added


## Eras that came without an entry (a template, an older world) get theirs.
static func ensure_eras(wid: String) -> void:
	var cid := CampaignCalendar.for_world(wid)
	var def := CampaignCalendar.defn(cid).duplicate(true)
	if write_eras(wid, def):
		CampaignCalendar.set_definition(cid, def)


static func open_era(wid: String, name: String, from: int) -> void:
	var cid := CampaignCalendar.for_world(wid)
	for pass_ in 2:
		for e: Dictionary in CalendarDef.eras(CampaignCalendar.defn(cid)):
			if e["name"] == name and int(e["from"]) == from and Notes.has_note(str(e["page"])):
				_open(wid, str(e["page"]))
				return
		if pass_ == 1 or WorldPrefs.refuse(wid):
			return
		var def := CampaignCalendar.defn(cid).duplicate(true)
		for e: Variant in def.get("eras", []):
			if e is Dictionary and str(e.get("name", "")).strip_edges() == name and Store.i(e.get("from", 1), 1) == from:
				e["page"] = ""
		write_eras(wid, def)
		CampaignCalendar.set_definition(cid, def)


## The era is gone from the calendar: an entry nobody wrote in and nothing points to goes with it.
static func drop_era(wid: String, page_id: String) -> void:
	var n := Notes.get_note(page_id)
	if n.is_empty() or Wiki.kind_of(n) != ERA or WorldPrefs.locked(wid) or not str(n["body"]).strip_edges().is_empty():
		return
	for k: Variant in n["extra"]:
		if not str(k).begins_with("dmc_") and not str(k) in ["start", "end"]:
			return
	for p: Dictionary in Wiki.pages(wid):
		if str(p["id"]) != page_id and Wiki._points_at(p, str(n["title"]), page_id):
			return
	Notes.delete_note(page_id)

# ================================================================ currencies

static func currency_page(wid: String, id: String) -> String:
	var pid := str((WorldPrefs.sec(wid, "entries")["currency"] as Dictionary).get(id, ""))
	return pid if Notes.has_note(pid) else ""


static func open_currency(wid: String, id: String, name: String) -> void:
	var pid := currency_page(wid, id)
	if pid.is_empty():
		if WorldPrefs.refuse(wid):
			return
		_busy = true
		var n := Wiki.create_page(wid, "lore", name)
		if not n.is_empty():
			Wiki.set_field(n, "category", "custom")
			pid = str(n["id"])
			WorldPrefs.sec(wid, "entries")["currency"][id] = pid
			Wiki.save_world(Wiki.get_world(wid))
		_busy = false
	if not pid.is_empty():
		_open(wid, pid)


## The currencies of the world were stored: their entries carry the names.
static func write_currencies(wid: String) -> void:
	if _busy or wid.is_empty() or WorldPrefs.locked(wid):
		return
	_busy = true
	for c: Dictionary in CampaignMoney.currencies(wid):
		var n := Notes.get_note(currency_page(wid, str(c["id"]))) if not str(c["id"]).is_empty() else {}
		var name := str(c["name"]).strip_edges()
		if not n.is_empty() and not name.is_empty() and not _same(str(n["title"]), name):
			_name(wid, n, name)
			Notes.save_note(n)
	for g: Dictionary in goods(wid):
		_write_good(wid, g)
	_busy = false

# ================================================================ gems and valuables

static func goods(wid: String) -> Array:
	return (Wiki.section(wid, "currency", CampaignMoney.defaults())["goods"] as Array).filter(func(g: Variant) -> bool: return g is Dictionary)


static func is_item(n: Dictionary) -> bool:
	return not n.is_empty() and Wiki.kind_of(n) in LootTables.ITEM_TEMPLATES


## The item page of a name; "Agate (polished)" is an agate. "" = none.
static func item_page(wid: String, name: String) -> String:
	for t: String in [name.strip_edges(), name.get_slice("(", 0).strip_edges()]:
		var id := Wiki.find(wid, t) if not t.is_empty() and not wid.is_empty() else ""
		if not id.is_empty() and is_item(Notes.get_note(id)):
			return id
	return ""


## The page of a link to an item of the wiki ("" = it leads elsewhere).
static func page_of_link(href: String) -> String:
	var id := str(TypeLinks.parse(href).get("id", ""))
	return id if not id.is_empty() and Notes.has_note(id) and is_item(Notes.get_note(id)) else ""


static func link_of(page_id: String) -> String:
	return TypeLinks.href(Wiki.kind_of(Notes.get_note(page_id)), page_id)


## What the field "Value" of an item page says in copper pieces (-1 = nothing or no number).
static func worth(wid: String, n: Dictionary) -> float:
	return AtlasShop.parse_price(Atlas.world_key(wid), str(Wiki.field(n, "value")))


## The entry of a valuable (sets g.page): the item of that name, else a new one.
static func make_good(wid: String, g: Dictionary) -> String:
	var name := str(g.get("name", "")).strip_edges()
	if name.is_empty() or WorldPrefs.locked(wid):
		return ""
	_busy = true
	var pid := item_page(wid, name)
	if pid.is_empty():
		pid = _make(wid, VALUABLE, name, "", [])
	g["page"] = pid
	_write_good(wid, g)
	_busy = false
	_keep(wid, g)
	return pid


## Name and worth of a valuable as its page says.
static func take_page(wid: String, g: Dictionary) -> void:
	var n := Notes.get_note(str(g.get("page", "")))
	if n.is_empty():
		return
	g["name"] = str(n["title"])
	var cp := worth(wid, n)
	if cp > 0.0:
		g["value"] = cp


## The link of a valuable that is stored already counts at once, without “Apply”.
static func _keep(wid: String, g: Dictionary) -> void:
	for x: Dictionary in goods(wid):
		if not str(g.get("id", "")).is_empty() and str(x.get("id", "")) == str(g["id"]) and str(x.get("page", "")) != str(g.get("page", "")):
			x["page"] = str(g.get("page", ""))
			Wiki.save_world(Wiki.get_world(wid))


static func _write_good(wid: String, g: Dictionary) -> void:
	var n := Notes.get_note(str(g.get("page", ""))) if not str(g.get("page", "")).is_empty() else {}
	var name := str(g.get("name", "")).strip_edges()
	if not is_item(n) or name.is_empty():
		return
	var before := str([n["title"], n["extra"]])
	_name(wid, n, name)
	if absf(worth(wid, n) - Store.f(g.get("value"))) >= 0.5:      # "about 10 gp" stays when it is still right
		Wiki.set_field(n, "value", CampaignMoney.text(CampaignMoney.currency(wid, "")["coins"], Store.f(g.get("value"))), false)
	if str([n["title"], n["extra"]]) != before:
		Notes.save_note(n)


static func _read_goods(wid: String, n: Dictionary) -> void:
	var touched := false
	for g: Dictionary in goods(wid):
		if str(g.get("page", "")) != str(n["id"]):
			continue
		if not _same(str(n["title"]), str(g.get("name", "")).strip_edges()):
			g["name"] = str(n["title"])
			touched = true
		var cp := worth(wid, n)
		if cp > 0.0 and absf(cp - Store.f(g.get("value"))) >= 0.5:
			g["value"] = cp
			touched = true
	if touched:
		Wiki.save_world(Wiki.get_world(wid))


## Context menu of the entry of a valuable: g {name, value, page} in the world window or in a purse; done() after a change.
static func good_menu(owner: Control, wid: String, g: Dictionary, done: Callable) -> Array:
	var pick := func() -> void:
		LootEntryPicker.open(owner, func(href: String, _name: String) -> void:
			var id := page_of_link(href)
			if not id.is_empty():
				g["page"] = id
				_keep(wid, g)
				done.call(), wid)
	var pid := str(g.get("page", ""))
	if Notes.has_note(pid):
		return [[I18n.t("Show"), "eye", func() -> void: AppLinks.show(owner, link_of(pid))],
			[I18n.t("Open in the wiki"), "book-open", _open.bind(wid, pid)], null,
			[I18n.t("Another item of the wiki …"), "link", pick],
			[I18n.t("Remove the link (the entry stays)"), "x", func() -> void:
				g["page"] = ""
				_keep(wid, g)
				done.call()]]
	return [[I18n.t("Make an entry in the wiki"), "plus", func() -> void:
			if str(g.get("name", "")).strip_edges().is_empty():
				App.toast(I18n.t("Give it a name first."), "info")
			elif not WorldPrefs.refuse(wid) and not make_good(wid, g).is_empty():
				done.call()],
		[I18n.t("Link an item of the wiki …"), "link", pick]]

# ================================================================ from the wiki

## A page was saved (Wiki): the festival, era or currency it stands for follows.
static func page_changed(wid: String, n: Dictionary) -> void:
	if _busy or wid.is_empty() or not (Wiki.kind_of(n) in [FESTIVAL, ERA, "lore"] or is_item(n)) or WorldPrefs.locked(wid):
		return
	_busy = true
	if is_item(n):
		_read_goods(wid, n)
	elif Wiki.kind_of(n) == ERA:
		_read_era(wid, n)
	else:
		_read_feast(wid, n)
		_read_currency(wid, n)
	_busy = false


## The same for all of them: for files that were changed outside the app.
static func read_all(wid: String) -> void:
	var ids: Array = WorldFeasts.list(wid).map(func(f: Dictionary) -> String: return str(f.get("page", "")))
	ids.append_array(CalendarDef.eras(CampaignCalendar.defn(CampaignCalendar.for_world(wid))).map(func(e: Dictionary) -> String: return str(e["page"])))
	ids.append_array((WorldPrefs.sec(wid, "entries")["currency"] as Dictionary).values())
	ids.append_array(goods(wid).map(func(g: Dictionary) -> String: return str(g.get("page", ""))))
	for id: Variant in ids:
		var n := Notes.get_note(str(id)) if not str(id).is_empty() else {}
		if not n.is_empty():
			page_changed(wid, n)


static func _read_feast(wid: String, n: Dictionary) -> void:
	var f := WorldFeasts.of_page(wid, str(n["id"]))
	if f.is_empty():
		return
	var before := str(f)
	if not _same(str(n["title"]), str(f["title"]).strip_edges()):
		f["title"] = str(n["title"])
	if Wiki.kind_of(n) == FESTIVAL:
		var ctx := WikiSource.Ctx.new(wid)
		var ids := func(key: String) -> Array:
			return WikiSource.raw_refs(ctx, n, key).filter(func(r: String) -> bool: return r.begins_with("wiki/")).map(func(r: String) -> String: return r.substr(5))
		var where: Array = ids.call("held_in")
		if where != WorldFeasts.places(f):
			f["where"] = where
		var gods: Array = ids.call("honours")
		if gods.is_empty() != not Notes.has_note(str(f.get("god", ""))) or (not gods.is_empty() and str(gods[0]) != str(f["god"])):
			f["god"] = str(gods[0]) if not gods.is_empty() else ""
	if str(f) != before:
		WorldFeasts.save(wid, f)


static func _read_era(wid: String, n: Dictionary) -> void:
	var cid := CampaignCalendar.for_world(wid)
	var now := CampaignCalendar.defn(cid)
	if not CalendarDef.eras(now).any(func(e: Dictionary) -> bool: return str(e["page"]) == str(n["id"])):
		return
	var def := now.duplicate(true)
	for e: Variant in def["eras"]:
		if e is Dictionary and str(e.get("page", "")) == str(n["id"]):
			if not _same(str(n["title"]), str(e.get("name", "")).strip_edges()):
				e["name"] = str(n["title"])
			var start := str(Wiki.field(n, "start")).strip_edges()
			if start.is_valid_float() and int(start.to_float()) != Store.i(e.get("from", 1), 1):
				e["from"] = int(start.to_float())
	if str(def) != str(now):
		CampaignCalendar.set_definition(cid, def)


static func _read_currency(wid: String, n: Dictionary) -> void:
	var map: Dictionary = WorldPrefs.sec(wid, "entries")["currency"]
	for id: String in map:
		if str(map[id]) != str(n["id"]) or id == MAIN:
			continue
		var cur := Wiki.section(wid, "currency", CampaignMoney.defaults())
		for f: Variant in cur["foreign"]:
			if f is Dictionary and str(f.get("id", "")) == id and not _same(str(n["title"]), str(f.get("name", "")).strip_edges()):
				f["name"] = str(n["title"])
				Wiki.save_world(Wiki.get_world(wid))

# ================================================================ helpers

## A new entry, or one of that name that stands for nothing else yet. -> page id
static func _make(wid: String, kind: String, name: String, body: String, used: Array) -> String:
	var there := Wiki.find(wid, name)
	if not there.is_empty() and not used.has(there) and Wiki.kind_of(Notes.get_note(there)) == kind:
		return there
	if not WikiTpl.is_on(wid, kind):                 # so the wiki offers it under "+ New" too
		if WikiTpl.category_of(wid, kind) == WikiTplStd.MISC:
			for c: Array in WikiTplStd.CATEGORIES:
				if (c[2] as Array).has(kind):
					WikiTpl.set_category(wid, kind, str(c[0]))
		WikiTpl.set_on(wid, kind, true)
	var made := Wiki.create_page(wid, kind, name, body)
	Wiki.start_values(wid, made)
	return str(made.get("id", ""))


static func _name(wid: String, n: Dictionary, name: String) -> void:
	if not _same(str(n["title"]), name):
		Wiki.watch(wid)                              # the old title, so the links of other pages follow
		n["title"] = Wiki.unique_title(wid, name, str(n["id"]))


## "Harvest" and "Harvest (2)" are the same name: titles are unique in the wiki.
static func _same(title: String, name: String) -> bool:
	return title == name or (title.begins_with(name + " (") and title.ends_with(")") and title.substr(name.length() + 2).trim_suffix(")").is_valid_int())


static func _open(wid: String, page_id: String) -> void:
	if Notes.has_note(page_id):
		App.navigate("wiki", {"world_id": wid, "page_id": page_id})
