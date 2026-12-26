class_name MapAttach
extends RefCounted
## Attachments and mounts (wave 9, KEY layersedit) — pure data, static, headless-safe. Used by MapView (map items),
## the map editor and Play (scene items): the same fields on tokens, map objects and runtime scene items.
##
## FIELDS (Model.token() / Model.map_object(); runtime scene items use the same keys)
##   attached_to      id of the parent (a token, an object or a runtime item; "" = free)
##   attach_kind      "attach" (torch, condition marker, banner …) | "ride" (rider on a mount)
##   attach_offset    [x, y] px in the PARENT's local frame (rotates with the parent)
##   attach_rotation  degrees relative to the parent's rotation
## World pose of a child = parent.pos + offset.rotated(parent.rotation), rotation = parent.rotation + attach_rotation.
## Positions are item centres (`pos`), rotations degrees (`rotation`) — tokens, objects and runtime items alike.
##
## RULES
##   * moving / rotating a parent moves its children (recursively: a mount carries its rider, the rider's torch);
##     follow() writes the new poses into the child dictionaries, MapView calls it on every update of a parent.
##   * moving a child by itself keeps it attached: refresh_offset() stores the new offset.
##   * deleting a parent DETACHES its direct children and leaves them where they are (on_deleted()).
##   * cycles and self-attachment are refused (would_cycle()).
##   * mount(): rider -> mount; the mount token moves to the fixed layer "mount" (riders stay "character").
##
## wave 10 (KEY linking, D13): CONSTRAINTS per child — `attach_inherit` = the subset of INHERIT the child takes from its
## parent: position, rotation, scale, flip, visible, lock, delete, copy. A MISSING key = LEGACY (links made before wave 10:
## position + rotation + visible; delete detaches, copy leaves the child behind, lock / scale / flip are not inherited).
## New links get the kind's default (KIND_DEFAULTS): "attach" (torch, marker …) everything, "ride" (rider on a mount)
## position + rotation + visible. Tokens are never deleted with a parent (only detached). `attach_ref` remembers the
## parent's and the child's scale (object scale / token size) and flip at the moment of linking (re-taken whenever the
## child is moved by itself): a parent resized by k scales the offset by k (and the child's own scale with "scale"),
## a parent flipped mirrors the offset (and flips the child with "flip"; a mirrored relative rotation turns to −r).
## SQUADS (D14): `squad` = the squad's name ("" = none); members of one squad move together (squad_expand), their
## attachments follow their parents as usual. Cycles in saved data are repaired on load (sanitize()).

const ATTACH := "attach"
const RIDE := "ride"
const MAX_DEPTH := 16
## wave 10 (linking, D13): what a child can take from its parent (the attachment behaviours).
const INHERIT: Array[String] = ["position", "rotation", "scale", "flip", "visible", "lock", "delete", "copy"]
## English labels of INHERIT (translated at display).
const INHERIT_LABELS := {"position": "Position", "rotation": "Rotation", "scale": "Size", "flip": "Mirroring",
	"visible": "Visibility", "lock": "Lock state", "delete": "Deleting", "copy": "Copying"}
## Links without `attach_inherit` (made before wave 10) keep exactly their old behaviour.
const LEGACY: Array[String] = ["position", "rotation", "visible"]
const KIND_DEFAULTS := {
	"attach": ["position", "rotation", "scale", "flip", "visible", "lock", "delete", "copy"],
	"ride": ["position", "rotation", "visible"],
}
## Every link field a conversion / copy carries over (plus `squad`).
const LINK_KEYS: Array[String] = ["attached_to", "attach_kind", "attach_offset", "attach_rotation", "attach_inherit", "attach_ref"]


static func parent_id(item: Dictionary) -> String:
	return str(item.get("attached_to", ""))


static func is_attached(item: Dictionary) -> bool:
	return not parent_id(item).is_empty()


## {pos: Vector2, rot: float (degrees), scale: float (object scale / token size), fh, fv: bool} of an item.
static func pose(item: Dictionary) -> Dictionary:
	return {"pos": Store.v2(item.get("pos", [0, 0])), "rot": Store.f(item.get("rotation", 0.0)), "scale": scale_of(item),
		"fh": bool(item.get("flip_h", false)), "fv": bool(item.get("flip_v", false))}


