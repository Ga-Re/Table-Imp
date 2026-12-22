class_name WikiSections
extends RefCounted
## Reading and writing the sections and own tabs of a wiki page's Markdown (plan docs/PLAN-wiki-merge.md §3.1).
##
##   Intro text …                         section "body" (without the GM callouts)
##   > [!gm] Only for you                 section "secret" (Wiki.gm_text / with_gm_text)
##   ## Personality                       a section: its heading is the label of a section key (SECTIONS of WikiTplStd or a
##   …                                    field "f:<key>") in ANY language; headings that match nothing stay part of "body"
##   %% dmc:tabs %%                       marker: below it the page's own tabs
##   ## Handout                           an own tab (name = heading); order in frontmatter dmc_tabs
## Per page hidden tabs: frontmatter dmc_hidden_tabs (tab keys of the template or "tab:<own tab name>").
## Checklists are Markdown tasks; wares lists are a Markdown table | Item | Price | Qty |.

const MARKER := "%% dmc:tabs %%"
const TABS_KEY := "dmc_tabs"
const HIDDEN_KEY := "dmc_hidden_tabs"

static var _labels: Dictionary = {}      # lang -> {English source: translation}

# ================================================================ splitting

## {intro: String, sections: [{heading, text}], tabs: [{name, text}]} of a Markdown body.
static func split(body: String) -> Dictionary:
	var above := body
	var below := ""
	var m := _marker_at(body)
	if m >= 0:
		above = body.substr(0, m)
		below = body.substr(m + MARKER.length())
	var parts := _by_heading(above)
	var tabs: Array = []
	for p: Dictionary in _by_heading(below)["sections"]:
		tabs.append({"name": p["heading"], "text": p["text"]})
	return {"intro": parts["intro"], "sections": parts["sections"], "tabs": tabs}


static func join(parts: Dictionary) -> String:
	var out := str(parts.get("intro", "")).strip_edges()
	for s: Dictionary in parts.get("sections", []):
		out += ("\n\n" if not out.is_empty() else "") + "## %s\n\n%s" % [s["heading"], str(s["text"]).strip_edges()]
	var tabs: Array = parts.get("tabs", [])
	if not tabs.is_empty():
		out += ("\n\n" if not out.is_empty() else "") + MARKER
		for t: Dictionary in tabs:
			out += "\n\n## %s\n\n%s" % [t["name"], str(t["text"]).strip_edges()]
	return out.strip_edges() + "\n" if not out.strip_edges().is_empty() else ""


## Index of the marker line outside code fences (-1 = none).
static func _marker_at(body: String) -> int:
	var pos := 0
	var fence := false
	for line in body.split("\n"):
		var t := line.strip_edges()
		if t.begins_with("```") or t.begins_with("~~~"):
			fence = not fence
		elif not fence and t == MARKER:
			return pos + line.find(MARKER)
		pos += line.length() + 1
	return -1


static func _by_heading(md: String) -> Dictionary:
	var intro := PackedStringArray()
	var sections: Array = []
	var cur: Dictionary = {}
	var fence := false
	for line in md.split("\n"):
		var t := line.strip_edges()
		if t.begins_with("```") or t.begins_with("~~~"):
			fence = not fence
		if not fence and line.begins_with("## ") and not line.begins_with("### "):
			if not cur.is_empty():
				sections.append(_close(cur))
			cur = {"heading": line.substr(3).strip_edges(), "lines": []}
			continue
		if cur.is_empty():
			intro.append(line)
		else:
			(cur["lines"] as Array).append(line)
	if not cur.is_empty():
		sections.append(_close(cur))
	return {"intro": "\n".join(intro).strip_edges(), "sections": sections}


static func _close(cur: Dictionary) -> Dictionary:
	return {"heading": cur["heading"], "text": "\n".join(PackedStringArray(cur["lines"])).strip_edges()}

# ================================================================ section keys

## The English labels a section key goes by (SECTIONS label; a field section: the field label).
static func _sources_of(key: String, tpl: Dictionary) -> Array:
	if key.begins_with("f:"):
		var f := WikiTpl.find_field(tpl, key.substr(2))
		return ([str(f["label"])] + (f.get("aka", []) as Array)) if not f.is_empty() else []
	var info := WikiTplStd.section_info(key)
	return [str(info[1])] if not info.is_empty() else []


