class_name WikiComputed
extends RefCounted
## Computed sections of a wiki page (plan docs/PLAN-wiki-merge.md §3.5, stage E5): lists that are never typed, only
## gathered from the other pages of the world. rows() gives [{id, title, kind, sub}] for a section key:
##   residents · members · representatives · settlements · temples · followers · quests · clues · children (VIA: pages of
##   templates whose field points here) · region_places (places lying here at any depth) · via:<templates>.<field>
##   involved (the page's own "involved" + pages that name it as involved) · timeline (events of an era / a questline,
##   by year) · foes (enemies tied to it) · family (relations of the family kinds) · reputation (factions with their
##   standing towards the party).
## Players' view (ctx.cid + players = true): pages the campaign does not know are left out.


static func rows(ctx: WikiSource.Ctx, n: Dictionary, key: String, players: bool = false) -> Array:
	var out: Array = []
	var me := "wiki/" + str(n.get("id", ""))
	if WikiTplStd.VIA.has(key) and key != "region_places":
		var via: Array = WikiTplStd.VIA[key]
		out = _via(ctx, n, str(via[0]), str(via[1]))
	elif key.begins_with("via:"):
		var spec := key.substr(4)
		out = _via(ctx, n, spec.get_slice(".", 0), spec.get_slice(".", 1))
	else:
		match key:
			"region_places":
				for p: Dictionary in ctx.pages():
					if str(p["id"]) != str(n["id"]) and Wiki.is_place(p) and ctx.ancestors(str(p["id"])).has(str(n["id"])):
						out.append(_row(ctx, p, _parent_name(ctx, p, n)))
			"involved":
				var seen := {}
				for r: String in WikiSource.raw_refs(ctx, n, "involved"):
					if r.begins_with("wiki/"):
						var p := ctx.page_of(r.substr(5))
						if not p.is_empty():
							seen[str(p["id"])] = true
							out.append(_row(ctx, p, ""))
				for p: Dictionary in ctx.pages():
					if not seen.has(str(p["id"])) and WikiSource.raw_refs(ctx, p, "involved").has(me):
						out.append(_row(ctx, p, I18n.t("names it as involved")))
			"timeline":
				for p: Dictionary in ctx.pages():
					if Wiki.kind_of(p) != "event":
						continue
					if WikiSource.raw_refs(ctx, p, "era").has(me) or WikiSource.raw_refs(ctx, p, "involved").has(me) \
							or WikiSource.raw_refs(ctx, p, "part_of").has(me):
						var y := str(Wiki.field(p, "year")).strip_edges()
						out.append(_row(ctx, p, y))
				out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
					var ya := str(a["sub"]).to_float() if str(a["sub"]).is_valid_float() else INF
					var yb := str(b["sub"]).to_float() if str(b["sub"]).is_valid_float() else INF
					return ya < yb if ya != yb else str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
			"foes":
				var seen := {}
				for r: Dictionary in WikiRelations.of_page(Notes.get_note(str(n["id"]))) + WikiRelations.reverse(n):
					if str(r["kind"]) == "enemy" and not str(r.get("id", "")).is_empty() and not seen.has(str(r["id"])):
						var p := ctx.page_of(str(r["id"]))
						if not p.is_empty():
							seen[str(p["id"])] = true
							out.append(_row(ctx, p, str(r.get("note", ""))))
				for p: Dictionary in ctx.pages():
					if Wiki.kind_of(p) == "enemy" and not seen.has(str(p["id"])) and (WikiSource.raw_refs(ctx, p, "member_of").has(me)
							or WikiSource.raw_refs(ctx, p, "quest").has(me) or WikiSource.raw_refs(ctx, p, "lives_in").has(me)):
						out.append(_row(ctx, p, ""))
			"family":
				for r: Dictionary in family(n):
					var p := ctx.page_of(str(r["id"])) if not str(r["id"]).is_empty() else {}
					out.append({"id": str(r["id"]) if not p.is_empty() else "", "title": str(p["title"]) if not p.is_empty() else str(r["name"]),
						"kind": Wiki.kind_of(p) if not p.is_empty() else "", "sub": WikiRelations.label(str(r["kind"])) + (" – " + str(r["note"]) if not str(r["note"]).is_empty() else "")})
			"festivals":
				var def := CampaignCalendar.defn(CampaignCalendar.for_world(ctx.wid))
				for p: Dictionary in ctx.pages():
					if Wiki.kind_of(p) == "festival" and (WikiSource.raw_refs(ctx, p, "held_in").has(me) or WikiSource.raw_refs(ctx, p, "honours").has(me)):
						var f := WorldFeasts.of_page(ctx.wid, str(p["id"]))
						out.append(_row(ctx, p, WorldFeasts.rule_text(def, WorldFeasts.fill(f)) if not f.is_empty() else ""))
			"reputation":
				for p: Dictionary in ctx.pages():
					if Wiki.kind_of(p) != "faction" or (not str(p.get("campaign", "")).is_empty() and str(p.get("campaign", "")) != ctx.cid):
						continue
					var step := WorldFactions.label(ctx.wid, WorldFactions.standing(ctx.cid, p))
					out.append(_row(ctx, p, step if not step.is_empty() else I18n.t("Not set")))
	if players and not ctx.cid.is_empty():
		out = out.filter(func(r: Dictionary) -> bool: return str(r["id"]).is_empty() or Wiki.known(ctx.cid, str(r["id"])) != "unknown")
	return out


