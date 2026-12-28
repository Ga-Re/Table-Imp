class_name WikiText
extends RefCounted
## Reading a wiki page: its text in parts (normal text / sections only for the GM), names of other pages turned into
## links (only for showing, the text itself stays), and where else the page is mentioned (notes, session logs, scenes).

static var _bodies: Dictionary = {}       # note id -> [mtime, body] (mentions: bodies read once per change)


## [{gm: bool, md: String}] in order. A GM section ("> [!gm] …" callout) comes without its "> " and its title line.
static func segments(md: String) -> Array:
	var out: Array = []
	var cur := PackedStringArray()
	var gm := false
	var flush := func(is_gm: bool) -> void:
		var text := "\n".join(cur).strip_edges()
		if not text.is_empty():
			out.append({"gm": is_gm, "md": text})
		cur.clear()
	for line in md.split("\n"):
		var t := line.strip_edges()
		var quoted := t.begins_with(">")
		if quoted and t.trim_prefix(">").strip_edges().to_lower().begins_with(Wiki.GM_MARK):
			flush.call(gm)
			gm = true
			continue
		if gm and not quoted:
			flush.call(true)
			gm = false
		if gm:
			var inner := t.trim_prefix(">")
			cur.append(inner.substr(1) if inner.begins_with(" ") else inner)
		else:
			cur.append(line)
	flush.call(gm)
	return out


## The text with the first mention of each title (other pages of the world) written as a wiki link [[Title|as written]].
## Code, existing links, pictures and headings stay as they are. titles: page titles to look for.
static func autolink(md: String, titles: Array, own_title: String = "") -> String:
	var wanted: Array = []                   # [title, lower case]: only titles that stand in the text at all
	var own := own_title.strip_edges().to_lower()
	var low := md.to_lower()
	for t: Variant in titles:
		var s := str(t).strip_edges()
		if s.length() < 3:
			continue
		var l := s.to_lower()
		if low.contains(l) and l != own and not s.contains("]") and not s.contains("|") and not s.contains("["):
			wanted.append([s, l])
	if wanted.is_empty():
		return md
	wanted.sort_custom(func(a: Array, b: Array) -> bool:
		return str(a[0]).length() > str(b[0]).length() if str(a[0]).length() != str(b[0]).length() else str(a[0]) < str(b[0]))
	# pages linked by hand already count as linked
	var done := {}
	for t: Array in wanted:
		if NotesOps.links_to(md, str(t[0])):
			done[t[1]] = true
	var lines := md.split("\n")
	var fence := false
	for i in lines.size():
		var line := lines[i]
		var st := line.strip_edges()
		if st.begins_with("```") or st.begins_with("~~~"):
			fence = not fence
			continue
		if fence or st.begins_with("#") or st.is_empty():
			continue
		if done.size() == wanted.size():
			break
		var line_low := line.to_lower()
		var here := wanted.filter(func(t: Array) -> bool: return not done.has(t[1]) and line_low.contains(str(t[1])))
		if here.is_empty():
			continue
		var keep: Array = []
		var masked := _mask(line, keep)
		var masked_low := masked.to_lower()
		for t: Array in here:
			if done.has(t[1]):
				continue
			var title := str(t[0])
			var at := _word_at(masked_low, str(t[1]))
			if at < 0:
				continue
			var shown := masked.substr(at, title.length())
			keep.append("[[%s|%s]]" % [title, shown])
			masked = masked.substr(0, at) + "\u0001%d\u0002" % (keep.size() - 1) + masked.substr(at + title.length())
			masked_low = masked.to_lower()
			done[t[1]] = true
		lines[i] = _unmask(masked, keep)
	return "\n".join(lines)


static var _mask_rx: RegEx


## Links, pictures, code and URLs replaced by "\u0001<n>\u0002" (their text in keep).
static func _mask(line: String, keep: Array) -> String:
	if _mask_rx == null:
		_mask_rx = RegEx.new()
		_mask_rx.compile("`[^`]*`|!?\\[\\[[^\\]]*\\]\\]|!?\\[[^\\]]*\\]\\([^)]*\\)|<[^>]*>|https?://\\S+|\\*\\*[^*]+:\\*\\*")
	var out := ""
	var pos := 0
	for m: RegExMatch in _mask_rx.search_all(line):
		out += line.substr(pos, m.get_start() - pos)
		keep.append(m.get_string())
		out += "\u0001%d\u0002" % (keep.size() - 1)
		pos = m.get_end()
	return out + line.substr(pos)


