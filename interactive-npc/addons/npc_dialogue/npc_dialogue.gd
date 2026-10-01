extends Node
## Autoload "NPCDialogue": the addon's entry point.
## Queues chat requests (Ollama generates one reply at a time), keeps short-term
## history per NPC, builds each prompt with PromptBuilder, and reports whether the
## model backend is ready.
##
## Usage:
##     var mira := NPCCharacter.from_json("res://data/characters/mira.json")
##     var greeting := NPCDialogue.greet(mira)
##     var res: Dictionary = await NPCDialogue.talk(mira, "Hello")
##     if res.ok: print(res.text, " ", res.emotion) else: print(res.error)

signal status_changed(status: int, message: String)
signal reply_received(npc_id: StringName, text: String)
signal request_failed(npc_id: StringName, error: String)
## Emitted after every turn with the prompt that was sent (see PromptBuilder.build)
## and the result. The debug overlay listens to this.
signal turn_finished(npc_id: StringName, prompt: Dictionary, result: Dictionary)
## Emitted when the game marks a quest or key story event complete.
signal quest_completed(quest_id: String)

enum Status { CONNECTING, READY, ERROR }

const OllamaProvider := preload("res://addons/npc_dialogue/providers/ollama_provider.gd")
const PromptBuilder := preload("res://addons/npc_dialogue/prompt_builder.gd")
const ResponseParser := preload("res://addons/npc_dialogue/response_parser.gd")
const LoreDB := preload("res://addons/npc_dialogue/lore_db.gd")

## Project settings and their defaults. Edit them in Project > Project Settings
## (turn on "Advanced Settings") under "Npc Dialogue".
const SETTINGS := {
	"npc_dialogue/ollama/endpoint": "http://127.0.0.1:11434",
	"npc_dialogue/ollama/model": "qwen3:4b-instruct",
	"npc_dialogue/ollama/keep_alive": "30m",
	"npc_dialogue/ollama/timeout_sec": 30.0,
	"npc_dialogue/generation/temperature": 0.8,
	"npc_dialogue/generation/num_ctx": 4096,
	# Room for about 80 tokens of dialogue plus the JSON around it.
	"npc_dialogue/generation/num_predict": 120,
	"npc_dialogue/conversation/history_turns": 6,
	"npc_dialogue/world/summary_path": "res://data/world.txt",
	"npc_dialogue/lore/dir": "res://data/lore",
	"npc_dialogue/lore/embed_model": "nomic-embed-text",
	# nomic-embed-text expects these task prefixes; other models may want none.
	"npc_dialogue/lore/document_prefix": "search_document: ",
	"npc_dialogue/lore/query_prefix": "search_query: ",
	"npc_dialogue/lore/top_k": 4,
	"npc_dialogue/lore/min_similarity": 0.6,
	"npc_dialogue/lore/relative_margin": 0.08,
	"npc_dialogue/lore/query_timeout_sec": 1.0,
}
const EMBEDDING_CACHE_PATH := "user://npc_dialogue/embedding_cache.json"
## Context-window tokens held back as a safety margin, since token counts are estimates.
const RESERVED_TOKENS := 64
## One try plus one retry when the reply doesn't parse; then a fallback line.
const MAX_ATTEMPTS := 2

var status: int = Status.CONNECTING
var status_message := ""
## The model backend. Defaults to Ollama; set it before this node enters the tree
## to use another one (tests use MockProvider).
var provider: Node
## Shared description of the world, added to every NPC's prompt.
## Loaded from the world/summary_path setting; games can also set it directly.
var world_summary := ""
## World facts, searched each turn for what this NPC knows. Loaded from the lore/dir setting.
var lore: LoreDB
## Where lore embeddings are cached. Set before this node enters the tree; tests use "".
var embedding_cache_path := EMBEDDING_CACHE_PATH

var _history := {}  # npc_id -> Array of {role, content}
var _completed_quests := {}  # quest id -> true
var _queue: Array[Request] = []
var _current: Request
var _busy := false


class Request:
	signal finished(result: Dictionary)
	var character: NPCCharacter
	var player_text: String
	var context: Dictionary
	var done := false
	var result: Dictionary


