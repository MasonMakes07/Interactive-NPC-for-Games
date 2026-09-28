extends GutTest
## Parsing the model's structured replies.

const ResponseParser := preload("res://addons/npc_dialogue/response_parser.gd")


func test_parses_a_valid_reply() -> void:
	var r := ResponseParser.parse('{"dialogue": "Coin first.", "emotion": "suspicious", "relationship_delta": -1}')
	assert_true(r.ok)
	assert_eq(r.dialogue, "Coin first.")
	assert_eq(r.emotion, "suspicious")
	assert_eq(r.relationship_delta, -1)


func test_ignores_code_fences_and_chatter() -> void:
	var r := ResponseParser.parse('Sure!\n```json\n{"dialogue": "Hmph.", "emotion": "neutral", "relationship_delta": 0}\n```')
	assert_true(r.ok)
	assert_eq(r.dialogue, "Hmph.")


func test_unknown_emotion_becomes_neutral() -> void:
	assert_eq(ResponseParser.parse('{"dialogue": "Hi.", "emotion": "ecstatic"}').emotion, "neutral")
	assert_eq(ResponseParser.parse('{"dialogue": "Hi."}').emotion, "neutral")
	assert_eq(ResponseParser.parse('{"dialogue": "Hi.", "emotion": " Angry "}').emotion, "angry")


func test_delta_is_clamped_and_defaults_to_zero() -> void:
	assert_eq(ResponseParser.parse('{"dialogue": "Hi.", "relationship_delta": 9}').relationship_delta, 2)
	assert_eq(ResponseParser.parse('{"dialogue": "Hi.", "relationship_delta": -9}').relationship_delta, -2)
	assert_eq(ResponseParser.parse('{"dialogue": "Hi.", "relationship_delta": 1.7}').relationship_delta, 1)
	assert_eq(ResponseParser.parse('{"dialogue": "Hi.", "relationship_delta": "lots"}').relationship_delta, 0)
	assert_eq(ResponseParser.parse('{"dialogue": "Hi."}').relationship_delta, 0)


func test_cleans_the_dialogue() -> void:
	var r := ResponseParser.parse('{"dialogue": "  \\"*sighs* Fine.\\nTake it.\\"  "}')
	assert_eq(r.dialogue, "sighs Fine. Take it.")


func test_rejects_broken_replies() -> void:
	var broken := {
		"": "no JSON object",
		"Hmph. What d'you need?": "no JSON object",
		'{"dialogue": "Blade\'s done. Pay': "no JSON object",
		'{"dialogue": "Hi" "emotion": "happy"}': "invalid JSON",
		'{"emotion": "happy"}': "missing",
		'{"dialogue": 42}': "missing or not a string",
		'{"dialogue": "  ** "}': "empty",
	}
	for text in broken:
		var r := ResponseParser.parse(text)
		assert_false(r.ok, "should reject: %s" % text)
		assert_string_contains(r.error, broken[text])


func test_schema_matches_the_parser() -> void:
	var schema: Dictionary = ResponseParser.SCHEMA
	assert_eq(schema.properties.keys()[0], "dialogue", "dialogue comes first, for streaming")
	assert_eq(schema.properties.emotion.enum, ResponseParser.EMOTIONS)
	assert_eq(schema.required, ["dialogue", "emotion", "relationship_delta"])
