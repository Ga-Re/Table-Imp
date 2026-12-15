extends Node
## Reviewer (xmod): frontmatter round trips and what a folder sync does to a foreign (Obsidian) note.
var failures := 0

const OBSIDIAN := """---
title: Baron Vex
aliases:
  - "Vex, the Baron"
  - Lord V
related: ["[[Castle, North]]", "[[Vault]]"]
summary: >
  A long folded description
  over two lines
location:
  region: Northmark
  coords: [12, 7]
path: C:\\maps: old
cssclasses: wide
---

Body text.
"""


func note(msg: String) -> void:
	print("XMOD: " + msg)


func run() -> void:
	# ---- N1: Frontmatter.parse -> compose of typical Obsidian properties
	var parsed := Frontmatter.parse(OBSIDIAN)
	var out := Frontmatter.compose(parsed["meta"], parsed["body"])
	note("N1 rewritten frontmatter:\n" + out.substr(0, out.find("\n---\n", 4)))

	# ---- N2: backslash + quote escaping is not symmetric (grows on every save)
	var n := Notes.create_note("", "Pfad C:\\maps: alt", {"body": "x"})
	var id := str(n["id"])
	var titles: Array = []
	for i in 3:
		var full := Notes.get_note(id)
		titles.append(full["title"])
		Notes.save_note(full)
	note("N2 title after 0/1/2 load+save cycles: %s" % str(titles))

	# ---- N3: a foreign note in an Obsidian vault after ONE sync with Table Imp
	var vault := App.cache_dir("xmod-vault")
	var remote_file := vault.path_join("Baron Vex.md")
	var fa := FileAccess.open(remote_file, FileAccess.WRITE)
	fa.store_string(OBSIDIAN)
	fa.close()
	var t := NotesSync.add_target("folder", "Vault", {"path": vault})
	NotesSync.sync_now(str(t["id"]))
	var res: Dictionary = await NotesSync.sync_finished
	note("N3 sync result: %s errors=%s" % [NotesSync.summarize(res), str(res.get("errors", []))])
	var files := Store.walk(vault, PackedStringArray(["md"]))
	for f in files:
		note("N3 vault file after sync %s:\n%s" % [f.trim_prefix(vault), FileAccess.get_file_as_string(f)])
	# edit locally -> push
	for e in Notes.list_notes():
		if str(e["title"]) == "Baron Vex":
			var full := Notes.get_note(str(e["id"]))
			full["body"] = str(full["body"]) + "\nEdited in Table Imp.\n"
			Notes.save_note(full)
	NotesSync.sync_now(str(t["id"]))
	res = await NotesSync.sync_finished
	note("N3 second sync: %s" % NotesSync.summarize(res))
	for f in Store.walk(vault, PackedStringArray(["md"])):
		note("N3 vault file after local edit + sync %s:\n%s" % [f.trim_prefix(vault), FileAccess.get_file_as_string(f)])