static func _unmask(s: String, keep: Array) -> String:
	var out := s
	for i in range(keep.size() - 1, -1, -1):
		out = out.replace("\u0001%d\u0002" % i, str(keep[i]))
	return out


## Index of `word` in `text` standing as a word of its own (both lower case), -1 = none.
static func _word_at(text: String, word: String) -> int:
	var at := text.find(word)
	while at >= 0:
		var before := text.substr(at - 1, 1) if at > 0 else " "
		var after := text.substr(at + word.length(), 1) if at + word.length() < text.length() else " "
		if not WikiMigrate._letter(before) and not WikiMigrate._letter(after) and before != "\u0002" and after != "\u0001":
			return at
		at = text.find(word, at + 1)
	return -1


## Text of a note, read again only when its file changed (or the app saved it: Wiki drops it, see forget_body).
static func body_of(e: Dictionary) -> String:
	Wiki.bus()
	var id := str(e["id"])
	var mt := int(e.get("mtime", 0))
	var c: Array = _bodies.get(id, [])
	if c.is_empty() or int(c[0]) != mt:
		c = [mt, str(Notes.get_note(id).get("body", ""))]
		_bodies[id] = c
	return str(c[1])


## A note was saved (file times count in seconds: two saves within one second look the same). "" = all of them.
static func forget_body(id: String) -> void:
	if id.is_empty():
		_bodies.clear()
	else:
		_bodies.erase(id)


## `text` names the page: a wiki link to its title, the link of its NPC, or its title as a word of its own.
static func names(text: String, title: String, href: String = "") -> bool:
	if text.is_empty():
		return false
	if NotesOps.links_to(text, title):
		return true
	if not href.is_empty() and text.contains(href):
		return true
	var t := title.strip_edges().to_lower()
	return t.length() >= 3 and _word_at(text.to_lower(), t) >= 0


