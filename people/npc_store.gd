class_name NpcStore
extends RefCounted
## Non-player characters as real entities (gengap, wave 8). Static data layer, headless-safe.
##
## File: <workspace>/people/npcs/<id>.json — one document per NPC (see blank()).
## Since December 2026 an NPC is a wiki page of its world (page_id; WikiNpc): name, fields, place, faction, texts, secret
## and tags live on the page, the file keeps only OWN. get_npc() / list() give the whole document as before, save()
## writes both. The world: that of the NPC's first campaign, else the world "General" (Wiki.general_world()).
## Signals: NpcStore.bus().changed(id)  ("" = many / reload)
##
## Sources of NPCs: the wiki (a new NPC page), "Save as NPC" in the Generators (from_result), and the
## one-click conversion of wave-7 NPC notes (convert_note / convert_notes). A converted note is kept and linked
## (npc.note_ids, note frontmatter `dmc_npc: <id>`), so nothing the GM wrote is lost.

const DIR := "npcs"
## What the NPC file keeps when the NPC has a page (name: only so a lost page can be made again).
const OWN := ["id", "name", "portrait_asset", "token_asset", "token_crop", "statblock", "actions", "note_ids", "source", "campaign_ids", "created", "updated", "page_id", "package"]
const ATTITUDES: Array[String] = ["", "friendly", "neutral", "hostile"]
## English source labels (translate at display).
const ATTITUDE_LABELS := {"": "Unknown##attitude", "friendly": "Friendly##attitude", "neutral": "Neutral##attitude", "hostile": "Hostile##attitude"}
const STATUSES: Array[String] = ["alive", "missing", "dead"]
const STATUS_LABELS := {"alive": "Alive##npc", "missing": "Missing##npc", "dead": "Dead##npc"}
## Text fields in display order: [key, English source label].
const TEXT_FIELDS := [
	["appearance", "Appearance##npc"], ["personality", "Personality"], ["voice", "Voice & mannerism"], ["quirk", "Quirk"],
	["motivation", "Motivation"], ["secret", "Secret"],
]
## Labels recognised when converting a note ("**Label:** text" or "Label: text" lines), English and German,
## lower case. Generated NPC notes (wave 7) use exactly the GenEngine field labels in either language.
const NOTE_LABELS := {
	"name": "name",
	"species": "species", "spezies": "species", "volk": "species", "race": "species", "rasse": "species", "ancestry": "species",  # i18n-ok
	"occupation": "occupation", "beruf": "occupation", "role": "occupation", "rolle": "occupation", "job": "occupation",  # i18n-ok
	"profession": "occupation", "tätigkeit": "occupation",  # i18n-ok
	"location": "location", "ort": "location", "wohnort": "location", "home": "location", "place": "location",  # i18n-ok
	"faction": "faction", "fraktion": "faction", "affiliation": "faction", "zugehörigkeit": "faction",  # i18n-ok
	"organisation": "faction", "organization": "faction",
	"appearance": "appearance", "aussehen": "appearance", "erscheinung": "appearance", "looks": "appearance",  # i18n-ok
	"personality": "personality", "persönlichkeit": "personality", "wesen": "personality",  # i18n-ok
	"voice & mannerism": "voice", "stimme & eigenart": "voice", "voice": "voice", "stimme": "voice", "mannerism": "voice",  # i18n-ok
	"quirk": "quirk", "marotte": "quirk", "eigenheit": "quirk",  # i18n-ok
	"motivation": "motivation", "will": "motivation", "wants": "motivation", "goal": "motivation", "ziel": "motivation",  # i18n-ok
	"secret": "secret", "geheimnis": "secret",  # i18n-ok
	"attitude": "attitude", "haltung": "attitude",  # i18n-ok
	# gengap-fix (wave 8): the labels of an NPC's own note (to_markdown / create_note), so converting that note
	# back keeps gender, age, occupation and the stat block
	"gender": "gender", "geschlecht": "gender", "sex": "gender",  # i18n-ok
	"age": "age", "alter": "age",  # i18n-ok
	"occupation / role": "occupation", "beruf / rolle": "occupation", "occupation/role": "occupation",  # i18n-ok
	"beruf/rolle": "occupation",  # i18n-ok
	"stat block": "statblock", "statblock": "statblock",  # i18n-ok
}


class Bus extends RefCounted:
	signal changed(id: String)


