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


## A reply in the structured format the model is asked for.
static func json_reply(dialogue: String, emotion := "neutral", relationship_delta := 0) -> String:
	return JSON.stringify({"dialogue": dialogue, "emotion": emotion, "relationship_delta": relationship_delta})


func health_check() -> Dictionary:
	if healthy:
		return {"ok": true, "error": ""}
	return {"ok": false, "error": "Can't reach the mock backend."}


func chat(messages: Array, options: Dictionary, response_format := {}) -> Dictionary:
	calls.append({"messages": messages.duplicate(true), "options": options.duplicate(), "response_format": response_format})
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


## The messages sent on the most recent chat call.
func last_messages() -> Array:
	return calls.back().messages if not calls.is_empty() else []
