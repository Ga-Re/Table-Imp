extends Node
## Visual driver (designs on the player display): DESIGN=<id> C1_OUT=<dir> tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/design_tv_shot.gd
## Pictures of the display's own drawings: ready screen, initiative, text handout, picture handout, dice.

var out := OS.get_environment("C1_OUT")


func snap(w: PlayWindow, name: String) -> void:
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	w.get_texture().get_image().save_png(out.path_join(OS.get_environment("DESIGN") + "_" + name + ".png"))


func run() -> void:
	App.set_continuous("design_shot", true)
	var w := PlayWindow.new()
	get_tree().root.add_child(w)
	w.size = Vector2i(1600, 900)
	w.show()
	w.set_backdrop_title("Im Gasthaus")
	w.set_banner("Kampf beginnt")
	w.set_initiative([{"name": "Thalia Sturmkind", "kind": "pc", "hp": "31/38", "current": true}, {"name": "Goblin-Anführer", "kind": "enemy"}, {"name": "Borin Eisenfaust", "kind": "pc", "hp": "44/44"}, {"name": "Marla", "kind": "npc"}, {"name": "Goblin", "kind": "enemy", "dead": true}], 2, true)
	await snap(w, "tv_init")
	w.set_initiative([], 0, false)
	w.set_banner("")
	w.show_handout({"title": "Brief", "caption": "Ein Brief mit gebrochenem Siegel", "bbcode": "[font_size=24][b]An die Wächter von Grauenfels[/b][/font_size]\n\nDie Krone ist fort. Wer diese Zeilen liest, hat drei Tage, bevor der Winter die Pässe schließt.\n\n[i]Gezeichnet, Marla[/i]"})
	await snap(w, "tv_letter")
	var img := Image.create(900, 1200, false, Image.FORMAT_RGB8)
	img.fill(Color("#5a6b52"))
	w.show_handout({"title": "Bild", "caption": "Die Ruine im Morgennebel", "texture": ImageTexture.create_from_image(img)})
	await snap(w, "tv_picture")
	w.clear_handout()
	w.set_ready_screen(true, "Der dritte Stollen", "Die Schatten von Grauenfels")
	await snap(w, "tv_ready")
