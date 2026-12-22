class_name LkFields
extends RefCounted
## Frontmatter of a note <-> the fields of a LegendKeeper page (pure functions, no autoloads except I18n.t).
##
## Two keyValue properties in the page's property bar:
##   "Table Imp" (hidden, isHidden = true, only admins see it): one row per frontmatter key Table Imp needs to know the note
##               again (dmc_id, dmc_type, dmc_campaign, dmc_world, dmc_kind, image …), value = JSON of the value.
##   PROFILE     (visible): the fields of a wiki page's kind and its relations, labelled in the app language.
##               A field row holds its value as text (a choice as its label); a relation row holds mentions of the pages.
## title and tags are the page's own name / tags and never appear in a property.
##
## kind: an entry of Wiki.kinds(world): [key, label, icon, note type, folder, fields, own?]; a field: [key, label, type, options]
## (options [[value, label], …]). Built-in kinds/fields carry English labels that are translated (I18n.t); own kinds
## (entry size > 6) carry the user's label as it is.

const META_TITLE := "Table Imp"
## Title of the visible property, per app language (any of them is recognised when reading).
const PROFILE_TITLES := {"de": "Steckbrief", "en": "Profile"}
## Frontmatter keys that are the page's own name / tags.
const OWN_KEYS := ["title", "tags"]
## Frontmatter keys SyncEngine.parse_note keeps outside "extra".
const BASE_KEYS := ["dmc_id", "dmc_type", "dmc_campaign", "dmc_session", "dmc_scene", "dmc_player_visible"]


static func profile_title() -> String:
	return str(PROFILE_TITLES.get(_lang(), PROFILE_TITLES["en"]))


static func is_profile_title(t: String) -> bool:
	for v: String in PROFILE_TITLES.values():
		if t.strip_edges().to_lower() == v.to_lower():
			return true
	return false


static func _lang() -> String:
	var l := TranslationServer.get_locale().left(2)
	return l if PROFILE_TITLES.has(l) else "en"


## English source label without its "##context" part.
static func plain(label: String) -> String:
	var i := label.find("##")
	return label.substr(0, i) if i >= 0 else label


## Display label of a built-in (translated) or own (as it is) label.
static func shown(label: String, own: bool) -> String:
	return label if own else I18n.t(label)


## Keys of the visible profile of a kind: [{key, label, type, options, relation: bool}] (fields first, then relations).
static func profile_keys(kind: Array, relations: Array) -> Array:
	var out: Array = []
	if kind.is_empty():
		return out
	var own := kind.size() > 6
	for f: Variant in kind[5]:
		if f is Array and (f as Array).size() >= 3 and not str(f[0]).is_empty():
			out.append({"key": str(f[0]), "label": shown(str(f[1]), own), "en": plain(str(f[1])), "type": str(f[2]),
				"options": f[3] if (f as Array).size() > 3 and f[3] is Array else [], "relation": false, "own": own})
	for r: Variant in relations:
		if r is Array and ((r[3] as Array).has(kind[0]) or (r[3] as Array).has("*")):
			out.append({"key": str(r[0]), "label": I18n.t(str(r[1])), "en": plain(str(r[1])), "type": "relation", "options": [], "relation": true, "own": false})
	return out


## Note (SyncEngine.parse_note result) -> {meta: [[key, json text]], profile: [{key, label, text, links: [titles]}]}
## profile rows are only produced for wiki pages (kind given). Relations without a target are left out of the profile,
## fields are always listed (so they can be filled in LegendKeeper).
static func to_rows(n: Dictionary, kind: Array, relations: Array) -> Dictionary:
	var meta: Array = []
	var profile: Array = []
	var extra: Dictionary = n.get("extra", {})
	var keys := profile_keys(kind, relations)
	var in_profile := {}
	for k: Dictionary in keys:
		in_profile[str(k["key"])] = k
	meta.append(["dmc_id", JSON.stringify(str(n.get("id", "")))])
	meta.append(["dmc_type", JSON.stringify(str(n.get("type", "note")))])
	for k: String in ["campaign", "session", "scene"]:
		if not str(n.get(k, "")).is_empty():
			meta.append(["dmc_" + k, JSON.stringify(str(n[k]))])
	if bool(n.get("player_visible", false)):
		meta.append(["dmc_player_visible", "true"])
	for key: String in extra:
		if in_profile.has(key):
			continue
		meta.append([key, JSON.stringify(extra[key])])
	for k: Dictionary in keys:
		var v: Variant = extra.get(str(k["key"]), "")
		if bool(k["relation"]):
			var links := link_titles(v)
			if not links.is_empty():
				profile.append({"key": str(k["key"]), "label": str(k["label"]), "text": "", "links": links})
		else:
			profile.append({"key": str(k["key"]), "label": str(k["label"]), "text": value_text(v, k), "links": []})
	return {"meta": meta, "profile": profile}