## Every name the label has: English (without ##context), the current language and every catalog language.
static func _names(source: String) -> Array:
	var out: Array = []
	var plain := source.get_slice("##", 0).strip_edges().to_lower()
	out.append(plain)
	for l: Array in I18n.languages():
		var lang := str(l[1])
		if lang == I18n.DEFAULT:
			continue
		if not _labels.has(lang):
			_labels[lang] = I18n.catalog(lang)
		var tr := str((_labels[lang] as Dictionary).get(source, "")).strip_edges().to_lower()
		if not tr.is_empty() and not out.has(tr):
			out.append(tr)
	var cur := I18n.t(source).strip_edges().to_lower()
	if not out.has(cur):
		out.append(cur)
	return out


## Section keys a template can hold in its text (named SECTIONS kinds "text" + field sections).
static func text_keys(tpl: Dictionary) -> Array:
	var out: Array = ["relations"]
	for f: Dictionary in tpl.get("fields", []):
		if WikiTplStd.SECTION_TYPES.has(str(f["type"])):
			out.append("f:" + str(f["key"]))
	return out


## The section key of a heading for this template ("" = none).
static func key_of(heading: String, tpl: Dictionary) -> String:
	var h := heading.strip_edges().to_lower()
	for k: String in text_keys(tpl):
		for src: String in _sources_of(k, tpl):
			if _names(src).has(h):
				return k
	return ""


static func heading_for(key: String, tpl: Dictionary) -> String:
	var src := _sources_of(key, tpl)
	return I18n.t(str(src[0])) if not src.is_empty() else key


## Forget the cached catalogs (a language package changed).
static func forget() -> void:
	_labels.clear()

# ================================================================ reading and writing sections

## The text of a section of the page body. "body": intro + sections no key matches (GM callouts left out);
## "secret": the GM callout text; "f:<key>": the field's section.
static func get_text(body: String, key: String, tpl: Dictionary) -> String:
	if key == "secret":
		return Wiki.gm_text(body)
	var parts := split(body)
	if key == "body":
		var out := Wiki.strip_gm(str(parts["intro"]))
		for s: Dictionary in parts["sections"]:
			if key_of(str(s["heading"]), tpl).is_empty():
				out += ("\n\n" if not out.is_empty() else "") + "## %s\n\n%s" % [s["heading"], Wiki.strip_gm(str(s["text"]))]
		return out.strip_edges()
	for s: Dictionary in parts["sections"]:
		if key_of(str(s["heading"]), tpl) == key:
			return str(s["text"])
	return ""


## The body with a section set (text "" removes the heading of a field section). "body" keeps the GM callouts and the
## keyed sections; a new field section goes after the last keyed one (before the own tabs).
static func set_text(body: String, key: String, text: String, tpl: Dictionary) -> String:
	var parts := split(body)
	if key == "secret":
		if text.strip_edges().is_empty() or not Wiki.gm_text(body).is_empty():
			return Wiki.with_gm_text(body, text)
		# a new one stands before the first heading: at the end it would belong to the last section or own tab
		parts["intro"] = Wiki.with_gm_text(str(parts["intro"]), text)
		return join(parts)
	var t := text.strip_edges()
	if key == "body":
		var gm := _gm_blocks(str(parts["intro"]))
		var keyed: Array = []
		for s: Dictionary in parts["sections"]:
			var k := key_of(str(s["heading"]), tpl)
			if not k.is_empty():
				keyed.append(s)
			else:
				gm += _gm_blocks(str(s["text"]))
		var inner := _by_heading(t)
		parts["intro"] = (str(inner["intro"]) + ("\n\n" + gm if not gm.is_empty() else "")).strip_edges()
		parts["sections"] = (inner["sections"] as Array) + keyed
		return join(parts)
	var list: Array = parts["sections"]
	for i in list.size():
		if key_of(str(list[i]["heading"]), tpl) == key:
			if t.is_empty():
				list.remove_at(i)
			else:
				list[i]["text"] = t
			return join(parts)
	if not t.is_empty():
		list.append({"heading": heading_for(key, tpl), "text": t})
	return join(parts)


