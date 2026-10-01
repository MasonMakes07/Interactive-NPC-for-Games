extends SceneTree
## Live check of the Phase 5 "done when": after save, quit, and load, Mira remembers
## the last visit, and a different save slot doesn't. Each "session" is a fresh
## NPCDialogue that only knows what it loaded from disk, like restarting the game.
## Run from the repo root, with Ollama running:
##     godot --headless --path interactive-npc -s res://tests/smoke/phase5_memory.gd -- --runs=3

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")
const SLOT_A := "user://test_saves/phase5_slot_a.json"
const SLOT_B := "user://test_saves/phase5_slot_b.json"
const REMEMBERED := ["wolf", "spear", "sheep", "hunt", "hunting"]
const QUESTION := "Do you remember me? What did I come to you for last time?"

var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var runs := 3
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--runs="):
			runs = maxi(1, arg.get_slice("=", 1).to_int())
	var mira := NPCCharacter.from_json("res://data/characters/mira.json")

	for run in runs:
		print("\n===== Run %d =====" % (run + 1))
		for path in [SLOT_A, SLOT_B]:
			if FileAccess.file_exists(path):
				DirAccess.remove_absolute(path)

		# Session 1: a visit worth remembering, then save to slot A and "quit".
		var session := await _start_session("")
		session.greet(mira)
		for line in ["I'm hunting the wolf that's been killing sheep north of town. I need a good spear.",
				"I'll pay you three silvers now and come back for it tomorrow."]:
			var res: Dictionary = await session.talk(mira, line)
			print("  You: %s\n  Mira: %s" % [line, res.get("text", res.get("error"))])
		var ended: Dictionary = await session.end_conversation(mira)
		print("  Memory formed: %s" % (ended.memory if ended.memory != null else "NONE (%s)" % ended.error))
		print("  Trust after visit: %d" % session.get_trust(mira))
		session.save_to_file(SLOT_A)
		session.queue_free()

		# Session 2: load slot A. Mira should remember.
		session = await _start_session(SLOT_A)
		var remembered: Dictionary = await _ask(session, mira)
		_check(_mentions_any(remembered.text, REMEMBERED), "slot A remembers the visit: %s" % remembered.text)
		session.queue_free()

		# Session 3: load slot B (never saved). Mira shouldn't know the player.
		session = await _start_session(SLOT_B)
		var stranger: Dictionary = await _ask(session, mira)
		_check(not _mentions_any(stranger.text, REMEMBERED), "slot B doesn't: %s" % stranger.text)
		session.queue_free()

	print("\n%s" % ("FAILED: %d check(s)" % _failures if _failures else "ALL CHECKS PASSED"))
	quit(_failures)


func _start_session(load_path: String) -> Node:
	var session := NPCDialogueScript.new()
	root.add_child(session)
	if not load_path.is_empty():
		session.load_from_file(load_path)
	return session


func _ask(session: Node, mira: NPCCharacter) -> Dictionary:
	session.greet(mira)
	var res: Dictionary = await session.talk(mira, QUESTION)
	return {"text": res.get("text", "ERROR: " + str(res.get("error")))}


func _mentions_any(text: String, words: Array) -> bool:
	return words.any(func(w): return text.to_lower().contains(w))


func _check(condition: bool, label: String) -> void:
	print(("  PASS  " if condition else "  FAIL  ") + label)
	if not condition:
		_failures += 1
