extends Node
## Autoload "NPCDialogue": the addon's entry point.
## Queues requests to the model (Ollama generates one reply at a time; replies to
## the player go ahead of memories being formed), keeps
## short-term history per NPC, builds each prompt with PromptBuilder, and tracks
## what NPCs remember about the player.
##
## Usage:
##     var mira := NPCCharacter.from_json("res://data/characters/mira.json")
##     var greeting := NPCDialogue.greet(mira)
##     var res: Dictionary = await NPCDialogue.talk(mira, "Hello")
##     if res.ok: print(res.text, " ", res.emotion) else: print(res.error)
##     NPCDialogue.end_conversation(mira)       # player walked away: Mira forms a memory
##     NPCDialogue.save_to_file("user://saves/slot_1/npc_state.json")

signal status_changed(status: int, message: String)
signal reply_received(npc_id: StringName, text: String)
signal request_failed(npc_id: StringName, error: String)
## Emitted after every turn with the prompt that was sent (see PromptBuilder.build)
## and the result. The debug overlay listens to this.
signal turn_finished(npc_id: StringName, prompt: Dictionary, result: Dictionary)
## Emitted as a streamed reply comes in, with the NPC's words so far (only words
## that already passed the quick checks). "" means take back what was shown: the
## reply failed a check and is being asked again. The final words, which may
## differ (a fallback line, say), come from talk() and reply_received.
signal reply_partial(npc_id: StringName, text: String)
## Emitted when the game marks a quest or key story event complete.
signal quest_completed(quest_id: String)
## Emitted when an NPC forms a memory, from a finished conversation or remember().
signal memory_added(npc_id: StringName, memory: Dictionary)
## Emitted after an NPC's proposed action passed the game's check and ran.
## `action` is {name, args}.
signal action_performed(npc_id: StringName, action: Dictionary)
## Emitted after load_state() replaces everything NPCs knew about the player.
signal state_loaded

enum Status { CONNECTING, READY, ERROR }

const OllamaProvider := preload("res://addons/npc_dialogue/providers/ollama_provider.gd")
const LlamaCppProvider := preload("res://addons/npc_dialogue/providers/llama_cpp_provider.gd")
const PromptBuilder := preload("res://addons/npc_dialogue/prompt_builder.gd")
const ResponseParser := preload("res://addons/npc_dialogue/response_parser.gd")
const LoreDB := preload("res://addons/npc_dialogue/lore_db.gd")
const MemoryStore := preload("res://addons/npc_dialogue/memory_store.gd")
const ActionRegistry := preload("res://addons/npc_dialogue/action_registry.gd")
const Validator := preload("res://addons/npc_dialogue/validator.gd")

