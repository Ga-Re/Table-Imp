extends Node
## Package 1, task 3: links in notes and compendium pages open only web, mail and obsidian addresses.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/safe_link_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	for ok: String in ["https://x.org", "HTTPS://x.org", "http://x", "mailto:a@b.c", "obsidian://open?vault=x"]:
		check(UI.is_safe_link(ok), "opens %s" % ok)
	for bad: String in ["file:///etc/passwd", "smb://srv/x", "javascript:alert(1)", "www.example.org", "ftp://x", "", "vscode://x", " https://x.org"]:
		check(not UI.is_safe_link(bad), "refuses %s" % bad)
	# the three places that opened anything before
	for path: String in ["res://notes/notes_view.gd", "res://compendium/compendium_view.gd"]:
		check(not FileAccess.get_file_as_string(path).contains("OS.shell_open(meta)") and not FileAccess.get_file_as_string(path).contains("OS.shell_open(str(s[\"homepage\"]))") and not FileAccess.get_file_as_string(path).contains("OS.shell_open(str(p[\"homepage\"]))"), "%s opens links only through UI.open_link" % path)
