extends "res://addons/npc_dialogue/providers/ollama_provider.gd"
## Runs the llama.cpp server (llama-server) that ships with the game, so players
## don't install anything. On first use it downloads the model files and checks
## their SHA-256 (see model_files.gd). It then starts one server for chat and,
## if an embedding model is set, one for embeddings, each on a free local port.
## Both are stopped when this node leaves the tree, which happens when the game quits.
##
## Where llama-server is looked for, in order:
##   1. a "llama" folder next to the game's executable (copy bin/llama there when shipping),
##   2. server_dir in the project (when running from the editor),
##   3. server_dir packed into the export (copied out to user:// once, since a
##      program can't run from inside a .pck).
## Speaks llama-server's OpenAI-style API: /v1/chat/completions and /v1/embeddings.

const ModelFiles := preload("res://addons/npc_dialogue/providers/model_files.gd")

## Emitted while getting ready: downloading, checking files, starting the server.
signal progress(message: String)

var server_dir := "res://bin/llama"
## Where downloaded models are kept. user:// survives game updates.
var models_dir := "user://npc_dialogue/models"
## The chat model and the (optional) embedding model, each {url, sha256}.
## The file name comes from the url.
var chat_model := {"url": "", "sha256": ""}
var embed_model := {"url": "", "sha256": ""}
var context_size := 4096
## Layers to put on the GPU; 99 = all of them. 0 runs on the CPU only.
var gpu_layers := 99
var startup_timeout_sec := 180.0

var _chat_pid := -1
var _embed_pid := -1
var _embed_endpoint := ""
var _files: ModelFiles


func _init() -> void:
	backend_name = "llama.cpp"


## Sets up the downloader and relays its progress.
func _ready() -> void:
	_files = ModelFiles.new()
	_files.progress.connect(func(message): progress.emit(message))
	add_child(_files)


## Gets everything ready: the server program, the model files, and the running
## servers. Fast once they're up.
func health_check() -> Dictionary:
	if _running(_chat_pid) and (_embed_pid == -1 or _running(_embed_pid)):
		return {"ok": true, "error": ""}
	stop()
	var server := find_server()
	if server.is_empty():
		return _fail("The bundled llama.cpp server (llama-server) is missing. Copy bin/llama next to the game.")
	var chat_file := await _ensure_model(chat_model, "the dialogue model")
	if not chat_file.ok:
		return chat_file
	var started := await _start_server(server, chat_file.path, [], "the dialogue model")
	if not started.ok:
		return started
	_chat_pid = started.pid
	endpoint = started.endpoint
	if not embed_model.get("url", "").is_empty():
		var embed_file := await _ensure_model(embed_model, "the lore search model")
		if not embed_file.ok:
			return embed_file
		started = await _start_server(server, embed_file.path, ["--embeddings"], "the lore search model")
		if not started.ok:
			return started
		_embed_pid = started.pid
		_embed_endpoint = started.endpoint
	return {"ok": true, "error": ""}


## The model is loaded when the server starts, so there's nothing to warm up.
func warm_up() -> Dictionary:
	return {"ok": true, "error": ""}


func chat(messages: Array, options: Dictionary, response_format := {}) -> Dictionary:
	var res: Dictionary = await _request(HTTPClient.METHOD_POST, "/v1/chat/completions", _chat_body(messages, options, response_format, false))
	if not res.ok:
		return res
	var choice: Dictionary = res.data.get("choices", [{}])[0]
	return {
		"ok": true,
		"error": "",
		"text": choice.get("message", {}).get("content", ""),
		"truncated": choice.get("finish_reason", "") == "length",
		"stats": _stats(res.data, -1.0),
	}


