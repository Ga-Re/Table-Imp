class_name TypeLinks
extends RefCounted
## Typed links (plan docs/PLAN-wiki-merge.md §3.7): "[Shown name](dmc:<type>/<id>)".
##   Wiki pages:  type = the page's template key (npc, pc, location, x_ship …), id = page id.
##   Compendium:  type = compendium type (monster, spell, item, magic_item, condition, rule …), id = entry id.
##   App things:  scene/<id>, session/<id>, template/<key> ("template/" alone = the overview).
## Old links are still read and resolved: character/<id> → the pc page of that character, npc/<NPC store id> → its page,
## place/<cid>/<place id> → the place's page, cmp/<id> → the entry's compendium type.
## WikiSource refs ("wiki/<id>", "<compendium type>/<id>", "scene/<id>" …) and typed links convert both ways.

const SCHEME := "dmc:"
const APP_TYPES := ["scene", "session", "template"]
const LEGACY := ["character", "place", "cmp", "note", "enemy"]
## Frontmatter key of a pc page naming its character in the campaign store (set by the migration).
const CHARACTER_KEY := "dmc_character"


static func href(type: String, id: String) -> String:
	return "%s%s/%s" % [SCHEME, type, id.uri_encode()]


static func make(name: String, type: String, id: String) -> String:
	var shown := name.replace("[", "(").replace("]", ")").strip_edges()
	return "[%s](%s)" % [shown if not shown.is_empty() else id, href(type, id)]


## {type, id, cid (old place links)} of a link target "dmc:…"; {} = not one.
static func parse(target: String) -> Dictionary:
	var l := AppLinks.parse(target.strip_edges())
	if l.is_empty() or str(l["kind"]) == "note" and not target.begins_with(SCHEME):
		return {}
	var out := {"type": str(l["kind"]), "id": str(l["id"])}
	if l.has("cid"):
		out["cid"] = str(l["cid"])
	return out


## {name, type, id} of a Markdown link "[name](dmc:type/id)" (the whole string), {} = not one.
static func parse_md(md: String) -> Dictionary:
	var s := md.strip_edges()
	if not s.begins_with("[") or not s.ends_with(")"):
		return {}
	var mid := s.find("](")
	if mid < 0:
		return {}
	var l := parse(s.substr(mid + 2, s.length() - mid - 3))
	if l.is_empty():
		return {}
	l["name"] = s.substr(1, mid - 1)
	return l


## Every typed link in a text: [{name, type, id, start, end}].
static func find_all(md: String) -> Array:
	var out: Array = []
	var rx := RegEx.create_from_string("\\[([^\\]\\n]*)\\]\\((dmc:[^)\\s]+)\\)")
	for m: RegExMatch in rx.search_all(md):
		var l := parse(m.get_string(2))
		if not l.is_empty():
			l.merge({"name": m.get_string(1), "start": m.get_start(), "end": m.get_end()})
			out.append(l)
	return out

# ================================================================ refs

## The WikiSource ref of a typed link.
static func to_ref(type: String, id: String) -> String:
	if Compendium.TYPES.has(type) or APP_TYPES.has(type) or type == "cmp":
		return "%s/%s" % [_cmp_type(id) if type == "cmp" else type, id]
	return "wiki/" + id


## [type, id] of a WikiSource ref (wiki refs: the page's template key).
static func from_ref(ref: String) -> Array:
	var kind := ref.get_slice("/", 0)
	var id := ref.substr(kind.length() + 1)
	if kind == "wiki":
		var n := Notes.get_note(id)
		return [Wiki.kind_of(n) if not n.is_empty() else "page", id]
	return [kind, id]


static func _cmp_type(id: String) -> String:
	var row := Compendium.get_row(id)
	if not row.is_empty():
		return str(row["type"])
	var parts := id.split(":")
	return parts[1] if parts.size() >= 3 and Compendium.TYPES.has(parts[1]) else "rule"

# ================================================================ resolving

## What a link points to now: {type (current), id, kind: "page" | "compendium" | "scene" | "session" | "template" | "",
## exists, title}. Old links map to the new targets; pages that were deleted give exists false.
static func resolve(target: String) -> Dictionary:
	var l := parse(target)
	if l.is_empty():
		return {"type": "", "id": "", "kind": "", "exists": false, "title": ""}
	var type := str(l["type"])
	var id := str(l["id"])
	match type:
		"character":
			id = page_of_character(id)
			type = "pc"
		"npc":
			if not Notes.has_note(id):
				var p := page_of_npc(id)
				if not p.is_empty():
					id = p
		"place":
			var place := Atlas.get_place(str(l.get("cid", "")), id)
			id = str(place.get("page_id", ""))
			type = "location"
		"cmp":
			type = _cmp_type(id)
		"note":
			var nid := NotesOps.find_by_title(id, AppLinks.context_campaign())
			return {"type": "note", "id": nid, "kind": "page", "exists": not nid.is_empty(), "title": id}
	if Compendium.TYPES.has(type):
		var row := Compendium.get_row(id)
		return {"type": type, "id": id, "kind": "compendium", "exists": not row.is_empty(), "title": str(row.get("name", ""))}
	if type == "scene":
		var sc := Campaigns.find_scene(id)
		return {"type": type, "id": id, "kind": "scene", "exists": not sc.is_empty(), "title": str(sc.get("title", ""))}
	if type == "session":
		for c: Dictionary in Campaigns.list_campaigns():
			var s := Campaigns.get_session(str(c["id"]), id)
			if not s.is_empty():
				return {"type": type, "id": id, "kind": "session", "exists": true, "title": str(s.get("title", ""))}
		return {"type": type, "id": id, "kind": "session", "exists": false, "title": ""}
	if type == "template":
		return {"type": type, "id": id, "kind": "template", "exists": true, "title": id}
	if type == "enemy":
		return {"type": type, "id": id, "kind": "enemy", "exists": true, "title": ""}
	var n := Notes.get_note(id) if not id.is_empty() else {}
	return {"type": Wiki.kind_of(n) if not n.is_empty() and Wiki.is_page(n) else type, "id": id, "kind": "page",
		"exists": not n.is_empty(), "title": str(n.get("title", ""))}


## The current form of a link target ("" = no change needed or not resolvable): old kinds become typed links, a page whose
## template changed gets its new type.
static func modernize(target: String) -> String:
	var l := parse(target)
	if l.is_empty() or str(l["type"]) in ["enemy", "note"]:
		return ""
	var r := resolve(target)
	if not bool(r["exists"]) or str(r["id"]).is_empty():
		return ""
	var now := href(str(r["type"]), str(r["id"]))
	return now if now != target.strip_edges() else ""


static func page_of_npc(npc_id: String) -> String:
	for p: Dictionary in Notes.list_notes("*"):
		if str((p.get("extra", {}) as Dictionary).get("dmc_npc", "")) == npc_id and Wiki.is_page(p):
			return str(p["id"])
	return ""


static func page_of_character(char_id: String) -> String:
	for p: Dictionary in Notes.list_notes("*"):
		if str((p.get("extra", {}) as Dictionary).get(CHARACTER_KEY, "")) == char_id:
			return str(p["id"])
	return ""
