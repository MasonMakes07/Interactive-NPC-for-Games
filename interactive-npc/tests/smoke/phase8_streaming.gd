extends SceneTree
## Phase 8 check: how long until the first words of a reply show, with streaming.
## Asks each NPC a few lines (after one warm-up turn) and prints the time to the
## first streamed words and to the finished reply. Target: first words under ~1 s.
## Run from the repo root, with Ollama running:
##     godot --headless --path interactive-npc -s res://tests/smoke/phase8_streaming.gd
## Exits with code 1 if the median time to first words is over TARGET_MS.

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")
const TARGET_MS := 1000
const LINES := [
	"What do you do here?",
	"Is the east road safe?",
	"Who collects the guild's money?",
	"What's an iPhone?",
	"Tell me about this town.",
]


func _initialize() -> void:
	_run.call_deferred()


## Runs the timed turns and prints the results.
func _run() -> void:
	var dialogue := NPCDialogueScript.new()
	root.add_child(dialogue)
	var pieces := {"count": 0}
	dialogue.reply_partial.connect(func(_id, text):
		if not text.is_empty():
			pieces.count += 1)

	var first_words: Array[float] = []
	for path in ["res://data/characters/mira.json", "res://data/characters/tobin.json"]:
		var character := NPCCharacter.from_json(path)
		dialogue.greet(character)
		var warm: Dictionary = await dialogue.talk(character, "Hello there.")  # loads the model
		if not warm.ok:
			printerr("Backend unavailable: %s" % warm.error)
			quit(2)
			return
		for line in LINES:
			dialogue.reset(character)
			pieces.count = 0
			var started := Time.get_ticks_msec()
			var res: Dictionary = await dialogue.talk(character, line)
			var total := Time.get_ticks_msec() - started
			first_words.append(res.stats.first_words_ms)
			print("%-6s first words %5d ms, done %5d ms, %2d pieces%s  %s" % [
				character.display_name, res.stats.first_words_ms, total, pieces.count,
				" (fallback)" if res.fallback else "", res.text])

	first_words.sort()
	var median: float = first_words[first_words.size() / 2]
	print("\nMedian time to first words: %d ms (target %d ms); fastest %d ms, slowest %d ms" % [
		median, TARGET_MS, first_words[0], first_words[-1]])
	quit(0 if median <= TARGET_MS else 1)
