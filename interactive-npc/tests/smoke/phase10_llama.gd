extends SceneTree
## Phase 10 check: the bundled llama.cpp backend, with no Ollama involved.
## Downloads and checks the model files on first run (about 2.6 GB), starts
## llama-server from bin/llama, talks to Mira (streamed, checked, with lore
## search on llama.cpp embeddings), and confirms the server stops afterwards.
## Run from the repo root:
##     godot --headless --path interactive-npc -s res://tests/smoke/phase10_llama.gd
##     ... -- --download-only     (just fetch and check the model files)

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")

var _failed := false


func _initialize() -> void:
	_run.call_deferred()


## Runs the checks and quits with 0 if they all passed.
func _run() -> void:
	ProjectSettings.set_setting("npc_dialogue/backend", "llama_cpp")
	var dialogue := NPCDialogueScript.new()
	var last_progress := {"text": ""}
	dialogue.status_changed.connect(func(_status, message):
		if message != last_progress.text and not message.is_empty():
			last_progress.text = message
			if not message.begins_with("Downloading") or message.contains("0%"):
				print("  status: ", message))

	if "--download-only" in OS.get_cmdline_user_args():
		var llama: Node = dialogue.make_provider("llama_cpp")
		root.add_child(llama)
		llama.progress.connect(func(m): if m.contains("0%") or not m.begins_with("Downloading"): print("  ", m))
		for spec in [[llama.chat_model, "dialogue model"], [llama.embed_model, "lore search model"]]:
			var res: Dictionary = await llama._ensure_model(spec[0], spec[1])
			_check(res.ok, "%s ready: %s" % [spec[1], res.get("path", res.error)])
		quit(1 if _failed else 0)
		return

	var started := Time.get_ticks_msec()
	root.add_child(dialogue)
	var mira := NPCCharacter.from_json("res://data/characters/mira.json")
	dialogue.greet(mira)
	var res: Dictionary = await dialogue.talk(mira, "Who comes to collect the guild's money?")
	_check(res.ok, "reply from llama.cpp after %.1f s: %s" % [(Time.get_ticks_msec() - started) / 1000.0, res.get("text", res.error)])
	if not res.ok:
		quit(1)
		return
	var provider: Node = dialogue.provider
	_check(provider.backend_name == "llama.cpp", "backend is llama.cpp")
	_check(not res.fallback, "reply parsed and passed the checks (attempts: %d)" % res.attempts)
	_check(dialogue.lore.has_embeddings, "lore search uses llama.cpp embeddings")
	_check(res.text.contains("Pell"), "lore reached the answer (expects Pell)")

	var pieces := {"count": 0}
	dialogue.reply_partial.connect(func(_id, text): if not text.is_empty(): pieces.count += 1)
	var timed: Dictionary = await dialogue.talk(mira, "What do you do here?")
	_check(timed.ok and pieces.count > 1, "streamed in %d pieces; first words after %d ms, total %d ms: %s" % [
		pieces.count, timed.stats.first_words_ms, timed.stats.total_ms, timed.text])

	var pids := [provider._chat_pid, provider._embed_pid]
	dialogue.queue_free()
	await process_frame
	await process_frame
	_check(pids.all(func(pid): return pid <= 0 or not OS.is_process_running(pid)), "llama-server stopped when NPCDialogue was freed")
	quit(1 if _failed else 0)


func _check(ok: bool, message: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + message)
	_failed = _failed or not ok
