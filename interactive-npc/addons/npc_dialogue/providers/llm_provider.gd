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


## Turns texts into embedding vectors for similarity search.
## Returns {ok, error, embeddings: Array of Arrays of floats}, one per text, in order.
## `timeout_sec` > 0 overrides the backend's usual timeout.
func embed(_texts: Array, _model: String, _timeout_sec := 0.0) -> Dictionary:
	return {"ok": false, "error": "embed() is not implemented"}


## Aborts the request in flight, if any. That call returns with error "cancelled".
func cancel() -> void:
	pass
