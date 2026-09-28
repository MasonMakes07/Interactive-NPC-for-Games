extends GutTest
## What reaches the model, and what never does.

const PromptBuilder := preload("res://addons/npc_dialogue/prompt_builder.gd")
const BIG_BUDGET := 100000

var mira: NPCCharacter


func before_each() -> void:
	mira = NPCCharacter.from_json("res://data/characters/mira.json")


func _system(prompt: Dictionary) -> String:
	return prompt.messages[0].content


# --- Structure ---------------------------------------------------------------

func test_messages_are_system_then_history_then_player() -> void:
	var history := [
		{"role": "assistant", "content": "Hmph. What d'you need?"},
		{"role": "user", "content": "A sword."},
		{"role": "assistant", "content": "Coin first."},
	]
	var prompt := PromptBuilder.build(mira, history, "Here's the coin.", {}, BIG_BUDGET)
	var roles: Array = prompt.messages.map(func(m): return m.role)
	assert_eq(roles, ["system", "assistant", "user", "assistant", "user"])
	assert_eq(prompt.messages[-1].content, "Here's the coin.")


func test_system_prompt_contains_the_character_sheet() -> void:
	var system := _system(PromptBuilder.build(mira, [], "Hi", {"world": "A frontier town."}, BIG_BUDGET))
	assert_string_contains(system, "You are Mira, the blacksmith of Eastwatch.")
	assert_string_contains(system, "A frontier town.")
	assert_string_contains(system, "About you and your world:\n- " + mira.context_notes[0])
	assert_string_contains(system, mira.personality)
	assert_string_contains(system, mira.speech_style)
	assert_string_contains(system, "guild politics", "knows tags are made readable")
	assert_string_contains(system, mira.example_lines[0])


func test_rules_come_last() -> void:
	var system := _system(PromptBuilder.build(mira, [], "Hi", {"lore": ["A fact."], "memories": ["A memory."]}, BIG_BUDGET))
	var rules_at := system.rfind("RULES")
	assert_gt(rules_at, system.find("WHO YOU ARE"))
	assert_gt(rules_at, system.find("FACTS YOU KNOW"))
	assert_gt(rules_at, system.find("WHAT YOU REMEMBER"))


# --- Player input ------------------------------------------------------------

func test_player_text_is_trimmed_and_capped() -> void:
	var long_text := "  " + "a".repeat(500) + "  "
	var prompt := PromptBuilder.build(mira, [], long_text, {}, BIG_BUDGET)
	assert_eq(prompt.player_text.length(), PromptBuilder.MAX_PLAYER_CHARS)
	assert_eq(prompt.messages[-1].content, prompt.player_text)


# --- Knowledge gating --------------------------------------------------------

func test_secret_hidden_below_min_trust() -> void:
	var system := _system(PromptBuilder.build(mira, [], "Hi", {"trust": 6}, BIG_BUDGET))
	assert_false(system.contains("Tam deserted"))


func test_secret_shared_at_min_trust() -> void:
	var system := _system(PromptBuilder.build(mira, [], "Hi", {"trust": 7}, BIG_BUDGET))
	assert_string_contains(system, "Tam deserted")


func test_story_fact_hidden_until_quest_complete() -> void:
	var system := _system(PromptBuilder.build(mira, [], "Hi", {"completed_quests": ["some_other_quest"]}, BIG_BUDGET))
	assert_false(system.contains("bandit camp"))
	assert_false(system.contains("WHAT HAS HAPPENED RECENTLY"))


func test_story_fact_shown_after_quest_complete() -> void:
	var system := _system(PromptBuilder.build(mira, [], "Hi", {"completed_quests": ["clear_bandits"]}, BIG_BUDGET))
	assert_string_contains(system, "WHAT HAS HAPPENED RECENTLY")
	assert_string_contains(system, "cleared out the bandit camp")


