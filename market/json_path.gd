class_name MarketPath
extends RefCounted
## Tiny JSON path + template engine used by the declarative `json_map` adapter.
##
## Path grammar (see market/README.md):
##   a.b.c            nested keys
##   a[0].b  a.0.b    array index (negative counts from the end)
##   a.*.name         map over every array element (or dictionary value) -> Array
##   a.b|c.d          alternatives: first one that yields a non-empty value
## Field spec (MarketPath.field):
##   "path"                         value at path
##   "https://x/{id}/y?{query}"     template: {name} is looked up in vars first, then as path in the item
##   "=literal"                     constant


## Value at `path` or null.
static func get_value(data: Variant, path: String) -> Variant:
	if path.is_empty():
		return data
	for alt in path.split("|"):
		var v: Variant = _walk(data, _segments(alt.strip_edges()), 0)
		if not is_empty_value(v):
			return v
	return null


static func is_empty_value(v: Variant) -> bool:
	if v == null:
		return true
	if v is String:
		return (v as String).is_empty()
	if v is Array:
		return (v as Array).is_empty()
	if v is Dictionary:
		return (v as Dictionary).is_empty()
	return false


static func _segments(path: String) -> PackedStringArray:
	var out := PackedStringArray()
	for raw in path.split(".", false):
		var s := raw
		var br := s.find("[")
		if br < 0:
			out.append(s)
			continue
		if br > 0:
			out.append(s.substr(0, br))
		while br >= 0:
			var close := s.find("]", br)
			if close < 0:
				break
			out.append(s.substr(br + 1, close - br - 1))
			br = s.find("[", close)
	return out


static func _walk(data: Variant, segs: PackedStringArray, i: int) -> Variant:
	if i >= segs.size():
		return data
	var seg := segs[i]
	if seg == "*":
		var src: Array = []
		if data is Array:
			src = data
		elif data is Dictionary:
			src = (data as Dictionary).values()
		else:
			return null
		var out: Array = []
		for el in src:
			var v: Variant = _walk(el, segs, i + 1)
			if v is Array and segs.slice(i + 1).has("*"):
				out.append_array(v)
			elif v != null:
				out.append(v)
		return out
	if data is Dictionary:
		var d: Dictionary = data
		if d.has(seg):
			return _walk(d[seg], segs, i + 1)
		return null
	if data is Array:
		if not seg.is_valid_int():
			return null
		var a: Array = data
		var idx := seg.to_int()
		if idx < 0:
			idx += a.size()
		if idx < 0 or idx >= a.size():
			return null
		return _walk(a[idx], segs, i + 1)
	return null


## Replace {name} placeholders. Lookup order: vars[name], then path `name` inside item.
## With url_encode the substituted values are percent-encoded (for URL templates).
static func render(template: String, item: Variant, vars: Dictionary = {}, url_encode: bool = false) -> String:
	var out := ""
	var pos := 0
	while true:
		var open := template.find("{", pos)
		if open < 0:
			break
		var close := template.find("}", open)
		if close < 0:
			break
		out += template.substr(pos, open - pos)
		var name := template.substr(open + 1, close - open - 1)
		var val: Variant = vars[name] if vars.has(name) else get_value(item, name)
		var text := to_text(val)
		out += text.uri_encode() if url_encode else text
		pos = close + 1
	return out + template.substr(pos)


## Like render(), but "" when any placeholder has no value (a description template such as
## "{w} × {h} px" is not shown half-filled when the API left the values out).
static func render_complete(template: String, item: Variant, vars: Dictionary = {}) -> String:
	var pos := 0
	while true:
		var open := template.find("{", pos)
		if open < 0:
			break
		var close := template.find("}", open)
		if close < 0:
			break
		var name := template.substr(open + 1, close - open - 1)
		var val: Variant = vars[name] if vars.has(name) else get_value(item, name)
		if to_text(val).strip_edges().is_empty():
			return ""
		pos = close + 1
	return render(template, item, vars)


## Evaluate a mapping field spec against an item (see header).
static func field(item: Variant, spec: Variant, vars: Dictionary = {}) -> Variant:
	if spec == null:
		return null
	if not (spec is String):
		return spec
	var s: String = spec
	if s.is_empty():
		return null
	if s.begins_with("="):
		return s.substr(1)
	if s.find("{") >= 0 and s.find("}") > s.find("{"):
		return render(s, item, vars)
	return get_value(item, s)


## Scalar -> display text ("" for null). Whole floats print without ".0"; arrays join with ", ".
static func to_text(v: Variant) -> String:
	if v == null:
		return ""
	if v is String:
		return v
	if v is float:
		var f: float = v
		if is_equal_approx(f, roundf(f)) and absf(f) < 9.0e15:
			return str(int(roundf(f)))
		return str(f)
	if v is bool:
		return "true" if v else "false"
	if v is Array:
		var parts := PackedStringArray()
		for el in v:
			var t := to_text(el)
			if not t.is_empty():
				parts.append(t)
		return ", ".join(parts)
	if v is Dictionary:
		return ""
	return str(v)


## Anything -> Array of non-empty strings. Strings are split on `sep` (default comma).
static func to_list(v: Variant, sep: String = ",") -> Array:
	var out: Array = []
	if v == null:
		return out
	if v is Array:
		for el in v:
			if el is Array:
				out.append_array(to_list(el, sep))
			else:
				var t := to_text(el).strip_edges()
				if not t.is_empty():
					out.append(t)
		return out
	for part in to_text(v).split(sep, false):
		var t2 := part.strip_edges()
		if not t2.is_empty():
			out.append(t2)
	return out


static func to_number(v: Variant, default: float = 0.0) -> float:
	if v is int or v is float:
		return float(v)
	if v is String:
		var s := (v as String).strip_edges().replace(",", ".")
		var cleaned := ""
		for ch in s:
			if ch.is_valid_int() or ch == "." or (ch == "-" and cleaned.is_empty()):
				cleaned += ch
		if cleaned.is_valid_float():
			return cleaned.to_float()
	return default