## Streams a reply as server-sent events, one piece of text per event.
func chat_stream(messages: Array, options: Dictionary, response_format := {}, on_text := Callable()) -> Dictionary:
	var state := {"text": "", "final": {}, "finish": "", "first_text_ms": -1.0}
	var started := Time.get_ticks_msec()
	var res: Dictionary = await _stream("/v1/chat/completions", _chat_body(messages, options, response_format, true), func(data: Dictionary) -> bool:
		if data.has("usage") or data.has("timings"):
			state.final = data
		var choices: Array = data.get("choices", [])
		if choices.is_empty():
			return true
		var choice: Dictionary = choices[0]
		if choice.get("finish_reason") != null:
			state.finish = str(choice.finish_reason)
		var content: Variant = choice.get("delta", {}).get("content")
		var piece: String = content if content is String else ""
		if piece.is_empty():
			return true
		if state.first_text_ms < 0.0:
			state.first_text_ms = Time.get_ticks_msec() - started
		state.text += piece
		if not on_text.is_valid():
			return true
		var keep_going: Variant = on_text.call(state.text)
		return not (keep_going is bool and not keep_going))
	if not res.ok:
		return res
	var stats := _stats(state.final, state.first_text_ms)
	if stats.total_ms <= 0.0:
		stats.total_ms = float(Time.get_ticks_msec() - started)
	return {"ok": true, "error": "", "text": state.text, "stopped": res.stopped, "truncated": state.finish == "length", "stats": stats}


## Embeds texts with the embedding server. `_model` is ignored: that server has one model.
func embed(texts: Array, _model: String, embed_timeout_sec := 0.0) -> Dictionary:
	if _embed_endpoint.is_empty():
		return _fail("No embedding model is set for llama.cpp, so lore search matches names only.")
	var res: Dictionary = await _request(HTTPClient.METHOD_POST, "/v1/embeddings", {"input": texts},
		embed_timeout_sec if embed_timeout_sec > 0.0 else timeout_sec, _embed_endpoint)
	if not res.ok:
		return res
	var rows: Array = res.data.get("data", [])
	if rows.size() != texts.size():
		return _fail("llama.cpp returned %d embeddings for %d texts." % [rows.size(), texts.size()])
	rows.sort_custom(func(a, b): return int(a.get("index", 0)) < int(b.get("index", 0)))
	return {"ok": true, "error": "", "embeddings": rows.map(func(r): return r.get("embedding", []))}


## Stops the servers this provider started.
func stop() -> void:
	for pid in [_chat_pid, _embed_pid]:
		if _running(pid):
			OS.kill(pid)
	_chat_pid = -1
	_embed_pid = -1
	_embed_endpoint = ""


## Stops the servers when the game quits or this node is removed.
func _exit_tree() -> void:
	stop()


## Also stops them if the node is freed without leaving the tree first.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE or what == NOTIFICATION_WM_CLOSE_REQUEST:
		stop()


## The path of a llama-server program that can run, or "" if there's none.
func find_server() -> String:
	var exe_name := "llama-server.exe" if OS.get_name() == "Windows" else "llama-server"
	if not OS.has_feature("editor"):
		var beside := OS.get_executable_path().get_base_dir().path_join("llama").path_join(exe_name)
		if FileAccess.file_exists(beside):
			return beside
	var in_project := ProjectSettings.globalize_path(server_dir.path_join(exe_name))
	if OS.has_feature("editor") and FileAccess.file_exists(in_project):
		return in_project
	return _extract_server(exe_name)


## Copies the server out of the exported .pck into user://, once per version.
## Returns the copied program's path, or "".
func _extract_server(exe_name: String) -> String:
	if not FileAccess.file_exists(server_dir.path_join(exe_name)):
		return ""
	var target_dir := "user://npc_dialogue/llama"
	DirAccess.make_dir_recursive_absolute(target_dir)
	for file in DirAccess.get_files_at(server_dir):
		var source := server_dir.path_join(file)
		var target := target_dir.path_join(file)
		if _file_size(target) == _file_size(source):
			continue  # copied on an earlier run
		var out := FileAccess.open(target, FileAccess.WRITE)
		if out == null:
			push_warning("Couldn't copy %s out of the game files." % file)
			return ""
		out.store_buffer(FileAccess.get_file_as_bytes(source))
	return ProjectSettings.globalize_path(target_dir.path_join(exe_name))