func test_never_reveal_keywords_never_reach_the_prompt() -> void:
	# Even with everything unlocked, forbidden topics stay out.
	var context := {"trust": 10, "completed_quests": ["clear_bandits"], "world": FileAccess.get_file_as_string("res://data/world.txt")}
	var system := _system(PromptBuilder.build(mira, [], "Where is the crown?", context, BIG_BUDGET)).to_lower()
	for topic in mira.never_reveal:
		for keyword in topic.keywords:
			assert_false(system.contains(str(keyword).to_lower()), "\"%s\" leaked into the prompt" % keyword)


# --- Token budget ------------------------------------------------------------

func test_everything_fits_in_a_big_budget() -> void:
	var history := [{"role": "user", "content": "Hi"}, {"role": "assistant", "content": "Hmph."}]
	var prompt := PromptBuilder.build(mira, history, "Hi", {"lore": ["A."], "memories": ["B."], "game_state": {"time_of_day": "dusk"}}, BIG_BUDGET)
	assert_eq(prompt.dropped, {"game_state": 0, "lore": 0, "memories": 0, "history": 0})
	assert_lte(prompt.estimated_tokens, BIG_BUDGET)


func test_oldest_history_is_dropped_first() -> void:
	var baseline: int = PromptBuilder.build(mira, [], "Hi", {}, BIG_BUDGET).estimated_tokens
	var history := []
	for i in 10:
		history.append({"role": "user", "content": "Message number %d, padded out to cost a few tokens." % i})
	# Room for roughly three history messages.
	var prompt := PromptBuilder.build(mira, history, "Hi", {}, baseline + 60)
	var kept: Array = prompt.messages.slice(1, -1)
	assert_between(kept.size(), 1, 9)
	assert_eq(prompt.dropped.history, 10 - kept.size())
	assert_eq(kept[-1].content, history[-1].content, "the newest message is kept")
	assert_eq(kept[0].content, history[10 - kept.size()].content, "kept messages are the most recent, in order")
	assert_lte(prompt.estimated_tokens, baseline + 60)


func test_memories_dropped_before_lore_before_game_state() -> void:
	var baseline: int = PromptBuilder.build(mira, [], "Hi", {}, BIG_BUDGET).estimated_tokens
	var lore := []
	var memories := []
	for i in 30:
		lore.append("Lore fact number %d about the town of Eastwatch." % i)
		memories.append("Memory number %d about something the traveler did." % i)
	var context := {"game_state": {"time_of_day": "dusk"}, "lore": lore, "memories": memories}
	var prompt := PromptBuilder.build(mira, [], "Hi", context, baseline + 80)
	assert_eq(prompt.dropped.game_state, 0, "game state kept")
	assert_between(prompt.dropped.lore, 1, 29, "some lore kept, some dropped")
	assert_eq(prompt.dropped.memories, 30, "memories dropped first")
	assert_string_contains(_system(prompt), "time of day: dusk")


func test_core_sections_survive_a_zero_budget() -> void:
	var history := [{"role": "user", "content": "Hi"}]
	var prompt := PromptBuilder.build(mira, history, "Hi", {"trust": 7, "completed_quests": ["clear_bandits"], "lore": ["A."]}, 0)
	var system := _system(prompt)
	assert_string_contains(system, "You are Mira")
	assert_string_contains(system, "RULES")
	assert_string_contains(system, "Tam deserted", "unlocked secrets are part of the core")
	assert_string_contains(system, "bandit camp", "story progress is never dropped")
	assert_eq(prompt.dropped.lore, 1)
	assert_eq(prompt.dropped.history, 1)
	assert_eq(prompt.messages[-1].content, "Hi", "the player's line is always sent")


func test_estimate_tokens_rounds_up() -> void:
	assert_eq(PromptBuilder.estimate_tokens(""), 0)
	assert_eq(PromptBuilder.estimate_tokens("abc"), 1)
	assert_eq(PromptBuilder.estimate_tokens("a".repeat(35)), 10)
