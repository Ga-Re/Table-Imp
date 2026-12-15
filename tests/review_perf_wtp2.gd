extends Node
## Reviewer driver: does an un-waited WorkerThreadPool task crash the engine at exit?
## env RV_WTP = none | static_img | lambda_img | static_bytes | lambda_waited

static func _job(_b: Variant) -> void:
	pass


func run() -> void:
	var mode := OS.get_environment("RV_WTP")
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	var b := PackedByteArray(); b.resize(1024)
	match mode:
		"static_img": WorkerThreadPool.add_task(_job.bind(img))
		"static_bytes": WorkerThreadPool.add_task(_job.bind(b))
		"lambda_img": WorkerThreadPool.add_task(func() -> void: img.generate_mipmaps())
		"lambda_waited": WorkerThreadPool.wait_for_task_completion(WorkerThreadPool.add_task(func() -> void: img.generate_mipmaps()))
	await get_tree().create_timer(0.5).timeout
	print("WTP2 mode=", mode)
