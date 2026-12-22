class_name ObsidianPages
extends RefCounted
## Main-thread side of an Obsidian target: what a wiki page shows in the vault (snapshot for ObsidianProvider) and
## what comes back from there (apply): an NPC's portrait, stat block and actions changed in Obsidian, and NPC pages
## made there – from the template or as a copy of another NPC's page – that need their NPC.

const IMAGE_EXTS := ["png", "jpg", "jpeg", "webp", "gif"]
## [kind, English word in the list, further words that mean the same]
const ACTION_WORDS := [["place", "Show place", ["ort zeigen", "place"]], ["handout", "Show handout", ["handout zeigen", "handout"]],
	["give", "Give##npc action", ["geben", "give", "etwas geben"]], ["scene", "Start scene", ["szene starten", "scene"]],
	["quest", "Give quest", ["quest geben", "quest"]]]
const ABILITIES := [["str", "STR"], ["dex", "DEX"], ["con", "CON"], ["int", "INT"], ["wis", "WIS"], ["cha", "CHA"]]

# ================================================================ snapshot

## note id -> decoration of every wiki page among `ids`. npc_extras: portrait, stat block and actions on NPC pages.
static func snapshot(ids: Array, npc_extras: bool = true) -> Dictionary:
	var out := {}
	var worlds := {}                                     # world id -> {titles: {lower title: title}, back: {lower title: [[label, title]]}}
	for id: String in ids:
		var n := Notes.get_note(id)
		if n.is_empty() or not Wiki.is_page(n):
			continue
		var wid := Wiki.world_id_of(n)
		if not worlds.has(wid):
			worlds[wid] = _world_index(wid)
		out[id] = _page(n, worlds[wid], npc_extras)
	return out


static func _world_index(wid: String) -> Dictionary:
	var titles := {}
	var back := {}
	var all := Wiki.pages(wid)
	for p: Dictionary in all:
		titles[str(p["title"]).strip_edges().to_lower()] = str(p["title"])
	for p: Dictionary in all:
		for l: Array in _links_of(p):
			var key := str(l[1]).strip_edges().to_lower()
			if not back.has(key):
				back[key] = []
			(back[key] as Array).append([I18n.t(str(Wiki.relation(str(l[0]))[2])), str(p["title"])])
	return {"titles": titles, "back": back}


## [[relation key, title]] a page names (no lookups, so the snapshot of a big world stays quick).
static func _links_of(n: Dictionary) -> Array:
	var out: Array = []
	var extra: Dictionary = n.get("extra", {}) if n.get("extra") is Dictionary else {}
	for r: Array in Wiki.RELATIONS:
		var v: Variant = extra.get(str(r[0]))
		for item: Variant in (v if v is Array else ([v] if v is String and not (v as String).is_empty() else [])):
			var t := str(item).strip_edges()
			if t.begins_with("[[") and t.ends_with("]]"):
				t = t.substr(2, t.length() - 4)
			t = NotesOps.link_title(t)
			if not t.is_empty():
				out.append([str(r[0]), t])
	return out