## Where the page is mentioned: [{kind: "page"|"note"|"log"|"scene", id, title, sub, args, placed?}] — other pages of its
## world, notes of its world's campaigns and general notes, session logs and scenes of its world's campaigns (a scene also
## when it plays at the place, or — NPC pages — when the NPC is placed in it: placed = true, scene.npc_ids).
## only_cid: just that campaign (and no notes, the players' view). Relations are not repeated.
static func mentions(page: Dictionary, only_cid: String = "") -> Array:
	var out: Array = []
	var wid := Wiki.world_id_of(page)
	var title := str(page.get("title", ""))
	var id := str(page.get("id", ""))
	var npc_id := str(Wiki.field(page, "dmc_npc"))
	var href := AppLinks.href("npc", npc_id) if not npc_id.is_empty() else ""
	var typed := "/%s)" % id.uri_encode()           # wiki merge: a typed link [Name](dmc:<type>/<id>) names the page too
	var camps: Array = Wiki.campaigns_of(wid)
	if not only_cid.is_empty():
		camps = camps.filter(func(c: Dictionary) -> bool: return str(c["id"]) == only_cid)
	var cids := {}
	for c: Dictionary in camps:
		cids[str(c["id"])] = str(c["name"])
	var related := {}
	for r: Dictionary in Wiki.reverse(page):
		related[str(r["id"])] = true
	for e: Dictionary in Notes.list_notes("*"):
		if str(e["id"]) == id or related.has(str(e["id"])):
			continue
		var is_page := Wiki.is_page(e)
		if is_page and Wiki.world_id_of(e) != wid:
			continue
		if not is_page and (not only_cid.is_empty() or not (str(e["campaign"]).is_empty() or cids.has(str(e["campaign"])))):
			continue
		if is_page and not only_cid.is_empty() and Wiki.known(only_cid, str(e["id"])) == "unknown":
			continue
		var body := body_of(e)
		if names(body, title, href) or (body.contains("(dmc:") and body.contains(typed)):
			out.append({"kind": "page" if is_page else "note", "id": str(e["id"]), "title": str(e["title"]),
				"sub": Wiki.kind_label(wid, Wiki.kind_of(e)) if is_page else Notes.type_label(str(e.get("type", "note")))})
	var slog := (Engine.get_main_loop() as SceneTree).root.get_node_or_null("/root/SessionLog")
	var place_ids := {}
	if Wiki.is_place(page):
		for p: Dictionary in Atlas.world_places(wid):
			if str(p.get("page_id", "")) == id:
				place_ids[str(p.get("id", ""))] = true
	for cid: String in cids:
		for s: Dictionary in Campaigns.list_sessions(cid):
			var sid := str(s["id"])
			var label := str(s.get("title", ""))
			# session planning (prep checklist) that names the entry: "Planned in"
			var prep := "\n".join(PackedStringArray((s.get("prep_checklist", []) as Array).map(func(it: Variant) -> String:
				return str((it as Dictionary).get("text", "")) if it is Dictionary else str(it))))
			if not prep.is_empty() and (names(prep, title, href) or prep.contains(typed)):
				out.append({"kind": "plan", "id": sid, "title": label, "sub": "%s · %s" % [cids[cid], I18n.t("Preparation")], "planned": str(s.get("status", "")) == "planned",
					"args": {"campaign_id": cid, "session_id": sid}})
			if slog != null:
				var hits := 0
				for en: Variant in slog.call("entries", cid, sid):
					if en is Dictionary and (names(str((en as Dictionary).get("text", "")), title, href) or str((en as Dictionary).get("text", "")).contains("(dmc:") and str((en as Dictionary).get("text", "")).contains(typed)):
						hits += 1
				if names(str(s.get("summary", "")), title, href):
					hits += 1
				if hits > 0:
					out.append({"kind": "log", "id": sid, "title": label, "sub": "%s · %s" % [cids[cid], I18n.t("%d entries##mentions") % hits if hits != 1 else I18n.t("1 entry##mentions")],
						"args": {"campaign_id": cid, "session_id": sid, "tab": "recap"}})
			for sc: Dictionary in Campaigns.list_scenes(cid, sid):
				# scene editor: an NPC placed in the scene (scene.npc_ids, written on save) — "placed" lets the page offer
				# a jump into the scene editor
				var placed := not npc_id.is_empty() and sc.get("npc_ids") is Array and (sc["npc_ids"] as Array).has(npc_id)
				var handout := (sc.get("handouts", []) as Array).any(func(h: Variant) -> bool: return h is Dictionary and str((h as Dictionary).get("note_id", "")) == id)
				var desc := str(sc.get("description", ""))
				if placed or handout or place_ids.has(str(sc.get("place_id", ""))) or names(desc, title, href) or desc.contains(typed):
					out.append({"kind": "scene", "id": str(sc["id"]), "title": str(sc.get("title", "")), "sub": "%s · %s" % [cids[cid], label],
						"args": {"campaign_id": cid, "session_id": sid, "scene_id": str(sc["id"])}, "placed": placed,
						"planned": str(sc.get("status", "")) == "planned" and str(s.get("status", "")) != "done"})
	return out


## The map marker of a place page or the region drawn for a region page: {cid (first campaign of the world, "" = none), place_id, map_id, pos: Vector2 (0..1),
## note_ids, region_id ("" = a place)}, {} = not on a world map.
static func marker(page: Dictionary) -> Dictionary:
	if not Wiki.is_place(page):
		return {}
	var wid := Wiki.world_id_of(page)
	for p: Dictionary in Atlas.world_places(wid):
		if str(p.get("page_id", "")) == str(page.get("id", "")):
			var camps := Wiki.campaigns_of(wid)
			return {"cid": str(camps[0]["id"]) if not camps.is_empty() else "", "place_id": str(p.get("id", "")), "map_id": str(p.get("map_id", "")),
				"pos": Store.v2(p.get("pos", [0.5, 0.5])), "note_ids": p.get("note_ids", []) if p.get("note_ids") is Array else [], "region_id": ""}
	for r: Dictionary in Atlas.world_regions(wid):
		if str(r.get("page_id", "")) == str(page.get("id", "")):
			var camps := Wiki.campaigns_of(wid)
			var points := AtlasLand.unpack(r.get("points"))
			var sum := Vector2.ZERO
			for v in points:
				sum += v
			return {"cid": str(camps[0]["id"]) if not camps.is_empty() else "", "place_id": "", "map_id": str(r.get("map_id", "")),
				"pos": sum / maxf(1.0, points.size()), "note_ids": [], "region_id": str(r.get("id", ""))}
	return {}
