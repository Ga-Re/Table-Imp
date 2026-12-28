class_name RemoteWiki
extends RefCounted
## "What we know" on the players' phones (wiki stage 5). Shown when the GM switched it on for the campaign
## (Wiki.phones_on). A phone gets the pages its campaign knows or heard of – never unknown pages, never the parts only for
## the GM. Rumours: title and kind only. Known pages: text without GM parts, picture, fields except revealing ones (NPC
## attitude and state; quest status only open / done), connections only to pages the players know or heard of.
## The list comes with the state; a page is asked for with the command "wiki.page" {id}; its picture is
## /api/media/wiki_pic/<page id>.

const HIDDEN_FIELDS := {"npc": ["attitude", "life"]}
const LINK_OPEN := "⟦"
const LINK_CLOSE := "⟧"

static var _img_rx: RegEx
static var _link_rx: RegEx
static var _lists: Dictionary = {}       # campaign id -> [what it was made from, the list] (see state)


## Campaign whose "What we know" this device may see ("" = none).
static func campaign_for(character_id: String, role: String) -> String:
	var running := RemoteApi.running_campaign_id()
	if role == "party":
		return running if Wiki.phones_on(running) else ""
	if role != "player" or character_id.is_empty():
		return ""
	if RemoteApi.in_running_campaign(character_id):
		return running if Wiki.phones_on(running) else ""
	for c in Campaigns.list_campaigns():
		if (c.get("character_ids", []) as Array).has(character_id) and Wiki.phones_on(str(c["id"])):
			return str(c["id"])
	return ""


## {on, kinds: [{key, label, icon}], pages: [{id, title, kind, state}]} – the list for the phone. It is the same for every
## phone of a campaign and kept until a note, a world, what the players know or the language changes: read only.
static func state(character_id: String, role: String) -> Dictionary:
	var cid := campaign_for(character_id, role)
	if cid.is_empty():
		return {"on": false, "kinds": [], "pages": []}
	var wid := str(Wiki.world_of(cid).get("id", ""))
	var known := Wiki.known_map(cid)
	var from := [App.workspace, wid, Notes.revision, Wiki.revision(), Wiki.world_revision(), App.language(), known]
	var last: Array = _lists.get(cid, [])
	if not last.is_empty() and last[0] == from:
		return last[1]
	var pages: Array = []
	var used := {}
	for p: Dictionary in Wiki.pages(wid):
		var st := str(known.get(str(p["id"]), "unknown"))
		if st != "known" and st != "rumour":
			continue
		pages.append({"id": str(p["id"]), "title": str(p["title"]), "kind": Wiki.kind_of(p), "state": st, "rev": str(p.get("mtime", 0))})
		used[Wiki.kind_of(p)] = true
	pages.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	var kinds: Array = []
	for k: Array in Wiki.kinds(wid):
		if used.has(str(k[0])):
			kinds.append({"key": str(k[0]), "label": Wiki.kind_label(wid, str(k[0])), "icon": _icon(str(k[2]))})
	var out := {"on": true, "kinds": kinds, "pages": pages}
	_lists[cid] = [from, out]
	return out


## The page for the phone, {} = not allowed (unknown, other world, switched off).
static func page(character_id: String, role: String, id: String) -> Dictionary:
	var cid := campaign_for(character_id, role)
	if cid.is_empty() or id.is_empty():
		return {}
	var n := Notes.get_note(id)
	var wid := str(Wiki.world_of(cid).get("id", ""))
	if n.is_empty() or not Wiki.is_page(n) or Wiki.world_id_of(n) != wid:
		return {}
	var st := Wiki.known(cid, id)
	if st == "unknown":
		return {}
	var k := Wiki.kind(wid, Wiki.kind_of(n))
	var out := {"id": id, "title": str(n["title"]), "kind": Wiki.kind_of(n), "kind_label": Wiki.kind_label(wid, Wiki.kind_of(n)), "icon": _icon(str(k[2])), "state": st}
	if st != "known":
		out["rumour"] = Wiki.rumour(cid, id)     # wiki merge: what the players heard
		return out
	out["pic"] = not picture_path(character_id, role, id).is_empty()
	out["rev"] = str(n.get("mtime", 0))
	out["fields"] = fields(n, wid, cid)
	out["links"] = links(n, cid)
	out["text"] = text(Wiki.players_md(cid, n), cid, wid)       # without held back sections and tabs
	return out


