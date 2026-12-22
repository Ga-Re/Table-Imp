class_name SceneFigures
extends RefCounted
## Figures of a scene (scene editor package P4): token factories, the encounter sync and the small numbers the figure
## tools show. Pure static, no scene tree (headless-safe) — the editor operations that use it are SeFigureOps.
##
## Token factories (a new token dictionary with an id; pos is set by the caller):
##   enemy_token(ref, opts) -> Dictionary        a bestiary enemy ("lib:<id>" | "cmp:<id>"): kind monster, creature_id /
##                                               compendium_id, HP / AC / size / darkvision from the stat block, picture
##                                               from TokenArt (token, else the portrait's round crop: asset_id + art_crop)
##   unknown_token(name, opts) -> Dictionary     a "?" figure (kind monster, unknown: true) whose type comes later
##   npc_token(npc, opts) -> Dictionary          a wiki NPC (kind npc, npc_id, picture, stats from its stat block)
##   opts: {name, group_id, hidden, hp_roll, entry_id, attitude, player_name}
##
## Encounter sync (scene.encounter = the list of the scene page's encounter tab; placed enemy tokens carry entry_id):
##   one entry per (group_id, ref); placing raises an entry's count when more tokens are placed than it counts;
##   "Not placed yet" = entries whose count exceeds the tokens placed with that entry_id.
##   entry_for(rec, group_id, ref) / ensure_entry(rec, group_id, ref) / detach(rec, entry_id, n) /
##   fit_counts(rec, tokens) / placed_counts(tokens) / not_placed(rec, tokens)
##
## Challenge: challenge(entries, campaign_id) wraps EncounterMath.rate (+ fraction of the bar, colour index, texts);
## group_entries(rec, tokens, group_id) = the group's encounter entries + NPCs in it (by their stat blocks).
## People: party(cid, order), world_npcs(cid), scene_place(scene), order_npcs(npcs, place, text).

const ENEMY_COLOR := "#e06c5a"
const NPC_COLOR := "#c678dd"
const UNKNOWN_COLOR := "#a2a9b3"
## How far (in cells) a click may be from a start point to grab it.
const STAR_GRAB := 0.55
## Figures per row when several are placed at once (⇧ click, saved groups).
const ROW_MAX := 6

# ================================================================ refs

## The EnemyDB ref of a token ("" = no type): creature_id → "lib:", compendium_id → "cmp:".
static func ref_of(t: Dictionary) -> String:
	if not str(t.get("creature_id", "")).is_empty():
		return "lib:" + str(t["creature_id"])
	if not str(t.get("compendium_id", "")).is_empty():
		return "cmp:" + str(t["compendium_id"])
	return ""


## The ref an encounter entry stands for ("" = a manual entry without a link).
static func entry_ref(e: Dictionary) -> String:
	return ref_of(e)


## Is the token an enemy figure of the scene (a typed monster or a "?" figure), not an NPC / party figure?
static func is_enemy(t: Dictionary) -> bool:
	return str(t.get("npc_id", "")).is_empty() and (str(t.get("kind", "")) == "monster" or bool(t.get("unknown", false)))


static func is_npc(t: Dictionary) -> bool:
	return not str(t.get("npc_id", "")).is_empty() or str(t.get("kind", "")) == "npc"

# ================================================================ token factories

## Size in cells of a creature document (token_size wins when it was set, else the size class).
static func cells_of(cdoc: Dictionary) -> float:
	var ts := Store.f(cdoc.get("token_size", 1.0), 1.0)
	if ts > 0.0 and not is_equal_approx(ts, 1.0):
		return ts
	return float(EnemyDB.SIZE_CELLS.get(EnemyDB.size_key(str(cdoc.get("size", "Medium"))), 1.0))


