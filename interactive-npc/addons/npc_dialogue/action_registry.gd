extends RefCounted
## The actions NPCs may take, registered by the game. An NPC can only propose an
## action; it runs after the game's own check passes, so game state stays the
## source of truth. "Mira gives you a sword" only happens if she has one.
##
##     NPCDialogue.actions.register("give_item", "Hand the traveler one item you have.",
##         {"item": "the item's name, exactly as listed under items you have"},
##         func(npc, args): return "" if shop.has(npc, args.item) else "you don't have %s" % args.item,
##         func(npc, args): shop.give(npc, args.item))

var _actions := {}  # name -> {name, description, params, check, perform}


## `params` maps each argument's name to a description; all are required.
## `check(character, args)` returns "" if the action can happen right now, or the
## reason it can't, worded for the NPC ("you don't have a war hammer"), so the NPC
## can answer again. `perform(character, args)` carries it out.
func register(action_name: String, description: String, params: Dictionary, check: Callable, perform: Callable) -> void:
	_actions[action_name] = {
		"name": action_name,
		"description": description,
		"params": params,
		"check": check,
		"perform": perform,
	}


func unregister(action_name: String) -> void:
	_actions.erase(action_name)


func has_action(action_name: String) -> bool:
	return _actions.has(action_name)


## The actions this NPC may use, as {name, description, params}: every registered
## action, or only those listed in its character sheet's "actions".
func available_for(character: NPCCharacter) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for action in _actions.values():
		if character.actions.is_empty() or character.actions.has(action.name):
			result.append({"name": action.name, "description": action.description, "params": action.params})
	return result


## Why this proposed action ({name, args}) can't happen, or "" if it can.
func problem_with(character: NPCCharacter, action: Dictionary) -> String:
	var action_name := str(action.get("name", ""))
	if not _actions.has(action_name):
		return "there is no action called \"%s\"" % action_name
	if not character.actions.is_empty() and not character.actions.has(action_name):
		return "you can't do \"%s\"" % action_name
	var args: Dictionary = action.get("args", {})
	for param in _actions[action_name].params:
		if str(args.get(param, "")).strip_edges().is_empty():
			return "\"%s\" needs \"%s\"" % [action_name, param]
	return str(_actions[action_name].check.call(character, args))


## Runs an action that passed problem_with().
func perform(character: NPCCharacter, action: Dictionary) -> void:
	_actions[action.name].perform.call(character, action.get("args", {}))