static func _page(n: Dictionary, world: Dictionary, npc_extras: bool) -> Dictionary:
	var wid := Wiki.world_id_of(n)
	var kind_key := Wiki.kind_of(n)
	var k := Wiki.kind(wid, kind_key)
	var own := k.size() > 6
	var d := {"classes": [ObsidianMd.CLASS_MARK, "ti-" + _css_name(kind_key)], "props": {}, "files": []}
	var npc := NpcStore.get_npc(str(Wiki.field(n, "dmc_npc"))) if kind_key == "npc" else {}
	# ---- picture
	var pic := ""
	if not npc.is_empty() and npc_extras:
		pic = Library.file_path(str(npc.get("portrait_asset", "")))
	if pic.is_empty():
		pic = Wiki.image_path(n)
	var pic_link := ""
	if not pic.is_empty() and IMAGE_EXTS.has(pic.get_extension().to_lower()) and FileAccess.file_exists(pic):
		var dst := "%s/%s/%s-%s.%s" % [ObsidianProvider.SYS_DIR, ObsidianProvider.PICTURES, SyncLayout.clean(str(n["title"])), str(n["id"]).right(6), pic.get_extension().to_lower()]
		(d["files"] as Array).append({"src": pic, "dst": dst})
		pic_link = dst
	# the head of the page while editing shows the picture (and an NPC's token): small copies inside the snippet,
	# found by a class of this page (ObsidianVault.pictures_css)
	var head := {"class": "ti-p-" + _css_name(str(n["id"]).right(8)), "picture": pic if not pic_link.is_empty() else "", "token": "", "crop": {}}
	if not npc.is_empty() and npc_extras:
		var art := TokenArt.of_npc(npc)
		var tok := Library.file_path(str(art.get("asset_id", "")))
		if not tok.is_empty() and IMAGE_EXTS.has(tok.get_extension().to_lower()) and tok.get_extension().to_lower() != "gif":
			head["token"] = tok
			head["crop"] = art.get("art_crop", {}) if art.get("art_crop") is Dictionary else {}
	if not str(head["picture"]).is_empty() or not str(head["token"]).is_empty():
		(d["classes"] as Array).append(str(head["class"]))
		if not str(head["picture"]).is_empty():
			(d["classes"] as Array).append("ti-has-pic")
		if not str(head["token"]).is_empty():
			(d["classes"] as Array).append("ti-has-token")
		d["head"] = head
	# ---- info box
	var rows := PackedStringArray()
	for f: Array in k[5]:
		var value := str(Wiki.field(n, str(f[0]))).strip_edges()
		if value.is_empty():
			continue
		if str(f[2]) == "choice":
			for o: Variant in f[3]:
				if o is Array and str(o[0]) == value:
					value = str(o[1]) if own else I18n.t(str(o[1]))
		rows.append("> | %s | %s |" % [_cell(str(f[1]) if own else I18n.t(str(f[1]))), _cell(value)])
	var groups := {}
	var order: Array = []
	for l: Array in _links_of(n):
		_group(groups, order, I18n.t(str(Wiki.relation(str(l[0]))[1])), str(l[1]))
	for b: Array in (world["back"] as Dictionary).get(str(n["title"]).strip_edges().to_lower(), []):
		_group(groups, order, str(b[0]), str(b[1]))
	# connections: a small label with the linked pages below it (not table rows: the snippet hides the fields table
	# while editing, where the properties show the fields, and the connections stay)
	var conns := PackedStringArray()
	for label: String in order:
		var links := PackedStringArray()
		for t: String in groups[label]:
			links.append(page_link(t))
		conns.append("> **%s** %s" % [label, ", ".join(links)])
	var top := PackedStringArray(["> [!ti-infobox] %s" % str(Wiki.badge(n)[0])])
	if not pic_link.is_empty():
		top.append("> ![[%s]]" % pic_link)
		top.append(">")
	if not rows.is_empty():
		top.append("> | | |")
		top.append("> |---|---|")
		top.append_array(rows)
	for c in conns:
		top.append(">")
		top.append(c)
	if top.size() > 1:
		d["top"] = "\n".join(top)
	# ---- NPC: portrait and stat block to change, the actions as a list, the stat block to read
	if not npc.is_empty() and npc_extras:
		var sb: Dictionary = npc.get("statblock", {})
		var sb_name := str(sb.get("name", ""))
		var doc := EnemyDB.creature_doc(str(sb.get("ref", ""))) if not str(sb.get("ref", "")).is_empty() else {}
		if not doc.is_empty():
			sb_name = str(doc.get("name", sb_name))
			d["bottom"] = statblock_md(doc)
		d["props"] = {"portrait": "[[%s]]" % pic_link if not pic_link.is_empty() else "", "statblock": sb_name}
		d["section"] = actions_md(npc)
	return d