## Project settings and their defaults. Edit them in Project > Project Settings
## (turn on "Advanced Settings") under "Npc Dialogue".
const SETTINGS := {
	# "ollama" (needs Ollama installed), "llama_cpp" (the server bundled in bin/llama),
	# or "auto": llama_cpp in an exported game, Ollama when run from the editor.
	"npc_dialogue/backend": "ollama",
	"npc_dialogue/ollama/endpoint": "http://127.0.0.1:11434",
	"npc_dialogue/ollama/model": "qwen3:4b-instruct",
	"npc_dialogue/ollama/keep_alive": "30m",
	"npc_dialogue/ollama/timeout_sec": 30.0,
	"npc_dialogue/generation/temperature": 0.8,
	"npc_dialogue/generation/num_ctx": 4096,
	# Room for about 80 tokens of dialogue plus the JSON around it.
	"npc_dialogue/generation/num_predict": 120,
	# Stream replies so the first words show while the rest is still being written.
	"npc_dialogue/generation/stream": true,
	"npc_dialogue/conversation/history_turns": 6,
	# A conversation with no new messages for this long ends, and the NPC forms a memory. 0 = never.
	"npc_dialogue/conversation/idle_timeout_sec": 120.0,
	"npc_dialogue/world/summary_path": "res://data/world.txt",
	# Where the editor's NPC Test Chat dock looks for character sheets.
	"npc_dialogue/characters/dir": "res://data/characters",
	"npc_dialogue/lore/dir": "res://data/lore",
	"npc_dialogue/lore/embed_model": "nomic-embed-text",
	# nomic-embed-text expects these task prefixes; other models may want none.
	"npc_dialogue/lore/document_prefix": "search_document: ",
	"npc_dialogue/lore/query_prefix": "search_query: ",
	"npc_dialogue/lore/top_k": 4,
	"npc_dialogue/lore/min_similarity": 0.6,
	"npc_dialogue/lore/relative_margin": 0.08,
	"npc_dialogue/lore/query_timeout_sec": 1.0,
	"npc_dialogue/memory/top_k": 3,
	"npc_dialogue/memory/max_per_npc": 50,
	"npc_dialogue/memory/recency_decay": 0.9,
	# The bundled llama.cpp backend. Models download on first use and must match
	# their SHA-256. Check each model's license before shipping it.
	"npc_dialogue/llama_cpp/server_dir": "res://bin/llama",
	"npc_dialogue/llama_cpp/models_dir": "user://npc_dialogue/models",
	"npc_dialogue/llama_cpp/model_url": "https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/main/Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
	"npc_dialogue/llama_cpp/model_sha256": "3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597",
	# Leave the url empty to skip embeddings (lore then matches names only).
	"npc_dialogue/llama_cpp/embed_model_url": "https://huggingface.co/nomic-ai/nomic-embed-text-v1.5-GGUF/resolve/main/nomic-embed-text-v1.5.Q8_0.gguf",
	"npc_dialogue/llama_cpp/embed_model_sha256": "3e24342164b3d94991ba9692fdc0dd08e3fd7362e0aacc396a9a5c54a544c3b7",
	"npc_dialogue/llama_cpp/gpu_layers": 99,
	"npc_dialogue/llama_cpp/startup_timeout_sec": 180.0,
	# Check every reply before the player sees it (see validator.gd).
	"npc_dialogue/guardrails/enabled": true,
	"npc_dialogue/guardrails/max_reply_chars": 300,
	# A second model call that checks each reply against the lore it was given.
	# Off by default: it roughly doubles reply time.
	"npc_dialogue/guardrails/fact_check": false,
}
const EMBEDDING_CACHE_PATH := "user://npc_dialogue/embedding_cache.json"
const SAVE_VERSION := 1
## Context-window tokens held back as a safety margin, since token counts are estimates.
const RESERVED_TOKENS := 64
## One try plus one retry when the reply doesn't parse or fails a check; then a
## fallback line.
const MAX_ATTEMPTS := 2
## Longest transcript kept for a conversation's memory summary, in messages.
const MAX_TRANSCRIPT := 40
const FAREWELL_PATTERN := "(?i)\\b(good ?bye|farewell|bye|see you|so long|take care)\\b"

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
## What NPCs remember about the player (per save slot).
var memory: MemoryStore
## Where lore embeddings are cached. Set before this node enters the tree; tests use "".
var embedding_cache_path := EMBEDDING_CACHE_PATH
## Actions NPCs may take. The game registers them; see ActionRegistry.register().
var actions := ActionRegistry.new()
## Called each turn as context_provider.call(character) -> Dictionary of live facts
## for the prompt's RIGHT NOW section: time of day, what this NPC has, tasks it can
## give. Values can be text or lists. Skipped when talk() is given a game_state.
var context_provider: Callable
## Checks replies before the player sees them. Tune it here, e.g.
## validator.disabled_checks = ["unknown_name"].
var validator := Validator.new()

var _history := {}  # npc_id -> Array of {role, content}, the last few turns
var _conversations := {}  # npc_id -> {character, transcript, last_activity_ms}
var _completed_quests := {}  # quest id -> true
var _queue: Array[Request] = []
var _current: Request
var _busy := false
var _farewell := RegEx.create_from_string(FAREWELL_PATTERN)
var _idle_check_timer := 0.0


