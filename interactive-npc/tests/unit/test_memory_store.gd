extends GutTest
## Memory storage, ranking, and save data.

const MemoryStore := preload("res://addons/npc_dialogue/memory_store.gd")
const LoreDB := preload("res://addons/npc_dialogue/lore_db.gd")
const MockProvider := preload("res://addons/npc_dialogue/providers/mock_provider.gd")

var store: MemoryStore
var mock: Node


func before_each() -> void:
	store = MemoryStore.new()
	store.embed_model = "mock-embed"
	mock = autofree(MockProvider.new())
	store.ensure("mira", 2)


func _query(text: String) -> PackedFloat32Array:
	return LoreDB.unit_vector(mock.embed([text], "mock-embed").embeddings[0])


func test_ensure_sets_starting_trust_once() -> void:
	assert_eq(store.trust("mira"), 2)
	store.ensure("mira", 9)
	assert_eq(store.trust("mira"), 2, "existing state is kept")
	store.ensure("tobin", 42)
	assert_eq(store.trust("tobin"), 10, "clamped to 0-10")


func test_trust_is_clamped() -> void:
	assert_eq(store.set_trust("mira", -5), 0)
	assert_eq(store.set_trust("mira", 15), 10)


func test_memory_records_importance_and_conversation() -> void:
	store.finish_conversation("mira")
	store.finish_conversation("mira")
	var m := store.add_memory("mira", "  They paid double.  ", 14, "event")
	assert_eq(m, {"text": "They paid double.", "importance": 10, "conversation": 2, "source": "event"})


func test_weakest_memory_is_forgotten_past_the_cap() -> void:
	store.max_memories = 3
	for importance in [9, 1, 8, 7]:
		store.add_memory("mira", "Memory with importance %d." % importance, importance, "event")
	var kept: Array = store.memories("mira").map(func(m): return m.importance)
	assert_eq(kept, [9, 8, 7])


func test_recent_memories_rank_higher() -> void:
	store.add_memory("mira", "An old memory.", 5, "conversation")
	for i in 5:
		store.finish_conversation("mira")
	store.add_memory("mira", "A fresh memory.", 5, "conversation")
	var ranked := await store.retrieve(mock, "mira", PackedFloat32Array(), 3)
	assert_eq(ranked[0].text, "A fresh memory.")
	assert_almost_eq(ranked[1].recency, pow(0.9, 5), 0.0001)


func test_important_memories_rank_higher() -> void:
	store.add_memory("mira", "They said hello.", 1, "conversation")
	store.add_memory("mira", "They saved my brother.", 10, "event")
	var ranked := await store.retrieve(mock, "mira", PackedFloat32Array(), 3)
	assert_eq(ranked[0].text, "They saved my brother.")


func test_relevant_memories_rank_higher() -> void:
	store.add_memory("mira", "They wanted a spear to hunt the wolf killing their sheep.", 5, "conversation")
	store.add_memory("mira", "They complained about the cold weather this spring.", 5, "conversation")
	var ranked := await store.retrieve(mock, "mira", _query("Is the wolf spear ready?"), 3)
	assert_string_contains(ranked[0].text, "wolf")
	assert_eq(ranked[0].relevance, 1.0)
	assert_eq(ranked[1].relevance, 0.0)


func test_retrieve_respects_top_k_and_unknown_npcs() -> void:
	for i in 5:
		store.add_memory("mira", "Memory %d." % i, 5, "event")
	assert_eq((await store.retrieve(mock, "mira", PackedFloat32Array(), 3)).size(), 3)
	assert_eq((await store.retrieve(mock, "nobody", PackedFloat32Array(), 3)).size(), 0)


func test_memory_vectors_are_embedded_once() -> void:
	store.add_memory("mira", "They wanted a spear.", 5, "conversation")
	await store.retrieve(mock, "mira", _query("spear"), 3)
	await store.retrieve(mock, "mira", _query("spear again"), 3)
	assert_eq(mock.embedded_texts.filter(func(t): return t == "They wanted a spear.").size(), 1)


func test_save_data_round_trip() -> void:
	store.set_trust("mira", 6)
	store.add_memory("mira", "They paid double.", 7, "event")
	store.finish_conversation("mira")
	var data: Dictionary = JSON.parse_string(JSON.stringify(store.to_dict()))  # as it comes back from a file
	var loaded := MemoryStore.new()
	assert_true(loaded.from_dict(data))
	assert_eq(loaded.trust("mira"), 6)
	assert_eq(loaded.memories("mira"), [{"text": "They paid double.", "importance": 7, "conversation": 0, "source": "event"}])
	assert_eq(loaded.to_dict().mira.conversations, 1)


func test_malformed_save_data_is_rejected() -> void:
	store.add_memory("mira", "Keep me.", 5, "event")
	assert_false(store.from_dict({"mira": {"memories": [{"importance": 3}]}}))
	assert_false(store.from_dict({"mira": "nonsense"}))
	assert_eq(store.memories("mira").size(), 1, "nothing changed")
