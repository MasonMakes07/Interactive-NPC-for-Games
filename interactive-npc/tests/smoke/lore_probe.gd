extends SceneTree
## Lore search probe: shows how similar each allowed lore entry is to a few player
## questions, using the real embedding model. Use it to tune lore/min_similarity.
## Run from the repo root, with Ollama running:
##     godot --headless --path interactive-npc -s res://tests/smoke/lore_probe.gd

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")
const OllamaProvider := preload("res://addons/npc_dialogue/providers/ollama_provider.gd")
const LoreDB := preload("res://addons/npc_dialogue/lore_db.gd")

const QUERIES := {
	"res://data/characters/mira.json": [
		"Who collects the guild's money?",
		"How much for a sword?",
		"Who's in charge of the soldiers here?",
		"Where is the king's crown hidden?",
		"What's on the menu at the inn?",
		"Hello there.",
	],
	"res://data/characters/tobin.json": [
		"What's for supper?",
		"Heard any rumors lately?",
		"How do you temper good steel?",
		"Is the east road safe?",
		"Hello there.",
	],
}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var setting := func(key): return ProjectSettings.get_setting(key, NPCDialogueScript.SETTINGS[key])
	var provider := OllamaProvider.new()
	provider.endpoint = setting.call("npc_dialogue/ollama/endpoint")
	root.add_child(provider)
	var lore := LoreDB.new()
	lore.embed_model = setting.call("npc_dialogue/lore/embed_model")
	lore.document_prefix = setting.call("npc_dialogue/lore/document_prefix")
	lore.query_prefix = setting.call("npc_dialogue/lore/query_prefix")
	# Show the top scores whatever the cutoff; a "*" marks entries that pass it.
	lore.min_similarity = -1.0
	lore.relative_margin = 2.0
	var floor_cut: float = setting.call("npc_dialogue/lore/min_similarity")
	var margin: float = setting.call("npc_dialogue/lore/relative_margin")
	lore.cache_path = NPCDialogueScript.EMBEDDING_CACHE_PATH
	print(lore.load_dir(setting.call("npc_dialogue/lore/dir")))
	var started := Time.get_ticks_msec()
	var indexed: Dictionary = await lore.index(provider)
	print("Indexed %d entries (%d newly embedded) in %d ms: %s" % [lore.entries.size(), indexed.embedded, Time.get_ticks_msec() - started, indexed.error])
	print("Current cutoff (lore/min_similarity): %s" % setting.call("npc_dialogue/lore/min_similarity"))

	for path in QUERIES:
		var character := NPCCharacter.from_json(path)
		print("\n===== %s (%d allowed of %d) =====" % [character.display_name, lore.allowed_entries(character, []).size(), lore.entries.size()])
		for query in QUERIES[path]:
			started = Time.get_ticks_msec()
			var res: Dictionary = await lore.search(provider, query, character, [], 6)
			print("\n> %s   (%d ms, %s)" % [query, Time.get_ticks_msec() - started, res.mode])
			var best: float = res.results.reduce(func(m, r): return maxf(m, r.similarity), -1.0)
			for r in res.results:
				var passes: bool = r.name_match or r.similarity >= maxf(floor_cut, best - margin)
				print("  %s %.3f  %s%s" % ["*" if passes else " ", r.similarity, r.id, "  [named]" if r.name_match else ""])
	quit()
