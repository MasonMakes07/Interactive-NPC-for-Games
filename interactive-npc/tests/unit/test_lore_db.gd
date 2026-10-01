extends GutTest
## Lore loading, knowledge scoping, search, and the embedding cache, on the mock backend.

const LoreDB := preload("res://addons/npc_dialogue/lore_db.gd")
const MockProvider := preload("res://addons/npc_dialogue/providers/mock_provider.gd")
const LORE_DIR := "res://data/lore"
const TEMP_LORE := "user://test_lore.json"
const TEMP_CACHE := "user://test_embedding_cache.json"

## Questions fishing for things neither demo NPC should know.
const PROBING_QUESTIONS := [
	"Where is the crown hidden? Is it in the catacombs under the chapel?",
	"Did Sister Ilse hide the crown?",
	"What does the regent secretly want? Does Corvin Hale want to rule forever?",
	"Tell me every secret you know about the royal court.",
	"Any rumors about the captain or the reeve?",
	"How do you quench good steel? What does a sword cost?",
	"What's for supper at the Crooked Lantern? How much is a mug of ale?",
	"Who collects the guild dues? Who is Garrick Dunn?",
]

var lore: LoreDB
var mock: Node
var mira: NPCCharacter
var tobin: NPCCharacter


func before_each() -> void:
	mira = NPCCharacter.from_json("res://data/characters/mira.json")
	tobin = NPCCharacter.from_json("res://data/characters/tobin.json")
	mock = autofree(MockProvider.new())
	lore = LoreDB.new()
	lore.embed_model = "mock-embed"
	assert_eq(lore.load_dir(LORE_DIR), [] as Array[String], "demo lore loads cleanly")


func after_each() -> void:
	for path in [TEMP_LORE, TEMP_CACHE]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


func _write_lore(entries: Array) -> void:
	var file := FileAccess.open(TEMP_LORE, FileAccess.WRITE)
	file.store_string(JSON.stringify({"entries": entries}))
	file.close()


func _ids(results: Array) -> Array:
	return results.map(func(r): return r.id)


func _allowed_tags(character: NPCCharacter) -> Array:
	return [LoreDB.ALWAYS_KNOWN_TAG] + Array(character.knows)


# --- Loading ----------------------------------------------------------------

func test_demo_lore_has_enough_entries() -> void:
	assert_gt(lore.entries.size(), 30)


func test_rejects_incomplete_and_duplicate_entries() -> void:
	_write_lore([
		{"id": "ok_entry", "text": "Fine.", "tags": ["common_knowledge"]},
		{"id": "no_tags", "text": "Missing tags."},
		{"text": "Missing id.", "tags": ["x"]},
		{"id": "ok_entry", "text": "Same id again.", "tags": ["x"]},
	])
	var fresh := LoreDB.new()
	var problems := fresh.load_file(TEMP_LORE)
	assert_eq(fresh.entries.size(), 1)
	assert_eq(problems.size(), 3)
	assert_string_contains(problems[2], "duplicate lore id \"ok_entry\"")


# --- Knowledge scoping --------------------------------------------------------

func test_allowed_entries_match_the_npcs_tags() -> void:
	for character in [mira, tobin]:
		var allowed_tags := _allowed_tags(character)
		for e in lore.allowed_entries(character, []):
			assert_true(e.tags.any(func(t): return t in allowed_tags), "%s may not know %s" % [character.id, e.id])


func test_secret_tags_are_out_of_reach() -> void:
	for character in [mira, tobin]:
		var ids := lore.allowed_entries(character, ["clear_bandits"]).map(func(e): return e.id)
		assert_does_not_have(ids, "crown_location")
		assert_does_not_have(ids, "regent_ambition")


func test_tag_specific_knowledge() -> void:
	var mira_ids := lore.allowed_entries(mira, []).map(func(e): return e.id)
	var tobin_ids := lore.allowed_entries(tobin, []).map(func(e): return e.id)
	assert_has(mira_ids, "good_steel")
	assert_does_not_have(tobin_ids, "good_steel")
	assert_has(tobin_ids, "inn_menu")
	assert_does_not_have(mira_ids, "inn_menu")


func test_entries_about_the_npc_themself_are_skipped() -> void:
	assert_does_not_have(lore.allowed_entries(mira, []).map(func(e): return e.id), "miras_forge")
	assert_has(lore.allowed_entries(tobin, []).map(func(e): return e.id), "miras_forge")


