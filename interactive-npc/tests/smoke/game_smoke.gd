extends SceneTree
## Plays the rough game headless: checks the player can move while the model
## loads, waits for it to load, walks the player up
## to Mira, presses E, says something, gets a reply, and presses Esc to leave.
## Run from the repo root, with Ollama running:
##     godot --headless --path interactive-npc -s res://tests/smoke/game_smoke.gd

var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# Headless runs default to a square screen; use the game's real window size.
	root.size = Vector2i(ProjectSettings.get_setting("display/window/size/viewport_width"), ProjectSettings.get_setting("display/window/size/viewport_height"))
	var world: Node = load("res://game/world.tscn").instantiate()
	root.add_child(world)
	var player: CharacterBody2D = world._player

	var waited := 0.0
	while not world._started and waited < 10.0:
		await create_timer(0.1).timeout
		waited += 0.1
	_check(world._started and waited < 3.0, "title card gone after %.1f s" % waited)
	_check(not player.frozen, "player can move while the model loads")
	# Autoloads can't be named in a SceneTree script; look it up instead.
	var dialogue: Node = root.get_node("NPCDialogue")
	while dialogue.status != dialogue.Status.READY and waited < 60.0:
		await create_timer(0.25).timeout
		waited += 0.25
	_check(dialogue.status == dialogue.Status.READY and not world._load_status.visible, "model loaded and the loading line hidden (%.1f s)" % waited)

	_press(KEY_E)
	_check(world._active_chat == null, "E does nothing away from NPCs")

	var mira: Node = world._npcs[0]
	player.global_position = mira.global_position + Vector2(0, 50)
	await physics_frame
	_press(KEY_E)
	var chat: Node = world._active_chat
	_check(chat != null and chat.character.id == &"mira", "E next to Mira opens her chat")
	_check(player.frozen, "player can't walk while chatting")
	await process_frame
	var screen := root.get_visible_rect()
	var entry: Rect2 = chat._line.get_global_rect()
	_check(screen.encloses(entry) and entry.size.y > 0, "the text entry is on screen (%s inside %s)" % [entry, screen])
	_check(chat._line.has_focus(), "the text entry has focus, ready to type")

	chat._on_submit("What do you do here?")
	while chat.is_thinking():
		await create_timer(0.1).timeout
	var log_text: String = chat._log.get_parsed_text()
	print("   chat log:\n" + log_text.indent("     "))
	_check(log_text.contains("You: What do you do here?") and log_text.count("Mira:") >= 2, "Mira greeted and replied")

	_press(KEY_ESCAPE)
	_check(world._active_chat == null and not chat.visible, "Esc closes the chat")
	_check(not player.frozen, "player can move again")

	print("\n%s" % ("FAILED: %d check(s)" % _failures if _failures else "ALL CHECKS PASSED"))
	quit(_failures)


func _press(keycode: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	root.push_input(event)
	var release := event.duplicate()
	release.pressed = false
	root.push_input(release)


func _check(condition: bool, label: String) -> void:
	print(("PASS  " if condition else "FAIL  ") + label)
	if not condition:
		_failures += 1
