class_name JournalSummary
extends RefCounted
## Markdown generation from a session log: end-of-session summary (grouped by JournalKinds.GROUPS),
## full chronological export, "Previously on…" recap and saving the summary as a note.
## Generated text is created in the UI language active at generation time (§6e: generated content).

## Notes folder of saved summaries (folder name on disk — never translated).
const NOTES_FOLDER := "Sessions"
const NOTE_TAG := "session-log"
## Kinds that go into the players' "Previously on…" recap.
const RECAP_GROUPS := ["story", "decision", "npc", "quest", "loot", "place"]
const RECAP_MAX := 12


## End-of-session summary as Markdown: header (date, played time, in-game time span), one section
## per group with "HH:MM · text" bullets (defeated enemies merged into one line), dice statistics,
## and an empty "Notes for next time" section. include_gm=false leaves GM-only entries out.
static func generate(session: Dictionary, journal: Dictionary, include_gm: bool = true) -> String:
	var lines := PackedStringArray()
	var entries := _visible(journal, include_gm)
	lines.append(_meta_line(session, journal, entries))
	var dice := 0
	var defeated: Array = []
	var by_group := {}
	for e: Dictionary in entries:
		var g := JournalKinds.group(str(e["kind"]))
		if g == "dice":
			dice += 1
			continue
		if g == "system":
			continue
		if str(e["kind"]) == "enemy_defeated":
			defeated.append(e)
			continue
		if not by_group.has(g):
			by_group[g] = []
		by_group[g].append(e)
	if not defeated.is_empty():
		if not by_group.has("combat"):
			by_group["combat"] = []
		by_group["combat"].append({"_defeated": defeated})
	var any := false
	for pair: Array in JournalKinds.GROUPS:
		var g: String = pair[0]
		if not by_group.has(g):
			continue
		any = true
		lines.append("")
		lines.append("## " + I18n.t(str(pair[1])))
		for e: Dictionary in by_group[g]:
			if e.has("_defeated"):
				lines.append("- " + _defeated_line(e["_defeated"]))
			else:
				lines.append("- " + _bullet(e, true))
	if not any:
		lines.append("")
		lines.append("_" + I18n.t("Nothing was logged in this session.") + "_")
	var stats := PackedStringArray()
	if dice > 0:
		stats.append((I18n.t("%d dice roll") if dice == 1 else I18n.t("%d dice rolls")) % dice)
	if not defeated.is_empty():
		stats.append((I18n.t("%d enemy defeated") if defeated.size() == 1 else I18n.t("%d enemies defeated")) % defeated.size())
	if not stats.is_empty():
		lines.append("")
		lines.append("_" + " · ".join(stats) + "_")
	lines.append("")
	lines.append("## " + I18n.t("Notes for next time"))
	lines.append("- ")
	return "\n".join(lines) + "\n"


## Complete chronological log (all kinds, dice included) as Markdown, one bullet per entry,
## grouped by real date.
static func log_markdown(session: Dictionary, journal: Dictionary, include_gm: bool = true) -> String:
	var lines := PackedStringArray()
	lines.append("# " + I18n.t("Session log – %s") % _session_label(session))
	lines.append("")
	lines.append(_meta_line(session, journal, _visible(journal, include_gm)))
	var day := ""
	for e: Dictionary in _visible(journal, include_gm):
		var d := str(e["time"]).substr(0, 10)
		if d != day:
			day = d
			lines.append("")
			lines.append("## " + (d if not d.is_empty() else I18n.t("Unknown date")))
			lines.append("")
		var tag := JournalKinds.label(str(e["kind"]))
		var line := "- %s · **%s** · %s" % [JournalStore.clock(e), tag, _md_escape(str(e["text"]))]
		if not str(e.get("game_time", "")).is_empty():
			line += " (%s)" % _md_escape(str(e["game_time"]))
		if bool(e.get("gm_only", false)):
			line += " " + I18n.t("(GM only)")
		lines.append(line)
	if _visible(journal, include_gm).is_empty():
		lines.append("")
		lines.append("_" + I18n.t("Nothing was logged in this session.") + "_")
	return "\n".join(lines) + "\n"


## Short read-aloud recap of a log for the players (no GM-only entries, no dice): the latest
## RECAP_MAX story/decision/NPC/quest/loot/place entries + one line of defeated enemies.
static func recap(journal: Dictionary) -> String:
	var picked: Array = []
	var defeated: Array = []
	for e: Dictionary in _visible(journal, false):
		var g := JournalKinds.group(str(e["kind"]))
		if str(e["kind"]) == "enemy_defeated":
			defeated.append(e)
		elif g in RECAP_GROUPS:
			picked.append(e)
	if picked.size() > RECAP_MAX:
		picked = picked.slice(picked.size() - RECAP_MAX)
	var lines := PackedStringArray()
	for e: Dictionary in picked:
		lines.append("- " + _md_escape(str(e["text"])))
	if not defeated.is_empty():
		lines.append("- " + _defeated_line(defeated))
	return "\n".join(lines)


