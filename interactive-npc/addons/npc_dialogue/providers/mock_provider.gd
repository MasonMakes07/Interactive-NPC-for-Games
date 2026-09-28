extends "res://addons/npc_dialogue/providers/llm_provider.gd"
## Test backend: answers instantly with canned replies and records every request,
## so tests run without Ollama and can inspect exactly what would have been sent.

## Replies returned in order. When the list runs out, default_reply is used.
var replies: Array = []
var default_reply := "Hmph. What d'you need?"
## Whether replies look like they hit the num_predict limit.
var truncated := false
## False makes health_check fail, as if Ollama weren't running.
var healthy := true
## When set, every chat call fails with this error.
var fail_with := ""
## Every chat call, in order: {messages, options}.
var calls: Array[Dictionary] = []


func health_check() -> Dictionary:
	if healthy:
		return {"ok": true, "error": ""}
	return {"ok": false, "error": "Can't reach the mock backend."}


func chat(messages: Array, options: Dictionary) -> Dictionary:
	calls.append({"messages": messages.duplicate(true), "options": options.duplicate()})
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
