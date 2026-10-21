extends Node2D
## A little town to walk around in and talk to NPCs.
##   WASD / arrows: move      E: talk to the NPC you're next to
##   Esc or "Leave": end the conversation      F3: show the prompt the model saw
## The model loads in the background when the game starts: after a short title
## card you can walk around (and even start talking) while it loads; the top bar
## shows how loading is going, and a first reply just waits for it.
## NPCs can hand out items and tasks (demo/demo_game.gd); the top bar shows yours.
## Everything is drawn in code (town.gd, building.gd, tree.gd, figure.gd).

const Player := preload("res://game/player.gd")
const NPC := preload("res://game/npc.gd")
const Building := preload("res://game/building.gd")
const TreeScript := preload("res://game/tree.gd")
const Town := preload("res://game/town.gd")
const UITheme := preload("res://game/ui_theme.gd")
const DialogueUI := preload("res://addons/npc_dialogue/ui/dialogue_ui.gd")
const DebugOverlay := preload("res://addons/npc_dialogue/ui/debug_overlay.gd")
const DemoGame := preload("res://demo/demo_game.gd")

const WORLD_SIZE := Vector2(1600, 1000)
const CAMERA_ZOOM := 1.35
## How far the view slides up while chatting, so the NPC shows above the chat box.
const CHAT_CAMERA_SHIFT := 130.0
## How long the title card shows before the player can move.
const TITLE_CARD_SEC := 1.5
const TREES := [
	Vector2(130, 180), Vector2(160, 560), Vector2(110, 760), Vector2(230, 900), Vector2(400, 860),
	Vector2(590, 170), Vector2(1010, 160), Vector2(1470, 170), Vector2(1440, 560), Vector2(1500, 760),
	Vector2(1360, 900), Vector2(1170, 870), Vector2(320, 640), Vector2(1270, 640),
]

var _game := DemoGame.new()
var _entities: Node2D  # y-sorted: lower on screen draws in front
var _player: CharacterBody2D
var _camera: Camera2D
var _npcs: Array[Node] = []
var _talk_hint: Label
var _hud: Label
var _load_status: Label
var _ui_layer: CanvasLayer
var _ui_root: Control
var _chats := {}  # npc id -> DialogueUI, kept so each NPC's chat log survives
var _active_chat: Node
var _loading: Control
var _loading_label: Label
var _retry: Button
## True once the title card is gone and the player can move. The model may still be loading.
var _started := false
var _title_done := false


func _ready() -> void:
	_game.connect_to(NPCDialogue)
	# Late-afternoon light over everything in the world (not the UI).
	var light := CanvasModulate.new()
	light.color = Color(1.0, 0.94, 0.86)
	add_child(light)
	_entities = Node2D.new()
	_entities.y_sort_enabled = true
	_build_town()
	add_child(_entities)
	_spawn_npc("res://data/characters/mira.json", Vector2(330, 405), {
		"body": Color(0.55, 0.22, 0.15), "apron": Color(0.36, 0.26, 0.17),
		"skin": Color(0.9, 0.7, 0.55), "hair": Color(0.16, 0.1, 0.08)})
	_spawn_npc("res://data/characters/tobin.json", Vector2(1260, 405), {
		"body": Color(0.33, 0.48, 0.27), "apron": Color(0.88, 0.85, 0.76),
		"skin": Color(0.96, 0.78, 0.63), "hair": Color(0.62, 0.6, 0.58)})
	_spawn_npc("res://data/characters/ilse.json", Vector2(855, 300), {
		"body": Color(0.86, 0.84, 0.76), "skin": Color(0.95, 0.8, 0.68),
		"hood": Color(0.97, 0.96, 0.93)})
	_spawn_player(Vector2(800, 690))
	_build_ui()
	NPCDialogue.status_changed.connect(_on_status_changed)
	_on_status_changed(NPCDialogue.status, NPCDialogue.status_message)
	get_tree().create_timer(TITLE_CARD_SEC).timeout.connect(func():
		_title_done = true
		_try_start())


