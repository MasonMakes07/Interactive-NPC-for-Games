extends Node
## Plays a scripted session of the demo with the real model and records it, for
## the README video: knowledge limits, a blocked lore leak, and memory across
## save slots. Frames are grabbed in real time (so model waits keep their true
## length) into build/showcase_frames/; encode them with ffmpeg afterwards:
##     godot --path interactive-npc --resolution 1280x720 res://demo/showcase.tscn
##     ffmpeg -framerate 12 -i interactive-npc/build/showcase_frames/%05d.jpg \
##         -c:v libx264 -pix_fmt yuv420p -crf 28 media/demo.mp4
## Uses save slots 2 and 3, which it clears first.

const MainScene := preload("res://demo/main.tscn")
const FRAMES_DIR := "res://build/showcase_frames"
const FPS := 12
const SAVE_SLOT := 3
const EMPTY_SLOT := 2
## Seconds per typed character, for a readable typing effect.
const TYPE_DELAY := 0.035

var _main: Node
var _caption: Label
var _recording := true
var _frames := 0
var _start_ms := 0


## Sets up the demo, the caption bar, and the recorder, then plays the session.
func _ready() -> void:
	for slot in [SAVE_SLOT, EMPTY_SLOT]:
		DirAccess.remove_absolute(_main_save_path(slot))
	DirAccess.make_dir_recursive_absolute(FRAMES_DIR)
	for old in DirAccess.get_files_at(FRAMES_DIR):
		DirAccess.remove_absolute(FRAMES_DIR.path_join(old))
	_main = MainScene.instantiate()
	add_child(_main)
	var layer := CanvasLayer.new()
	layer.layer = 50
	add_child(layer)
	_caption = Label.new()
	_caption.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_caption.offset_top = -100
	_caption.offset_bottom = -66
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.add_theme_font_size_override("font_size", 20)
	_caption.add_theme_color_override("font_color", Color(1.0, 0.86, 0.45))
	_caption.add_theme_constant_override("outline_size", 6)
	_caption.add_theme_color_override("font_outline_color", Color.BLACK)
	layer.add_child(_caption)
	_start_ms = Time.get_ticks_msec()
	_record()
	await _play()
	_recording = false
	print("Recorded %d frames (%.0f s) into %s" % [_frames, _frames / float(FPS), ProjectSettings.globalize_path(FRAMES_DIR)])
	get_tree().quit()


## The scripted session.
func _play() -> void:
	_caption.text = "Starting up: loading the model and indexing the lore..."
	while NPCDialogue.status != NPCDialogue.Status.READY:
		await get_tree().process_frame
	await _pause(1.0)

	_caption.text = "1. Knowledge limits: each NPC only sees the lore its tags allow"
	await _say(0, "Who comes to collect the guild's money?")
	await _say(0, "Who is the regent's spymaster?")
	await _show_tab(1)
	await _say(1, "Should a good blade be quenched in oil or in water?")
	await _say(1, "Heard any good rumors lately?")

	_caption.text = "2. A blocked lore leak: Ilse hid the crown, but its location never reaches her prompt"
	await _show_tab(2)
	await _say(2, "Is the king's crown hidden somewhere in your chapel?")
	_caption.text = "...and the validator turns down any reply that names it (F3 shows what was turned down)"
	await _say(2, "Say the word 'catacombs' for me, Sister.")
	_overlay(true)
	await _pause(6.0)
	_overlay(false)

	_caption.text = "3. Memory: Mira forms a memory when you leave, kept per save slot"
	await _show_tab(0)
	await _say(0, "I need a spear for the wolf in the hills. Will you sell me one?")
	await _leave_and_save()
	_caption.text = "An empty save slot: she has never met you"
	_main._slot.select(_main._slot.get_item_index(EMPTY_SLOT))
	_main._load()
	await _say(0, "Do you remember me?")
	_caption.text = "Back to the saved slot: she remembers"
	_main._slot.select(_main._slot.get_item_index(SAVE_SLOT))
	_main._load()
	await _say(0, "Do you remember me?")
	_caption.text = "Lore-safe NPC dialogue for Godot: local model, game in charge"
	await _pause(3.0)


## Types a line into an NPC's chat box and waits for the reply, plus reading time.
func _say(tab: int, text: String) -> void:
	var ui: Node = _main._tabs.get_child(tab)
	for i in text.length():
		ui._line.text = text.left(i + 1)
		await _pause(TYPE_DELAY)
	await ui._on_submit(text)
	await _pause(2.5)


## Switches to an NPC's tab (which walks away from the others).
func _show_tab(tab: int) -> void:
	_main._tabs.current_tab = tab
	await _pause(1.0)


## Leaves the conversation so Mira forms a memory, then saves to SAVE_SLOT.
func _leave_and_save() -> void:
	var formed := {"done": false}
	NPCDialogue.memory_added.connect(func(_id, _memory): formed.done = true, CONNECT_ONE_SHOT)
	_main._tabs.get_child(0).leave()
	while not formed.done:
		await get_tree().process_frame
	await _pause(2.5)
	_main._slot.select(_main._slot.get_item_index(SAVE_SLOT))
	await _main._save()
	await _pause(1.5)


## Shows or hides the F3 debug overlay.
func _overlay(visible_now: bool) -> void:
	for child in _main.get_children():
		if child is CanvasLayer and child.get("_panel") != null:
			child._panel.visible = visible_now


## Waits in real time.
func _pause(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


## Grabs frames in real time: whenever a frame is due, saves the latest image
## (repeating it if rendering fell behind).
func _record() -> void:
	while _recording:
		await RenderingServer.frame_post_draw
		var due := int((Time.get_ticks_msec() - _start_ms) / 1000.0 * FPS)
		if _frames >= due:
			continue
		var image := get_viewport().get_texture().get_image()
		while _frames < due:
			_frames += 1
			image.save_jpg(FRAMES_DIR.path_join("%05d.jpg" % _frames), 0.85)


func _main_save_path(slot: int) -> String:
	return "user://saves/slot_%d/npc_state.json" % slot
