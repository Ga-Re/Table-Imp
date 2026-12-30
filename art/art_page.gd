class_name ArtPage
extends SettingsPage
## Settings → Picture styles (see ArtLook).

func build() -> void:
	add_child(SettingsKit.section(tr("For the whole app"), ArtLook.rows()))
	add_child(SettingsKit.section(tr("Another style per area"), ArtLook.area_rows(), tr("Take the creatures from one style and the title pictures from another. Each world can choose styles of its own: world settings, page “Appearance”.")))
	if not ArtPacks.hub().changed.is_connected(_changed):
		ArtPacks.hub().changed.connect(_changed)


func _changed() -> void:
	rebuild.call_deferred()