class Request:
	signal finished(result: Dictionary)
	## "talk" or "summarize"
	var kind := "talk"
	var character: NPCCharacter
	var player_text: String
	var context: Dictionary
	var transcript: Array
	var started_ms := Time.get_ticks_msec()
	var done := false
	## Set on a running summary when a talk request cuts in; it's then queued again.
	var preempted := false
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
	# Lore is optional: a missing default folder is fine, a missing custom one is a mistake.
	if not lore_dir.is_empty() and (DirAccess.dir_exists_absolute(lore_dir) or lore_dir != SETTINGS["npc_dialogue/lore/dir"]):
		for problem in lore.load_dir(lore_dir):
			push_warning(problem)

	memory = MemoryStore.new()
	memory.max_memories = setting("npc_dialogue/memory/max_per_npc")
	memory.recency_decay = setting("npc_dialogue/memory/recency_decay")
	memory.embed_model = lore.embed_model
	memory.document_prefix = lore.document_prefix
	validator.max_reply_chars = setting("npc_dialogue/guardrails/max_reply_chars")

	if provider == null:
		provider = make_provider(backend())
	if provider is LlamaCppProvider and not provider.embed_model.url.is_empty():
		# Different files give different vectors, so they're cached separately.
		lore.embed_model = provider.embed_model.url.get_file()
		memory.embed_model = lore.embed_model
	if provider.has_signal("progress"):
		provider.progress.connect(func(message): _set_status(Status.CONNECTING, message))
	add_child(provider)
	# Check the backend and load the model now, so the first reply isn't slow.
	_pump()


func _process(delta: float) -> void:
	_idle_check_timer += delta
	if _idle_check_timer >= 1.0:
		_idle_check_timer = 0.0
		end_idle_conversations()


## Sends the player's line to an NPC and waits for the reply.
## `context` is passed to PromptBuilder.build (trust, game_state, lore, memories);
## lore and memories are retrieved automatically unless the context provides them.
## Returns {ok, error, text, emotion, relationship_delta, action, rejected_actions,
## rejected_replies, fallback, fallback_reason, attempts, raw_replies, stats}.
## `action` is the {name, args} the NPC took (already performed), or null.
## `fallback` is true when no usable reply came back and `text` is one of the
## character's fallback lines instead; `fallback_reason` is "parse", "validation",
## or "action". `rejected_replies` lists replies the validator turned down:
## [{attempt, text, problems}].
## Saying goodbye ("bye", "farewell", ...) ends the conversation after the reply.
## Also emits reply_received or request_failed.
func talk(character: NPCCharacter, player_text: String, context := {}) -> Dictionary:
	_touch_conversation(character)
	var req := Request.new()
	req.character = character
	req.player_text = player_text
	req.context = context
	return await _enqueue(req)


## Tries to connect to the backend again, e.g. after the player starts Ollama.
## Watch status_changed for the result.
func reconnect() -> void:
	_pump()


## Picks one of the NPC's hand-written greetings and adds it to the conversation
## history, so the model continues in the same voice. Returns "" if there are none.
func greet(character: NPCCharacter) -> String:
	if character.greeting_lines.is_empty():
		return ""
	var line: String = character.greeting_lines.pick_random()
	_add_to_history(character, {"role": "assistant", "content": line})
	return line


## Ends the conversation with this NPC (the player walked away, said goodbye, or
## went quiet). The NPC turns it into one memory and the short-term history is
## cleared. Returns {ok, error, memory}; memory is null if nothing was said.
func end_conversation(character: NPCCharacter) -> Dictionary:
	var npc_id := character.id
	if not _conversations.has(npc_id):
		return {"ok": true, "error": "", "memory": null}
	var transcript: Array = _conversations[npc_id].transcript
	_conversations.erase(npc_id)
	_history.erase(npc_id)
	var req := Request.new()
	req.kind = "summarize"
	req.character = character
	req.transcript = transcript
	return await _enqueue(req)


## Ends every open conversation and waits until every memory being formed is done.
## Await this before save_state(), so recent conversations are in the save.
func end_all_conversations() -> void:
	for conversation in _conversations.values().duplicate():
		end_conversation(conversation.character)
	var pending: Array = _queue.filter(func(r): return r.kind == "summarize")
	if _current and _current.kind == "summarize":
		pending.append(_current)
	for req in pending:
		if not req.done:
			await req.finished


