class_name WikiNpc
extends RefCounted
## An NPC's page (December 2026): what NpcStore shows of an NPC comes from its wiki page, edits go back into it.
##
## Page                                    NPC document (NpcStore)
##   title                                 name
##   fields species, gender, age,          species, gender, age, occupation, attitude, status
##          occupation, attitude, life
##   lives_in (first link)                 location   (free text: a place page of that title is made when missing)
##   member_of (first link)                faction    (likewise a faction page)
##   "## Appearance" … sections            appearance, personality, voice, quirk, motivation, notes
##   "> [!gm]" section "**Secret:** …"     secret
##   tags                                  tags
##   frontmatter dmc_npc                   id (the page of that NPC)
## The NPC file keeps portrait, stat block, actions, linked notes, campaigns, source and page_id (NpcStore.OWN).

## [NPC key, English heading]; ALIASES: other headings that mean the same section.
const SECTIONS := [["appearance", "Appearance##npc"], ["personality", "Personality"], ["voice", "Voice##npc"], ["quirk", "Quirk"],
	["motivation", "Motivation"], ["notes", "Notes"]]
const ALIASES := {"Voice & mannerism": "voice", "Voice": "voice", "Appearance": "appearance", "Goals": "motivation"}
const FIELDS := {"species": "species", "gender": "gender", "age": "age", "occupation": "occupation", "attitude": "attitude", "status": "life"}
const SECRET := "Secret"


## The NPC values of a page (keys of NpcStore.blank() that live on the page).
static func read(n: Dictionary) -> Dictionary:
	var out := {"name": str(n.get("title", ""))}
	for k: String in FIELDS:
		out[k] = str(Wiki.field(n, FIELDS[k]))
	if str(out["status"]).is_empty():
		out["status"] = "alive"
	out["location"] = _first(n, "lives_in")
	out["faction"] = _first(n, "member_of")
	var body := str(n.get("body", ""))
	out["secret"] = Wiki.gm_text(body, SECRET)
	var texts := texts_of(Wiki.with_gm_text(body, "", SECRET))
	for s: Array in SECTIONS:
		out[str(s[0])] = str(texts.get(str(s[0]), ""))
	if not str(Wiki.field(n, "voice")).strip_edges().is_empty():       # wiki merge: a one-line voice is a field of the page
		out["voice"] = str(Wiki.field(n, "voice")).strip_edges()
	out["tags"] = (n.get("tags", []) as Array).duplicate() if n.get("tags") is Array else []
	return out


## Puts the NPC values into the page (not saved). Missing pages for place and faction are made in the page's world.
static func write(n: Dictionary, doc: Dictionary) -> void:
	var wid := Wiki.world_id_of(n)
	var name := str(doc.get("name", "")).strip_edges()
	if not name.is_empty() and name != str(n["title"]):
		n["title"] = Wiki.unique_title(wid, name, str(n["id"]))
	var people := WorldTongues.people_of(n)
	for k: String in FIELDS:
		var v := str(doc.get(k, ""))
		Wiki.set_field(n, FIELDS[k], v, false)
	WorldTongues.follow(n, people)
	_set_first(n, "lives_in", str(doc.get("location", "")), "location")
	_set_first(n, "member_of", str(doc.get("faction", "")), "faction")
	var body := Wiki.with_gm_text(str(n.get("body", "")), "", SECRET)
	var texts := {}
	for s: Array in SECTIONS:
		texts[str(s[0])] = str(doc.get(str(s[0]), ""))
	var voice := str(texts.get("voice", "")).strip_edges()
	if not voice.contains("\n"):              # one line: the field "voice"; more: its own section
		Wiki.set_field(n, "voice", voice, false)
		texts["voice"] = ""
	else:
		Wiki.set_field(n, "voice", "", false)
	body = with_texts(body, texts)
	n["body"] = Wiki.with_gm_text(body, str(doc.get("secret", "")), SECRET)
	n["tags"] = (doc.get("tags", []) as Array).duplicate() if doc.get("tags") is Array else []


