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
