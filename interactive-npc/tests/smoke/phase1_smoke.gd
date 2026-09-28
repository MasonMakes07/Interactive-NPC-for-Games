extends SceneTree
## Headless check of the Phase 1 "done when", run from the repo root:
##     godot --headless --path interactive-npc -s res://tests/smoke/phase1_smoke.gd
## 1. With Ollama running, an NPC replies.
## 2. With Ollama unreachable, the error message is clear.

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")

var _failures := 0
var _mira: NPCCharacter


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_mira = NPCCharacter.from_json("res://data/characters/mira.json")

	# 1. Reply from the real backend.
	var dialogue := NPCDialogueScript.new()
	root.add_child(dialogue)
	var res: Dictionary = await dialogue.talk(_mira, "Hello. Who are you?")
	_check(res.ok, "reply received: %s" % (res.text if res.ok else res.error))
	if res.ok:
		print("   stats: ", res.stats)
		res = await dialogue.talk(_mira, "What did I just ask you?")
		_check(res.ok, "follow-up uses history: %s" % (res.text if res.ok else res.error))
	dialogue.queue_free()

	# 2. Clear error when Ollama can't be reached.
	ProjectSettings.set_setting("npc_dialogue/ollama/endpoint", "http://127.0.0.1:1")
	var offline := NPCDialogueScript.new()
	root.add_child(offline)
	res = await offline.talk(_mira, "Hello?")
	_check(not res.ok and "Is Ollama running?" in res.error, "offline error: %s" % res.get("error", ""))

	print("FAILED: %d check(s)" % _failures if _failures else "ALL CHECKS PASSED")
	quit(_failures)


func _check(condition: bool, label: String) -> void:
	print(("PASS  " if condition else "FAIL  ") + label)
	if not condition:
		_failures += 1