## The "> [!gm]" callouts of a text, as they stand.
static func _gm_blocks(md: String) -> String:
	var out := PackedStringArray()
	var inside := false
	for line in md.split("\n"):
		var t := line.strip_edges()
		if t.begins_with(">") and t.trim_prefix(">").strip_edges().to_lower().begins_with(Wiki.GM_MARK):
			if not out.is_empty():
				out.append("")
			inside = true
			out.append(line)
			continue
		if inside and t.begins_with(">"):
			out.append(line)
			continue
		inside = false
	return "\n".join(out).strip_edges()

# ================================================================ own tabs

## Own tab names of a page in their order (dmc_tabs, then tabs in the text not listed there).
static func tab_names(n: Dictionary) -> Array:
	var in_text: Array = (split(str(n.get("body", "")))["tabs"] as Array).map(func(t: Dictionary) -> String: return str(t["name"]))
	var order: Variant = (n.get("extra", {}) as Dictionary).get(TABS_KEY, [])
	var out: Array = []
	for x: Variant in (order if order is Array else []):
		if in_text.has(str(x)) and not out.has(str(x)):
			out.append(str(x))
	for x: String in in_text:
		if not out.has(x):
			out.append(x)
	return out


static func tab_text(n: Dictionary, name: String) -> String:
	for t: Dictionary in split(str(n.get("body", "")))["tabs"]:
		if str(t["name"]) == name:
			return str(t["text"])
	return ""


## Set (or add) an own tab's text. The caller saves n.
static func set_tab(n: Dictionary, name: String, text: String) -> void:
	var nm := WikiTpl.clean_text(name)
	if nm.is_empty():
		return
	var parts := split(str(n.get("body", "")))
	var found := false
	for t: Dictionary in parts["tabs"]:
		if str(t["name"]) == nm:
			t["text"] = text
			found = true
	if not found:
		(parts["tabs"] as Array).append({"name": nm, "text": text})
	n["body"] = join(parts)
	_store_order(n, tab_names(n))


static func rename_tab(n: Dictionary, name: String, new_name: String) -> bool:
	var nm := WikiTpl.clean_text(new_name)
	if nm.is_empty() or tab_names(n).has(nm):
		return false
	var parts := split(str(n.get("body", "")))
	var order := tab_names(n)
	for t: Dictionary in parts["tabs"]:
		if str(t["name"]) == name:
			t["name"] = nm
	n["body"] = join(parts)
	var i := order.find(name)
	if i >= 0:
		order[i] = nm
	_store_order(n, order)
	var hidden := hidden_tabs(n)
	if hidden.has("tab:" + name):
		hidden[hidden.find("tab:" + name)] = "tab:" + nm
		_store_hidden(n, hidden)
	return true


## Remove an own tab; returns its text (for undo).
static func remove_tab(n: Dictionary, name: String) -> String:
	var parts := split(str(n.get("body", "")))
	var text := ""
	var keep: Array = []
	for t: Dictionary in parts["tabs"]:
		if str(t["name"]) == name:
			text = str(t["text"])
		else:
			keep.append(t)
	parts["tabs"] = keep
	n["body"] = join(parts)
	_store_order(n, tab_names(n))
	return text


static func move_tab(n: Dictionary, name: String, to_index: int) -> void:
	var order := tab_names(n)
	var i := order.find(name)
	if i < 0:
		return
	order.remove_at(i)
	order.insert(clampi(to_index, 0, order.size()), name)
	_store_order(n, order)


static func _store_order(n: Dictionary, order: Array) -> void:
	if not (n.get("extra") is Dictionary):
		n["extra"] = {}
	if order.size() < 2:
		(n["extra"] as Dictionary).erase(TABS_KEY)
	else:
		n["extra"][TABS_KEY] = order

# ================================================================ hidden tabs per page