## A bestiary enemy. Unknown refs give {} .
static func enemy_token(ref: String, opts: Dictionary = {}) -> Dictionary:
	var rec := EnemyDB.record(ref)
	if rec.is_empty():
		return {}
	var e := EnemyDB.encounter_entry(ref, 1)
	var cdoc := EnemyDB.creature_doc(ref)
	var t := Model.token(str(opts.get("name", rec.get("name", ""))))
	t["kind"] = "monster"
	t["disposition"] = "hostile"
	t["color"] = ENEMY_COLOR
	t["creature_id"] = str(e.get("creature_id", ""))
	if not str(e.get("compendium_id", "")).is_empty():
		t["compendium_id"] = str(e["compendium_id"])
	var hp := maxi(1, Store.i(e.get("hp", 10), 10))
	t["hp"] = hp
	t["hp_max"] = hp
	t["ac"] = Store.i(e.get("ac", 10), 10)
	t["size"] = cells_of(cdoc) if not cdoc.is_empty() else float(EnemyDB.SIZE_CELLS.get(str(rec.get("size", "Medium")), 1.0))
	TokenArt.apply(t, TokenArt.of_enemy(rec))   # token art (A3): the type's token, else its portrait's round crop
	t["vision"] = {"enabled": false, "range": 0.0, "darkvision": Store.f(cdoc.get("darkvision", 0.0))}
	_apply_opts(t, opts)
	return t


## A "?" figure: its type is set later (Select → "Set type …"); it does not count for the challenge until then.
static func unknown_token(name: String, opts: Dictionary = {}) -> Dictionary:
	var t := Model.token(name if not name.is_empty() else "?")
	t["kind"] = "monster"
	t["disposition"] = "hostile"
	t["color"] = UNKNOWN_COLOR
	t["unknown"] = true
	t["vision"] = {"enabled": false, "range": 0.0, "darkvision": 0.0}
	t["hp"] = 0
	t["hp_max"] = 0
	_apply_opts(t, opts)
	t.erase("hp_roll")
	return t


