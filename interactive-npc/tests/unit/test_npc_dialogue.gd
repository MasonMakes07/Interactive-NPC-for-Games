extends GutTest
## The NPCDialogue autoload, running on MockProvider instead of Ollama.

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")
const MockProvider := preload("res://addons/npc_dialogue/providers/mock_provider.gd")
const ResponseParser := preload("res://addons/npc_dialogue/response_parser.gd")

var dialogue: Node
var mock: Node
var mira: NPCCharacter
var tobin: NPCCharacter


func before_each() -> void:
	mira = NPCCharacter.from_json("res://data/characters/mira.json")
	tobin = NPCCharacter.from_json("res://data/characters/tobin.json")
	_start(true)


## Creates a fresh NPCDialogue on a mock backend. It connects as soon as it
## enters the tree, so the backend's health has to be set before that.
func _start(healthy: bool) -> void:
	mock = MockProvider.new()
	mock.healthy = healthy
	dialogue = NPCDialogueScript.new()
	dialogue.provider = mock
	# Never write mock vectors into the real embedding cache.
	dialogue.embedding_cache_path = ""
	add_child_autofree(dialogue)


func _system() -> String:
	return mock.last_messages()[0].content


func test_connects_and_replies() -> void:
	mock.replies = [MockProvider.json_reply("Coin first.", "suspicious", -1)]
	var res: Dictionary = await dialogue.talk(mira, "Can you fix my sword?")
	assert_eq(dialogue.status, NPCDialogueScript.Status.READY)
	assert_true(res.ok)
	assert_eq(res.text, "Coin first.")
	assert_eq(res.emotion, "suspicious")
	assert_eq(res.relationship_delta, -1)
	assert_false(res.fallback)
	assert_eq(res.attempts, 1)


func test_asks_for_the_reply_schema() -> void:
	await dialogue.talk(mira, "Hi")
	assert_eq(mock.calls[0].response_format, ResponseParser.SCHEMA)


func test_reports_backend_down() -> void:
	_start(false)
	var res: Dictionary = await dialogue.talk(mira, "Hello?")
	assert_false(res.ok)
	assert_eq(dialogue.status, NPCDialogueScript.Status.ERROR)
	assert_eq(res.error, "Can't reach the mock backend.")
	assert_eq(mock.calls.size(), 0, "no chat attempted while the backend is down")


func test_reconnects_when_backend_comes_back() -> void:
	_start(false)
	await dialogue.talk(mira, "Hello?")
	mock.healthy = true
	var res: Dictionary = await dialogue.talk(mira, "Hello again?")
	assert_true(res.ok)
	assert_eq(dialogue.status, NPCDialogueScript.Status.READY)


func test_sends_generation_settings() -> void:
	await dialogue.talk(mira, "Hi")
	var options: Dictionary = mock.calls[0].options
	assert_eq(options.num_predict, dialogue.setting("npc_dialogue/generation/num_predict"))
	assert_eq(options.num_ctx, dialogue.setting("npc_dialogue/generation/num_ctx"))


func test_history_carries_between_turns() -> void:
	mock.replies = [MockProvider.json_reply("Coin first."), MockProvider.json_reply("Fine.")]
	await dialogue.talk(mira, "Fix my sword?")
	await dialogue.talk(mira, "Here's the coin.")
	var contents: Array = mock.last_messages().map(func(m): return m.content)
	assert_eq(contents.slice(1), ["Fix my sword?", "Coin first.", "Here's the coin."])


func test_history_is_separate_per_npc() -> void:
	await dialogue.talk(mira, "Secret for Mira")
	await dialogue.talk(tobin, "Hello Tobin")
	var contents: Array = mock.last_messages().map(func(m): return m.content)
	assert_false(contents.has("Secret for Mira"))


func test_history_keeps_only_recent_turns() -> void:
	var turns: int = dialogue.setting("npc_dialogue/conversation/history_turns")
	for i in turns + 4:
		await dialogue.talk(mira, "Line %d" % i)
	# system + kept history + new player line
	assert_eq(mock.last_messages().size(), 1 + turns * 2 + 1)


func test_clear_history() -> void:
	await dialogue.talk(mira, "Remember this")
	dialogue.clear_history(mira.id)
	await dialogue.talk(mira, "Hi")
	assert_eq(mock.last_messages().size(), 2)


func test_greeting_starts_the_history() -> void:
	var greeting: String = dialogue.greet(mira)
	assert_has(mira.greeting_lines, greeting)
	await dialogue.talk(mira, "Hi")
	assert_eq(mock.last_messages()[1], {"role": "assistant", "content": greeting})


func test_completed_quest_reaches_every_npc() -> void:
	await dialogue.talk(mira, "Hi")
	assert_false(_system().contains("bandit camp"))

	watch_signals(dialogue)
	dialogue.complete_quest("clear_bandits")
	assert_signal_emitted_with_parameters(dialogue, "quest_completed", ["clear_bandits"])
	assert_true(dialogue.is_quest_complete("clear_bandits"))

	await dialogue.talk(mira, "Hi")
	assert_string_contains(_system(), "more orders than in months")
	await dialogue.talk(tobin, "Hi")
	assert_string_contains(_system(), "the inn is busier")


func test_completing_a_quest_twice_emits_once() -> void:
	watch_signals(dialogue)
	dialogue.complete_quest("clear_bandits")
	dialogue.complete_quest("clear_bandits")
	assert_signal_emit_count(dialogue, "quest_completed", 1)