func _ready() -> void:
	var summary_path: String = setting("npc_dialogue/world/summary_path")
	if not summary_path.is_empty() and FileAccess.file_exists(summary_path):
		world_summary = FileAccess.get_file_as_string(summary_path).strip_edges()

	lore = LoreDB.new()
	lore.embed_model = setting("npc_dialogue/lore/embed_model")
	lore.document_prefix = setting("npc_dialogue/lore/document_prefix")
	lore.query_prefix = setting("npc_dialogue/lore/query_prefix")
	lore.min_similarity = setting("npc_dialogue/lore/min_similarity")
	lore.relative_margin = setting("npc_dialogue/lore/relative_margin")
	lore.query_timeout_sec = setting("npc_dialogue/lore/query_timeout_sec")
	lore.cache_path = embedding_cache_path
	var lore_dir: String = setting("npc_dialogue/lore/dir")
	if not lore_dir.is_empty():
		for problem in lore.load_dir(lore_dir):
			push_warning(problem)

	if provider == null:
		var ollama := OllamaProvider.new()
		ollama.endpoint = setting("npc_dialogue/ollama/endpoint")
		ollama.model = setting("npc_dialogue/ollama/model")
		ollama.keep_alive = setting("npc_dialogue/ollama/keep_alive")
		ollama.timeout_sec = setting("npc_dialogue/ollama/timeout_sec")
		provider = ollama
	add_child(provider)
	# Check the backend and load the model now, so the first reply isn't slow.
	_pump()


## Sends the player's line to an NPC and waits for the reply.
## `context` is passed to PromptBuilder.build (trust, game_state, lore, memories).
## Returns {ok, error, text, emotion, relationship_delta, fallback, attempts,
## raw_replies, stats}. `fallback` is true when the model's reply never parsed and
## `text` is one of the character's fallback lines instead.
## Also emits reply_received or request_failed.
func talk(character: NPCCharacter, player_text: String, context := {}) -> Dictionary:
	var req := Request.new()
	req.character = character
	req.player_text = player_text
	req.context = context
	_queue.append(req)
	_pump()
	if not req.done:
		await req.finished
	return req.result


## Picks one of the NPC's hand-written greetings and adds it to the conversation
## history, so the model continues in the same voice. Returns "" if there are none.
func greet(character: NPCCharacter) -> String:
	if character.greeting_lines.is_empty():
		return ""
	var line: String = character.greeting_lines.pick_random()
	var history: Array = _history.get(character.id, [])
	history.append({"role": "assistant", "content": line})
	_history[character.id] = history
	return line


## Drops queued requests for this NPC and aborts its reply in progress.
func cancel(npc_id: StringName) -> void:
	for req in _queue.duplicate():
		if req.character.id == npc_id:
			_queue.erase(req)
			_finish(req, {"ok": false, "error": "cancelled"})
	if _current and _current.character.id == npc_id:
		provider.cancel()


func clear_history(npc_id: StringName) -> void:
	_history.erase(npc_id)


## Marks a quest or key story event as done. From the next reply on, every NPC's
## prompt includes the story progression facts it unlocks for them.
func complete_quest(quest_id: String) -> void:
	if _completed_quests.has(quest_id):
		return
	_completed_quests[quest_id] = true
	quest_completed.emit(quest_id)


func is_quest_complete(quest_id: String) -> bool:
	return _completed_quests.has(quest_id)


## The completed quest ids. Save these with the game and restore them with set_completed_quests().
func get_completed_quests() -> Array[String]:
	var result: Array[String] = []
	result.assign(_completed_quests.keys())
	return result


func set_completed_quests(quest_ids: Array) -> void:
	_completed_quests.clear()
	for quest_id in quest_ids:
		_completed_quests[str(quest_id)] = true


func setting(key: String) -> Variant:
	return ProjectSettings.get_setting(key, SETTINGS[key])


## Works through the queue one request at a time.
func _pump() -> void:
	if _busy:
		return
	_busy = true
	if status != Status.READY:
		await _connect_backend()
	while not _queue.is_empty():
		var req: Request = _queue.pop_front()
		if status != Status.READY:
			# Try again, in case Ollama was started after the game.
			await _connect_backend()
		if status == Status.READY:
			await _run(req)
		else:
			_finish(req, {"ok": false, "error": status_message})
	_busy = false


