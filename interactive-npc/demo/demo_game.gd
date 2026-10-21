extends RefCounted
## A tiny stand-in for a real game's state, so the demo NPCs have something to act
## on: what each NPC can hand out, the tasks they can give, and the player's
## inventory and quest log. connect_to() registers the give_item and start_quest
## actions and provides each turn's game state.
##
## There's no payment yet: NPCs give items when they decide to. Prices and coin
## are gameplay to add later.

signal changed

## What each NPC has to give, keyed by its character sheet's inventory_ref.
var npc_items := {
	"mira_shop": ["spear", "iron sword", "horseshoes"],
	"tobin_inn": ["bread", "mug of ale", "room key"],
	"ilse_chapel": ["loaf of bread", "candle", "healing salve"],
}
## Tasks each NPC can hand out, keyed by NPC id: {quest id: description}.
var npc_quests := {
	"mira": {"wolf_hunt": "Kill the wolf that has been killing sheep in the hills north of town."},
	"tobin": {"find_cat": "Find Tobin's old gray cat, who hasn't come home for two days."},
	"ilse": {"deliver_bread": "Take a basket of bread to Old Maud outside the west gate."},
}
var player_items: Array[String] = []
var player_quests: Array[String] = []
var time_of_day := "late afternoon"

var _quest_descriptions := {}


func _init() -> void:
	for quests in npc_quests.values():
		_quest_descriptions.merge(quests)


func connect_to(dialogue: Node) -> void:
	dialogue.context_provider = game_state_for
	dialogue.actions.register("give_item",
		"Hand the traveler one item you have.",
		{"item": "the item's name, exactly as listed under \"items you have\""},
		_check_give, _give)
	dialogue.actions.register("start_quest",
		"Give the traveler one of your tasks. Do this when they ask for work, a job, or how they can help.",
		{"quest": "the task's id, exactly as listed under \"tasks you can give\""},
		_check_quest, _start_quest)


## The live facts for an NPC's prompt (its RIGHT NOW section).
func game_state_for(character: NPCCharacter) -> Dictionary:
	var offers := PackedStringArray()
	for quest_id in npc_quests.get(str(character.id), {}):
		offers.append("\"%s\" (id: %s)" % [npc_quests[str(character.id)][quest_id], quest_id])
	var doing := PackedStringArray()
	for quest_id in player_quests:
		doing.append(_quest_descriptions[quest_id])
	return {
		"time_of_day": time_of_day,
		"items_you_have": Array(npc_items.get(character.inventory_ref, [])),
		"tasks_you_can_give": Array(offers),
		"tasks_the_traveler_is_doing": Array(doing),
	}


func _check_give(character: NPCCharacter, args: Dictionary) -> String:
	if _find(npc_items.get(character.inventory_ref, []), str(args.item)) == -1:
		return "you don't have \"%s\" to give" % args.item
	return ""


func _give(character: NPCCharacter, args: Dictionary) -> void:
	var items: Array = npc_items[character.inventory_ref]
	player_items.append(items.pop_at(_find(items, str(args.item))))
	changed.emit()


func _check_quest(character: NPCCharacter, args: Dictionary) -> String:
	var quest_id := str(args.quest).strip_edges()
	if quest_id in player_quests:
		return "the traveler is already doing \"%s\"" % quest_id
	if not npc_quests.get(str(character.id), {}).has(quest_id):
		return "you have no task called \"%s\" to give" % quest_id
	return ""


func _start_quest(character: NPCCharacter, args: Dictionary) -> void:
	var quest_id := str(args.quest).strip_edges()
	npc_quests[str(character.id)].erase(quest_id)
	player_quests.append(quest_id)
	changed.emit()


## Index of an item by name, ignoring case and a leading "a"/"an"/"the".
static func _find(items: Array, item_name: String) -> int:
	var wanted := _plain(item_name)
	for i in items.size():
		if _plain(items[i]) == wanted:
			return i
	return -1


static func _plain(item_name: String) -> String:
	var lower := item_name.strip_edges().to_lower()
	for article in ["a ", "an ", "the "]:
		if lower.begins_with(article):
			return lower.substr(article.length())
	return lower