static func _group(groups: Dictionary, order: Array, label: String, title: String) -> void:
	if not groups.has(label):
		groups[label] = []
		order.append(label)
	if not (groups[label] as Array).has(title):
		(groups[label] as Array).append(title)


static func _css_name(key: String) -> String:
	var out := ""
	for c in key.to_lower():
		out += c if (c >= "a" and c <= "z") or (c >= "0" and c <= "9") else "-"
	return out if not out.is_empty() else "page"


static func _cell(s: String) -> String:
	return s.replace("|", "\\|").replace("\n", " ")


## "[[File name|Title]]" of a page (the file is named after the cleaned title). in_table: the bar is escaped.
static func page_link(title: String, in_table: bool = false) -> String:
	var file := SyncLayout.clean(title)
	if file == title:
		return "[[%s]]" % title
	return "[[%s%s%s]]" % [file, "\\|" if in_table else "|", title]

# ================================================================ stat block

## A creature (Model.creature) as a callout the snippet lays out as a stat block.
static func statblock_md(c: Dictionary) -> String:
	var out := PackedStringArray(["> [!ti-statblock] %s" % str(c.get("name", ""))])
	var kind_line := ("%s %s" % [EnemyDB.size_label(str(c.get("size", ""))), EnemyDB.type_label(str(c.get("type", ""))) if not str(c.get("type", "")).is_empty() else ""]).strip_edges()
	if not str(c.get("alignment", "")).is_empty():
		kind_line += ", " + str(c["alignment"])
	if not kind_line.is_empty():
		out.append("> *%s*" % kind_line)
		out.append(">")
	var hp := str(c.get("hp", ""))
	if not str(c.get("hit_dice", "")).is_empty():
		hp += " (%s)" % str(c["hit_dice"])
	out.append("> **%s** %s · **%s** %s · **%s** %s · **%s** %s" % [I18n.t("AC##statblock"), str(c.get("ac", "")), I18n.t("HP##statblock"), hp,
		I18n.t("Speed##statblock"), str(c.get("speed", "")), I18n.t("CR##statblock"), str(c.get("cr", ""))])
	out.append(">")
	var heads := PackedStringArray()
	var vals := PackedStringArray()
	var ab: Dictionary = c.get("abilities", {}) if c.get("abilities") is Dictionary else {}
	for a: Array in ABILITIES:
		var v := Store.i(ab.get(str(a[0]), 10), 10)
		var mod := floori((v - 10) / 2.0)
		heads.append(I18n.t(str(a[1]) + "##ability"))
		vals.append("%d (%s%d)" % [v, "+" if mod >= 0 else "", mod])
	out.append("> | %s |" % " | ".join(heads))
	out.append("> |%s" % ":-:|".repeat(6))
	out.append("> | %s |" % " | ".join(vals))
	out.append(">")
	var any := false
	for row: Array in [["saves", "Saving throws"], ["skills", "Skills"], ["vulnerabilities", "Vulnerabilities"], ["resistances", "Resistances"],
			["immunities", "Immunities"], ["condition_immunities", "Condition immunities"], ["senses", "Senses"], ["languages", "Languages"]]:
		var v := str(c.get(str(row[0]), "")).strip_edges()
		if not v.is_empty():
			out.append("> **%s** %s  " % [I18n.t(str(row[1]) + "##statblock"), v.replace("\n", " ")])
			any = true
	if any:
		out.append(">")
	_entries(out, "", c.get("traits", []), "")
	for g: Array in [["action", "Actions"], ["bonus", "Bonus actions"], ["reaction", "Reactions"], ["legendary", "Legendary actions"]]:
		_entries(out, I18n.t(str(g[1]) + "##statblock"), c.get("actions", []), str(g[0]), str(c.get("legendary_intro", "")) if str(g[0]) == "legendary" else "")
	while out.size() > 1 and out[out.size() - 1] == ">":
		out.remove_at(out.size() - 1)
	return "\n".join(out)


