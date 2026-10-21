extends PanelContainer
## Minimal chat box for talking to one NPC: a log, a status line, and a text input.
## Input is locked while the NPC is thinking. Press Esc to cancel a reply.
## Replies stream in word by word below the log; the checked final line (or a
## fallback line, if the reply failed a check) then takes their place.
## "Leave" ends the conversation, and the NPC forms a memory of it; typing again
## starts a new conversation with a fresh greeting.

## Emitted when the player leaves the conversation (Leave button or leave()).
signal left

@export var character: NPCCharacter
## Smallest height of the chat log, in pixels. Lower it to fit a smaller box.
@export var log_min_height := 240
## Passed to NPCDialogue.talk each turn (trust, game_state, ...).
var context := {}

## Placeholder portrait colors until there's real art or animation per emotion.
const EMOTION_COLORS := {
	"neutral": Color(0.42, 0.44, 0.5),
	"happy": Color(0.3, 0.62, 0.35),
	"angry": Color(0.75, 0.25, 0.2),
	"sad": Color(0.3, 0.4, 0.7),
	"suspicious": Color(0.62, 0.5, 0.18),
	"afraid": Color(0.55, 0.35, 0.65),
	"amused": Color(0.85, 0.58, 0.2),
}

var _portrait: ColorRect
var _emotion_label: Label
var _log: RichTextLabel
var _streaming: Label
var _status: Label
var _line: LineEdit
var _send: Button
var _leave: Button
var _thinking := false
var _thinking_time := 0.0
## True when there's no conversation going, so the next line starts one with a greeting.
var _away := true


func _ready() -> void:
	if character == null:
		push_error("DialogueUI needs a character.")
		return
	_build()
	NPCDialogue.status_changed.connect(_on_status_changed)
	NPCDialogue.reply_partial.connect(_on_reply_partial)
	_on_status_changed(NPCDialogue.status, NPCDialogue.status_message)
	NPCDialogue.memory_added.connect(func(npc_id, memory):
		if npc_id == character.id:
			_log.append_text("[color=#888888][i](%s will remember: %s)[/i][/color]\n" % [character.display_name, _escape(memory.text)]))
	NPCDialogue.state_loaded.connect(func():
		_away = true
		_log.append_text("[color=#888888](Save loaded. Type to start a conversation.)[/color]\n"))
	_greet()
	focus_input()


## Ends the conversation, as if the player walked away. The NPC forms a memory of it.
func leave() -> void:
	if not _away:
		_away = true
		_log.append_text("[color=#888888](You walk away.)[/color]\n")
		NPCDialogue.end_conversation(character)
	left.emit()


## Starts a conversation if there isn't one (the NPC greets you), and focuses the input.
func start_conversation() -> void:
	if _away:
		_greet()
	focus_input()


func is_thinking() -> bool:
	return _thinking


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

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	box.add_child(header)
	_portrait = ColorRect.new()
	_portrait.custom_minimum_size = Vector2(64, 64)
	_portrait.color = EMOTION_COLORS.neutral
	header.add_child(_portrait)
	var initial := Label.new()
	initial.text = character.display_name.left(1)
	initial.set_anchors_preset(Control.PRESET_FULL_RECT)
	initial.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	initial.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	initial.add_theme_font_size_override("font_size", 32)
	_portrait.add_child(initial)

	var names := VBoxContainer.new()
	names.alignment = BoxContainer.ALIGNMENT_CENTER
	header.add_child(names)
	var title := Label.new()
	title.text = character.display_name
	title.add_theme_font_size_override("font_size", 22)
	names.add_child(title)
	_emotion_label = Label.new()
	_emotion_label.text = "Neutral"
	_emotion_label.modulate = Color(1, 1, 1, 0.7)
	names.add_child(_emotion_label)

	_log = RichTextLabel.new()
	_log.bbcode_enabled = true
	_log.scroll_following = true
	_log.selection_enabled = true
	_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log.custom_minimum_size = Vector2(0, log_min_height)
	box.add_child(_log)

	_streaming = Label.new()
	_streaming.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_streaming.modulate = Color(0.94, 0.78, 0.45, 0.85)
	_streaming.visible = false
	box.add_child(_streaming)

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
	_leave = Button.new()
	_leave.text = "Leave"
	_leave.tooltip_text = "End the conversation. %s will remember it." % character.display_name
	_leave.pressed.connect(leave)
	row.add_child(_leave)


func _greet() -> void:
	_away = false
	var greeting := NPCDialogue.greet(character)
	if not greeting.is_empty():
		_append(character.display_name, greeting, "#f0c674")


func _on_submit(text: String) -> void:
	text = text.strip_edges()
	if text.is_empty() or _thinking:
		return
	_line.clear()
	if _away:
		_greet()
	_append("You", text, "#8ab4f8")
	_set_thinking(true)

	var started_ms := Time.get_ticks_msec()
	var res: Dictionary = await NPCDialogue.talk(character, text, context)

	_streaming.visible = false
	_set_thinking(false)
	if res.ok:
		_append(character.display_name, res.text, "#f0c674")
		if res.action != null:
			_log.append_text("[color=#7fc97f](%s: %s)[/color]\n" % [character.display_name, _escape(NPCDialogue.describe_action(res.action))])
		_set_emotion(res.emotion)
		var note := ", fallback line" if res.fallback else (", retried" if res.attempts > 1 else "")
		_log.append_text("[color=#888888][font_size=12](first words %.1f s, done %.1f s%s)[/font_size][/color]\n" % [
			res.stats.first_words_ms / 1000.0, (Time.get_ticks_msec() - started_ms) / 1000.0, note])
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
	_leave.disabled = on
	if not on:
		_on_status_changed(NPCDialogue.status, NPCDialogue.status_message)


## Shows the words of a reply still arriving; "" hides them (a check failed).
func _on_reply_partial(npc_id: StringName, text: String) -> void:
	if npc_id != character.id or not _thinking:
		return
	_streaming.text = "%s: %s" % [character.display_name, text]
	_streaming.visible = not text.is_empty()


func _on_status_changed(status: int, message: String) -> void:
	if _thinking:
		return
	_status.text = message
	_status.modulate = Color(1, 0.45, 0.45) if status == NPCDialogue.Status.ERROR else Color(1, 1, 1, 0.7)


func _set_emotion(emotion: String) -> void:
	_emotion_label.text = emotion.capitalize()
	create_tween().tween_property(_portrait, "color", EMOTION_COLORS.get(emotion, EMOTION_COLORS.neutral), 0.25)


func _append(speaker: String, text: String, color: String) -> void:
	_log.append_text("[b][color=%s]%s:[/color][/b] %s\n" % [color, speaker, _escape(text)])


func _escape(text: String) -> String:
	return text.replace("[", "[lb]")
