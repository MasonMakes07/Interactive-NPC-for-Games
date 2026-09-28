extends Control
## Phase 2 demo: two NPCs built from the character sheets in data/characters/.
## Switch tabs to talk to each one. Press F3 to see the prompt the model received.

const DialogueUI := preload("res://addons/npc_dialogue/ui/dialogue_ui.gd")
const DebugOverlay := preload("res://addons/npc_dialogue/ui/debug_overlay.gd")
const CHARACTERS := ["res://data/characters/mira.json", "res://data/characters/tobin.json"]


func _ready() -> void:
	var tabs := TabContainer.new()
	tabs.set_anchors_preset(Control.PRESET_FULL_RECT)
	tabs.offset_left = 40
	tabs.offset_top = 40
	tabs.offset_right = -40
	tabs.offset_bottom = -60
	add_child(tabs)
	for path in CHARACTERS:
		var character := NPCCharacter.from_json(path)
		if character == null:
			continue
		var ui := DialogueUI.new()
		ui.name = character.display_name
		ui.character = character
		tabs.add_child(ui)
	tabs.tab_changed.connect(func(_tab): tabs.get_current_tab_control().focus_input())

	var hint := Label.new()
	hint.text = "F3: show the prompt the model received"
	hint.modulate = Color(1, 1, 1, 0.5)
	hint.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hint.offset_left = 40
	hint.offset_top = -45
	add_child(hint)

	# Stands in for the game finishing a quest. After pressing it, both NPCs know.
	var quest_button := Button.new()
	quest_button.text = "Story event: clear the bandit camp"
	quest_button.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	quest_button.offset_left = -300
	quest_button.offset_top = -50
	quest_button.offset_right = -40
	quest_button.offset_bottom = -15
	quest_button.pressed.connect(func():
		NPCDialogue.complete_quest("clear_bandits")
		quest_button.text = "Bandit camp cleared"
		quest_button.disabled = true
		tabs.get_current_tab_control().focus_input())
	add_child(quest_button)

	add_child(DebugOverlay.new())