static func _entries(out: PackedStringArray, heading: String, list: Variant, kind: String, intro: String = "") -> void:
	var rows: Array = []
	for e: Variant in (list if list is Array else []):
		if e is Dictionary and (kind.is_empty() or str((e as Dictionary).get("kind", "action")) == kind):
			rows.append(e)
	if rows.is_empty():
		return
	if not heading.is_empty():
		out.append("> ##### %s" % heading)
	if not intro.strip_edges().is_empty():
		out.append("> %s" % intro.strip_edges().replace("\n", " "))
		out.append(">")
	for e: Dictionary in rows:
		out.append("> ***%s.*** %s" % [str(e.get("name", "")).strip_edges().trim_suffix("."), str(e.get("desc", "")).strip_edges().replace("\n\n", "\n").replace("\n", "<br>")])
		out.append(">")

# ================================================================ actions

static func action_word(kind: String) -> String:
	for w: Array in ACTION_WORDS:
		if str(w[0]) == kind:
			return I18n.t(str(w[1]))
	return kind


static func _kind_of_word(word: String) -> String:
	var l := word.strip_edges().to_lower()
	for w: Array in ACTION_WORDS:
		if l == I18n.t(str(w[1])).to_lower() or l == str(w[1]).get_slice("##", 0).to_lower() or (w[2] as Array).has(l):
			return str(w[0])
	return ""


## The editable list of an NPC's actions.
static func actions_md(npc: Dictionary) -> String:
	var out := PackedStringArray(["## %s" % I18n.t("Actions##npc"), ""])
	out.append("%%%% %s %%%%" % I18n.t("One action per line – %s: [[Place]] · %s: [[Note]] · %s: rope, 2 potions; 50 gp · %s: Title · %s: Title — Text") % [
		action_word("place"), action_word("handout"), action_word("give"), action_word("scene"), action_word("quest")])
	var lines := PackedStringArray()
	for a: Dictionary in NpcActions.of(npc):
		var line := action_line(a)
		if not line.is_empty():
			lines.append(line)
	if not lines.is_empty():
		out.append("")
		out.append_array(lines)
	return "\n".join(out)


static func action_line(a: Dictionary) -> String:
	var what := ""
	match str(a.get("kind", "")):
		"place":
			var p := Atlas.get_place(str(a["place"]).get_slice("/", 0), str(a["place"]).get_slice("/", 1))
			if p.is_empty():
				return ""
			what = page_link(str(p.get("name", "")))
			if str(a.get("status", "known")) == "rumour":
				what += " (%s)" % I18n.t("rumour##npc action")
		"handout":
			if not str(a.get("note_id", "")).is_empty():
				var n := Notes.get_note(str(a["note_id"]))
				if n.is_empty():
					return ""
				what = page_link(str(n["title"]))
			else:
				var it := Library.get_item(str(a.get("asset_id", "")))
				if it.is_empty():
					return ""
				what = "%s %s" % [I18n.t("Picture##npc action"), str(it.get("name", ""))]
		"give":
			var items := PackedStringArray()
			for l in str(a.get("items", "")).split("\n", false):
				if not l.strip_edges().is_empty():
					items.append(l.strip_edges())
			what = ", ".join(items)
			var gold := float(a.get("gold", 0.0))
			if gold > 0.0:
				what += ("; " if not what.is_empty() else "") + "%s %s" % [String.num(gold, 2).trim_suffix(".00").trim_suffix("0") if fmod(gold, 1.0) != 0.0 else str(int(gold)), I18n.t("gp##npc action")]
		"scene":
			var sc := Campaigns.find_scene(str(a.get("scene_id", "")))
			if sc.is_empty():
				return ""
			what = str(sc.get("title", ""))
		"quest":
			what = str(a.get("title", ""))
			if not str(a.get("text", "")).strip_edges().is_empty():
				what += " — " + str(a["text"]).strip_edges().replace("\n", " ")
		_:
			return ""
	if what.is_empty():
		return ""
	var line := "- %s: %s" % [action_word(str(a["kind"])), what]
	if not str(a.get("label", "")).strip_edges().is_empty():
		line += " · „%s“" % str(a["label"]).strip_edges()
	return line


