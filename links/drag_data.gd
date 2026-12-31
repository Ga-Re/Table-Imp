class_name DragData
extends RefCounted
## What is dragged through the app and how a target reads it. Sources build the dictionary with one of the makers (or
## WikiDrop / EnemyDB / the library, which have their own), targets ask with one of the readers and never look into the
## dictionary themselves.
##
##   dmc_tokens    {token_ids}                       figures that stand on the map
##   dmc_entry     {entry}                           a row of the scene's encounter
##   dmc_condition {cond, rounds}                    dmc_goods {rows: [{name, name_en?, qty}], name}
##   dmc_handout   {handout}                         dmc_gen   {result} (GenEngine)
##   dmc_npc · dmc_enemy · dmc_pc · dmc_wiki · dmc_cmp (WikiDrop) · library_item · audio_pad


static func tokens(ids: Array, name: String = "") -> Dictionary:
	return {"type": "dmc_tokens", "token_ids": ids.duplicate(), "name": name}


static func entry(e: Dictionary) -> Dictionary:
	return {"type": "dmc_entry", "entry": e, "name": str(e.get("name", ""))}


static func condition(key: String, rounds: int = 0) -> Dictionary:
	return {"type": "dmc_condition", "cond": key, "rounds": rounds, "name": Conditions.label(key)}


static func goods(rows: Array, name: String) -> Dictionary:
	return {"type": "dmc_goods", "rows": rows, "name": name}


static func handout(h: Dictionary) -> Dictionary:
	return {"type": "dmc_handout", "handout": h, "name": str(h.get("title", I18n.t("Handout")))}


static func result(r: Dictionary) -> Dictionary:
	return {"type": "dmc_gen", "result": r, "name": str(r.get("title", ""))}

# ================================================================ readers

static func type_of(data: Variant) -> String:
	return str((data as Dictionary).get("type", "")) if data is Dictionary else ""


## Figures that are already on the map: rows of "Tokens" and of the outliner.
static func token_ids(data: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	if type_of(data) == "dmc_tokens":
		for id: Variant in data["token_ids"]:
			out.append(str(id))
	elif data is Dictionary and (data as Dictionary).has("outliner"):
		for n: Variant in (data as Dictionary).get("nodes", []):
			if n is Dictionary and str((n as Dictionary).get("kind", "")) == "token":
				out.append(str((n as Dictionary).get("id", "")))
	return out


## Key of the condition ("" = it is none): a chip of the fight tab or the condition's entry in the Compendium.
static func condition_of(data: Variant) -> String:
	match type_of(data):
		"dmc_condition":
			return str(data["cond"])
		"dmc_cmp":
			if str(data.get("cmp_type", "")) != "condition":
				return ""
			if not str(data.get("cond_key", "")).is_empty():
				return str(data["cond_key"])
			var row := Compendium.get_row(str(data["id"]))
			for n: String in [str(row.get("name_en", "")), str(row.get("name", ""))]:
				var key := n.get_slice(" [", 0).strip_edges()
				if Model.CONDITIONS.has(key):
					return key
	return ""


## Things that can be owned: [{name, name_en?, qty}] – loot, an item of the Compendium, an item page of the wiki.
static func goods_of(data: Variant) -> Array:
	match type_of(data):
		"dmc_goods":
			return data["rows"]
		"dmc_gen":
			var f := GenEngine.get_field(data["result"], "items")
			return (f["data"] as Dictionary).get("rows", []) if f.get("data") is Dictionary else []
		"dmc_cmp":
			if str(data.get("cmp_type", "")) in ["item", "magic_item"]:
				var row := Compendium.get_row(str(data["id"]))
				return [{"name": str(data["name"]), "name_en": str(row.get("name_en", data["name"])), "qty": 1}]
		"dmc_wiki":
			var n := Notes.get_note(wiki_id(data))
			if not n.is_empty() and LootTables.ITEM_TEMPLATES.has(Wiki.kind_of(n)):
				return [{"name": str(n.get("title", "")), "qty": 1}]
	return []


## Compendium id of a spell ("" = no spell).
static func spell_of(data: Variant) -> String:
	return str(data["id"]) if type_of(data) == "dmc_cmp" and str(data.get("cmp_type", "")) == "spell" else ""


## The one wiki entry of the drag ("" = none or several).
static func wiki_id(data: Variant) -> String:
	if not (data is Dictionary):
		return ""
	var ids: Variant = (data as Dictionary).get("wiki_ids", [])
	return str(ids[0]) if ids is Array and (ids as Array).size() == 1 else ""


## A handout: one of the scene, or (pictures = true) a picture of the library as one. {} = none.
static func handout_of(data: Variant, pictures: bool = false) -> Dictionary:
	if type_of(data) == "dmc_handout":
		return data["handout"]
	if pictures and type_of(data) == "library_item":
		var it := Library.get_item(str(data.get("id", "")))
		if str(it.get("kind", "")) in ["image", "handout"]:
			return {"id": "pic:" + str(it["id"]), "title": str(it.get("name", I18n.t("Image"))), "asset_id": str(it["id"]), "caption": ""}
	return {}


## Link of the app to what is dragged ("" = it has none).
static func href(data: Variant) -> String:
	var page := Notes.get_note(wiki_id(data))
	if not page.is_empty():
		return TypeLinks.href(Wiki.kind_of(page), str(page["id"]))
	match type_of(data):
		"dmc_cmp":
			return AppLinks.href("cmp", str(data["id"])) if not Compendium.get_row(str(data["id"])).is_empty() else ""
		"dmc_enemy":
			var cmp := str(data.get("compendium_id", ""))
			return AppLinks.href("cmp", cmp) if not cmp.is_empty() else ""
		"dmc_npc":
			return AppLinks.href("npc", str(data["id"]))
	return ""


## What a text field gets: a Markdown link, the text of a generator result ("" = nothing to write).
static func markdown(data: Variant) -> String:
	if type_of(data) == "dmc_gen":
		return GenEngine.to_markdown(data["result"], false)
	if data is Dictionary and (data as Dictionary).get("wiki_ids") is Array:
		var links := PackedStringArray()
		for id: Variant in data["wiki_ids"]:
			var n := Notes.get_note(str(id))
			if not n.is_empty():
				links.append(TypeLinks.make(str(n.get("title", "")), Wiki.kind_of(n), str(n["id"])))
		return ", ".join(links)
	var link := href(data)
	return "[%s](%s)" % [str(data.get("name", "")), link] if not link.is_empty() else ""
