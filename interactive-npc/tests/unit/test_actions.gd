extends GutTest
## Actions and game state: the registry, the reply format, and NPCDialogue's
## check-then-perform flow, on MockProvider.

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")
const MockProvider := preload("res://addons/npc_dialogue/providers/mock_provider.gd")
const ResponseParser := preload("res://addons/npc_dialogue/response_parser.gd")
const PromptBuilder := preload("res://addons/npc_dialogue/prompt_builder.gd")
const ActionRegistry := preload("res://addons/npc_dialogue/action_registry.gd")
const DemoGame := preload("res://demo/demo_game.gd")

var dialogue: Node
var mock: Node
var game: DemoGame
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
	game = DemoGame.new()
	game.connect_to(dialogue)


func _system() -> String:
	return mock.last_messages()[0].content


func _give(item: String) -> Dictionary:
	return {"name": "give_item", "args": {"item": item}}


# --- Registry ----------------------------------------------------------------

func test_registry_checks_names_params_and_the_games_rule() -> void:
	var registry := ActionRegistry.new()
	var performed := []
	registry.register("wave", "Wave.", {"at": "who"}, func(_c, args): return "" if args.at == "traveler" else "nobody there", func(_c, args): performed.append(args.at))
	assert_eq(registry.problem_with(mira, {"name": "dance", "args": {}}), "there is no action called \"dance\"")
	assert_eq(registry.problem_with(mira, {"name": "wave", "args": {}}), "\"wave\" needs \"at\"")
	assert_eq(registry.problem_with(mira, {"name": "wave", "args": {"at": "ghost"}}), "nobody there")
	assert_eq(registry.problem_with(mira, {"name": "wave", "args": {"at": "traveler"}}), "")
	registry.perform(mira, {"name": "wave", "args": {"at": "traveler"}})
	assert_eq(performed, ["traveler"])


func test_sheet_can_limit_an_npcs_actions() -> void:
	var registry := ActionRegistry.new()
	registry.register("give_item", "", {}, func(_c, _a): return "", func(_c, _a): pass)
	registry.register("start_quest", "", {}, func(_c, _a): return "", func(_c, _a): pass)
	mira.actions.assign(["give_item"])
	assert_eq(registry.available_for(mira).map(func(a): return a.name), ["give_item"])
	assert_eq(registry.problem_with(mira, {"name": "start_quest", "args": {}}), "you can't do \"start_quest\"")
	assert_eq(registry.available_for(tobin).size(), 2, "an empty list allows everything")


# --- Reply format ------------------------------------------------------------

func test_schema_adds_do_and_do_with() -> void:
	var schema := ResponseParser.schema_for([{"name": "give_item", "params": {"item": "x"}}, {"name": "start_quest", "params": {"quest": "y"}}])
	assert_eq(schema.properties.do.enum, ["none", "give_item", "start_quest"])
	assert_eq(schema.properties.do_with.required, ["item", "quest"])
	assert_has(schema.required, "do")
	assert_eq(ResponseParser.schema_for([]), ResponseParser.SCHEMA)
	assert_false(ResponseParser.SCHEMA.properties.has("do"), "the shared SCHEMA isn't modified")


func test_field_names_sort_dialogue_then_do_then_do_with() -> void:
	# Ollama emits fields alphabetically; the NPC should speak, then choose, then fill details.
	var keys: Array = ResponseParser.schema_for([{"name": "a", "params": {"p": ""}}]).properties.keys()
	keys.sort()
	assert_eq(keys.slice(0, 3), ["dialogue", "do", "do_with"])


func test_parse_reads_the_action() -> void:
	var r := ResponseParser.parse('{"dialogue": "Here.", "do": "give_item", "do_with": {"item": "spear", "quest": ""}}')
	assert_eq(r.action, {"name": "give_item", "args": {"item": "spear"}}, "unused details are dropped")
	assert_null(ResponseParser.parse('{"dialogue": "Hm.", "do": "none", "do_with": {"item": ""}}').action)
	assert_null(ResponseParser.parse('{"dialogue": "Hm."}').action)
	assert_eq(ResponseParser.parse('{"dialogue": "Go.", "do": "start_quest", "do_with": {"item": "none", "quest": "wolf_hunt"}}').action.args, {"quest": "wolf_hunt"})


func test_prompt_lists_actions_only_when_there_are_some() -> void:
	var context := {"actions": dialogue.actions.available_for(mira)}
	var system: String = PromptBuilder.build(mira, [], "Hi", context, 100000).messages[0].content
	assert_string_contains(system, "THINGS YOU CAN DO")
	assert_string_contains(system, "- give_item: Hand the traveler one item you have.")
	assert_string_contains(system, "\"do\": what Mira does")
	assert_lt(system.find("THINGS YOU CAN DO"), system.find("RULES"))
	var plain: String = PromptBuilder.build(mira, [], "Hi", {}, 100000).messages[0].content
	assert_false(plain.contains("THINGS YOU CAN DO"))
	assert_false(plain.contains("\"do\""))