## A wiki NPC (NpcStore document). Picture (TokenArt.of_npc): its token, else its portrait's round crop, else the stat
## block type's art; HP / AC / size / darkvision
## from the stat block; disposition from the attitude (opts.attitude = this scene's override, "" = as in the wiki).
static func npc_token(npc: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var t := Model.token(str(npc.get("name", I18n.t("NPC"))))
	t["kind"] = "npc"
	t["npc_id"] = str(npc.get("id", ""))
	t["color"] = NPC_COLOR
	var sb: Dictionary = npc.get("statblock", {}) if npc.get("statblock") is Dictionary else {}
	var ref := str(sb.get("ref", ""))
	var cdoc := EnemyDB.creature_doc(ref) if not ref.is_empty() else {}
	TokenArt.apply(t, TokenArt.of_npc(npc))
	if not cdoc.is_empty():
		var e := EnemyDB.encounter_entry(ref, 1)
		t["hp"] = maxi(1, Store.i(e.get("hp", 4), 4))
		t["hp_max"] = t["hp"]
		t["ac"] = Store.i(e.get("ac", 10), 10)
		t["size"] = cells_of(cdoc)
	t["vision"] = {"enabled": false, "range": 0.0, "darkvision": Store.f(cdoc.get("darkvision", 0.0)) if not cdoc.is_empty() else 0.0}
	var att := str(opts.get("attitude", ""))
	t["attitude"] = att
	t["disposition"] = disposition_of(att if not att.is_empty() else str(npc.get("attitude", "")))
	_apply_opts(t, opts)
	return t


static func _apply_opts(t: Dictionary, opts: Dictionary) -> void:
	for k: String in ["group_id", "entry_id", "player_name", "behavior"]:
		if not str(opts.get(k, "")).is_empty():
			t[k] = str(opts[k])
	if bool(opts.get("hidden", false)):
		t["hidden"] = true
	if bool(opts.get("hp_roll", false)):
		t["hp_roll"] = true


## Attitude ("" | friendly | neutral | hostile) → token disposition.
static func disposition_of(attitude: String) -> String:
	match attitude:
		"friendly":
			return "friendly"
		"hostile":
			return "hostile"
	return "neutral"

# ================================================================ names

## Short tag of a name for chips and ghosts: "B" (Bandit), "BH" (Bandit Hauptmann), "?" stays.
static func initials(name: String) -> String:
	var words := name.strip_edges().split(" ", false)
	if words.is_empty():
		return "?"
	if words.size() == 1:
		return words[0].left(1).to_upper()
	return (words[0].left(1) + words[1].left(1)).to_upper()


## The numbers already used by "<base> <n>" names (a plain "<base>" counts as 1).
static func used_numbers(tokens: Array, base: String) -> Array[int]:
	var out: Array[int] = []
	var low := base.strip_edges().to_lower()
	for t: Variant in tokens:
		if not (t is Dictionary):
			continue
		var n := str((t as Dictionary).get("name", "")).strip_edges().to_lower()
		if n == low:
			out.append(1)
		elif n.begins_with(low + " ") and n.substr(low.length() + 1).is_valid_int():
			out.append(n.substr(low.length() + 1).to_int())
	return out


## `count` names "<base> k" continuing what the scene already has ("Bandit 4, 5, 6").
static func next_names(tokens: Array, base: String, count: int) -> PackedStringArray:
	var used := used_numbers(tokens, base)
	var start := 1
	for u in used:
		start = maxi(start, u + 1)
	var out := PackedStringArray()
	for i in count:
		out.append("%s %d" % [base, start + i])
	return out


## "Bandit 4, 5, 6" / "Bandit 4, 5, 6 … 9" (the names line of the Enemies tool).
static func names_text(names: PackedStringArray) -> String:
	if names.is_empty():
		return ""
	if names.size() <= 3:
		var parts := PackedStringArray([names[0]])
		for i in range(1, names.size()):
			parts.append(names[i].get_slice(" ", names[i].get_slice_count(" ") - 1))
		return ", ".join(parts)
	return "%s, %s, %s … %s" % [names[0], names[1].get_slice(" ", names[1].get_slice_count(" ") - 1),
		names[2].get_slice(" ", names[2].get_slice_count(" ") - 1), names[names.size() - 1].get_slice(" ", names[names.size() - 1].get_slice_count(" ") - 1)]

## "1 figure" / "n figures".
static func figures_text(n: int) -> String:
	return I18n.t("1 figure") if n == 1 else I18n.tf("%d figures", [n])

# ================================================================ positions

## Positions of `count` figures in rows from `start` (the first stands at start): ROW_MAX per row, a cell apart.
static func row_positions(start: Vector2, count: int, cell: float, size_cells: float = 1.0) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var step := maxf(1.0, size_cells) * cell
	for i in count:
		out.append(start + Vector2((i % ROW_MAX) * step, floorf(float(i) / ROW_MAX) * step))
	return out

# ================================================================ encounter sync

static func _encounter(rec: Dictionary) -> Array:
	if not (rec.get("encounter") is Array):
		rec["encounter"] = []
	return rec["encounter"]


static func find_entry(rec: Dictionary, entry_id: String) -> Dictionary:
	for e: Variant in _encounter(rec):
		if e is Dictionary and str((e as Dictionary).get("id", "")) == entry_id:
			return e
	return {}


## The entry of (group, ref) ({} = none yet).
static func entry_for(rec: Dictionary, group_id: String, ref: String) -> Dictionary:
	if ref.is_empty():
		return {}
	for e: Variant in _encounter(rec):
		if e is Dictionary and str((e as Dictionary).get("group_id", "")) == group_id and entry_ref(e) == ref:
			return e
	return {}


## The entry of (group, ref), made with count 0 when the scene has none (fit_counts raises it to the placed tokens).
static func ensure_entry(rec: Dictionary, group_id: String, ref: String) -> Dictionary:
	var e := entry_for(rec, group_id, ref)
	if not e.is_empty():
		return e
	e = EnemyDB.encounter_entry(ref, 1)
	e["count"] = 0
	e["group_id"] = group_id
	_encounter(rec).append(e)
	return e


## n figures of an entry left the scene (removed, moved to another group, other type): its count goes down; an entry
## that counts nothing any more is dropped.
static func detach(rec: Dictionary, entry_id: String, n: int = 1) -> void:
	var list := _encounter(rec)
	for i in range(list.size() - 1, -1, -1):
		var e: Variant = list[i]
		if e is Dictionary and str((e as Dictionary).get("id", "")) == entry_id:
			var left := Store.i((e as Dictionary).get("count", 1), 1) - n
			if left <= 0:
				list.remove_at(i)
			else:
				(e as Dictionary)["count"] = left


## {entry_id: number of placed tokens}.
static func placed_counts(tokens: Array) -> Dictionary:
	var out := {}
	for t: Variant in tokens:
		if t is Dictionary:
			var eid := str((t as Dictionary).get("entry_id", ""))
			if not eid.is_empty():
				out[eid] = int(out.get(eid, 0)) + 1
	return out


## Every entry counts at least the tokens placed with it.
static func fit_counts(rec: Dictionary, tokens: Array) -> void:
	var placed := placed_counts(tokens)
	for e: Variant in _encounter(rec):
		if e is Dictionary:
			var n := int(placed.get(str((e as Dictionary).get("id", "")), 0))
			if Store.i((e as Dictionary).get("count", 1), 1) < n:
				(e as Dictionary)["count"] = n


## Entries with more creatures than placed tokens: [{entry, missing}].
static func not_placed(rec: Dictionary, tokens: Array) -> Array[Dictionary]:
	var placed := placed_counts(tokens)
	var out: Array[Dictionary] = []
	for e: Variant in _encounter(rec):
		if e is Dictionary:
			var miss := Store.i((e as Dictionary).get("count", 1), 1) - int(placed.get(str((e as Dictionary).get("id", "")), 0))
			if miss > 0:
				out.append({"entry": e, "missing": miss})
	return out

# ================================================================ groups

static func groups(rec: Dictionary) -> Array:
	return rec.get("groups", []) if rec.get("groups") is Array else []


static func group(rec: Dictionary, gid: String) -> Dictionary:
	for g: Variant in groups(rec):
		if g is Dictionary and str((g as Dictionary).get("id", "")) == gid:
			return g
	return {}


## A new group appended to the record (returns it). kind enemies | npcs | other.
static func add_group(rec: Dictionary, name: String, kind: String = "enemies", visible: bool = true) -> Dictionary:
	if not (rec.get("groups") is Array):
		rec["groups"] = []
	var g := Model.scene_group(name, kind)
	g["visible"] = visible
	(rec["groups"] as Array).append(g)
	return g


## A group name the scene does not have yet ("Bandit", "Bandit (2)").
static func unique_group_name(rec: Dictionary, name: String) -> String:
	var taken := {}
	for g: Variant in groups(rec):
		if g is Dictionary:
			taken[str((g as Dictionary).get("name", "")).to_lower()] = true
	var t := name
	var n := 2
	while taken.has(t.to_lower()):
		t = "%s (%d)" % [name, n]
		n += 1
	return t


## Triggers that let a group appear (names; SceneFlow "group_appears" effects).
static func appear_triggers(rec: Dictionary, gid: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for t: Variant in rec.get("triggers", []) if rec.get("triggers") is Array else []:
		if not (t is Dictionary):
			continue
		for fx: Variant in (t as Dictionary).get("then", []):
			if fx is Dictionary and str((fx as Dictionary).get("type", "")) == "group_appears" and str((fx as Dictionary).get("group_id", "")) == gid:
				out.append(t)
				break
	return out

# ================================================================ challenge

## The group's encounter entries + NPCs standing in it (by their stat block) — what its challenge is rated on.
static func group_entries(rec: Dictionary, tokens: Array, gid: String) -> Array:
	var out: Array = []
	for e: Variant in _encounter(rec):
		if e is Dictionary and str((e as Dictionary).get("group_id", "")) == gid:
			out.append(e)
	for t: Variant in tokens:
		if t is Dictionary and str((t as Dictionary).get("group_id", "")) == gid and not str((t as Dictionary).get("npc_id", "")).is_empty():
			var npc := NpcStore.get_npc(str((t as Dictionary)["npc_id"]))
			var sb: Dictionary = npc.get("statblock", {}) if npc.get("statblock") is Dictionary else {}
			if not str(sb.get("ref", "")).is_empty() and not EnemyDB.record(str(sb["ref"])).is_empty():
				out.append(EnemyDB.encounter_entry(str(sb["ref"]), 1))
	return out


## EncounterMath.rate for the campaign's party + {fraction (0..1 of the bar), tone (0 muted … 4 danger),
## label (translated), xp_text ("450 XP"), party_text ("4 × level 3"), rateable}.
static func challenge(entries: Array, campaign_id: String) -> Dictionary:
	var camp := Campaigns.get_campaign(campaign_id)
	var system := str(camp.get("system", ""))
	var levels := EncounterMath.party_levels(campaign_id)
	var r := EncounterMath.rate(entries, levels, system)
	var b: Dictionary = r.get("budget", {})
	var values: Array = b.get("values", []) if b.get("values") is Array else []
	var top := float(values[values.size() - 1]) if not values.is_empty() else 0.0
	var adj := float(r.get("adjusted_xp", r.get("xp", 0)))
	r["rateable"] = not b.is_empty() and int(r.get("count", 0)) > 0 and int(r.get("level", -1)) >= 0
	r["fraction"] = clampf(adj / top, 0.0, 1.0) if top > 0.0 else 0.0
	r["tone"] = clampi(int(r.get("level", -1)), 0, 4)   # as the scene page's encounter tab: low / easy … over budget / deadly
	r["label_text"] = I18n.t(str(r.get("label", ""))) if not str(r.get("label", "")).is_empty() else ""
	r["xp_text"] = I18n.tf("%s XP", [_thousands(int(r.get("adjusted_xp", r.get("xp", 0))))])
	r["party_text"] = I18n.tf("%d × level %s", [levels.size(), PeopleUtil.avg_level_text(levels)]) if not levels.is_empty() else ""
	r["levels"] = levels
	return r


## The colour of a challenge tone (0 muted, 1 low … 4 deadly) — theme colours, so every design dresses it.
static func tone_color(tone: int) -> Color:
	var colors := [AppTheme.MUTED, AppTheme.SUCCESS, AppTheme.INFO, AppTheme.WARNING, AppTheme.DANGER]
	return colors[clampi(tone, 0, colors.size() - 1)]


## Digits grouped by the language's thousands separator ("1.250" in German, "1,250" in English).
static func _thousands(n: int) -> String:
	var sep := "." if I18n.language == "de" else ","
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = sep + s.right(3) + out
		s = s.left(s.length() - 3)
	return ("-" if n < 0 else "") + s + out

# ================================================================ party

## The campaign's active characters in star order: party_order first, the rest of the party after them.
static func party(campaign_id: String, order: Array) -> Array[Dictionary]:
	var chars := CampaignOps.party_of(campaign_id) if not campaign_id.is_empty() else []
	var by_id := {}
	for c: Variant in chars:
		if c is Dictionary:
			by_id[str((c as Dictionary).get("id", ""))] = c
	var out: Array[Dictionary] = []
	for cid: Variant in order:
		if by_id.has(str(cid)):
			out.append(by_id[str(cid)])
			by_id.erase(str(cid))
	for c: Variant in chars:
		if c is Dictionary and by_id.has(str((c as Dictionary).get("id", ""))):
			out.append(c)
	return out


## Start point near `p` on `level` (index, -1 = none); radius in map px.
static func start_point_at(rec: Dictionary, p: Vector2, radius: float, level: String, first_level: String) -> int:
	var sp: Array = rec.get("start_points", []) if rec.get("start_points") is Array else []
	var best := -1
	var best_d := radius
	for i in sp.size():
		if not (sp[i] is Dictionary) or not on_level(sp[i], level, first_level):
			continue
		var d := Store.v2((sp[i] as Dictionary).get("pos", [0, 0])).distance_to(p)
		if d <= best_d:
			best_d = d
			best = i
	return best


## Does a start point stand on the shown level? ("" = the first level.)
static func on_level(sp: Dictionary, level: String, first_level: String) -> bool:
	var lv := str(sp.get("level", ""))
	if lv.is_empty():
		lv = first_level
	return level.is_empty() or lv.is_empty() or lv == level

# ================================================================ NPCs of the world / place

## The NPCs of the campaign's world (wiki NPC pages), else the NPCs of the campaign (a campaign without a world).
static func world_npcs(campaign_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var wid := str(Campaigns.get_campaign(campaign_id).get("world_id", "")) if not campaign_id.is_empty() else ""
	if not wid.is_empty() and not Wiki.get_world(wid).is_empty():
		var seen := {}
		for e: Variant in Wiki.pages(wid, "npc") + Wiki.pages(wid, "enemy"):
			if not (e is Dictionary):
				continue
			var nid := str(((e as Dictionary).get("extra", {}) as Dictionary).get("dmc_npc", ""))
			if nid.is_empty() or seen.has(nid):
				continue
			seen[nid] = true
			var n := NpcStore.get_npc(nid)
			if not n.is_empty():
				out.append(n)
	else:
		for n in NpcStore.of_campaign(campaign_id):
			out.append(n)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.get("name", "")).naturalnocasecmp_to(str(b.get("name", ""))) < 0)
	return out


## The scene's place: {name, page_id, npc_ids (Atlas), titles (lower case: the place and every place that lies in it)}.
## {} when the scene has no place.
static func scene_place(sc: Dictionary) -> Dictionary:
	var cid := str(sc.get("campaign_id", ""))
	var pid := str(sc.get("place_id", ""))
	if pid.is_empty() or cid.is_empty():
		return {}
	var p := Atlas.get_place(cid, pid)
	if p.is_empty():
		return {}
	var name := str(p.get("name", ""))
	var page_id := str(p.get("page_id", ""))
	var titles := {name.strip_edges().to_lower(): true}
	if not page_id.is_empty():
		var page := Notes.get_note(page_id)
		if not page.is_empty():
			name = str(page.get("title", name))
			titles[name.strip_edges().to_lower()] = true
			for t: String in _places_inside(Wiki.world_id_of(page), name):
				titles[t] = true
	return {"name": name, "page_id": page_id, "npc_ids": (p.get("npc_ids", []) as Array).duplicate() if p.get("npc_ids") is Array else [],
		"titles": titles.keys()}


## Lower-case titles of the place pages that lie (also indirectly) in `title`.
static func _places_inside(wid: String, title: String) -> Array:
	if wid.is_empty():
		return []
	var children := {}   # parent title (lower) -> [child titles (lower)]
	for p: Variant in Wiki.pages(wid, "place"):
		if not (p is Dictionary):
			continue
		var v: Variant = ((p as Dictionary).get("extra", {}) as Dictionary).get("located_in")
		for item: Variant in (v if v is Array else ([v] if v is String and not (v as String).is_empty() else [])):
			var parent := _link_title(str(item))
			if not parent.is_empty():
				(children.get_or_add(parent, []) as Array).append(str((p as Dictionary).get("title", "")).strip_edges().to_lower())
	var out: Array = []
	var todo: Array = [title.strip_edges().to_lower()]
	while not todo.is_empty():
		var t: String = todo.pop_back()
		for c: Variant in children.get(t, []):
			if not out.has(c):
				out.append(c)
				todo.append(c)
	return out


static func _link_title(s: String) -> String:
	var t := s.strip_edges().trim_prefix("!").trim_prefix("[[").trim_suffix("]]")
	return t.get_slice("|", 0).strip_edges().to_lower()


## Is the NPC at the place (Atlas place npc_ids, or its wiki "lives in" is the place or a place inside it)?
static func at_place(npc: Dictionary, place: Dictionary) -> bool:
	if place.is_empty():
		return false
	if (place.get("npc_ids", []) as Array).has(str(npc.get("id", ""))):
		return true
	var loc := str(npc.get("location", "")).strip_edges().to_lower()
	return not loc.is_empty() and (place.get("titles", []) as Array).has(loc)


## {here: [NPCs at the place], more: [the others]} filtered by `text` (name, role, place, faction …).
static func order_npcs(npcs: Array, place: Dictionary, text: String = "") -> Dictionary:
	var here: Array[Dictionary] = []
	var more: Array[Dictionary] = []
	var words := text.strip_edges().to_lower().split(" ", false)
	for n: Variant in npcs:
		if not (n is Dictionary):
			continue
		if not words.is_empty():
			var hay := " ".join(PackedStringArray([str(n.get("name", "")), str(n.get("occupation", "")), str(n.get("species", "")),
				str(n.get("location", "")), str(n.get("faction", ""))])).to_lower()
			if not Array(words).all(func(w: String) -> bool: return hay.contains(w)):
				continue
		if at_place(n, place):
			here.append(n)
		else:
			more.append(n)
	return {"here": here, "more": more}


## "Ferrywoman · Friendly" style role line of an NPC (occupation, else species).
static func role_of(npc: Dictionary) -> String:
	var r := str(npc.get("occupation", "")).strip_edges()
	if r.is_empty():
		r = str(npc.get("species", "")).strip_edges()
	return r