func _process(_delta: float) -> void:
	var npc := _npc_in_reach() if _started and _active_chat == null else null
	for other in _npcs:
		if other.highlighted != (other == npc):
			other.highlighted = other == npc
	_talk_hint.visible = npc != null
	if npc:
		_talk_hint.text = "E  Talk to %s" % npc.character.display_name
		_talk_hint.position = npc.global_position + Vector2(-90, 10)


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
		ui.log_min_height = 130
		ui.offset_top = -330
		ui.offset_bottom = -16
		# If the chat box needs more room than this, grow upward. Growing down (the
		# default) pushed the text entry off the bottom of the screen.
		ui.grow_vertical = Control.GROW_DIRECTION_BEGIN
		ui.left.connect(_close_chat)
		_ui_root.add_child(ui)  # its _ready greets the player
		_chats[npc.character.id] = ui
	else:
		ui.show()
		ui.start_conversation()
	_active_chat = ui
	ui.focus_input.call_deferred()
	create_tween().tween_property(_camera, "offset", Vector2(0, CHAT_CAMERA_SHIFT), 0.35).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


func _close_chat() -> void:
	if _active_chat == null:
		return
	_active_chat.hide()
	_active_chat = null
	_player.frozen = false
	create_tween().tween_property(_camera, "offset", Vector2.ZERO, 0.35).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


# --- Loading ------------------------------------------------------------------

func _on_status_changed(status: int, message: String) -> void:
	_load_status.visible = status != NPCDialogue.Status.READY
	_load_status.text = "Waking the townsfolk: %s" % (message if not message.is_empty() else "Loading...")
	_load_status.modulate = Color(1, 0.55, 0.5) if status == NPCDialogue.Status.ERROR else Color(1, 1, 1, 0.75)
	if _started:
		return  # once playing, problems show in the top bar and the chat box
	if status == NPCDialogue.Status.ERROR:
		# Nothing to talk to: stay on the title card so the player sees why.
		_loading_label.text = message
		_loading_label.modulate = Color(1, 0.55, 0.5)
		_retry.show()
	else:
		_loading_label.text = message if not message.is_empty() else "Loading..."
		_loading_label.modulate = Color.WHITE
		_retry.hide()
		_try_start()


## Hides the title card and lets the player move, once it has shown long enough
## and the backend hasn't failed. The model can still be loading.
func _try_start() -> void:
	if _started or not _title_done or NPCDialogue.status == NPCDialogue.Status.ERROR:
		return
	_started = true
	_player.frozen = false
	var fade := create_tween()
	fade.tween_property(_loading, "modulate:a", 0.0, 0.4)
	fade.tween_callback(_loading.hide)


# --- Building the world --------------------------------------------------------

func _build_town() -> void:
	var town := Town.new()
	town.world_size = WORLD_SIZE
	town.paths = [
		PackedVector2Array([Vector2(390, 360), Vector2(390, 420), Vector2(560, 470)]),
		PackedVector2Array([Vector2(1200, 360), Vector2(1200, 420), Vector2(1040, 470)]),
		PackedVector2Array([Vector2(800, 260), Vector2(800, 450)]),
		PackedVector2Array([Vector2(800, 780), Vector2(800, 990)]),
	]
	add_child(town)

	_add_building(Rect2(250, 200, 280, 160), Color(0.45, 0.43, 0.42), Color(0.3, 0.27, 0.27), "Mira's Forge", "forge")
	_add_building(Rect2(1050, 200, 300, 160), Color(0.62, 0.5, 0.36), Color(0.45, 0.22, 0.15), "The Crooked Lantern", "inn")
	_add_building(Rect2(700, 120, 200, 140), Color(0.78, 0.76, 0.7), Color(0.36, 0.38, 0.45), "Chapel of the Dawn Mother", "chapel")
	for i in TREES.size():
		var tree := TreeScript.new()
		tree.position = TREES[i]
		tree.variety = i
		_entities.add_child(tree)

	# Invisible blockers: the town wall (drawn by town.gd, with a gate in the
	# south wall that stays shut for now) and the well.
	var wall := town.wall_thickness
	_add_blocker(Rect2(0, 0, WORLD_SIZE.x, wall))
	_add_blocker(Rect2(0, WORLD_SIZE.y - wall, WORLD_SIZE.x, wall))
	_add_blocker(Rect2(0, 0, wall, WORLD_SIZE.y))
	_add_blocker(Rect2(WORLD_SIZE.x - wall, 0, wall, WORLD_SIZE.y))
	var well := StaticBody2D.new()
	well.position = town.well_at
	var well_shape := CollisionShape2D.new()
	well_shape.shape = CircleShape2D.new()
	well_shape.shape.radius = 26.0
	well.add_child(well_shape)
	add_child(well)
	for prop in town.props:
		var size: Vector2 = Town.PROP_SIZES[prop.kind]
		_add_blocker(Rect2(prop.at - Vector2(size.x / 2.0, size.y), size))


