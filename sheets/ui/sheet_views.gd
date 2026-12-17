class_name SheetViews
extends RefCounted
## View factory (design 5.3). The view kinds live in sheets/ui (tabs, paper – P14) and sheets/play (table, sidebar – P15),
## which build on this layer, so their scripts are loaded BY PATH (documented path lookup, design 7.0). A missing view
## script falls back to the generic SheetView (every section of the template's view of that kind in one column).

const KINDS: Array[String] = ["tabs", "paper", "table", "sidebar"]
const PATHS := {
	"tabs": "res://sheets/ui/sheet_view_tabs.gd",
	"paper": "res://sheets/ui/sheet_view_paper.gd",
	"table": "res://sheets/play/sheet_view_table.gd",
	"sidebar": "res://sheets/play/sheet_view_sidebar.gd",
}
## Default view kind per place setting (5.4).
const DEFAULTS := {"sheet_view_edit": "tabs", "sheet_view_play": "table"}


static func path_of(kind: String) -> String:
	return str(PATHS.get(kind, ""))


## The view kind of a place from the settings ("sheet_view_edit" / "sheet_view_play").
static func kind_for(setting: String) -> String:
	var k := str(App.get_setting(setting, DEFAULTS.get(setting, "tabs")))
	return k if k in KINDS else str(DEFAULTS.get(setting, "tabs"))


## A view of `kind` set up with the session (the generic SheetView when its script is missing).
static func make(kind: String, session: SheetSession, place: String = "edit") -> SheetView:
	return make_from(path_of(kind), kind, session, place)


static func make_from(path: String, kind: String, session: SheetSession, place: String = "edit") -> SheetView:
	if not path.is_empty() and ResourceLoader.exists(path):
		var r: Variant = load(path)
		if r is GDScript and (r as GDScript).can_instantiate():
			var o: Variant = (r as GDScript).new()
			if o is SheetView:
				var v: SheetView = o
				v.kind = kind
				v.name = "SheetView_" + kind
				return v.setup(session, place)
			if o is Node:
				(o as Node).free()
			push_warning("SheetViews: %s is not a SheetView" % path)
	var g := SheetView.new()
	g.kind = "paper"       # the generic view lays out a flat list; the paper view of a template has every section
	g.name = "SheetView_generic"
	g.set_meta("sheet_missing", true)
	return g.setup(session, place)