## Ends conversations that have been quiet longer than the idle timeout setting.
## Runs once a second on its own.
func end_idle_conversations(now_ms := Time.get_ticks_msec()) -> void:
	var timeout_ms: float = setting("npc_dialogue/conversation/idle_timeout_sec") * 1000.0
	if timeout_ms <= 0.0:
		return
	for conversation in _conversations.values().duplicate():
		if now_ms - conversation.last_activity_ms > timeout_ms:
			end_conversation(conversation.character)


## Adds a memory the game knows to be true ("They paid double for the sword.").
## Write it in the NPC's voice, first person, calling the player "they".
func remember(character: NPCCharacter, text: String, importance := 5) -> Dictionary:
	_ensure_npc(character)
	var added := memory.add_memory(character.id, text, importance, "event")
	memory_added.emit(character.id, added)
	return added


## Forgets everything this NPC knows about the player: conversation and memories.
func reset(character: NPCCharacter) -> void:
	_history.erase(character.id)
	_conversations.erase(character.id)
	memory.forget(character.id)


## Drops queued requests for this NPC and aborts its reply in progress.
func cancel(npc_id: StringName) -> void:
	for req in _queue.duplicate():
		if req.character.id == npc_id and req.kind == "talk":
			_queue.erase(req)
			_finish(req, {"ok": false, "error": "cancelled"})
	if _current and _current.character.id == npc_id and _current.kind == "talk":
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


## The completed quest ids. save_state() includes these.
func get_completed_quests() -> Array[String]:
	var result: Array[String] = []
	result.assign(_completed_quests.keys())
	return result


func set_completed_quests(quest_ids: Array) -> void:
	_completed_quests.clear()
	for quest_id in quest_ids:
		_completed_quests[str(quest_id)] = true


## Everything NPCs know about the player, for the game's save file: completed
## quests and each NPC's memories. Open conversations aren't included,
## so await end_all_conversations() first.
func save_state() -> Dictionary:
	return {"version": SAVE_VERSION, "completed_quests": get_completed_quests(), "npcs": memory.to_dict()}


## Replaces everything NPCs know with a saved state, ending open conversations
## without forming memories. An empty Dictionary starts fresh. Returns false and
## changes nothing if the data isn't a save from this addon.
func load_state(data: Dictionary) -> bool:
	if not data.is_empty():
		if int(data.get("version", 0)) != SAVE_VERSION or not data.get("npcs") is Dictionary:
			push_warning("NPC save data has an unknown format; ignoring it.")
			return false
		var check := MemoryStore.new()
		if not check.from_dict(data.npcs):
			push_warning("NPC save data is damaged; ignoring it.")
			return false
	_history.clear()
	_conversations.clear()
	set_completed_quests(data.get("completed_quests", []))
	memory.from_dict(data.get("npcs", {}))
	state_loaded.emit()
	return true


## save_state() written as JSON. Returns false if the file couldn't be written.
func save_to_file(path: String) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_warning("Couldn't write NPC save data to %s" % path)
		return false
	file.store_string(JSON.stringify(save_state(), "  "))
	file.close()
	return true


## Loads a file written by save_to_file(). A missing file starts fresh (a new
## save slot) and returns false.
func load_from_file(path: String) -> bool:
	if not FileAccess.file_exists(path):
		load_state({})
		return false
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return load_state(data) if data is Dictionary else false


func setting(key: String) -> Variant:
	return ProjectSettings.get_setting(key, SETTINGS[key])


## The backend the settings ask for: "ollama" or "llama_cpp" ("auto" resolved).
func backend() -> String:
	var chosen: String = setting("npc_dialogue/backend")
	if chosen == "auto":
		return "ollama" if OS.has_feature("editor") else "llama_cpp"
	return chosen


