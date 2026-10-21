extends "res://addons/npc_dialogue/providers/llm_provider.gd"
## Test backend: answers instantly with canned replies and records every request,
## so tests run without Ollama and can inspect exactly what would have been sent.

## Raw reply texts returned in order. When the list runs out, default_reply is used.
## Use MockProvider.json_reply() to build valid structured replies.
var replies: Array = []
var default_reply := json_reply("Hmph. What d'you need?")
## Whether replies look like they hit the num_predict limit.
var truncated := false
## False makes health_check fail, as if Ollama weren't running.
var healthy := true
## When set, every chat call fails with this error.
var fail_with := ""
## Every chat call, in order: {messages, options, response_format}.
var calls: Array[Dictionary] = []
## False makes embed() fail, as if the embedding model weren't installed.
var embeddings_available := true
## Every text sent to embed(), in order.
var embedded_texts: Array[String] = []
## How many characters chat_stream() hands over at a time.
var stream_chunk_chars := 8
## How many chat calls were streamed (they're also recorded in `calls`).
var stream_calls := 0
## Seconds each chat call takes, so tests can act while one is in flight.
## A call waiting out its delay can be cancelled.
var delay_sec := 0.0

var _cancelled := false

## Size of the mock's word-hashing vectors.
const MOCK_EMBEDDING_SIZE := 256


## A conversation summary in the format the model is asked for.
static func memory_reply(memory: String, importance := 5) -> String:
	return JSON.stringify({"memory": memory, "importance": importance})


## A reply in the structured format the model is asked for.
## Pass `action` as {"name": ..., "args": {...}} for a reply that takes an action.
static func json_reply(dialogue: String, emotion := "neutral", relationship_delta := 0, action := {}) -> String:
	var reply := {"dialogue": dialogue, "emotion": emotion, "relationship_delta": relationship_delta}
	if not action.is_empty():
		reply.do = action.name
		reply.do_with = action.get("args", {})
	return JSON.stringify(reply)


func health_check() -> Dictionary:
	if healthy:
		return {"ok": true, "error": ""}
	return {"ok": false, "error": "Can't reach the mock backend."}


func chat(messages: Array, options: Dictionary, response_format := {}) -> Dictionary:
	calls.append({"messages": messages.duplicate(true), "options": options.duplicate(), "response_format": response_format})
	if delay_sec > 0.0:
		_cancelled = false
		var until := Time.get_ticks_msec() + delay_sec * 1000.0
		while Time.get_ticks_msec() < until:
			await get_tree().process_frame
			if _cancelled:
				return {"ok": false, "error": "cancelled"}
	if not fail_with.is_empty():
		return {"ok": false, "error": fail_with}
	var text: String = replies.pop_front() if not replies.is_empty() else default_reply
	return {
		"ok": true,
		"error": "",
		"text": text,
		"truncated": truncated,
		"stats": {"total_ms": 0.0, "load_ms": 0.0, "prompt_tokens": 0, "reply_tokens": 0},
	}


## Streams the canned reply `stream_chunk_chars` characters at a time, so tests
## can see partial replies and stop one early. Recorded in `calls` like chat().
func chat_stream(messages: Array, options: Dictionary, response_format := {}, on_text := Callable()) -> Dictionary:
	var res: Dictionary = await chat(messages, options, response_format)
	if not res.ok:
		return res
	stream_calls += 1
	res.stopped = false
	res.stats["first_text_ms"] = 0.0
	if not on_text.is_valid():
		return res
	var full: String = res.text
	for end in range(stream_chunk_chars, full.length() + stream_chunk_chars, stream_chunk_chars):
		var keep_going: Variant = on_text.call(full.left(end))
		if keep_going is bool and not keep_going:
			res.text = full.left(end)
			res.stopped = true
			break
	return res


## A cheap stand-in for real embeddings: each word adds to one slot of the
## vector, so texts sharing words come out similar. Deterministic, no model needed.
func embed(texts: Array, _model: String, _timeout_sec := 0.0) -> Dictionary:
	if not embeddings_available:
		return {"ok": false, "error": "The mock has no embedding model."}
	var vectors := []
	for text in texts:
		embedded_texts.append(text)
		var v := PackedFloat32Array()
		v.resize(MOCK_EMBEDDING_SIZE)
		for raw_word in text.to_lower().split(" ", false):
			var word: String = raw_word.strip_edges().trim_suffix(".").trim_suffix(",").trim_suffix("?").trim_suffix("'s")
			if word.length() > 3:
				v[posmod(hash(word), MOCK_EMBEDDING_SIZE)] += 1.0
		vectors.append(Array(v))
	return {"ok": true, "error": "", "embeddings": vectors}


func cancel() -> void:
	_cancelled = true


## The messages sent on the most recent chat call.
func last_messages() -> Array:
	return calls.back().messages if not calls.is_empty() else []