## Pages of `templates` ("" = all, comma separated) whose field `field` names n.
static func _via(ctx: WikiSource.Ctx, n: Dictionary, templates: String, field: String) -> Array:
	var allowed := templates.split(",", false)
	var me := "wiki/" + str(n.get("id", ""))
	var out: Array = []
	for p: Dictionary in ctx.pages():
		if str(p["id"]) == str(n["id"]):
			continue
		if not allowed.is_empty() and not allowed.has(Wiki.kind_of(p)):
			continue
		if WikiSource.raw_refs(ctx, p, field).has(me):
			out.append(_row(ctx, p, ""))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	return out


static func _row(_ctx: WikiSource.Ctx, p: Dictionary, sub: String) -> Dictionary:
	return {"id": str(p["id"]), "title": str(p["title"]), "kind": Wiki.kind_of(p), "sub": sub}


## The place a page lies in directly, when it is not n itself (for "Places in this region").
static func _parent_name(ctx: WikiSource.Ctx, p: Dictionary, n: Dictionary) -> String:
	var parents := ctx.parents(str(p["id"]))
	if parents.is_empty() or parents.has(str(n["id"])):
		return ""
	return I18n.t("in %s") % str(ctx.page_of(str(parents[0])).get("title", ""))


## The family of a page: its own family relations and those others name with it (seen from here), without doubles.
static func family(n: Dictionary) -> Array:
	var out: Array = []
	var seen := {}
	var full := Notes.get_note(str(n.get("id", "")))
	for r: Dictionary in WikiRelations.of_page(full):
		if WikiRelations.FAMILY.has(str(r["kind"])):
			seen[str(r["kind"]) + "|" + str(r["id"]) + "|" + str(r["name"])] = true
			out.append(r)
	for r: Dictionary in WikiRelations.reverse(full):
		if WikiRelations.FAMILY.has(str(r["kind"])) and not seen.has(str(r["kind"]) + "|" + str(r["id"]) + "|" + str(r["title"])):
			out.append({"kind": str(r["kind"]), "name": str(r["title"]), "type": "", "id": str(r["id"]), "note": str(r.get("note", ""))})
	return out


## How many rows a section has (tab counts); -1 = not countable.
static func count(ctx: WikiSource.Ctx, n: Dictionary, key: String) -> int:
	if WikiTplStd.VIA.has(key) or key.begins_with("via:") or key in ["region_places", "involved", "timeline", "foes", "family", "festivals"]:
		return rows(ctx, n, key).size()
	return -1
