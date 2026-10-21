extends Node
## Base class for model backends (Ollama now; llama.cpp and a test mock later).
## Every method is a coroutine, so call it with `await`.
## Results are Dictionaries that always contain "ok" (bool) and "error" (String).


## Checks that the backend is reachable and the configured model is installed.
func health_check() -> Dictionary:
	return {"ok": false, "error": "health_check() is not implemented"}


## Loads the model into memory so the first real reply isn't slow.
func warm_up() -> Dictionary:
	return {"ok": true, "error": ""}


## Sends a chat (Array of {role, content}) and returns
## {ok, error, text: String, truncated: bool, stats: Dictionary}.
## `response_format` is a JSON schema the reply must follow ({} for free text).
func chat(_messages: Array, _options: Dictionary, _response_format := {}) -> Dictionary:
	return {"ok": false, "error": "chat() is not implemented"}


## Like chat(), but calls `on_text(text_so_far)` as the reply arrives. If on_text
## returns false, the reply stops early and the result has "stopped": true.
## Results also carry stats.first_text_ms, the time until the first piece arrived.
## This default, for backends that can't stream, calls on_text once at the end.
func chat_stream(messages: Array, options: Dictionary, response_format := {}, on_text := Callable()) -> Dictionary:
	var started := Time.get_ticks_msec()
	var res: Dictionary = await chat(messages, options, response_format)
	if not res.ok:
		return res
	res.stopped = false
	res.stats["first_text_ms"] = Time.get_ticks_msec() - started
	if on_text.is_valid():
		var keep_going: Variant = on_text.call(res.text)
		res.stopped = keep_going is bool and not keep_going
	return res


## Turns texts into embedding vectors for similarity search.
## Returns {ok, error, embeddings: Array of Arrays of floats}, one per text, in order.
## `timeout_sec` > 0 overrides the backend's usual timeout.
func embed(_texts: Array, _model: String, _timeout_sec := 0.0) -> Dictionary:
	return {"ok": false, "error": "embed() is not implemented"}


## Aborts the request in flight, if any. That call returns with error "cancelled".
func cancel() -> void:
	pass
