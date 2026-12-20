class_name AppLinks
extends RefCounted
## Links to things of the app inside any text (notes, scene texts, the session log): characters, NPCs, places of the world
## maps, scenes, compendium entries (spells, monsters, items, rules …), creatures of the bestiary, and notes.
##
## In Markdown a link is "[Shown text](dmc:<kind>/<id>)"; notes keep their wiki links "[[Title]]" (meta "note:Title").
## Kinds: character/<id> · npc/<id> · place/<campaign id>/<place id> · scene/<id> · cmp/<compendium entry id> ·
##        enemy/<EnemyDB ref>. Ids are URI-encoded (compendium ids contain ":").
## Hover: card() (short); click: show() (everything, with "Go there" and – for NPCs – their actions); jump: go().
## The slash menu (LinkSlash) uses search().

const SCHEME := "dmc:"
## [kind, English label, icon]
const KINDS := [["character", "Character", "user"], ["npc", "NPC", "users-round"], ["place", "Place##location", "map-pin"],
	["scene", "Scene", "film"], ["note", "Note", "notebook-pen"], ["cmp", "Compendium", "book-open"], ["enemy", "Creature##link", "skull"]]


static func href(kind: String, id: String) -> String:
	return "%s%s/%s" % [SCHEME, kind, id.uri_encode()]


## {kind, id, cid (places)} of a link or meta ("note:Title" too). {} = not a link of the app.
static func parse(meta: String) -> Dictionary:
	if meta.begins_with("note:"):
		return {"kind": "note", "id": meta.substr(5)}
	if not meta.begins_with(SCHEME):
		return {}
	var rest := meta.substr(SCHEME.length()).trim_prefix("//")
	# a term link can name a part of its entry after "#" (TermLinker: "#dmg:fire" = one damage type of the rule)
	var frag := ""
	var hash := rest.find("#")
	if hash >= 0:
		frag = rest.substr(hash + 1)
		rest = rest.substr(0, hash)
	var kind := rest.get_slice("/", 0)
	var id := rest.substr(kind.length() + 1).uri_decode()
	if kind == "place":
		return {"kind": kind, "cid": id.get_slice("/", 0), "id": id.get_slice("/", 1)}
	return {"kind": kind, "id": id, "frag": frag} if not frag.is_empty() else {"kind": kind, "id": id}


static func is_link(meta: String) -> bool:
	return not parse(meta).is_empty()


static func kind_label(kind: String) -> String:
	for k: Array in KINDS:
		if str(k[0]) == kind:
			return I18n.t(str(k[1]))
	return kind


static func kind_icon(kind: String) -> String:
	for k: Array in KINDS:
		if str(k[0]) == kind:
			return str(k[2])
	return "link"


## The campaign a text belongs to, for the search ("" = all): the running game's, else the last opened.
static func context_campaign() -> String:
	if Play.is_running():
		return str(Play.active_scene().get("campaign_id", ""))
	var sel: Variant = App.get_setting("campaigns_selection", {})
	return str((sel as Dictionary).get("campaign_id", "")) if sel is Dictionary else ""

# ================================================================ search

