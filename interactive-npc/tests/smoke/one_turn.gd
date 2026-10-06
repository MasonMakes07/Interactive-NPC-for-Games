extends SceneTree
## Runs one turn and prints everything the model saw and said: retrieved lore, the
## full prompt, and the raw reply. For debugging a single bad answer.
## Run from the repo root, with Ollama running:
##     godot --headless --path interactive-npc -s res://tests/smoke/one_turn.gd -- tobin "Heard any rumors?"
## Add --load=<save file> to start from saved NPC state (memories, quests), and
## --demo-game to give the NPC the demo's items, tasks, and actions.

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var load_path := ""
	var demo_game := false
	for arg in args.duplicate():
		if arg.begins_with("--load="):
			load_path = arg.get_slice("=", 1)
			args.erase(arg)
		elif arg == "--demo-game":
			demo_game = true
			args.erase(arg)
	if args.size() < 2:
		printerr("Usage: ... -s res://tests/smoke/one_turn.gd -- <npc id> \"<what the player says>\"")
		quit(1)
		return
	var character := NPCCharacter.from_json("res://data/characters/%s.json" % args[0])
	var dialogue := NPCDialogueScript.new()
	root.add_child(dialogue)
	if not load_path.is_empty():
		print("Loaded %s: %s" % [load_path, dialogue.load_from_file(load_path)])
	var game: RefCounted  # kept alive for the whole turn
	if demo_game:
		game = load("res://demo/demo_game.gd").new()
		game.connect_to(dialogue)
	dialogue.turn_finished.connect(func(_id, prompt, result):
		var search: Dictionary = prompt.get("lore_search", {})
		if not search.is_empty():
			print("LORE (%s, %d ms):" % [search.mode, search.ms])
			for r in search.results:
				print("  %.3f %s%s" % [r.similarity, r.id, " [named]" if r.name_match else ""])
		for m in prompt.messages:
			print("\n=== %s ===\n%s" % [str(m.role).to_upper(), m.content])
		print("\n=== RAW REPLY ===\n%s" % "\n".join(result.get("raw_replies", [result.get("error", "")]))))
	dialogue.greet(character)
	await dialogue.talk(character, args[1])
	quit()