static var _bus: Bus
static var _cache: Dictionary = {}      # id -> doc
static var _files: Dictionary = {}      # id -> Array of file names carrying that id (gengap-fix)
static var _loaded_dir := ""
static var _writing := false            # saving a page: the note signal that this causes is ours


static func bus() -> Bus:
	if _bus == null:
		_bus = Bus.new()
	return _bus

# ================================================================ model

## A new NPC document (not saved).
static func blank(name: String = "") -> Dictionary:
	return {
		"id": Store.new_id(), "name": name if not name.strip_edges().is_empty() else I18n.t("New NPC"),
		"portrait_asset": "",                  # library image id
		"token_asset": "",                     # token picture (library id); "" = a round crop of the portrait (TokenArt)
		"token_crop": {},                      # {x, y, zoom} of that crop; {} = TokenArt.DEFAULT_CROP
		"species": "", "gender": "", "age": "",
		"occupation": "",                      # occupation / role
		"location": "", "faction": "",         # where to find them · affiliation
		"attitude": "",                        # "" unknown | friendly | neutral | hostile (towards the party)
		"status": "alive",                     # alive | missing | dead
		"appearance": "", "personality": "", "voice": "", "quirk": "", "motivation": "", "secret": "",
		"notes": "",                           # Markdown
		"statblock": {"ref": "", "name": ""},  # EnemyDB ref "lib:<id>" | "cmp:<id>" (enemies/compendium)
		"tags": [],
		"campaign_ids": [],                    # [] = not assigned to a campaign
		"note_ids": [],                        # linked notes (Notes ids)
		"actions": [],                         # what the NPC does in a conversation (links/npc_actions.gd)
		"source": {},                          # {kind: "gen", seed, lang} | {kind: "note", note_id}
		"page_id": "",                         # its wiki page (see the head of this file)
		"package": {},                         # wiki stage 6: {id, entry, title, version} of the package it came from
		"created": Store.now_iso(), "updated": Store.now_iso(),
	}


static func normalize(doc: Dictionary) -> Dictionary:
	Model.fill(doc, blank(str(doc.get("name", ""))))
	for k: String in ["tags", "campaign_ids", "note_ids", "actions"]:
		if not (doc[k] is Array):
			doc[k] = []
	if not (doc["statblock"] is Dictionary):
		doc["statblock"] = {"ref": "", "name": ""}
	if not (doc["source"] is Dictionary):
		doc["source"] = {}
	if not (doc["token_crop"] is Dictionary):
		doc["token_crop"] = {}
	if not str(doc["status"]) in STATUSES:
		doc["status"] = "alive"
	if not str(doc["attitude"]) in ATTITUDES:
		doc["attitude"] = ""
	return doc

# ================================================================ storage

static func dir_path() -> String:
	return App.ws("people", DIR)


static func _ensure() -> void:
	var d := dir_path()
	if d == _loaded_dir:
		return
	_loaded_dir = d
	_cache.clear()
	_files.clear()
	# gengap-fix (wave 8): cloud folders (iCloud, Dropbox, Syncthing …) leave conflict copies such as
	# "<id> 2.json" with the same id. Every file of an id is remembered (delete() trashes all of them, so a
	# deleted NPC does not come back); the canonical "<id>.json" wins over a copy.
	for f in Store.list_files(d, "json"):
		var doc: Variant = Store.read_json(d.path_join(f))
		if not (doc is Dictionary) or str((doc as Dictionary).get("id", "")).is_empty():
			continue
		var id := str(doc["id"])
		if not _files.has(id):
			_files[id] = []
		(_files[id] as Array).append(f)
		if not _cache.has(id) or f == id + ".json":
			_cache[id] = _with_page(normalize(doc))
	var notes := _notes()
	if notes != null and not notes.is_connected("changed", _on_note):
		notes.connect("changed", _on_note)


## The values of the NPC's page in the document (page gone: the document as it is, page_id "").
static func _with_page(doc: Dictionary) -> Dictionary:
	var pid := str(doc.get("page_id", ""))
	if pid.is_empty() or _notes() == null:
		return doc
	var n: Dictionary = _notes().call("get_note", pid)
	if n.is_empty():
		if not bool(_notes().call("has_note", pid)):       # there, but cannot be read now: it stays the NPC's page
			doc["page_id"] = ""
		return doc
	if n.has("blank"):                        # an empty file says nothing about the NPC
		return doc
	doc.merge(WikiNpc.read(n), true)
	return doc


