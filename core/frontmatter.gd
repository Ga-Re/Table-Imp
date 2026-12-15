class_name Frontmatter
extends RefCounted
## YAML frontmatter reader/writer for Markdown notes (Obsidian compatible).
## Understood values: strings (plain / "double" / 'single' quoted), numbers, booleans, inline lists
## [a, "b, c"] and dash lists of scalars. Everything else a vault may contain — block scalars (`>`, `|`),
## nested maps, lists of maps, plain scalars continued on indented lines — is kept VERBATIM: its meta
## value is a raw wrapper {"__yaml": "<text after the colon incl. continuation lines>"} that compose()
## writes back unchanged, so a round trip through Table Imp never damages foreign properties.

const RAW_KEY := "__yaml"


## -> {"meta": Dictionary, "body": String}
static func parse(text: String) -> Dictionary:
	var t := text.replace("\r\n", "\n")
	if not t.begins_with("---\n"):
		return {"meta": {}, "body": t}
	var end := t.find("\n---", 3)
	if end < 0:
		return {"meta": {}, "body": t}
	var head := t.substr(4, end - 4)
	var rest_start := t.find("\n", end + 1)
	var body := "" if rest_start < 0 else t.substr(rest_start + 1)
	var meta := {}
	var lines := head.split("\n")
	var i := 0
	while i < lines.size():
		var line: String = lines[i]
		i += 1
		if line.strip_edges().is_empty() or line.begins_with("#") or line.begins_with(" ") or line.begins_with("\t") or line.begins_with("-"):
			continue  # blank, comment or stray continuation without a key
		var idx := _key_colon(line)
		if idx <= 0:
			continue
		var key := line.substr(0, idx).strip_edges()
		if key.length() >= 2 and (key.begins_with("\"") or key.begins_with("'")):
			key = str(_scalar(key))
		var after := line.substr(idx + 1)
		var val := after.strip_edges()
		# continuation lines: indented lines, dash items and blank lines up to the next key
		var cont := PackedStringArray()
		while i < lines.size():
			var nl: String = lines[i]
			if nl.begins_with(" ") or nl.begins_with("\t") or nl.begins_with("-") or nl.strip_edges().is_empty():
				cont.append(nl)
				i += 1
			else:
				break
		while not cont.is_empty() and cont[cont.size() - 1].strip_edges().is_empty():
			cont.remove_at(cont.size() - 1)
		meta[key] = _value(after, val, cont)
	return {"meta": meta, "body": body.trim_prefix("\n")}


static func _value(after: String, val: String, cont: PackedStringArray) -> Variant:
	var raw := {RAW_KEY: after + ("\n" + "\n".join(cont) if not cont.is_empty() else "")}
	if val.begins_with("#"):
		val = ""
	if cont.is_empty():
		if val.is_empty():
			return []
		if val.begins_with("[") and val.ends_with("]"):
			var items: Variant = _inline_list(val.substr(1, val.length() - 2))
			return items if items is Array else raw
		if val.begins_with("{") or val.begins_with("|") or val.begins_with(">") or val.begins_with("&") or val.begins_with("*") or val.begins_with("!"):
			return raw
		if (val.begins_with("\"") and not (val.length() >= 2 and val.ends_with("\""))) or (val.begins_with("'") and not (val.length() >= 2 and val.ends_with("'"))):
			return raw
		return _scalar(_strip_comment(val))
	# continuation present: only "key:" + a plain dash list of scalars is understood
	if not val.is_empty():
		return raw
	var items: Array = []
	for c in cont:
		var s := c.strip_edges()
		if s.is_empty():
			continue
		if not s.begins_with("- ") and s != "-":
			return raw
		var item := s.substr(1).strip_edges()
		if item.is_empty() or item.begins_with("[") or item.begins_with("{") or item.begins_with("|") or item.begins_with(">") or item.begins_with("- "):
			return raw
		if not (item.begins_with("\"") or item.begins_with("'")) and _key_colon(item) > 0:
			return raw  # list of maps
		if (item.begins_with("\"") and not (item.length() >= 2 and item.ends_with("\""))) or (item.begins_with("'") and not (item.length() >= 2 and item.ends_with("'"))):
			return raw
		items.append(_scalar(_strip_comment(item)))
	# indentation of all items must be equal (no nesting)
	var indent := -1
	for c in cont:
		if c.strip_edges().is_empty():
			continue
		var ind := c.length() - c.strip_edges(true, false).length()
		if indent < 0:
			indent = ind
		elif ind != indent:
			return raw
	return items


