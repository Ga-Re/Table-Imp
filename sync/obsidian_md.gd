class_name ObsidianMd
extends RefCounted
## What an Obsidian target adds to a note file and takes away again when it is read (pure text, thread-safe).
##
## A page in the vault                                    in Table Imp
##   frontmatter  cssclasses: [ti-page, ti-npc]            –          (the CSS snippet hangs on it)
##                portrait: "[[…]]"   statblock: "Guard"   –          (NPC: editable, applied to the NPC by ObsidianPages)
##   %% table-imp:info %% … %% table-imp:info-end %%       –          (generated: info box; edits there are lost)
##   the text of the note                                  the text
##   %% table-imp:actions %% … -end %%                     –          (NPC: editable list of its actions)
##   %% table-imp:statblock %% … -end %%                   –          (generated: the stat block to read)
##
## undecorate(decorate(x)) gives x again (up to trailing blank lines, which the sync ignores), so the sync engine only
## ever sees the note itself.

const INFO := "info"
const ACTIONS := "actions"
const STATBLOCK := "statblock"
const PROP_KEYS := ["cssclasses", "portrait", "statblock"]
const CLASS_MARK := "ti-page"


static func mark(name: String, end: bool = false) -> String:
	return "%%%% table-imp:%s%s %%%%" % [name, "-end" if end else ""]


## d: {classes: Array, props: {portrait?, statblock?}, top: String, section: String, bottom: String, npc: bool}
## A text without frontmatter is returned as it is (nothing to hang the look on).
static func decorate(text: String, d: Dictionary) -> String:
	var t := text.replace("\r\n", "\n")
	var cut := _split(t)
	if cut.is_empty() or d.is_empty():
		return t
	var head: PackedStringArray = cut["head"]
	var body: String = cut["body"]
	var own := _keys(head)
	var add := PackedStringArray()
	var classes: Array = d.get("classes", [])
	if not classes.is_empty() and not own.has("cssclasses"):
		add.append("cssclasses: [%s]" % ", ".join(PackedStringArray(classes)))
	var props: Dictionary = d.get("props", {})
	for key: String in ["portrait", "statblock"]:
		if props.has(key) and not own.has(key):
			add.append(("%s: %s" % [key, _quote(str(props[key]))]).strip_edges(false, true))
	var out := "---\n" + "\n".join(head) + ("\n" if not head.is_empty() else "")
	if not add.is_empty():
		out += "\n".join(add) + "\n"
	out += "---\n"
	var top := str(d.get("top", "")).strip_edges()
	if not top.is_empty():
		out += "%s\n\n%s\n\n%s\n\n" % [mark(INFO), top, mark(INFO, true)]
	out += body
	var tail := ""
	if d.has("section"):
		tail += "\n\n%s\n\n%s\n\n%s" % [mark(ACTIONS), str(d["section"]).strip_edges(), mark(ACTIONS, true)]
	var bottom := str(d.get("bottom", "")).strip_edges()
	if not bottom.is_empty():
		tail += "\n\n%s\n\n%s\n\n%s" % [mark(STATBLOCK), bottom, mark(STATBLOCK, true)]
	if not tail.is_empty():
		out = out.strip_edges(false, true) + tail + "\n"
	return out


