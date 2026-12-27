extends RefCounted
## Pure layout data. A root is an edge or a floating window. Its children are
## split nodes or ordered groups of tabs. Sizes are in unscaled UI units.

const EDGES := ["left", "right", "top", "bottom"]
const PRESETS := ["studio", "adaptive", "assets", "free"]

var roots := {}
var windows := {}
var folded := []
var sizes := {}
var quick_edge := "bottom"
var levels_vertical := false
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
	var details := _ids.duplicate()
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


func group(tabs: Array) -> Dictionary:
	return {"tabs": tabs, "active": tabs[0]}


func leaves(node: Dictionary) -> Array:
	if node.is_empty():
		return []
	if node.has("tabs"):
		return [node]
	return leaves(node.a) + leaves(node.b)


func locate(key: String) -> String:
	for root: String in roots:
		for leaf: Dictionary in leaves(roots[root]):
			if leaf.tabs.has(key):
				return root
	return ""


func leaf_for(key: String) -> Dictionary:
	for leaf: Dictionary in leaves(roots.get(locate(key), {})):
		if leaf.tabs.has(key):
			return leaf
	return {}


func _without(node: Dictionary, key: String) -> Dictionary:
	if node.has("tabs"):
		node.tabs.erase(key)
		if node.tabs.is_empty():
			return {}
		if node.active == key:
			node.active = node.tabs[0]
		return node
	node.a = _without(node.a, key)
	node.b = _without(node.b, key)
	if node.a.is_empty():
		return node.b
	return node.a if node.b.is_empty() else node


func remove(key: String) -> void:
	var root := locate(key)
	if root.is_empty():
		return
	roots[root] = _without(roots[root], key)
	if roots[root].is_empty():
		roots.erase(root)
		windows.erase(root)
		folded.erase(root)


## The insertion index refers to the strip before the dragged tab is removed.
func move(key: String, target: String, zone: String, index := -1) -> void:
	var leaf := leaf_for(target)
	if leaf.is_empty():
		return
	if leaf.tabs.has(key):
		if leaf.tabs.size() == 1:
			return
		if index > leaf.tabs.find(key):
			index -= 1
	remove(key)
	if zone == "center":
		leaf.tabs.insert(index if index >= 0 else leaf.tabs.size(), key)
		leaf.active = key
	else:
		_split(leaf, group([key]), zone)


func _split(node: Dictionary, fresh: Dictionary, zone: String) -> void:
	var old := node.duplicate()
	var before := zone in ["left", "top"]
	var ratio := 0.5
	if zone in ["left", "right"] and (fresh.get("tabs") == ["tools"] or old.get("tabs") == ["tools"]):
		ratio = 0.38 if before == (fresh.get("tabs") == ["tools"]) else 0.62
	node.clear()
	node.merge({"axis": "x" if zone in ["left", "right"] else "y", "ratio": ratio,
		"a": fresh if before else old, "b": old if before else fresh})


func dock(key: String, edge: String) -> void:
	remove(key)
	if roots.has(edge):
		_split(roots[edge], group([key]), "bottom" if edge in ["left", "right"] else "right")
	else:
		roots[edge] = group([key])
	folded.erase(edge)


func detach(key: String, rect: Array) -> void:
	remove(key)
	var root := "float_" + key
	while roots.has(root):
		root += "_"
	roots[root] = group([key])
	windows[root] = rect


func snapshot() -> Dictionary:
	return {"roots": roots, "windows": windows, "folded": folded, "sizes": sizes,
		"quick_edge": quick_edge, "levels_vertical": levels_vertical}.duplicate(true)


## Settings can outlive an editor version. Reject invalid trees, duplicate or
## unknown panels and malformed geometry before touching the current layout.
func restore(data: Variant) -> bool:
	if not data is Dictionary or not data.get("roots") is Dictionary or not data.get("windows") is Dictionary \
			or not data.get("folded") is Array or not data.get("sizes") is Dictionary:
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
	roots = data.roots.duplicate(true)
	windows = data.windows.duplicate(true)
	folded = data.folded.duplicate()
	sizes = data.sizes.duplicate()
	quick_edge = data.quick_edge if data.get("quick_edge") in EDGES else "bottom"
	levels_vertical = data.get("levels_vertical") == true
	return true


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
