class_name WikiCmp
extends RefCounted
## The compendium and the wiki (plan docs/PLAN-wiki-merge.md §5, E6): a monster becomes an enemy entry of the world
## ("Based on" = the monster), and an entry shows where the wiki uses it (select fields that point at it, typed links).


## A new enemy entry based on the compendium monster cmp_id (its picture and stat block come from the monster).
## {} = no world or the enemy template is off.
static func enemy_from_monster(wid: String, cmp_id: String, name: String, cid: String = "") -> Dictionary:
	if wid.is_empty() or not WikiTpl.exists(wid, "enemy") or not WikiTpl.is_on(wid, "enemy"):
		return {}
	var e := Wiki.new_entry(wid, "enemy", name, cid)
	if e.is_empty():
		return {}
	# its NPC data fights with the monster's stat block (Play tokens, the combat section)
	var npc := NpcStore.get_npc(str(Wiki.field(e, "dmc_npc")))
	if not npc.is_empty():
		npc["statblock"] = {"ref": "cmp:" + cmp_id, "name": name}
		NpcStore.save(npc)
	var n := Notes.get_note(str(e["id"]))
	var t := WikiTpl.get_tpl(wid, "enemy")
	var field := WikiTpl.find_field(t, "basis")
	if not field.is_empty():
		var ctx := WikiSource.Ctx.new(wid, cid, n, t)
		WikiSource.write(ctx, n, field, ["monster/" + cmp_id])
		NotesOps.save(n)
	return Notes.get_note(str(e["id"]))


## Wiki entries of the world that use the compendium entry: [{id, title, kind, how}] (how: a field label or "Link").
static func used_in(wid: String, cmp_type: String, cmp_id: String) -> Array:
	var out: Array = []
	if wid.is_empty():
		return out
	var ref := "%s/%s" % [cmp_type, cmp_id]
	var link := "(dmc:%s/%s)" % [cmp_type, cmp_id.uri_encode()]
	var old_link := "(dmc:cmp/%s)" % cmp_id.uri_encode()
	var tpls := {}
	for p: Dictionary in Wiki.pages(wid):
		var n := Notes.get_note(str(p["id"]))
		if n.is_empty():
			continue
		var key := Wiki.kind_of(n)
		if not tpls.has(key):
			tpls[key] = WikiTpl.get_tpl(wid, key)
		var t: Dictionary = tpls[key]
		var how := ""
		var ctx := WikiSource.Ctx.new(wid, str(n.get("campaign", "")), n, t)
		for f: Dictionary in t.get("fields", []):
			if str(f.get("type", "")) == "select" and WikiSource.read(ctx, n, f).has(ref):
				how = I18n.t(str(f.get("label", "")))
				break
		if how.is_empty() and (str(n.get("body", "")).contains(link) or str(n.get("body", "")).contains(old_link)):
			how = I18n.t("Link")
		if not how.is_empty():
			out.append({"id": str(n["id"]), "title": str(n["title"]), "kind": key, "how": how})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	return out
