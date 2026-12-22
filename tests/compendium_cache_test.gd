extends Node
## Package 1 (December 2026): index and entries of a compendium cache always belong together, also after an interruption.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/compendium_cache_test.gd

const PKG := "cache-pkg"

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _entries(from: int, to: int, version: String) -> Array:
	var out: Array = []
	for i in range(from, to):
		out.append({"id": "%s:spell:s%04d" % [PKG, i], "source": PKG, "type": "spell", "name": "Spell %04d" % i, "summary": version, "tags": [], "num": 1.0, "data": {}, "body_md": version})
	return out


func _file(from: int, to: int, version: String) -> String:
	var p := App.cache_dir("compendium_cache_test").path_join(version + ".json")
	Store.write_json(p, {"format": 1, "kind": "compendium_source", "manifest": {"id": PKG, "name": "Cache", "version": version}, "entries": _entries(from, to, version)})
	return p


## Listed entries that open empty.
func _lost() -> int:
	var n := 0
	for r: Dictionary in Compendium.search("", ["spell"], 0, {"source": PKG}):
		if Compendium.get_entry(str(r["id"])).is_empty():
			n += 1
	return n


func _buckets_on_disk() -> int:
	return Store.list_files(Compendium._cache_dir(PKG).path_join("entries"), "json").size()


func _count() -> int:
	return Compendium.count(["spell"], {"source": PKG})


func run() -> void:
	var dir: String = Compendium._cache_dir(PKG)
	check(bool((await Compendium.install_package(_file(100, 550, "v1")))["ok"]), "installed")
	check(_count() == 450 and _lost() == 0 and _buckets_on_disk() == 3, "all entries open")
	check(FileAccess.file_exists(dir.path_join("entries/spell.0.json")), "a first cache looks as before")

	# an update that breaks off before its index is written: a folder blocks the file
	DirAccess.make_dir_recursive_absolute(dir.path_join("index.json.tmp"))
	var r: Dictionary = await Compendium.install_package(_file(0, 500, "v2"))
	DirAccess.remove_absolute(dir.path_join("index.json.tmp"))
	check(not bool(r["ok"]), "the update failed")
	Compendium.reload()
	check(_count() == 450 and _lost() == 0, "the old version is complete (%d lost)" % _lost())
	check(_buckets_on_disk() == 3, "nothing is left over (%d)" % _buckets_on_disk())

	# closed right after the index was written: neither the running app nor the next start sees a mixture
	var res: Dictionary = Compendium._write_cache(PKG, dir, {"spell": _entries(0, 500, "v2")})
	check(bool(res["ok"]), "written")
	Compendium._buckets.clear()
	Compendium._bucket_order.clear()
	check(_count() == 450 and _lost() == 0, "the old index still finds its entries (%d lost)" % _lost())
	Compendium.reload()
	check(_count() == 500 and _lost() == 0, "the new index finds its entries (%d lost)" % _lost())

	# closing while it is written
	Store.set_quitting()
	res = Compendium._write_cache(PKG, dir, {"spell": _entries(0, 300, "v3")})
	Store.set_quitting(false)
	check(not bool(res["ok"]), "stopped by quitting")
	Compendium.reload()
	check(_count() == 500 and _lost() == 0, "nothing changed")

	# the next complete update cleans up
	check(bool((await Compendium.install_package(_file(0, 450, "v4")))["ok"]), "updated")
	check(_count() == 450 and _lost() == 0 and _buckets_on_disk() == 3, "all entries open, old buckets are gone (%d)" % _buckets_on_disk())
	check(str(Compendium.get_entry(PKG + ":spell:s0007")["body_md"]) == "v4", "the new content")
	Compendium.reload()
	check(_count() == 450 and _lost() == 0, "after a restart too")
	Compendium.remove_source(PKG)
	print("compendium_cache_test: %d failure(s)" % failures)
