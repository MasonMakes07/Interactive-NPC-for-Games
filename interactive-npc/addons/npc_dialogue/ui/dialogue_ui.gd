extends PanelContainer
## Minimal chat box for talking to one NPC: a log, a status line, and a text input.
## Input is locked while the NPC is thinking. Press Esc to cancel a reply.

@export var character: NPCCharacter
## Passed to NPCDialogue.talk each turn (trust, game_state, ...).
var context := {}

var _log: RichTextLabel
var _status: Label
var _line: LineEdit
var _send: Button
var _thinking := false
var _thinking_time := 0.0


func _ready() -> void:
	if character == null:
		push_error("DialogueUI needs a character.")
		return
	_build()
	NPCDialogue.status_changed.connect(_on_status_changed)
	_on_status_changed(NPCDialogue.status, NPCDialogue.status_message)
	var greeting := NPCDialogue.greet(character)
	if not greeting.is_empty():
		_append(character.display_name, greeting, "#f0c674")
	focus_input()


func focus_input() -> void:
	if _line and is_visible_in_tree():
		_line.grab_focus()


func _process(delta: float) -> void:
	if _thinking:
		_thinking_time += delta
		_status.text = "%s is thinking%s" % [character.display_name, ".".repeat(int(_thinking_time * 3.0) % 4)]


func _input(event: InputEvent) -> void:
	if _thinking and event.is_action_pressed("ui_cancel"):
		NPCDialogue.cancel(character.id)
		get_viewport().set_input_as_handled()


func _build() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)

	var title := Label.new()
	title.text = character.display_name
	title.add_theme_font_size_override("font_size", 22)
	box.add_child(title)

	_log = RichTextLabel.new()
	_log.bbcode_enabled = true
	_log.scroll_following = true
	_log.selection_enabled = true
	_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log.custom_minimum_size = Vector2(0, 240)
	box.add_child(_log)

	_status = Label.new()
	_status.modulate = Color(1, 1, 1, 0.7)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_status)

	var row := HBoxContainer.new()
	box.add_child(row)
	_line = LineEdit.new()
	_line.placeholder_text = "Say something to %s..." % character.display_name
	_line.max_length = 300
	_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_line.text_submitted.connect(_on_submit)
	row.add_child(_line)
	_send = Button.new()
	_send.text = "Say"
	_send.pressed.connect(func(): _on_submit(_line.text))
	row.add_child(_send)


func _on_submit(text: String) -> void:
	text = text.strip_edges()
	if text.is_empty() or _thinking:
		return
	_line.clear()
	_append("You", text, "#8ab4f8")
	_set_thinking(true)

	var res: Dictionary = await NPCDialogue.talk(character, text, context)

	_set_thinking(false)
	if res.ok:
		_append(character.display_name, res.text, "#f0c674")
		_log.append_text("[color=#888888][font_size=12](%.1f s)[/font_size][/color]\n" % (res.stats.total_ms / 1000.0))
	elif res.error == "cancelled":
		_log.append_text("[color=#888888](%s didn't answer.)[/color]\n" % character.display_name)
	else:
		_log.append_text("[color=#e06c6c]%s[/color]\n" % _escape(res.error))
	focus_input()


func _set_thinking(on: bool) -> void:
	_thinking = on
	_thinking_time = 0.0
	_line.editable = not on
	_send.disabled = on
	if not on:
		_on_status_changed(NPCDialogue.status, NPCDialogue.status_message)


func _on_status_changed(status: int, message: String) -> void:
	if _thinking:
		return
	_status.text = message
	_status.modulate = Color(1, 0.45, 0.45) if status == NPCDialogue.Status.ERROR else Color(1, 1, 1, 0.7)


func _append(speaker: String, text: String, color: String) -> void:
	_log.append_text("[b][color=%s]%s:[/color][/b] %s\n" % [color, speaker, _escape(text)])


func _escape(text: String) -> String:
	return text.replace("[", "[lb]")