## Title of the first link of a relation ("" = none).
static func _first(n: Dictionary, rel: String) -> String:
	for l: Dictionary in Wiki.links(n):
		if str(l["rel"]) == rel:
			return str(l["title"])
	return ""


## The first link of a relation becomes `title` (a page of `kind` is made when the world has none of that title);
## "" removes the first link. Further links stay.
static func _set_first(n: Dictionary, rel: String, title: String, kind: String) -> void:
	var t := title.strip_edges()
	var old := _first(n, rel)
	if t.to_lower() == old.to_lower():
		return
	var wid := Wiki.world_id_of(n)
	if not old.is_empty():
		Wiki.remove_link(n, rel, old, false)
	if t.is_empty():
		return
	var pid := Wiki.find(wid, t)
	if pid.is_empty():
		pid = str(Wiki.create_page(wid, kind, t).get("id", ""))
	if pid.is_empty():
		return
	var rest: Array = []
	var v: Variant = (n.get("extra", {}) as Dictionary).get(rel)
	if v is Array:
		rest = (v as Array).duplicate()
	(n["extra"] as Dictionary).erase(rel)
	Wiki.add_link(n, rel, pid, false)
	for x: Variant in rest:
		if not (n["extra"][rel] as Array).has(x):
			(n["extra"][rel] as Array).append(x)

# ================================================================ sections of the text

## Key of a heading ("" = not an NPC section).
static func _key_of(head: String) -> String:
	var h := head.strip_edges().to_lower()
	for s: Array in SECTIONS:
		var label := str(s[1])
		if h == label.get_slice("##", 0).to_lower() or h == I18n.t(label).to_lower():
			return str(s[0])
	for a: String in ALIASES:
		if h == a.to_lower() or h == I18n.t(a).to_lower():
			return str(ALIASES[a])
	return ""


## [{key ("" = other text), head (line, "" = text before the first heading), lines}]
static func _blocks(md: String) -> Array:
	var out: Array = [{"key": "", "head": "", "lines": []}]
	for line in md.split("\n"):
		var t := line.strip_edges()
		if t.begins_with("# ") or t.begins_with("## "):
			out.append({"key": _key_of(t.trim_prefix("#").trim_prefix("#").strip_edges()), "head": line, "lines": []})
		else:
			(out.back()["lines"] as Array).append(line)
	return out


## {key: text} of the NPC sections of a text.
static func texts_of(md: String) -> Dictionary:
	var out := {}
	for b: Dictionary in _blocks(md):
		if not str(b["key"]).is_empty() and not out.has(str(b["key"])):
			out[str(b["key"])] = "\n".join(PackedStringArray(b["lines"])).strip_edges()
	return out


## The text with the NPC sections set (empty = removed); new sections go in the order of SECTIONS (before the notes).
static func with_texts(md: String, texts: Dictionary) -> String:
	var blocks := _blocks(md)
	var done := {}
	var out: Array = []
	var pending := func(before_notes: bool) -> void:
		for s: Array in SECTIONS:
			var k := str(s[0])
			if done.has(k) or (before_notes and k == "notes"):
				continue
			var v := str(texts.get(k, "")).strip_edges()
			done[k] = true
			if not v.is_empty():
				out.append("## %s\n%s\n" % [I18n.t(str(s[1])), v])
	for b: Dictionary in blocks:
		var k := str(b["key"])
		if k == "notes" and not done.has("notes"):
			pending.call(true)                # new sections before the notes
		if k.is_empty() or done.has(k) or not texts.has(k):
			if not str(b["head"]).is_empty():
				out.append(str(b["head"]))
			if not (b["lines"] as Array).is_empty():
				out.append("\n".join(PackedStringArray(b["lines"])))
			continue
		done[k] = true
		var v := str(texts[k]).strip_edges()
		if not v.is_empty():
			out.append("%s\n%s\n" % [b["head"], v])
	pending.call(false)
	var s := "\n".join(PackedStringArray(out))
	while s.contains("\n\n\n"):
		s = s.replace("\n\n\n", "\n\n")
	return s.strip_edges()