## [[label, value]] the players may see.
static func fields(n: Dictionary, wid: String, cid: String = "") -> Array:
	var kind_key := Wiki.kind_of(n)
	var k := Wiki.kind(wid, kind_key)
	var own := k.size() > 6
	var hidden: Array = HIDDEN_FIELDS.get(kind_key, [])
	var out: Array = []
	for f: Array in k[5]:
		var key := str(f[0])
		var value := WikiMigrate.format_number(Wiki.field(n, key), key) if str(f[2]) == "number" else str(Wiki.field(n, key)).strip_edges()
		if key == WorldFactions.FIELD:
			value = WorldFactions.label(wid, WorldFactions.standing(cid, n)) if bool(WorldPrefs.sec(wid, "factions")["phones"]) else ""
		if value.is_empty() or hidden.has(key):
			continue
		if key == "status" and kind_key in ["quest", "questline"]:
			value = I18n.t("Done##quest") if value in ["done", "failed"] else I18n.t("Open##quest")
		elif str(f[2]) == "choice":
			for o: Variant in f[3]:
				if o is Array and str(o[0]) == value:
					value = str(o[1]) if own else I18n.t(str(o[1]))
		out.append([str(f[1]) if own else I18n.t(str(f[1])), value])
	return out


## [{label, pages: [{id, title}]}]: connections to pages the players know or heard of.
static func links(n: Dictionary, cid: String) -> Array:
	var groups := {}
	var order: Array = []
	var add := func(label: String, id: String, title: String) -> void:
		if id.is_empty() or Wiki.known(cid, id) == "unknown":
			return
		if not groups.has(label):
			groups[label] = []
			order.append(label)
		(groups[label] as Array).append({"id": id, "title": title})
	for l: Dictionary in Wiki.links(n):
		add.call(I18n.t(str(Wiki.relation(str(l["rel"]))[1])), str(l["id"]), str(l["title"]))
	for b: Dictionary in Wiki.reverse(n):
		add.call(str(b["label"]), str(b["id"]), str(b["title"]))
	return order.map(func(label: String) -> Dictionary: return {"label": label, "pages": groups[label]})


## The text for the phone: pictures out, [[links]] to pages the players know become ⟦id|text⟧ (the phone makes them
## links), others plain text.
static func text(md: String, cid: String, wid: String) -> String:
	if _img_rx == null:
		_img_rx = RegEx.new()
		_img_rx.compile("!\\[\\[[^\\]]*\\]\\]|!\\[[^\\]]*\\]\\([^)]*\\)")
		_link_rx = RegEx.new()
		_link_rx.compile("\\[\\[([^\\]|#]+)(?:#[^\\]|]*)?(?:\\|([^\\]]+))?\\]\\]")
	var s := _img_rx.sub(md.replace(LINK_OPEN, "[").replace(LINK_CLOSE, "]"), "", true)
	if s.contains("(dmc:"):                           # wiki merge: typed links of pages become [[Title|Name]] first
		var found := TypeLinks.find_all(s)
		for i in range(found.size() - 1, -1, -1):
			var l: Dictionary = found[i]
			var p := Notes.get_note(str(l["id"]))
			var plain := "[[%s|%s]]" % [str(p["title"]), str(l["name"])] if not p.is_empty() and Wiki.is_page(p) else str(l["name"])
			s = s.substr(0, int(l["start"])) + plain + s.substr(int(l["end"]))
	var out := ""
	var pos := 0
	for m: RegExMatch in _link_rx.search_all(s):
		out += s.substr(pos, m.get_start() - pos)
		var target := m.get_string(1).strip_edges()
		var shown := m.get_string(2) if not m.get_string(2).is_empty() else target
		var pid := Wiki.find(wid, target)
		if not pid.is_empty() and Wiki.known(cid, pid) != "unknown":
			out += "%s%s|%s%s" % [LINK_OPEN, pid, shown.replace(LINK_CLOSE, "").replace("|", "/"), LINK_CLOSE]
		else:
			var page := Notes.get_note(pid) if not pid.is_empty() else {}
			out += WorldPrefs.npc_name(cid, pid, shown) if Wiki.kind_of(page) == "npc" else shown
		pos = m.get_end()
	return (out + s.substr(pos)).strip_edges()


## Picture of a known page: its own, else the NPC's portrait. "" = none / not allowed.
static func picture_path(character_id: String, role: String, id: String) -> String:
	var cid := campaign_for(character_id, role)
	if cid.is_empty() or Wiki.known(cid, id) != "known":
		return ""
	var n := Notes.get_note(id)
	if n.is_empty() or Wiki.world_id_of(n) != str(Wiki.world_of(cid).get("id", "")):
		return ""
	var pic := Wiki.image_path(n)
	if pic.is_empty() and Wiki.kind_of(n) == "npc":
		var asset := str(NpcStore.get_npc(str(Wiki.field(n, "dmc_npc"))).get("portrait_asset", ""))
		pic = Library.file_path(asset) if not asset.is_empty() else ""
	return pic if not pic.is_empty() and FileAccess.file_exists(pic) else ""


## Icons the phone has (RemoteStrings.ICONS); others become "file-text".
static func _icon(name: String) -> String:
	return name if RemoteStrings.ICONS.has(name) else "file-text"
