extends RefCounted
## Pure layout data. A root is an edge or a floating window. Its children are
## split nodes or ordered groups of tabs. Sizes are in unscaled UI units.
## Strips are slim panels without a tab header (tools, option bars): each edge
## keeps an ordered list, the outermost first, outside of the docked roots.

const EDGES := ["left", "right", "top", "bottom"]
const PRESETS := ["studio", "adaptive", "assets", "free"]

var roots := {}
var windows := {}
var folded := []
var sizes := {}
var strips := {}
var off := []                        # hidden panels that keep their place
var homes := {}                      # panel with a place of its own over the canvas -> that place
var quick_edge := "bottom"
var levels_vertical := false
## mode -> {"roots": {edge: tree}, "strips", "folded", "sizes", "windows"}. A tree is an Array of tabs or
## [axis, ratio, tree, tree]. Without plans: the arrangements of the map and scene editor.
var plans := {}
var extras := []                     # not part of an arrangement until somebody shows them
var strip_edges := {}                # panel -> the edges where it is a strip
var first_homes := {}                # the homes of a fresh arrangement
var _ids: Array


func _init(ids: Array) -> void:
	_ids = ids


func preset(mode: String) -> void:
	quick_edge = "bottom"
	levels_vertical = false
	roots = {}
	windows = {}
	folded = []
	sizes = {}
	strips = {}
	off = []
	homes = first_homes.duplicate()
	if plans.has(mode):
		var plan: Dictionary = plans[mode]
		for edge: String in plan.get("roots", {}):
			var node := _tree(plan.roots[edge])
			if not node.is_empty():
				roots[edge] = node
		folded = plan.get("folded", []).filter(func(edge: String) -> bool: return roots.has(edge))
		sizes = plan.get("sizes", {}).duplicate()
		windows = plan.get("windows", {}).duplicate(true)
		strips = plan.get("strips", {}).duplicate(true)
		return
	var details := _ids.filter(func(key: String) -> bool: return not extras.has(key))
	if details.has("tools"):
		details.erase("tools")
		roots["left"] = group(["tools"])
	if mode in ["assets", "free"] and details.has("assets"):
		details.erase("assets")
		roots["bottom"] = group(["assets"])
	if not details.is_empty():
		roots["right"] = group(details)
	if mode == "adaptive":
		folded = roots.keys()
	if mode == "free":
		for edge: String in roots.keys():
			var key := "float_" + edge
			roots[key] = roots[edge]
			roots.erase(edge)
			windows[key] = {"left": [14, 14, 208, 490], "right": [780, 14, 360, 490],
				"bottom": [240, 280, 510, 270]}[edge]


func _tree(plan: Array) -> Dictionary:
	if plan.size() == 4 and plan[0] in ["x", "y"]:
		var a := _tree(plan[2])
		var b := _tree(plan[3])
		if a.is_empty() or b.is_empty():
			return b if a.is_empty() else a
		return {"axis": plan[0], "ratio": plan[1], "a": a, "b": b}
	var tabs := plan.filter(func(key: String) -> bool: return _ids.has(key))
	return {} if tabs.is_empty() else group(tabs)


func group(tabs: Array) -> Dictionary:
	return {"tabs": tabs, "active": tabs[0]}


func leaves(node: Dictionary) -> Array:
	if node.is_empty():
		return []
	if node.has("tabs"):
		return [node]
	return leaves(node.a) + leaves(node.b)


## The root of a panel, "strip" while it is one, "" while it is not part of the layout.
func locate(key: String) -> String:
	for root: String in roots:
		for leaf: Dictionary in leaves(roots[root]):
			if leaf.tabs.has(key):
				return root
	return "" if strip_edge(key).is_empty() else "strip"


func strip_edge(key: String) -> String:
	for edge: String in strips:
		if strips[edge].has(key):
			return edge
	return ""


func can_strip(key: String, edge: String) -> bool:
	return strip_edges.get(key, []).has(edge)


func leaf_for(key: String) -> Dictionary:
	for leaf: Dictionary in leaves(roots.get(locate(key), {})):
		if leaf.tabs.has(key):
			return leaf
	return {}