## A model backend configured from the project settings.
func make_provider(backend_id: String) -> Node:
	if backend_id == "llama_cpp":
		var llama := LlamaCppProvider.new()
		llama.server_dir = setting("npc_dialogue/llama_cpp/server_dir")
		llama.models_dir = setting("npc_dialogue/llama_cpp/models_dir")
		llama.chat_model = {"url": setting("npc_dialogue/llama_cpp/model_url"), "sha256": setting("npc_dialogue/llama_cpp/model_sha256")}
		llama.embed_model = {"url": setting("npc_dialogue/llama_cpp/embed_model_url"), "sha256": setting("npc_dialogue/llama_cpp/embed_model_sha256")}
		llama.context_size = setting("npc_dialogue/generation/num_ctx")
		llama.gpu_layers = setting("npc_dialogue/llama_cpp/gpu_layers")
		llama.startup_timeout_sec = setting("npc_dialogue/llama_cpp/startup_timeout_sec")
		llama.timeout_sec = setting("npc_dialogue/ollama/timeout_sec")
		return llama
	if backend_id != "ollama":
		push_warning("Unknown npc_dialogue/backend \"%s\"; using Ollama." % backend_id)
	var ollama := OllamaProvider.new()
	ollama.endpoint = setting("npc_dialogue/ollama/endpoint")
	ollama.model = setting("npc_dialogue/ollama/model")
	ollama.keep_alive = setting("npc_dialogue/ollama/keep_alive")
	ollama.timeout_sec = setting("npc_dialogue/ollama/timeout_sec")
	return ollama


func _enqueue(req: Request) -> Dictionary:
	if req.kind == "talk":
		# The player is waiting on a reply; memories can wait. Go ahead of queued
		# summaries (but behind other replies), and pause a summary that's running:
		# it's cancelled now and starts over after the reply.
		var at := _queue.find_custom(func(r): return r.kind == "summarize")
		_queue.insert(at if at >= 0 else _queue.size(), req)
		if _current and _current.kind == "summarize" and not _current.preempted:
			_current.preempted = true
			provider.cancel()
	else:
		_queue.append(req)
	_pump()
	if not req.done:
		await req.finished
	return req.result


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
		if status != Status.READY:
			_finish(req, {"ok": false, "error": status_message})
		elif req.kind == "summarize":
			await _summarize(req)
		else:
			await _run(req)
	_busy = false


