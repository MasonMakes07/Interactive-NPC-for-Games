@tool
extends VBoxContainer
## The editor's "NPC Test Chat" dock: talk to a character sheet without running
## the game, to hear its voice while you edit it. Uses the game's prompt, reply
## format, and checks, talking to Ollama directly. There's no game state, no
## memories, and no embeddings: lore is matched by the names the player uses.
## Save the sheet and press Reload to pick up changes.

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")
const PromptBuilder := preload("res://addons/npc_dialogue/prompt_builder.gd")
const ResponseParser := preload("res://addons/npc_dialogue/response_parser.gd")
const Validator := preload("res://addons/npc_dialogue/validator.gd")
const LoreDB := preload("res://addons/npc_dialogue/lore_db.gd")
const SHEET_EXTENSIONS := ["json", "tres", "res"]

var _picker: OptionButton
var _log: RichTextLabel
var _line: LineEdit
var _send: Button
var _http: HTTPRequest
var _paths: Array[String] = []
var _character: NPCCharacter
var _history: Array = []
var _lore: LoreDB
var _world := ""
var _validator := Validator.new()


## Builds the dock and loads the character sheets.
func _ready() -> void:
	name = "NPC Test Chat"
	custom_minimum_size = Vector2(240, 300)
	var top := HBoxContainer.new()
	add_child(top)
	_picker = OptionButton.new()
	_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_picker.item_selected.connect(_on_pick)
	top.add_child(_picker)
	var reload := Button.new()
	reload.text = "Reload"
	reload.tooltip_text = "Reload character sheets, lore, and settings."
	reload.pressed.connect(_reload)
	top.add_child(reload)

	_log = RichTextLabel.new()
	_log.bbcode_enabled = true
	_log.scroll_following = true
	_log.selection_enabled = true
	_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_log)

	var row := HBoxContainer.new()
	add_child(row)
	_line = LineEdit.new()
	_line.placeholder_text = "Say something..."
	_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_line.text_submitted.connect(_on_send)
	row.add_child(_line)
	_send = Button.new()
	_send.text = "Say"
	_send.pressed.connect(func(): _on_send(_line.text))
	row.add_child(_send)

	_http = HTTPRequest.new()
	add_child(_http)
	_reload()


## Reads a project setting, falling back to the addon's default.
func _setting(key: String) -> Variant:
	return ProjectSettings.get_setting(key, NPCDialogueScript.SETTINGS[key])


## Finds the character sheets and reloads the lore and world summary.
func _reload() -> void:
	_paths.clear()
	_picker.clear()
	var dir: String = _setting("npc_dialogue/characters/dir")
	if DirAccess.dir_exists_absolute(dir):
		for file in DirAccess.get_files_at(dir):
			if file.get_extension().to_lower() in SHEET_EXTENSIONS:
				_paths.append(dir.path_join(file))
	for path in _paths:
		_picker.add_item(path.get_file().get_basename())

	_lore = LoreDB.new()
	var lore_dir: String = _setting("npc_dialogue/lore/dir")
	if not lore_dir.is_empty() and DirAccess.dir_exists_absolute(lore_dir):
		_lore.load_dir(lore_dir)
	var world_path: String = _setting("npc_dialogue/world/summary_path")
	_world = FileAccess.get_file_as_string(world_path).strip_edges() if FileAccess.file_exists(world_path) else ""
	_validator.max_reply_chars = _setting("npc_dialogue/guardrails/max_reply_chars")

	if _paths.is_empty():
		_character = null
		_log.text = "[color=#e06c6c]No character sheets in %s (setting npc_dialogue/characters/dir).[/color]\n" % dir
	else:
		_on_pick(clampi(_picker.selected, 0, _paths.size() - 1))