## The tree without a panel. `cut` collects how much of the side's width (height) its column had, when it had one of its
## own: the others keep theirs then.
func _without(node: Dictionary, key: String, axis := "", cut := [0.0]) -> Dictionary:
	if node.has("tabs"):
		node.tabs.erase(key)
		if node.tabs.is_empty():
			return {}
		if node.active == key:
			node.active = node.tabs[0]
		return node
	var from_a := [0.0]
	var from_b := [0.0]
	var a := _without(node.a, key, axis, from_a)
	var b := _without(node.b, key, axis, from_b)
	var part := float(node.ratio)
	if node.axis != axis:
		if a.is_empty() or b.is_empty():
			return b if a.is_empty() else a
	else:
		cut[0] = part * (1.0 if a.is_empty() else from_a[0]) + (1.0 - part) * (1.0 if b.is_empty() else from_b[0])
		if a.is_empty() or b.is_empty():
			return b if a.is_empty() else a
		node.ratio = clampf(part * (1.0 - from_a[0]) / maxf(0.05, 1.0 - cut[0]), 0.1, 0.9)
	node.a = a
	node.b = b
	return node


func remove(key: String) -> void:
	off.erase(key)
	var edge := strip_edge(key)
	if not edge.is_empty():
		strips[edge].erase(key)
		if strips[edge].is_empty():
			strips.erase(edge)
		return
	var root := locate(key)
	if root.is_empty():
		return
	var cut := [0.0]
	roots[root] = _without(roots[root], key, "x" if root in ["left", "right"] else "y", cut)
	if sizes.has(root) and cut[0] < 0.95:
		sizes[root] *= 1.0 - cut[0]
	if roots[root].is_empty():
		roots.erase(root)
		windows.erase(root)
		folded.erase(root)


func move(key: String, target: String, zone: String, index := -1) -> void:
	move_all([key], target, zone, index)


## Takes panels out and returns them as one group, the one in front stays in front.
func _take(keys: Array) -> Dictionary:
	var fresh := group(keys.duplicate())
	for key: String in keys:
		if leaf_for(key).get("active") == key:
			fresh.active = key
			break
	for key: String in keys:
		remove(key)
	return fresh


## Tabs next to `target` (zone "center", before the tab at `index`) or beside its group (zone = the side).
## The insertion index refers to the group before the dragged tabs are removed.
func move_all(keys: Array, target: String, zone: String, index := -1) -> void:
	var leaf := leaf_for(target)
	if leaf.is_empty() or leaf.tabs.all(func(key: String) -> bool: return keys.has(key)):
		return
	if index >= 0:
		index -= leaf.tabs.slice(0, index).filter(func(key: String) -> bool: return keys.has(key)).size()
	var fresh := _take(keys)
	if zone == "center":
		var at: int = index if index >= 0 else leaf.tabs.size()
		for i in keys.size():
			leaf.tabs.insert(at + i, keys[i])
		leaf.active = fresh.active
	else:
		_split(leaf, fresh, zone)


## A column of its own along the whole side (a row above or below): at the outer edge or, `inner`, next to the canvas.
## `had`: what the side takes now, `width`: what the new column gets (unscaled px).
func column(keys: Array, edge: String, inner: bool, had: float, width: float) -> void:
	var fresh := _take(keys)
	if roots.has(edge):
		var before := (edge in ["left", "top"]) != inner
		var sideways := edge in ["left", "right"]
		_split(roots[edge], fresh, ("left" if before else "right") if sideways else ("top" if before else "bottom"))
		var total := maxf(1.0, had + width)
		roots[edge].ratio = clampf((width if before else had) / total, 0.1, 0.9)
		sizes[edge] = total
	else:
		roots[edge] = fresh
	folded.erase(edge)


func _split(node: Dictionary, fresh: Dictionary, zone: String) -> void:
	var old := node.duplicate()
	var before := zone in ["left", "top"]
	var ratio := 0.5
	if zone in ["left", "right"] and (fresh.get("tabs") == ["tools"] or old.get("tabs") == ["tools"]):
		ratio = 0.38 if before == (fresh.get("tabs") == ["tools"]) else 0.62
	node.clear()
	node.merge({"axis": "x" if zone in ["left", "right"] else "y", "ratio": ratio,
		"a": fresh if before else old, "b": old if before else fresh})