func _connect_backend() -> void:
	_set_status(Status.CONNECTING, "Connecting to Ollama...")
	var res: Dictionary = await provider.health_check()
	if res.ok:
		_set_status(Status.CONNECTING, "Loading model...")
		res = await provider.warm_up()
	if res.ok and not lore.entries.is_empty() and not lore.has_embeddings:
		_set_status(Status.CONNECTING, "Indexing lore...")
		var indexed: Dictionary = await lore.index(provider)
		if not indexed.ok:
			# Not fatal: lore search falls back to matching names.
			push_warning("Lore search will only match names; couldn't embed lore (%s). Try: ollama pull %s" % [indexed.error, lore.embed_model])
	if res.ok:
		_set_status(Status.READY, "")
	else:
		_set_status(Status.ERROR, res.error)


func _run(req: Request) -> void:
	_current = req
	var npc_id := req.character.id
	var history: Array = _history.get(npc_id, [])
	var context := req.context.duplicate()
	if not context.has("world"):
		context.world = world_summary
	if not context.has("completed_quests"):
		context.completed_quests = get_completed_quests()

	# Look up the facts this NPC knows that matter for what the player said.
	# Callers can pass their own context.lore to skip this.
	var lore_search := {}
	if not context.has("lore") and not lore.entries.is_empty():
		var started := Time.get_ticks_msec()
		lore_search = await lore.search(provider, req.player_text, req.character, context.completed_quests, setting("npc_dialogue/lore/top_k"))
		if not lore_search.ok and lore_search.error == "cancelled":
			_current = null
			_finish(req, {"ok": false, "error": "cancelled"})
			return
		lore_search.ms = Time.get_ticks_msec() - started
		context.lore = lore_search.results.map(func(r): return r.text)

	var budget: int = setting("npc_dialogue/generation/num_ctx") - setting("npc_dialogue/generation/num_predict") - RESERVED_TOKENS
	var prompt := PromptBuilder.build(req.character, history, req.player_text, context, budget)
	prompt.lore_search = lore_search

	var options := {
		"temperature": setting("npc_dialogue/generation/temperature"),
		"num_ctx": setting("npc_dialogue/generation/num_ctx"),
		"num_predict": setting("npc_dialogue/generation/num_predict"),
	}

	# Ask for a structured reply; if it doesn't parse, ask again once.
	# Backend errors (offline, timeout, cancelled) aren't retried.
	var res: Dictionary
	var reply: Dictionary
	var raw_replies: Array[String] = []
	for attempt in MAX_ATTEMPTS:
		res = await provider.chat(prompt.messages, options, ResponseParser.SCHEMA)
		if not res.ok:
			break
		raw_replies.append(res.text)
		reply = ResponseParser.parse(res.text)
		if reply.ok:
			break
	_current = null

	if res.ok:
		res.raw_replies = raw_replies
		res.attempts = raw_replies.size()
		res.fallback = not reply.ok
		if reply.ok:
			res.text = reply.dialogue
			res.emotion = reply.emotion
			res.relationship_delta = reply.relationship_delta
		else:
			# The player still gets an in-character line, never an error.
			res.parse_error = reply.error
			res.text = _fallback_line(req.character)
			res.emotion = "neutral"
			res.relationship_delta = 0
		history.append({"role": "user", "content": prompt.player_text})
		history.append({"role": "assistant", "content": res.text})
		var max_messages: int = setting("npc_dialogue/conversation/history_turns") * 2
		while history.size() > max_messages:
			history.pop_front()
		_history[npc_id] = history
	turn_finished.emit(npc_id, prompt, res)
	_finish(req, res)


func _fallback_line(character: NPCCharacter) -> String:
	if character.fallback_lines.is_empty():
		return "Hm. Give me a moment."
	return character.fallback_lines.pick_random()


func _finish(req: Request, result: Dictionary) -> void:
	req.result = result
	req.done = true
	if result.ok:
		reply_received.emit(req.character.id, result.text)
	else:
		request_failed.emit(req.character.id, result.error)
	req.finished.emit(result)


func _set_status(new_status: int, message: String) -> void:
	status = new_status
	status_message = message
	status_changed.emit(status, message)
