extends CanvasLayer
## Press F3 to see what the model saw on the last turn: the full prompt, its
## estimated size, what was dropped to fit the budget, and how long the reply took.

const TOGGLE_KEY := KEY_F3

var _panel: PanelContainer
var _text: RichTextLabel


func _ready() -> void:
	layer = 100
	_panel = PanelContainer.new()
	_panel.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	_panel.offset_left = -620
	_panel.visible = false
	add_child(_panel)

	_text = RichTextLabel.new()
	_text.bbcode_enabled = false
	_text.selection_enabled = true
	_text.add_theme_font_size_override("normal_font_size", 13)
	_text.text = "No turns yet. Talk to an NPC, then check back here."
	_panel.add_child(_text)

	NPCDialogue.turn_finished.connect(_on_turn_finished)


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == TOGGLE_KEY:
		_panel.visible = not _panel.visible
		get_viewport().set_input_as_handled()


func _on_turn_finished(npc_id: StringName, prompt: Dictionary, result: Dictionary) -> void:
	var lines: Array[String] = ["NPC: %s   (F3 to hide)" % npc_id]
	if result.ok:
		var s: Dictionary = result.stats
		lines.append("Turn: first words after %.2f s, done after %.2f s" % [s.get("first_words_ms", 0) / 1000.0, s.get("turn_ms", 0) / 1000.0])
		lines.append("  waited in queue %.2f s, search %.2f s, model load %.2f s, prompt %.2f s (%d tokens, %d cached), writing %.2f s (%d tokens)" % [
			s.get("queue_ms", 0) / 1000.0, s.get("search_ms", 0) / 1000.0, s.load_ms / 1000.0,
			s.get("prompt_ms", 0) / 1000.0, s.prompt_tokens, s.get("cached_tokens", 0),
			s.get("generate_ms", 0) / 1000.0, s.reply_tokens])
		lines.append("Emotion: %s   Relationship delta: %+d   Attempts: %d%s" % [
			result.emotion, result.relationship_delta, result.attempts,
			"   FALLBACK, %s (%s)" % [result.fallback_reason, result.parse_error] if result.fallback else ""])
		for rejected in result.get("rejected_replies", []):
			var checks: Array = rejected.problems.map(func(p): return "%s: %s" % [p.check, p.detail])
			lines.append("Turned down (try %d, %s): %s" % [rejected.attempt, "; ".join(checks), rejected.text])
		if result.action != null:
			lines.append("Action performed: %s" % NPCDialogue.describe_action(result.action))
		for rejected in result.rejected_actions:
			lines.append("Action rejected: %s (%s)" % [NPCDialogue.describe_action(rejected.action), rejected.reason])
		for i in result.raw_replies.size():
			lines.append("Raw reply %d: %s" % [i + 1, result.raw_replies[i]])
	else:
		lines.append("Error: " + result.error)
	var search: Dictionary = prompt.get("lore_search", {})
	if not search.is_empty():
		lines.append("Lore search (%s, %d ms): %d found%s" % [search.mode, search.ms, search.results.size(),
			"   warning: " + search.error if not search.error.is_empty() else ""])
		for r in search.results:
			lines.append("  %.2f %s%s" % [r.similarity, r.id, "  [named]" if r.name_match else ""])
	var recalled: Array = prompt.get("memory_search", [])
	if not recalled.is_empty():
		lines.append("Memories recalled (score = relevance + recency + importance/10):")
		for m in recalled:
			lines.append("  %.2f = %.2f + %.2f + %.1f  %s" % [m.score, m.relevance, m.recency, m.importance / 10.0, m.text])
	lines.append("Estimated prompt: ~%d of %d budget tokens" % [prompt.estimated_tokens, prompt.budget_tokens])
	lines.append("Dropped to fit: %s" % prompt.dropped)
	for message in prompt.messages:
		lines.append("\n=== %s ===" % str(message.role).to_upper())
		lines.append(message.content)
	_text.text = "\n".join(lines)