## A page was edited outside (notes view, page view, Obsidian …): its NPC follows. "" = the notes were read again (sync,
## external edits): every NPC follows its page.
static func _on_note(note_id: String) -> void:
	if _writing or dir_path() != _loaded_dir:
		return
	if note_id.is_empty():
		var hit := PackedStringArray()
		for id: String in _cache:
			var doc: Dictionary = _cache[id]
			var pid := str(doc.get("page_id", ""))
			var n: Dictionary = _notes().call("get_note", pid) if not pid.is_empty() else {}
			if n.is_empty() or n.has("blank"):
				continue
			var now := WikiNpc.read(n)
			if now.keys().any(func(k: String) -> bool: return doc.get(k) != now[k]):
				doc.merge(now, true)
				hit.append(id)
		if not hit.is_empty():
			bus().changed.emit(hit[0] if hit.size() == 1 else "")
		return
	for id: String in _cache:
		if str((_cache[id] as Dictionary).get("page_id", "")) == note_id:
			var n: Dictionary = _notes().call("get_note", note_id)
			if not n.is_empty() and not n.has("blank"):
				(_cache[id] as Dictionary).merge(WikiNpc.read(n), true)
				bus().changed.emit(id)
			return


## The world for the page of a new NPC: doc.world_id (create() takes it, it is not stored), else that of its first
## campaign, else "General".
static func world_for(doc: Dictionary) -> String:
	if not Wiki.get_world(str(doc.get("world_id", ""))).is_empty():
		return str(doc["world_id"])
	for cid: Variant in live_campaign_ids(doc):
		var w := Wiki.world_of(str(cid))
		if not w.is_empty():
			return str(w["id"])
	return str(Wiki.general_world().get("id", ""))


## The page of the NPC, made when it has none (an NPC page of its world that names this NPC is taken again, else one of
## the same title that no NPC has).
static func _page_for(doc: Dictionary) -> Dictionary:
	var notes := _notes()
	if notes == null:
		return {}
	var pid := str(doc.get("page_id", ""))
	if not pid.is_empty():
		var n: Dictionary = notes.call("get_note", pid)
		if not n.is_empty() or bool(notes.call("has_note", pid)):
			return n                         # {}: it cannot be read now, no second page for it
	var wid := world_for(doc)
	if wid.is_empty():
		return {}
	var free := ""                           # an NPC page of the same title that belongs to no NPC yet (made in the wiki)
	for e: Dictionary in Wiki.pages(wid, "npc") + Wiki.pages(wid, "enemy"):
		var owner := str((e.get("extra", {}) as Dictionary).get("dmc_npc", ""))
		if owner == str(doc["id"]):
			return notes.call("get_note", str(e["id"]))
		if owner.is_empty() and free.is_empty() and str(e["title"]).strip_edges().to_lower() == str(doc.get("name", "")).strip_edges().to_lower():
			free = str(e["id"])
	if not free.is_empty():
		return notes.call("get_note", free)
	return Wiki.create_page(wid, "npc", str(doc.get("name", "")))


## The id of the NPC's wiki page, made when it has none or it was deleted ("" = no such NPC, or no world for it).
## Old links to an NPC open this page (Views.resolve "people" {npc_id}, the wiki's {npc_id}).
static func ensure_page(id: String) -> String:
	var doc := get_npc(id)
	if doc.is_empty():
		return ""
	var pid := str(doc.get("page_id", ""))
	var notes := _notes()
	if notes != null and not pid.is_empty() and bool(notes.call("has_note", pid)):
		return pid
	return str(save(doc).get("page_id", ""))


## Re-read every NPC file (after sync / external edits / a workspace switch).
static func reload() -> void:
	_loaded_dir = ""
	_ensure()
	bus().changed.emit("")


## All NPCs sorted by name (copies are not made: treat as read-only, change via save()).
static func list() -> Array[Dictionary]:
	_ensure()
	var out: Array[Dictionary] = []
	for d: Dictionary in _cache.values():
		out.append(d)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


static func count() -> int:
	_ensure()
	return _cache.size()


## The NPC ({} if unknown). A deep copy: edit it and save().
static func get_npc(id: String) -> Dictionary:
	_ensure()
	return (_cache[id] as Dictionary).duplicate(true) if _cache.has(id) else {}