## The list from Obsidian as actions of `npc`: unchanged lines keep their action, the rest is read anew.
## -> {actions: Array, problems: PackedStringArray}
static func parse_actions(section: String, npc: Dictionary) -> Dictionary:
	var by_line := {}
	for a: Dictionary in NpcActions.of(npc):
		by_line[action_line(a)] = a
	var actions: Array = []
	var problems := PackedStringArray()
	for raw in section.replace("\r\n", "\n").split("\n"):
		var line := raw.strip_edges()
		if not (line.begins_with("- ") or line.begins_with("* ")):
			continue
		line = "- " + line.substr(2).strip_edges()
		if by_line.has(line):
			actions.append(by_line[line])
			continue
		var rest := line.substr(2)
		var c := rest.find(":")
		var kind := _kind_of_word(rest.substr(0, c)) if c > 0 else ""
		if kind.is_empty():
			problems.append(I18n.t("Action not understood: %s") % rest)
			continue
		var what := rest.substr(c + 1).strip_edges()
		var a := NpcActions.blank(kind)
		var li := what.rfind(" · „")
		if li >= 0 and what.ends_with("“"):
			a["label"] = what.substr(li + 4, what.length() - li - 5)
			what = what.substr(0, li).strip_edges()
		var err := _fill_action(a, what, npc)
		if not err.is_empty():
			problems.append(err)
			continue
		actions.append(a)
	return {"actions": actions, "problems": problems}


static func _fill_action(a: Dictionary, what: String, npc: Dictionary) -> String:
	match str(a["kind"]):
		"place":
			for word: String in [I18n.t("rumour##npc action"), "rumour", "Gerücht"]:
				if what.to_lower().ends_with("(%s)" % word.to_lower()):
					a["status"] = "rumour"
					what = what.substr(0, what.length() - word.length() - 2).strip_edges()
					break
			var name := _plain(what)
			var cids: Array = (npc.get("campaign_ids", []) as Array).duplicate()
			for c: Dictionary in Campaigns.list_campaigns():
				if not cids.has(str(c["id"])):
					cids.append(str(c["id"]))
			for cid: String in cids:
				for m: Dictionary in Atlas.maps(cid):
					for p: Dictionary in Atlas.places_of(cid, str(m["id"])):
						if str(p.get("name", "")).strip_edges().to_lower() == name.to_lower():
							a["place"] = "%s/%s" % [cid, str(p["id"])]
							return ""
			return I18n.t("No place “%s” on a world map.") % name
		"handout":
			var pic_word := I18n.t("Picture##npc action").to_lower()
			var l := what.to_lower()
			if not what.begins_with("[[") and (l.begins_with(pic_word + " ") or l.begins_with("picture ") or l.begins_with("bild ")):
				var pname := what.substr(what.find(" ") + 1).strip_edges().to_lower()
				for it: Dictionary in Library.all_items():
					if str(it.get("name", "")).strip_edges().to_lower() == pname:
						a["asset_id"] = str(it["id"])
						return ""
				return I18n.t("No picture “%s” in the library.") % pname
			var nid := NotesOps.find_by_title(_plain(what))
			if nid.is_empty():
				return I18n.t("No note “%s”.") % _plain(what)
			a["note_id"] = nid
		"give":
			var things := what
			var semi := what.rfind(";")
			var tail := what.substr(semi + 1).strip_edges() if semi >= 0 else what
			var num := tail.get_slice(" ", 0).replace(",", ".")
			if num.is_valid_float() and tail.get_slice_count(" ") == 2 and ["gm", "gp", I18n.t("gp##npc action").to_lower()].has(tail.get_slice(" ", 1).to_lower()):
				a["gold"] = num.to_float()
				things = what.substr(0, semi).strip_edges() if semi >= 0 else ""
			var items := PackedStringArray()
			for t in things.split(",", false):
				if not t.strip_edges().is_empty():
					items.append(t.strip_edges())
			a["items"] = "\n".join(items)
			if items.is_empty() and float(a["gold"]) <= 0.0:
				return I18n.t("Action not understood: %s") % what
		"scene":
			var title := _plain(what).to_lower()
			for cid: Variant in npc.get("campaign_ids", []):
				for s: Dictionary in Campaigns.list_sessions(str(cid)):
					for sc: Dictionary in Campaigns.list_scenes(str(cid), str(s["id"])):
						if str(sc.get("title", "")).strip_edges().to_lower() == title:
							a["scene_id"] = str(sc["id"])
							return ""
			return I18n.t("No scene “%s” in the NPC's campaigns.") % _plain(what)
		"quest":
			var cut := what.find(" — ")
			var w := 3
			if cut < 0:
				cut = what.find(" - ")
			a["title"] = (what.substr(0, cut) if cut >= 0 else what).strip_edges()
			a["text"] = what.substr(cut + w).strip_edges() if cut >= 0 else ""
			if str(a["title"]).is_empty():
				return I18n.t("Action not understood: %s") % what
	return ""


