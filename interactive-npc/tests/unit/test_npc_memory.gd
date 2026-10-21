extends GutTest
## Conversation memories and save/load in NPCDialogue, on MockProvider.

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")
const MockProvider := preload("res://addons/npc_dialogue/providers/mock_provider.gd")
const ResponseParser := preload("res://addons/npc_dialogue/response_parser.gd")
const SLOT_A := "user://test_saves/slot_a/npc_state.json"
const SLOT_B := "user://test_saves/slot_b/npc_state.json"

var dialogue: Node
var mock: Node
var mira: NPCCharacter
var tobin: NPCCharacter


func before_each() -> void:
	mira = NPCCharacter.from_json("res://data/characters/mira.json")
	tobin = NPCCharacter.from_json("res://data/characters/tobin.json")
	mock = MockProvider.new()
	dialogue = NPCDialogueScript.new()
	dialogue.provider = mock
	dialogue.embedding_cache_path = ""
	add_child_autofree(dialogue)


func after_each() -> void:
	for path in [SLOT_A, SLOT_B]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


func _system() -> String:
	return mock.last_messages()[0].content


## Has a conversation with Mira that she'll summarize into `memory_text`.
func _conversation_with_mira(memory_text: String, importance := 6) -> Dictionary:
	mock.replies = [MockProvider.json_reply("Spear's three silvers."), MockProvider.memory_reply(memory_text, importance)]
	await dialogue.talk(mira, "I need a spear to hunt the wolf that killed my sheep.")
	return await dialogue.end_conversation(mira)


# --- Memories --------------------------------------------------------------

func test_ending_a_conversation_forms_a_memory() -> void:
	watch_signals(dialogue)
	var res := await _conversation_with_mira("They want a spear to hunt a wolf. Paid up front, which I liked.")
	assert_true(res.ok)
	assert_eq(res.memory.text, "They want a spear to hunt a wolf. Paid up front, which I liked.")
	assert_eq(res.memory.importance, 6)
	assert_eq(res.memory.source, "conversation")
	assert_signal_emitted(dialogue, "memory_added")
	var summary_call: Dictionary = mock.calls.back()
	assert_eq(summary_call.response_format, ResponseParser.MEMORY_SCHEMA)
	assert_string_contains(summary_call.messages[1].content, "Traveler: I need a spear to hunt the wolf")
	assert_string_contains(summary_call.messages[1].content, "Mira: Spear's three silvers.")


func test_memory_reaches_the_next_conversation() -> void:
	await _conversation_with_mira("They want a spear to hunt a wolf.")
	await dialogue.talk(mira, "Remember me?")
	assert_string_contains(_system(), "WHAT YOU REMEMBER ABOUT THIS TRAVELER")
	assert_string_contains(_system(), "- They want a spear to hunt a wolf.")
	assert_eq(mock.last_messages().size(), 2, "the old conversation's history is gone; only the memory carries over")


func test_no_memory_without_player_lines() -> void:
	dialogue.greet(mira)
	var res: Dictionary = await dialogue.end_conversation(mira)
	assert_null(res.memory)
	assert_eq(mock.calls.size(), 0)


func test_ending_with_no_conversation_is_harmless() -> void:
	var res: Dictionary = await dialogue.end_conversation(mira)
	assert_true(res.ok)
	assert_null(res.memory)


func test_bad_summary_forms_no_memory() -> void:
	mock.replies = [MockProvider.json_reply("Hm."), "not json"]
	await dialogue.talk(mira, "Hello.")
	var res: Dictionary = await dialogue.end_conversation(mira)
	assert_false(res.ok)
	assert_eq(dialogue.memory.memories("mira").size(), 0)


func test_goodbye_ends_the_conversation() -> void:
	mock.replies = [MockProvider.json_reply("Off with you."), MockProvider.memory_reply("They left in a hurry.")]
	await dialogue.talk(mira, "Thanks, goodbye!")
	if dialogue.memory.memories("mira").is_empty():
		await wait_for_signal(dialogue.memory_added, 2.0)
	assert_eq(dialogue.memory.memories("mira")[0].text, "They left in a hurry.")


func test_idle_conversations_end() -> void:
	mock.replies = [MockProvider.json_reply("Hm."), MockProvider.memory_reply("They stood there saying nothing.")]
	await dialogue.talk(mira, "...")
	dialogue.end_idle_conversations(Time.get_ticks_msec() + 10_000_000)
	if dialogue.memory.memories("mira").is_empty():
		await wait_for_signal(dialogue.memory_added, 2.0)
	assert_eq(dialogue.memory.memories("mira").size(), 1)


func test_remember_adds_an_event_memory() -> void:
	var m: Dictionary = dialogue.remember(mira, "They paid double for the sword.", 8)
	assert_eq(m.source, "event")
	await dialogue.talk(mira, "Hello again.")
	assert_string_contains(_system(), "They paid double for the sword.")