## Values that are still the ones of the store are not written to the page: what changed there meanwhile stays.
static func save(doc: Dictionary) -> Dictionary:
	_ensure()
	normalize(doc)
	doc["updated"] = Store.now_iso()
	var file := doc
	var page := _page_for(doc)
	if page.has("blank") and _no_page_values(doc):
		page = {}                                # the texts are neither in the file nor here: it is left as it is
		file = {}
		for k: String in OWN:
			file[k] = doc[k]
	if not page.is_empty():
		var was: Dictionary = _cache.get(str(doc["id"]), {})
		if str(was.get("page_id", "")) == str(page["id"]) and not page.has("blank"):
			was = normalize(was.duplicate(true))
			var now := WikiNpc.read(page)
			for k: String in now:
				if doc[k] == was[k]:
					doc[k] = now[k]
		_writing = true
		WikiNpc.write(page, doc)
		page["extra"]["dmc_npc"] = str(doc["id"])
		_notes().call("save_note", page)
		_writing = false
		doc["page_id"] = str(page["id"])
		doc["name"] = str(page["title"])
		file = {}
		for k: String in OWN:
			file[k] = doc[k]
	Store.write_json(dir_path().path_join(str(doc["id"]) + ".json"), file)
	_cache[str(doc["id"])] = doc.duplicate(true)
	if not _files.has(str(doc["id"])):
		_files[str(doc["id"])] = []
	if not (_files[str(doc["id"])] as Array).has(str(doc["id"]) + ".json"):
		(_files[str(doc["id"])] as Array).append(str(doc["id"]) + ".json")
	bus().changed.emit(str(doc["id"]))
	return doc


## The document has nothing but the name of what its page keeps (it was loaded while the page file was empty).
static func _no_page_values(doc: Dictionary) -> bool:
	var none := WikiNpc.read({})
	return none.keys().all(func(k: String) -> bool: return k == "name" or doc.get(k) == none[k])


## New saved NPC. fields: any blank() keys.
static func create(name: String, fields: Dictionary = {}) -> Dictionary:
	var doc := blank(name)
	for k: String in fields:
		if (doc.has(k) or k == "world_id") and k != "id":
			doc[k] = fields[k]
	return save(doc)


## Moves the NPC file to the workspace trash. Linked notes stay (their dmc_npc link is removed).
static func delete(id: String) -> void:
	_ensure()
	if not _cache.has(id):
		return
	var doc: Dictionary = _cache[id]
	for nid: Variant in doc.get("note_ids", []):
		if _note_link(str(nid)) == id:
			_set_note_link(str(nid), "")
	if not str(doc.get("page_id", "")).is_empty() and _notes() != null:
		_writing = true
		_notes().call("delete_note", str(doc["page_id"]))   # the page goes to the trash with its NPC
		_writing = false
	_cache.erase(id)
	var files: Array = _files.get(id, [id + ".json"])
	_files.erase(id)
	for f in files:
		Store.trash(dir_path().path_join(f))
	# a conflict copy that appeared after loading (sync running in the background) goes too
	for f in Store.list_files(dir_path(), "json"):
		if f.begins_with(id) and f != id + ".json":
			var copy: Variant = Store.read_json(dir_path().path_join(f))
			if copy is Dictionary and str((copy as Dictionary).get("id", "")) == id:
				Store.trash(dir_path().path_join(f))
	bus().changed.emit(id)


static func duplicate_npc(id: String) -> Dictionary:
	var src := get_npc(id)
	if src.is_empty():
		return {}
	src["id"] = Store.new_id()
	src["name"] = I18n.t("%s (copy)") % str(src["name"])
	src["note_ids"] = []
	src["page_id"] = ""
	src["created"] = Store.now_iso()
	return save(src)

# ================================================================ queries

