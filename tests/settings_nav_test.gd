extends Node
## Settings with their sections in a list at the left: every page fits beside it, also in the smallest window.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/settings_nav_test.gd

var failures := 0


func run() -> void:
	I18n.setup("de")
	for look: String in ["standard", "dwarf"]:
		AppLooks.apply(look)
		var host := Control.new()
		host.theme = AppTheme.build()
		add_child(host)
		var v: Control = (load("res://app/views/settings_view.gd") as GDScript).new()
		host.add_child(v)
		for w: float in [1020.0, 1400.0]:          # the smallest window (1100) without the sidebar and the frame
			v.size = UI.sv(w, 640)
			for t: Array in v.get("TABS"):
				v.call("_show_tab", str(t[0]))
				for i in 4:
					await get_tree().process_frame
				var tabs: AppTabPages = v.get("_tabs")
				var need := tabs.get_combined_minimum_size().x
				var room := v.size.x - 2.0 * UI.s(28) - UI.s(200) - UI.s(40)
				if need > room:
					failures += 1
					print("TEST FAIL: [%s %d] %s needs %d px, has %d" % [look, w, t[0], need, room])
					_blame(tabs, room)
		host.queue_free()
	AppLooks.apply("standard")
	I18n.setup(I18n.DEFAULT)


## Names the innermost controls that ask for the width.
func _blame(c: Control, room: float) -> void:
	for n: Node in c.get_children():
		if n is Control and (n as Control).visible and (n as Control).get_combined_minimum_size().x > room - UI.s(90):
			_blame(n as Control, room)
			return
	print("   widest: ", c, " ", c.get_combined_minimum_size(), " ", c.get_children().map(func(k: Node) -> String:
		return "%s %s %s" % [k.get_class(), (k as Control).get_combined_minimum_size() if k is Control else "", k.get("text")]))