static func hidden_tabs(n: Dictionary) -> Array:
	var v: Variant = (n.get("extra", {}) as Dictionary).get(HIDDEN_KEY, [])
	return (v as Array).map(func(x: Variant) -> String: return str(x)) if v is Array else ([str(v)] if str(v) != "" else [])


## Hide or show a tab on this page (template tab key, or "tab:<own tab name>"). The caller saves n.
static func set_tab_hidden(n: Dictionary, key: String, hidden: bool) -> void:
	var list := hidden_tabs(n)
	if hidden and not list.has(key):
		list.append(key)
	elif not hidden:
		list.erase(key)
	_store_hidden(n, list)


static func _store_hidden(n: Dictionary, list: Array) -> void:
	if not (n.get("extra") is Dictionary):
		n["extra"] = {}
	if list.is_empty():
		(n["extra"] as Dictionary).erase(HIDDEN_KEY)
	else:
		n["extra"][HIDDEN_KEY] = list

# ================================================================ checklists

## [{done, text}] of the Markdown tasks in a text.
static func checklist(md: String) -> Array:
	var out: Array = []
	for line in md.split("\n"):
		var t := line.strip_edges()
		for pre: String in ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] "]:
			if t.begins_with(pre):
				out.append({"done": pre.contains("x") or pre.contains("X"), "text": t.substr(pre.length()).strip_edges()})
				break
	return out


static func checklist_md(items: Array) -> String:
	var out := PackedStringArray()
	for it: Dictionary in items:
		var t := str(it.get("text", "")).replace("\n", " ").strip_edges()
		if not t.is_empty():
			out.append("- [%s] %s" % ["x" if bool(it.get("done", false)) else " ", t])
	return "\n".join(out)


## The text with task number `index` ticked or unticked (other lines unchanged).
static func toggle(md: String, index: int, done: bool) -> String:
	var lines := md.split("\n")
	var i := -1
	for li in lines.size():
		var t := lines[li].strip_edges()
		if t.begins_with("- [") or t.begins_with("* ["):
			if t.length() > 5 and t.substr(3, 2) in [" ]", "x]", "X]"] and t.substr(5, 1) == " ":
				i += 1
				if i == index:
					var at := lines[li].find("[")
					lines[li] = lines[li].substr(0, at + 1) + ("x" if done else " ") + lines[li].substr(at + 2)
					break
	return "\n".join(lines)

# ================================================================ wares lists

## [{item (shown name), ref ("" or a WikiSource ref), price, qty}] of a Markdown table | Item | Price | Qty |.
static func wares(md: String) -> Array:
	var out: Array = []
	var row := 0
	for line in md.split("\n"):
		var t := line.strip_edges()
		if not t.begins_with("|"):
			continue
		row += 1
		var cells := t.trim_prefix("|").trim_suffix("|").split("|")
		if row == 1 or cells.size() < 1 or cells[0].strip_edges().begins_with("-") or cells[0].strip_edges().begins_with(":-"):
			continue
		var item := cells[0].strip_edges()
		var ref := ""
		var link := TypeLinks.parse_md(item)
		if not link.is_empty():
			item = str(link["name"])
			ref = TypeLinks.to_ref(str(link["type"]), str(link["id"]))
		out.append({"item": item, "ref": ref, "price": cells[1].strip_edges() if cells.size() > 1 else "",
			"qty": cells[2].strip_edges() if cells.size() > 2 else ""})
	return out


static func wares_md(rows: Array) -> String:
	var out := PackedStringArray(["| %s | %s | %s |" % [I18n.t("Item##wares"), I18n.t("Price##wares"), I18n.t("Qty##wares")], "| --- | --- | --- |"])
	for r: Dictionary in rows:
		var name := _cell(str(r.get("item", "")))
		if name.is_empty():
			continue
		var ref := str(r.get("ref", ""))
		var shown := TypeLinks.make(name, TypeLinks.from_ref(ref)[0], TypeLinks.from_ref(ref)[1]) if not ref.is_empty() else name
		out.append("| %s | %s | %s |" % [shown, _cell(str(r.get("price", ""))), _cell(str(r.get("qty", "")))])
	return "\n".join(out)


static func _cell(s: String) -> String:
	return s.replace("|", "/").replace("\n", " ").strip_edges()
