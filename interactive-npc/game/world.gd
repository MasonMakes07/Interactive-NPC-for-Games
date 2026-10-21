extends Node2D
## A rough little town to walk around in and talk to NPCs.
##   WASD / arrows: move      E: talk to the NPC you're next to
##   Esc or "Leave": end the conversation      F3: show the prompt the model saw
## The model loads when the game starts; you can't move until it's ready.
## NPCs can hand out items and tasks (demo/demo_game.gd); the top bar shows yours.

const Player := preload("res://game/player.gd")
const NPC := preload("res://game/npc.gd")
const DialogueUI := preload("res://addons/npc_dialogue/ui/dialogue_ui.gd")
const DebugOverlay := preload("res://addons/npc_dialogue/ui/debug_overlay.gd")
const DemoGame := preload("res://demo/demo_game.gd")

const WORLD_SIZE := Vector2(1600, 1000)

var _game := DemoGame.new()
var _player: CharacterBody2D
var _npcs: Array[Node] = []
var _talk_hint: Label
var _hud: Label
var _ui_layer: CanvasLayer
var _chats := {}  # npc id -> DialogueUI, kept so each NPC's chat log survives
var _active_chat: Node
var _loading: Control
var _loading_label: Label
var _retry: Button
var _started := false


func _ready() -> void:
	_game.connect_to(NPCDialogue)
	_build_town()
	_spawn_npc("res://data/characters/mira.json", Vector2(390, 400), Color(0.85, 0.45, 0.25))
	_spawn_npc("res://data/characters/tobin.json", Vector2(1190, 400), Color(0.55, 0.75, 0.35))
	_spawn_player(Vector2(800, 680))
	_build_ui()
	NPCDialogue.status_changed.connect(_on_status_changed)
	_on_status_changed(NPCDialogue.status, NPCDialogue.status_message)


func _process(_delta: float) -> void:
	var npc := _npc_in_reach()
	_talk_hint.visible = _started and _active_chat == null and npc != null
	if _talk_hint.visible:
		_talk_hint.text = "[E] Talk to %s" % npc.character.display_name
		_talk_hint.position = npc.global_position + Vector2(-80, -70)


func _unhandled_input(event: InputEvent) -> void:
	if not _started or _active_chat != null:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_E:
		var npc := _npc_in_reach()
		if npc:
			_open_chat(npc)
			get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	# Esc ends the conversation, unless the NPC is mid-reply (then Esc cancels the reply).
	if _active_chat != null and event.is_action_pressed("ui_cancel") and not _active_chat.is_thinking():
		_active_chat.leave()
		get_viewport().set_input_as_handled()


# --- Talking ------------------------------------------------------------------

func _npc_in_reach() -> Node:
	var best: Node = null
	for npc in _npcs:
		if npc.can_talk_from(_player.global_position):
			if best == null or npc.global_position.distance_to(_player.global_position) < best.global_position.distance_to(_player.global_position):
				best = npc
	return best


func _open_chat(npc: Node) -> void:
	_player.frozen = true
	var ui: Node = _chats.get(npc.character.id)
	if ui == null:
		ui = DialogueUI.new()
		ui.character = npc.character
		ui.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		ui.offset_left = 40
		ui.offset_right = -40
		ui.offset_top = -330
		ui.offset_bottom = -20
		ui.left.connect(_close_chat)
		_ui_layer.add_child(ui)  # its _ready greets the player
		_chats[npc.character.id] = ui
	else:
		ui.show()
		ui.start_conversation()
	_active_chat = ui
	ui.focus_input.call_deferred()


func _close_chat() -> void:
	if _active_chat == null:
		return
	_active_chat.hide()
	_active_chat = null
	_player.frozen = false


# --- Loading ------------------------------------------------------------------

func _on_status_changed(status: int, message: String) -> void:
	if _started:
		return  # once playing, connection problems show in the chat box instead
	match status:
		NPCDialogue.Status.READY:
			_started = true
			_loading.hide()
			_player.frozen = false
		NPCDialogue.Status.ERROR:
			_loading_label.text = message
			_loading_label.modulate = Color(1, 0.5, 0.5)
			_retry.show()
		_:
			_loading_label.text = message if not message.is_empty() else "Loading..."
			_loading_label.modulate = Color.WHITE
			_retry.hide()


# --- Building the world --------------------------------------------------------

