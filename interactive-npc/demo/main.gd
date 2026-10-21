extends Control
## Demo village: three NPCs built from the character sheets in data/characters/,
## each knowing different things. Mira the blacksmith knows smithing and guild
## business, Tobin the innkeeper knows food and rumors, and Sister Ilse keeps the
## chapel (and, by the story, the crown's hiding place, which she can never reveal).
## Switch tabs to talk to each one; switching away counts as walking away, so the
## NPC forms a memory of the conversation. Save and load slots keep what NPCs
## remember. Press F3 to see the prompt the model received.

const DialogueUI := preload("res://addons/npc_dialogue/ui/dialogue_ui.gd")
const DebugOverlay := preload("res://addons/npc_dialogue/ui/debug_overlay.gd")
const DemoGame := preload("res://demo/demo_game.gd")
const CHARACTERS := [
	"res://data/characters/mira.json",
	"res://data/characters/tobin.json",
	"res://data/characters/ilse.json",
]
const SAVE_PATH := "user://saves/slot_%d/npc_state.json"

var _game := DemoGame.new()
var _tabs: TabContainer
var _slot: OptionButton
var _save_status: Label
var _quest_button: Button
var _player_status: Label


func _ready() -> void:
	# NPCs can hand out items and tasks; the demo game checks and carries them out.
	_game.connect_to(NPCDialogue)
	_player_status = Label.new()
	_player_status.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_player_status.offset_left = 40
	_player_status.offset_right = -40
	_player_status.offset_top = 12
	_player_status.modulate = Color(1, 1, 1, 0.8)
	add_child(_player_status)
	_game.changed.connect(_refresh_player_status)
	_refresh_player_status()

	_tabs = TabContainer.new()
	_tabs.set_anchors_preset(Control.PRESET_FULL_RECT)
	_tabs.offset_left = 40
	_tabs.offset_top = 44
	_tabs.offset_right = -40
	_tabs.offset_bottom = -70
	add_child(_tabs)
	for path in CHARACTERS:
		var character := NPCCharacter.load_sheet(path)
		if character == null:
			continue
		var ui := DialogueUI.new()
		ui.name = character.display_name
		ui.character = character
		_tabs.add_child(ui)
	_tabs.tab_changed.connect(_on_tab_changed)

	var bar := HBoxContainer.new()
	bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bar.offset_left = 40
	bar.offset_right = -40
	bar.offset_top = -55
	bar.offset_bottom = -15
	bar.add_theme_constant_override("separation", 8)
	add_child(bar)

	var hint := Label.new()
	hint.text = "F3: show the prompt"
	hint.modulate = Color(1, 1, 1, 0.5)
	bar.add_child(hint)
	_save_status = Label.new()
	_save_status.modulate = Color(1, 1, 1, 0.7)
	_save_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_save_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bar.add_child(_save_status)

	_slot = OptionButton.new()
	for i in range(1, 4):
		_slot.add_item("Slot %d" % i, i)
	bar.add_child(_slot)
	var save_button := Button.new()
	save_button.text = "Save"
	save_button.pressed.connect(_save)
	bar.add_child(save_button)
	var load_button := Button.new()
	load_button.text = "Load"
	load_button.pressed.connect(_load)
	bar.add_child(load_button)

	# Stands in for the game finishing a quest. After pressing it, both NPCs know.
	_quest_button = Button.new()
	_quest_button.pressed.connect(func():
		NPCDialogue.complete_quest("clear_bandits")
		_refresh_quest_button()
		_current_ui().focus_input())
	bar.add_child(_quest_button)
	_refresh_quest_button()

	add_child(DebugOverlay.new())
	if "--npc-selftest" in OS.get_cmdline_user_args():
		_self_test()


## Checks an exported build from the command line, with no window needed:
##     InteractiveNPC.console.exe --headless -- --npc-selftest
## One turn with Mira on the backend the settings pick, printed; then quits with
## 0 if the reply came back, parsed, and passed the checks.
func _self_test() -> void:
	var mira := NPCCharacter.load_sheet(CHARACTERS[0])
	NPCDialogue.status_changed.connect(func(_status, message):
		if not message.is_empty() and not message.begins_with("Downloading"):
			print("status: ", message))
	var started := Time.get_ticks_msec()
	var res: Dictionary = await NPCDialogue.talk(mira, "Who comes to collect the guild's money?")
	print("backend: %s, lore search: %s" % [NPCDialogue.provider.get("backend_name"),
		"embeddings" if NPCDialogue.lore.has_embeddings else "names only"])
	print("reply after %.1f s (ok %s, fallback %s): %s" % [(Time.get_ticks_msec() - started) / 1000.0,
		res.ok, res.get("fallback", false), res.get("text", res.get("error", ""))])
	get_tree().quit(0 if res.ok and not res.get("fallback", false) else 1)


func _current_ui() -> Node:
	return _tabs.get_current_tab_control()


func _on_tab_changed(_tab: int) -> void:
	# Switching tabs walks away from the other NPC.
	for ui in _tabs.get_children():
		if ui != _current_ui():
			ui.leave()
	_current_ui().focus_input()


func _save() -> void:
	var slot := _slot.get_selected_id()
	_save_status.text = "Saving..."
	# Conversations still going become memories first, so they're in the save.
	for ui in _tabs.get_children():
		ui.leave()
	await NPCDialogue.end_all_conversations()
	var ok := NPCDialogue.save_to_file(SAVE_PATH % slot)
	_save_status.text = ("Saved to slot %d" % slot) if ok else "Couldn't save"


func _load() -> void:
	var slot := _slot.get_selected_id()
	var found := NPCDialogue.load_from_file(SAVE_PATH % slot)
	_save_status.text = ("Loaded slot %d" % slot) if found else ("Slot %d is empty: NPCs don't know you" % slot)
	_refresh_quest_button()


func _refresh_player_status() -> void:
	var items := ", ".join(_game.player_items) if not _game.player_items.is_empty() else "nothing"
	var quests := ", ".join(_game.player_quests) if not _game.player_quests.is_empty() else "none"
	_player_status.text = "You carry: %s     Your tasks: %s" % [items, quests]


func _refresh_quest_button() -> void:
	var done := NPCDialogue.is_quest_complete("clear_bandits")
	_quest_button.text = "Bandit camp cleared" if done else "Story event: clear the bandit camp"
	_quest_button.disabled = done