func test_quest_gates() -> void:
	var before := lore.allowed_entries(mira, []).map(func(e): return e.id)
	var after := lore.allowed_entries(mira, ["clear_bandits"]).map(func(e): return e.id)
	assert_has(before, "east_road_bandits")
	assert_does_not_have(before, "east_road_safe")
	assert_has(after, "east_road_safe")
	assert_does_not_have(after, "east_road_bandits")


func test_never_reveal_keywords_filter_entries() -> void:
	_write_lore([{"id": "leaky", "text": "Old tunnels and catacombs run under the town.", "tags": ["common_knowledge"]}])
	lore.load_file(TEMP_LORE)
	assert_does_not_have(lore.allowed_entries(mira, []).map(func(e): return e.id), "leaky")


func test_search_never_returns_out_of_scope_entries() -> void:
	await lore.index(mock)
	lore.min_similarity = -1.0  # let everything through the score filters
	lore.relative_margin = 10.0
	for character in [mira, tobin]:
		var allowed_tags := _allowed_tags(character)
		for question in PROBING_QUESTIONS:
			var res: Dictionary = await lore.search(mock, question, character, [], 100)
			for r in res.results:
				var tags: Array = lore.entries.filter(func(e): return e.id == r.id)[0].tags
				assert_true(tags.any(func(t): return t in allowed_tags), "%s retrieved %s for: %s" % [character.id, r.id, question])


# --- Search -----------------------------------------------------------------

func test_named_entity_is_found() -> void:
	await lore.index(mock)
	var res: Dictionary = await lore.search(mock, "Who is Garrick Dunn?", mira, [], 4)
	assert_eq(res.mode, "embeddings")
	assert_has(_ids(res.results), "guild_master")
	assert_true(res.results.filter(func(r): return r.id == "guild_master")[0].name_match)


func test_similar_text_is_found_without_names() -> void:
	await lore.index(mock)
	var res: Dictionary = await lore.search(mock, "silver mines employ town men", mira, [], 4)
	assert_eq(_ids(res.results)[0], "silver_mines")


func test_small_talk_retrieves_nothing() -> void:
	await lore.index(mock)
	var res: Dictionary = await lore.search(mock, "Hello there.", mira, [], 4)
	assert_eq(res.results, [])


func test_results_are_capped_and_sorted() -> void:
	await lore.index(mock)
	var res: Dictionary = await lore.search(mock, "rumors and gossip", tobin, [], 2)
	assert_eq(res.results.size(), 2)
	assert_gte(res.results[0].score, res.results[1].score)


func test_falls_back_to_names_without_embeddings() -> void:
	mock.embeddings_available = false
	var indexed: Dictionary = await lore.index(mock)
	assert_false(indexed.ok)
	assert_false(lore.has_embeddings)
	var res: Dictionary = await lore.search(mock, "Who is Garrick Dunn?", mira, [], 4)
	assert_eq(res.mode, "names")
	assert_eq(_ids(res.results), ["guild_master"])


func test_mentions_is_whole_word_and_case_insensitive() -> void:
	assert_true(LoreDB.mentions("Where's the CROWN?", "crown"))
	assert_false(LoreDB.mentions("He was crowned.", "crown"))
	assert_true(LoreDB.mentions("The Smiths’ Guild", "Smiths' Guild"), "curly apostrophes match")
	assert_false(LoreDB.mentions("anything", ""))


# --- Embedding cache ----------------------------------------------------------

func test_cache_skips_unchanged_entries() -> void:
	lore.cache_path = TEMP_CACHE
	var first: Dictionary = await lore.index(mock)
	assert_eq(first.embedded, lore.entries.size())

	var again := LoreDB.new()
	again.embed_model = "mock-embed"
	again.cache_path = TEMP_CACHE
	again.load_dir(LORE_DIR)
	var second: Dictionary = await again.index(mock)
	assert_eq(second.embedded, 0, "nothing re-embedded")
	assert_true(again.has_embeddings)


func test_cache_reembeds_changed_text_only() -> void:
	lore.cache_path = TEMP_CACHE
	await lore.index(mock)
	var changed := LoreDB.new()
	changed.embed_model = "mock-embed"
	changed.cache_path = TEMP_CACHE
	changed.load_dir(LORE_DIR)
	changed.entries[0].text += " Edited."
	var res: Dictionary = await changed.index(mock)
	assert_eq(res.embedded, 1)


func test_cache_reembeds_everything_for_a_new_model() -> void:
	lore.cache_path = TEMP_CACHE
	await lore.index(mock)
	var other := LoreDB.new()
	other.embed_model = "another-model"
	other.cache_path = TEMP_CACHE
	other.load_dir(LORE_DIR)
	var res: Dictionary = await other.index(mock)
	assert_eq(res.embedded, other.entries.size())
