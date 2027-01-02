extends RefCounted
## Test facade for the player's shot door (the private-access gate counts `_main._...` outside test/support/ only).


## The "Split fire?" question of a shot at `target` (a run without a screen shows no dialog).
static func ask_split(main: Node, attacker: GameUnit, target: GameUnit) -> void:
	await main._solo_offer_split_fire(attacker, target)


static func split_offer(main: Node, attacker: GameUnit, target: GameUnit) -> Array:
	return main._solo_split_fire_offer_names(attacker, target)


static func cancel_shot(main: Node, attacker: GameUnit, target: GameUnit) -> void:
	await main._solo_attack_after_split_choice(attacker, target, false, {"cancel": true})


static func split_offer_names(main: Node, attacker: GameUnit, target: GameUnit) -> Array:
	return main._solo_split_fire_offer_names(attacker, target)


static func ask_split_names(main: Node, target: GameUnit, names: Array) -> Variant:
	return await main._solo_ask_split_fire(target, names)


## The "Split fire?" question for `names` and what follows its answer, as a shot at `target` runs them.
static func split_question(main: Node, attacker: GameUnit, target: GameUnit, names: Array) -> void:
	var choice: Dictionary = await main._solo_split_fire_choice(attacker, target, names)
	await main._solo_attack_after_split_choice(attacker, target, false, choice)


## A player's Auto verb to a point of the table, as the second click on that point runs it.
static func auto_point(main: Node, unit: GameUnit, verb: int, goal: Vector3) -> void:
	await main._run_player_intent(unit, verb, null, goal)


## The same at a unit, as the click on a lit target runs it: the walk and the shot.
static func auto_at(main: Node, unit: GameUnit, verb: int, target: GameUnit) -> void:
	await main._run_player_intent(unit, verb, target)


## The figures of a move back where it began, as a beat or a Surprise Attack shows them.
static func show_start(main: Node, move_paths: Array) -> void:
	main._solo_present_move_start(move_paths)


## Whether the player is asked to pick something on the table.
static func picking(main: Node) -> bool:
	return not main._solo_target_mode.is_empty()


## The refusal text of a shot verdict: the core's rows worded for the player.
static func target_refusal(main: Node, attacker: GameUnit, target: GameUnit, v: Dictionary) -> String:
	return main._solo_target_refusal(attacker, target, v)


## The target verdict of a shot or a charge, as the target pick asks the core door.
static func validate_target(main: Node, attacker: GameUnit, target: GameUnit, melee: bool) -> String:
	return main._solo_validate_target(attacker, target, melee)
