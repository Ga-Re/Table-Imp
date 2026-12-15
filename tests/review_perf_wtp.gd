extends Node
## Reviewer driver (performance lens): does a WorkerThreadPool task that is never waited for keep
## its bound/captured arguments alive? (engine contract: every task must be waited for)

func smb() -> float:
	return OS.get_static_memory_usage() / 1048576.0


static func _job(_b: PackedByteArray) -> void:
	pass


func run() -> void:
	var s0 := smb()
	for i in 10:
		var b := PackedByteArray()
		b.resize(32 * 1024 * 1024)
		WorkerThreadPool.add_task(_job.bind(b))
	await get_tree().create_timer(1.0).timeout
	print("WTP 10 tasks x 32 MB bound, NOT waited:  static %+.1f MB" % (smb() - s0))
	s0 = smb()
	var ids: Array = []
	for i in 10:
		var b := PackedByteArray()
		b.resize(32 * 1024 * 1024)
		ids.append(WorkerThreadPool.add_task(_job.bind(b)))
	await get_tree().create_timer(1.0).timeout
	for t: int in ids:
		WorkerThreadPool.wait_for_task_completion(t)
	print("WTP 10 tasks x 32 MB bound, waited:      static %+.1f MB" % (smb() - s0))
	s0 = smb()
	for i in 10:
		var img := Image.create(2048, 2048, false, Image.FORMAT_RGBA8)
		WorkerThreadPool.add_task(func() -> void: img.generate_mipmaps())
	await get_tree().create_timer(1.0).timeout
	print("WTP 10 lambda tasks capturing a 2048^2 image, NOT waited: static %+.1f MB" % (smb() - s0))