## What fits a typed text: [{href, title, kind, icon, sub, md (the Markdown to insert)}], best first.
static func search(text: String, cid: String = "", limit: int = 24) -> Array:
	var q := text.strip_edges().to_lower()
	var out: Array = []
	var add := func(kind: String, id: String, title: String, sub: String) -> void:
		var t := title.strip_edges()
		# compendium hits are filtered by Compendium.search already (it also matches the English name of a packaged entry)
		if t.is_empty() or (not q.is_empty() and kind != "cmp" and not _fits(t, q)):
			return
		var h := href(kind, id) if kind != "note" else "note:" + t
		out.append({"href": h, "title": t, "kind": kind, "icon": kind_icon(kind), "sub": sub, "md": "[[%s]]" % t if kind == "note" else "[%s](%s)" % [t.replace("]", ")"), h],
			"rank": (0 if t.to_lower().begins_with(q) else 1) * 10 + ["combatant", "character", "npc", "place", "scene", "enemy", "cmp", "note"].find(kind)})
	# the creatures of a running fight first: "Goblin 2"
	if Play.is_running() and not Play.initiative.is_empty():
		for c: Dictionary in Play.initiative.combatants:
			if str(c["kind"]) != "pc":
				var ref := "lib:" + str(c["creature_id"]) if not str(c.get("creature_id", "")).is_empty() else ("cmp:" + str(c["compendium_id"]) if not str(c.get("compendium_id", "")).is_empty() else "")
				add.call("enemy", ref if not ref.is_empty() else "name:" + str(c["name"]), str(c["name"]), I18n.t("In the fight"))
	var party := Campaigns.characters_of_campaign(cid) if not cid.is_empty() else Campaigns.list_characters()
	for ch in party:
		add.call("character", str(ch["id"]), str(ch["name"]), kind_label("character"))
	for n in NpcStore.list():
		var camps: Array = n.get("campaign_ids", [])
		if cid.is_empty() or camps.is_empty() or camps.has(cid):
			add.call("npc", str(n["id"]), str(n["name"]), str(n.get("occupation", "")) if not str(n.get("occupation", "")).is_empty() else kind_label("npc"))
	for c in ([Campaigns.get_campaign(cid)] if not cid.is_empty() else Campaigns.list_campaigns()):
		if c.is_empty():
			continue
		var camp := str(c["id"])
		for p: Dictionary in Atlas.state(camp)["places"]:
			add.call("place", camp + "/" + str(p["id"]), str(p["name"]), Atlas.place_path(camp, str(p["id"])))
		for s in Campaigns.list_sessions(camp):
			for sc in Campaigns.list_scenes(camp, str(s["id"])):
				add.call("scene", str(sc["id"]), str(sc["title"]), CampaignOps.session_label(s))
	for e in Notes.list_notes(cid if not cid.is_empty() else "*"):
		add.call("note", str(e["id"]), str(e.get("title", "")), kind_label("note"))
	if q.length() >= 2:
		for r in Compendium.search(q, [], 14):
			add.call("cmp", str(r["id"]), str(r["name"]), Compendium.type_label(str(r["type"])))
		for it in Library.query({"kind": "creature", "text": q}):
			add.call("enemy", "lib:" + str(it["id"]), str(it["name"]), I18n.t("Bestiary"))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["rank"]) < int(b["rank"]) if int(a["rank"]) != int(b["rank"]) else str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	var seen := {}
	var unique: Array = []
	for r: Dictionary in out:
		if not seen.has(r["href"]):
			seen[r["href"]] = true
			unique.append(r)
	return unique.slice(0, limit)


static func _fits(title: String, q: String) -> bool:
	var t := title.to_lower()
	for w in q.split(" ", false):
		if not t.contains(w):
			return false
	return true

# ================================================================ what a link points at