func _connect_backend() -> void:
	_set_status(Status.CONNECTING, "Connecting to %s..." % str(provider.get("backend_name") if provider.get("backend_name") != null else "the model"))
	var res: Dictionary = await provider.health_check()
	if res.ok:
		_set_status(Status.CONNECTING, "Loading model...")
		res = await provider.warm_up()
	if res.ok and not lore.has_embeddings:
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
	var run_started := Time.get_ticks_msec()
	var npc_id := req.character.id
	_ensure_npc(req.character)
	var history: Array = _history.get(npc_id, [])
	var context := req.context.duplicate()
	if not context.has("world"):
		context.world = world_summary
	if not context.has("completed_quests"):
		context.completed_quests = get_completed_quests()
	if not context.has("game_state") and context_provider.is_valid():
		context.game_state = context_provider.call(req.character)
	if not context.has("actions"):
		context.actions = actions.available_for(req.character)
	var schema := ResponseParser.schema_for(context.actions)

	# One embedding of what the player said serves both lore and memory search.
	# Callers can pass their own context.lore or context.memories to skip either.
	var need_lore: bool = not context.has("lore") and not lore.entries.is_empty()
	var need_memories: bool = not context.has("memories") and not memory.memories(npc_id).is_empty()
	var lore_search := {}
	var memory_search: Array[Dictionary] = []
	if need_lore or need_memories:
		var started := Time.get_ticks_msec()
		var query: Dictionary = await lore.embed_query(provider, req.player_text)
		if query.error == "cancelled":
			_current = null
			_finish(req, {"ok": false, "error": "cancelled"})
			return
		if need_lore:
			lore_search = lore.rank(query.vector, req.player_text, req.character, context.completed_quests, setting("npc_dialogue/lore/top_k"), query.error)
			context.lore = lore_search.results.map(func(r): return r.text)
			lore_search.ms = Time.get_ticks_msec() - started
		if need_memories:
			memory_search = await memory.retrieve(provider, npc_id, query.vector, setting("npc_dialogue/memory/top_k"))
			context.memories = memory_search.map(func(m): return m.text)

	var search_ms := Time.get_ticks_msec() - run_started

	var budget: int = setting("npc_dialogue/generation/num_ctx") - setting("npc_dialogue/generation/num_predict") - RESERVED_TOKENS
	var check_context := _check_context(req.character, PromptBuilder.clean_player_text(req.player_text), context, history)
	if setting("npc_dialogue/guardrails/enabled") and not context.has("unheard_of"):
		# Tell the NPC outright which of the player's names it has never heard of,
		# so it says so instead of guessing (a made-up distance to a made-up town).
		context.unheard_of = validator.unheard_of(check_context.player_text, check_context.known_words)
	var prompt := PromptBuilder.build(req.character, history, req.player_text, context, budget)
	prompt.lore_search = lore_search
	prompt.memory_search = memory_search

	var options := {
		"temperature": setting("npc_dialogue/generation/temperature"),
		"num_ctx": setting("npc_dialogue/generation/num_ctx"),
		"num_predict": setting("npc_dialogue/generation/num_predict"),
	}

	# Ask for a structured reply. If it doesn't parse, fails a guardrail check, or
	# proposes an action the game says can't happen, ask again once (telling the
	# NPC why); then use a fallback. Backend errors (offline, timeout, cancelled)
	# aren't retried. Actions only run once the words pass every check.
	var messages: Array = prompt.messages
	var res: Dictionary
	var reply: Dictionary
	var raw_replies: Array[String] = []
	var rejected_actions: Array[Dictionary] = []
	var rejected_replies: Array[Dictionary] = []
	var fallback_reason := ""
	var streaming: bool = setting("npc_dialogue/generation/stream")
	# shown: words the player can see; rejected: words a quick check stopped.
	var stream := {"shown": "", "rejected": "", "problems": [], "first_words_ms": -1}
	for attempt in MAX_ATTEMPTS:
		if streaming:
			if attempt > 0 and not stream.shown.is_empty():
				reply_partial.emit(npc_id, "")
			stream.shown = ""
			stream.rejected = ""
			stream.problems = []
			res = await provider.chat_stream(messages, options, schema,
				func(raw: String) -> bool: return _on_partial(req, raw, check_context, stream))
		else:
			res = await provider.chat(messages, options, schema)
		if not res.ok:
			break
		raw_replies.append(res.text)
		var problems: Array[Dictionary] = []
		if res.get("stopped", false) and not stream.problems.is_empty():
			# Stopped mid-stream by a quick check: no need to hear the rest.
			problems.assign(stream.problems)
			reply = {"ok": true, "dialogue": stream.rejected, "emotion": "neutral", "relationship_delta": 0, "action": null}
		else:
			reply = ResponseParser.parse(res.text)
			if not reply.ok:
				fallback_reason = "parse"
				continue
			problems = await _check_reply(req.character, reply.dialogue, check_context)
		if not problems.is_empty():
			rejected_replies.append({"attempt": attempt + 1, "text": reply.dialogue, "problems": problems})
			if attempt == MAX_ATTEMPTS - 1 and Validator.only_soft(problems):
				# Safe to show: in voice, just long or close to an example line.
				reply.dialogue = Validator.trim_to(reply.dialogue, validator.max_reply_chars)
				problems = []
		var action_problem := ""
		if reply.action != null:
			action_problem = actions.problem_with(req.character, reply.action)
			if not action_problem.is_empty():
				rejected_actions.append({"action": reply.action, "reason": action_problem})
		if problems.is_empty() and action_problem.is_empty():
			break
		var note := ""
		if not problems.is_empty():
			fallback_reason = "validation"
			note = "That reply can't be used: %s. " % "; ".join(problems.map(func(p): return p.feedback))
		if not action_problem.is_empty():
			fallback_reason = "action" if problems.is_empty() else fallback_reason
			note += "That can't happen: %s. " % action_problem
		note += "Answer the traveler again" + (" without promising it." if not action_problem.is_empty() else ".")
		# A reply that leaked a never_reveal topic isn't shown back to the model:
		# those words must never be in the prompt. Nor is one stopped mid-stream,
		# which is cut-off JSON.
		var leaked := problems.any(func(p): return p.check == "never_reveal")
		messages = prompt.messages.duplicate()
		if not leaked and not res.get("stopped", false):
			messages.append({"role": "assistant", "content": res.text})
		messages.append({"role": "system", "content": note})
		reply = {"ok": false, "error": note.strip_edges()}
	_current = null

	if res.ok:
		# Where the time went, all measured from when talk() was called:
		# queue_ms waiting behind other requests, search_ms embedding the line and
		# finding lore and memories, then the model (prompt_ms, generate_ms, from the
		# last attempt), first_words_ms until the player saw words, turn_ms in all.
		res.stats["queue_ms"] = run_started - req.started_ms
		res.stats["search_ms"] = search_ms
		res.stats["turn_ms"] = Time.get_ticks_msec() - req.started_ms
		res.stats["first_words_ms"] = stream.first_words_ms if stream.first_words_ms >= 0 else Time.get_ticks_msec() - req.started_ms
		res.raw_replies = raw_replies
		res.attempts = raw_replies.size()
		res.fallback = not reply.ok
		res.rejected_actions = rejected_actions
		res.rejected_replies = rejected_replies
		res.fallback_reason = "" if reply.ok else fallback_reason
		res.action = null
		if reply.ok:
			res.text = reply.dialogue
			res.emotion = reply.emotion
			res.relationship_delta = reply.relationship_delta
			res.action = reply.action
		else:
			# The player still gets an in-character line, never an error.
			res.parse_error = reply.error
			res.text = _fallback_line(req.character)
			res.emotion = "neutral"
			res.relationship_delta = 0
		_add_to_history(req.character, {"role": "user", "content": prompt.player_text})
		_add_to_history(req.character, {"role": "assistant", "content": res.text})
		if res.action != null:
			actions.perform(req.character, res.action)
			_add_to_transcript(req.character, {"role": "event", "content": "%s did %s" % [req.character.display_name, describe_action(res.action)]})
			action_performed.emit(npc_id, res.action)
	turn_finished.emit(npc_id, prompt, res)
	_finish(req, res)
	if res.ok and _farewell.search(req.player_text) != null:
		end_conversation(req.character)


