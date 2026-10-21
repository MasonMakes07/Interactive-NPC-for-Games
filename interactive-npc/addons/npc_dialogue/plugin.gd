@tool
extends EditorPlugin
## Turning the plugin on adds the NPCDialogue autoload and lists every setting
## under Project Settings > Npc Dialogue. While it's on, the "NPC Test Chat" dock
## lets you talk to a character sheet without running the game.

const AUTOLOAD_NAME := "NPCDialogue"
const AUTOLOAD_PATH := "res://addons/npc_dialogue/npc_dialogue.gd"
const NPCDialogueScript := preload("res://addons/npc_dialogue/npc_dialogue.gd")
const TestChat := preload("res://addons/npc_dialogue/ui/test_chat_dock.gd")

var _dock: EditorDock


## Adds the autoload and the settings with their defaults.
func _enable_plugin() -> void:
	add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)
	for key in NPCDialogueScript.SETTINGS:
		var default: Variant = NPCDialogueScript.SETTINGS[key]
		if not ProjectSettings.has_setting(key):
			ProjectSettings.set_setting(key, default)
		ProjectSettings.set_initial_value(key, default)
		ProjectSettings.set_as_basic(key, true)
	ProjectSettings.save()


## Removes the autoload. Settings stay, so turning the plugin back on keeps them.
func _disable_plugin() -> void:
	remove_autoload_singleton(AUTOLOAD_NAME)


## Adds the test chat dock.
func _enter_tree() -> void:
	_dock = EditorDock.new()
	_dock.title = "NPC Test Chat"
	_dock.default_slot = EditorDock.DOCK_SLOT_RIGHT_UL
	_dock.add_child(TestChat.new())
	add_dock(_dock)


## Removes the test chat dock.
func _exit_tree() -> void:
	if _dock != null:
		remove_dock(_dock)
		_dock.queue_free()
		_dock = null
