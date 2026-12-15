class_name MarketCredits
extends RefCounted
## "Quellenangaben exportieren": Markdown credits file built from the provenance
## (`source`: author, license, attribution, page_url …) of library items.

## One credit entry per distinct work. -> [{title, author, license, license_url, page_url, attribution, source_name, count}]
## `collection_names` (collection id -> display name) names groups of several files that carry no
## work title of their own (e.g. the 50 starter assets) after their collection instead of after
## one arbitrary item.
static func collect(items: Array, collection_names: Dictionary = {}) -> Array[Dictionary]:
	var by_key := {}
	var fallback := {}              # key -> {collection, item name} for entries titled by an item
	var out: Array[Dictionary] = []
	for raw in items:
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		var src: Variant = item.get("source", {})
		if not (src is Dictionary) or (src as Dictionary).is_empty():
			continue
		var s: Dictionary = src
		var author := str(s.get("author", ""))
		var license := str(s.get("license", ""))
		var attribution := str(s.get("attribution", ""))
		var page := str(s.get("page_url", ""))
		if author.is_empty() and license.is_empty() and attribution.is_empty() and page.is_empty():
			continue
		var title := str(s.get("title", ""))
		var key := str(s.get("package_id", ""))
		if key.is_empty():
			key = "%s|%s|%s|%s" % [page, author, license, attribution]
			if page.is_empty() and attribution.is_empty():
				key += "|" + str(item.get("name", ""))
		if by_key.has(key):
			by_key[key]["count"] = int(by_key[key]["count"]) + 1
			continue
		if title.is_empty():
			title = str(item.get("name", I18n.t("Untitled")))
			fallback[key] = [str(item.get("collection", "")), str(s.get("source_name", ""))]
		var entry := {
			"title": title, "author": author, "license": license, "license_url": str(s.get("license_url", "")),
			"page_url": page, "attribution": attribution, "source_name": str(s.get("source_name", s.get("source_id", ""))),
			"count": 1,
		}
		by_key[key] = entry
		out.append(entry)
	# several untitled files in one group: name the group, not its first file
	for key in fallback:
		var e: Dictionary = by_key[key]
		if int(e["count"]) <= 1:
			continue
		var col_name := str(collection_names.get(str(fallback[key][0]), ""))
		if not col_name.is_empty():
			e["title"] = col_name
		elif not str(fallback[key][1]).is_empty():
			e["title"] = str(fallback[key][1])
		else:
			e["title"] = I18n.t("Various files")
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var la := str(a["license"]).to_lower()
		var lb := str(b["license"]).to_lower()
		if la != lb:
			return la < lb
		return str(a["title"]).to_lower() < str(b["title"]).to_lower())
	return out


static func build_markdown(items: Array, collection_names: Dictionary = {}) -> String:
	var entries := collect(items, collection_names)
	var md := "# %s\n\n" % I18n.t("Credits")
	md += I18n.t("Created with Table Imp on %s.") % Store.today() + "\n\n"
	if entries.is_empty():
		md += I18n.t("No library entries with credits yet. Content that is downloaded through the marketplace or imported with attribution appears here automatically.") + "\n"
		return md
	md += I18n.t("This list names the creators and licenses of the content used in the library (%d works).") % entries.size() + "\n"
	var current := ""
	var first := true
	for e in entries:
		var lic := str(e["license"])
		if first or lic != current:
			first = false
			current = lic
			md += "\n## %s\n\n" % (lic if not lic.is_empty() else I18n.t("License not specified"))
		var line := "- **%s**" % _esc(str(e["title"]))
		if not str(e["author"]).is_empty():
			line += " " + I18n.t("by %s") % _esc(str(e["author"]))
		if int(e["count"]) > 1:
			line += " " + I18n.t("(%d files)") % int(e["count"])
		if not str(e["page_url"]).is_empty():
			line += " – <%s>" % str(e["page_url"])
		md += line + "\n"
		var att := str(e["attribution"])
		if not att.is_empty():
			md += "  - " + I18n.t("Attribution: %s") % _esc(att) + "\n"
		if not str(e["license_url"]).is_empty():
			md += "  - " + I18n.t("License text: <%s>") % str(e["license_url"]) + "\n"
		if not str(e["source_name"]).is_empty():
			md += "  - " + I18n.t("Source: %s") % _esc(str(e["source_name"])) + "\n"
	return md


## Writes the credits of all library items to `path`. Returns the number of credited works
## (0 = file written with the "nothing yet" note), -1 if the file could not be written.
static func export_to(path: String) -> int:
	var items: Array = Library.all_items()
	var names := {}
	for c: Dictionary in Library.collections():
		names[str(c.get("id", ""))] = str(c.get("name", ""))
	if not Store.write_text(path, build_markdown(items, names)):
		return -1
	return collect(items, names).size()


static func _esc(text: String) -> String:
	return text.replace("\n", " ").replace("*", "\\*").replace("_", "\\_")
