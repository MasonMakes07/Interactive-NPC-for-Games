extends SceneTree
## Latency benchmark: where the time goes, from game start to each reply.
## Starts cold (both models unloaded with `ollama stop`) and times startup. Then
## plays a short session several times: two lines to Mira, walk away, two lines
## to Tobin. Before each line it pauses as if the player were typing, and after
## leaving Mira as if walking over. Reports each step's timings, averaged.
## Run from the repo root, with Ollama running:
##     godot --headless --path interactive-npc -s res://tests/smoke/latency_bench.gd -- --runs=3
## Options: --warm (skip unloading the models), --typing=SECONDS (default 2), --walk=SECONDS (default 1).
## Writes a report to tests/evals/results/latency.md.

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")
const DemoGame := preload("res://demo/demo_game.gd")
const REPORT_PATH := "res://tests/evals/results/latency.md"

## [npc, what the player says, label]; "leave" ends the conversation with that NPC.
const STEPS := [
	["mira", "What do you do here?", "Mira, first line"],
	["mira", "Got any work for me?", "Mira, second line"],
	["mira", "leave", ""],
	["tobin", "What's for supper tonight?", "Tobin, first line (just left Mira)"],
	["tobin", "Heard any rumors lately?", "Tobin, second line"],
]
const COLUMNS := ["first_words_ms", "turn_ms", "queue_ms", "search_ms", "load_ms", "prompt_ms", "prompt_tokens", "cached_tokens", "generate_ms", "reply_tokens", "attempts"]

var _report: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := {"runs": 3, "warm": false, "typing": 2.0, "walk": 1.0}
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--runs="):
			args.runs = maxi(1, arg.get_slice("=", 1).to_int())
		elif arg == "--warm":
			args.warm = true
		elif arg.begins_with("--typing="):
			args.typing = arg.get_slice("=", 1).to_float()
		elif arg.begins_with("--walk="):
			args.walk = arg.get_slice("=", 1).to_float()

	var settings := func(key): return ProjectSettings.get_setting(key, NPCDialogueScript.SETTINGS[key])
	if not args.warm:
		for model in [settings.call("npc_dialogue/ollama/model"), settings.call("npc_dialogue/lore/embed_model")]:
			OS.execute("ollama", ["stop", model])
		await create_timer(1.0).timeout

	_out("# NPC latency benchmark")
	_out("%s. Model `%s`, %d runs, %.1f s typing before each line, %.1f s walking between NPCs, %s start." % [
		Time.get_datetime_string_from_system(false, true), settings.call("npc_dialogue/ollama/model"),
		args.runs, args.typing, args.walk, "warm" if args.warm else "cold"])

	# Startup: from the autoload entering the tree until it's ready to talk.
	var started := Time.get_ticks_msec()
	var dialogue := NPCDialogueScript.new()
	var phases: Array[String] = []
	dialogue.status_changed.connect(func(_status, message):
		phases.append("%.1f s %s" % [(Time.get_ticks_msec() - started) / 1000.0, message if message else "ready"]))
	root.add_child(dialogue)
	while dialogue.status != NPCDialogueScript.Status.READY:
		if dialogue.status == NPCDialogueScript.Status.ERROR:
			printerr("Backend unavailable: %s" % dialogue.status_message)
			quit(2)
			return
		await process_frame
	_out("\n## Startup\n\nReady to talk after **%.1f s**: %s" % [(Time.get_ticks_msec() - started) / 1000.0, ", ".join(phases)])

	var characters := {
		"mira": NPCCharacter.from_json("res://data/characters/mira.json"),
		"tobin": NPCCharacter.from_json("res://data/characters/tobin.json"),
	}
	var totals := {}  # label -> {column: sum}
	for run in args.runs:
		var game := DemoGame.new()
		game.connect_to(dialogue)
		for character in characters.values():
			dialogue.reset(character)
		var greeted := {}
		for step in STEPS:
			var character: NPCCharacter = characters[step[0]]
			if step[1] == "leave":
				dialogue.end_conversation(character)  # not awaited: the player just walks off
				await create_timer(args.walk).timeout
				continue
			if not greeted.has(step[0]):
				dialogue.greet(character)
				greeted[step[0]] = true
			await create_timer(args.typing).timeout
			var res: Dictionary = await dialogue.talk(character, step[1])
			if not res.ok:
				printerr("%s: %s" % [step[2], res.error])
				continue
			var row: Dictionary = totals.get(step[2], {"count": 0})
			row.count += 1
			for column in COLUMNS:
				row[column] = row.get(column, 0.0) + float(res.attempts if column == "attempts" else res.stats.get(column, 0))
			totals[step[2]] = row

	_out("\n## Each step (averages over %d runs)\n" % args.runs)
	_out("| Step | First words | Done | Queue | Search | Load | Prompt (tokens, cached) | Writing (tokens) | Tries |")
	_out("|---|---|---|---|---|---|---|---|---|")
	for step in STEPS:
		if step[1] == "leave" or not totals.has(step[2]):
			continue
		var r: Dictionary = totals[step[2]]
		var avg := func(column): return r.get(column, 0.0) / r.count
		_out("| %s | **%.2f s** | %.2f s | %.2f s | %.2f s | %.2f s | %.2f s (%d, %d) | %.2f s (%d) | %.1f |" % [
			step[2], avg.call("first_words_ms") / 1000.0, avg.call("turn_ms") / 1000.0, avg.call("queue_ms") / 1000.0,
			avg.call("search_ms") / 1000.0, avg.call("load_ms") / 1000.0, avg.call("prompt_ms") / 1000.0,
			avg.call("prompt_tokens"), avg.call("cached_tokens"), avg.call("generate_ms") / 1000.0,
			avg.call("reply_tokens"), avg.call("attempts")])

	DirAccess.make_dir_recursive_absolute(REPORT_PATH.get_base_dir())
	var file := FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	file.store_string("\n".join(_report) + "\n")
	file.close()
	print("\nReport written to %s" % ProjectSettings.globalize_path(REPORT_PATH))
	quit()


func _out(line: String) -> void:
	print(line)
	_report.append(line)
