class_name GenPaste
extends RefCounted
## Entries for a list out of copied text: cells from Excel or Numbers (tabs), CSV, or a plain list with one entry per line.
## A first row with names says what the columns are (entry, group, frequency, price, German, English); without one the order is
## entry, group, frequency.

const HEADS := {  # i18n-ok (what people call their columns)
	"text": ["entry", "entries", "text", "name", "names", "word", "eintrag", "einträge", "wort"], "group": ["group", "category", "kind", "gruppe", "kategorie", "art"],
	"f": ["frequency", "how often", "often", "weight", "häufigkeit", "wie oft", "gewicht"], "cp": ["price", "cost", "value", "preis", "kosten", "wert"],
	"de": ["german", "deutsch", "de"], "en": ["english", "englisch", "en"]}
const OFTEN := {"rare": 1, "selten": 1, "1": 1, "normal": 2, "2": 2, "": 2, "often": 3, "common": 3, "häufig": 3, "oft": 3, "3": 3}  # i18n-ok
const COIN := {"cp": 1, "km": 1, "sp": 10, "sm": 10, "ep": 50, "em": 50, "gp": 100, "gm": 100, "pp": 1000, "pm": 1000}


## [{text, group, f, cp}] for GenLists.add_entries.
static func parse(text: String, l: Dictionary) -> Array:
	var lines: Array = []
	for raw in text.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
		if not raw.strip_edges().is_empty():
			lines.append(raw)
	if lines.is_empty():
		return []
	var sep := ""
	if lines.any(func(s: String) -> bool: return s.contains("\t")):
		sep = "\t"
	elif lines.filter(func(s: String) -> bool: return s.contains(";")).size() * 2 > lines.size():
		sep = ";"
	elif _heads(GenTables._csv_split(lines[0], ",")).size() > 1:
		sep = ","
	var cols := {"text": 0, "group": 1, "f": 2}
	var from := 0
	var cells: Array = GenTables._csv_split(lines[0], sep) if not sep.is_empty() else [lines[0]]
	var named := _heads(cells)
	if (named.has("text") or named.has("de") or named.has("en")) and named.size() == cells.size():
		cols = named
		from = 1
	var groups := GenLists.group_items(l)
	var out: Array = []
	for i in range(from, lines.size()):
		var c: Array = GenTables._csv_split(lines[i], sep) if not sep.is_empty() else [_bare(lines[i])]
		var at := func(key: String) -> String: return str(c[cols[key]]).strip_edges() if cols.has(key) and int(cols[key]) < c.size() else ""
		var t: Variant = at.call("text")
		if cols.has("de") and cols.has("en"):
			t = [at.call("en"), at.call("de")]
			if str(t[0]).is_empty() or str(t[1]).is_empty():
				t = str(t[0]) + str(t[1])
		elif str(t).is_empty():
			t = str(at.call("de")) + str(at.call("en"))
		if GenEngine.loc(t).is_empty():
			continue
		var e := {"text": t}
		var g := _group(at.call("group"), groups)
		if not g.is_empty():
			e["group"] = g
		elif not groups.is_empty() and str(l["mode"]) != "culture":
			e["group"] = str(groups[0][0])
		var f := int(OFTEN.get(str(at.call("f")).to_lower(), 2))
		if f != 2:
			e["f"] = f
		if str(l["shape"]) == "item":
			e["cp"] = price(at.call("cp")) if cols.has("cp") else 100
		out.append(e)
	return out


static func _heads(cells: Array) -> Dictionary:
	var out := {}
	for i in cells.size():
		for k: String in HEADS:
			if (HEADS[k] as Array).has(str(cells[i]).strip_edges().to_lower()):
				out[k] = i
	return out


## Without a bullet or a number in front.
static func _bare(s: String) -> String:
	var m := GenTables._rx("^\\s*(?:[-*•–]|\\d{1,3}[.)])\\s+(.*)$").search(s)
	return (m.get_string(1) if m != null else s).strip_edges()


static func _group(s: String, groups: Array) -> String:
	if groups.is_empty():
		return s
	for g: Array in groups:
		if s.to_lower() == str(g[0]).to_lower() or s.to_lower() == str(g[1]).to_lower():
			return str(g[0])
	return ""


## "5 GP", "2 sp", "1,50" (gold) in copper.
static func price(s: String) -> int:
	var m := GenTables._rx("([0-9][0-9.,]*)\\s*([A-Za-z]{2})?").search(s)
	if m == null:
		return 100
	return maxi(0, roundi(m.get_string(1).replace(",", ".").to_float() * int(COIN.get(m.get_string(2).to_lower(), 100))))


static func open(owner: Node, id: String) -> void:
	var l := GenLists.get_list(id)
	var said := UI.muted("", true)
	said.custom_minimum_size.y = UI.s(40)
	var found := {"list": []}
	var holder := {}
	var box := UI.text_edit("", I18n.t("Paste here …"), 220)
	box.name = "PasteText"
	box.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var look := func() -> void:
		var list := parse(box.text, l)
		found["list"] = list
		(holder["ok"] as Button).disabled = list.is_empty()
		if list.is_empty():
			said.text = I18n.t("Nothing to take over yet.")
			return
		var some := PackedStringArray()
		for e: Dictionary in list.slice(0, 3):
			var g := GenEntryDialog.group_text(GenLists.group_items(l), str(e.get("group", "")))
			some.append(GenEngine.loc(e["text"]) + (" (%s)" % g if not g.is_empty() else ""))
		said.text = (I18n.t("%d entries: ") % list.size() if list.size() > 1 else I18n.t("1 entry: ")) + ", ".join(some) + (" …" if list.size() > 3 else "")
	box.text_changed.connect(look)
	var d := UI.dialog(owner, I18n.t("Paste into “%s”") % str(l["name"]), UI.vbox([
		UI.muted(I18n.t("One entry per line, or cells copied from Excel, Numbers or a CSV file: entry, group, frequency. A first row with these names may have the columns in any order."), true), box, said], 8), func() -> void:
			var back := GenLists.snapshot()
			var n := GenLists.add_entries(id, found["list"])
			if n == 0:
				App.toast(I18n.t("These entries are in the list already."), "info")
			else:
				App.offer(I18n.t("%d entries added.") % n if n > 1 else I18n.t("1 entry added."), I18n.t("Undo"), GenLists.put_back.bind(back)), I18n.t("Take over"), 560, 420)
	holder["ok"] = d.get_ok_button()
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD) and DisplayServer.clipboard_has() and DisplayServer.clipboard_get().contains("\n"):
		box.text = DisplayServer.clipboard_get()
	look.call()
	box.grab_focus.call_deferred()