## Handles a streamed reply as it grows: pulls out the dialogue so far, runs the
## quick checks on its complete words, and shows those words. Returns false to
## stop the stream when a check fails.
func _on_partial(req: Request, raw: String, check_context: Dictionary, stream: Dictionary) -> bool:
	var text := Validator.complete_part(ResponseParser.partial_dialogue(raw))
	if text == stream.shown:
		return true
	if setting("npc_dialogue/guardrails/enabled"):
		var problems := validator.check_partial(text, req.character, check_context)
		if not problems.is_empty():
			stream.problems = problems
			stream.rejected = text
			if not stream.shown.is_empty():
				reply_partial.emit(req.character.id, "")
				stream.shown = ""
			return false
	stream.shown = text
	if stream.first_words_ms < 0 and not text.is_empty():
		stream.first_words_ms = Time.get_ticks_msec() - req.started_ms
	reply_partial.emit(req.character.id, text)
	return true


## What the validator needs to know about this turn: what the NPC was told and
## what was said, so names from any of it count as known.
func _check_context(character: NPCCharacter, player_text: String, context: Dictionary, history: Array) -> Dictionary:
	var known_texts: Array[String] = []
	for e in lore.allowed_entries(character, context.get("completed_quests", [])):
		known_texts.append(e.text)
		known_texts.append(" ".join(e.entities + e.aliases))
	var check_context := {
		"player_text": player_text,
		"history": history,
		"memories": context.get("memories", []),
		"lore": context.get("lore", []),
		"known_texts": known_texts,
		"game_state": context.get("game_state", {}),
		"world": context.get("world", ""),
		"trust": context.get("trust", 0),
	}
	# Built once here, not on every check of a streaming reply.
	check_context.known_words = validator.known_words(character, check_context)
	return check_context