func _add_building(footprint: Rect2, wall_color: Color, roof_color: Color, title: String, kind: String) -> void:
	var building := Building.new()
	building.size = footprint.size
	building.position = Vector2(footprint.get_center().x, footprint.end.y)
	building.wall_color = wall_color
	building.roof_color = roof_color
	building.title = title
	building.kind = kind
	_entities.add_child(building)


func _add_blocker(rect: Rect2) -> void:
	var body := StaticBody2D.new()
	body.position = rect.get_center()
	var shape := CollisionShape2D.new()
	shape.shape = RectangleShape2D.new()
	shape.shape.size = rect.size
	body.add_child(shape)
	add_child(body)


func _spawn_npc(sheet_path: String, at: Vector2, look: Dictionary) -> void:
	var npc := NPC.new()
	npc.sheet_path = sheet_path
	npc.look = look
	npc.position = at
	_entities.add_child(npc)
	_npcs.append(npc)


func _spawn_player(at: Vector2) -> void:
	_player = Player.new()
	_player.position = at
	_entities.add_child(_player)
	var camera := Camera2D.new()
	_camera = camera
	# Ease into the world's edge instead of stopping hard at it.
	camera.limit_smoothed = true
	camera.zoom = Vector2(CAMERA_ZOOM, CAMERA_ZOOM)
	camera.limit_left = 0
	camera.limit_top = 0
	camera.limit_right = int(WORLD_SIZE.x)
	camera.limit_bottom = int(WORLD_SIZE.y)
	camera.position_smoothing_enabled = true
	_player.add_child(camera)

	_talk_hint = Label.new()
	_talk_hint.size = Vector2(180, 20)
	_talk_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_talk_hint.add_theme_font_size_override("font_size", 13)
	_talk_hint.add_theme_color_override("font_color", UITheme.ACCENT.lightened(0.3))
	_talk_hint.add_theme_color_override("font_outline_color", Color(0.1, 0.07, 0.05))
	_talk_hint.add_theme_constant_override("outline_size", 5)
	_talk_hint.z_index = 10
	add_child(_talk_hint)


func _build_ui() -> void:
	_ui_layer = CanvasLayer.new()
	add_child(_ui_layer)
	_ui_root = Control.new()
	_ui_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui_root.theme = UITheme.make()
	_ui_layer.add_child(_ui_root)

	var hud_panel := PanelContainer.new()
	hud_panel.position = Vector2(14, 12)
	_ui_root.add_child(hud_panel)
	var hud_lines := VBoxContainer.new()
	hud_panel.add_child(hud_lines)
	_hud = Label.new()
	_hud.add_theme_font_size_override("font_size", 14)
	hud_lines.add_child(_hud)
	_load_status = Label.new()
	_load_status.add_theme_font_size_override("font_size", 13)
	hud_lines.add_child(_load_status)
	_game.changed.connect(_refresh_hud)
	_refresh_hud()

	_loading = ColorRect.new()
	_loading.color = Color(0.07, 0.05, 0.04)
	_loading.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui_root.add_child(_loading)
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 14)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	_loading.add_child(box)
	var title := Label.new()
	title.text = "Eastwatch"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 56)
	title.add_theme_color_override("font_color", UITheme.ACCENT)
	box.add_child(title)
	var subtitle := Label.new()
	subtitle.text = "a frontier town on the edge of the Ashen Marches"
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.modulate = Color(1, 1, 1, 0.6)
	box.add_child(subtitle)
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
	_hud.text = "You carry: %s\nYour tasks: %s\nWASD move  ·  E talk  ·  Esc leave  ·  F3 prompt" % [items, quests]
