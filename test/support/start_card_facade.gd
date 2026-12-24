extends RefCounted
## What the start card of a game ("Rules you apply by hand") tells a player, for the suites that read it.


## The rule names the card tells player `player_id` to apply by hand.
static func rules_by_hand(main: Node, player_id: int) -> Array:
	return main._solo_rule_inventory_for(player_id)["by_hand_names"]
