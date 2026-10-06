extends RefCounted
## Parses the model's JSON reply. SCHEMA is the shape the model is asked for;
## Ollama enforces it through the request's "format" field, but the parser still
## checks everything, since other backends (and truncated replies) may not comply.

const EMOTIONS := ["neutral", "happy", "angry", "sad", "suspicious", "afraid", "amused"]
const MAX_DELTA := 2

## Dialogue comes first so a streamed reply (Phase 8) can show it early.
const SCHEMA := {
	"type": "object",
	"properties": {
		"dialogue": {"type": "string"},
		"emotion": {"type": "string", "enum": EMOTIONS},
		"relationship_delta": {"type": "integer", "minimum": -MAX_DELTA, "maximum": MAX_DELTA},
	},
	"required": ["dialogue", "emotion", "relationship_delta"],
}


## SCHEMA plus the NPC's action: "do" (one of `actions`' names, or "none") and
## "do_with" (every param of every action as a string, "" when unused). `actions`
## is [{name, params}], as from ActionRegistry.available_for. No actions: just SCHEMA.
##
## Field names matter: Ollama writes fields in alphabetical order, whatever order
## the schema lists them in. "dialogue" < "do" < "do_with" means the NPC says what
## it's doing, then picks the action, then fills in its details. An earlier shape,
## {"action": {"name", "args"}}, made the model choose (empty) args before the name,
## and before saying anything, so it always chose "none".
static func schema_for(actions: Array) -> Dictionary:
	if actions.is_empty():
		return SCHEMA
	var names: Array = ["none"]
	var params := {}
	for action in actions:
		names.append(action.name)
		for param in action.params:
			params[param] = {"type": "string"}
	var schema: Dictionary = SCHEMA.duplicate(true)
	schema.properties["do"] = {"type": "string", "enum": names}
	schema.properties["do_with"] = {"type": "object", "properties": params, "required": params.keys()}
	schema.required.append_array(["do", "do_with"])
	return schema


## What the model returns when summarizing a finished conversation into a memory.
const MEMORY_SCHEMA := {
	"type": "object",
	"properties": {
		"memory": {"type": "string"},
		"importance": {"type": "integer", "minimum": 1, "maximum": 10},
	},
	"required": ["memory", "importance"],
}


## Parses a memory summary. Returns {ok, error, memory, importance}; importance
## defaults to 5 and is clamped to 1-10.
static func parse_memory(text: String) -> Dictionary:
	var body := _extract_object(text)
	var json := JSON.new()
	if body.is_empty() or json.parse(body) != OK or not json.data is Dictionary:
		return _fail("the summary isn't a JSON object")
	var memory: Variant = json.data.get("memory")
	if not memory is String or clean_dialogue(memory).is_empty():
		return _fail("\"memory\" is missing or empty")
	var importance := 5
	var raw_importance: Variant = json.data.get("importance", 5)
	if raw_importance is int or raw_importance is float:
		importance = clampi(int(raw_importance), 1, 10)
	return {"ok": true, "error": "", "memory": clean_dialogue(memory), "importance": importance}


## Returns {ok, error, dialogue, emotion, relationship_delta, action}. An unknown
## emotion becomes "neutral" and the delta is clamped; only missing or empty
## dialogue fails. `action` is {name, args}, or null when the NPC is only talking.
static func parse(text: String) -> Dictionary:
	var body := _extract_object(text)
	if body.is_empty():
		return _fail("no JSON object in the reply")
	var json := JSON.new()
	if json.parse(body) != OK:
		return _fail("invalid JSON: " + json.get_error_message())
	if not json.data is Dictionary:
		return _fail("the reply isn't a JSON object")
	var data: Dictionary = json.data

	if not data.get("dialogue") is String:
		return _fail("\"dialogue\" is missing or not a string")
	var dialogue := clean_dialogue(data.dialogue)
	if dialogue.is_empty():
		return _fail("\"dialogue\" is empty")

	var emotion := str(data.get("emotion", "")).strip_edges().to_lower()
	if not emotion in EMOTIONS:
		emotion = "neutral"

	var delta := 0
	var raw_delta: Variant = data.get("relationship_delta", 0)
	if raw_delta is int or raw_delta is float:
		delta = clampi(int(raw_delta), -MAX_DELTA, MAX_DELTA)

	# The action, if any: "do" names it and "do_with" holds its details. Unused
	# details come back as "" and are dropped.
	var action: Variant = null
	var action_name := str(data.get("do", "")).strip_edges()
	if not action_name.is_empty() and action_name != "none":
		var args := {}
		var raw_args: Variant = data.get("do_with", {})
		if raw_args is Dictionary:
			for key in raw_args:
				var value := str(raw_args[key]).strip_edges()
				if not value.is_empty() and value.to_lower() != "none":
					args[key] = value
		action = {"name": action_name, "args": args}

	return {"ok": true, "error": "", "dialogue": dialogue, "emotion": emotion, "relationship_delta": delta, "action": action}


## Strips markdown asterisks, line breaks, and wrapping quotes from spoken text.
static func clean_dialogue(text: String) -> String:
	text = text.replace("*", "").replace("\n", " ").strip_edges()
	if text.length() >= 2 and text.begins_with("\"") and text.ends_with("\""):
		text = text.substr(1, text.length() - 2).strip_edges()
	return text


## The outermost {...} in the text, ignoring code fences or chatter around it.
static func _extract_object(text: String) -> String:
	var start := text.find("{")
	var end := text.rfind("}")
	if start == -1 or end <= start:
		return ""
	return text.substr(start, end - start + 1)


static func _fail(message: String) -> Dictionary:
	return {"ok": false, "error": message}
