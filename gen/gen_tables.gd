class_name GenTables
extends RefCounted
## Custom roll tables (user content) stored in the workspace + parser + roller.
##
## File: <workspace>/gen/tables/<id>.json
##   {id, name, category, notes, rows: [{weight (int ≥ 1), text}], created, updated}
## Row faces are consecutive: a d8 table with rows of weight 3, 3, 1, 1 covers 1–3, 4–6, 7, 8.
##
## Row text may contain references that are resolved on every roll (max. depth 6, cycles stop, at most
## MAX_REFS references per roll; the tables are read from disk once per roll, see new_context()):
##   [[table:Weather]]        roll on another custom table (by name, case-insensitive, or id)
##   [[2d6]] [[1d4+1]] [[3d6x10]]   inline dice → number
##   [[gen:name]] [[gen:name:elvish]]   a name (optionally of a culture, see GenNames)
##   [[gen:npc]] [[gen:tavern]] [[gen:place]] [[gen:rumour]] [[gen:hook]] [[gen:loot]] [[gen:loot:t2]]
##   [[encounter:Forest by night]]  roll on a random encounter table (enemies/ EncounterTables, Generators → Encounters)
## The same table text imports from Markdown tables ("| d8 | Weather |"), CSV/TSV ("1-3,Clear" or
## "weight,text"), "range | text" lines and plain lists ("- item"); see parse() for the exact rules.
## to_text() gives the editable form.

const MAX_DEPTH := 6
## Reference budget per roll: after this many resolved [[…]] references the rest becomes "…" (a mesh of
## tables that all refer to each other would otherwise grow exponentially).
const MAX_REFS := 200
const REF_RE := "\\[\\[([^\\[\\]]+)\\]\\]"
## First-column header words of imported tables (lower case).
const HEADER_KEYS := ["weight", "gewicht", "w", "#", "roll", "wurf", "face", "faces", "die", "dice", "würfel", "range", "bereich", "nr", "nr.", "no."]  # i18n-ok
## Generic column names: never used as a table name, a row of only these is a header.
const GENERIC_HEADERS := ["text", "result", "results", "entry", "entries", "outcome", "event", "events", "description", "item", "items",
	"name", "value", "effect", "ergebnis", "ergebnisse", "eintrag", "einträge", "ereignis", "ereignisse", "beschreibung", "resultat", "wert",  # i18n-ok
	"effekt", "gegenstand"]


static func tables_dir() -> String:
	return App.ws("gen", "tables")


static func _path(id: String) -> String:
	return tables_dir().path_join(Store.safe_filename(id) + ".json")


static func new_table(name: String) -> Dictionary:
	return {
		"id": Store.new_id(), "name": name, "category": "", "notes": "",
		"rows": [], "created": Store.now_iso(), "updated": Store.now_iso(),
	}


static func _fill(d: Dictionary, fallback_id: String) -> Dictionary:
	var t := new_table(str(d.get("name", fallback_id)))
	for k: String in d:
		t[k] = d[k]
	if str(t.get("id", "")).is_empty():
		t["id"] = fallback_id
	var rows: Array = []
	for r: Variant in t.get("rows", []):
		if r is Dictionary:
			rows.append({"weight": maxi(1, Store.i((r as Dictionary).get("weight", 1), 1)), "text": str((r as Dictionary).get("text", ""))})
	t["rows"] = rows
	return t


## All custom tables, sorted by category, name.
static func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for fn in Store.list_files(tables_dir(), "json"):
		var d: Variant = Store.read_json(tables_dir().path_join(fn))
		if d is Dictionary:
			out.append(_fill(d, fn.get_basename()))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var c := str(a["category"]).naturalnocasecmp_to(str(b["category"]))
		if c != 0:
			return c < 0
		return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


static func get_table(id: String) -> Dictionary:
	if id.is_empty():
		return {}
	var d: Variant = Store.read_json(_path(id))
	return _fill(d, id) if d is Dictionary else {}


## By id or by name (case-insensitive). {} if none.
static func find(name_or_id: String) -> Dictionary:
	var t := get_table(name_or_id)
	if not t.is_empty():
		return t
	var want := name_or_id.strip_edges().to_lower()
	for e in list():
		if str(e["name"]).strip_edges().to_lower() == want:
			return e
	return {}


static func save(t: Dictionary) -> void:
	Store.ensure_dir(tables_dir())
	t["updated"] = Store.now_iso()
	Store.write_json(_path(str(t["id"])), t)


static func create(name: String, rows: Array = []) -> Dictionary:
	var t := new_table(name)
	t["rows"] = rows
	save(t)
	return t