## "Previously on…" for the session before `session_id` (highest number below it):
## {session: previous session doc, text: markdown, next_time: markdown bullets, source: "recap" |
## "log" | "summary"} or {} when there is no earlier session or nothing to tell. text = the GM's own
## recap (session.summary) or else a recap generated from its log; next_time = the filled
## "Notes for next time" bullets of its summary (the newer of saved note and draft, see
## SessionLog.summary_text).
static func previously_on(campaign_id: String, session_id: String) -> Dictionary:
	var current := Campaigns.get_session(campaign_id, session_id)
	if current.is_empty():
		return {}
	var number := Store.i(current.get("number", 0))
	var prev: Dictionary = {}
	for s: Dictionary in Campaigns.list_sessions(campaign_id):
		if str(s["id"]) == session_id or Store.i(s["number"]) >= number:
			continue
		if prev.is_empty() or Store.i(s["number"]) > Store.i(prev["number"]):
			prev = s
	if prev.is_empty():
		return {}
	var journal: Dictionary = SessionLog.get_log(campaign_id, str(prev["id"]))
	# the newest text first: the saved note when it was edited outside the editor (Notes view, sync —
	# #13), else the draft; the other one only when that has no notes for next time
	var newest := SessionLog.summary_text(campaign_id, str(prev["id"]))
	var next_time := next_time_notes(newest)
	if next_time.is_empty():
		var note := SessionLog.summary_note(campaign_id, str(prev["id"]))
		var other := str(journal.get("summary", "")) if newest != str(journal.get("summary", "")) else str(note.get("body", ""))
		next_time = next_time_notes(other)
	var own := str(prev.get("summary", "")).strip_edges()
	var text := own
	var source := "recap"
	if text.is_empty():
		text = recap(journal)
		source = "log"
	if text.is_empty():
		return {} if next_time.is_empty() else {"session": prev, "text": "", "next_time": next_time, "source": "summary"}
	return {"session": prev, "text": text, "next_time": next_time, "source": source}


## The filled bullets of the "Notes for next time" section of a summary ("" if none). The heading is
## recognised in every app language, so a German summary still works with an English UI (#9).
static func next_time_notes(md: String) -> String:
	var headings := next_time_headings()
	var inside := false
	var out := PackedStringArray()
	for line in md.split("\n"):
		var l := line.strip_edges()
		if l.begins_with("#"):
			inside = l.begins_with("## ") and headings.has(l.substr(3).strip_edges().to_lower())
			continue
		if inside and not l.is_empty() and l != "-" and l != "*":
			out.append(line)
	return "\n".join(out).strip_edges()


static var _headings: Dictionary = {}

## "Notes for next time" in English, the active language and every catalog (journal/i18n_<lang>.gd),
## lower case → true.
static func next_time_headings() -> Dictionary:
	if _headings.is_empty():
		_headings["notes for next time"] = true
		for l: Array in I18n.LANGUAGES:
			var path := "res://journal/i18n_%s.gd" % str(l[1])
			if not ResourceLoader.exists(path):
				continue
			var script: Variant = load(path)
			var data: Variant = (script as GDScript).get_script_constant_map().get("DATA") if script is GDScript else null
			if data is Dictionary and (data as Dictionary).has("Notes for next time"):
				_headings[str(data["Notes for next time"]).strip_edges().to_lower()] = true
	var out := _headings.duplicate()
	out[I18n.t("Notes for next time").strip_edges().to_lower()] = true
	return out


## Create or update the summary note (type "session", folder "Sessions", linked to the session).
## Returns the note ({} on failure).
static func save_note(session: Dictionary, markdown: String, note_id: String = "") -> Dictionary:
	var cid := str(session.get("campaign_id", ""))
	if cid.is_empty():
		return {}
	var title := I18n.t("Summary – %s") % _session_label(session)
	if not note_id.is_empty() and Notes.has_note(note_id):
		var n := Notes.get_note(note_id)
		if not n.is_empty():
			n["body"] = markdown
			Notes.save_note(n)
			return n
	return Notes.create_note(cid, title, {
		"type": "session" if Notes.TYPES.has("session") else "note",
		"session": str(session.get("id", "")), "folder": NOTES_FOLDER,
		"tags": [NOTE_TAG], "body": markdown,
	})


## Default export file name of a session log (slugged, safe on every OS).
static func export_name(session: Dictionary, what: String = "log") -> String:
	return "%s-%s.md" % [Store.slugify(_session_label(session)), what]

# ---------------------------------------------------------------- helpers

