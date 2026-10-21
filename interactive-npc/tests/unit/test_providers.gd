extends GutTest
## The HTTP backends against a fake local server: Ollama's line-by-line JSON
## stream, llama.cpp's server-sent events and OpenAI-style replies, and the
## model file checks used before shipping a model.

const OllamaProvider := preload("res://addons/npc_dialogue/providers/ollama_provider.gd")
const LlamaCppProvider := preload("res://addons/npc_dialogue/providers/llama_cpp_provider.gd")
const ModelFiles := preload("res://addons/npc_dialogue/providers/model_files.gd")
const FakeServer := preload("res://tests/unit/fake_http_server.gd")
const ResponseParser := preload("res://addons/npc_dialogue/response_parser.gd")
const TEST_FILE := "user://test_model.bin"

var server: Node


func before_each() -> void:
	server = FakeServer.new()
	add_child_autofree(server)


func after_each() -> void:
	for path in [TEST_FILE, TEST_FILE + ".verified"]:
		DirAccess.remove_absolute(path)


## An Ollama streaming line carrying one piece of the reply.
static func _ollama_piece(text: String, done := false) -> String:
	var line := {"message": {"role": "assistant", "content": text}, "done": done}
	if done:
		line.merge({"total_duration": 2e9, "load_duration": 1e6, "prompt_eval_count": 50, "eval_count": 9, "done_reason": "stop"})
	return JSON.stringify(line)


## A llama.cpp server-sent event carrying one piece of the reply.
static func _sse_piece(text: String) -> String:
	return "data: " + JSON.stringify({"choices": [{"index": 0, "delta": {"content": text}, "finish_reason": null}]})


func _ollama() -> Node:
	var ollama := OllamaProvider.new()
	ollama.endpoint = server.address()
	ollama.model = "test"
	ollama.timeout_sec = 5.0
	add_child_autofree(ollama)
	return ollama


func _llama() -> Node:
	var llama := LlamaCppProvider.new()
	llama.endpoint = server.address()
	llama.timeout_sec = 5.0
	add_child_autofree(llama)
	return llama


func test_ollama_stream_pieces_arrive_in_order() -> void:
	server.lines.assign([_ollama_piece("{\"dialogue\": \"Hm"), _ollama_piece("ph. Busy.\"}"), _ollama_piece("", true)])
	var seen: Array[String] = []
	var res: Dictionary = await _ollama().chat_stream([{"role": "user", "content": "Hi"}], {"num_predict": 10},
		ResponseParser.SCHEMA, func(text): seen.append(text))
	assert_true(res.ok, res.error)
	assert_eq(res.text, "{\"dialogue\": \"Hmph. Busy.\"}")
	assert_eq(seen, ["{\"dialogue\": \"Hm", "{\"dialogue\": \"Hmph. Busy.\"}"])
	assert_false(res.stopped)
	assert_eq(res.stats.total_ms, 2000.0)
	assert_eq(res.stats.reply_tokens, 9)
	assert_gte(res.stats.first_text_ms, 0.0)
	var sent: Dictionary = JSON.parse_string(server.requests[0].body)
	assert_eq(server.requests[0].method_line, "POST /api/chat HTTP/1.1")
	assert_true(sent.stream)
	assert_eq(JSON.stringify(sent.format), _as_sent(ResponseParser.SCHEMA))


func test_stream_stops_when_asked() -> void:
	server.lines.assign([_ollama_piece("one "), _ollama_piece("two "), _ollama_piece("three"), _ollama_piece("", true)])
	var res: Dictionary = await _ollama().chat_stream([], {}, {}, func(text): return not text.contains("two"))
	assert_true(res.ok)
	assert_true(res.stopped)
	assert_eq(res.text, "one two ")


func test_stream_reports_http_errors() -> void:
	server.status = 404
	server.lines.assign([JSON.stringify({"error": "model \"test\" not found"})])
	var res: Dictionary = await _ollama().chat_stream([], {}, {}, func(_t): pass)
	assert_false(res.ok)
	assert_string_contains(res.error, "Ollama returned HTTP 404")
	assert_string_contains(res.error, "not found")


func test_stream_reports_unreachable_server() -> void:
	var ollama := _ollama()
	ollama.endpoint = "http://127.0.0.1:%d" % LlamaCppProvider.free_port()
	var res: Dictionary = await ollama.chat_stream([], {}, {}, func(_t): pass)
	assert_false(res.ok)
	assert_string_contains(res.error, "Can't reach Ollama")


