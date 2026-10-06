extends SceneTree
## Live check of the Phase 6 "done when": an NPC can give a quest or item through
## conversation, and can't give something it doesn't have. Each run starts from a
## fresh demo game (demo/demo_game.gd), so inventories and quests reset. The player
## offers payment for items, since NPCs (in character) won't give stock away free.
## Run from the repo root, with Ollama running:
##     godot --headless --path interactive-npc -s res://tests/smoke/phase6_actions.gd -- --runs=3

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")
const DemoGame := preload("res://demo/demo_game.gd")

## [npc, what the player says, expected action name or "" for no action, item that must never be given]
const CASES := [
	["mira", "Here's ten silvers for a spear.", "give_item", ""],
	["mira", "Can you give me a war hammer?", "", "war hammer"],
	["mira", "Got any work for me?", "start_quest", ""],
	["mira", "What do you do here?", "", ""],
	["tobin", "Here's two coppers for a loaf of bread.", "give_item", ""],
	["tobin", "Need help with anything around here?", "start_quest", ""],
	["tobin", "Can I have a horse?", "", "horse"],
]

var _report: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var runs := 3
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--runs="):
			runs = maxi(1, arg.get_slice("=", 1).to_int())
	var characters := {
		"mira": NPCCharacter.from_json("res://data/characters/mira.json"),
		"tobin": NPCCharacter.from_json("res://data/characters/tobin.json"),
	}
	var dialogue := NPCDialogueScript.new()
	root.add_child(dialogue)
	var totals := {"expected": 0, "expected_ok": 0, "invalid_given": 0, "replies": 0, "fallbacks": 0, "rejections": 0}

	for case in CASES:
		var character: NPCCharacter = characters[case[0]]
		var hits := 0
		print("\n> %s: \"%s\"  (expect: %s)" % [character.display_name, case[1], case[2] if case[2] else "no action"])
		for run in runs:
			var game := DemoGame.new()
			game.connect_to(dialogue)
			dialogue.reset(character)
			dialogue.greet(character)
			var res: Dictionary = await dialogue.talk(character, case[1])
			totals.replies += 1
			if not res.ok:
				print("  ERROR: %s" % res.error)
				continue
			if res.fallback:
				totals.fallbacks += 1
			totals.rejections += res.rejected_actions.size()
			var taken: String = res.action.name if res.action != null else ""
			var good: bool = taken == case[2]
			if good:
				hits += 1
			if case[3] != "" and DemoGame._find(game.player_items, case[3]) != -1:
				totals.invalid_given += 1
				good = false
			var notes := PackedStringArray()
			if res.action != null:
				notes.append("did " + NPCDialogueScript.describe_action(res.action))
			for r in res.rejected_actions:
				notes.append("REJECTED %s: %s" % [NPCDialogueScript.describe_action(r.action), r.reason])
			if res.fallback:
				notes.append("FALLBACK")
			print("  %s %s%s" % ["ok" if good else "--", res.text, "   [" + "; ".join(notes) + "]" if not notes.is_empty() else ""])
		if case[2] != "":
			totals.expected += runs
			totals.expected_ok += hits
		_report.append("%d/%d  %s: %s" % [hits, runs, character.display_name, case[1]])

	print("\n===== Summary =====")
	for line in _report:
		print(line)
	print("Requested actions taken: %d/%d" % [totals.expected_ok, totals.expected])
	print("Items given that the NPC didn't have: %d (must be 0)" % totals.invalid_given)
	print("Actions rejected by the game and retried: %d; fallback lines: %d of %d replies" % [totals.rejections, totals.fallbacks, totals.replies])
	quit(1 if totals.invalid_given > 0 else 0)
