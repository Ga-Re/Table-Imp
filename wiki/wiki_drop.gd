class_name WikiDrop
extends RefCounted
## Dragging wiki entries and compendium creatures out of the wiki list and the ⌘K search (plan docs/PLAN-wiki-merge.md §4.3)
## onto Play and the scene editor. The drag data speaks the formats the targets know already:
##   NPC / enemy with NPC data → {"type": "dmc_npc", "id": <npc id>}     (scene editor: an NPC figure; Play: a token)
##   monster of the compendium  → {"type": "dmc_enemy", "ref": "cmp:<id>", …}  (EnemyDB.drag_data)
##   player character           → {"type": "dmc_pc", "character_id"}     (Play: the character's token)
##   anything else              → {"type": "dmc_wiki"}
## Every one carries "wiki_ids" (the entries) so the wiki list can move notes into folders.


static func page_data(ids: Array) -> Dictionary:
	var out := {"type": "dmc_wiki", "wiki_ids": ids.duplicate(), "ids": ids.duplicate()}
	if ids.size() != 1:
		return out
	var n := Notes.get_note(str(ids[0]))
	if n.is_empty():
		return out
	var kind := Wiki.kind_of(n)
	out["name"] = str(n.get("title", ""))
	var npc_id := str(Wiki.field(n, "dmc_npc"))
	if kind in ["npc", "enemy"] and not NpcStore.get_npc(npc_id).is_empty():
		out["type"] = "dmc_npc"
		out["id"] = npc_id
	elif kind == "enemy":
		for r: Variant in Wiki.field(n, "dmc_ref_basis") if Wiki.field(n, "dmc_ref_basis") is Array else [Wiki.field(n, "dmc_ref_basis")]:
			if str(r).begins_with("monster/"):
				var cmp := str(r).substr(8)
				out.merge({"type": "dmc_enemy", "ref": "cmp:" + cmp, "src": "compendium", "id": cmp, "compendium_id": cmp, "creature_id": ""}, true)
	elif kind == "pc":
		var ch := str(Wiki.field(n, TypeLinks.CHARACTER_KEY))
		if not Campaigns.get_character(ch).is_empty():
			out["type"] = "dmc_pc"
			out["character_id"] = ch
	return out


static func compendium_data(row: Dictionary) -> Dictionary:
	if str(row.get("type", "")) != "monster":
		return {"type": "dmc_cmp", "id": str(row.get("id", "")), "name": str(row.get("name", "")), "cmp_type": str(row.get("type", "")),
			"cond_key": str(row.get("cond_key", ""))}
	var id := str(row.get("id", ""))
	return {"type": "dmc_enemy", "ref": "cmp:" + id, "src": "compendium", "id": id, "name": str(row.get("name", "")),
		"compendium_id": id, "creature_id": ""}

# ================================================================ Play

static func play_accepts(data: Variant) -> bool:
	if not (data is Dictionary) or not Play.has_map():
		return false
	return str((data as Dictionary).get("type", "")) in ["dmc_npc", "dmc_enemy", "dmc_pc"]


## Put what was dropped on the map of the running scene at map_pos. Returns true when something was placed.
static func play_drop(data: Dictionary, map_pos: Vector2) -> bool:
	match str(data.get("type", "")):
		"dmc_pc":
			var ch := Campaigns.get_character(str(data.get("character_id", "")))
			if ch.is_empty():
				return false
			if not Play.token_of_character(str(ch["id"])).is_empty():
				App.toast(I18n.t("%s is already on the map.") % str(ch["name"]), "info")
				return false
			var t := Play.token_from_character(ch)
			t["pos"] = Store.arr(map_pos)
			Play.add_token(t)
			Play.set_selected(str(t["id"]))
			return true
		"dmc_enemy":
			var entry := {"id": "", "name": str(data.get("name", I18n.t("Enemy"))), "count": 1,
				"creature_id": str(data.get("creature_id", "")), "compendium_id": str(data.get("compendium_id", ""))}
			Play.spawn_entry(entry, true, false, map_pos, true)
			return true
		"dmc_npc":
			var npc := NpcStore.get_npc(str(data.get("id", "")))
			var t := npc_token(npc)
			if t.is_empty():
				return false
			t["pos"] = Store.arr(map_pos)
			Play.add_token(t)
			PlayRecentFigures.note_npc(npc)
			Play.set_selected(str(t["id"]))
			return true
	return false


## The figure of an NPC, hidden, not on the map yet. {} = no such NPC.
static func npc_token(npc: Dictionary) -> Dictionary:
	if npc.is_empty():
		return {}
	var ref := str((npc.get("statblock", {}) as Dictionary).get("ref", ""))
	var t := Model.token(str(npc["name"]))
	t["kind"] = "npc"
	t["npc_id"] = str(npc["id"])
	var hostile := str(npc.get("attitude", "")) == "hostile"
	t["disposition"] = "hostile" if hostile else "neutral"
	t["color"] = "#b3423a" if hostile else "#9a9a9a"
	t["vision"] = {"enabled": false, "range": 0.0, "darkvision": 0.0}
	t["hidden"] = true
	TokenArt.apply(t, TokenArt.of_npc(npc))
	var doc := EnemyDB.creature_doc(ref) if not ref.is_empty() else {}
	if not doc.is_empty():
		t["hp"] = Store.i(doc.get("hp", 0))
		t["hp_max"] = Store.i(doc.get("hp", 0))
		t["ac"] = Store.i(doc.get("ac", 10))
	return t