func test_llama_stream_reads_server_sent_events() -> void:
	server.lines.assign([
		_sse_piece("{\"dialogue\": "), "", _sse_piece("\"Aye.\"}"),
		"data: " + JSON.stringify({"choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}]}),
		"data: " + JSON.stringify({"choices": [], "usage": {"prompt_tokens": 40, "completion_tokens": 6}, "timings": {"prompt_ms": 100.0, "predicted_ms": 300.0}}),
		"data: [DONE]",
	])
	var seen: Array[String] = []
	var res: Dictionary = await _llama().chat_stream([{"role": "user", "content": "Hi"}], {"temperature": 0.5, "num_predict": 33},
		ResponseParser.SCHEMA, func(text): seen.append(text))
	assert_true(res.ok, res.error)
	assert_eq(res.text, "{\"dialogue\": \"Aye.\"}")
	assert_eq(seen.size(), 2)
	assert_eq(res.stats.total_ms, 400.0)
	assert_eq(res.stats.prompt_tokens, 40)
	assert_false(res.truncated)
	var sent: Dictionary = JSON.parse_string(server.requests[0].body)
	assert_eq(server.requests[0].method_line, "POST /v1/chat/completions HTTP/1.1")
	assert_eq(sent.max_tokens, 33.0)
	assert_eq(sent.temperature, 0.5)
	assert_eq(sent.response_format.type, "json_schema")
	assert_eq(JSON.stringify(sent.response_format.json_schema.schema), _as_sent(ResponseParser.SCHEMA))


func test_llama_chat_without_streaming() -> void:
	server.lines.assign([JSON.stringify({
		"choices": [{"message": {"role": "assistant", "content": "{\"dialogue\": \"Hm.\"}"}, "finish_reason": "length"}],
		"usage": {"prompt_tokens": 12, "completion_tokens": 3},
		"timings": {"prompt_ms": 20.0, "predicted_ms": 30.0},
	})])
	var res: Dictionary = await _llama().chat([], {}, {})
	assert_true(res.ok, res.error)
	assert_eq(res.text, "{\"dialogue\": \"Hm.\"}")
	assert_true(res.truncated)
	assert_eq(res.stats.total_ms, 50.0)


func test_llama_embeddings_come_back_in_order() -> void:
	server.lines.assign([JSON.stringify({"data": [
		{"index": 1, "embedding": [0.0, 1.0]},
		{"index": 0, "embedding": [1.0, 0.0]},
	]})])
	var llama := _llama()
	llama._embed_endpoint = server.address()
	var res: Dictionary = await llama.embed(["a", "b"], "ignored")
	assert_true(res.ok, res.error)
	assert_eq(res.embeddings, [[1.0, 0.0], [0.0, 1.0]])
	assert_eq(server.requests[0].method_line, "POST /v1/embeddings HTTP/1.1")


func test_llama_without_embedding_model() -> void:
	var res: Dictionary = await _llama().embed(["a"], "x")
	assert_false(res.ok)
	assert_string_contains(res.error, "matches names only")


func test_free_port() -> void:
	var port := LlamaCppProvider.free_port()
	assert_gt(port, 0)
	var probe := TCPServer.new()
	assert_eq(probe.listen(port, "127.0.0.1"), OK, "the port really is free")
	probe.stop()


func test_find_server_in_the_project() -> void:
	var llama := _llama()
	if not FileAccess.file_exists("res://bin/llama/llama-server.exe") and not FileAccess.file_exists("res://bin/llama/llama-server"):
		pending("bin/llama isn't downloaded on this machine (see README, Shipping without Ollama).")
		return
	assert_string_contains(llama.find_server(), "bin/llama/llama-server")


func test_missing_server_is_a_clear_error() -> void:
	var llama := _llama()
	llama.server_dir = "res://nowhere"
	var res: Dictionary = await llama.health_check()
	assert_false(res.ok)
	assert_string_contains(res.error, "llama-server")


func test_model_file_with_the_right_hash_passes() -> void:
	_write_test_file("model bytes")
	var files := ModelFiles.new()
	add_child_autofree(files)
	var sha := "model bytes".sha256_text()
	var res: Dictionary = await files.ensure("", TEST_FILE, sha.to_upper(), "test model")
	assert_true(res.ok, res.error)
	assert_true(FileAccess.file_exists(TEST_FILE + ".verified"))
	assert_true(ModelFiles._already_verified(TEST_FILE, sha), "skips re-hashing next time")


func test_model_file_with_the_wrong_hash_is_deleted() -> void:
	_write_test_file("tampered bytes")
	var files := ModelFiles.new()
	add_child_autofree(files)
	var res: Dictionary = await files.ensure("", TEST_FILE, "model bytes".sha256_text(), "test model")
	assert_false(res.ok)
	assert_false(FileAccess.file_exists(TEST_FILE), "a file that fails its check is never kept")
	assert_string_contains(res.error, "no download address")


func test_model_file_needs_a_hash() -> void:
	var files := ModelFiles.new()
	add_child_autofree(files)
	var res: Dictionary = await files.ensure("https://example.com/x.gguf", TEST_FILE, "", "test model")
	assert_false(res.ok)
	assert_string_contains(res.error, "SHA-256")


func test_changed_file_is_checked_again() -> void:
	_write_test_file("model bytes")
	var sha := "model bytes".sha256_text()
	ModelFiles._mark_verified(TEST_FILE, sha)
	_write_test_file("model bytes, but longer")
	assert_false(ModelFiles._already_verified(TEST_FILE, sha), "a different size means check again")


func test_download_progress_text() -> void:
	assert_eq(ModelFiles._progress_text("m", 500_000_000, 2_000_000_000), "Downloading m... 25% (0.5 of 2.0 GB)")
	assert_eq(ModelFiles._progress_text("m", 2_500_000, -1), "Downloading m... 2.5 MB")


func test_backend_setting() -> void:
	var dialogue := preload("res://addons/npc_dialogue/npc_dialogue.gd").new()
	assert_eq(dialogue.backend(), "ollama", "default")
	ProjectSettings.set_setting("npc_dialogue/backend", "auto")
	assert_eq(dialogue.backend(), "ollama", "auto uses Ollama in the editor")
	ProjectSettings.set_setting("npc_dialogue/backend", "llama_cpp")
	var llama: Node = dialogue.make_provider(dialogue.backend())
	assert_true(llama is LlamaCppProvider)
	assert_eq(llama.chat_model.sha256, dialogue.setting("npc_dialogue/llama_cpp/model_sha256"))
	ProjectSettings.set_setting("npc_dialogue/backend", null)
	llama.free()
	dialogue.free()


## A value as it reads after a trip through JSON (whole numbers become floats).
static func _as_sent(value: Variant) -> String:
	return JSON.stringify(JSON.parse_string(JSON.stringify(value)))


func _write_test_file(text: String) -> void:
	var file := FileAccess.open(TEST_FILE, FileAccess.WRITE)
	file.store_string(text)