## Position of the "key: value" separator (colon followed by space/end, outside quotes). -1 if none.
static func _key_colon(line: String) -> int:
	var q := ""
	for j in line.length():
		var ch := line[j]
		if not q.is_empty():
			if ch == q:
				q = ""
			continue
		if (ch == "\"" or ch == "'") and j == 0:
			q = ch
		elif ch == ":" and (j + 1 >= line.length() or line[j + 1] == " " or line[j + 1] == "\t"):
			return j
	return -1


## Removes a trailing " # comment" from a plain (unquoted) scalar.
static func _strip_comment(s: String) -> String:
	if s.begins_with("\"") or s.begins_with("'"):
		return s
	var k := s.find(" #")
	return s.substr(0, k).strip_edges() if k >= 0 else s


## Splits the inside of [a, "b, c", 'd'] quote-aware. Returns null for nested structures.
static func _inline_list(inner: String) -> Variant:
	var items: Array = []
	if inner.strip_edges().is_empty():
		return items
	var parts := PackedStringArray()
	var cur := ""
	var q := ""
	var j := 0
	while j < inner.length():
		var ch := inner[j]
		if not q.is_empty():
			cur += ch
			if ch == "\\" and q == "\"" and j + 1 < inner.length():
				cur += inner[j + 1]
				j += 2
				continue
			if ch == q:
				q = ""
		elif ch == "\"" or ch == "'":
			q = ch
			cur += ch
		elif ch == "[" or ch == "{":
			return null
		elif ch == ",":
			parts.append(cur)
			cur = ""
		else:
			cur += ch
		j += 1
	if not q.is_empty():
		return null
	parts.append(cur)
	for p in parts:
		var s := p.strip_edges()
		if s.is_empty():
			continue
		items.append(_scalar(s))
	return items


static func compose(meta: Dictionary, body: String) -> String:
	if meta.is_empty():
		return body
	var out := "---\n"
	for key in meta:
		var v: Variant = meta[key]
		var k := str(key)
		if k.contains(":") or k.begins_with("-") or k.begins_with("#") or k != k.strip_edges():
			k = _emit(k)
		if v is Dictionary and (v as Dictionary).has(RAW_KEY):
			out += "%s:%s\n" % [k, str(v[RAW_KEY])]
		elif v is Array:
			var parts := PackedStringArray()
			for item in v:
				parts.append(_emit(item))
			out += "%s: [%s]\n" % [k, ", ".join(parts)]
		else:
			out += "%s: %s\n" % [k, _emit(v)]
	out += "---\n\n"
	return out + body.trim_prefix("\n")


## True for a value parse() kept verbatim (block scalar, nested map …).
static func is_raw(v: Variant) -> bool:
	return v is Dictionary and (v as Dictionary).has(RAW_KEY)


static func _scalar(s: String) -> Variant:
	if s.length() >= 2 and s.begins_with("\"") and s.ends_with("\""):
		return _unescape(s.substr(1, s.length() - 2))
	if s.length() >= 2 and s.begins_with("'") and s.ends_with("'"):
		return s.substr(1, s.length() - 2).replace("''", "'")
	if s == "true":
		return true
	if s == "false":
		return false
	if s == "null" or s == "~":
		return ""
	if s.is_valid_int():
		return s.to_int()
	if s.is_valid_float():
		return s.to_float()
	return s


## YAML double-quote escapes: \\ \" \n \t \r \/ (others kept as written).
static func _unescape(s: String) -> String:
	if not s.contains("\\"):
		return s
	var out := ""
	var j := 0
	while j < s.length():
		var ch := s[j]
		if ch == "\\" and j + 1 < s.length():
			var n := s[j + 1]
			match n:
				"\\": out += "\\"
				"\"": out += "\""
				"n": out += "\n"
				"t": out += "\t"
				"r": out += "\r"
				"/": out += "/"
				_: out += ch + n
			j += 2
			continue
		out += ch
		j += 1
	return out


static func _emit(v: Variant) -> String:
	if v is bool:
		return "true" if v else "false"
	if v is int:
		return str(v)
	if v is float:
		return str(int(v)) if is_equal_approx(v, roundf(v)) else str(v)
	if v is Dictionary:
		return JSON.stringify(v)  # flow mapping (JSON is valid YAML)
	var s := str(v)
	var needs_quote := s.is_empty() or s != s.strip_edges() or s.is_valid_float() or s in ["true", "false", "null", "~"]
	for ch in [":", "#", "[", "]", "{", "}", ",", "\"", "'", "\n", "\t", "\\", "|", ">", "&", "*", "!", "%", "@", "`"]:
		if s.contains(ch):
			needs_quote = true
	if s.begins_with("-") or s.begins_with("?"):
		needs_quote = true
	if needs_quote:
		return "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n").replace("\t", "\\t").replace("\r", "\\r") + "\""
	return s
