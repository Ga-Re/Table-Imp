class_name RvSeven
extends RefCounted
## Reviewer helpers (lens: seven newest requirements).

static func all_nodes(root: Node, out: Array = []) -> Array:
	out.append(root)
	for c in root.get_children(true):
		all_nodes(c, out)
	return out


static func find_button(root: Node, text: String) -> BaseButton:
	for n: Node in all_nodes(root):
		if n is Button and ((n as Button).text == text or (n as Button).tooltip_text == text):
			return n
	return null


static func find_class(root: Node, cls: String) -> Array:
	var out := []
	for n: Node in all_nodes(root):
		if n.is_class(cls):
			out.append(n)
	return out


static func find_script(root: Node, file: String) -> Array:
	var out := []
	for n: Node in all_nodes(root):
		var s: Script = n.get_script()
		while s != null:
			if s.resource_path.get_file() == file:
				out.append(n)
				break
			s = s.get_base_script()
	return out


static func tree_files(dir: String, out: PackedStringArray = PackedStringArray(), prefix: String = "") -> PackedStringArray:
	for f in DirAccess.get_files_at(dir):
		out.append(prefix + f)
	for d in DirAccess.get_directories_at(dir):
		tree_files(dir.path_join(d), out, prefix + d + "/")
	return out