## -> {text, props: {key: value}, section: String, has_section: bool, decorated: bool}
## decorated: the file carries the Table Imp class (it was written by an Obsidian target).
static func undecorate(text: String) -> Dictionary:
	var t := text.replace("\r\n", "\n")
	var res := {"text": t, "props": {}, "section": "", "has_section": false, "decorated": false}
	var cut := _split(t)
	if cut.is_empty():
		return res
	var head: PackedStringArray = cut["head"]
	var kept := PackedStringArray()
	var props := {}
	var i := 0
	while i < head.size():
		var line := head[i]
		var key := _key_of(line)
		if not PROP_KEYS.has(key):
			kept.append(line)
			i += 1
			continue
		var value := line.substr(line.find(":") + 1).strip_edges()
		i += 1
		var items := PackedStringArray()
		while i < head.size() and (head[i].begins_with(" ") or head[i].begins_with("\t") or head[i].begins_with("-")):
			items.append(head[i].strip_edges().trim_prefix("-").strip_edges())
			i += 1
		if key == "cssclasses":
			var all := value + " " + " ".join(items)
			if not all.contains(CLASS_MARK):
				kept.append(line)                        # the user's own classes, not ours
				for it in items:
					kept.append("  - " + it)
			else:
				res["decorated"] = true
			continue
		props[key] = _unquote(value if not value.is_empty() else (items[0] if not items.is_empty() else ""))
	res["props"] = props
	var body: String = cut["body"]
	var info := _take(body, INFO)
	body = info["text"]
	var act := _take(body, ACTIONS)
	body = act["text"]
	if act["found"]:
		res["has_section"] = true
		res["section"] = str(act["inner"]).strip_edges()
	var sb := _take(body, STATBLOCK)
	body = sb["text"]
	if act["found"] or sb["found"]:
		body = body.strip_edges(false, true) + "\n"
	if info["found"] or act["found"] or sb["found"]:
		res["decorated"] = true
	res["text"] = "---\n" + "\n".join(kept) + ("\n" if not kept.is_empty() else "") + "---\n" + body
	return res


## {head: lines of the frontmatter, body} or {} without frontmatter.
static func _split(t: String) -> Dictionary:
	if not t.begins_with("---\n"):
		return {}
	var end := t.find("\n---", 3)
	if end < 0:
		return {}
	var nl := t.find("\n", end + 1)
	var head_text := t.substr(4, end - 4) if end > 3 else ""
	return {"head": head_text.split("\n") if not head_text.is_empty() else PackedStringArray(), "body": "" if nl < 0 else t.substr(nl + 1)}


static func _key_of(line: String) -> String:
	if line.is_empty() or line.begins_with(" ") or line.begins_with("\t") or line.begins_with("-") or line.begins_with("#"):
		return ""
	var c := line.find(":")
	return line.substr(0, c).strip_edges() if c > 0 else ""


static func _keys(head: PackedStringArray) -> Dictionary:
	var out := {}
	for line in head:
		var k := _key_of(line)
		if not k.is_empty():
			out[k] = true
	return out


## Cuts the marked block `name` out of the body (with the blank line after it). -> {text, inner, found}
static func _take(body: String, name: String) -> Dictionary:
	var a := body.find(mark(name))
	if a < 0:
		return {"text": body, "inner": "", "found": false}
	var b := body.find(mark(name, true), a)
	if b < 0:
		return {"text": body, "inner": "", "found": false}
	var inner := body.substr(a + mark(name).length(), b - a - mark(name).length())
	var after := b + mark(name, true).length()
	for _n in 2:                                         # the end of its line and the blank line that follows
		if after < body.length() and body[after] == "\n":
			after += 1
	var before := body.substr(0, a)
	if name != INFO:
		before = before.strip_edges(false, true) + ("\n" if not before.strip_edges().is_empty() else "")
	return {"text": before + body.substr(after), "inner": inner, "found": true}


static func _quote(v: String) -> String:
	if v.is_empty():
		return ""
	return "\"%s\"" % v.replace("\\", "\\\\").replace("\"", "\\\"")


static func _unquote(v: String) -> String:
	var s := v.strip_edges()
	if s.length() >= 2 and s.begins_with("\"") and s.ends_with("\""):
		return s.substr(1, s.length() - 2).replace("\\\"", "\"").replace("\\\\", "\\")
	if s.length() >= 2 and s.begins_with("'") and s.ends_with("'"):
		return s.substr(1, s.length() - 2).replace("''", "'")
	if s == "null" or s == "~":
		return ""
	return s


## "[[folder/Borin.png|x]]" / "![[Borin.png]]" / "Borin.png" -> "folder/Borin.png"
static func link_target(v: String) -> String:
	var s := v.strip_edges().trim_prefix("!")
	if s.begins_with("[[") and s.ends_with("]]"):
		s = s.substr(2, s.length() - 4)
	return s.get_slice("|", 0).get_slice("#", 0).strip_edges()
