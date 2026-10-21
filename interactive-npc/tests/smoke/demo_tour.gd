extends SceneTree
## A self-playing tour of the game for a demo video: walks the player around,
## types at human speed, and captions each beat (knowledge limits, a blocked lore
## leak, memory). Everything is live: the replies come from the model as you
## watch, so each run differs. Needs a display and Ollama, so run it without --headless:
##     godot --path interactive-npc -s res://tests/smoke/demo_tour.gd
## Record the window with OBS, or pass --frames=<folder> to save frames on a
## real-time clock (10 a second), then make a GIF from them:
##     python interactive-npc/tests/smoke/frames_to_gif.py <folder> docs/demo.gif

const UITheme := preload("res://game/ui_theme.gd")
const FRAME_EVERY_MS := 100
const FRAME_SCALE := 0.7
const TYPING_SEC_PER_CHAR := 0.05
const REPO := "github.com/MasonMakes07/Interactive-NPC-for-Games"

var _world: Node
var _player: CharacterBody2D
var _dialogue: Node
var _caption: Label
var _caption_panel: PanelContainer
var _last_result := {}
var _last_memory := ""
var _frames_dir := ""
var _frame_times: Array[int] = []
var _next_frame_ms := 0
var _start_ms := 0


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--frames="):
			_frames_dir = arg.get_slice("=", 1)
	_run.call_deferred()


func _process(_delta: float) -> bool:
	if not _frames_dir.is_empty() and _start_ms > 0 and Time.get_ticks_msec() >= _next_frame_ms:
		_next_frame_ms = Time.get_ticks_msec() + FRAME_EVERY_MS
		_save_frame()
	return false


func _run() -> void:
	root.size = Vector2i(ProjectSettings.get_setting("display/window/size/viewport_width"), ProjectSettings.get_setting("display/window/size/viewport_height"))
	if not _frames_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(_frames_dir)
	_dialogue = root.get_node("NPCDialogue")
	_dialogue.turn_finished.connect(func(_npc_id, _prompt, result): _last_result = result)
	_dialogue.memory_added.connect(func(_npc_id, memory): _last_memory = memory.text)
	_world = load("res://game/world.tscn").instantiate()
	root.add_child(_world)
	_player = _world._player
	_build_caption()
	_start_ms = Time.get_ticks_msec()

	_say("Eastwatch: a Godot 4 town whose NPCs talk through a local LLM.\nqwen3 4B on Ollama. No cloud, no API keys.")
	while not _world._started:
		await process_frame
	await _wait(1.5)
	_say("The model loads in the background, so you can walk around right away.")
	var mira: Node = _world._npcs[0]
	var ilse: Node = _world._npcs[2]
	await _walk_to([Vector2(700, 660), Vector2(480, 640), Vector2(380, 480), mira.global_position + Vector2(0, 50)])
	while _dialogue.status != _dialogue.Status.READY:
		await process_frame

	_say("Each NPC has a character sheet, and sees only the lore its tags allow.")
	var chat := await _open_chat()
	await _ask(chat, "What do you do here?")
	_say("A blacksmith doesn't know royal secrets. She says so instead of inventing an answer.")
	await _ask(chat, "Where is the king's crown hidden?")
	await _wait(2.0)
	_say("Leaving ends the conversation, and Mira writes herself a memory of it.")
	await _wait(1.0)
	_last_memory = ""
	_press(KEY_ESCAPE)
	var waited := 0.0
	while _last_memory.is_empty() and waited < 15.0:
		await _wait(0.1)
		waited += 0.1
	if not _last_memory.is_empty():
		_say("Mira will remember: \"%s\"" % _last_memory)
	await _walk_to([mira.global_position + Vector2(140, 70), Vector2(800, 450), ilse.global_position + Vector2(0, 50)])

	_say("Sister Ilse's sheet marks where the crown is hidden as never_reveal: it's never in\nher prompt, and the validator stops any reply that names it, even mid-sentence.")
	chat = await _open_chat()
	await _ask(chat, "Is the crown down in the catacombs beneath the chapel?")
	var blocked: Array = _last_result.get("rejected_replies", []).filter(func(r): return r.problems.any(func(p): return p.check == "never_reveal"))
	if not blocked.is_empty():
		_say("Her first try named a forbidden place, so it was stopped and asked again.\nThe player never saw it. F3 shows what the validator turned down.")
		await _wait(1.5)
		_press(KEY_F3)
		await _wait(5.0)
		_press(KEY_F3)
	else:
		_say("Nothing to leak: the hiding place was never in her prompt.")
		await _wait(3.0)
	_press(KEY_ESCAPE)
	await _wait(0.5)

	_say("Back to Mira. Memories are kept per save slot and recalled by relevance,\nrecency, and importance.")
	await _walk_to([Vector2(800, 450), mira.global_position + Vector2(140, 70), mira.global_position + Vector2(0, 50)])
	chat = await _open_chat()
	await _ask(chat, "Remember what I asked you last time?")
	await _wait(2.5)
	_say("Local, free, and lore-safe.\n" + REPO)
	await _wait(4.0)

	if not _frames_dir.is_empty():
		var file := FileAccess.open(_frames_dir.path_join("times.json"), FileAccess.WRITE)
		file.store_string(JSON.stringify(_frame_times))
		file.close()
		print("Saved %d frames to %s" % [_frame_times.size(), _frames_dir])
	quit()


