extends Node
## Reviewer driver (performance lens): isolate the 64 MB/open growth - Library.request_texture vs
## MapAssets.request_texture(mipmaps) on two alternating 4096x3072 images. Windowed.

var _got: Texture2D

func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func smb() -> float:
	return OS.get_static_memory_usage() / 1048576.0


func _on_tex(tex: Texture2D, _id: String) -> void:
	_got = tex


func run() -> void:
	await Library.wait_idle()
	var gen: Node = (load("res://tests/review_perf_memgrow.gd") as GDScript).new()
	var tmp := OS.get_environment("DMC_WORKSPACE").path_join("_perf_src")
	DirAccess.make_dir_recursive_absolute(tmp)
	var bgs: Array = []
	for i in 2:
		gen.call("_png", tmp.path_join("bg%d.png" % i), 4096, 3072, 50 + i)
		bgs.append(str(Library.import_file(tmp.path_join("bg%d.png" % i), {"category": "map"}).get("id", "")))
	gen.free()
	await Library.wait_idle()
	App.set_continuous("review_memg", true)
	for id: String in bgs:
		var box := [null]
		Library.request_texture(id, func(t: Variant) -> void: box[0] = t)
		await _wait(1.5)
		var t: Texture2D = box[0]
		print("MEMG2 Library texture %s size=%s has_mipmaps=%s class=%s  budget cache=%.1f MB" % [id, t.get_size(), t.has_mipmaps(), t.get_class(), Library.texture_cache_bytes() / 1048576.0])
	var s0 := smb()
	for i in 10:
		var box := [null]
		Library.request_texture(bgs[i % 2], func(t: Variant) -> void: box[0] = t)
		await _wait(0.2)
	print("MEMG2 10x Library.request_texture (cached)            static %+.1f MB" % (smb() - s0))
	s0 = smb()
	for i in 10:
		_got = null
		MapAssets.request_texture(bgs[i % 2], self, &"_on_tex", false)
		await _wait(0.2)
	_got = null
	print("MEMG2 10x MapAssets.request_texture(mipmaps=false)    static %+.1f MB" % (smb() - s0))
	s0 = smb()
	for i in 10:
		_got = null
		MapAssets.request_texture(bgs[i % 2], self, &"_on_tex", true)
		await _wait(0.4)
		if i == 0:
			print("MEMG2   delivered texture has_mipmaps=", _got.has_mipmaps() if _got != null else "null")
	_got = null
	await _wait(1.0)
	print("MEMG2 10x MapAssets.request_texture(mipmaps=true)     static %+.1f MB" % (smb() - s0))
	App.set_continuous("review_memg", false)
