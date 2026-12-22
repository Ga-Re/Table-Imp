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
	var by_ref := _used_index(wid)
	var rows := {}
	for row: Dictionary in by_ref.get("%s/%s" % [cmp_type, cmp_id], []):          # a field counts before a link
		rows[row["id"]] = row
	for link: String in ["(%s/%s)" % [cmp_type, cmp_id.uri_encode()], "(cmp/%s)" % cmp_id.uri_encode()]:
		for row: Dictionary in by_ref.get(link, []):
			if not rows.has(row["id"]):
				rows[row["id"]] = row
	for row: Dictionary in rows.values():
		out.append({"id": row["id"], "title": row["title"], "kind": row["kind"], "how": I18n.t(str(row["how"]))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	return out


static var _used: Array = []             # [workspace, world, Notes.revision, Wiki.revision, Wiki.world_revision, index]


## What the pages of a world point at: a stored ref ("monster/srd-goblin") or a typed link in the text
## ("(monster/srd-goblin)") -> [{id, title, kind, how: label}]. Read once, again only after a page or template changed.
static func _used_index(wid: String) -> Dictionary:
	Wiki.get_world(wid)                      # (sees a world file changed outside)
	Wiki.notice_outside(wid)
	var stamp := [App.workspace, wid, Notes.revision, Wiki.revision(), Wiki.world_revision()]
	if _used.size() == 6 and _used.slice(0, 5) == stamp:
		return _used[5]
	var index := {}
	var fields := {}                         # template key -> its select fields
	var ctx := WikiSource.Ctx.new(wid)
	for p: Dictionary in Wiki.pages(wid):
		var key := Wiki.kind_of(p)
		if not fields.has(key):
			fields[key] = (WikiTpl.get_tpl(wid, key).get("fields", []) as Array).filter(func(f: Dictionary) -> bool:
				return str(f.get("type", "")) == "select" and not (bool(f.get("reverse", false)) and not str(f.get("rel", "")).is_empty()))
		var seen := {}
		var add := func(ref: String, how: String) -> void:
			if seen.has(ref):
				return
			seen[ref] = true
			if not index.has(ref):
				index[ref] = []
			(index[ref] as Array).append({"id": str(p["id"]), "title": str(p["title"]), "kind": key, "how": how})
		for f: Dictionary in fields[key]:
			for ref: String in WikiSource.read(ctx, p, f):
				add.call(ref, str(f.get("label", "")))
		var body := WikiText.body_of(p)
		var at := body.find("(dmc:")
		while at >= 0:
			var end := body.find(")", at)
			if end < 0:
				break
			add.call("(" + body.substr(at + 5, end - at - 4), "Link")
			at = body.find("(dmc:", at + 5)
	_used = stamp + [index]
	return index