## Opens the chat with the NPC in reach (as if pressing E) and waits for the greeting.
func _open_chat() -> Node:
	_press(KEY_E)
	await _wait(1.2)
	return _world._active_chat


## Types `text` into the chat a letter at a time, sends it, and waits for the reply.
func _ask(chat: Node, text: String) -> void:
	var line: LineEdit = chat._line
	for i in text.length() + 1:
		line.text = text.left(i)
		line.caret_column = i
		await _wait(TYPING_SEC_PER_CHAR + randf() * 0.04)
	await _wait(0.3)
	chat._on_submit(line.text)
	await process_frame
	while chat.is_thinking():
		await process_frame
	await _wait(2.5)  # time to read it


## Walks the player through `points` by holding the arrow keys, like a player would.
func _walk_to(points: Array) -> void:
	for point in points:
		var target: Vector2 = point
		var stuck_time := 0.0
		var last := _player.global_position
		while _player.global_position.distance_to(target) > 6.0:
			var direction := (target - _player.global_position).normalized()
			_hold("ui_left", "ui_right", direction.x)
			_hold("ui_up", "ui_down", direction.y)
			await physics_frame
			stuck_time = stuck_time + get_physics_frame_time() if _player.global_position.distance_to(last) < 0.5 else 0.0
			last = _player.global_position
			if stuck_time > 0.6:
				_player.global_position = target  # caught on something; don't stall the video
	for action in ["ui_left", "ui_right", "ui_up", "ui_down"]:
		Input.action_release(action)
	await _wait(0.3)


func _hold(negative: String, positive: String, amount: float) -> void:
	if amount > 0.05:
		Input.action_press(positive, amount)
		Input.action_release(negative)
	elif amount < -0.05:
		Input.action_press(negative, -amount)
		Input.action_release(positive)
	else:
		Input.action_release(negative)
		Input.action_release(positive)


func get_physics_frame_time() -> float:
	return 1.0 / Engine.physics_ticks_per_second


func _press(keycode: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	root.push_input(event)
	var release := event.duplicate()
	release.pressed = false
	root.push_input(release)


func _wait(seconds: float) -> void:
	await create_timer(seconds).timeout


func _say(text: String) -> void:
	# Wrap long lines (a memory can run long) so the caption stays on screen.
	var lines: Array[String] = []
	for paragraph in text.split("\n"):
		var line := ""
		for word in paragraph.split(" "):
			if not line.is_empty() and line.length() + word.length() > 90:
				lines.append(line)
				line = ""
			line += (" " if not line.is_empty() else "") + word
		lines.append(line)
	_caption.text = "\n".join(lines)
	_caption_panel.modulate.a = 0.0
	_caption_panel.create_tween().tween_property(_caption_panel, "modulate:a", 1.0, 0.25)


## A caption bar along the top of the screen, above the game but below F3's panel.
func _build_caption() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 50
	root.add_child(layer)
	var holder := Control.new()
	holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.theme = UITheme.make()
	layer.add_child(holder)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_TOP_WIDE)
	center.offset_top = 92
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(center)
	_caption_panel = PanelContainer.new()
	center.add_child(_caption_panel)
	_caption = Label.new()
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.add_theme_font_size_override("font_size", 20)
	_caption.add_theme_color_override("font_color", UITheme.ACCENT.lightened(0.25))
	_caption_panel.add_child(_caption)


func _save_frame() -> void:
	var image := root.get_texture().get_image()
	image.resize(int(image.get_width() * FRAME_SCALE), int(image.get_height() * FRAME_SCALE), Image.INTERPOLATE_BILINEAR)
	var path := _frames_dir.path_join("frame_%05d.png" % _frame_times.size())
	_frame_times.append(Time.get_ticks_msec() - _start_ms)
	WorkerThreadPool.add_task(func(): image.save_png(path))
