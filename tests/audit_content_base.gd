extends "res://tests/atlas_land_shot.gd"
## UI audit helpers: window size in LOGICAL px (C1_SIZE), snapshots with a text dump of the visible UI
## (labels, buttons, tooltips, placeholders, tabs) and a list of icon-only buttons without tooltip.

var tag := OS.get_environment("AUDIT_TAG")
var report := PackedStringArray()


func setup_window() -> void:
	App.set_continuous("audit_content", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(UI.s(int(sz.get_slice("x", 0))), UI.s(int(sz.get_slice("x", 1))))
	await get_tree().create_timer(0.6).timeout
	report.append("window %s scale %.2f vp %s" % [str(get_window().size), UI.scale, str(get_viewport().get_visible_rect().size)])


func find_view(id: String) -> Control:
	for c in get_tree().root.get_children():
		var v: Variant = c.get("_views")
		if v is Dictionary and (v as Dictionary).has(id):
			return v[id]
	return null


func go(view: String, args: Dictionary = {}, wait: float = 1.2) -> void:
	App.navigate(view, args)
	await get_tree().create_timer(wait).timeout


func shot(name: String, root: Node = null, vp: Viewport = null) -> void:
	var nm := (tag + "_" + name) if not tag.is_empty() else name
	await snap(nm, vp)
	dump(nm, root if root != null else get_tree().root)


func _vis(c: Node) -> bool:
	return c is CanvasItem and (c as CanvasItem).is_visible_in_tree()


func dump(nm: String, root: Node) -> void:
	var lines := PackedStringArray()
	var bare := PackedStringArray()
	var clipped := PackedStringArray()
	for n: Node in root.find_children("*", "", true, false):
		if not _vis(n):
			continue
		if n is Label and not (n as Label).text.strip_edges().is_empty():
			var l := n as Label
			lines.append("L " + l.text.replace("\n", " / ").left(140))
			if l.clip_text or l.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING:
				var w := l.get_theme_font("font").get_string_size(l.text.get_slice("\n", 0), HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x
				if l.autowrap_mode == TextServer.AUTOWRAP_OFF and w > l.size.x + 2:
					clipped.append("%s (%d>%d)" % [l.text.left(60), int(w), int(l.size.x)])
		elif n is Button:
			var b := n as Button
			var t := b.text.strip_edges()
			if t.is_empty() and b.tooltip_text.strip_edges().is_empty():
				bare.append("%s icon=%s path=%s" % [b.get_class(), str(b.icon.resource_path if b.icon else ""), str(b.get_path()).right(90)])
			if not t.is_empty() or not b.tooltip_text.is_empty():
				lines.append("B " + t + ("  [tip: " + b.tooltip_text.replace("\n", " ").left(100) + "]" if not b.tooltip_text.is_empty() else ""))
			if b.clip_text or b.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING:
				var w2 := b.get_theme_font("font").get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x + (b.icon.get_width() + 6 if b.icon else 0) + 16
				if not t.is_empty() and w2 > b.size.x + 2:
					clipped.append("BTN %s (%d>%d)" % [t.left(60), int(w2), int(b.size.x)])
			if n is OptionButton:
				var ob := n as OptionButton
				for i in ob.item_count:
					lines.append("  opt " + ob.get_item_text(i))
		elif n is LineEdit:
			lines.append("E placeholder=" + (n as LineEdit).placeholder_text + " text=" + (n as LineEdit).text.left(60))
		elif n is TextEdit:
			lines.append("T placeholder=" + (n as TextEdit).placeholder_text)
		elif n is TabBar:
			var tb := n as TabBar
			for i in tb.tab_count:
				lines.append("TAB " + tb.get_tab_title(i))
		elif n is TabContainer:
			var tc := n as TabContainer
			for i in tc.get_tab_count():
				lines.append("TAB " + tc.get_tab_title(i))
		elif n is RichTextLabel and not (n as RichTextLabel).get_parsed_text().strip_edges().is_empty():
			lines.append("R " + (n as RichTextLabel).get_parsed_text().replace("\n", " / ").left(200))
		elif n is ItemList:
			var il := n as ItemList
			for i in mini(il.item_count, 30):
				lines.append("I " + il.get_item_text(i))
		elif n is Tree:
			var it := (n as Tree).get_root()
			var k := 0
			while it != null and k < 40:
				lines.append("TR " + it.get_text(0))
				it = it.get_next_visible()
				k += 1
		if n is Control and n is Container and (n as Control).get_parent() is Control and _vis(n):
			pass
	var f := FileAccess.open(out.path_join(nm + ".txt"), FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n\n== ICON-ONLY BUTTONS WITHOUT TOOLTIP (%d)\n" % bare.size() + "\n".join(bare) + "\n\n== CLIPPED TEXT (%d)\n" % clipped.size() + "\n".join(clipped) + "\n")
	f.close()
	# overflow: combined minimum size of the content vs the window
	if root == get_tree().root:
		var main: Node = null
		for c in get_tree().root.get_children():
			if c.get("_views") is Dictionary:
				main = c
		if main != null:
			var content: Control = main.get("_content")
			if content != null:
				for v: Control in content.get_children():
					if v.visible:
						var m := v.get_combined_minimum_size()
						for ch: Node in v.get_children():
							if ch is Control and (ch as Control).visible:
								m = m.max((ch as Control).get_combined_minimum_size())
						report.append("%s: view %s min %s content %s %s" % [nm, v.name, str(m), str(content.size),
							"OVERFLOW" if m.x > content.size.x + 1 or m.y > content.size.y + 1 else "ok"])


func finish() -> void:
	var f := FileAccess.open(out.path_join((tag if not tag.is_empty() else "run") + "_report.txt"), FileAccess.WRITE)
	f.store_string("\n".join(report) + "\n")
	f.close()