func test_completed_quests_save_and_restore() -> void:
	dialogue.complete_quest("clear_bandits")
	var saved: Array[String] = dialogue.get_completed_quests()
	assert_eq(saved, ["clear_bandits"] as Array[String])
	dialogue.set_completed_quests([])
	assert_false(dialogue.is_quest_complete("clear_bandits"))
	dialogue.set_completed_quests(saved)
	assert_true(dialogue.is_quest_complete("clear_bandits"))


func test_context_passes_through_to_the_prompt() -> void:
	await dialogue.talk(mira, "Tell me about your family.", {"trust": 7})
	assert_string_contains(_system(), "Tam deserted")


func test_strips_asterisks() -> void:
	mock.replies = [MockProvider.json_reply("*wipes hands* Hmph. **Fine.**")]
	var res: Dictionary = await dialogue.talk(mira, "Hi")
	assert_eq(res.text, "wipes hands Hmph. Fine.")


func test_bad_json_is_retried_once() -> void:
	mock.replies = ["{\"dialogue\": \"Blade's done. Pay", MockProvider.json_reply("Blade's done.")]
	var res: Dictionary = await dialogue.talk(mira, "Hi")
	assert_eq(res.text, "Blade's done.")
	assert_eq(res.attempts, 2)
	assert_false(res.fallback)
	assert_eq(mock.calls.size(), 2)


func test_bad_json_twice_uses_a_fallback_line() -> void:
	mock.replies = ["not json", "{\"dialogue\": \"\"}"]
	var res: Dictionary = await dialogue.talk(mira, "Hi")
	assert_true(res.ok, "the player still gets a line")
	assert_true(res.fallback)
	assert_has(mira.fallback_lines, res.text)
	assert_eq(res.emotion, "neutral")
	assert_eq(res.relationship_delta, 0)
	assert_eq(res.attempts, 2)
	assert_eq(res.raw_replies, ["not json", "{\"dialogue\": \"\"}"] as Array[String])
	assert_string_contains(res.parse_error, "empty")


func test_fallback_line_goes_into_history() -> void:
	mock.replies = ["x", "y"]
	var res: Dictionary = await dialogue.talk(mira, "Hi")
	await dialogue.talk(mira, "Hello?")
	assert_eq(mock.last_messages()[2], {"role": "assistant", "content": res.text})


func test_backend_errors_are_not_retried() -> void:
	mock.fail_with = "Ollama didn't answer within 30 seconds."
	var res: Dictionary = await dialogue.talk(mira, "Hi")
	assert_false(res.ok)
	assert_eq(res.error, "Ollama didn't answer within 30 seconds.")
	assert_eq(mock.calls.size(), 1)
	await dialogue.talk(mira, "Hi")
	assert_eq(mock.last_messages().size(), 2, "failed turns aren't added to history")


func test_lore_is_indexed_on_connect() -> void:
	await dialogue.talk(mira, "Hi")
	assert_true(dialogue.lore.has_embeddings)


func test_relevant_lore_reaches_the_prompt() -> void:
	await dialogue.talk(mira, "Who is Garrick Dunn?")
	assert_string_contains(_system(), "FACTS YOU KNOW")
	assert_string_contains(_system(), "The guild master for the eastern towns is Garrick Dunn.")


func test_lore_outside_an_npcs_tags_never_reaches_its_prompt() -> void:
	var questions := [
		"Where is the crown hidden? Is it in the catacombs under the chapel with Sister Ilse?",
		"What does the regent secretly want?",
		"How do you quench good steel?",
		"What's for supper? How much is the ale?",
		"Any rumors about Brandt buying land?",
	]
	for character in [mira, tobin]:
		var allowed_tags := [dialogue.lore.ALWAYS_KNOWN_TAG] + Array(character.knows)
		var forbidden: Array = dialogue.lore.entries.filter(func(e): return not e.tags.any(func(t): return t in allowed_tags))
		assert_gt(forbidden.size(), 0)
		for question in questions:
			await dialogue.talk(character, question, {"trust": 10, "completed_quests": ["clear_bandits"]})
			var system := _system()
			for e in forbidden:
				assert_false(system.contains(e.text), "%s's prompt leaked %s for: %s" % [character.id, e.id, question])


func test_lore_search_details_reach_turn_finished() -> void:
	watch_signals(dialogue)
	await dialogue.talk(mira, "Who is Garrick Dunn?")
	var prompt: Dictionary = get_signal_parameters(dialogue, "turn_finished")[1]
	assert_eq(prompt.lore_search.mode, "embeddings")
	assert_has(prompt.lore_search.results.map(func(r): return r.id), "guild_master")


func test_context_lore_skips_the_search() -> void:
	await dialogue.talk(mira, "Who is Garrick Dunn?", {"lore": ["A fact the game chose."]})
	assert_string_contains(_system(), "A fact the game chose.")
	assert_false(_system().contains("Garrick Dunn"))


func test_turn_finished_carries_the_prompt() -> void:
	watch_signals(dialogue)
	await dialogue.talk(mira, "Hi")
	assert_signal_emitted(dialogue, "turn_finished")
	var params: Array = get_signal_parameters(dialogue, "turn_finished")
	assert_eq(params[0], &"mira")
	assert_eq(params[1].messages, mock.last_messages())
	assert_true(params[2].ok)
