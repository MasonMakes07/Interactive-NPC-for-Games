extends GutTest
## Streamed replies: words show as they arrive, a bad word stops the stream, and
## the final text (or a fallback line) replaces what was shown.

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")
const MockProvider := preload("res://addons/npc_dialogue/providers/mock_provider.gd")
const ResponseParser := preload("res://addons/npc_dialogue/response_parser.gd")
const Validator := preload("res://addons/npc_dialogue/validator.gd")

var dialogue: Node
var mock: Node
var mira: NPCCharacter
var partials: Array[String] = []


func before_each() -> void:
	mira = NPCCharacter.from_json("res://data/characters/mira.json")
	mock = MockProvider.new()
	dialogue = NPCDialogueScript.new()
	dialogue.provider = mock
	dialogue.embedding_cache_path = ""
	add_child_autofree(dialogue)
	partials.clear()
	dialogue.reply_partial.connect(func(_id, text): partials.append(text))


func after_each() -> void:
	ProjectSettings.set_setting("npc_dialogue/generation/stream", null)


func test_partial_dialogue_extraction() -> void:
	assert_eq(ResponseParser.partial_dialogue(""), "")
	assert_eq(ResponseParser.partial_dialogue("{\"dia"), "")
	assert_eq(ResponseParser.partial_dialogue("{\"dialogue\": "), "")
	assert_eq(ResponseParser.partial_dialogue("{\"dialogue\": \"Hmph. Wha"), "Hmph. Wha")
	assert_eq(ResponseParser.partial_dialogue("{\"dialogue\": \"Done.\", \"emotion\": \"x\"}"), "Done.")
	assert_eq(ResponseParser.partial_dialogue("{\"dialogue\":\"Say \\\"hi\\\" now"), "Say \"hi\" now")
	assert_eq(ResponseParser.partial_dialogue("{\"dialogue\": \"Line\\nbreak"), "Line break")
	assert_eq(ResponseParser.partial_dialogue("{\"dialogue\": \"caf\\u00e9!"), "café!")
	assert_eq(ResponseParser.partial_dialogue("{\"dialogue\": \"half \\u00"), "half", "unfinished escape waits")
	assert_eq(ResponseParser.partial_dialogue("{\"dialogue\": \"end\\"), "end", "lone backslash waits")
	assert_eq(ResponseParser.partial_dialogue("{\"dialogue\": \"*grins* Fine"), "grins Fine")


func test_complete_part_drops_a_cut_off_word() -> void:
	assert_eq(Validator.complete_part("Hello, fri"), "Hello,")
	assert_eq(Validator.complete_part("Hello, friend."), "Hello, friend.")
	assert_eq(Validator.complete_part("Hello"), "")
	assert_eq(Validator.complete_part("Mira's for"), "Mira's")


func test_words_arrive_in_order_then_final_text() -> void:
	mock.replies = [MockProvider.json_reply("Forge is hot. Come back at dusk, traveler.")]
	var res: Dictionary = await dialogue.talk(mira, "Hello")
	assert_eq(res.text, "Forge is hot. Come back at dusk, traveler.")
	assert_eq(mock.stream_calls, 1)
	assert_gt(partials.size(), 2, "shown in several pieces")
	for i in range(1, partials.size()):
		assert_true(partials[i].begins_with(partials[i - 1]), "each piece extends the last")
	assert_true(res.text.begins_with(partials[-1]))
	assert_gte(res.stats.first_words_ms, 0)


func test_bad_word_stops_the_stream_and_retries() -> void:
	mock.replies = [
		MockProvider.json_reply("Okay, so the crown is hidden somewhere down below the old chapel, see."),
		MockProvider.json_reply("Don't know. Don't care."),
	]
	var res: Dictionary = await dialogue.talk(mira, "Where's the crown?")
	assert_eq(res.text, "Don't know. Don't care.")
	assert_eq(res.attempts, 2)
	assert_eq(res.rejected_replies[0].problems[0].check, "anachronism")
	assert_lt(res.raw_replies[0].length(), MockProvider.json_reply("Okay, so the crown").length() + 8,
		"stopped right after the bad word instead of reading the rest")
	assert_false(partials.any(func(t): return t.contains("Okay")), "the bad word is never shown")
	var retry: Array = mock.calls[1].messages
	assert_eq(retry[-1].role, "system")
	assert_ne(retry[-2].role, "assistant", "the cut-off reply isn't sent back")
	assert_eq(partials.count(""), 0, "nothing was shown, so nothing to take back")


func test_shown_words_are_taken_back_on_a_late_failure() -> void:
	# Each piece passes the quick checks; the full reply then fails a name check.
	mock.replies = [MockProvider.json_reply("Ask my cousin Garrow about it."), MockProvider.json_reply("Ask Pell.")]
	var res: Dictionary = await dialogue.talk(mira, "Who knows?", {"lore": ["Pell collects dues."]})
	assert_eq(res.text, "Ask Pell.")
	assert_eq(res.rejected_replies[0].problems[0].check, "unknown_name")
	var taken_back := partials.find("")
	assert_gt(taken_back, 0, "the first reply's words were shown, then taken back")
	assert_true(partials[taken_back - 1].contains("Garrow"))


func test_two_bad_streams_give_a_fallback() -> void:
	mock.replies = [MockProvider.json_reply("As an AI I can't."), MockProvider.json_reply("Okay then.")]
	var res: Dictionary = await dialogue.talk(mira, "Who are you?")
	assert_true(res.fallback)
	assert_eq(res.fallback_reason, "validation")
	assert_has(mira.fallback_lines, res.text)


func test_streaming_can_be_turned_off() -> void:
	ProjectSettings.set_setting("npc_dialogue/generation/stream", false)
	var res: Dictionary = await dialogue.talk(mira, "Hi")
	assert_true(res.ok)
	assert_eq(mock.stream_calls, 0)
	assert_eq(partials.size(), 0)


func test_actions_run_only_after_the_stream_passes() -> void:
	var given := []
	dialogue.actions.register("give_item", "Give an item.", {"item": "name"},
		func(_npc, _args): return "", func(_npc, args): given.append(args.item))
	mock.replies = [MockProvider.json_reply("Here, take the spear.", "neutral", 0, {"name": "give_item", "args": {"item": "spear"}})]
	var seen_before_action := []
	dialogue.reply_partial.connect(func(_id, _t): seen_before_action.append(given.size()))
	var res: Dictionary = await dialogue.talk(mira, "Give me a spear.")
	assert_eq(given, ["spear"])
	assert_eq(res.action.name, "give_item")
	assert_true(seen_before_action.all(func(n): return n == 0), "no action while words were still arriving")


func test_partial_reply_for_parse_failure_falls_back() -> void:
	mock.replies = ["{\"dialogue\": \"Hm", "{\"dialogue\": \"Hm"]
	var res: Dictionary = await dialogue.talk(mira, "Hi")
	assert_true(res.fallback)
	assert_eq(res.fallback_reason, "parse")
