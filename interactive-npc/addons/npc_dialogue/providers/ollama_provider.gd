extends "res://addons/npc_dialogue/providers/llm_provider.gd"
## Talks to a local Ollama server over its HTTP API.
## API reference: https://github.com/ollama/ollama/blob/main/docs/api.md

var endpoint := "http://127.0.0.1:11434"
var model := ""
## How long Ollama keeps the model loaded after the last request.
var keep_alive := "30m"
var timeout_sec := 30.0
## Separate, short timeout for the health check, so "Ollama isn't running" shows
## up quickly instead of after the full reply timeout.
var health_timeout_sec := 5.0

var _active: HTTPRequest
var _cancelled := false


func health_check() -> Dictionary:
	var res: Dictionary = await _request(HTTPClient.METHOD_GET, "/api/tags", null, health_timeout_sec)
	if not res.ok:
		return res
	for m in res.data.get("models", []):
		var installed: String = m.get("name", "")
		if installed == model or installed == model + ":latest":
			return {"ok": true, "error": ""}
	return {
		"ok": false,
		"error": "Model '%s' isn't installed in Ollama. Run: ollama pull %s" % [model, model],
	}


func warm_up() -> Dictionary:
	# A chat with no messages just loads the model.
	return await _request(HTTPClient.METHOD_POST, "/api/chat", {
		"model": model,
		"messages": [],
		"keep_alive": keep_alive,
	})


func chat(messages: Array, options: Dictionary, response_format := {}) -> Dictionary:
	var body := {
		"model": model,
		"messages": messages,
		"stream": false,
		"keep_alive": keep_alive,
		"options": options,
	}
	if not response_format.is_empty():
		body.format = response_format
	var res: Dictionary = await _request(HTTPClient.METHOD_POST, "/api/chat", body)
	if not res.ok:
		return res
	var data: Dictionary = res.data
	return {
		"ok": true,
		"error": "",
		"text": data.get("message", {}).get("content", ""),
		"truncated": data.get("done_reason", "") == "length",
		"stats": {
			# Ollama reports durations in nanoseconds.
			"total_ms": data.get("total_duration", 0) / 1e6,
			"load_ms": data.get("load_duration", 0) / 1e6,
			"prompt_tokens": data.get("prompt_eval_count", 0),
			"reply_tokens": data.get("eval_count", 0),
		},
	}


func embed(texts: Array, embed_model: String, embed_timeout_sec := 0.0) -> Dictionary:
	var res: Dictionary = await _request(HTTPClient.METHOD_POST, "/api/embed", {
		"model": embed_model,
		"input": texts,
		"keep_alive": keep_alive,
	}, embed_timeout_sec if embed_timeout_sec > 0.0 else timeout_sec)
	if not res.ok:
		return res
	var vectors: Array = res.data.get("embeddings", [])
	if vectors.size() != texts.size():
		return _fail("Ollama returned %d embeddings for %d texts." % [vectors.size(), texts.size()])
	return {"ok": true, "error": "", "embeddings": vectors}


func cancel() -> void:
	if _active == null:
		return
	_cancelled = true
	_active.cancel_request()
	# cancel_request() doesn't emit request_completed, so wake the waiting call ourselves.
	_active.request_completed.emit(HTTPRequest.RESULT_REQUEST_FAILED, 0, PackedStringArray(), PackedByteArray())


## Sends one HTTP request and returns {ok, error, data} with the parsed JSON body.
func _request(method: int, path: String, body: Variant = null, timeout := timeout_sec) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = timeout
	add_child(http)
	_active = http
	_cancelled = false

	var payload := "" if body == null else JSON.stringify(body)
	var err := http.request(endpoint + path, PackedStringArray(["Content-Type: application/json"]), method, payload)
	if err != OK:
		_active = null
		http.queue_free()
		return _fail("Couldn't start the HTTP request to %s (error %d)." % [endpoint, err])

	var response: Array = await http.request_completed
	_active = null
	http.queue_free()
	if _cancelled:
		return _fail("cancelled")

	var result: int = response[0]
	var code: int = response[1]
	if result == HTTPRequest.RESULT_TIMEOUT and path == "/api/tags":
		return _fail("Can't reach Ollama at %s. Is Ollama running?" % endpoint)
	if result == HTTPRequest.RESULT_TIMEOUT:
		return _fail("Ollama didn't answer within %d seconds." % timeout)
	if result != HTTPRequest.RESULT_SUCCESS:
		return _fail("Can't reach Ollama at %s. Is Ollama running?" % endpoint)

	var data: Variant = JSON.parse_string(response[3].get_string_from_utf8())
	if code != 200:
		var detail: String = data.get("error", "") if data is Dictionary else ""
		return _fail("Ollama returned HTTP %d. %s" % [code, detail])
	if not data is Dictionary:
		return _fail("Ollama sent a response that isn't valid JSON.")
	return {"ok": true, "error": "", "data": data}


func _fail(message: String) -> Dictionary:
	return {"ok": false, "error": message}