static func _visible(journal: Dictionary, include_gm: bool) -> Array:
	var out: Array = []
	for e: Dictionary in journal.get("entries", []):
		if include_gm or not bool(e.get("gm_only", false)):
			out.append(e)
	return out


## "HH:MM · text (in-game time) (GM only)". strip_tag drops the kind's own prefix under its
## heading ("Loot: 40 gp" → "40 gp" in "Loot & treasure").
static func _bullet(e: Dictionary, strip_tag: bool = false) -> String:
	var s := _md_escape(_untagged(e) if strip_tag else str(e["text"]))
	var t := JournalStore.clock(e)
	if not t.is_empty():
		s = t + " · " + s
	if not str(e.get("game_time", "")).is_empty():
		s += " (%s)" % _md_escape(str(e["game_time"]))
	if bool(e.get("gm_only", false)):
		s += " " + I18n.t("(GM only)")
	return s


## Entry text without the suggested prefix of its kind ("Quest: X" → "X", "Met X" → "X").
static func _untagged(e: Dictionary) -> String:
	var text := str(e["text"])
	var kind := str(e["kind"])
	if not JournalKinds.is_known(kind) or kind in ["enemy_defeated", "character_down", "combat_end", "death"]:
		return text
	var tpl := I18n.t(str(JournalKinds.info(kind)["text"]))
	if tpl.count("%s") != 1 or tpl == "%s":
		return text
	var at := tpl.find("%s")
	var pre := tpl.substr(0, at)
	var post := tpl.substr(at + 2)
	if text.begins_with(pre) and text.ends_with(post) and text.length() > pre.length() + post.length():
		return text.substr(pre.length(), text.length() - pre.length() - post.length())
	return text


static func _defeated_line(entries: Array) -> String:
	var counts := {}
	var order: Array = []
	for e: Dictionary in entries:
		var who := _defeated_name(e)
		if not counts.has(who):
			counts[who] = 0
			order.append(who)
		counts[who] += 1
	var parts := PackedStringArray()
	for who: String in order:
		parts.append(who if counts[who] == 1 else "%s ×%d" % [who, counts[who]])
	return I18n.t("Defeated: %s") % _md_escape(", ".join(parts))


## Name of a defeated enemy: the text minus the suggested pattern around it ("Goblin defeated" → "Goblin").
static func _defeated_name(e: Dictionary) -> String:
	var text := str(e["text"])
	var tpl := I18n.t("%s defeated")
	var at := tpl.find("%s")
	if at >= 0:
		var pre := tpl.substr(0, at)
		var post := tpl.substr(at + 2)
		if text.begins_with(pre) and text.ends_with(post) and text.length() > pre.length() + post.length():
			return text.substr(pre.length(), text.length() - pre.length() - post.length())
	return text


static func _meta_line(session: Dictionary, journal: Dictionary, entries: Array) -> String:
	var parts := PackedStringArray()
	var date := str(session.get("date", ""))
	var runs: Array = journal.get("runs", [])
	if date.is_empty() and not runs.is_empty():
		date = str(runs[0].get("start", "")).substr(0, 10)
	if not date.is_empty():
		parts.append("**%s** %s" % [I18n.t("Date:"), date])
	if not runs.is_empty():
		var first := str(runs[0].get("start", "")).substr(11, 5)
		var last := str(runs[-1].get("end", "")).substr(11, 5)
		var mins := JournalStore.played_minutes(journal)
		var span := first + ("–" + last if not last.is_empty() else "")
		parts.append("**%s** %s (%s)" % [I18n.t("Played:"), span, duration(mins)])
	var games := PackedStringArray()
	for e: Dictionary in entries:
		var g := str(e.get("game_time", ""))
		if not g.is_empty() and (games.is_empty() or games[-1] != g):
			games.append(g)
	if not games.is_empty():
		var span_g := games[0] if games.size() == 1 else "%s → %s" % [games[0], games[-1]]
		parts.append("**%s** %s" % [I18n.t("In-game:"), _md_escape(span_g)])
	if parts.is_empty():
		return "_" + _md_escape(_session_label(session)) + "_"
	# one paragraph, no trailing-space hard breaks: they do not survive a Notion round trip (#8)
	return " · ".join(parts)


## "3 h 05 min" / "45 min".
static func duration(minutes: int) -> String:
	if minutes < 60:
		return I18n.t("%d min") % minutes
	return I18n.t("%d h %02d min") % [floori(minutes / 60.0), minutes % 60]


static func _session_label(session: Dictionary) -> String:
	if session.is_empty():
		return I18n.t("Session")
	return CampaignOps.session_label(session)


## User text on one Markdown line (line breaks would break the bullet list).
static func _md_escape(s: String) -> String:
	return s.replace("\r", "").replace("\n", " ").strip_edges()
