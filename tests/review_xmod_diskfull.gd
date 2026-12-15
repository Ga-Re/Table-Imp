extends Node
## Reviewer (xmod): Store.write_json on a full volume (XMOD_FULL_DIR = mount point of a tiny disk image).
var failures := 0

func run() -> void:
	var dir := OS.get_environment("XMOD_FULL_DIR")
	if dir.is_empty() or not DirAccess.dir_exists_absolute(dir):
		print("XMOD: skipped (XMOD_FULL_DIR not set)")
		return
	for f in ["filler.bin", "filler2.bin", "people/players.json"]:
		DirAccess.remove_absolute(dir.path_join(f))
	var path := dir.path_join("people/players.json")
	var players: Array = []
	for i in 40:
		players.append(Model.player("Player %d" % i))
	print("XMOD: initial write ok=%s size=%d" % [Store.write_json(path, players), FileAccess.get_file_as_bytes(path).size()])
	# fill the volume
	var fa := FileAccess.open(dir.path_join("filler.bin"), FileAccess.WRITE)
	var chunk := PackedByteArray(); chunk.resize(65536)
	var n := 0
	while n < 200 and fa.store_buffer(chunk):
		fa.flush()
		if fa.get_error() != OK:
			break
		n += 1
	fa.close()
	var small := PackedByteArray(); small.resize(512)
	var fb := FileAccess.open(dir.path_join("filler2.bin"), FileAccess.WRITE)
	if fb != null:
		for i in 400:
			if not fb.store_buffer(small):
				break
			fb.flush()
			if fb.get_error() != OK:
				break
		fb.close()
	print("XMOD: volume filled (%d chunks)" % n)
	DirAccess.remove_absolute(dir.path_join("filler2.bin"))   # a little room: the .tmp can be created, not completed
	for i in 3000:
		players.append(Model.player("One more %d" % i))
	var ok := Store.write_json(path, players)
	var after := FileAccess.get_file_as_bytes(path)
	var parsed: Variant = Store.read_json(path, "UNREADABLE")
	print("XMOD: write on full disk returned %s; file exists=%s size=%d; parses=%s; .tmp left=%s" % [ok, FileAccess.file_exists(path), after.size(),
		str(parsed is Array and (parsed as Array).size()), FileAccess.file_exists(path + ".tmp")])