func _build_town() -> void:
	var ground := ColorRect.new()
	ground.color = Color(0.36, 0.45, 0.3)
	ground.size = WORLD_SIZE
	add_child(ground)
	var square := ColorRect.new()
	square.color = Color(0.55, 0.5, 0.42)
	square.position = Vector2(500, 450)
	square.size = Vector2(600, 330)
	add_child(square)

	# Buildings and the town wall block movement.
	_add_block(Rect2(250, 200, 280, 160), Color(0.3, 0.3, 0.33), "Mira's Forge")
	_add_block(Rect2(1050, 200, 300, 160), Color(0.45, 0.32, 0.2), "The Crooked Lantern")
	_add_block(Rect2(700, 120, 200, 140), Color(0.6, 0.6, 0.55), "Chapel")
	var wall := 24.0
	_add_block(Rect2(0, 0, WORLD_SIZE.x, wall), Color(0.4, 0.38, 0.34))
	_add_block(Rect2(0, WORLD_SIZE.y - wall, WORLD_SIZE.x, wall), Color(0.4, 0.38, 0.34))
	_add_block(Rect2(0, 0, wall, WORLD_SIZE.y), Color(0.4, 0.38, 0.34))
	_add_block(Rect2(WORLD_SIZE.x - wall, 0, wall, WORLD_SIZE.y), Color(0.4, 0.38, 0.34))


func _add_block(rect: Rect2, color: Color, label_text := "") -> void:
	var body := StaticBody2D.new()
	body.position = rect.get_center()
	var shape := CollisionShape2D.new()
	var box := RectangleShape2D.new()
	box.size = rect.size
	shape.shape = box
	body.add_child(shape)
	var visual := ColorRect.new()
	visual.color = color
	visual.size = rect.size
	visual.position = -rect.size / 2
	body.add_child(visual)
	if not label_text.is_empty():
		var label := Label.new()
		label.text = label_text
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.size = rect.size
		label.position = -rect.size / 2
		body.add_child(label)
	add_child(body)


func _spawn_npc(sheet_path: String, at: Vector2, color: Color) -> void:
	var npc := NPC.new()
	npc.sheet_path = sheet_path
	npc.color = color
	npc.position = at
	add_child(npc)
	_npcs.append(npc)


func _spawn_player(at: Vector2) -> void:
	_player = Player.new()
	_player.position = at
	add_child(_player)
	var camera := Camera2D.new()
	camera.limit_left = 0
	camera.limit_top = 0
	camera.limit_right = int(WORLD_SIZE.x)
	camera.limit_bottom = int(WORLD_SIZE.y)
	camera.position_smoothing_enabled = true
	_player.add_child(camera)

	_talk_hint = Label.new()
	_talk_hint.size = Vector2(160, 20)
	_talk_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_talk_hint.add_theme_color_override("font_outline_color", Color.BLACK)
	_talk_hint.add_theme_constant_override("outline_size", 4)
	_talk_hint.z_index = 10
	add_child(_talk_hint)


func _build_ui() -> void:
	_ui_layer = CanvasLayer.new()
	add_child(_ui_layer)

	_hud = Label.new()
	_hud.position = Vector2(16, 10)
	_hud.add_theme_color_override("font_outline_color", Color.BLACK)
	_hud.add_theme_constant_override("outline_size", 4)
	_ui_layer.add_child(_hud)
	_game.changed.connect(_refresh_hud)
	_refresh_hud()

	_loading = ColorRect.new()
	_loading.color = Color(0.08, 0.08, 0.1)
	_loading.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui_layer.add_child(_loading)
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 16)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	_loading.add_child(box)
	var title := Label.new()
	title.text = "Eastwatch"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 40)
	box.add_child(title)
	_loading_label = Label.new()
	_loading_label.text = "Loading..."
	_loading_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_loading_label)
	_retry = Button.new()
	_retry.text = "Retry"
	_retry.hide()
	_retry.pressed.connect(NPCDialogue.reconnect)
	box.add_child(_retry)

	add_child(DebugOverlay.new())


func _refresh_hud() -> void:
	var items := ", ".join(_game.player_items) if not _game.player_items.is_empty() else "nothing"
	var quests := ", ".join(_game.player_quests) if not _game.player_quests.is_empty() else "none"
	_hud.text = "You carry: %s     Your tasks: %s\nWASD/arrows: move   E: talk   Esc: leave   F3: prompt" % [items, quests]