static func _plain(s: String) -> String:
	var t := s.strip_edges()
	if t.begins_with("[[") and t.contains("]]"):
		t = t.substr(2, t.find("]]") - 2)
		if t.contains("|"):
			t = t.get_slice("|", t.get_slice_count("|") - 1).trim_suffix("\\")
			return t.strip_edges()
	return t.strip_edges()

# ================================================================ what comes back

## Applies what was changed in Obsidian. incoming / fresh: see ObsidianProvider; new_ids: notes this run brought in.
## cfg: the target's config (vault, path). -> {changed: int, created: int, problems: PackedStringArray}
static func apply(incoming: Dictionary, fresh: Dictionary, new_ids: Array, cfg: Dictionary) -> Dictionary:
	var res := {"changed": 0, "created": 0, "problems": PackedStringArray()}
	# ---- NPC pages without an NPC of their own: made from the template, or the copy of another NPC's page
	for id: String in new_ids:
		var n := Notes.get_note(id)
		if n.is_empty() or n.has("blank") or not Wiki.is_page(n) or Wiki.kind_of(n) != "npc":
			continue
		var owner := NpcStore.get_npc(str(Wiki.field(n, "dmc_npc")))
		if not owner.is_empty() and str(owner.get("page_id", "")) == id:
			continue
		var doc := NpcStore.blank(str(n["title"]))
		doc.merge(WikiNpc.read(n), true)
		doc["page_id"] = id
		var camps: Array = Wiki.campaigns_of(Wiki.world_id_of(n))
		if not owner.is_empty():
			for k: String in ["portrait_asset", "token_asset", "token_crop", "statblock", "campaign_ids"]:
				doc[k] = (owner[k] as Variant).duplicate(true) if owner[k] is Dictionary or owner[k] is Array else owner[k]
			var acts: Array = []
			for a: Dictionary in NpcActions.of(owner):
				var c := a.duplicate(true)
				c["id"] = Store.new_id()
				c["used"] = 0
				acts.append(c)
			doc["actions"] = acts
		elif not camps.is_empty():
			doc["campaign_ids"] = [str(camps[0]["id"])]
		NpcStore.save(doc)
		res["created"] += 1
		if fresh.has(id):
			var f: Dictionary = fresh[id]
			var got: Dictionary = (f.get("props", {}) as Dictionary).duplicate()
			if bool(f.get("has_section", false)):
				got["section"] = str(f.get("section", ""))
			incoming[id] = got
	# ---- portrait, stat block, actions
	for id: String in incoming:
		var n := Notes.get_note(id)
		var npc := NpcStore.get_npc(str(Wiki.field(n, "dmc_npc"))) if not n.is_empty() else {}
		if npc.is_empty():
			continue
		if str(npc.get("page_id", "")) in ["", id]:
			npc["page_id"] = id
			if not n.has("blank"):
				npc.merge(WikiNpc.read(n), true)         # the texts as the sync just brought them, not as the NPC was loaded
		var got: Dictionary = incoming[id]
		var dirty := false
		if got.has("statblock"):
			var name := str(got["statblock"]).strip_edges()
			var cur: Dictionary = npc.get("statblock", {})
			if name.is_empty():
				if not str(cur.get("ref", "")).is_empty():
					npc["statblock"] = {"ref": "", "name": ""}
					dirty = true
			elif name.to_lower() != str(cur.get("name", "")).to_lower():
				var ref := monster_ref(name)
				if ref.is_empty():
					res["problems"].append(I18n.t("%s: there is no monster “%s” in the bestiary or compendium – the stat block stays as it was.") % [npc["name"], name])
				elif ref != str(cur.get("ref", "")):
					npc["statblock"] = {"ref": ref, "name": str(EnemyDB.record(ref).get("name", name))}
					dirty = true
		if got.has("portrait"):
			var r := _portrait(str(got["portrait"]), npc, cfg)
			if not str(r["problem"]).is_empty():
				res["problems"].append("%s: %s" % [npc["name"], r["problem"]])
			elif bool(r["changed"]):
				dirty = true
		if got.has("section"):
			var pa := parse_actions(str(got["section"]), npc)
			for p: String in pa["problems"]:
				res["problems"].append("%s: %s" % [npc["name"], p])
			var before := JSON.stringify(NpcActions.of(npc))
			if JSON.stringify(pa["actions"]) != before:
				npc["actions"] = pa["actions"]
				dirty = true
		if dirty:
			NpcStore.save(npc)
			res["changed"] += 1
	return res