## Downloads and checks one model file if needed. Returns {ok, error, path}.
func _ensure_model(spec: Dictionary, label: String) -> Dictionary:
	var url: String = spec.get("url", "")
	var file_name: String = url.get_file().get_slice("?", 0)
	if file_name.is_empty():
		return _fail("No download address is set for %s." % label)
	var path := models_dir.path_join(file_name)
	var res: Dictionary = await _files.ensure(url, path, spec.get("sha256", ""), "%s (%s)" % [label, file_name])
	if not res.ok:
		return res
	return {"ok": true, "error": "", "path": ProjectSettings.globalize_path(path)}


## Starts llama-server on a free port and waits until it answers /health.
## Returns {ok, error, pid, endpoint}.
func _start_server(server: String, model_path: String, extra_args: Array, label: String) -> Dictionary:
	var port := free_port()
	if port <= 0:
		return _fail("Couldn't find a free local port for llama.cpp.")
	var args := PackedStringArray([
		"-m", model_path, "--host", "127.0.0.1", "--port", str(port),
		"-c", str(context_size), "-ngl", str(gpu_layers), "-np", "1",
	])
	args.append_array(extra_args)
	progress.emit("Starting %s..." % label)
	var pid := OS.create_process(server, args, false)
	if pid <= 0:
		return _fail("Couldn't start llama.cpp (%s)." % server)
	var address := "http://127.0.0.1:%d" % port
	var deadline := Time.get_ticks_msec() + int(startup_timeout_sec * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if not _running(pid):
			return _fail("llama.cpp stopped while loading %s. The model file may not suit this build, or the GPU ran out of memory." % label)
		var res: Dictionary = await _request(HTTPClient.METHOD_GET, "/health", null, 2.0, address)
		if res.ok and str(res.data.get("status", "")) == "ok":
			return {"ok": true, "error": "", "pid": pid, "endpoint": address}
		await get_tree().create_timer(0.25).timeout
	OS.kill(pid)
	return _fail("llama.cpp took longer than %d seconds to load %s." % [startup_timeout_sec, label])


## The request body for /v1/chat/completions. Ollama-style options map across:
## num_predict -> max_tokens. num_ctx is set when the server starts.
func _chat_body(messages: Array, options: Dictionary, response_format: Dictionary, stream: bool) -> Dictionary:
	var body := {
		"messages": messages,
		"stream": stream,
		"cache_prompt": true,
		"temperature": options.get("temperature", 0.8),
		"max_tokens": options.get("num_predict", 120),
	}
	if stream:
		body.stream_options = {"include_usage": true}
	if not response_format.is_empty():
		body.response_format = {"type": "json_schema", "json_schema": {"name": "reply", "schema": response_format}}
	return body


## Timings in the same shape as Ollama's: {total_ms, load_ms, prompt_ms, generate_ms,
## prompt_tokens, cached_tokens, reply_tokens, first_text_ms}.
static func _stats(data: Dictionary, first_text_ms: float) -> Dictionary:
	var timings: Dictionary = data.get("timings", {})
	var usage: Dictionary = data.get("usage", {})
	return {
		"total_ms": float(timings.get("prompt_ms", 0.0)) + float(timings.get("predicted_ms", 0.0)),
		"load_ms": 0.0,
		"prompt_ms": float(timings.get("prompt_ms", 0.0)),
		"generate_ms": float(timings.get("predicted_ms", 0.0)),
		"prompt_tokens": usage.get("prompt_tokens", timings.get("prompt_n", 0)),
		"cached_tokens": int(timings.get("cache_n", 0)),
		"reply_tokens": usage.get("completion_tokens", timings.get("predicted_n", 0)),
		"first_text_ms": first_text_ms,
	}


## A local port nobody is listening on, or 0.
static func free_port() -> int:
	var probe := TCPServer.new()
	if probe.listen(0, "127.0.0.1") != OK:
		return 0
	var port := probe.get_local_port()
	probe.stop()
	return port


## A file's size in bytes, or -1 if it can't be opened.
static func _file_size(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	return file.get_length() if file != null else -1


## Whether a process this provider started is still running.
static func _running(pid: int) -> bool:
	return pid > 0 and OS.is_process_running(pid)


func _unreachable_message() -> String:
	return "The bundled llama.cpp server at %s stopped answering. Restart the game." % endpoint
