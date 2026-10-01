extends RefCounted
## What each NPC remembers about the player, and how much they trust them. This is
## the state that belongs to a save slot: NPCDialogue.save_state() and load_state()
## read and write it through to_dict() and from_dict().
##
## A memory is {text, importance (1-10), conversation, source}. Memories are
## first-person notes in the NPC's voice ("They asked where the crown is. I didn't
## like that."). `conversation` is how many conversations with that NPC had ended
## when the memory formed, so recency is measured in conversations and works
## without a game clock. `source` is "conversation" (a summary written by the
## model) or "event" (written by the game through NPCDialogue.remember()).

const LoreDB := preload("res://addons/npc_dialogue/lore_db.gd")

const MAX_TRUST := 10

var max_memories := 50
## How much a memory fades per conversation since it formed (1.0 = never fades).
var recency_decay := 0.9
var embed_model := ""
var document_prefix := ""
var embed_timeout_sec := 2.0

var _npcs := {}  # npc id -> {trust: int, conversations: int, memories: Array}
var _vectors := {}  # sha256(model + text) -> PackedFloat32Array. Rebuilt as needed, never saved.


func has_npc(npc_id: String) -> bool:
	return _npcs.has(npc_id)


## The NPC's state, created with `starting_trust` the first time it's needed.
func ensure(npc_id: String, starting_trust: int) -> Dictionary:
	if not _npcs.has(npc_id):
		_npcs[npc_id] = {"trust": clampi(starting_trust, 0, MAX_TRUST), "conversations": 0, "memories": []}
	return _npcs[npc_id]


func trust(npc_id: String) -> int:
	return _npcs[npc_id].trust if _npcs.has(npc_id) else 0


func set_trust(npc_id: String, value: int) -> int:
	_npcs[npc_id].trust = clampi(value, 0, MAX_TRUST)
	return _npcs[npc_id].trust


func memories(npc_id: String) -> Array:
	return _npcs[npc_id].memories if _npcs.has(npc_id) else []


## Adds a memory. When there are more than max_memories, the one with the lowest
## importance-plus-recency is forgotten.
func add_memory(npc_id: String, text: String, importance: int, source: String) -> Dictionary:
	var state: Dictionary = _npcs[npc_id]
	var memory := {
		"text": text.strip_edges(),
		"importance": clampi(importance, 1, 10),
		"conversation": state.conversations,
		"source": source,
	}
	state.memories.append(memory)
	while state.memories.size() > max_memories:
		var weakest := 0
		for i in state.memories.size():
			if _retention(state, state.memories[i]) < _retention(state, state.memories[weakest]):
				weakest = i
		state.memories.remove_at(weakest)
	return memory


func finish_conversation(npc_id: String) -> void:
	_npcs[npc_id].conversations += 1


func forget(npc_id: String) -> void:
	_npcs.erase(npc_id)


func clear() -> void:
	_npcs.clear()


## The memories most worth recalling right now, best first. Each is scored on
## relevance to what the player said (embedding similarity, scaled 0-1 across this
## NPC's memories), recency, and importance, equally weighted, as in the
## "Generative Agents" paper. With an empty query_vector, relevance is skipped.
## Returns [{text, score, relevance, recency, importance, source}].
func retrieve(provider: Node, npc_id: String, query_vector: PackedFloat32Array, top_k: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not _npcs.has(npc_id) or _npcs[npc_id].memories.is_empty() or top_k <= 0:
		return result
	var state: Dictionary = _npcs[npc_id]

	var relevance: Array[float] = []
	relevance.resize(state.memories.size())
	if not query_vector.is_empty():
		await _embed_missing(provider, state.memories)
		var low := INF
		var high := -INF
		for i in state.memories.size():
			relevance[i] = LoreDB.dot(query_vector, _vectors.get(_key(state.memories[i].text), PackedFloat32Array()))
			low = minf(low, relevance[i])
			high = maxf(high, relevance[i])
		for i in relevance.size():
			relevance[i] = (relevance[i] - low) / (high - low) if high > low else 1.0

	for i in state.memories.size():
		var m: Dictionary = state.memories[i]
		var recency := _recency(state, m)
		var importance: float = m.importance / 10.0
		result.append({
			"text": m.text,
			"score": relevance[i] + recency + importance,
			"relevance": relevance[i],
			"recency": recency,
			"importance": m.importance,
			"source": m.source,
		})
	result.sort_custom(func(a, b): return a.score > b.score)
	return result.slice(0, top_k)


func to_dict() -> Dictionary:
	return _npcs.duplicate(true)


## Replaces all state. Returns false (and keeps nothing) if the data is malformed.
func from_dict(data: Dictionary) -> bool:
	var loaded := {}
	for npc_id in data:
		var raw: Variant = data[npc_id]
		if not raw is Dictionary or not raw.get("memories") is Array:
			return false
		var memories: Array = []
		for m in raw.memories:
			if not m is Dictionary or str(m.get("text", "")).is_empty():
				return false
			memories.append({
				"text": str(m.text),
				"importance": clampi(int(m.get("importance", 5)), 1, 10),
				"conversation": int(m.get("conversation", 0)),
				"source": str(m.get("source", "conversation")),
			})
		loaded[str(npc_id)] = {
			"trust": clampi(int(raw.get("trust", 0)), 0, MAX_TRUST),
			"conversations": int(raw.get("conversations", 0)),
			"memories": memories,
		}
	_npcs = loaded
	return true


func _recency(state: Dictionary, memory: Dictionary) -> float:
	return pow(recency_decay, maxi(0, state.conversations - memory.conversation))


func _retention(state: Dictionary, memory: Dictionary) -> float:
	return memory.importance / 10.0 + _recency(state, memory)


func _embed_missing(provider: Node, memories: Array) -> void:
	var missing: Array[String] = []
	for m in memories:
		if not _vectors.has(_key(m.text)) and not missing.has(m.text):
			missing.append(m.text)
	if missing.is_empty():
		return
	var res: Dictionary = await provider.embed(missing.map(func(t): return document_prefix + t), embed_model, embed_timeout_sec)
	if not res.ok:
		return  # relevance just counts as zero this turn
	for i in missing.size():
		_vectors[_key(missing[i])] = LoreDB.unit_vector(res.embeddings[i])


func _key(text: String) -> String:
	return (embed_model + "\n" + text).sha256_text()