## {kind, title, sub, picture (library id), md (full text), short (two lines), exists, go (Callable)}.
static func resolve(meta: String) -> Dictionary:
	var l := parse(meta)
	var out := {"kind": str(l.get("kind", "")), "title": "", "sub": kind_label(str(l.get("kind", ""))), "picture": "", "md": "", "short": "", "exists": false, "go": Callable()}
	if l.is_empty():
		return out
	var id := str(l["id"])
	match str(l["kind"]):
		"character":
			var ch := Campaigns.get_character(id)
			if not ch.is_empty():
				out.merge({"exists": true, "title": str(ch["name"]), "picture": PeopleUtil.picture_of(ch), "go": App.navigate.bind("people", {"character_id": id})}, true)
				out["sub"] = " · ".join(PackedStringArray([str(ch.get("species", "")), "%s %d" % [ch.get("class_name", ""), Store.i(ch.get("level", 1), 1)]].filter(func(x: String) -> bool: return not x.strip_edges().is_empty())))
				out["short"] = I18n.t("AC %d · %d/%d HP") % [Store.i(ch.get("ac", 10)), Store.i(ch.get("hp", 0)), Store.i(ch.get("hp_max", 0))]
				out["md"] = "%s\n\n%s" % [out["short"], str(ch.get("notes", ""))]
		"npc":
			var n := NpcStore.get_npc(id)
			if not n.is_empty():
				out.merge({"exists": true, "title": str(n["name"]), "picture": PeopleUtil.picture_of(n), "sub": NpcStore.summary(n), "go": App.navigate.bind("people", {"npc_id": id})}, true)
				out["short"] = " ".join(PackedStringArray([str(n.get("appearance", "")), str(n.get("personality", ""))])).strip_edges()
				out["md"] = NpcStore.to_markdown(n, false)
		"place":
			var cid := str(l.get("cid", ""))
			var p := Atlas.get_place(cid, id)
			if not p.is_empty():
				out.merge({"exists": true, "title": str(p["name"]), "sub": "%s · %s" % [Atlas.place_path(cid, id), I18n.t(str(Atlas.STATES[["unknown", "rumour", "known"].find(Atlas.status(p))][2]))], "picture": str(p.get("icon_asset", "")),
					"go": App.navigate.bind("campaigns", {"campaign_id": cid, "tab": "atlas", "place_id": id})}, true)
				var scenes := Atlas.scenes_at(cid, id).map(func(sc: Dictionary) -> String: return "- [%s](%s)" % [sc["title"], href("scene", str(sc["id"]))])
				out["short"] = Markdown.summary(str(p["description"]))
				out["md"] = str(p["description"]) + ("\n\n**%s**\n\n%s" % [I18n.t("Scenes"), "\n".join(PackedStringArray(scenes))] if not scenes.is_empty() else "")
		"scene":
			var sc := Campaigns.find_scene(id)
			if not sc.is_empty():
				out.merge({"exists": true, "title": str(sc["title"]), "sub": "%s · %s" % [kind_label("scene"), CampaignOps.session_label(Campaigns.get_session(str(sc["campaign_id"]), str(sc["session_id"])))],
					"go": App.navigate.bind("campaigns", {"scene_id": id})}, true)
				out["short"] = Markdown.summary(str(sc.get("description", "")))
				out["md"] = str(sc.get("description", ""))
		"note":
			var nid := NotesOps.find_by_title(id, context_campaign())
			if not nid.is_empty():
				var note := Notes.get_note(nid)
				out.merge({"exists": true, "title": str(note.get("title", id)), "sub": Notes.type_label(str(note.get("type", "note"))), "go": CampaignUi.open_note.bind(nid)}, true)
				out["short"] = Markdown.summary(str(note.get("body", "")))
				out["md"] = str(note.get("body", ""))
		"cmp":
			var e := Compendium.get_entry(id)
			if not e.is_empty():
				out.merge({"exists": true, "title": str(e.get("name", "")), "sub": Compendium.type_label(str(e.get("type", ""))), "go": App.navigate.bind("compendium", {"entry_id": id})}, true)
				out["picture"] = TermLinker.entry_picture(Compendium.get_row(id))    # assigned in the Compendium
				var render := load("res://compendium/compendium_render.gd") as GDScript
				out["md"] = render.call("markdown", e, Compendium.get_source(str(e.get("source", ""))), false)
				out["short"] = Markdown.summary(out["md"], 220)
				# an entry of a compendium package carries the package's attribution (licence requirement)
				var foot := str(render.call("attribution_md", e))
				if not foot.is_empty():
					out["md"] = str(out["md"]) + "\n\n---\n\n" + foot
		"enemy":
			if id.begins_with("name:"):
				var c := {}
				for x: Dictionary in Play.initiative.combatants:
					if str(x["name"]) == id.substr(5):
						c = x
				out.merge({"exists": true, "title": id.substr(5), "sub": I18n.t("In the fight")}, true)
				if not c.is_empty():
					out["short"] = I18n.t("%d/%d HP") % [Store.i(c.get("hp", 0)), Store.i(c.get("hp_max", 0))]
				return out
			var rec := EnemyDB.record(id)
			if not rec.is_empty():
				out.merge({"exists": true, "title": str(rec["name"]), "sub": "%s · %s" % [EnemyDB.type_label(str(rec.get("type", ""))), I18n.t("CR %s") % str(rec.get("cr", "–"))],
					"picture": str(rec["portrait_asset"]) if not str(rec.get("portrait_asset", "")).is_empty() else str(rec.get("token_asset", "")), "go": App.navigate.bind("people", {"tab": "enemies", "ref": id})}, true)
				out["md"] = PlayPanel.stat_block_md(EnemyDB.ref_id(id) if EnemyDB.ref_src(id) == "mine" else "", EnemyDB.ref_id(id) if EnemyDB.ref_src(id) == "compendium" else "", "")
				out["short"] = str(rec.get("summary", ""))
	return out

# ================================================================ hover and click