## Rows of the two properties -> the frontmatter parts {extra, base (dmc_* keys of SyncEngine), profile_keys_seen}.
## meta_rows: [[key, text]]; profile_rows: [{key (row label), text, content (Run[] or null)}]; names: resourceId -> title.
static func from_rows(meta_rows: Array, profile_rows: Array, kind: Array, relations: Array, names: Dictionary = {}) -> Dictionary:
	var base := {}
	var extra := {}
	for r: Variant in meta_rows:
		if not (r is Array) or (r as Array).size() < 2:
			continue
		var key := str(r[0]).strip_edges()
		if key.is_empty() or OWN_KEYS.has(key):
			continue
		var parsed: Variant = JSON.parse_string(str(r[1]))
		var value: Variant = parsed if parsed != null or str(r[1]).strip_edges() == "null" else str(r[1])
		if BASE_KEYS.has(key):
			base[key] = value
		else:
			extra[key] = value
	var keys := profile_keys(kind, relations)
	for row: Variant in profile_rows:
		if not (row is Dictionary):
			continue
		var k := match_key(str(row.get("key", "")), keys)
		if k.is_empty():
			continue                                     # a row the user added in LegendKeeper: stays there, not ours
		var key := str(k["key"])
		if bool(k["relation"]):
			var links := links_from_row(row, names)
			if links.is_empty():
				extra.erase(key)
			else:
				extra[key] = links
		else:
			var text := row_text(row, names).strip_edges()
			var v: Variant = text_value(text, k)
			if str(v).is_empty():
				extra.erase(key)
			else:
				extra[key] = v
	return {"base": base, "extra": extra}


## The profile key a row label stands for ({} = none): translated label, English label or the key itself.
static func match_key(label: String, keys: Array) -> Dictionary:
	var l := label.strip_edges().to_lower()
	if l.is_empty():
		return {}
	for k: Dictionary in keys:
		if str(k["label"]).to_lower() == l or str(k["en"]).to_lower() == l or str(k["key"]).to_lower() == l:
			return k
	return {}


## Text shown for a field value (a choice as its label).
static func value_text(v: Variant, k: Dictionary) -> String:
	if v == null:
		return ""
	var s := str(v)
	if str(k.get("type", "")) == "choice":
		for o: Variant in k.get("options", []):
			if o is Array and (o as Array).size() >= 2 and str(o[0]) == s:
				return shown(str(o[1]), bool(k.get("own", false)))
	return s


## Field value of a text from LegendKeeper: a choice label back to its value, numbers as numbers.
static func text_value(text: String, k: Dictionary) -> Variant:
	var t := text.strip_edges()
	match str(k.get("type", "")):
		"choice":
			for o: Variant in k.get("options", []):
				if not (o is Array) or (o as Array).size() < 2:
					continue
				var lab := str(o[1])
				if t.to_lower() in [shown(lab, bool(k.get("own", false))).to_lower(), plain(lab).to_lower(), str(o[0]).to_lower()]:
					return str(o[0])
			return t
		"number":
			# as the page editor reads numbers ("12.000" is 12000, not 12.0); more than a number stays text for the
			# post-sync upgrade (WikiMigrate.upgrade_page: the number, the rest as the note)
			return WikiMigrate.number_value(t)
	return t


## Titles of the wiki links of a relation value (["[[A]]", "[[B]]"] or "[[A]], [[B]]").
static func link_titles(v: Variant) -> Array:
	var out: Array = []
	var items: Array = v if v is Array else [v]
	var re := RegEx.create_from_string("\\[\\[([^\\]|]+)(?:\\|[^\\]]*)?\\]\\]")
	for it: Variant in items:
		var s := str(it).strip_edges() if it != null else ""
		if s.is_empty():
			continue
		var found := false
		for m in re.search_all(s):
			found = true
			var t := m.get_string(1).strip_edges()
			if not t.is_empty() and not out.has(t):
				out.append(t)
		if not found and not out.has(s):
			out.append(s)
	return out


## Plain text of a row (content runs with mentions as their names, or the text field).
static func row_text(row: Dictionary, names: Dictionary = {}) -> String:
	var content: Variant = row.get("content")
	if content is Array and not (content as Array).is_empty():
		var out := ""
		for run: Variant in content:
			if not (run is Dictionary):
				continue
			if run.get("mention") is Dictionary:
				out += mention_name(run["mention"], names)
			elif run.get("break", false):
				out += " "
			else:
				out += str(run.get("text", ""))
		return out
	return str(row.get("text", "")) if row.get("text") != null else ""


static func mention_name(m: Dictionary, names: Dictionary) -> String:
	for v: Variant in [m.get("name"), names.get(str(m.get("resourceId", ""))), m.get("text")]:
		if v != null and not str(v).strip_edges().is_empty():
			return str(v).strip_edges()
	return ""


## Wiki links of a relation row: its mentions, plus "[[Name]]" or comma-separated names typed as text.
static func links_from_row(row: Dictionary, names: Dictionary = {}) -> Array:
	var titles: Array = []
	var text := ""
	var content: Variant = row.get("content")
	if content is Array and not (content as Array).is_empty():
		for run: Variant in content:
			if not (run is Dictionary):
				continue
			if run.get("mention") is Dictionary:
				var n := mention_name(run["mention"], names)
				if not n.is_empty() and not titles.has(n):
					titles.append(n)
				text += ","
			else:
				text += str(run.get("text", ""))
	else:
		text = str(row.get("text", "")) if row.get("text") != null else ""
	for t in link_titles(text):
		for part: String in str(t).split(","):
			var p := part.strip_edges()
			if not p.is_empty() and not titles.has(p):
				titles.append(p)
	var out: Array = []
	for t: String in titles:
		out.append("[[%s]]" % t)
	return out


## Content runs of a relation row: one mention per known page, unknown titles as "[[Title]]" text, ", " between.
## ids: lower-case title -> resourceId.
static func link_runs(titles: Array, ids: Dictionary) -> Array:
	var runs: Array = []
	for i in titles.size():
		var t := str(titles[i])
		if i > 0:
			runs.append({"text": ", "})
		var rid := str(ids.get(t.to_lower(), ""))
		if rid.is_empty():
			runs.append({"text": "[[%s]]" % t})
		else:
			runs.append({"mention": {"resourceId": rid, "text": t}})
	return runs