## A token dictionary (as opposed to a map object / scene item) — tokens carry a disposition / character link.
static func is_token(item: Dictionary) -> bool:
	return item.has("disposition") or item.has("character_id") or item.has("hp_max")


## Size factor of an item: token size in cells, object / scene item scale.
static func scale_of(item: Dictionary) -> float:
	return absf(Store.f(item.get("size" if is_token(item) else "scale", 1.0), 1.0))


static func _set_scale(item: Dictionary, s: float) -> void:
	if is_token(item):
		item["size"] = clampf(s, 0.25, 12.0)
	else:
		item["scale"] = clampf(s, 0.05, 40.0)

# ---------------------------------------------------------------- constraints (wave 10, linking)

## The constraint set of a child (LEGACY when it has none).
static func inherit_of(item: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var raw: Variant = item.get("attach_inherit")
	if not (raw is Array):
		out.assign(LEGACY)
		return out
	for k: Variant in raw:
		if INHERIT.has(str(k)) and not out.has(str(k)):
			out.append(str(k))
	return out


## Does the child take `what` (one of INHERIT) from its parent?
static func inherits(item: Dictionary, what: String) -> bool:
	return inherit_of(item).has(what)


## Has the child an explicit constraint set (made in wave 10 or edited), or the legacy behaviour?
static func is_legacy(item: Dictionary) -> bool:
	return not (item.get("attach_inherit") is Array)


## Default constraint set of a link kind.
static func defaults_for(kind: String) -> Array[String]:
	var out: Array[String] = []
	out.assign(KIND_DEFAULTS.get(kind, KIND_DEFAULTS[ATTACH]))
	return out


## Set the child's constraints (unknown keys dropped, INHERIT order). Re-takes the reference pose so nothing jumps.
static func set_inherit(item: Dictionary, keys: Array, parent: Dictionary = {}) -> void:
	var out: Array = []
	for k in INHERIT:
		if keys.has(k):
			out.append(k)
	item["attach_inherit"] = out
	if not parent.is_empty():
		_take_ref(item, parent)


## Remember the parent's and the child's scale / flip (the reference for scale / flip propagation).
static func _take_ref(child: Dictionary, parent: Dictionary) -> void:
	if is_legacy(child):
		return
	child["attach_ref"] = {"ps": scale_of(parent), "pfh": bool(parent.get("flip_h", false)), "pfv": bool(parent.get("flip_v", false)),
		"cs": scale_of(child), "cfh": bool(child.get("flip_h", false)), "cfv": bool(child.get("flip_v", false))}


## id -> item for a list of item dictionaries.
static func index(items: Array) -> Dictionary:
	var out := {}
	for it: Variant in items:
		if it is Dictionary:
			out[str((it as Dictionary).get("id", ""))] = it
	return out


## Direct children of a parent.
static func children_of(items: Array, pid: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if pid.is_empty():
		return out
	for it: Variant in items:
		if it is Dictionary and parent_id(it) == pid:
			out.append(it)
	return out


## All descendants, parents before their children (breadth first, cycle-safe).
static func descendants(items: Array, pid: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen := {pid: true}
	var front: Array[String] = [pid]
	var depth := 0
	while not front.is_empty() and depth < MAX_DEPTH:
		var next: Array[String] = []
		for p in front:
			for c in children_of(items, p):
				var cid := str(c.get("id", ""))
				if seen.has(cid):
					continue
				seen[cid] = true
				out.append(c)
				next.append(cid)
		front = next
		depth += 1
	return out


static func has_children(items: Array, pid: String) -> bool:
	for it: Variant in items:
		if it is Dictionary and parent_id(it) == pid:
			return true
	return false


## Why attaching child_id to pid is refused: "" (allowed) | "self" | "cycle" (the parent hangs on the child) | "depth"
## (the chain would get deeper than MAX_DEPTH) | "missing".
static func link_error(items: Array, child_id: String, pid: String) -> String:
	if child_id.is_empty() or pid.is_empty():
		return "missing"
	if child_id == pid:
		return "self"
	var idx := index(items)
	var cur := pid
	var depth := 0
	while not cur.is_empty() and depth <= MAX_DEPTH:
		if cur == child_id:
			return "cycle"
		cur = parent_id(idx.get(cur, {}))
		depth += 1
	if depth > MAX_DEPTH:
		return "depth"
	# the child's own subtree hangs below the new parent: the whole chain must stay within MAX_DEPTH
	var below := 0
	var front: Array[String] = [child_id]
	var seen := {child_id: true}
	while not front.is_empty() and below <= MAX_DEPTH:
		var next: Array[String] = []
		for p in front:
			for c in children_of(items, p):
				var cid := str(c.get("id", ""))
				if not seen.has(cid):
					seen[cid] = true
					next.append(cid)
		if next.is_empty():
			break
		front = next
		below += 1
	return "depth" if depth + below > MAX_DEPTH else ""


## A refused link as a (translated) toast text; child_name: the child's display name.
static func link_error_text(err: String, child_name: String = "") -> String:
	match err:
		"self":
			return I18n.t("An item cannot be attached to itself.")
		"cycle":
			return I18n.t("Not attached: “%s” already carries this item (a chain cannot close into a ring).") % child_name
		"depth":
			return I18n.t("Not attached: attachment chains are limited to %d levels.") % MAX_DEPTH
	return I18n.t("Not attached: the item is gone.")


## Would attaching child_id to parent_id create a cycle (or attach an item to itself)?
static func would_cycle(items: Array, child_id: String, pid: String) -> bool:
	if child_id.is_empty() or child_id == pid:
		return true
	var idx := index(items)
	var cur := pid
	var depth := 0
	while not cur.is_empty() and depth <= MAX_DEPTH:
		if cur == child_id:
			return true
		var p: Dictionary = idx.get(cur, {})
		cur = parent_id(p)
		depth += 1
	return depth > MAX_DEPTH


## Offset + relative rotation of `child` as seen from `parent` (current world poses).
static func offset_for(child: Dictionary, parent: Dictionary) -> Dictionary:
	var c := pose(child)
	var p := pose(parent)
	var off: Vector2 = ((c["pos"] as Vector2) - (p["pos"] as Vector2)).rotated(-deg_to_rad(float(p["rot"])))
	return {"offset": off, "rotation": fposmod(float(c["rot"]) - float(p["rot"]) + 180.0, 360.0) - 180.0}


## World pose of a child for a given parent pose: {pos, rot} (+ scale, fh, fv when the child inherits scale / flip).
## wave 10 (linking): only the inherited parts follow; a resized parent scales the offset, a flipped one mirrors it.
## linking-fix: the OFFSET always follows the parent's size and mirroring once the link has a reference (every new link,
## riders too: a rider stays on the saddle of a resized / turned-round horse); "scale" / "flip" decide only whether the
## child's OWN size / mirroring follows. Legacy links (no attach_ref) keep the plain offset.
static func world_pose(child: Dictionary, parent_pose: Dictionary) -> Dictionary:
	var inh := inherit_of(child)
	var off := Store.v2(child.get("attach_offset", [0, 0]))
	var pr := float(parent_pose.get("rot", 0.0))
	var ref: Dictionary = child.get("attach_ref", {}) if child.get("attach_ref") is Dictionary else {}
	var k := 1.0
	var mx := 1.0
	var my := 1.0
	if not ref.is_empty():
		if Store.f(ref.get("ps", 0.0)) > 0.0001:
			k = float(parent_pose.get("scale", Store.f(ref["ps"]))) / Store.f(ref["ps"])
		# a partial parent pose (drag previews: pos + rot only) keeps the reference's flip
		mx = -1.0 if bool(parent_pose.get("fh", ref.get("pfh", false))) != bool(ref.get("pfh", false)) else 1.0
		my = -1.0 if bool(parent_pose.get("fv", ref.get("pfv", false))) != bool(ref.get("pfv", false)) else 1.0
	var rel := Store.f(child.get("attach_rotation", 0.0))
	if mx * my < 0.0:
		rel = -rel
	var out := {
		"pos": (parent_pose["pos"] as Vector2) + (off * k * Vector2(mx, my)).rotated(deg_to_rad(pr)) if inh.has("position") else Store.v2(child.get("pos", [0, 0])),
		"rot": pr + rel if inh.has("rotation") else Store.f(child.get("rotation", 0.0)),
	}
	if not ref.is_empty():
		if inh.has("scale"):
			out["scale"] = Store.f(ref.get("cs", 1.0), 1.0) * k
		if inh.has("flip"):
			out["fh"] = bool(ref.get("cfh", false)) != (mx < 0.0)
			out["fv"] = bool(ref.get("cfv", false)) != (my < 0.0)
	return out


## Attach child to parent at their current poses. kind ATTACH | RIDE. Returns false (nothing changed) for cycles.
static func attach(items: Array, child: Dictionary, parent: Dictionary, kind: String = ATTACH) -> bool:
	var cid := str(child.get("id", ""))
	var pid := str(parent.get("id", ""))
	if pid.is_empty() or would_cycle(items, cid, pid):
		return false
	var o := offset_for(child, parent)
	child["attached_to"] = pid
	child["attach_kind"] = kind if kind in [ATTACH, RIDE] else ATTACH
	child["attach_offset"] = Store.arr(o["offset"])
	child["attach_rotation"] = float(o["rotation"])
	# wave 10 (linking, D13): a NEW link gets its kind's constraint set (tokens are never deleted with a parent)
	child["attach_inherit"] = defaults_for(str(child["attach_kind"]))
	_take_ref(child, parent)
	return true


## Detach (the child stays where it is).
static func detach(child: Dictionary) -> void:
	child["attached_to"] = ""
	child["attach_kind"] = ""
	child["attach_offset"] = [0.0, 0.0]
	child["attach_rotation"] = 0.0
	child.erase("attach_inherit")
	child.erase("attach_ref")


## Rider -> mount. The mount token goes to the fixed layer "mount" (when it was on "character"). Returns success.
static func mount(items: Array, rider: Dictionary, mount_item: Dictionary) -> bool:
	if not attach(items, rider, mount_item, RIDE):
		return false
	if str(mount_item.get("frame", "")) in ["", "character"]:
		mount_item["frame"] = "mount"   # tokens (character) and objects (own sub-layer) alike
	return true


## Riders of a mount.
static func riders(items: Array, mount_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in children_of(items, mount_id):
		if str(c.get("attach_kind", "")) == RIDE:
			out.append(c)
	return out


## The mount a rider sits on ({} if none).
static func mount_of(items: Array, rider: Dictionary) -> Dictionary:
	if str(rider.get("attach_kind", "")) != RIDE:
		return {}
	return index(items).get(parent_id(rider), {})


## Store the child's current pose as its offset (it was moved by itself). No-op for free items.
static func refresh_offset(child: Dictionary, parent: Dictionary) -> void:
	if parent.is_empty() or not is_attached(child):
		return
	var o := offset_for(child, parent)
	child["attach_offset"] = Store.arr(o["offset"])
	child["attach_rotation"] = float(o["rotation"])
	_take_ref(child, parent)   # wave 10: the current scale / flip become the reference


## Poses of all descendants for a (possibly temporary) parent pose, without writing anything:
## {child id: {pos, rot}} — MapView uses it while a token is dragged.
static func follow_poses(items: Array, pid: String, parent_pose: Dictionary) -> Dictionary:
	var out := {pid: parent_pose}
	for c in descendants(items, pid):
		var pp: Variant = out.get(parent_id(c))
		if pp is Dictionary:
			var wp := pose(c)   # wave 10: parts the child does not inherit stay its own (grandchildren read them)
			wp.merge(world_pose(c, pp), true)
			out[str(c.get("id", ""))] = wp
	out.erase(pid)
	return out


## Move every descendant of `pid` to its place relative to the parent's current pose (writes pos + rotation into the
## child dictionaries). Returns the children that changed.
static func follow(items: Array, pid: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var idx := index(items)
	var parent: Dictionary = idx.get(pid, {})
	if parent.is_empty():
		return out
	var poses := follow_poses(items, pid, pose(parent))
	for cid: String in poses:
		var c: Dictionary = idx.get(cid, {})
		if c.is_empty():
			continue
		var np: Dictionary = poses[cid]
		var old := pose(c)
		var same: bool = (old["pos"] as Vector2).is_equal_approx(np["pos"]) and is_equal_approx(float(old["rot"]), float(np["rot"]))
		if np.has("scale") and not is_equal_approx(float(old["scale"]), float(np["scale"])):
			same = false
		if np.has("fh") and (bool(old["fh"]) != bool(np["fh"]) or bool(old["fv"]) != bool(np["fv"])):
			same = false
		if same:
			continue
		c["pos"] = Store.arr(np["pos"])
		if c.has("rotation") or not is_zero_approx(float(np["rot"])):
			c["rotation"] = float(np["rot"])
		if np.has("scale") and not is_equal_approx(float(old["scale"]), float(np["scale"])):
			_set_scale(c, float(np["scale"]))
		if np.has("fh") and (bool(old["fh"]) != bool(np["fh"]) or bool(old["fv"]) != bool(np["fv"])):
			c["flip_h"] = bool(np["fh"])
			c["flip_v"] = bool(np["fv"])
		out.append(c)
	return out


## Ids of the top parents (not attached themselves, or attached to something missing) of every attached item.
static func roots(items: Array) -> PackedStringArray:
	var idx := index(items)
	var out := {}
	for it: Variant in items:
		if not (it is Dictionary) or not is_attached(it):
			continue
		var cur: Dictionary = it
		var depth := 0
		while is_attached(cur) and idx.has(parent_id(cur)) and depth <= MAX_DEPTH:
			cur = idx[parent_id(cur)]
			depth += 1
		if cur != it:
			out[str(cur.get("id", ""))] = true
	return PackedStringArray(out.keys())


## layersedit-fix: put every attached item at its place relative to its (top) parent — after the parents were replaced
## from a saved state (Play's scene reload) while the children came from the map file. Returns the moved children.
static func follow_all(items: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for pid in roots(items):
		out.append_array(follow(items, pid))
	return out


## wave 10 (linking, D13): the ids deleting `ids` also deletes — descendants that inherit "delete" (through a chain of
## such links). Tokens are never deleted with a parent (they are detached by on_deleted()). Returns the EXTRA ids.
static func delete_plan(items: Array, ids: Array) -> Array[String]:
	var out: Array[String] = []
	var gone := {}
	for id: Variant in ids:
		gone[str(id)] = true
	var front: Array = ids.map(func(x: Variant) -> String: return str(x))
	var depth := 0
	while not front.is_empty() and depth <= MAX_DEPTH:
		var next: Array = []
		for p: String in front:
			for c in children_of(items, p):
				var cid := str(c.get("id", ""))
				if gone.has(cid) or is_token(c) or not inherits(c, "delete"):
					continue
				gone[cid] = true
				out.append(cid)
				next.append(cid)
		front = next
		depth += 1
	return out


## wave 10 (linking, D13): `ids` plus every descendant that inherits "copy" (through a chain of such links), in order.
static func copy_set(items: Array, ids: Array) -> Array[String]:
	var out: Array[String] = []
	for id: Variant in ids:
		if not out.has(str(id)):
			out.append(str(id))
	var front: Array[String] = out.duplicate()
	var depth := 0
	while not front.is_empty() and depth <= MAX_DEPTH:
		var next: Array[String] = []
		for p in front:
			for c in children_of(items, p):
				var cid := str(c.get("id", ""))
				if not out.has(cid) and inherits(c, "copy"):
					out.append(cid)
					next.append(cid)
		front = next
		depth += 1
	return out


## wave 10 (linking, D13): is the item locked through a parent (a chain of links that inherit "lock")?
static func locked_by_parent(items: Array, item: Dictionary) -> bool:
	var idx := index(items)
	var cur := item
	var depth := 0
	while is_attached(cur) and inherits(cur, "lock") and depth <= MAX_DEPTH:
		var p: Dictionary = idx.get(parent_id(cur), {})
		if p.is_empty():
			return false
		if bool(p.get("locked", false)):
			return true
		cur = p
		depth += 1
	return false


## Copies of linked items: ids remapped through id_map (old id -> new id). A copy whose parent was copied hangs on the
## parent's copy; one whose parent stayed behind is detached. Squads: a squad copied with two or more members becomes a
## new squad (`new_squad.call(old_name)` gives its name), a lone copied member leaves the squad. items: the copies.
static func remap_links(items: Array, id_map: Dictionary, new_squad: Callable = Callable()) -> void:
	var counts := {}
	for it: Variant in items:
		if it is Dictionary and not squad_of(it).is_empty():
			counts[squad_of(it)] = int(counts.get(squad_of(it), 0)) + 1
	var names := {}
	for it: Variant in items:
		if not (it is Dictionary):
			continue
		var d: Dictionary = it
		var pid := parent_id(d)
		if id_map.has(pid):
			d["attached_to"] = id_map[pid]
		elif is_attached(d):
			detach(d)
		var sq := squad_of(d)
		if not sq.is_empty():
			if int(counts.get(sq, 0)) < 2 or not new_squad.is_valid():
				d["squad"] = ""
			else:
				if not names.has(sq):
					names[sq] = str(new_squad.call(sq))
				d["squad"] = names[sq]


## wave 10 (linking): repair links in saved data — self-links and the link that closes a ring are cut (the item stays
## where it is). Returns how many links were cut.
static func sanitize(items: Array) -> int:
	var idx := index(items)
	var cut := 0
	for it: Variant in items:
		if not (it is Dictionary) or not is_attached(it):
			continue
		var d: Dictionary = it
		var id := str(d.get("id", ""))
		if parent_id(d) == id:
			detach(d)
			cut += 1
			continue
		# walk up: reaching the item itself again = it closes a ring -> cut its own link
		var cur := parent_id(d)
		var depth := 0
		while not cur.is_empty() and depth <= MAX_DEPTH + 1:
			if cur == id:
				detach(d)
				cut += 1
				break
			cur = parent_id(idx.get(cur, {}))
			depth += 1
	return cut

# ---------------------------------------------------------------- squads (wave 10, linking, D14)

static func squad_of(item: Dictionary) -> String:
	return str(item.get("squad", ""))


## Members of a squad (dictionaries by reference).
static func squad_members(items: Array, squad: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if squad.is_empty():
		return out
	for it: Variant in items:
		if it is Dictionary and squad_of(it) == squad:
			out.append(it)
	return out


## Squad names in use, sorted.
static func squads(items: Array) -> PackedStringArray:
	var seen := {}
	for it: Variant in items:
		if it is Dictionary and not squad_of(it).is_empty():
			seen[squad_of(it)] = true
	var out := PackedStringArray(seen.keys())
	out.sort()
	return out


## A squad name not in use yet: "<base> N" (base English source, translated by the caller).
static func free_squad_name(items: Array, base: String) -> String:
	var used := squads(items)
	var n := 1
	while used.has("%s %d" % [base, n]):
		n += 1
	return "%s %d" % [base, n]


## `ids` plus the other members of their squads (each once).
static func squad_expand(items: Array, ids: Array) -> Array[String]:
	# Dictionary insertion order preserves the original ids first, then squads in the
	# order they were selected, and members in document order. Scan the pool just once.
	var selected := {}
	for id: Variant in ids:
		selected[str(id)] = true
	var idx := index(items)
	var groups := {}
	for id: String in selected:
		var sq := squad_of(idx.get(id, {}))
		if not sq.is_empty():
			groups.get_or_add(sq, [])
	if not groups.is_empty():
		for it: Variant in items:
			if it is Dictionary:
				var sq := squad_of(it)
				if groups.has(sq):
					groups[sq].append(str(it.get("id", "")))
		for members: Array in groups.values():
			for id: String in members:
				selected[id] = true
	var out: Array[String] = []
	out.assign(selected.keys())
	return out


## Of a set of items that move together, the ones that must be moved themselves: an item whose position follows a parent
## (directly or through its chain) that moves too is left out — it follows anyway (no double moves).
static func move_roots(items: Array, ids: Array) -> Array[String]:
	var idx := index(items)
	var moving := {}
	for id: Variant in ids:
		moving[str(id)] = true
	var out: Array[String] = []
	for id: Variant in ids:
		var cur: Dictionary = idx.get(str(id), {})
		var depth := 0
		var follows := false
		while is_attached(cur) and inherits(cur, "position") and depth <= MAX_DEPTH:
			if moving.has(parent_id(cur)):
				follows = true
				break
			cur = idx.get(parent_id(cur), {})
			depth += 1
		if not follows:
			out.append(str(id))
	return out


## A parent was deleted: its direct children are detached and stay in place. Returns them.
static func on_deleted(items: Array, deleted_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in children_of(items, deleted_id):
		detach(c)
		out.append(c)
	return out
