extends "res://addons/npc_dialogue/providers/llm_provider.gd"
## Talks to a local Ollama server over its HTTP API.
## API reference: https://github.com/ollama/ollama/blob/main/docs/api.md

var endpoint := "http://127.0.0.1:11434"
## Names the backend in error messages.
var backend_name := "Ollama"
var model := ""
## How long Ollama keeps the model loaded after the last request.
var keep_alive := "30m"
var timeout_sec := 30.0
## Separate, short timeout for the health check, so "Ollama isn't running" shows
## up quickly instead of after the full reply timeout.
var health_timeout_sec := 5.0
## Separate, long timeout for loading the model. Once the model file has dropped
## out of the disk cache, a 4B model took 29 s to load on the dev machine.
var load_timeout_sec := 180.0

var _active: HTTPRequest
var _streaming := false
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
	}, load_timeout_sec)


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
		"stats": _stats(data, -1.0),
	}


## Ollama's timings (reported in nanoseconds) as {total_ms, load_ms, prompt_ms,
## generate_ms, prompt_tokens, cached_tokens, reply_tokens, first_text_ms}.
## cached_tokens: prompt tokens reused from the previous request instead of processed again.
static func _stats(data: Dictionary, first_text_ms: float) -> Dictionary:
	return {
		"total_ms": data.get("total_duration", 0) / 1e6,
		"load_ms": data.get("load_duration", 0) / 1e6,
		"prompt_ms": data.get("prompt_eval_duration", 0) / 1e6,
		"generate_ms": data.get("eval_duration", 0) / 1e6,
		"prompt_tokens": int(data.get("prompt_eval_count", 0)),
		"cached_tokens": int(data.get("prompt_eval_cached_count", 0)),
		"reply_tokens": int(data.get("eval_count", 0)),
		"first_text_ms": first_text_ms,
	}