static func delete(id: String) -> void:
	var p := _path(id)
	if FileAccess.file_exists(p):
		Store.trash(p)


static func duplicate_table(id: String) -> Dictionary:
	var src := get_table(id)
	if src.is_empty():
		return {}
	var t := src.duplicate(true)
	t["id"] = Store.new_id()
	t["name"] = I18n.t("%s (copy)") % str(src["name"])
	t["created"] = Store.now_iso()
	save(t)
	return t


## Example table (created in the active language) so the feature is discoverable.
static func create_example() -> Dictionary:
	var rows: Array = []
	for r: Array in [[3, I18n.t("Clear skies, a light breeze")], [2, I18n.t("Overcast, the air smells of rain")],
			[1, I18n.t("Drizzle for [[1d4]] hours")], [1, I18n.t("Thunderstorm; travel is slowed")], [1, I18n.t("Thick fog until noon")]]:
		rows.append({"weight": r[0], "text": r[1]})
	var t := create(I18n.t("Weather"), rows)
	var rows2: Array = []
	for r2: String in [I18n.t("A merchant cart with a broken wheel. The driver, [[gen:name]], asks for help."),
			I18n.t("Weather changes: [[table:Weather]]"), I18n.t("A wandering minstrel offers a rumour: [[gen:rumour]]"),
			I18n.t("Tracks of [[1d6+1]] riders lead off the road."), I18n.t("Nothing happens.")]:
		rows2.append({"weight": 1, "text": r2})
	create(I18n.t("Road events"), rows2)
	return t

# ================================================================ faces

static func die_size(t: Dictionary) -> int:
	var n := 0
	for r: Dictionary in t.get("rows", []):
		n += maxi(1, int(r.get("weight", 1)))
	return n


