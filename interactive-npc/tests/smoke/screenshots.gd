extends SceneTree
## Renders the game in a real window and saves screenshots: the loading screen,
## the player next to Mira (speech bubble showing), the town square, and the chat
## box open. Needs a display, so run it without --headless:
##     godot --path interactive-npc -s res://tests/smoke/screenshots.gd -- <output folder>

var _out := "user://screenshots"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		_out = args[0]
	DirAccess.make_dir_recursive_absolute(_out)
	root.size = Vector2i(ProjectSettings.get_setting("display/window/size/viewport_width"), ProjectSettings.get_setting("display/window/size/viewport_height"))

	var world: Node = load("res://game/world.tscn").instantiate()
	root.add_child(world)
	await _settle(10)
	await _shot("1_loading")
	while not world._started:
		await process_frame

	var player: CharacterBody2D = world._player
	player.global_position = Vector2(800, 560)
	await _settle(40)
	await _shot("2_square")

	var mira: Node = world._npcs[0]
	player.global_position = mira.global_position + Vector2(45, 40)
	await _settle(40)
	await _shot("3_near_mira")

	world._open_chat(mira)
	await _settle(20)
	await _shot("4_chat")
	quit()


func _settle(frames: int) -> void:
	for i in frames:
		await process_frame


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var path := _out.path_join(name + ".png")
	root.get_texture().get_image().save_png(path)
	print("saved ", path)