## EnemyDB ref of the monster called `name` ("" none): own creatures first, then the compendium.
static func monster_ref(name: String) -> String:
	var key := name.strip_edges().to_lower()
	for r: Dictionary in EnemyDB.records():
		if str(r.get("name", "")).strip_edges().to_lower() == key:
			return str(r.get("ref", ""))
	return ""


## The picture the property names becomes the NPC's portrait (imported into the library). -> {changed, problem}
static func _portrait(value: String, npc: Dictionary, cfg: Dictionary) -> Dictionary:
	var target := ObsidianMd.link_target(value)
	if target.is_empty():
		if str(npc.get("portrait_asset", "")).is_empty():
			return {"changed": false, "problem": ""}
		npc["portrait_asset"] = ""
		return {"changed": true, "problem": ""}
	if target.contains(ObsidianProvider.SYS_DIR + "/") or target.contains(ObsidianProvider.OLD_SYS_DIR + "/"):
		return {"changed": false, "problem": ""}             # one of our own copies
	if not IMAGE_EXTS.has(target.get_extension().to_lower()):
		return {"changed": false, "problem": I18n.t("“%s” is not a picture.") % target}
	var root := str(cfg.get("path", "")).trim_suffix("/")
	var vault := str(cfg.get("vault", root)).trim_suffix("/")
	var file := ""
	for base: String in [vault, root]:
		if not base.is_empty() and FileAccess.file_exists(base.path_join(target)):
			file = base.path_join(target)
			break
	if file.is_empty() and not vault.is_empty():
		for p in Store.walk(vault, PackedStringArray(IMAGE_EXTS)):
			if p.get_file().to_lower() == target.get_file().to_lower() and not p.contains("/.") :
				file = p
				break
	if file.is_empty():
		return {"changed": false, "problem": I18n.t("The picture “%s” was not found in the vault.") % target}
	var it := Library.import_file(file, {"silent": true, "tags": [I18n.t("Portrait")]})
	if it.is_empty():
		return {"changed": false, "problem": I18n.t("The picture “%s” could not be imported.") % target}
	if str(it["id"]) == str(npc.get("portrait_asset", "")):
		return {"changed": false, "problem": ""}
	npc["portrait_asset"] = str(it["id"])
	return {"changed": true, "problem": ""}
