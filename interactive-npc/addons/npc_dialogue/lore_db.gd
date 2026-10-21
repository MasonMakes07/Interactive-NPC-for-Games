@tool
extends RefCounted
## World facts NPCs can draw on, with a search that respects who knows what.
##
## Entries live in JSON files in the lore folder (see data/lore/eastwatch.json):
##   {"id", "text", "tags": [...], "entities": [...], "aliases": [...],
##    "about"?: npc id, "after_quest"?: quest id, "until_quest"?: quest id}
## An NPC can only ever retrieve entries tagged "common_knowledge" or one of its
## `knows` tags. Nothing else reaches its prompt, whatever the player asks.
##
## Search ranks those entries by meaning, using embeddings from the backend, and
## boosts any entry whose entities or aliases the player named outright. If the
## embedding model isn't available, search falls back to name matches only.

const ALWAYS_KNOWN_TAG := "common_knowledge"
## Added to an entry's score when the player names one of its entities or aliases.
const NAME_MATCH_BOOST := 0.3

var entries: Array[Dictionary] = []
var embed_model := ""
## Where embeddings are cached between runs. "" means don't cache.
var cache_path := ""
## Some embedding models want a task prefix (nomic-embed-text: "search_document: ").
var document_prefix := ""
var query_prefix := ""
## Entries less similar than this are left out unless the player named them.
var min_similarity := 0.6
## Entries more than this far below the best match are left out too, unless named.
## Embedding scores bunch together (with nomic-embed-text, even "Hello there."
## scores about 0.55 against random facts), so closeness to the best match is a
## better signal than any fixed cutoff.
var relative_margin := 0.08
## How long to wait for the query embedding before falling back to name matching
## for that turn. Ollama occasionally stalls for seconds on an embedding call.
var query_timeout_sec := 1.0
## True once every entry has an embedding. Until then, search matches names only.
var has_embeddings := false

var _vectors := {}  # entry id -> PackedFloat32Array of unit length


## Loads every .json file in a folder. Returns a list of problems found (empty if none).
func load_dir(dir_path: String) -> Array[String]:
	var problems: Array[String] = []
	if not DirAccess.dir_exists_absolute(dir_path):
		problems.append("Lore folder not found: %s" % dir_path)
		return problems
	for file in DirAccess.get_files_at(dir_path):
		if file.ends_with(".json"):
			problems.append_array(load_file(dir_path.path_join(file)))
	return problems


## Loads one lore file: {"entries": [...]}. Returns a list of problems found.
func load_file(path: String) -> Array[String]:
	var problems: Array[String] = []
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary:
		problems.append("%s isn't valid JSON (line %d: %s)" % [path, json.get_error_line(), json.get_error_message()])
		return problems
	var ids := {}
	for e in entries:
		ids[e.id] = true
	for raw in json.data.get("entries", []):
		var id := str(raw.get("id", ""))
		var text := str(raw.get("text", "")).strip_edges()
		var tags: Array = raw.get("tags", [])
		if id.is_empty() or text.is_empty() or tags.is_empty():
			problems.append("%s: every entry needs \"id\", \"text\", and \"tags\" (%s)" % [path, id if id else text.left(40)])
			continue
		if ids.has(id):
			problems.append("%s: duplicate lore id \"%s\"" % [path, id])
			continue
		ids[id] = true
		entries.append({
			"id": id,
			"text": text,
			"tags": tags.map(func(t): return str(t)),
			"entities": raw.get("entities", []).map(func(t): return str(t)),
			"aliases": raw.get("aliases", []).map(func(t): return str(t)),
			"about": str(raw.get("about", "")),
			"after_quest": str(raw.get("after_quest", "")),
			"until_quest": str(raw.get("until_quest", "")),
		})
	return problems


## Embeds every entry, reusing cached vectors for text that hasn't changed.
## Returns {ok, error, embedded} where embedded counts entries newly sent to the model.
func index(provider: Node) -> Dictionary:
	var cache := _load_cache()
	var used := {}
	var missing: Array[Dictionary] = []
	for e in entries:
		var key := _cache_key(document_prefix + e.text)
		used[key] = true
		if cache.has(key):
			_vectors[e.id] = Marshalls.base64_to_raw(cache[key]).to_float32_array()
		else:
			missing.append({"id": e.id, "key": key})

	# Every vector cached: still make one call, with the full timeout, so the
	# embedding model is loaded. Otherwise each turn's short query timeout can
	# expire while the model loads, and search would fall back to names for good.
	var texts := missing.map(func(m): return document_prefix + _entry(m.id).text)
	var res: Dictionary = await provider.embed(texts if not texts.is_empty() else [query_prefix + "hello"], embed_model)
	if not res.ok:
		has_embeddings = false
		return {"ok": false, "error": res.error, "embedded": 0}
	if not missing.is_empty():
		for i in missing.size():
			var vector := unit_vector(res.embeddings[i])
			_vectors[missing[i].id] = vector
			cache[missing[i].key] = Marshalls.raw_to_base64(vector.to_byte_array())

	# Keep only vectors for the current lore, so the cache doesn't grow forever.
	for key in cache.keys():
		if not used.has(key):
			cache.erase(key)
	_save_cache(cache)
	has_embeddings = true
	return {"ok": true, "error": "", "embedded": missing.size()}


