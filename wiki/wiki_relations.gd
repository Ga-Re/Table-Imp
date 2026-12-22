class_name WikiRelations
extends RefCounted
## The section "Relations" of a page (plan docs/PLAN-wiki-merge.md §3.6): a managed Markdown list, readable and clickable in
## Obsidian:
##   ## Relations
##   - **Enemy of** [Rabenfels](dmc:npc/<id>) – owes him 200 gp
## Kinds below (labels in any language are read; written in the app language). A bold label that is no kind is an own kind
## ("x:<label>"). The other side of a relation is computed (reverse()); the family tree is built from the family kinds.

## [key, English label, key of the other side]
const KINDS := [
	["ally", "Allied with", "ally"], ["enemy", "Enemy of", "enemy"], ["owes", "Owes", "owed"], ["owed", "Is owed by", "owes"],
	["captive", "Prisoner of", "captor"], ["captor", "Holds prisoner", "captive"], ["member", "Member of", "has_member"],
	["has_member", "Has as member", "member"], ["parent", "Parent of", "child"], ["child", "Child of", "parent"],
	["spouse", "Married to", "spouse"], ["sibling", "Sibling of", "sibling"], ["kin", "Family", "kin"], ["related", "Connected with", "related"],
]
## Kinds the editor offers (the inverse-only ones come by themselves).
const OFFERED := ["ally", "enemy", "owes", "captive", "member", "parent", "child", "spouse", "sibling", "kin", "related"]
const FAMILY := ["parent", "child", "spouse", "sibling", "kin"]
const SECTION := "relations"
const DASH := " – "


static func kind_info(key: String) -> Array:
	for k: Array in KINDS:
		if str(k[0]) == key:
			return k
	return []


static func label(key: String) -> String:
	if key.begins_with("x:"):
		return key.substr(2)
	var k := kind_info(key)
	return I18n.t(str(k[1])) if not k.is_empty() else key


static func inverse(key: String) -> String:
	var k := kind_info(key)
	return str(k[2]) if not k.is_empty() else key


## The kind key of a label in any language ("x:<label>" when none).
static func key_of(lbl: String) -> String:
	var l := lbl.strip_edges().trim_suffix(":").strip_edges().to_lower()
	for k: Array in KINDS:
		for name: String in WikiSections._names(str(k[1])):
			if name == l:
				return str(k[0])
	return "x:" + WikiTpl.clean_text(lbl.strip_edges().trim_suffix(":"))

# ================================================================ text

## [{kind, name, type, id, note}] of the list (type/id "" = a plain name).
static func parse(md: String) -> Array:
	var out: Array = []
	for line in md.split("\n"):
		var t := line.strip_edges()
		if not (t.begins_with("- ") or t.begins_with("* ")):
			continue
		t = t.substr(2).strip_edges()
		var kind := "related"
		if t.begins_with("**"):
			var end := t.find("**", 2)
			if end > 2:
				kind = key_of(t.substr(2, end - 2))
				t = t.substr(end + 2).strip_edges()
		var note := ""
		for sep: String in [DASH, " - ", " — "]:
			var at := _after_target(t, sep)
			if at >= 0:
				note = t.substr(at + sep.length()).strip_edges()
				t = t.substr(0, at).strip_edges()
				break
		var r := {"kind": kind, "name": t, "type": "", "id": "", "note": note}
		var link := TypeLinks.parse_md(t)
		if not link.is_empty():
			r.merge({"name": str(link["name"]), "type": str(link["type"]), "id": str(link["id"])}, true)
		elif t.begins_with("[[") and t.ends_with("]]"):
			r["name"] = NotesOps.link_title(t.substr(2, t.length() - 4))
		out.append(r)
	return out


## Position of the separator after the target (a link's "](…)" may contain " - ").
static func _after_target(t: String, sep: String) -> int:
	var from := 0
	if t.begins_with("["):
		var close := t.find(")")
		from = close + 1 if close > 0 else 0
	return t.find(sep, from)


static func compose(items: Array) -> String:
	var out := PackedStringArray()
	for r: Dictionary in items:
		var name := str(r.get("name", "")).strip_edges()
		if name.is_empty() and str(r.get("id", "")).is_empty():
			continue
		var target := TypeLinks.make(name, str(r["type"]), str(r["id"])) if not str(r.get("id", "")).is_empty() else name
		var line := "- **%s** %s" % [label(str(r.get("kind", "related"))), target]
		if not str(r.get("note", "")).strip_edges().is_empty():
			line += DASH + str(r["note"]).replace("\n", " ").strip_edges()
		out.append(line)
	return "\n".join(out)


## The relations of a page.
static func of_page(n: Dictionary) -> Array:
	var tpl := WikiTpl.get_tpl(Wiki.world_id_of(n), Wiki.kind_of(n))
	return parse(WikiSections.get_text(str(n.get("body", "")), SECTION, tpl))


## Set the relations of a page (n.body; the caller saves).
static func set_on_page(n: Dictionary, items: Array) -> void:
	var tpl := WikiTpl.get_tpl(Wiki.world_id_of(n), Wiki.kind_of(n))
	n["body"] = WikiSections.set_text(str(n.get("body", "")), SECTION, compose(items), tpl)


## Relations other pages of the world name with this one: [{kind (seen from this page), page id, title, note}].
static func reverse(n: Dictionary) -> Array:
	var out: Array = []
	var me := str(n.get("id", ""))
	var wid := Wiki.world_id_of(n)
	var tpls := {}
	for p: Dictionary in Wiki.pages(wid):
		if str(p["id"]) == me:
			continue
		var body := WikiText.body_of(p)                 # kept per file change: no file read per page and call
		if not body.contains(me):
			continue
		var k := Wiki.kind_of(p)
		if not tpls.has(k):
			tpls[k] = WikiTpl.get_tpl(wid, k)
		for r: Dictionary in parse(WikiSections.get_text(body, SECTION, tpls[k])):
			if str(r["id"]) == me:
				out.append({"kind": inverse(str(r["kind"])), "id": str(p["id"]), "title": str(p["title"]), "note": str(r["note"])})
	return out