func test_only_the_top_memories_reach_the_prompt() -> void:
	for i in 6:
		dialogue.remember(mira, "Memory number %d." % i, 5)
	watch_signals(dialogue)
	await dialogue.talk(mira, "Hello again.")
	var prompt: Dictionary = get_signal_parameters(dialogue, "turn_finished")[1]
	assert_eq(prompt.memory_search.size(), dialogue.setting("npc_dialogue/memory/top_k"))


func test_memories_are_per_npc() -> void:
	await _conversation_with_mira("They want a spear to hunt a wolf.")
	await dialogue.talk(tobin, "Hello.")
	assert_false(_system().contains("spear"))


func test_end_all_conversations_waits_for_memories() -> void:
	mock.replies = [MockProvider.json_reply("Hm."), MockProvider.json_reply("Welcome!"), MockProvider.memory_reply("Mira's memory."), MockProvider.memory_reply("Tobin's memory.")]
	await dialogue.talk(mira, "Hello.")
	await dialogue.talk(tobin, "Hello.")
	await dialogue.end_all_conversations()
	assert_eq(dialogue.memory.memories("mira").size(), 1)
	assert_eq(dialogue.memory.memories("tobin").size(), 1)


func test_replies_go_ahead_of_queued_memories() -> void:
	await dialogue.talk(tobin, "Hello.")
	mock.replies = [MockProvider.json_reply("Busy."), MockProvider.json_reply("Still busy."), MockProvider.memory_reply("Tobin's memory.")]
	mock.delay_sec = 0.1
	dialogue.talk(mira, "Hello.")  # running
	dialogue.end_conversation(tobin)  # queued
	var res: Dictionary = await dialogue.talk(mira, "Got work?")  # goes ahead of Tobin's memory
	assert_eq(res.text, "Still busy.")
	assert_eq(mock.calls.back().messages.back().content, "Got work?")
	await wait_for_signal(dialogue.memory_added, 2.0)
	assert_eq(dialogue.memory.memories("tobin").size(), 1)


func test_a_reply_pauses_a_memory_being_formed() -> void:
	await dialogue.talk(mira, "Hello.")
	mock.replies = [MockProvider.json_reply("Welcome!"), MockProvider.memory_reply("Mira's memory.")]
	mock.delay_sec = 0.3
	dialogue.end_conversation(mira)
	await wait_frames(2)  # Mira's memory is being formed
	var started := Time.get_ticks_msec()
	var res: Dictionary = await dialogue.talk(tobin, "Hello.")
	assert_eq(res.text, "Welcome!")
	assert_lt(res.stats.queue_ms, 100, "didn't wait for the memory")
	assert_lt(Time.get_ticks_msec() - started, 550, "only the reply's own time")
	await wait_for_signal(dialogue.memory_added, 2.0)
	assert_eq(dialogue.memory.memories("mira").size(), 1, "the memory still forms afterwards")
	assert_eq(dialogue.memory.memories("mira")[0].text, "Mira's memory.")


func test_reset_forgets_everything() -> void:
	await _conversation_with_mira("They want a spear.")
	dialogue.reset(mira)
	assert_eq(dialogue.memory.memories("mira").size(), 0)


# --- Save and load -----------------------------------------------------------

func test_save_and_load_state() -> void:
	await _conversation_with_mira("They want a spear to hunt a wolf.")
	dialogue.complete_quest("clear_bandits")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(dialogue.save_state()))

	assert_true(dialogue.load_state({}), "an empty state starts fresh")
	assert_eq(dialogue.memory.memories("mira").size(), 0)
	assert_false(dialogue.is_quest_complete("clear_bandits"))

	watch_signals(dialogue)
	assert_true(dialogue.load_state(saved))
	assert_signal_emitted(dialogue, "state_loaded")
	assert_true(dialogue.is_quest_complete("clear_bandits"))
	await dialogue.talk(mira, "Remember me?")
	assert_string_contains(_system(), "They want a spear to hunt a wolf.")


func test_unknown_save_data_is_rejected() -> void:
	dialogue.remember(mira, "Keep me.")
	assert_false(dialogue.load_state({"version": 99, "npcs": {}}))
	assert_false(dialogue.load_state({"version": 1, "npcs": {"mira": "garbage"}}))
	assert_eq(dialogue.memory.memories("mira").size(), 1, "nothing changed")


func test_save_slots_are_independent() -> void:
	await _conversation_with_mira("They want a spear to hunt a wolf.")
	assert_true(dialogue.save_to_file(SLOT_A))
	assert_false(dialogue.load_from_file(SLOT_B), "an empty slot loads as fresh")
	await dialogue.talk(mira, "Remember me?")
	assert_false(_system().contains("spear"), "slot B knows nothing")
	assert_true(dialogue.load_from_file(SLOT_A))
	await dialogue.talk(mira, "Remember me?")
	assert_string_contains(_system(), "They want a spear to hunt a wolf.")
