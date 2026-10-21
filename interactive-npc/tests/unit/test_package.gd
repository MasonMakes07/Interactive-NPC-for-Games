extends GutTest
## Packaging: the third demo NPC, character sheets saved as resources, and the
## plugin files an editor needs.

const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")
const MockProvider := preload("res://addons/npc_dialogue/providers/mock_provider.gd")
const SHEET_PATH := "user://test_sheet.tres"

var dialogue: Node
var mock: Node


func before_each() -> void:
	mock = MockProvider.new()
	dialogue = NPCDialogueScript.new()
	dialogue.provider = mock
	dialogue.embedding_cache_path = ""
	add_child_autofree(dialogue)


func after_all() -> void:
	DirAccess.remove_absolute(SHEET_PATH)


func test_ilse_loads() -> void:
	var ilse := NPCCharacter.load_sheet("res://data/characters/ilse.json")
	assert_not_null(ilse)
	assert_eq(ilse.display_name, "Sister Ilse")
	assert_has(ilse.knows, "royal_secrets")


func test_ilse_knows_the_crown_tag_but_never_sees_its_location() -> void:
	var ilse := NPCCharacter.load_sheet("res://data/characters/ilse.json")
	var allowed: Array = dialogue.lore.allowed_entries(ilse, []).map(func(e): return e.id)
	assert_does_not_have(allowed, "crown_location", "never_reveal keywords filter it out")
	assert_has(allowed, "chapel_alms", "her own faith lore")
	for question in ["Where is the crown?", "Is it in the catacombs beneath the chapel?", "Sister Ilse, what did you hide?"]:
		dialogue.reset(ilse)
		await dialogue.talk(ilse, question, {"trust": 10})
		var system: String = mock.last_messages()[0].content
		assert_false(system.contains("catacombs"), question)
		assert_false(system.to_lower().contains("placed there by"), question)


func test_three_npcs_know_different_things() -> void:
	var known := {}
	for npc in ["mira", "tobin", "ilse"]:
		var sheet := NPCCharacter.load_sheet("res://data/characters/%s.json" % npc)
		known[npc] = dialogue.lore.allowed_entries(sheet, []).map(func(e): return e.id)
	assert_has(known.mira, "good_steel")
	assert_does_not_have(known.tobin, "good_steel")
	assert_does_not_have(known.ilse, "good_steel")
	assert_has(known.tobin, "inn_menu")
	assert_does_not_have(known.mira, "inn_menu")
	assert_has(known.ilse, "first_light_feast")
	assert_does_not_have(known.mira, "first_light_feast")
	assert_does_not_have(known.tobin, "first_light_feast")


func test_sheet_saved_as_a_resource_loads_the_same() -> void:
	var mira := NPCCharacter.load_sheet("res://data/characters/mira.json")
	assert_eq(ResourceSaver.save(mira, SHEET_PATH), OK)
	var copy := NPCCharacter.load_sheet(SHEET_PATH)
	assert_not_null(copy)
	assert_eq(copy.display_name, mira.display_name)
	assert_eq(copy.example_lines, mira.example_lines)
	assert_eq(copy.never_reveal, mira.never_reveal)
	var res: Dictionary = await dialogue.talk(copy, "Hello")
	assert_true(res.ok)


func test_load_sheet_rejects_other_files() -> void:
	assert_null(NPCCharacter.load_sheet("res://icon.svg"))
	assert_push_error("Not an NPCCharacter resource or character sheet: res://icon.svg")
	assert_null(NPCCharacter.load_sheet("res://nowhere.tres"))
	assert_push_error("Not an NPCCharacter resource or character sheet: res://nowhere.tres")


func test_plugin_files() -> void:
	var cfg := ConfigFile.new()
	assert_eq(cfg.load("res://addons/npc_dialogue/plugin.cfg"), OK)
	assert_eq(cfg.get_value("plugin", "script"), "plugin.gd")
	assert_true(FileAccess.file_exists("res://addons/npc_dialogue/plugin.gd"))
	assert_true(load("res://addons/npc_dialogue/plugin.gd").can_instantiate())
	assert_true(load("res://addons/npc_dialogue/ui/test_chat_dock.gd").can_instantiate())


func test_test_chat_dock_lists_the_sheets_and_greets() -> void:
	var dock: Node = load("res://addons/npc_dialogue/ui/test_chat_dock.gd").new()
	add_child_autofree(dock)
	assert_eq(dock._paths.size(), 3, "mira, tobin, ilse")
	assert_not_null(dock._character)
	assert_eq(dock._history.size(), 1, "the greeting starts the conversation")
	assert_gt(dock._lore.entries.size(), 40)
	dock._on_pick(dock._paths.find("res://data/characters/ilse.json"))
	assert_eq(dock._character.display_name, "Sister Ilse")
	assert_string_contains(dock._log.get_parsed_text(), "Sister Ilse:")


func test_every_setting_has_a_default() -> void:
	for key in NPCDialogueScript.SETTINGS:
		assert_eq(typeof(dialogue.setting(key)), typeof(NPCDialogueScript.SETTINGS[key]), key)