## Small card for the tooltip of a link. null = not a link of the app (Godot shows the plain tooltip).
## Compendium links get the card of the linked terms (TermCard), so all of them look alike.
static func card(meta: String) -> Control:
	if not is_link(meta):
		return null
	if str(parse(meta).get("kind", "")) == "cmp" and Compendium.get_row(str(parse(meta)["id"])).size() > 0:
		return TermCard.build(meta, "tooltip")
	var r := resolve(meta)
	var title := UI.label(str(r["title"]) if bool(r["exists"]) else I18n.t("Not found"), "H3")
	var lines := UI.vbox([UI.hbox([UI.icon_rect(kind_icon(str(r["kind"])), 16, AppTheme.ACCENT), title], 6)], 4)
	if not str(r["sub"]).is_empty():
		lines.add_child(UI.muted(str(r["sub"])))
	if not str(r["short"]).is_empty():
		var s := UI.label(str(r["short"]).left(260))
		s.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		s.custom_minimum_size.x = UI.s(300)
		lines.add_child(s)
	if bool(r["exists"]):
		lines.add_child(UI.muted(I18n.t("Click for everything")))
	var row := UI.hbox([], 10)
	if not str(r["picture"]).is_empty() and Library.has_item(str(r["picture"])):
		var pic := TextureRect.new()
		pic.custom_minimum_size = UI.sv(72, 72)
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		Library.request_thumbnail(str(r["picture"]), func(tex: Variant) -> void:
			if is_instance_valid(pic) and tex is Texture2D:
				pic.texture = tex, 128)
		row.add_child(pic)
	row.add_child(lines)
	for c in [lines, row]:
		(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	return UI.margin(row, 4)


## Everything about it in a window, with "Go there". Returns the dialog (null = not a link of the app).
static func show(owner: Node, meta: String) -> AcceptDialog:
	if not is_link(meta):
		return null
	var r := resolve(meta)
	var l := parse(meta)
	if not bool(r["exists"]):
		App.toast(I18n.t("“%s” no longer exists.") % str(l.get("id", "")), "warning")
		return null
	var body := RichTextLabel.new()
	body.bbcode_enabled = true
	body.fit_content = true
	body.selection_enabled = true
	body.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	MarkdownEditor.ensure_styles(body)
	body.text = TermLinker.markdown_bb(str(r["md"]), term_opts(meta)) if not str(r["md"]).is_empty() else "[i]%s[/i]" % I18n.t("Nothing written yet.")
	var head := UI.vbox([UI.h2(str(r["title"])), UI.muted(str(r["sub"]), true)], 2)
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var top := UI.hbox([head], 12)
	if not str(r["picture"]).is_empty() and Library.has_item(str(r["picture"])):
		var pic: Control
		if Library.is_animated(str(r["picture"])):
			var at := AnimThumb.make(96)            # an animated picture plays
			at.side = 256
			at.show_asset(str(r["picture"]))
			pic = at
		else:
			var tr := TextureRect.new()
			tr.custom_minimum_size = UI.sv(96, 96)
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
			Library.request_thumbnail(str(r["picture"]), func(tex: Variant) -> void:
				if is_instance_valid(tr) and tex is Texture2D:
					tr.texture = tex, 256)
			pic = tr
		pic.name = "Picture"
		top.add_child(pic)
		top.move_child(pic, 0)
	var box := UI.vbox([top], 10)
	if str(l["kind"]) == "npc":
		var acts: Control = NpcActions.buttons(owner, str(l["id"]))
		if acts != null:
			box.add_child(acts)
	var scroll := UI.scroll(UI.margin(body, 0, 2, 4))
	scroll.custom_minimum_size = UI.sv(520, 300)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(scroll)
	var d := UI.dialog(owner, str(r["title"]), box, Callable(), I18n.t("Close"), 560, 460)
	wire(body, d)
	var go: Callable = r["go"]
	if go.is_valid():
		d.add_button(I18n.t("Go there"), true, "go")
		d.custom_action.connect(func(a: StringName) -> void:
			if a == &"go":
				d.queue_free()
				go.call())
	return d


## Term link options (TermLinker) for the text of a link's window / card: a compendium entry links the terms of its
## text like the compendium does (never itself), anything else (notes, places, NPCs, scenes) like the wiki.
static func term_opts(meta: String) -> Dictionary:
	var l := parse(meta)
	if str(l.get("kind", "")) == "cmp":
		var row := Compendium.get_row(str(l.get("id", "")))
		return {"place": "compendium", "self_id": str(l.get("id", "")), "system": str(row.get("system", ""))}
	return {"place": "wiki"}


## Jump to it at once.
static func go(meta: String) -> bool:
	var r := resolve(meta)
	var cb: Callable = r["go"]
	if cb.is_valid():
		cb.call()
		return true
	return false


## For link handlers of views: links of the app open their window. true = handled.
static func handle(owner: Node, meta: String) -> bool:
	if not meta.begins_with(SCHEME):
		return false
	show(owner, meta)
	return true


## A RichTextLabel that shows Markdown: links of the app get their card on hover and their window on click
## (compendium links: the hover card of TermLinker, which can be pinned).
static func wire(rt: RichTextLabel, owner: Node = null) -> void:
	if rt.get_script() == null:
		rt.set_script(load("res://links/link_label.gd"))
	TermLinker.attach(rt, owner)
	if not rt.meta_clicked.is_connected(_on_meta.bind(rt, owner)):
		rt.meta_clicked.connect(_on_meta.bind(rt, owner))


static func _on_meta(meta: Variant, rt: RichTextLabel, owner: Node) -> void:
	var m := str(meta)
	var host: Node = owner if owner != null and is_instance_valid(owner) else rt
	if m.begins_with(SCHEME) or m.begins_with("note:") and resolve(m)["exists"]:
		show(host, m)                        # web links: the label's own handler (if any)