## Face range per row: Vector2i(from, to).
static func ranges(t: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var at := 1
	for r: Dictionary in t.get("rows", []):
		var w := maxi(1, int(r.get("weight", 1)))
		out.append(Vector2i(at, at + w - 1))
		at += w
	return out


static func range_text(v: Vector2i) -> String:
	return str(v.x) if v.x == v.y else "%d–%d" % [v.x, v.y]


static func row_for_face(t: Dictionary, face: int) -> int:
	var rs := ranges(t)
	for i in rs.size():
		if face >= rs[i].x and face <= rs[i].y:
			return i
	return -1


## Short die label: "d8", "d20", "d100" for standard sizes, else "1–7".
static func die_label(t: Dictionary) -> String:
	var n := die_size(t)
	if n in [2, 3, 4, 6, 8, 10, 12, 20, 100]:
		return "d%d" % n
	return "1–%d" % n if n > 0 else "–"

# ================================================================ text form / import

## Editable text form: one row per line, "from-to | text" (or "face | text").
static func to_text(t: Dictionary) -> String:
	var lines: PackedStringArray = []
	var rs := ranges(t)
	var rows: Array = t.get("rows", [])
	for i in rows.size():
		var v: Vector2i = rs[i]
		var tx := str(rows[i].get("text", "")).replace("\n", " ")
		lines.append(("%d | %s" % [v.x, tx]) if v.x == v.y else ("%d-%d | %s" % [v.x, v.y, tx]))
	return "\n".join(lines)


## Markdown table ("| d8 | Name |" header, one row per range) for notes / other tools. "|" in a row is
## escaped as "\\|" (Obsidian / GFM), parse() reads it back.
static func to_markdown(t: Dictionary) -> String:
	var lines: PackedStringArray = ["| %s | %s |" % [die_label(t), str(t.get("name", "")).replace("|", "\\|")], "|---|---|"]
	var rs := ranges(t)
	var rows: Array = t.get("rows", [])
	for i in rows.size():
		lines.append("| %s | %s |" % [range_text(rs[i]), str(rows[i].get("text", "")).replace("|", "\\|").replace("\n", " ")])
	return "\n".join(lines) + "\n"


## Parse Markdown table / CSV / TSV / "range | text" lines / plain list.
## hint: file extension ("csv", "tsv", "md", …) when known — a ".csv" file is always read as CSV.
## Rules: YAML frontmatter is skipped (its `title:` can name the table); when the text contains a Markdown
## table (a `|---|` separator row) only that table is read, intro text and other paragraphs are ignored;
## CSV is only assumed for .csv files, a CSV header ("weight,text", "d8,Weather", "roll,result") or when
## EVERY line starts with a range/number cell ("1-3,Clear") — plain lines with commas stay single rows;
## the first row is only dropped as a header when it really is one (die / weight / roll keyword, generic
## column names, or the row above a Markdown separator); "# Heading" (hash + space) names the table,
## "#1 suspect" is a row.
## -> {ok, name (from a heading, frontmatter title or a non-generic header cell, may be ""),
##     rows: [{weight, text}], warnings: [translated]}
static func parse(text: String, hint: String = "") -> Dictionary:
	var raw := text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
	var start := 0
	while start < raw.size() and raw[start].strip_edges().is_empty():
		start += 1
	var fm_title := ""
	if start < raw.size() and raw[start].strip_edges() == "---":
		for j in range(start + 1, raw.size()):
			var fl := raw[j].strip_edges()
			if fl == "---" or fl == "...":
				start = j + 1
				break
			if fl.to_lower().begins_with("title:") and fm_title.is_empty():
				fm_title = fl.substr(6).strip_edges().trim_prefix("\"").trim_suffix("\"").trim_prefix("'").trim_suffix("'").strip_edges()
		if start < raw.size() and raw[start].strip_edges() == "---":
			fm_title = ""        # no closing "---": not frontmatter
	var lines: Array[String] = []
	var headings: Array = []          # [line index the heading precedes, text]
	for i in range(start, raw.size()):
		var s := raw[i].strip_edges()
		if s.is_empty():
			continue
		if _rx("^#{1,6}(\\s|$)").search(s) != null:
			headings.append([lines.size(), s.lstrip("#").strip_edges()])
			continue
		if _rx("^([-*_])(\\s*\\1){2,}$").search(s) != null:
			continue                   # thematic break / stray frontmatter fence
		lines.append(s)
	if lines.is_empty():
		return {"ok": false, "name": _first_heading(headings, 0) if not _first_heading(headings, 0).is_empty() else fm_title, "rows": [], "warnings": [I18n.t("The table is empty.")]}
	var mode := "lines"
	var header_given := false        # the first row of `lines` is a header for sure (row above a |---| separator)
	var sep_at := -1
	for i in range(1, lines.size()):
		if _is_md_sep(lines[i]) and lines[i - 1].contains("|"):
			sep_at = i
			break
	var name_at := 0                 # headings before this line index may name the table
	if sep_at > 0:
		mode = "md"
		header_given = true
		var block: Array[String] = [lines[sep_at - 1]]
		for i in range(sep_at + 1, lines.size()):
			if not lines[i].contains("|"):
				break
			if not _is_md_sep(lines[i]):
				block.append(lines[i])
		name_at = sep_at - 1
		lines = block
	elif lines[0].begins_with("|"):
		mode = "md"
		var block2: Array[String] = []
		for l in lines:
			if not l.begins_with("|"):
				break
			if not _is_md_sep(l):
				block2.append(l)
		lines = block2
	elif hint.to_lower() == "tsv" or lines[0].contains("\t"):
		mode = "tsv"
	elif hint.to_lower() == "csv" or _csv_header(lines[0]) or _csv_ranges(lines):
		mode = "csv"
	var name := _first_heading(headings, name_at)
	var rows: Array = []
	var warnings: Array = []
	var entries: Array = []          # [first cell, text]
	var weight_col := false
	for li in lines.size():
		var l: String = lines[li]
		var cells: Array[String] = []
		match mode:
			"md":
				cells = _md_cells(l)
			"tsv":
				for c in l.split("\t"):
					cells.append(c.strip_edges())
			"csv":
				cells = _csv_split(l, ",")
			_:
				# "." ":" ")" separate a face only when no digit follows directly: "5.000 GP", "12:30" and
				# "2.5 gp" are row text, not face 5 / 12 / 2 (a "|" always separates).
				var m := _rx("^(\\d+\\s*(?:[-–—]|to|bis)\\s*\\d+|\\d+)\\s*(?:\\||[:.)](?!\\d))\\s*(.*)$").search(l)
				if m != null:
					cells = [m.get_string(1), m.get_string(2)]
				else:
					var t2 := l
					if t2.begins_with("- ") or t2.begins_with("* ") or t2.begins_with("+ "):
						t2 = t2.substr(2)
					cells = ["", t2.strip_edges()]
		if cells.is_empty():
			continue
		if li == 0 and mode != "lines" and (header_given or _is_header_row(cells)):
			weight_col = cells[0].to_lower() in ["weight", "gewicht", "w"]
			if name.is_empty() and cells.size() >= 2 and not cells[1].is_empty() and not _is_generic(cells[1]):
				name = cells[1]
			continue
		if cells.size() == 1:
			entries.append(["", cells[0]])
		else:
			var rest: Array[String] = []
			for i in range(1, cells.size()):
				if not cells[i].is_empty():
					rest.append(cells[i])
			entries.append([cells[0], " — ".join(rest)])
	if name.is_empty() and not fm_title.is_empty():
		name = fm_title
	# ranges → weights
	var expect := 1
	for e: Array in entries:
		var key: String = str(e[0]).strip_edges()
		var tx: String = str(e[1]).strip_edges()
		var w := 1
		if weight_col and key.is_valid_int():
			w = maxi(1, int(key))
			expect += w
		elif _is_range(key):
			if tx.is_empty():
				continue
			var v := _range(key)
			if v.x != expect and not rows.is_empty():
				warnings.append(I18n.t("Row “%s”: expected to start at %d, found %d.") % [tx.left(30), expect, v.x])
			w = maxi(1, v.y - v.x + 1)
			expect = v.y + 1
		else:
			if not key.is_empty():
				tx = key if tx.is_empty() else key + " — " + tx
			expect += 1
		if tx.is_empty():
			continue
		rows.append({"weight": w, "text": tx})
	return {"ok": not rows.is_empty(), "name": name, "rows": rows, "warnings": warnings}


static var _rx_cache: Dictionary = {}


static func _rx(pattern: String) -> RegEx:
	if not _rx_cache.has(pattern):
		_rx_cache[pattern] = RegEx.create_from_string(pattern)
	return _rx_cache[pattern]


## The last heading above line index `before` ("" if none).
static func _first_heading(headings: Array, before: int) -> String:
	var best := ""
	for h: Array in headings:
		if int(h[0]) <= before:
			best = str(h[1])
	return best


static func _is_md_sep(l: String) -> bool:
	return l.contains("|") and _rx("^\\|?\\s*:?-{2,}:?\\s*(\\|\\s*:?-{2,}:?\\s*)*\\|?$").search(l) != null


## Header keywords of a first column (die sizes, weight, roll …).
static func _is_header_key(h: String) -> bool:
	var l := h.strip_edges().to_lower()
	return _is_die_header(l) or l in HEADER_KEYS


static func _is_generic(h: String) -> bool:
	return h.strip_edges().to_lower() in GENERIC_HEADERS


## A real header row: die / weight / roll keyword first, or every cell a generic column name.
static func _is_header_row(cells: Array[String]) -> bool:
	if cells.is_empty():
		return false
	if _is_header_key(cells[0]):
		return true
	for c in cells:
		if not c.is_empty() and not _is_generic(c) and not _is_header_key(c):
			return false
	return cells.size() >= 2


static func _csv_header(l: String) -> bool:
	var cells := _csv_split(l, ",")
	return cells.size() >= 2 and _is_header_key(cells[0])


## Every line is "range-or-number,text" → CSV.
static func _csv_ranges(lines: Array[String]) -> bool:
	for l in lines:
		var cells := _csv_split(l, ",")
		if cells.size() < 2 or not _is_range(cells[0]):
			return false
	return true


static func _is_die_header(h: String) -> bool:
	return _rx("^(\\d*[dw]\\d+|[dw]%|d100)$").search(h.replace(" ", "")) != null


static func _is_range(s: String) -> bool:
	return _rx("^\\d+(\\s*(?:[-–—]|to|bis)\\s*\\d+)?$").search(s.strip_edges()) != null


## "01-05" → (1, 5); "96-00" / "00" → 100 for the upper end of a d100.
static func _range(s: String) -> Vector2i:
	var parts := _rx("\\d+").search_all(s)
	if parts.is_empty():
		return Vector2i(1, 1)
	var a := int(parts[0].get_string())
	var b := int(parts[parts.size() - 1].get_string())
	if parts[0].get_string() == "00":
		a = 100
	if parts[parts.size() - 1].get_string() == "00":
		b = 100
	if b < a:
		var t := a
		a = b
		b = t
	return Vector2i(a, b)


## Cells of a Markdown table row; "|" inside [[wiki|alias]] links and escaped "\\|" do not split.
static func _md_cells(line: String) -> Array[String]:
	var inner := line.strip_edges().trim_prefix("|")
	if inner.ends_with("|") and not inner.ends_with("\\|"):
		inner = inner.left(inner.length() - 1)
	var out: Array[String] = []
	var cur := ""
	var link := 0
	var i := 0
	while i < inner.length():
		var ch := inner[i]
		if ch == "\\" and i + 1 < inner.length() and inner[i + 1] == "|":
			cur += "|"
			i += 2
			continue
		if ch == "[" and i + 1 < inner.length() and inner[i + 1] == "[":
			link += 1
			cur += "[["
			i += 2
			continue
		if ch == "]" and link > 0 and i + 1 < inner.length() and inner[i + 1] == "]":
			link -= 1
			cur += "]]"
			i += 2
			continue
		if ch == "|" and link == 0:
			out.append(cur.strip_edges())
			cur = ""
		else:
			cur += ch
		i += 1
	out.append(cur.strip_edges())
	return out


static func _csv_split(line: String, sep: String) -> Array[String]:
	var out: Array[String] = []
	var cur := ""
	var q := false
	var i := 0
	while i < line.length():
		var ch := line[i]
		if q:
			if ch == "\"":
				if i + 1 < line.length() and line[i + 1] == "\"":
					cur += "\""
					i += 1
				else:
					q = false
			else:
				cur += ch
		elif ch == "\"":
			q = true
		elif ch == sep:
			out.append(cur.strip_edges())
			cur = ""
		else:
			cur += ch
		i += 1
	out.append(cur.strip_edges())
	return out


## gengap (wave 8): every Markdown table of a text. A text with two or more Markdown tables (header row +
## |---| separator) is cut into one segment per table — each segment runs from the end of the previous
## table to the end of its own, so the heading right above a table names it. Text with at most one
## Markdown table (or CSV / TSV / plain lines) gives exactly [parse(text, hint)].
## -> Array of parse() results (only the ones with rows when there are several tables).
## gengap-fix: tables inside fenced code blocks are examples, not tables (skipped).
static func parse_all(text: String, hint: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if hint.to_lower() in ["csv", "tsv"]:
		out.append(parse(text, hint))
		return out
	var raw := text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
	# gengap-fix (wave 8): example tables inside fenced code (``` / ~~~, common in Obsidian notes) are not
	# tables — their lines are blanked before detecting tables. A text that is NOTHING but a fenced table
	# still imports that table (fallback below).
	var fence := ""
	var had_fence := false
	for k in raw.size():
		var t := raw[k].strip_edges()
		if fence.is_empty() and (t.begins_with("```") or t.begins_with("~~~")):
			fence = t.substr(0, 3)
			had_fence = true
			raw[k] = ""
		elif not fence.is_empty():
			if t.begins_with(fence):
				fence = ""
			raw[k] = ""
	var orig := text
	if had_fence:
		var clean := "\n".join(raw)
		if clean.strip_edges().is_empty():
			out.append(parse(text, hint))
			return out
		text = clean
	var ends: Array[int] = []        # raw line index after the last row of each Markdown table
	var i := 1
	while i < raw.size():
		var s := raw[i].strip_edges()
		if _is_md_sep(s) and raw[i - 1].contains("|") and not _is_md_sep(raw[i - 1].strip_edges()):
			var j := i + 1
			while j < raw.size() and raw[j].strip_edges().contains("|"):
				j += 1
			ends.append(j)
			i = j
			continue
		i += 1
	if ends.size() < 2:
		var one := parse(text, hint)
		if had_fence and not bool(one.get("ok", false)):
			one = parse(orig, hint)        # nothing outside the code: keep the old behaviour
		out.append(one)
		return out
	var from := 0
	for e in ends:
		var seg := "\n".join(raw.slice(from, e))
		var p := parse(seg, "md")
		if bool(p.get("ok", false)):
			out.append(p)
		from = e
	if out.is_empty():
		out.append(parse(text, hint))
	return out


## Import a .md / .csv / .tsv / .txt file. A Markdown file with several tables becomes several tables
## (gengap, wave 8). -> {ok, table (the first), tables: [all created], warnings, error}
static func import_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": I18n.t("File not found.")}
	var parts := parse_all(FileAccess.get_file_as_string(path), path.get_extension())
	var ok_parts: Array[Dictionary] = []
	var warnings: Array = []
	for p in parts:
		warnings.append_array(p.get("warnings", []))
		if bool(p.get("ok", false)):
			ok_parts.append(p)
	if ok_parts.is_empty():
		return {"ok": false, "error": I18n.t("No table rows found in this file."), "warnings": warnings}
	var base := path.get_file().get_basename()
	var created: Array[Dictionary] = []
	var used := {}
	for k in ok_parts.size():
		var p := ok_parts[k]
		var name := str(p["name"]).strip_edges()
		if name.is_empty():
			name = base if ok_parts.size() == 1 else "%s %d" % [base, k + 1]
		if used.has(name.to_lower()):
			name = "%s (%d)" % [name, k + 1]
		used[name.to_lower()] = true
		created.append(create(name, p["rows"]))
	return {"ok": true, "table": created[0], "tables": created, "warnings": warnings}

# ================================================================ rolling

## Roll context for one roll (or one batch of rolls): the custom tables are read from disk ONCE (not per
## [[table:…]] reference) and a reference budget (MAX_REFS) bounds nested expansion.
## Keys: loaded/by_id/by_name (custom tables, lazily loaded), enc_loaded/enc_by_id/enc_by_name (encounter tables,
## lazily loaded for [[encounter:…]]), budget (int), truncated (bool).
static func new_context() -> Dictionary:
	return {"loaded": false, "by_id": {}, "by_name": {}, "budget": MAX_REFS, "truncated": false,
		"enc_loaded": false, "enc_by_id": {}, "enc_by_name": {}}


## Encounter table (enemies/ EncounterTables) by id or case-insensitive name, read from disk once per ctx.
## An id match wins over a name match; among equal names the last one in EncounterTables.list() order wins.
static func _ctx_encounter(ctx: Dictionary, name_or_id: String) -> Dictionary:
	if not bool(ctx.get("enc_loaded", false)):
		var by_id := {}
		var by_name := {}
		if ResourceLoader.exists("res://enemies/encounter_tables.gd"):
			var tables: GDScript = load("res://enemies/encounter_tables.gd")
			for e: Variant in tables.call("list"):
				if e is Dictionary:
					by_id[str((e as Dictionary).get("id", ""))] = e
					by_name[str((e as Dictionary).get("name", "")).to_lower()] = e
		ctx["enc_by_id"] = by_id
		ctx["enc_by_name"] = by_name
		ctx["enc_loaded"] = true
	var by_id2: Dictionary = ctx.get("enc_by_id", {})
	if by_id2.has(name_or_id):
		return by_id2[name_or_id]
	return (ctx.get("enc_by_name", {}) as Dictionary).get(name_or_id.to_lower(), {})


static func _ctx_find(ctx: Dictionary, name_or_id: String) -> Dictionary:
	if not bool(ctx.get("loaded", false)):
		var by_id := {}
		var by_name := {}
		for t in list():
			by_id[str(t["id"])] = t
			var k := str(t["name"]).strip_edges().to_lower()
			if not by_name.has(k):
				by_name[k] = t
		ctx["by_id"] = by_id
		ctx["by_name"] = by_name
		ctx["loaded"] = true
	var key := name_or_id.strip_edges()
	if (ctx["by_id"] as Dictionary).has(key):
		return ctx["by_id"][key]
	return (ctx["by_name"] as Dictionary).get(key.to_lower(), {})


## Roll once. opts: seed (int), face (force a face), ctx (new_context(), shared table cache).
## -> {ok, face, die, row_index, raw, text (references resolved), refs: [{ref, text}], truncated (bool: the
## reference budget ran out, the rest shows "…")}
static func roll(t: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var die := die_size(t)
	if die <= 0:
		return {"ok": false, "face": 0, "die": 0, "row_index": -1, "raw": "", "text": "", "refs": [], "truncated": false}
	var r := RandomNumberGenerator.new()
	r.seed = int(opts["seed"]) if opts.has("seed") else GenEngine.new_seed()
	var face := clampi(Store.i(opts["face"]), 1, die) if opts.has("face") else r.randi_range(1, die)
	var idx := row_for_face(t, face)
	var raw := str(t["rows"][idx].get("text", ""))
	var refs: Array = []
	var visiting := {str(t.get("id", "")): true}
	var ctx: Dictionary = opts.get("ctx", {})
	if ctx.is_empty():
		ctx = new_context()
	ctx["budget"] = MAX_REFS
	ctx["truncated"] = false
	var text := expand(raw, r, 0, visiting, refs, ctx)
	text = _rx("…(\\s*…)+").sub(text, "…", true)     # cycle / budget stops: one ellipsis per run
	return {"ok": true, "face": face, "die": die, "row_index": idx, "raw": raw, "text": text, "refs": refs, "truncated": bool(ctx["truncated"])}


## Resolve [[…]] references in text (see header). refs collects {ref, text} for display.
## ctx: new_context() — pass the same one through a whole roll (table cache + reference budget).
static func expand(text: String, r: RandomNumberGenerator, depth: int = 0, visiting: Dictionary = {}, refs: Array = [], ctx: Dictionary = {}) -> String:
	if ctx.is_empty():
		ctx = new_context()
	var out := ""
	var at := 0
	for m in _rx(REF_RE).search_all(text):
		out += text.substr(at, m.get_start() - at)
		at = m.get_end()
		var ref := m.get_string(1).strip_edges()
		if not _is_ref(ref):
			out += m.get_string(0)        # unknown → keep literally (e.g. an Obsidian [[note link]])
			continue
		if int(ctx.get("budget", MAX_REFS)) <= 0:
			ctx["truncated"] = true
			out += "…"
			continue
		ctx["budget"] = int(ctx.get("budget", MAX_REFS)) - 1
		var val := str(_resolve(ref, r, depth, visiting, refs, ctx))
		out += val
		if refs.size() < MAX_REFS:
			refs.append({"ref": ref, "text": val})
	out += text.substr(at)
	return out


## True for the reference kinds expand() resolves (dice, roll:, table:, gen:, encounter:).
static func _is_ref(ref: String) -> bool:
	var low := ref.to_lower()
	return (GenEngine.valid_dice(ref) and not ref.is_valid_int()) or low.begins_with("roll:") or low.begins_with("table:") \
		or low.begins_with("gen:") or low.begins_with("encounter:") or low.begins_with("list:")


static func _resolve(ref: String, r: RandomNumberGenerator, depth: int, visiting: Dictionary, refs: Array, ctx: Dictionary) -> String:
	var low := ref.to_lower()
	if low.begins_with("roll:"):
		return str(GenEngine.roll_dice(ref.substr(5), r))
	if low.begins_with("table:"):
		if depth >= MAX_DEPTH:
			return "…"
		var t := _ctx_find(ctx, ref.substr(6).strip_edges())
		if t.is_empty():
			return "[%s?]" % ref.substr(6).strip_edges()
		var id := str(t["id"])
		if visiting.has(id):
			return "…"
		visiting[id] = true
		var die := die_size(t)
		var res := ""
		if die > 0:
			var idx := row_for_face(t, r.randi_range(1, die))
			res = expand(str(t["rows"][idx].get("text", "")), r, depth + 1, visiting, refs, ctx)
		visiting.erase(id)
		return res
	if low.begins_with("gen:"):
		return _gen_ref(ref.substr(4).strip_edges(), r)
	if low.begins_with("encounter:"):
		return _encounter_ref(ref.substr(10).strip_edges(), r, ctx)
	if low.begins_with("list:"):
		return GenLists.ref(ref.substr(5), r)
	return str(GenEngine.roll_dice(ref, r))


static func _gen_ref(spec: String, r: RandomNumberGenerator) -> String:
	var parts := spec.split(":")
	var what := parts[0].to_lower()
	var arg := ":".join(parts.slice(1))
	var s := r.randi() & 0x7fffffff
	match what:
		"name":
			var c := arg
			if c.is_empty():
				c = GenNames.any_key(r)
			return GenNames.full(GenNames.key_for(c), "", r)
		"firstname", "given":
			var c2 := arg if not arg.is_empty() else GenNames.any_key(r)
			return GenNames.full(GenNames.key_for(c2), "", r, "", false)
		"place":
			return GenNames.place(r)
		"tavern":
			return GenEngine.tavern_name(r)
		"npc":
			var n := GenEngine.npc({}, s)
			return "%s (%s, %s)" % [GenEngine.field_text(n, "name"), GenEngine.field_text(n, "species"), GenEngine.field_text(n, "occupation")]
		"rumour", "rumor":
			return GenEngine.field_text(GenEngine.rumour({}, s), "rumour")
		"hook":
			return GenEngine.field_text(GenEngine.hook({}, s), "hook")
		"loot", "treasure":
			var tr2 := GenEngine.treasure({"mode": "individual", "tier": arg if arg in GenEngine.TIERS else "t1"}, s)
			return GenEngine.field_text(tr2, "coins")
	return GenKit.ref(spec, r)


static func _encounter_ref(name: String, r: RandomNumberGenerator, ctx: Dictionary = {}) -> String:
	if not ResourceLoader.exists("res://enemies/encounter_tables.gd") or not ResourceLoader.exists("res://enemies/encounter_gen.gd"):
		return "[%s?]" % name
	var gen: GDScript = load("res://enemies/encounter_gen.gd")
	if ctx.is_empty():
		ctx = new_context()
	var t := _ctx_encounter(ctx, name)
	if t.is_empty():
		return "[%s?]" % name
	var res: Dictionary = gen.call("roll_table", t, {"seed": r.randi() & 0x7fffffff})
	return encounter_text(res)


## Text of an EncounterGen.roll_table() result: "2 × Goblin, 1 × Wolf" / row text / "Nothing happens".
static func encounter_text(res: Dictionary) -> String:
	if not bool(res.get("ok", false)):
		return ""
	var parts: Array[String] = []
	for g: Dictionary in res.get("groups", []):
		parts.append("%d × %s" % [int(g.get("count", 1)), str(g.get("name", "?"))])
	var txt := str(res.get("text", "")).strip_edges()
	match str(res.get("kind", "")):
		"nothing":
			return txt if not txt.is_empty() else I18n.t("Nothing happens.")
		"text":
			return txt
	var s := ", ".join(parts)
	if not txt.is_empty():
		s = (s + " — " + txt) if not s.is_empty() else txt
	return s


## Enemies-module encounter tables (read-only here): [{id, name, region}] ([] if the module is missing).
static func encounter_tables() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not ResourceLoader.exists("res://enemies/encounter_tables.gd"):
		return out
	var tables: GDScript = load("res://enemies/encounter_tables.gd")
	for e: Variant in tables.call("list"):
		if e is Dictionary:
			out.append(e)
	return out


## Roll an Enemies encounter table → GenEngine result (kind "table").
static func roll_encounter_result(t: Dictionary, seed_v: int = -1) -> Dictionary:
	if t.is_empty() or not ResourceLoader.exists("res://enemies/encounter_gen.gd"):
		return {}
	if seed_v < 0:
		seed_v = GenEngine.new_seed()
	var gen: GDScript = load("res://enemies/encounter_gen.gd")
	return encounter_table_result(t, gen.call("roll_table", t, {"seed": seed_v}), seed_v)


## What EncounterGen.roll_table() gave for table t, as a result.
static func encounter_table_result(t: Dictionary, res: Dictionary, seed_v: int = 0) -> Dictionary:
	var die := int(res.get("die", 0))
	return {
		"kind": "table", "seed": seed_v, "opts": {"encounter_id": str(t.get("id", ""))}, "lang": GenEngine.lang_of(),
		"title": str(t.get("name", "")), "attribution": "",
		"fields": [
			{"key": "result", "label": "Result", "text": encounter_text(res), "locked": false, "data": {"groups": res.get("groups", [])}},
			{"key": "roll", "label": "Roll##result", "text": "%s: %d" % [("d%d" % die) if die in [4, 6, 8, 10, 12, 20, 100] else "1–%d" % die, int(res.get("roll", 0))], "locked": false, "derived": true},
		],
	}


## Enemies encounter table by id ({} if unknown / module missing).
static func get_encounter_table(id: String) -> Dictionary:
	for t in encounter_tables():
		if str(t.get("id", "")) == id:
			return t
	return {}


## Roll → GenEngine result (kind "table", fields result + roll; reroll() rolls the table again).
## opts: count (1–20 rolls at once; the results become a list), face (force, single roll).
static func roll_result(t: Dictionary, opts: Dictionary = {}, seed_v: int = -1) -> Dictionary:
	if t.is_empty():
		return {}
	if seed_v < 0:
		seed_v = GenEngine.new_seed()
	var count := clampi(int(opts.get("count", 1)), 1, 20)
	var texts: Array = []
	var faces: Array[String] = []
	var raw := ""
	var row_index := -1
	var ctx := new_context()
	var truncated := false
	for i in count:
		var o := {"seed": seed_v if i == 0 else hash("%d|%d" % [seed_v, i]), "ctx": ctx}
		if opts.has("face") and count == 1:
			o["face"] = opts["face"]
		var res := roll(t, o)
		if not res["ok"]:
			return {}
		texts.append(str(res["text"]))
		faces.append(str(res["face"]))
		raw = str(res["raw"])
		row_index = int(res["row_index"])
		truncated = truncated or bool(res.get("truncated", false))
	var result_f := {"key": "result", "label": "Result", "locked": false}
	if count == 1:
		result_f["text"] = texts[0]
		result_f["data"] = {"raw": raw, "row_index": row_index}
	else:
		result_f["text"] = ""
		result_f["items"] = texts
	var out := {
		"kind": "table", "seed": seed_v, "opts": {"table_id": str(t.get("id", "")), "count": count}, "lang": GenEngine.lang_of(),
		"title": str(t.get("name", "")), "attribution": "",
		"fields": [
			result_f,
			{"key": "roll", "label": "Roll##result", "text": "%s: %s" % [die_label(t), ", ".join(faces)], "locked": false, "derived": true},
		],
	}
	if truncated:
		out["warning"] = I18n.t("Stopped after %d nested references: these tables refer to each other too often.") % MAX_REFS
	return out
