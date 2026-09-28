extends GutTest
## Loading character sheets from JSON.

const TEMP_PATH := "user://test_character.json"


func after_each() -> void:
	if FileAccess.file_exists(TEMP_PATH):
		DirAccess.remove_absolute(TEMP_PATH)


func _write(text: String) -> void:
	var file := FileAccess.open(TEMP_PATH, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func test_loads_every_field_from_the_demo_sheets() -> void:
	for path in ["res://data/characters/mira.json", "res://data/characters/tobin.json"]:
		var c := NPCCharacter.from_json(path)
		assert_not_null(c, path)
		if c == null:
			continue
		assert_false(c.display_name.is_empty(), path + " name")
		assert_false(c.role.is_empty(), path + " role")
		assert_gt(c.example_lines.size(), 0, path + " example_lines")
		assert_gt(c.knows.size(), 0, path + " knows")
		assert_gt(c.greeting_lines.size(), 0, path + " greeting_lines")
		assert_gt(c.fallback_lines.size(), 0, path + " fallback_lines")
		for entry in c.story_progression:
			assert_true(entry.has("text") and entry.has("after_quest"), path + " story entry fields")


func test_mira_values() -> void:
	var mira := NPCCharacter.from_json("res://data/characters/mira.json")
	assert_eq(mira.id, &"mira")
	assert_eq(mira.display_name, "Mira")
	assert_eq(int(mira.secrets[0].min_trust), 7)
	assert_eq(mira.story_progression[0].after_quest, "clear_bandits")


func test_id_defaults_to_file_name() -> void:
	_write('{"name": "Ren", "role": "a guard", "personality": "stern", "speech_style": "formal"}')
	var c := NPCCharacter.from_json(TEMP_PATH)
	assert_eq(c.id, &"test_character")
	assert_eq(c.example_lines.size(), 0, "optional fields default to empty")


func test_context_as_one_string() -> void:
	_write('{"name": "Ren", "role": "a guard", "personality": "stern", "speech_style": "formal", "context": "You guard the north gate."}')
	var c := NPCCharacter.from_json(TEMP_PATH)
	assert_eq(c.context_notes, ["You guard the north gate."] as Array[String])


func test_context_as_a_list() -> void:
	_write('{"name": "Ren", "role": "a guard", "personality": "stern", "speech_style": "formal", "context": ["You guard the north gate.", "The gate closes at sundown."]}')
	var c := NPCCharacter.from_json(TEMP_PATH)
	assert_eq(c.context_notes.size(), 2)
	assert_eq(c.context_notes[1], "The gate closes at sundown.")


func test_demo_sheets_have_context() -> void:
	for path in ["res://data/characters/mira.json", "res://data/characters/tobin.json"]:
		assert_gt(NPCCharacter.from_json(path).context_notes.size(), 0, path)


func test_missing_file_returns_null() -> void:
	assert_null(NPCCharacter.from_json("res://data/characters/nobody.json"))
	assert_push_error("Character sheet not found")


func test_invalid_json_returns_null() -> void:
	_write("{ this is not json")
	assert_null(NPCCharacter.from_json(TEMP_PATH))
	assert_push_error("isn't a valid JSON object")


func test_missing_required_field_returns_null() -> void:
	_write('{"name": "Ren", "role": "a guard", "personality": "stern"}')
	assert_null(NPCCharacter.from_json(TEMP_PATH))
	assert_push_error("missing \"speech_style\"")