func test_lists_in_game_state_read_naturally() -> void:
	var system: String = PromptBuilder.build(mira, [], "Hi", {"game_state": {"items_you_have": ["spear", "iron sword"], "tasks": []}}, 100000).messages[0].content
	assert_string_contains(system, "- items you have: spear, iron sword")
	assert_string_contains(system, "- tasks: none")


# --- Game state ---------------------------------------------------------------

func test_context_provider_fills_right_now() -> void:
	await dialogue.talk(mira, "Hi")
	assert_string_contains(_system(), "RIGHT NOW")
	assert_string_contains(_system(), "- items you have: spear, iron sword, horseshoes")
	assert_string_contains(_system(), "(id: wolf_hunt)")
	assert_eq(mock.calls[0].response_format, ResponseParser.schema_for(dialogue.actions.available_for(mira)))


func test_explicit_game_state_wins() -> void:
	await dialogue.talk(mira, "Hi", {"game_state": {"weather": "rain"}})
	assert_string_contains(_system(), "- weather: rain")
	assert_false(_system().contains("- items you have:"))


# --- Check, then perform -------------------------------------------------------

func test_valid_action_is_performed() -> void:
	watch_signals(dialogue)
	mock.replies = [MockProvider.json_reply("Here. Don't snap it.", "neutral", 0, _give("spear"))]
	var res: Dictionary = await dialogue.talk(mira, "Ten silvers for a spear.")
	assert_eq(res.action, _give("spear"))
	assert_eq(game.player_items, ["spear"] as Array[String])
	assert_does_not_have(game.npc_items.mira_shop, "spear")
	assert_signal_emitted_with_parameters(dialogue, "action_performed", [&"mira", _give("spear")])


func test_impossible_action_is_retried_with_the_reason() -> void:
	mock.replies = [
		MockProvider.json_reply("Here's your war hammer.", "neutral", 0, _give("war hammer")),
		MockProvider.json_reply("Don't have one. Spear?"),
	]
	var res: Dictionary = await dialogue.talk(mira, "Give me a war hammer.")
	assert_eq(res.text, "Don't have one. Spear?")
	assert_null(res.action)
	assert_false(res.fallback)
	assert_eq(res.rejected_actions.size(), 1)
	assert_eq(res.rejected_actions[0].reason, "you don't have \"war hammer\" to give")
	var retry: Array = mock.calls[1].messages
	assert_eq(retry[-2], {"role": "assistant", "content": res.raw_replies[0]}, "the NPC sees what it tried")
	assert_string_contains(retry[-1].content, "That can't happen: you don't have \"war hammer\" to give.")
	assert_eq(retry[-1].role, "system")
	assert_eq(game.player_items.size(), 0)


func test_impossible_twice_uses_a_fallback_and_does_nothing() -> void:
	mock.replies = [
		MockProvider.json_reply("Here's a war hammer.", "neutral", 0, _give("war hammer")),
		MockProvider.json_reply("Fine, here's a horse.", "neutral", 0, _give("horse")),
	]
	var res: Dictionary = await dialogue.talk(mira, "Give me something.")
	assert_true(res.fallback)
	assert_has(mira.fallback_lines, res.text)
	assert_null(res.action)
	assert_eq(res.rejected_actions.size(), 2)
	assert_eq(game.player_items.size(), 0, "nothing the NPC didn't have was given")


func test_unknown_action_name_is_rejected() -> void:
	mock.replies = [MockProvider.json_reply("Take my horse.", "neutral", 0, {"name": "give_horse", "args": {}}), MockProvider.json_reply("No.")]
	var res: Dictionary = await dialogue.talk(mira, "Give me your horse.")
	assert_eq(res.rejected_actions[0].reason, "there is no action called \"give_horse\"")


func test_quest_can_only_be_given_once() -> void:
	var quest := {"name": "start_quest", "args": {"quest": "wolf_hunt"}}
	mock.replies = [MockProvider.json_reply("Kill the wolf.", "neutral", 0, quest), MockProvider.json_reply("Again.", "neutral", 0, quest), MockProvider.json_reply("Already did.")]
	await dialogue.talk(mira, "Any work?")
	assert_eq(game.player_quests, ["wolf_hunt"] as Array[String])
	var res: Dictionary = await dialogue.talk(mira, "Any more work?")
	assert_eq(res.rejected_actions[0].reason, "the traveler is already doing \"wolf_hunt\"")
	assert_eq(game.player_quests.size(), 1)


func test_actions_are_remembered() -> void:
	mock.replies = [MockProvider.json_reply("Here.", "neutral", 0, _give("spear")), MockProvider.memory_reply("Sold them a spear.")]
	await dialogue.talk(mira, "Ten silvers for a spear.")
	await dialogue.end_conversation(mira)
	var summary_input: String = mock.calls.back().messages[1].content
	assert_string_contains(summary_input, "(Mira did give_item (item: spear))")


func test_describe_action() -> void:
	assert_eq(NPCDialogueScript.describe_action(_give("spear")), "give_item (item: spear)")
	assert_eq(NPCDialogueScript.describe_action({"name": "wave", "args": {}}), "wave")