## Streams a chat reply. Ollama sends one JSON object per line, each with the next
## piece of the reply, and a last one ("done": true) with the timings.
func chat_stream(messages: Array, options: Dictionary, response_format := {}, on_text := Callable()) -> Dictionary:
	var body := {
		"model": model,
		"messages": messages,
		"stream": true,
		"keep_alive": keep_alive,
		"options": options,
	}
	if not response_format.is_empty():
		body.format = response_format
	# Lambdas capture locals by value, so the running state lives in a Dictionary.
	var state := {"text": "", "final": {}, "first_text_ms": -1.0}
	var started := Time.get_ticks_msec()
	var res: Dictionary = await _stream("/api/chat", body, func(data: Dictionary) -> bool:
		var piece: String = data.get("message", {}).get("content", "")
		if data.get("done", false):
			state.final = data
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
	var final: Dictionary = state.final
	var stats := _stats(final, state.first_text_ms)
	if not final.has("total_duration"):  # stopped early: no final timings
		stats.total_ms = float(Time.get_ticks_msec() - started)
	return {
		"ok": true,
		"error": "",
		"text": state.text,
		"stopped": res.stopped,
		"truncated": final.get("done_reason", "") == "length",
		"stats": stats,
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
	if _streaming:
		_cancelled = true  # _stream() notices on its next poll
		return
	if _active == null:
		return
	_cancelled = true
	_active.cancel_request()
	# cancel_request() doesn't emit request_completed, so wake the waiting call ourselves.
	_active.request_completed.emit(HTTPRequest.RESULT_REQUEST_FAILED, 0, PackedStringArray(), PackedByteArray())


## Sends one HTTP request and returns {ok, error, data} with the parsed JSON body.
## `base` is the server to send it to ("" = endpoint).
func _request(method: int, path: String, body: Variant = null, timeout := timeout_sec, base := "") -> Dictionary:
	if base.is_empty():
		base = endpoint
	var http := HTTPRequest.new()
	http.timeout = timeout
	add_child(http)
	_active = http
	_cancelled = false

	var payload := "" if body == null else JSON.stringify(body)
	var err := http.request(base + path, PackedStringArray(["Content-Type: application/json"]), method, payload)
	if err != OK:
		_active = null
		http.queue_free()
		return _fail("Couldn't start the HTTP request to %s (error %d)." % [base, err])

	var response: Array = await http.request_completed
	_active = null
	http.queue_free()
	if _cancelled:
		return _fail("cancelled")

	var result: int = response[0]
	var code: int = response[1]
	if result == HTTPRequest.RESULT_TIMEOUT and path == "/api/tags":
		return _fail(_unreachable_message())
	if result == HTTPRequest.RESULT_TIMEOUT:
		return _fail("%s didn't answer within %d seconds." % [backend_name, timeout])
	if result != HTTPRequest.RESULT_SUCCESS:
		return _fail(_unreachable_message())

	var data: Variant = JSON.parse_string(response[3].get_string_from_utf8())
	if code != 200:
		var detail: String = data.get("error", "") if data is Dictionary else ""
		return _fail("%s returned HTTP %d. %s" % [backend_name, code, detail])
	if not data is Dictionary:
		return _fail("%s sent a response that isn't valid JSON." % backend_name)
	return {"ok": true, "error": "", "data": data}


## Sends a POST and hands each line of the streamed JSON body to `on_line`, as a
## Dictionary, until it returns false. Reads newline-delimited JSON (Ollama) and
## server-sent events (llama.cpp). Returns {ok, error, stopped}. Uses
## HTTPClient, since HTTPRequest only returns the body once it's complete.
func _stream(path: String, body: Dictionary, on_line: Callable, base := "") -> Dictionary:
	var target := _split_endpoint(endpoint if base.is_empty() else base)
	var client := HTTPClient.new()
	_streaming = true
	_cancelled = false
	var deadline := Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	var unreachable := _unreachable_message()
	var err := client.connect_to_host(target.host, target.port, TLSOptions.client() if target.tls else null)
	if err != OK:
		return _end_stream(client, _fail(unreachable))
	while client.get_status() in [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING]:
		client.poll()
		var waited := await _wait_frame(deadline)
		if not waited.is_empty():
			return _end_stream(client, _fail(unreachable if waited == "timeout" else waited))
	if client.get_status() != HTTPClient.STATUS_CONNECTED:
		return _end_stream(client, _fail(unreachable))

	err = client.request(HTTPClient.METHOD_POST, path, PackedStringArray(["Content-Type: application/json"]), JSON.stringify(body))
	if err != OK:
		return _end_stream(client, _fail(unreachable))
	while client.get_status() == HTTPClient.STATUS_REQUESTING:
		client.poll()
		var waited := await _wait_frame(deadline)
		if not waited.is_empty():
			return _end_stream(client, _fail(_timeout_message() if waited == "timeout" else waited))
	if not client.has_response():
		return _end_stream(client, _fail(unreachable))

	var code := client.get_response_code()
	var buffer := PackedByteArray()
	var error_text := ""
	while client.get_status() == HTTPClient.STATUS_BODY or not buffer.is_empty():
		var newline := buffer.find(10)
		if newline == -1:
			if client.get_status() != HTTPClient.STATUS_BODY:
				newline = buffer.size()  # last line without a line break
			else:
				client.poll()
				var chunk := client.read_response_body_chunk()
				if chunk.is_empty():
					var waited := await _wait_frame(deadline)
					if not waited.is_empty():
						return _end_stream(client, _fail(_timeout_message() if waited == "timeout" else waited))
				buffer.append_array(chunk)
				continue
		var line := buffer.slice(0, newline).get_string_from_utf8().strip_edges()
		buffer = buffer.slice(newline + 1)
		# Server-sent events (llama.cpp) prefix each line with "data:" and end with [DONE].
		if line.begins_with("data:"):
			line = line.substr(5).strip_edges()
		if line.is_empty() or line == "[DONE]" or line.begins_with(":"):
			continue
		var data: Variant = JSON.parse_string(line)
		if code != 200 or (data is Dictionary and data.has("error")):
			error_text = str(data.get("error", line)) if data is Dictionary else line
			continue
		if data is Dictionary and not on_line.call(data):
			return _end_stream(client, {"ok": true, "error": "", "stopped": true})
	if code != 200 or not error_text.is_empty():
		return _end_stream(client, _fail("%s returned HTTP %d. %s" % [backend_name, code, error_text]))
	return _end_stream(client, {"ok": true, "error": "", "stopped": false})


## Waits one frame. Returns "" to keep going, "cancelled", or "timeout".
func _wait_frame(deadline_ms: int) -> String:
	await get_tree().process_frame
	if _cancelled:
		return "cancelled"
	return "timeout" if Time.get_ticks_msec() > deadline_ms else ""


## Closes a streaming connection and passes its result through.
func _end_stream(client: HTTPClient, result: Dictionary) -> Dictionary:
	client.close()
	_streaming = false
	return result


func _timeout_message() -> String:
	return "%s didn't answer within %d seconds." % [backend_name, timeout_sec]


## What to tell the player when the backend can't be reached.
func _unreachable_message() -> String:
	return "Can't reach Ollama at %s. Is Ollama running?" % endpoint


## A server address as {host, port, tls}: "http://127.0.0.1:11434" -> 127.0.0.1, 11434.
static func _split_endpoint(address: String) -> Dictionary:
	var tls := address.begins_with("https://")
	var rest := address.trim_prefix("https://").trim_prefix("http://").get_slice("/", 0)
	var port := 443 if tls else 80
	if rest.contains(":"):
		port = rest.get_slice(":", rest.get_slice_count(":") - 1).to_int()
		rest = rest.left(rest.rfind(":"))
	return {"host": rest, "port": port, "tls": tls}


func _fail(message: String) -> Dictionary:
	return {"ok": false, "error": message}
