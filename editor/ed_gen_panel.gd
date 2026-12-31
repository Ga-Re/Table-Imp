class_name EdGenPanel
extends PlayPanel
## Panel "Generators" of the map and scene editor: the quick generators of gen/ without what belongs to a running fight.
## In the scene editor "Add to scene" means the open scene, in the map editor it asks for one.

var ed: MapEditorView
var quick: GenQuickPopup


func _init(p_ed: MapEditorView) -> void:
	super()
	ed = p_ed


func setup() -> void:
	quick = GenQuickPopup.new()
	quick.setup(_opts())
	add_child(quick)
	add_child(UI.muted(tr("Results can be saved as notes of the campaign or added to a scene."), true))
	WorldContext.bus().changed.connect(invalidate)


func rebuild() -> void:
	quick.setup(_opts())


func _opts() -> Dictionary:
	var where := ed.wiki_place()
	var out := {"tier": PlayGenPanel.party_tier(str(where.cid)), "scene": func() -> Dictionary: return ed.wiki_place().scene}
	if not str(where.cid).is_empty():
		out["campaign_id"] = str(where.cid)
	return out
