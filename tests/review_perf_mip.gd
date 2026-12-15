extends Node
## Reviewer driver: ImageTexture.has_mipmaps() behaviour + cost of MapAssets._add_mipmaps steps. Windowed.

func run() -> void:
	var img := Image.create(4096, 3072, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)
	var err := img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	print("MIP generate_mipmaps err=%d image.has_mipmaps=%s  ImageTexture.has_mipmaps=%s  tex.get_image().has_mipmaps=%s" % [err, img.has_mipmaps(), tex.has_mipmaps(), tex.get_image().has_mipmaps()])
	await get_tree().process_frame
	var t0 := Time.get_ticks_usec()
	var back := tex.get_image()
	var t1 := Time.get_ticks_usec()
	back.generate_mipmaps()
	var t2 := Time.get_ticks_usec()
	var out := ImageTexture.create_from_image(back)
	var t3 := Time.get_ticks_usec()
	print("MIP main-thread tex.get_image() (GPU readback) %.1f ms; generate_mipmaps %.1f ms (worker in product); ImageTexture.create_from_image %.1f ms; out.has_mipmaps=%s" % [(t1 - t0) / 1000.0, (t2 - t1) / 1000.0, (t3 - t2) / 1000.0, out.has_mipmaps()])
