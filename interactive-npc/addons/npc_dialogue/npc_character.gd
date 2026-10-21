@tool
class_name NPCCharacter
extends Resource
## One NPC's character sheet. Load it from JSON with NPCCharacter.from_json(path),
## or create a .tres in the editor (New Resource > NPCCharacter).

@export var id: StringName
@export var display_name := ""
## Who they are, finishing the sentence "You are <name>, ...". E.g. "the blacksmith of Eastwatch".
@export var role := ""
## Extra context about the NPC and the world they live in. JSON key "context":
## either one string or a list of strings, so facts can be added one at a time.
@export var context_notes: Array[String] = []
## Personal facts: family, history, daily life. Without these, models invent
## relatives and places when asked personal questions.
@export_multiline var background := ""
@export_multiline var personality := ""
@export_multiline var speech_style := ""
## A few lines in the character's voice. Small models copy style from examples far
## better than from adjectives.
@export var example_lines: Array[String] = []
@export var goals: Array[String] = []
## Lore tags this NPC knows about. Phase 4 uses them to filter lore retrieval.
@export var knows: Array[String] = []
## Each entry: {"text": String, "min_trust": int}. Added to the prompt only once
## the player's trust reaches min_trust.
@export var secrets: Array[Dictionary] = []
## What this NPC knows about the story so far. Each entry:
## {"text": String, "after_quest": String}. Added to the prompt once the game marks
## that quest complete with NPCDialogue.complete_quest(). JSON key: "knowledge_of_story_progression".
@export var story_progression: Array[Dictionary] = []
## Each entry: {"topic": String, "keywords": Array}. Never put in the prompt;
## only the validator (Phase 7) uses these.
@export var never_reveal: Array[Dictionary] = []
## Which registered actions this NPC may take (see ActionRegistry). Empty = all of them.
@export var actions: Array[String] = []
@export var greeting_lines: Array[String] = []
@export var fallback_lines: Array[String] = []
@export var inventory_ref := ""


## Loads a character sheet from a .json file, or a saved NPCCharacter resource
## (.tres or .res, made in the inspector). Returns null (and logs why) on failure.
static func load_sheet(path: String) -> NPCCharacter:
	if path.get_extension().to_lower() == "json":
		return from_json(path)
	var loaded: Resource = load(path) if ResourceLoader.exists(path) else null
	if loaded is NPCCharacter:
		return loaded
	push_error("Not an NPCCharacter resource or character sheet: %s" % path)
	return null


## Loads a character sheet from a JSON file. Returns null (and logs why) if the
## file is missing, isn't valid JSON, or lacks a required field.
static func from_json(path: String) -> NPCCharacter:
	if not FileAccess.file_exists(path):
		push_error("Character sheet not found: %s" % path)
		return null
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		push_error("Character sheet isn't a valid JSON object: %s (line %d: %s)" % [path, json.get_error_line(), json.get_error_message()])
		return null
	var data: Variant = json.data
	if not data is Dictionary:
		push_error("Character sheet isn't a valid JSON object: %s" % path)
		return null
	for field in ["name", "role", "personality", "speech_style"]:
		if str(data.get(field, "")).strip_edges().is_empty():
			push_error("Character sheet %s is missing \"%s\"." % [path, field])
			return null

	var c := NPCCharacter.new()
	c.id = StringName(data.get("id", path.get_file().get_basename()))
	c.display_name = data.name
	c.role = data.role
	var notes: Variant = data.get("context", [])
	if notes is String:
		notes = [] if notes.strip_edges().is_empty() else [notes]
	c.context_notes.assign(notes)
	c.background = data.get("background", "")
	c.personality = data.personality
	c.speech_style = data.speech_style
	c.example_lines.assign(data.get("example_lines", []))
	c.goals.assign(data.get("goals", []))
	c.knows.assign(data.get("knows", []))
	c.secrets.assign(data.get("secrets", []))
	c.story_progression.assign(data.get("knowledge_of_story_progression", []))
	for entry in c.story_progression:
		if str(entry.get("text", "")).is_empty() or str(entry.get("after_quest", "")).is_empty():
			push_warning("Character sheet %s: a story progression entry needs both \"text\" and \"after_quest\"." % path)
	c.never_reveal.assign(data.get("never_reveal", []))
	c.greeting_lines.assign(data.get("greeting_lines", []))
	c.fallback_lines.assign(data.get("fallback_lines", []))
	c.inventory_ref = data.get("inventory_ref", "")
	c.actions.assign(data.get("actions", []))
	return c