## `index` (strips only): the place among the strips of that edge, -1 = next to the canvas.
func dock(key: String, edge: String, index := -1) -> void:
	if can_strip(key, edge):
		if strip_edge(key) == edge and index > strips[edge].find(key):
			index -= 1
		remove(key)
		if not strips.has(edge):
			strips[edge] = []
		strips[edge].insert(clampi(index, 0, strips[edge].size()) if index >= 0 else strips[edge].size(), key)
		return
	remove(key)
	if roots.has(edge):
		_split(roots[edge], group([key]), "bottom" if edge in ["left", "right"] else "right")
	else:
		roots[edge] = group([key])
	folded.erase(edge)


func detach(key: String, rect: Array) -> void:
	detach_all([key], rect)


func detach_all(keys: Array, rect: Array) -> void:
	var fresh := _take(keys)
	var root := "float_" + str(keys[0])
	while roots.has(root):
		root += "_"
	roots[root] = fresh
	windows[root] = rect


func snapshot() -> Dictionary:
	return {"roots": roots, "windows": windows, "folded": folded, "sizes": sizes, "strips": strips, "off": off, "homes": homes,
		"quick_edge": quick_edge, "levels_vertical": levels_vertical}.duplicate(true)


## Settings can outlive an editor version. Reject invalid trees, duplicate or
## unknown panels and malformed geometry before touching the current layout.
func restore(data: Variant) -> bool:
	if not data is Dictionary or not data.get("roots") is Dictionary or not data.get("windows") is Dictionary \
			or not data.get("folded") is Array or not data.get("sizes") is Dictionary \
			or not data.get("strips", {}) is Dictionary or not data.get("homes", {}) is Dictionary:
		return false
	var seen := []
	for edge: Variant in data.folded:
		if not edge in EDGES or not data.roots.has(edge):
			return false
	for edge: Variant in data.sizes:
		if not edge in EDGES or not _number(data.sizes[edge]):
			return false
	for root: String in data.roots:
		if not root in EDGES:
			var r: Variant = data.windows.get(root)
			if not root.begins_with("float_") or not r is Array or r.size() != 4 or not r.all(_number):
				return false
		if not _valid(data.roots[root], seen, 0):
			return false
	for edge: Variant in data.get("strips", {}):
		if not edge in EDGES or not data.strips[edge] is Array or data.strips[edge].is_empty():
			return false
		for key: Variant in data.strips[edge]:
			if not key is String or not can_strip(key, edge) or seen.has(key):
				return false
			seen.append(key)
	roots = data.roots.duplicate(true)
	windows = data.windows.duplicate(true)
	folded = data.folded.duplicate()
	sizes = data.sizes.duplicate()
	strips = data.get("strips", {}).duplicate(true)
	off = seen.filter(func(key: String) -> bool: return data.get("off") is Array and data.off.has(key))
	homes = first_homes.duplicate()
	for key: String in homes:
		homes[key] = str(data.get("homes", {}).get(key, homes[key]))
	quick_edge = data.quick_edge if data.get("quick_edge") in EDGES else "bottom"
	levels_vertical = data.get("levels_vertical") == true
	return true


## Two panels became one (after an update): in a saved arrangement `into` stands where `old` was, if that was shown;
## its own place is given up then.
func absorb(data: Variant, old: String, into: String) -> Variant:
	var both: RefCounted = get_script().new(_ids + [old])
	both.strip_edges = strip_edges
	if not both.restore(data) or both.locate(old).is_empty():
		return data
	both.remove(into)
	both.off.erase(old)
	return JSON.parse_string(JSON.stringify(both.snapshot()).replace('"%s"' % old, '"%s"' % into))


func _number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


func _valid(node: Variant, seen: Array, depth: int) -> bool:
	if not node is Dictionary or depth > _ids.size():
		return false
	if node.has("tabs"):
		if not node.tabs is Array or not node.tabs.has(node.get("active")):
			return false
		for key: Variant in node.tabs:
			if not _ids.has(key) or seen.has(key):
				return false
			seen.append(key)
		return true
	return node.get("axis") in ["x", "y"] and _number(node.get("ratio")) \
		and _valid(node.get("a"), seen, depth + 1) and _valid(node.get("b"), seen, depth + 1)