## Runs the guardrail checks on one reply's words, plus the optional fact check
## against the lore. Returns the problems found (see Validator.check).
func _check_reply(character: NPCCharacter, text: String, check_context: Dictionary) -> Array[Dictionary]:
	if not setting("npc_dialogue/guardrails/enabled"):
		return []
	var problems := validator.check(text, character, check_context)
	var facts: Array = check_context.lore
	if problems.is_empty() and not facts.is_empty() and setting("npc_dialogue/guardrails/fact_check"):
		var res: Dictionary = await provider.chat(PromptBuilder.build_fact_check_prompt(character, text, facts), {
			"temperature": 0.0,
			"num_ctx": setting("npc_dialogue/generation/num_ctx"),
			"num_predict": 80,
		}, ResponseParser.FACT_CHECK_SCHEMA)
		var verdict := ResponseParser.parse_fact_check(res.get("text", "")) if res.ok else {"ok": false}
		if verdict.ok and verdict.contradicts:
			problems.append({
				"check": "contradicts_lore",
				"detail": verdict.problem,
				"feedback": "that goes against what you know (%s)" % verdict.problem,
				"soft": false,
			})
	return problems


func _summarize(req: Request) -> void:
	var npc_id := req.character.id
	_ensure_npc(req.character)
	if not req.transcript.any(func(m): return m.role == "user"):
		_finish(req, {"ok": true, "error": "", "memory": null})
		return
	_current = req
	var res: Dictionary = await provider.chat(PromptBuilder.build_memory_prompt(req.character, req.transcript), {
		"temperature": 0.3,
		"num_ctx": setting("npc_dialogue/generation/num_ctx"),
		"num_predict": 150,
	}, ResponseParser.MEMORY_SCHEMA)
	_current = null
	if req.preempted and res.error == "cancelled":
		# A reply cut in: form this memory once the queue's replies are done.
		req.preempted = false
		_queue.append(req)
		return
	var formed: Variant = null
	var error: String = res.error
	if res.ok:
		var parsed := ResponseParser.parse_memory(res.text)
		if parsed.ok:
			formed = memory.add_memory(npc_id, parsed.memory, parsed.importance, "conversation")
		else:
			error = parsed.error
	memory.finish_conversation(npc_id)
	if formed != null:
		memory_added.emit(npc_id, formed)
	else:
		push_warning("%s couldn't form a memory of the conversation: %s" % [req.character.display_name, error])
	_finish(req, {"ok": formed != null, "error": "" if formed != null else error, "memory": formed})


func _ensure_npc(character: NPCCharacter) -> void:
	memory.ensure(character.id)


func _touch_conversation(character: NPCCharacter) -> Dictionary:
	if not _conversations.has(character.id):
		_conversations[character.id] = {"character": character, "transcript": [], "last_activity_ms": 0}
	var conversation: Dictionary = _conversations[character.id]
	conversation.last_activity_ms = Time.get_ticks_msec()
	return conversation


func _add_to_history(character: NPCCharacter, message: Dictionary) -> void:
	var history: Array = _history.get(character.id, [])
	history.append(message)
	var max_messages: int = setting("npc_dialogue/conversation/history_turns") * 2
	while history.size() > max_messages:
		history.pop_front()
	_history[character.id] = history
	_add_to_transcript(character, message)


## The transcript (for the end-of-conversation memory) also records events like
## actions, which don't go in the chat history.
func _add_to_transcript(character: NPCCharacter, message: Dictionary) -> void:
	var transcript: Array = _touch_conversation(character).transcript
	transcript.append(message)
	while transcript.size() > MAX_TRANSCRIPT:
		transcript.pop_front()


## "give_item (item: spear)": an action in words, for logs and memories.
static func describe_action(action: Dictionary) -> String:
	var args: Dictionary = action.get("args", {})
	if args.is_empty():
		return str(action.name)
	var parts := PackedStringArray()
	for key in args:
		parts.append("%s: %s" % [key, args[key]])
	return "%s (%s)" % [action.name, ", ".join(parts)]


func _fallback_line(character: NPCCharacter) -> String:
	if character.fallback_lines.is_empty():
		return "Hm. Give me a moment."
	return character.fallback_lines.pick_random()


func _finish(req: Request, result: Dictionary) -> void:
	req.result = result
	req.done = true
	if req.kind == "talk":
		if result.ok:
			reply_received.emit(req.character.id, result.text)
		else:
			request_failed.emit(req.character.id, result.error)
	req.finished.emit(result)


func _set_status(new_status: int, message: String) -> void:
	status = new_status
	status_message = message
	status_changed.emit(status, message)