## filter: text (name + every text field + tags), campaign_id ("" any, "-" none), faction, location, tag,
## status, attitude ("" any each).
static func filter(npcs: Array, f: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var words := str(f.get("text", "")).strip_edges().to_lower().split(" ", false)
	var cid := str(f.get("campaign_id", ""))
	for d: Dictionary in npcs:
		# gengap-fix (wave 8): ids of deleted campaigns count as "no campaign"
		if cid == "-" and not live_campaign_ids(d).is_empty():
			continue
		if not cid.is_empty() and cid != "-" and not (d.get("campaign_ids", []) as Array).has(cid):
			continue
		var ok := true
		for k: String in ["faction", "location", "status", "attitude"]:
			var want := str(f.get(k, ""))
			if f.has(k) and not want.is_empty() and str(d.get(k, "")).strip_edges().to_lower() != want.to_lower():
				ok = false
		var tag := str(f.get("tag", ""))
		if not tag.is_empty() and not _has_tag(d, tag):
			ok = false
		if ok and not words.is_empty():
			var hay := search_text(d)
			for w in words:
				if not hay.contains(w):
					ok = false
					break
		if ok:
			out.append(d)
	return out


## The NPC's campaign ids whose campaign still exists (a deleted campaign leaves its id in campaign_ids; the
## id is kept in the file so a restored campaign gets its NPCs back, but it no longer counts).
static func live_campaign_ids(d: Dictionary) -> Array:
	var out: Array = []
	var camps := GenEngine._autoload("Campaigns")
	for c: Variant in d.get("campaign_ids", []):
		if camps == null or not (camps.call("get_campaign", str(c)) as Dictionary).is_empty():
			out.append(str(c))
	return out


static func _has_tag(d: Dictionary, tag: String) -> bool:
	for t: Variant in d.get("tags", []):
		if str(t).to_lower() == tag.to_lower():
			return true
	return false


## Lower-case text searched by filter().
static func search_text(d: Dictionary) -> String:
	var parts: PackedStringArray = []
	for k: String in ["name", "species", "occupation", "location", "faction", "appearance", "personality", "voice", "quirk",
			"motivation", "secret", "notes"]:
		parts.append(str(d.get(k, "")))
	for t: Variant in d.get("tags", []):
		parts.append(str(t))
	parts.append(str((d.get("statblock", {}) as Dictionary).get("name", "")) if d.get("statblock") is Dictionary else "")
	return " ".join(parts).to_lower()


## Distinct non-empty values of a text field (faction, location …) or of the tags ("tags"), sorted.
static func values_of(key: String) -> PackedStringArray:
	_ensure()
	var seen := {}
	var out := PackedStringArray()
	for d: Dictionary in _cache.values():
		var vals: Array = d.get("tags", []) if key == "tags" else [d.get(key, "")]
		for v: Variant in vals:
			var s := str(v).strip_edges()
			if not s.is_empty() and not seen.has(s.to_lower()):
				seen[s.to_lower()] = true
				out.append(s)
	out.sort()
	return out


## NPCs of a campaign.
static func of_campaign(campaign_id: String) -> Array[Dictionary]:
	return filter(list(), {"campaign_id": campaign_id})


## NPCs linked to a note.
static func for_note(note_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for d in list():
		if (d.get("note_ids", []) as Array).has(note_id):
			out.append(d)
	return out


## One line for lists: "Dwarf · Smith · Ironford".
static func summary(d: Dictionary) -> String:
	var parts: PackedStringArray = []
	for k: String in ["species", "occupation", "location"]:
		var s := str(d.get(k, "")).strip_edges()
		if not s.is_empty():
			parts.append(s)
	return " · ".join(parts)


static func attitude_label(a: String) -> String:
	return I18n.t(str(ATTITUDE_LABELS.get(a, ATTITUDE_LABELS[""])))


static func status_label(s: String) -> String:
	return I18n.t(str(STATUS_LABELS.get(s, STATUS_LABELS["alive"])))

# ================================================================ generators

## NPC document from a GenEngine "npc" result (not saved). Text stays in the result's language.
static func from_result(result: Dictionary) -> Dictionary:
	var doc := blank(GenEngine.field_text(result, "name"))
	var sp := GenEngine.get_field(result, "species")
	var who: Dictionary = sp.get("data", {}) if sp.get("data") is Dictionary else {}
	if not who.is_empty():
		doc["species"] = str(who.get("species_label", ""))
		var lang := str(result.get("lang", ""))
		doc["gender"] = GenEngine.cap_first(GenEngine.loc(GenEngine.data("npc").get("genders", {}).get(str(who.get("gender", "")), ["", ""]), lang))
		var age: Variant = who.get("age", [])
		if age is Array and (age as Array).size() >= 2:
			doc["age"] = GenEngine.cap_first(GenEngine.loc([age[0], age[1]], lang))
	else:
		doc["species"] = GenEngine.field_text(result, "species")
	doc["occupation"] = GenEngine.field_text(result, "occupation")
	for k: String in ["appearance", "personality", "voice", "quirk", "motivation", "secret"]:
		doc[k] = GenEngine.field_text(result, k)
	doc["tags"] = [GenEngine.generated_tag()]      # gengap-fix (wave 8): in the language active now
	doc["source"] = {"kind": "gen", "seed": int(result.get("seed", 0)), "lang": str(result.get("lang", ""))}
	return doc


## "Save as NPC": creates and saves the NPC (assigned to `campaign_id` unless "").
static func create_from_result(result: Dictionary, campaign_id: String = "") -> Dictionary:
	if GenEngine.note_type(result) != "npc":
		return {}
	var doc: Dictionary
	if str(result["kind"]) == "npc":
		doc = from_result(result)
	else:                                    # an own generator: its rows by their names, what is unknown goes into the notes
		doc = from_note({"title": str(result.get("title", "")), "body": GenEngine.to_markdown(result, false), "tags": [GenEngine.generated_tag()]})
	if not campaign_id.is_empty():
		doc["campaign_ids"] = [campaign_id]
	return save(doc)

# ================================================================ notes

## Notes of type "npc" that are not converted yet (campaign_id "*" = all, "" = general notes).
static func convertible_notes(campaign_id: String = "*") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var notes := _notes()
	if notes == null:
		return out
	var linked := {}
	for d in list():
		for nid: Variant in d.get("note_ids", []):
			linked[str(nid)] = true
	for n: Dictionary in notes.call("list_notes", campaign_id):
		if str(n.get("type", "")) != "npc" or linked.has(str(n.get("id", ""))):
			continue
		var extra: Dictionary = n.get("extra", {}) if n.get("extra") is Dictionary else {}
		if not str(extra.get("dmc_npc", "")).is_empty() and not get_npc(str(extra["dmc_npc"])).is_empty():
			continue
		out.append(n)
	return out


## NPC document parsed from a note (not saved): title → name, "**Label:** text" lines → fields (English or
## German labels, see NOTE_LABELS), everything else → notes; tags, campaign and the link to the note are kept.
static func from_note(note: Dictionary) -> Dictionary:
	var doc := blank(str(note.get("title", "")))
	var rest: PackedStringArray = []
	var field_rx := RegEx.create_from_string("^\\s*(?:\\*\\*|__)?([^*_:\\n]{2,40}?)(?:\\*\\*|__)?\\s*:\\s*(?:\\*\\*|__)?\\s*(.*)$")
	var cur := ""
	for line in _open_callouts(str(note.get("body", "")), field_rx).split("\n"):
		var m := field_rx.search(line)
		var key := ""
		if m != null:
			key = str(NOTE_LABELS.get(m.get_string(1).strip_edges().to_lower(), ""))
		if key == "statblock":
			# a stat block is a link: only taken over when a bestiary / compendium entry has that name,
			# otherwise the line stays in the notes so the name is not lost
			var sb_name := m.get_string(2).strip_edges()
			var ref := _statblock_ref(sb_name)
			if not ref.is_empty() and str((doc["statblock"] as Dictionary).get("ref", "")).is_empty():
				doc["statblock"] = {"ref": ref, "name": sb_name}
				cur = ""
				continue
			key = ""
		if not key.is_empty():
			var val := m.get_string(2).strip_edges()
			if key == "attitude":
				val = _attitude_key(val)
			if key == "name":
				if not val.is_empty():
					doc["name"] = val
				cur = ""
				continue
			doc[key] = val if str(doc.get(key, "")).is_empty() else "%s %s" % [doc[key], val]
			cur = key
			continue
		var t := line.strip_edges()
		if t.is_empty():
			cur = ""
			rest.append(line)
			continue
		if not cur.is_empty() and cur != "attitude" and not t.begins_with("-") and not t.begins_with("#"):
			doc[cur] = "%s %s" % [doc[cur], t]          # wrapped continuation of a field paragraph
			continue
		cur = ""
		rest.append(line)
	# gengap-fix (wave 8): fields taken out of the note leave their blank separator lines behind — collapse
	# every run of blank lines into one
	# (not inside fenced code, which keeps its lines as written)
	var kept: PackedStringArray = []
	var fenced := false
	for line in rest:
		var t2 := line.strip_edges()
		if t2.begins_with("```") or t2.begins_with("~~~"):
			fenced = not fenced
		if not fenced and t2.is_empty() and (kept.is_empty() or kept[kept.size() - 1].strip_edges().is_empty()):
			continue
		kept.append(line)
	doc["notes"] = "\n".join(kept).strip_edges()
	var tags: Array = []
	for t: Variant in note.get("tags", []):
		tags.append(str(t))
	doc["tags"] = tags
	var cid := str(note.get("campaign", ""))
	if not cid.is_empty():
		doc["campaign_ids"] = [cid]
	doc["note_ids"] = [str(note.get("id", ""))]
	doc["source"] = {"kind": "note", "note_id": str(note.get("id", ""))}
	return doc


## "> [!gm]" callouts that hold nothing but known fields ("**Secret:** …", as generators write it) become plain lines.
static func _open_callouts(body: String, field_rx: RegEx) -> String:
	if not body.contains(Wiki.GM_MARK):
		return body
	var out: PackedStringArray = []
	var lines := body.split("\n")
	var i := 0
	while i < lines.size():
		if not lines[i].strip_edges().to_lower().begins_with("> " + Wiki.GM_MARK):
			out.append(lines[i])
			i += 1
			continue
		var end := i + 1
		while end < lines.size() and lines[end].strip_edges().begins_with(">"):
			end += 1
		var inner: PackedStringArray = []
		var known := true
		for l in lines.slice(i + 1, end):
			var t := l.strip_edges().trim_prefix(">").strip_edges()
			if t.is_empty():
				continue
			var m := field_rx.search(t)
			known = known and m != null and NOTE_LABELS.has(m.get_string(1).strip_edges().to_lower())
			inner.append(t)
		out.append_array(inner if known and not inner.is_empty() else lines.slice(i, end))
		i = end
	return "\n".join(out)


static var _sb_index: Variant = null    # lower-case enemy name -> EnemyDB ref, built once per conversion
static var _sb_batch := false


## EnemyDB ref of the bestiary / compendium entry called `name` ("" none). Library creatures win over
## compendium monsters of the same name (records() lists them first).
static func _statblock_ref(name: String) -> String:
	var key := name.strip_edges().to_lower()
	if key.is_empty():
		return ""
	if _sb_index == null:
		var idx := {}
		for r: Dictionary in EnemyDB.records():
			var k := str(r.get("name", "")).strip_edges().to_lower()
			if not k.is_empty() and not idx.has(k):
				idx[k] = str(r.get("ref", ""))
		_sb_index = idx
	return str((_sb_index as Dictionary).get(key, ""))


static func _attitude_key(v: String) -> String:
	var s := v.strip_edges().to_lower()
	if s.begins_with("friend") or s.begins_with("freund"):  # i18n-ok
		return "friendly"
	if s.begins_with("host") or s.begins_with("feind"):  # i18n-ok
		return "hostile"
	if s.begins_with("neut"):
		return "neutral"
	return ""


## Converts one NPC note into an NPC. opts: trash_note (bool, default false: the note stays, linked).
## Returns the saved NPC ({} if the note is unknown).
static func convert_note(note_id: String, opts: Dictionary = {}) -> Dictionary:
	var notes := _notes()
	if notes == null:
		return {}
	var note: Dictionary = notes.call("get_note", note_id)
	if note.is_empty():
		return {}
	if not _sb_batch:
		_sb_index = null               # the bestiary may have changed since the last conversion
	var doc := from_note(note)
	if not _sb_batch:
		_sb_index = null
	if bool(opts.get("trash_note", false)):
		doc["note_ids"] = []
		save(doc)
		notes.call("delete_note", note_id)
		return doc
	save(doc)
	_set_note_link(note_id, str(doc["id"]))
	return doc


## Converts every NPC note that is not converted yet (campaign_id "*" = all). Returns the new NPCs.
static func convert_notes(campaign_id: String = "*", opts: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	_sb_index = null
	_sb_batch = true
	for n in convertible_notes(campaign_id):
		var d := convert_note(str(n["id"]), opts)
		if not d.is_empty():
			out.append(d)
	_sb_batch = false
	_sb_index = null
	return out


## Link / unlink a note (keeps both sides in sync: npc.note_ids and the note's `dmc_npc` frontmatter).
## A note belongs to one NPC: linking it to `npc_id` removes it from the NPC it was linked to before
## (gengap-fix, wave 8), so npc.note_ids and the note's dmc_npc never disagree.
static func link_note(npc_id: String, note_id: String, on: bool = true) -> void:
	var d := get_npc(npc_id)
	if d.is_empty() or note_id.is_empty():
		return
	if on:
		for other in for_note(note_id):
			if str(other["id"]) != npc_id:
				var o := get_npc(str(other["id"]))
				(o["note_ids"] as Array).erase(note_id)
				save(o)
	var ids: Array = d["note_ids"]
	if on and not ids.has(note_id):
		ids.append(note_id)
	elif not on:
		ids.erase(note_id)
	save(d)
	if on or _note_link(note_id) == npc_id:
		_set_note_link(note_id, npc_id if on else "")


## The NPC id in a note's `dmc_npc` frontmatter ("" none).
static func _note_link(note_id: String) -> String:
	var notes := _notes()
	if notes == null or note_id.is_empty() or not bool(notes.call("has_note", note_id)):
		return ""
	var n: Dictionary = notes.call("get_note", note_id)
	var extra: Dictionary = n.get("extra", {}) if n.get("extra") is Dictionary else {}
	return str(extra.get("dmc_npc", ""))


## Creates a note for the NPC (its Markdown) in the NPC's first campaign (or general notes) and links it.
## opts (gengap-fix, wave 8): campaign (overrides the NPC's first campaign), session, scene (a scene note).
static func create_note(npc_id: String, opts: Dictionary = {}) -> Dictionary:
	var d := get_npc(npc_id)
	var notes := _notes()
	if d.is_empty() or notes == null:
		return {}
	var cids := live_campaign_ids(d)
	var cid := str(opts["campaign"]) if opts.has("campaign") else (str(cids[0]) if not cids.is_empty() else "")
	var o := {"type": "npc", "body": to_markdown(d, false), "tags": (d.get("tags", []) as Array).duplicate()}
	for k: String in ["session", "scene", "folder"]:
		if opts.has(k) and not str(opts[k]).is_empty():
			o[k] = str(opts[k])
	var n: Dictionary = notes.call("create_note", cid, str(d["name"]), o)
	if not n.is_empty():
		link_note(npc_id, str(n["id"]), true)
		var fresh: Dictionary = notes.call("get_note", str(n["id"]))
		if not fresh.is_empty():
			n = fresh
	return n


static func _set_note_link(note_id: String, npc_id: String) -> void:
	var notes := _notes()
	if notes == null or note_id.is_empty() or not bool(notes.call("has_note", note_id)):
		return
	var n: Dictionary = notes.call("get_note", note_id)
	var extra: Dictionary = n.get("extra", {}) if n.get("extra") is Dictionary else {}
	if npc_id.is_empty():
		if not extra.has("dmc_npc"):
			return
		extra.erase("dmc_npc")
	else:
		if str(extra.get("dmc_npc", "")) == npc_id:
			return
		extra["dmc_npc"] = npc_id
	n["extra"] = extra
	notes.call("save_note", n)


static func _notes() -> Node:
	return GenEngine._autoload("Notes")

# ================================================================ export

## Markdown of an NPC (labels in the active language).
static func to_markdown(d: Dictionary, with_title: bool = true) -> String:
	var blocks: PackedStringArray = []
	if with_title:
		blocks.append("# " + str(d.get("name", "")))
	var rows := [["species", "Species"], ["gender", "Gender"], ["age", "Age"], ["occupation", "Occupation / role"],
		["location", "Location"], ["faction", "Faction"]]
	for r: Array in rows + TEXT_FIELDS:
		var v := str(d.get(r[0], "")).strip_edges()
		if not v.is_empty():
			blocks.append("**%s:** %s" % [I18n.t(str(r[1])), v])
	var att := str(d.get("attitude", ""))
	if not att.is_empty():
		blocks.append("**%s:** %s" % [I18n.t("Attitude"), attitude_label(att)])
	var sb: Dictionary = d.get("statblock", {}) if d.get("statblock") is Dictionary else {}
	if not str(sb.get("name", "")).is_empty():
		blocks.append("**%s:** %s" % [I18n.t("Stat block"), sb["name"]])
	var notes := str(d.get("notes", "")).strip_edges()
	if not notes.is_empty():
		blocks.append(notes)
	return "\n\n".join(blocks)


## Forget the cache (tests).
static func reset() -> void:
	_cache.clear()
	_files.clear()
	_loaded_dir = ""
	_sb_index = null