## The entries this NPC is allowed to know right now: tagged with one of its
## `knows` tags (or common knowledge), unlocked by the story so far, not about
## the NPC themself, and free of the NPC's never_reveal keywords.
func allowed_entries(character: NPCCharacter, completed_quests: Array) -> Array[Dictionary]:
	var tags := {ALWAYS_KNOWN_TAG: true}
	for tag in character.knows:
		tags[tag] = true
	var done := {}
	for quest in completed_quests:
		done[str(quest)] = true
	var forbidden: Array = []
	for topic in character.never_reveal:
		forbidden.append_array(topic.get("keywords", []))

	var result: Array[Dictionary] = []
	for e in entries:
		if not e.tags.any(func(t): return tags.has(t)):
			continue
		if e.about == str(character.id):
			continue
		if not e.after_quest.is_empty() and not done.has(e.after_quest):
			continue
		if not e.until_quest.is_empty() and done.has(e.until_quest):
			continue
		if forbidden.any(func(k): return mentions(e.text, str(k))):
			continue
		result.append(e)
	return result


## Finds the facts most relevant to what the player said, among those this NPC
## is allowed to know. Returns {ok, error, mode, results}, where mode is
## "embeddings" or "names" and each result is {id, text, similarity, name_match, score}.
func search(provider: Node, query: String, character: NPCCharacter, completed_quests: Array, top_k: int) -> Dictionary:
	var embedded: Dictionary = await embed_query(provider, query)
	if embedded.error == "cancelled":
		return {"ok": false, "error": "cancelled", "mode": "names", "results": []}
	return rank(embedded.vector, query, character, completed_quests, top_k, embedded.error)


## Embeds what the player said, for rank() and for memory search. Returns
## {ok, error, vector}; vector is empty when embeddings aren't available or the
## call failed or timed out.
func embed_query(provider: Node, query: String) -> Dictionary:
	if not has_embeddings:
		return {"ok": false, "error": "", "vector": PackedFloat32Array()}
	var res: Dictionary = await provider.embed([query_prefix + query], embed_model, query_timeout_sec)
	if not res.ok:
		return {"ok": false, "error": res.error, "vector": PackedFloat32Array()}
	return {"ok": true, "error": "", "vector": unit_vector(res.embeddings[0])}


## Ranks this NPC's allowed entries against an already-embedded query. An empty
## query_vector means name matching only. See search() for the result format.
func rank(query_vector: PackedFloat32Array, query: String, character: NPCCharacter, completed_quests: Array, top_k: int, error := "") -> Dictionary:
	var candidates := allowed_entries(character, completed_quests)
	var mode := "names" if query_vector.is_empty() else "embeddings"
	var similarities := {}
	var best := -1.0
	if mode == "embeddings":
		for e in candidates:
			similarities[e.id] = dot(query_vector, _vectors.get(e.id, PackedFloat32Array()))
			best = maxf(best, similarities[e.id])
	var cutoff := maxf(min_similarity, best - relative_margin)

	var scored: Array[Dictionary] = []
	for e in candidates:
		var name_match: bool = (e.entities + e.aliases).any(func(n): return mentions(query, n))
		var similarity: float = similarities.get(e.id, 0.0)
		if not name_match and similarity < cutoff:
			continue
		scored.append({
			"id": e.id,
			"text": e.text,
			"similarity": similarity,
			"name_match": name_match,
			"score": similarity + (NAME_MATCH_BOOST if name_match else 0.0),
		})
	scored.sort_custom(func(a, b): return a.score > b.score)
	return {"ok": true, "error": error, "mode": mode, "results": scored.slice(0, top_k)}


## Case-insensitive whole-word match ("crown" matches "Crown?" but not "crowned").
static func mentions(text: String, phrase: String) -> bool:
	if phrase.is_empty():
		return false
	var escaped := ""
	for ch in phrase:
		if "\\^$.|?*+()[]{}".contains(ch):
			escaped += "\\"
		escaped += ch
	var re := RegEx.new()
	re.compile("(?i)\\b" + escaped + "\\b")
	return re.search(text.replace("’", "'")) != null


func _entry(id: String) -> Dictionary:
	for e in entries:
		if e.id == id:
			return e
	return {}


func _cache_key(text: String) -> String:
	return (embed_model + "\n" + text).sha256_text()


func _load_cache() -> Dictionary:
	if cache_path.is_empty() or not FileAccess.file_exists(cache_path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(cache_path))
	if data is Dictionary and data.get("version") == 1.0 and data.get("vectors") is Dictionary:
		return data.vectors
	return {}


func _save_cache(cache: Dictionary) -> void:
	if cache_path.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(cache_path.get_base_dir())
	var file := FileAccess.open(cache_path, FileAccess.WRITE)
	if file == null:
		push_warning("Couldn't write the embedding cache to %s" % cache_path)
		return
	file.store_string(JSON.stringify({"version": 1, "vectors": cache}))
	file.close()


static func unit_vector(values: Array) -> PackedFloat32Array:
	var v := PackedFloat32Array(values)
	var length := 0.0
	for x in v:
		length += x * x
	length = sqrt(length)
	if length > 0.0:
		for i in v.size():
			v[i] /= length
	return v


static func dot(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	if a.size() != b.size():
		return 0.0
	var total := 0.0
	for i in a.size():
		total += a[i] * b[i]
	return total