## Starts a fresh conversation with the chosen character.
func _on_pick(index: int) -> void:
	_picker.select(index)
	_character = NPCCharacter.load_sheet(_paths[index])
	_history.clear()
	_log.clear()
	if _character == null:
		_log.append_text("[color=#e06c6c]Couldn't load %s. See the Output panel.[/color]\n" % _paths[index])
		return
	_log.append_text("[color=#888888](%d lore entries; %s)[/color]\n" % [
		_lore.allowed_entries(_character, []).size(), _setting("npc_dialogue/ollama/model")])
	if not _character.greeting_lines.is_empty():
		var greeting: String = _character.greeting_lines.pick_random()
		_history.append({"role": "assistant", "content": greeting})
		_append(_character.display_name, greeting, "#f0c674")


## Sends the line to Ollama and shows the checked reply.
func _on_send(text: String) -> void:
	text = text.strip_edges()
	if text.is_empty() or _character == null or _send.disabled:
		return
	_line.clear()
	_append("You", text, "#8ab4f8")
	_send.disabled = true

	var found: Dictionary = _lore.rank(PackedFloat32Array(), text, _character, [], _setting("npc_dialogue/lore/top_k"))
	var context := {"world": _world, "lore": found.results.map(func(r): return r.text), "completed_quests": []}
	var budget: int = _setting("npc_dialogue/generation/num_ctx") - _setting("npc_dialogue/generation/num_predict") - NPCDialogueScript.RESERVED_TOKENS
	var prompt := PromptBuilder.build(_character, _history, text, context, budget)
	var body := {
		"model": _setting("npc_dialogue/ollama/model"),
		"messages": prompt.messages,
		"stream": false,
		"format": ResponseParser.SCHEMA,
		"keep_alive": _setting("npc_dialogue/ollama/keep_alive"),
		"options": {
			"temperature": _setting("npc_dialogue/generation/temperature"),
			"num_ctx": _setting("npc_dialogue/generation/num_ctx"),
			"num_predict": _setting("npc_dialogue/generation/num_predict"),
		},
	}
	_http.timeout = _setting("npc_dialogue/ollama/timeout_sec")
	var endpoint: String = _setting("npc_dialogue/ollama/endpoint")
	var err := _http.request(endpoint + "/api/chat", PackedStringArray(["Content-Type: application/json"]),
		HTTPClient.METHOD_POST, JSON.stringify(body))
	if err != OK:
		_note("Couldn't start the request (error %d)." % err, "#e06c6c")
		_send.disabled = false
		return
	var response: Array = await _http.request_completed
	_send.disabled = false

	var data: Variant = JSON.parse_string(response[3].get_string_from_utf8()) if response[1] == 200 else null
	if response[0] != HTTPRequest.RESULT_SUCCESS or not data is Dictionary:
		_note("No reply from Ollama at %s (result %d, HTTP %d). Is it running?" % [endpoint, response[0], response[1]], "#e06c6c")
		return
	var reply := ResponseParser.parse(data.get("message", {}).get("content", ""))
	if not reply.ok:
		_note("Reply didn't parse: %s" % reply.error, "#e06c6c")
		return
	_history.append({"role": "user", "content": prompt.player_text})
	_history.append({"role": "assistant", "content": reply.dialogue})
	_append(_character.display_name, reply.dialogue, "#f0c674")
	var problems := _validator.check(reply.dialogue, _character, {
		"player_text": prompt.player_text, "history": _history, "lore": context.lore,
		"known_texts": _lore.allowed_entries(_character, []).map(func(e): return e.text + " " + " ".join(e.entities + e.aliases)),
		"world": _world,
	})
	var problem_text := "; ".join(problems.map(func(p): return "%s: %s" % [p.check, p.detail]))
	_note("%s, %.1f s%s" % [reply.emotion, data.get("total_duration", 0) / 1e9,
		"  [color=#e06c6c]in game this would be asked again (%s)[/color]" % problem_text if not problems.is_empty() else ""])


## Adds a line of dialogue to the log.
func _append(speaker: String, text: String, color: String) -> void:
	_log.append_text("[b][color=%s]%s:[/color][/b] %s\n" % [color, speaker, text.replace("[", "[lb]")])


## Adds a small gray note to the log.
func _note(text: String, color := "#888888") -> void:
	_log.append_text("[color=%s][font_size=11](%s)[/font_size][/color]\n" % [color, text])
